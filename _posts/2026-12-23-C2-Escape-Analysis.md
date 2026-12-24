---
layout: "post"
title: "C2 Escape Analysis 정리: 객체가 메서드 밖으로 나가지 않으면 생기는 일"
description: "HotSpot C2 컴파일러의 Escape Analysis(탈출 분석)가 무엇을 판단하고, 그 결과로 어떤 최적화(scalar replacement, lock 제거)를 하는지 정리했습니다. NoEscape/ArgEscape/GlobalEscape 세 가지 상태, connection graph, 인라이닝과의 관계, 분기에서 합쳐지는 객체를 다루는 ReduceAllocationMerges, 관련 VM 플래그를 JDK 27에서 직접 할당량을 재 가며 확인했습니다. JDK 27에 들어간 UseDeepIGVNRevisit가 EA 앞뒤 그래프에 어떤 영향을 주는지도 함께 다룹니다."
categories:
  - "개발"
tags:
  - "JDK"
  - "OpenJDK"
  - "HotSpot"
  - "C2"
  - "Escape Analysis"
  - "JIT"
date: "2026-12-23 00:00:00 +0900"
toc: true
image:
  path: "/assets/thumbnails/2026-12-23-C2-Escape-Analysis.jpg"
---

C2 버그 리포트를 읽다 보면 "EA"라는 말이 자주 나온다. 워크어라운드로 `-XX:-DoEscapeAnalysis`가 붙어 있는 경우도 많다. Escape Analysis, 우리말로 탈출 분석이다. 이름은 자주 봤지만 정확히 무엇을 하는지 정리해 본 적이 없어서 HotSpot 코드와 실험으로 확인해 봤다.

**EA는 "이 객체가 지금 컴파일하는 메서드 밖으로 나가는가"를 판단하는 분석이다.** 나가지 않는다고 판단한 객체는 아예 만들지 않거나(scalar replacement) 그 객체에 거는 lock을 없앤다.

## 한눈에 보기

- **무엇을 판단하나**: `new`로 만든 객체가 메서드나 스레드 밖으로 나가는지. 결과는 NoEscape, ArgEscape, GlobalEscape 셋 중 하나다.
- **무엇을 해 주나**
  - **Scalar replacement**: 객체를 만들지 않고 필드를 지역 변수처럼 다룬다. 힙 할당이 사라진다.
  - **Lock 제거**: 다른 스레드가 볼 수 없는 객체에 거는 `synchronized`를 없앤다.
- **전제 조건**: 인라이닝. EA는 컴파일 단위 하나 안에서만 본다. 객체를 받는 메서드가 인라인되지 않으면 그 객체는 밖으로 나간 것으로 볼 수 있다.
- **흔한 오해**: HotSpot은 객체를 스택에 할당하지 않는다. 스택이든 힙이든 객체 형태로는 만들지 않고, 필드 값만 레지스터나 스택 슬롯에 따로 둔다.

## 왜 필요한가

```java
static int sum(int i) {
    Point p = new Point(i, i + 1);
    return p.x() + p.y();
}
```

`p`는 이 메서드 안에서만 쓰인다. 필드에 저장하지도, 반환하지도, 다른 스레드에 넘기지도 않는다. 그렇다면 굳이 힙에 객체를 만들 이유가 없다. C2는 이 코드를 사실상 이렇게 바꾼다.

```java
static int sum(int i) {
    int p_x = i;
    int p_y = i + 1;
    return p_x + p_y;
}
```

객체 하나 할당하는 비용 자체는 작다. 하지만 이런 코드가 hot loop 안에 있으면 매번 할당과 초기화가 일어난다. 쌓인 객체는 GC가 치워야 한다. Java 코드에는 이런 짧게 쓰고 버리는 객체가 많다. iterator, `Optional`, record로 감싼 반환값, 람다가 잡은 값, 박싱된 `Integer` 같은 것들이다. EA는 이것들을 없애 준다.

HotSpot에서는 JDK 6u23부터 EA가 기본으로 켜져 있다.

## 세 가지 탈출 상태

C2는 객체마다 다음 상태 중 하나를 매긴다. `src/hotspot/share/opto/escape.hpp`의 정의는 이렇다.

```cpp
typedef enum {
  UnknownEscape = 0,
  NoEscape      = 1, // An object does not escape method or thread and it is
                     // not passed to call. It could be replaced with scalar.
  ArgEscape     = 2, // An object does not escape method or thread but it is
                     // passed as argument to call or referenced by argument
                     // and it does not escape during call.
  GlobalEscape  = 3  // An object escapes the method or thread.
} EscapeState;
```

| 상태         | 뜻                                                             | 예                                                    | 가능한 최적화               |
| ------------ | -------------------------------------------------------------- | ----------------------------------------------------- | --------------------------- |
| NoEscape     | 메서드 밖으로 나가지 않고, 다른 메서드 호출에도 넘기지 않는다 | 지역 변수로만 쓰는 객체                               | scalar replacement, lock 제거 |
| ArgEscape    | 호출의 인자로 넘기지만, 그 호출 안에서도 밖으로 나가지 않는다 | 인라인되지 않은 메서드에 넘겼는데 그 메서드가 저장하지 않음 | lock 제거                   |
| GlobalEscape | 메서드나 스레드 밖으로 나간다                                  | static 필드에 저장, 반환, 다른 스레드에 전달          | 없음                        |

상태는 한 방향으로만 나빠진다. 한 번 GlobalEscape가 된 객체는 다시 NoEscape가 되지 않는다. 또 GlobalEscape 객체의 필드가 가리키는 객체도 GlobalEscape가 된다. 밖에서 그 객체를 통해 접근할 수 있기 때문이다.

## 어떻게 판단하나: connection graph

C2의 EA는 1999년 OOPSLA 논문 Choi et al., ["Escape Analysis for Java"](https://doi.org/10.1145/320384.320386)의 알고리즘을 C2에 맞게 옮긴 것이다. `escape.hpp` 맨 위 주석에 그렇게 적혀 있다. 논문의 flow-insensitive 분석, 즉 코드 실행 순서는 보지 않고 어디서 어디로 참조가 흐를 수 있는지만 보는 방식을 구현했다.

논문 내용은 [자바 탈출 분석 정리](https://dev-jonghoonpark.github.io/public/2184a023-99b7-42d0-a033-5b1d9f403fb6/)에 따로 정리해 두었다. 연결 그래프, 탈출 상태 격자, 메서드 간 요약, 스택 할당과 lock 제거를 다룬다.

분석의 중심은 **connection graph**다. 노드는 세 종류다.

- **JavaObject**: 할당된 객체(`Allocate`), 메서드 인자, 상수 객체 등
- **LocalVar**: 참조 값. C2 IR에는 지역 변수가 없으므로 `Phi`, `LoadP`, `CheckCastPP` 같은 노드를 변수처럼 취급한다.
- **Field**: 객체의 필드나 배열 원소. C2 IR에서는 `AddP` 노드다.

그리고 코드의 네 가지 모양에 따라 간선을 만든다.

```
(1) p   = new T()    LV -P> JO           p는 그 객체를 가리킨다
(2) p   = q          LV -D> LV           p는 q가 가리키는 것을 가리킨다
(3) p.f = q          JO -F> OF, OF -D> LV
(4) p   = q.f        JO -F> OF, LV -D> OF
```

`-P>`는 PointsTo, `-D>`는 Deferred(간접 참조), `-F>`는 Field 간선이다. 그래프를 다 만든 뒤 Deferred 간선을 풀어서 "이 변수는 어떤 객체들을 가리킬 수 있는가"를 계산한다. 그다음 GlobalEscape인 노드에서 닿는 객체를 전부 GlobalEscape로, ArgEscape에서 닿는 객체를 ArgEscape로 전파한다. 끝까지 NoEscape로 남은 객체가 최적화 대상이다.

![객체 세 개를 만드는 코드의 connection graph. static 필드 sink에서 Deferred 간선으로 지역 변수 a로, a에서 PointsTo 간선으로 객체 A1로 이어진다. A1의 필드 f는 Deferred 간선으로 b를 가리키고, Deferred를 풀면 A1.f가 A2를 직접 가리킨다. 그래서 A1과 A2는 GlobalEscape가 되고, 어디서도 닿지 않는 A3만 NoEscape로 남는다](/assets/images/2026-12-23-C2-Escape-Analysis/connection-graph.svg)

## EA가 해 주는 최적화

### 1. Scalar replacement

NoEscape 객체 중 조건이 맞는 것은 할당 자체를 없애고 필드 값을 그대로 쓴다. `-XX:+EliminateAllocations`(기본값 true)가 이 최적화를 켜고 끈다.

여기서 중요한 단계가 **메모리를 객체별로 쪼개는 것**이다. C2는 원래 메모리를 "모든 `Point`의 `x` 필드"처럼 타입과 필드 단위의 slice로 나눈다. 같은 타입 객체가 두 개 있으면 한쪽에 쓴 값이 다른 쪽에 영향을 주는지 구분하지 못한다. EA는 NoEscape 객체마다 고유한 instance id를 붙이고 그 `Point` 인스턴스의 `x` 필드만 담는 별도 slice를 만든다. 이 작업을 하는 함수가 `ConnectionGraph::split_unique_types`다. 각 load가 어떤 store를 봐야 하는지는 `find_inst_mem`이 메모리 그래프를 거슬러 올라가며 찾는다.

slice가 분리되면 각 필드의 load가 그 인스턴스에 마지막으로 쓴 store의 값으로 바로 바뀐다. 객체를 읽는 곳이 전부 사라지면 할당도 필요 없어진다.

![EA 전에는 모든 Point의 x 필드가 slice 하나를 같이 써서, Load p1.x가 Store p2.x를 지나 Store p1.x까지 거슬러 올라가야 한다. split_unique_types 후에는 p1의 x와 p2의 x가 서로 다른 slice로 나뉘어, Load p1.x 바로 앞에 Store p1.x만 남고 load는 상수 1로 바뀐다](/assets/images/2026-12-23-C2-Escape-Analysis/memory-slices.svg)

그런데 컴파일된 코드가 deoptimize되어 인터프리터로 돌아가면 인터프리터는 진짜 객체가 필요하다. 그래서 C2는 safepoint마다 "여기서 deopt되면 이 필드 값들로 객체를 다시 만들어라"라는 정보(`SafePointScalarObject`)를 남긴다. 객체는 평소에는 없고 deopt될 때만 다시 만들어진다.

### 2. Lock 제거

다른 스레드가 볼 수 없는 객체에 거는 lock은 의미가 없다. EA는 NoEscape나 ArgEscape 객체에 걸린 `Lock`/`Unlock` 노드를 제거 대상으로 표시한다. `-XX:+EliminateLocks`(기본값 true)가 관련 플래그다.

```java
static int lockLocal(int i) {
    Object lock = new Object();
    synchronized (lock) { return i + 1; }
}
```

fastdebug 빌드에서 `-XX:+PrintEliminateLocks`를 주면 EA가 켜져 있을 때 이렇게 나온다.

```
++++ Eliminated: 108 Unlock 'NonEscObj'
++++ Eliminated: 95 Lock 'NonEscObj'
```

`-XX:-DoEscapeAnalysis`로 끄면 아무것도 출력되지 않는다. lock이 그대로 남는다는 뜻이다.

### 3. 그 밖의 정리

EA 결과는 다른 곳에도 쓰인다. 탈출하지 않는 객체 두 개를 `==`로 비교하면 서로 다른 객체라는 것이 확실하므로 비교를 상수로 접을 수 있다. 다른 스레드가 볼 수 없는 객체라면 생성자 끝에 넣는 메모리 배리어(`MemBarStoreStore`)도 필요 없다. 이것들은 `ConnectionGraph::optimize_ideal_graph`에서 처리한다.

## 직접 재 보기

말로만 보면 감이 잘 안 와서 할당량을 직접 쟀다. `ThreadMXBean.getThreadAllocatedBytes`로 메서드 한 번 호출당 할당한 바이트를 계산했다. 워밍업을 충분히 해서 C2로 컴파일된 뒤의 값이다.

```java
record Point(int x, int y) {}
static class Counter { int value; }

// 1. noEscape: 탈출하지 않는 record
static int noEscape(int i) {
    Point p = new Point(i, i + 1);
    return p.x() + p.y();
}

// 2. loopCounter: 루프 안에서 필드를 계속 고치는 객체
static int loopCounter(int n) {
    Counter c = new Counter();
    for (int i = 0; i < (n & 7); i++) c.value += i;
    return c.value;
}

// 3. passToCallee: 다른 메서드에 인자로 넘김
static int callee(Point p) { return p.x() + p.y(); }
static int passToCallee(int i) {
    Point p = new Point(i, i + 1);
    return callee(p);
}

// 4. merge: 분기에서 서로 다른 객체가 합쳐짐
static int merge(int i) {
    Point p = ((i & 1) == 0) ? new Point(i, 0) : new Point(0, i);
    return p.x() + p.y();
}

// 5. globalEscape: 밖으로 나감
static Object sink;
static int globalEscape(int i) {
    Point p = new Point(i, i + 1);
    sink = p;
    return p.x() + p.y();
}
```

메서드마다 보려는 것이 다르다.

| 메서드            | 무엇을 보려는가                                          |
| ----------------- | -------------------------------------------------------- |
| 1. `noEscape`     | 가장 단순한 경우. 객체를 만들고 바로 읽고 버린다         |
| 2. `loopCounter`  | 필드 값이 루프를 돌며 계속 바뀐다                        |
| 3. `passToCallee` | 객체를 다른 메서드에 넘긴다                              |
| 4. `merge`        | 분기마다 다른 객체를 만들어 변수 하나에 담는다           |
| 5. `globalEscape` | static 필드에 저장해 객체를 밖으로 내보낸다              |

이 다섯 메서드를 아래 옵션을 바꿔 가며 돌렸다.

| 옵션                          | 무엇을 끄나                                                    |
| ----------------------------- | -------------------------------------------------------------- |
| 기본                          | 아무것도 끄지 않는다                                           |
| `callee` 인라인 금지          | `callee` 인라인만 막는다. EA는 켜져 있다                       |
| `-XX:-DoEscapeAnalysis`       | EA 전체. 탈출 여부 분석부터 하지 않는다                        |
| `-XX:-EliminateAllocations`   | 분석 결과로 할당을 없애는 단계(scalar replacement)만. 분석은 한다 |
| `-XX:-ReduceAllocationMerges` | 분기에서 합쳐지는 객체를 쪼개는 기능만                         |

`callee` 인라인 금지는 `-XX:CompileCommand=dontinline,EACases::callee`로 했다. `ReduceAllocationMerges`는 diagnostic 플래그라서 `-XX:+UnlockDiagnosticVMOptions`를 함께 줬다.

Temurin 27.0.0 (macOS aarch64)에서 잰 결과다. 칸의 숫자는 호출 한 번당 할당한 바이트다. 이 환경에서 `Point`나 `Counter` 하나가 16바이트이므로 0이면 할당이 사라진 것이고, 16이면 객체 하나가 실제로 만들어진 것이다. 굵게 표시한 칸은 기본과 달라진 곳이다.

| 옵션                          | 1.<br>noEscape | 2.<br>loopCounter | 3.<br>passToCallee | 4.<br>merge | 5.<br>globalEscape |
| ----------------------------- | ----------- | -------------- | --------------- | -------- | --------------- |
| 기본                          | 0           | 0              | 0               | 0        | 16              |
| `callee` 인라인 금지          | 0           | 0              | **16**          | 0        | 16              |
| `-DoEscapeAnalysis`       | **16**      | **16**         | **16**          | **16**   | 16              |
| `-EliminateAllocations`   | 0           | **16**         | 0               | **16**   | 16              |
| `-ReduceAllocationMerges` | 0           | 0              | 0               | **16**   | 16              |

한 줄씩 보자.

- **기본**: `globalEscape`만 16이다. 객체가 static 필드로 나가니 EA가 할 수 있는 게 없고, 이 열은 어떤 옵션에서도 16이다. 나머지 네 메서드는 모두 0이다.
- **`-XX:-DoEscapeAnalysis`**: 다섯 칸이 모두 16이다. EA가 없으면 이 중 어떤 할당도 사라지지 않는다.
- **`callee` 인라인 금지**: `passToCallee`만 16으로 바뀐다. `callee`가 인라인되지 않으면 `p`는 다른 메서드에 넘기는 인자가 되고, 넘겨줄 진짜 객체가 있어야 한다. [인라이닝이 전부다](#인라이닝이-전부다)에서 자세히 다룬다.
- **`-XX:-ReduceAllocationMerges`**: `merge`만 16으로 바뀐다. 분기에서 합쳐진 객체를 쪼개지 못하면 할당이 남는다. [EA가 포기하는 경우](#ea가-포기하는-경우)에서 그림과 함께 다룬다.
- **`-XX:-EliminateAllocations`**: 가장 헷갈리는 줄이다. scalar replacement를 껐으니 전부 16이 될 것 같은데, `noEscape`와 `passToCallee`는 0이고 `loopCounter`와 `merge`만 16이다. 아래에서 따로 본다.

### `-XX:-EliminateAllocations`인데 왜 noEscape는 0일까

먼저 이 옵션이 정말 scalar replacement를 끄는지 보자. `escape.cpp`에서 객체별 slice를 나누는 `split_unique_types`는 `if (has_scalar_replaceable_candidates && EliminateAllocations)` 안에서만 불린다. 옵션을 끄면 이 단계가 통째로 빠진다. 그런데도 `noEscape`는 0바이트다.

fastdebug 빌드에서 `-XX:+PrintEliminateAllocations`를 주면 할당이 어떤 이유로 지워졌는지 나온다.

```
# 기본
Scalar   27  Allocate  === ...
++++ Eliminated: 27 Allocate

# -XX:-EliminateAllocations
NotUsed   27  Allocate  === ...
++++ Eliminated: 27 Allocate

# -XX:-DoEscapeAnalysis
(출력 없음)
```

C2가 할당을 지우는 길은 두 가지이고, 로그 첫 단어가 어느 길로 지워졌는지 알려 준다.

- **`Scalar`**: EA가 객체를 필드로 쪼갠 뒤 지웠다. 이 글에서 계속 다룬 scalar replacement다.
- **`NotUsed`**: 할당 결과를 쓰는 곳이 하나도 남지 않아서 지웠다. 매크로 확장 단계(`PhaseMacroExpand::expand_allocate_common`)가 하는 정리이고, EA와는 다른 최적화다.

기본에서는 `Scalar`로, `-XX:-EliminateAllocations`에서는 `NotUsed`로 지워졌다. 그럼 `noEscape`의 할당은 어떻게 쓰는 곳이 없어졌을까. 순서대로 보면 이렇다.

1. `new Point(i, i + 1)` 바로 뒤에서 `p.x()`와 `p.y()`를 읽는다. 방금 쓴 필드를 바로 읽는 모양이라 IGVN이 두 load를 store한 값 `i`와 `i + 1`로 바꾼다. 필드를 읽는 곳이 사라진다.
2. 그래도 할당 결과를 붙잡고 있는 노드가 하나 남는다. `Point`는 record라서 필드가 final이고, C2는 final 필드를 쓴 생성자 끝에 메모리 배리어(`MemBarStoreStore`)를 넣는다. 이 배리어가 할당 결과를 입력으로 갖고 있어서 쓰는 곳이 0이 되지 않는다.
3. `-XX:-EliminateAllocations`여도 EA 분석과 `optimize_ideal_graph`는 돈다. EA는 이 객체가 탈출하지 않으니 배리어가 필요 없다고 보고 걷어낸다.
4. 이제 할당 결과를 쓰는 곳이 하나도 없다. 매크로 확장 단계가 이 할당을 `NotUsed`로 지운다.

`-XX:-DoEscapeAnalysis`에서는 3번이 없다. 배리어가 남으니 할당도 지워지지 않고 16바이트가 된다. 다만 이 순서는 로그와 소스를 보고 추정한 것이고, 그래프를 직접 열어 확인하지는 않았다.

`passToCallee`도 0인 건 `callee`가 인라인되기 때문이다. 인라인되면 `p.x() + p.y()`가 `passToCallee` 안으로 그대로 들어와 `noEscape`와 같은 모양이 되므로, 같은 길로 지워졌을 것이다.

`loopCounter`와 `merge`는 1번에서 막힌다.

- `loopCounter`는 루프를 돌 때마다 `c.value`를 읽고 고친다. 이번 반복에 읽는 값이 지난 반복에 쓴 값이라서 load를 store 하나의 값으로 바꿀 수 없다. 필드를 루프 변수로 바꾸려면 객체별 slice를 나누는 진짜 scalar replacement가 있어야 한다.
- `merge`에서 `p.x()`가 읽는 객체는 분기에 따라 둘 중 하나라서, 어느 store의 값인지 하나로 정할 수 없다. 이 `Phi`를 쪼개는 `ReduceAllocationMerges`도 `split_unique_types` 안에서 동작하므로 `-XX:-EliminateAllocations`를 주면 같이 꺼진다.

정리하면 **`-XX:-EliminateAllocations`는 EA를 끄는 옵션이 아니다.** EA 분석은 그대로 돌고 그 결과를 이용한 할당 제거만 꺼진다. C2 버그 리포트에서 `-XX:-EliminateAllocations`로는 증상이 사라지지 않고 `-XX:-DoEscapeAnalysis`로만 사라진다는 말이 나오는 이유다.

## 인라이닝이 전부다

`passToCallee` 결과에서 보듯 EA는 인라이닝에 크게 의존한다. `callee`가 인라인되면 `p`를 쓰는 코드가 전부 한 그래프 안에 있으므로 NoEscape가 된다. 인라인되지 않으면 `p`는 다른 메서드로 넘어가는 인자가 된다.

인라인되지 않은 호출이라고 무조건 GlobalEscape가 되지는 않는다. C2는 `BCEscapeAnalyzer`(`src/hotspot/share/ci/bcEscapeAnalyzer.cpp`)로 호출 대상 메서드의 바이트코드를 훑어서 인자가 그 안에서 밖으로 나가는지 추정한다. `callee`처럼 인자를 읽기만 하면 ArgEscape가 된다. ArgEscape는 lock 제거는 되지만 scalar replacement는 안 된다. 실제 객체를 만들어서 넘겨야 하기 때문이다. 바이트코드가 너무 크면(`MaxBCEAEstimateSize`, 기본 150바이트) 이 분석도 포기하고 보수적으로 판단한다.

그래서 작은 메서드로 잘게 쪼개면 할당이 늘지 않을까 하는 걱정은 대부분 필요 없다. 작은 메서드는 잘 인라인되고 인라인되면 EA가 할당을 없앤다. 반대로 메서드가 너무 커서 인라인이 막히거나 인터페이스 호출이 megamorphic이라 인라인되지 않으면 EA도 힘을 못 쓴다.

## EA가 포기하는 경우

NoEscape라도 scalar replacement가 안 되는 경우가 있다.

- **분기에서 서로 다른 객체가 합쳐질 때**: `merge` 예제처럼 `p`가 두 할당 중 하나를 가리키면 C2 IR에서는 `Phi`가 된다. 원래 EA는 이런 객체를 scalar replace하지 못했다. JDK 22에 들어간 `ReduceAllocationMerges`가 일부 경우를 처리한다. `Phi`를 쪼개 각 분기에서 필드 값을 따로 들고 가도록 바꾸는 방식이다. 표에서 이 플래그를 끄면 `merge`만 16바이트가 생긴 이유다.
- **배열이 클 때**: 원소가 `EliminateAllocationArraySizeLimit`(기본 64)개를 넘는 배열은 scalar replace하지 않는다.
- **배열 인덱스가 상수가 아닐 때**: `a[i]`처럼 컴파일 시점에 어느 원소인지 모르면 원소를 지역 변수로 바꿀 수 없다.
- **필드가 너무 많을 때**: `EliminateAllocationFieldsLimit`(기본 512)를 넘는 경우다.
- **객체 identity를 쓸 때**: 할당한 객체의 `hashCode()`를 부르거나 다른 객체와 `==`로 비교하는 등 진짜 객체가 필요한 경우다.

`merge` 예제에서 `ReduceAllocationMerges`가 그래프를 어떻게 바꾸는지 그려 보면 이렇다.

![ReduceAllocationMerges가 없으면 new Point(i, 0)과 new Point(0, i)가 Phi p로 합쳐지고, Load p.x와 Load p.y가 그 Phi에서 필드를 읽어 AddI로 더한다. 객체가 실제로 만들어져 16바이트가 할당된다. ReduceAllocationMerges 후에는 x 필드용 Phi(i, 0)과 y 필드용 Phi(0, i)가 따로 생겨 AddI로 바로 들어가고, 할당이 사라져 0바이트가 된다](/assets/images/2026-12-23-C2-Escape-Analysis/reduce-allocation-merges.svg)

## IGVN과 EA: UseDeepIGVNRevisit

EA는 C2 최적화 파이프라인 중간에 있다. `Compile::Optimize`의 순서를 단순하게 보면 이렇다.

![Compile::Optimize의 단순화한 순서. 파싱, IGVN, 인라이닝과 박싱 제거, 노드 재번호 후 IGVN을 거쳐 EA 단계로 들어간다. EA 단계는 ConnectionGraph::do_analysis, 필드 load를 정리하는 IGVN, eliminate_macro_nodes로 하는 할당과 lock 제거로 이루어지고 진전이 있으면 반복된다. 그다음 루프 최적화, CCP, IGVN, 매크로 확장으로 이어진다. 이 중 IGVN 네 곳은 igvn.optimize(true)로 호출되어 JDK 27의 deep revisit가 적용된다](/assets/images/2026-12-23-C2-Escape-Analysis/optimize-pipeline.svg)

EA는 IGVN이 정리해 놓은 그래프를 입력으로 받는다. 그래서 **IGVN이 그래프를 얼마나 깨끗하게 만들어 주는가**에 따라 EA가 보는 그래프 모양도 달라진다.

JDK 27에는 IGVN을 보강하는 변경이 들어갔다. [JDK-8375442](https://bugs.openjdk.org/browse/JDK-8375442) "C2: Notify nodes that inspect the graph deeply of changes far away during IGVN"이고, 이 변경과 함께 `UseDeepIGVNRevisit` 플래그가 생겼다.

### 무엇을 고친 변경인가

IGVN은 worklist 방식으로 돈다. 노드 하나가 바뀌면 그 노드의 사용자(user)를 worklist에 다시 넣고, 그 노드들을 다시 최적화한다. 그런데 어떤 노드는 자기 입력만 보지 않고 그래프를 멀리까지 거슬러 올라가며 판단한다.

- **Load**: `LoadNode::Value()`의 `can_see_stored_value()`와 `LoadNode::Ideal()`의 `find_previous_store()`가 메모리 체인을 따라 store나 arraycopy를 수십 개까지 거슬러 올라간다.
- **CmpP**: 두 입력이 모두 oop 포인터이면 `detect_ptr_independence()`가 CFG의 dominator 관계를 따진다.
- **If, RangeCheck, CountedLoopEnd, LongCountedLoopEnd**: dominator 트리를 따라 올라가며 같은 조건이나 더 강한 조건이 이미 검사됐는지 찾는다.

이런 노드는 멀리 떨어진 노드가 바뀌어도 최적화할 기회가 생긴다. 하지만 바뀐 노드의 직접 사용자가 아니라서 worklist에 다시 들어가지 않는다. 결과적으로 할 수 있는 최적화를 놓친다.

JDK-8375442는 worklist가 빈 뒤에 이런 노드를 전부 다시 worklist에 넣고 한 번 더 돌린다. 변화가 없을 때까지 반복하되 최대 10라운드까지만 돈다. 코드 주석에는 보통 2라운드 안에 수렴한다고 적혀 있다(`phaseX.cpp`의 `PhaseIterGVN::deep_revisit()`). 어떤 노드가 대상인지는 `needs_deep_revisit()`에 정의되어 있다.

이 동작은 `Compile::Optimize`의 IGVN 네 곳에서 `igvn.optimize(true)`로 켜진다. 첫 IGVN, EA 직전 IGVN, EA 직후 IGVN, CCP 뒤 IGVN이다.

fastdebug 빌드에서 `-XX:+TraceIterativeGVN`을 주면 라운드마다 로그가 나온다. 위의 `merge` 메서드를 컴파일하면 이렇다.

```
deep_revisit round 0: 3 candidates (If=1 RC=0 Load=2 CmpP=0 CLE=0 LCLE=0), progress=0 (converged),  EACases::merge
deep_revisit round 0: 1 candidates (If=1 RC=0 Load=0 CmpP=0 CLE=0 LCLE=0), progress=0 (converged),  EACases::merge
deep_revisit round 0: 1 candidates (If=1 RC=0 Load=0 CmpP=0 CLE=0 LCLE=0), progress=0 (converged),  EACases::merge
```

이렇게 작은 메서드에서는 다시 볼 후보가 몇 개 안 되고 첫 라운드에서 바뀌는 게 없어 바로 끝난다. 위의 할당 측정 예제도 `-XX:-UseDeepIGVNRevisit`로 꺼서 돌렸는데 결과가 같았다.

### 플래그 성격

`UseDeepIGVNRevisit`는 `develop` 플래그다. 기본값은 true다.

```cpp
develop(bool, UseDeepIGVNRevisit, true,
        "Re-process nodes that could benefit from a deep revisit after "
        "the IGVN worklist drains")
```

`develop` 플래그는 debug/fastdebug 빌드에서만 바꿀 수 있고 release 빌드에서는 기본값으로 고정된다. C2 개발자가 동작을 비교하려고 쓰는 스위치라서 일반 사용자가 끌 옵션은 아니다.

### EA와 엮이는 지점

이 변경은 EA 코드를 거의 건드리지 않았다. `escape.cpp`에서는 `remove_dead_node` 호출 시그니처 한 줄만 바뀌었다. 그런데도 EA 결과에 영향을 준다. EA 직전 IGVN이 Load와 If를 더 많이 정리해 주면 EA가 받는 그래프가 달라지기 때문이다.

이게 좋은 쪽으로만 작용하지는 않는다. EA에 버그가 있고 그 버그가 그래프 모양에 따라 드러난다면 deep revisit가 그 모양을 미리 정리해 버려서 버그가 숨을 수도 있다.

실제로 그런 사례가 있다. [JDK-8399085](https://bugs.openjdk.org/browse/JDK-8399085) "C2: EA loses alias information in chained arraycopy operations"다. `new ArrayList<>(Arrays.asList(holder))`처럼 arraycopy를 거쳐 객체를 넘기는 코드에서, EA가 객체별 메모리 slice를 나누다가 "이 필드가 사실 그 객체"라는 정보를 잃는다. 그래서 방금 쓴 필드 값을 못 보고 `null`을 읽는다. JDK 24~26에서는 재현되고 JDK 27에서는 재현되지 않는데 내가 bisect해 보니 재현이 사라진 커밋이 바로 JDK-8375442였다. 하지만 지금 mainline fastdebug에서도 `-XX:-UseDeepIGVNRevisit`로 끄면 다시 재현된다. JBS에 메인테이너도 같은 내용을 남겨 두었다. 버그를 고친 게 아니라 EA가 그 그래프 모양을 만나지 않게 된 것이다.

C2에서 이런 일은 드물지 않다. 앞 단계 최적화가 조금 바뀌면 뒤 단계가 보는 그래프 모양이 바뀌고, 숨어 있던 버그가 드러나거나 다시 숨는다. C2 개발자들이 `StressIGVN` 같은 stress 플래그로 IGVN 순서를 일부러 흔들어 보는 이유이기도 하다.

## 관련 플래그 정리

| 플래그                              | 종류       | 기본값 | 설명                                                                  |
| ----------------------------------- | ---------- | ------ | --------------------------------------------------------------------- |
| `DoEscapeAnalysis`                  | product    | true   | EA 전체를 켜고 끈다                                                   |
| `EliminateAllocations`              | product    | true   | EA 결과로 scalar replacement를 한다. 꺼도 EA 분석 자체는 돈다         |
| `EliminateLocks`                    | product    | true   | lock 제거와 lock coarsening을 한다                                   |
| `EliminateAllocationArraySizeLimit` | product    | 64     | scalar replace할 배열의 최대 원소 수                                  |
| `EliminateAllocationFieldsLimit`    | diagnostic | 512    | scalar replace할 객체의 최대 필드 수                                  |
| `ReduceAllocationMerges`            | diagnostic | true   | 분기에서 합쳐지는 할당(`Phi`)을 쪼개서 scalar replace 대상으로 만든다 |
| `MaxBCEAEstimateSize`               | product    | 150    | 인라인되지 않은 메서드의 바이트코드를 EA로 훑을 최대 크기             |
| `UseDeepIGVNRevisit`                | develop    | true   | IGVN worklist가 빈 뒤 Load/CmpP/If 등을 다시 처리한다 (JDK 27+)       |
| `PrintEscapeAnalysis`               | develop    | false  | EA 결과를 출력한다                                                    |
| `PrintEliminateAllocations`         | develop    | false  | 할당이 어떤 이유로 지워졌는지 출력한다                                |
| `PrintEliminateLocks`               | develop    | false  | lock이 어떤 이유로 지워졌는지 출력한다                                |

`develop` 플래그는 fastdebug 같은 debug 빌드에서만 쓸 수 있다. `diagnostic` 플래그는 release 빌드에서도 `-XX:+UnlockDiagnosticVMOptions`를 주면 쓸 수 있다.

## 마무리

EA 자체는 단순한 질문 하나에서 출발한다. "이 객체, 밖으로 나가나?" 나가지 않으면 객체를 만들지 않아도 되고 lock도 걸지 않아도 된다. 다만 그 답을 얻으려면 인라이닝이 먼저 충분히 되어 있어야 하고, 답을 얻은 뒤에는 메모리 그래프를 객체별로 다시 짜야 한다. 그래서 EA는 C2에서 가장 손이 많이 가는 단계 중 하나이고, 앞뒤 단계와 얽혀 있어서 버그가 나면 찾기도 어렵다.

평소에 Java 코드를 쓸 때 기억할 만한 건 두 가지 정도다.

- 짧게 쓰고 버리는 작은 객체는 생각보다 싸다. 인라인만 되면 C2가 없애 준다.
- 성능 측정에서 할당이 예상보다 많다면, EA가 포기한 경우인지 의심해 볼 만하다. 인라인이 안 됐거나, 분기에서 객체가 합쳐졌거나, 배열이 크거나, 객체가 실제로 밖으로 나가고 있을 수 있다.

## 참고

- Jong-Deok Choi et al., ["Escape Analysis for Java"](https://doi.org/10.1145/320384.320386), OOPSLA 1999
  - 정리: [자바 탈출 분석 정리](https://dev-jonghoonpark.github.io/public/2184a023-99b7-42d0-a033-5b1d9f403fb6/)
- `src/hotspot/share/opto/escape.hpp`, `escape.cpp`: C2 EA 구현 (`ConnectionGraph`)
- `src/hotspot/share/opto/macro.cpp`: 할당/lock 제거 (`PhaseMacroExpand`)
- `src/hotspot/share/ci/bcEscapeAnalyzer.cpp`: 바이트코드 기반 인자 탈출 분석
- [JDK-8287061: Support for rematerializing scalar replaced objects participating in allocation merges](https://bugs.openjdk.org/browse/JDK-8287061) (`ReduceAllocationMerges`)
- [JDK-8375442: C2: Notify nodes that inspect the graph deeply of changes far away during IGVN](https://bugs.openjdk.org/browse/JDK-8375442) (`UseDeepIGVNRevisit`)
- [JDK-8399085: C2: EA loses alias information in chained arraycopy operations](https://bugs.openjdk.org/browse/JDK-8399085)

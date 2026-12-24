---
layout: "post"
title: "Gmail 상단의 Unsubscribe 버튼은 어떻게 뜨는 걸까"
description: "우버 프로모션 메일을 열었더니 Gmail 상단에 Unsubscribe 버튼이 떠 있었다. 어떻게 띄운 건지 궁금해서 찾아보니 RFC 8058에 정의된 List-Unsubscribe, List-Unsubscribe-Post 헤더 덕분이었다."
categories:
  - "개발"
tags:
  - "Gmail"
  - "Email"
  - "List-Unsubscribe"
  - "RFC 8058"
  - "RFC 2369"
  - "DKIM"
date: "2026-10-27 12:00:00 +0900"
toc: true
image:
  path: "/assets/thumbnails/2026-10-27-gmail-one-click-unsubscribe.jpg"
---

## 들어가며

우버에서 프로모션 메일이 왔다. 열어보니 보낸 사람 옆에 `Unsubscribe` 버튼이 떠 있었다.

![Gmail에서 본 우버 프로모션 메일](/assets/images/2026-10-27-gmail-one-click-unsubscribe/uber-promotion-email.png)
<small>보낸 사람 오른쪽에 Unsubscribe 버튼이 보인다</small>

보통 수신 거부 링크는 메일 맨 아래 작은 글씨로 숨어 있다. 그런데 이 버튼은 메일 본문이 아니라 Gmail UI에 붙어 있다. 우버는 이걸 어떻게 띄운 걸까 궁금해져서 찾아보게 되었다.

## RFC 8058

해당 기능을 검색해보니 다음과 같은 글을 찾을 수 있었다. [How does the Gmail unsubscribe button work?](https://acritelli.medium.com/how-does-the-gmail-unsubscribe-button-work-884276385c04)

이 글을 읽어보니 [RFC 8058 — Signaling One-Click Functionality for List Email Headers](https://www.rfc-editor.org/rfc/rfc8058.html)를 준수하면 Gmail에서는 상단에 Unsubscribe 버튼을 띄워준다는 것을 알 수 있었다.

RFC 8058의 요약은 이렇다.

> This document describes a method for signaling a one-click function for the List-Unsubscribe email header field.
>
> (이 문서는 이메일 헤더의 List-Unsubscribe 필드에 원클릭 기능이 있음을 알리는 방법을 설명한다.)

간단히 말하면 특수한 이메일 헤더를 넣어서 클릭 한 번으로 구독을 취소할 수 있게 해준다는 것이다. 이메일에도 HTTP 요청처럼 화면에 보이지 않는 헤더가 있고 거기에 여러 중요한 정보가 담긴다. Gmail은 그 헤더를 읽고 Unsubscribe 버튼을 띄운다.

## 필요한 헤더 두 개

RFC 8058이 요구하는 헤더는 두 개다.

```
List-Unsubscribe: <https://example.com/unsubscribe/opaquepart>
List-Unsubscribe-Post: List-Unsubscribe=One-Click
```

`List-Unsubscribe`는 RFC 8058에서 새로 생긴 헤더가 아니다. 1998년에 나온 [RFC 2369](https://www.rfc-editor.org/rfc/rfc2369.html)에 이미 정의되어 있었고 구독 취소용 URI(`mailto:`나 `https:`)를 담는다. RFC 8058은 여기에 `List-Unsubscribe-Post` 헤더를 더해서 "이 URI에 POST 요청 한 번만 보내면 구독이 취소된다"는 신호를 준다.

### 왜 POST인가

예전에는 `List-Unsubscribe`에 들어 있는 URL로 GET 요청을 보내는 방식이 흔했다. 문제는 메일 보안 솔루션이나 스팸 필터가 메일 안의 링크를 미리 열어보는 경우가 많다는 것이다. GET 한 번으로 구독이 취소되면 사용자가 아무것도 안 했는데 구독이 풀려버린다.

이를 피하려고 발신자들은 GET 요청에는 "구독을 취소하시겠습니까?" 같은 확인 페이지만 보여주고 사용자가 그 페이지에서 버튼을 눌러야 취소되도록 바꾸었다. 오작동은 막았지만 대신 클릭 한 번으로 끝나지 않게 되었다.

RFC 8058은 `List-Unsubscribe`를 버리지 않고 같은 URL의 동작을 HTTP 메서드에 따라 나누는 쪽을 택했다.

- GET: 지금까지처럼 확인 페이지를 보여준다. 이것만으로는 구독이 취소되지 않는다.
- POST: 추가 확인 없이 바로 구독을 취소한다.

링크를 미리 열어보는 솔루션은 GET만 보내기 때문에 POST에서만 취소되게 해두면 오작동이 생기지 않는다. `List-Unsubscribe-Post` 헤더가 없는 메일이라면 메일 클라이언트는 POST를 보내지 않고 예전처럼 링크를 브라우저로 열거나 `mailto:` 주소로 메일을 보낸다.

대신 RFC 8058은 수신자 쪽(메일 클라이언트)이 사용자 동의 없이 POST를 보내면 안 된다고 정해두었다. 사용자가 버튼을 눌렀을 때만 아래와 같은 POST 요청이 나간다.

```
POST /unsubscribe/opaquepart HTTP/1.1
Host: example.com
Content-Type: application/x-www-form-urlencoded

List-Unsubscribe=One-Click
```

요청 본문은 `List-Unsubscribe-Post` 헤더 값을 그대로 쓴다. `multipart/form-data`나 `application/x-www-form-urlencoded` 중 하나로 보내면 된다.

### 지켜야 할 조건

RFC 8058에서 눈에 띄는 조건들을 정리하면 다음과 같다.

- `List-Unsubscribe`에는 HTTPS URI가 하나 있어야 한다. `mailto:`를 함께 넣는 것은 괜찮다.
- 메일에는 유효한 DKIM 서명이 있어야 하고, `List-Unsubscribe`와 `List-Unsubscribe-Post` 두 헤더 모두 서명 범위(`h=` 태그)에 포함되어야 한다.
- 메일 클라이언트는 요청에 쿠키나 HTTP 인증 정보 같은 컨텍스트를 실어 보내면 안 된다.
- 보내는 쪽은 HTTPS 리다이렉트를 반환하면 안 된다.

쿠키를 보내지 않으니 서버는 누가 구독을 취소하는지 URL만 보고 알아야 한다. 예시의 `opaquepart`처럼 URL 안에 수신자를 식별할 수 있는 값을 넣어두어야 한다는 뜻이다. DKIM 서명을 요구하는 이유도 여기서 나온다. 중간에 누군가 헤더를 바꿔치기하면 엉뚱한 URL로 POST가 날아갈 수 있으니, 이 헤더가 정말 발신자가 넣은 것인지 확인하려는 것이다.

### DKIM 서명이란

DKIM(DomainKeys Identified Mail)은 [RFC 6376](https://www.rfc-editor.org/rfc/rfc6376.html)에 정의된 메일 인증 방식이다. 발신 서버가 메일의 본문과 일부 헤더를 해시한 뒤 개인키로 서명하고 그 결과를 `DKIM-Signature` 헤더에 담아 보낸다.

```
DKIM-Signature: v=1; a=rsa-sha256; d=example.com; s=selector1;
  h=from:to:subject:date:list-unsubscribe:list-unsubscribe-post;
  bh=...; b=...
```

- `d=`: 서명한 도메인
- `s=`: 셀렉터. 공개키를 찾을 때 쓰는 이름이다.
- `h=`: 서명에 포함된 헤더 목록
- `bh=`: 본문의 해시
- `b=`: 서명 값

공개키는 발신 도메인의 DNS에 TXT 레코드로 올려둔다. 위 예시라면 `selector1._domainkey.example.com`이다. 수신 서버는 `d=`와 `s=`로 이 레코드를 조회해 공개키를 얻고 서명을 검증한다. 검증에 성공하면 이 메일은 `example.com`의 개인키를 가진 쪽이 보냈고, 서명된 헤더와 본문이 중간에 바뀌지 않았다는 것을 알 수 있다.

주의할 점은 DKIM이 보호하는 헤더가 `h=`에 나열된 것뿐이라는 점이다. 서명 자체가 유효해도 `List-Unsubscribe`와 `List-Unsubscribe-Post`가 `h=`에 빠져 있으면 두 헤더는 누가 바꿔도 검증에 걸리지 않는다. RFC 8058이 두 헤더를 서명 범위에 넣으라고 따로 요구하는 이유다.

## 헤더를 넣지 않으면 어떻게 될까

Gmail과 Yahoo는 2024년부터 대량 발신자에게 원클릭 구독 취소를 요구하고 있다.

Gmail은 [Email sender guidelines](https://support.google.com/a/answer/81126?hl=en)에서 개인 Gmail 계정으로 하루 5,000통 이상 보내는 발신자를 대량 발신자로 보고 마케팅 메일과 구독 메일에 원클릭 구독 취소를 지원하도록 했다. 가이드라인은 2024년 2월 1일부터 적용되었고, 이미 본문에 수신 거부 링크를 넣고 있던 발신자에게는 2024년 6월 1일까지 시간을 주었다. 비밀번호 재설정이나 예약 확인 같은 트랜잭션 메일은 대상이 아니다.

그러면 지키지 않으면 어떻게 될까. [Email sender guidelines FAQ](https://support.google.com/a/answer/14229414?hl=en)에 따르면 가이드라인 전반을 지키지 않은 메일은 거부되거나 스팸함으로 갈 수 있다. 다만 원클릭 구독 취소 하나만 빠진 경우에는 조금 다르다.

- 원클릭 구독 취소가 없다는 이유만으로 메일을 자동으로 거부하거나 스팸 처리하지는 않는다.
- 대신 메일 전달에 문제가 생겼을 때 Google에 요청할 수 있는 지원(mitigation)을 받을 수 없다. 원클릭 구독 취소를 포함한 모든 요구사항을 지킨 대량 발신자만 대상이다.
- 구독 취소 요청을 48시간 안에 처리하지 않는 경우도 똑같이 취급한다.
- 구독을 쉽게 취소할 수 없는 메일은 수신자가 스팸으로 신고할 가능성이 높다. 스팸 신고율이 0.3%를 넘으면 역시 지원을 받을 수 없다.

당장 메일이 막히지는 않지만, 스팸 신고가 쌓여 전달률이 떨어졌을 때 손쓸 방법이 없어지는 셈이다. Google은 2025년 11월부터 가이드라인을 지키지 않는 메일에 대한 단속을 강화하고 있다고 밝혔다.

Yahoo도 비슷하다. [Sender Best Practices](https://senders.yahooinc.com/best-practices/)에서 마케팅 메일과 구독 메일에 원클릭 구독 취소를 지원하는 `List-Unsubscribe` 헤더를 넣고 구독 취소 요청을 2일 안에 처리하라고 요구한다. [FAQ](https://senders.yahooinc.com/faqs/)에 따르면 요구사항을 지키지 않은 메일은 스팸함으로 가거나 거부될 수 있다. Gmail과 다른 점은 두 가지다. 대량 발신자의 기준이 되는 발송량을 밝히지 않고, RFC 8058의 POST 방식을 강하게 권장하면서도 `mailto:` 방식을 허용한다.

우버 같은 서비스 메일에서 Unsubscribe 버튼이 자주 보이는 이유도 이 때문일 것이다.

## CRM 서비스를 쓰고 있다면

헤더를 넣고, POST를 받을 엔드포인트를 만들고, DKIM 서명 범위까지 챙기려면 할 일이 꽤 많다. 하지만 CRM 서비스로 메일을 보내고 있다면 직접 구현하지 않아도 될 것이다. Braze를 예로 살펴보았다.

Braze는 [Email preferences](https://www.braze.com/docs/user_guide/administer/global/workspace_settings/email_preferences/) 문서에서 RFC 8058 방식의 원클릭 구독 취소를 지원한다고 밝히고 있다. 대시보드의 Settings > Workspace Settings > Email Preferences에서 아래 설정을 켜면 된다.

> Include a one-click list-unsubscribe (mailto and HTTP) email header for emails sent to subscribed or opted-in users.

이 설정을 켜두면 Braze가 마케팅 메일과 프로모션 메일에 원클릭 구독 취소 헤더를 자동으로 넣어준다.

- 기본 옵션을 쓰면 POST를 받는 엔드포인트도 Braze가 제공한다. 요청이 들어오면 해당 사용자의 이메일 구독 상태가 unsubscribed로 바뀐다.
- 워크스페이스 기본 설정을 따르는 경우 트랜잭션으로 분류된 캠페인에는 헤더를 넣지 않는다. Gmail과 Yahoo의 요구사항과 같은 기준이다.
- 메시지마다 설정을 바꿀 수 있다. 특정 구독 그룹만 취소되게 하거나, 직접 만든 엔드포인트를 지정하거나, 헤더를 아예 빼는 것도 가능하다.

직접 만든 엔드포인트를 지정할 때의 조건도 문서에 적혀 있는데, 앞에서 본 RFC 8058의 조건과 같다. URL은 `https://`로 시작해야 하고, POST 요청을 처리할 수 있어야 하며, 리다이렉트를 반환하면 안 된다. 랜딩 페이지로 연결되는 링크는 RFC 8058을 준수하지 않는다고도 명시하고 있다.

한 가지 알아둘 점은 헤더를 넣었다고 Unsubscribe 버튼이 항상 뜨는 것은 아니라는 점이다. Braze 문서는 버튼 노출이 결국 발신자 평판에 달려 있고, 새로 메일을 보내기 시작했거나 평판이 낮은 발신자에게는 버튼이 표시되지 않을 수 있다고 설명한다.

## 참고

- [How does the Gmail unsubscribe button work?](https://acritelli.medium.com/how-does-the-gmail-unsubscribe-button-work-884276385c04)
- [RFC 8058 — Signaling One-Click Functionality for List Email Headers](https://www.rfc-editor.org/rfc/rfc8058.html)
- [RFC 2369 — The Use of URLs as Meta-Syntax for Core Mail List Commands and their Transport through Message Header Fields](https://www.rfc-editor.org/rfc/rfc2369.html)
- [RFC 6376 — DomainKeys Identified Mail (DKIM) Signatures](https://www.rfc-editor.org/rfc/rfc6376.html)
- [Email sender guidelines — Google Workspace Admin Help](https://support.google.com/a/answer/81126?hl=en)
- [Email sender guidelines FAQ — Google Workspace Admin Help](https://support.google.com/a/answer/14229414?hl=en)
- [Sender Best Practices — Yahoo Sender Hub](https://senders.yahooinc.com/best-practices/)
- [FAQs — Yahoo Sender Hub](https://senders.yahooinc.com/faqs/)
- [Email preferences — Braze Docs](https://www.braze.com/docs/user_guide/administer/global/workspace_settings/email_preferences/)

---
layout: post
title: "PL Lab, Compiler Lab: 프로그래밍 언어론과 컴파일러 학습 페이지"
description: "Sebesta의 Concepts of Programming Languages와 Dragon Book(Compilers: Principles, Techniques, and Tools)을 공부하려고 만들어 둔 학습 페이지 두 개를 블로그에 연결해 둔다."
categories: ["스터디-컴파일러", "스터디-CS"]
tags: [프로그래밍 언어론, 컴파일러, Sebesta, Dragon Book, 스터디]
date: 2026-12-14 00:00:00 +0900
image:
  path: "/assets/thumbnails/2026-12-14-PL-Lab-Compiler-Lab.jpg"
---

프로그래밍 언어론과 컴파일러를 공부하려고 학습 페이지를 두 개 만들어 두었다. 따로 두면 잊어버리기 쉬워서 블로그에도 연결해 둔다.

- [PL Lab — 직접 눌러 보며 배우는 프로그래밍 언어론](https://dev-jonghoonpark.github.io/concepts-of-programming-languages/)
- [Compiler Lab — 직접 눌러 보며 배우는 compiler](https://dev-jonghoonpark.github.io/introduction-to-compiler/)

두 페이지 모두 책의 장 구성을 따라가며 핵심 개념을 요약한 학습 노트다. 장마다 인터랙티브 위젯과 퀴즈, 핵심 정리가 있고, 진도는 브라우저에 저장된다. 세부 내용과 연습문제는 원서를 보면 된다.

## PL Lab

Robert W. Sebesta의 *Concepts of Programming Languages* (12판)를 따라간다. 전체 16장이다.

- 1~4장: 언어 개요와 역사, syntax와 semantics, lexical·syntax analysis
- 5~12장: names·bindings·scopes, data types, 제어 구조, subprogram, ADT, OOP
- 13~16장: concurrency, exception handling, functional·logic programming

## Compiler Lab

Aho, Lam, Sethi, Ullman의 *Compilers: Principles, Techniques, and Tools* (2판), 일명 Dragon Book을 따라간다. 전체 12장이다.

- 1~2장: 컴파일러 개관, 작은 프론트엔드 만들기
- 3~8장: lexical analysis부터 코드 생성까지 컴파일러 단계 순서대로
- 9~12장: 최적화와 병렬성

## 같이 보면 좋은 부분

언어론은 언어가 왜 그렇게 생겼는지를, 컴파일러는 그 언어를 어떻게 구현하는지를 다룬다. 그래서 겹치는 장이 몇 군데 있다.

| PL Lab | Compiler Lab |
| --- | --- |
| 3~4장 Syntax, Lexical·Syntax Analysis | 2~5장 Syntax-Directed Translator, Lexical·Syntax Analysis |
| 5장 Names, Bindings, Scopes | 7장 Run-Time Environments |
| 6장 Data Types | 6장 Intermediate-Code Generation (타입 검사) |
| 9~10장 Subprogram과 그 구현 | 7장 Run-Time Environments |

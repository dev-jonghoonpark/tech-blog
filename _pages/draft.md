---
layout: page
title: Drafts
permalink: /draft
sitemap: false
noindex: true
---

{% comment %}
`draft: true`인 글 목록. _plugins/draft_posts.rb가 이 글들을 site.posts에서 빼서
draft_posts 컬렉션에 넣는다. 네비게이션에는 넣지 않고, robots.txt와 noindex로 수집을 막는다.
{% endcomment %}
{% assign drafts = site.draft_posts | sort: "date" | reverse %}
{% if drafts.size > 0 %}
<ul>
  {% for post in drafts %}
  <li><a href="{{ post.url }}">{{ post.title }}</a> · {{ post.date | date: "%Y-%m-%d" }}</li>
  {% endfor %}
</ul>
{% else %}
<p>초안이 없습니다.</p>
{% endif %}

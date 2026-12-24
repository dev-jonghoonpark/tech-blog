#!/usr/bin/env python3
"""글 썸네일(og:image, 1200x630 JPG)을 만든다.

front matter에 image가 없는 글마다 assets/thumbnails/<글 파일명>.jpg를 만들고
front matter에 image.path를 넣는다. 이미 파일이 있으면 그리지 않고 연결만 한다.

    python3 -m venv /tmp/thumbvenv && /tmp/thumbvenv/bin/pip install pillow pyyaml
    /tmp/thumbvenv/bin/python _tools/thumbnail.py            # image 없는 글 전부
    /tmp/thumbvenv/bin/python _tools/thumbnail.py --force _posts/글.md   # 다시 그리기

Chromium이 필요하다. CHROME 환경변수로 경로를 주거나, 없으면 Playwright 캐시에서 찾는다.
폰트는 Pretendard(시스템에 설치돼 있어야 한다).
"""
import glob
import hashlib
import html
import io
import math
import os
import random
import re
import subprocess
import sys
import tempfile

import yaml
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "assets", "thumbnails")

TEMPLATE = """<!doctype html><meta charset="utf-8">
<style>
  * { margin: 0; box-sizing: border-box; }
  body { width: 1200px; height: 630px; overflow: hidden; color: #fff;
    font-family: Pretendard, sans-serif; word-break: keep-all;
    background: radial-gradient(1100px 700px at 18% 12%, #272c63 0%, #171a3d 45%, #0a0c1c 100%); }
  svg { position: absolute; right: 0; top: 0; }
  main { position: absolute; left: 82px; top: 0; width: __WIDTH__px; height: 630px;
    display: flex; flex-direction: column; justify-content: center; padding-bottom: 24px; }
  .kicker { font-size: 26px; font-weight: 600; color: #c7d2fe; display: flex; align-items: center; margin-bottom: 22px; }
  .kicker::before { content: ""; width: 12px; height: 12px; border-radius: 50%; background: #4f9cf9; margin-right: 12px; }
  h1 { font-weight: 700; line-height: 1.12; letter-spacing: -0.02em; }
  h2 { font-weight: 600; line-height: 1.3; margin-top: 22px; }
  .bar { width: 96px; height: 5px; border-radius: 3px; background: #4f9cf9; margin: 34px 0 26px; }
  .tags { font-size: 26px; color: #a5b4d4; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .site { position: absolute; right: 82px; bottom: 50px; font-size: 24px; font-weight: 600; color: #a5b4d4; }
</style>
__GRAPH__
<main>
  <div class="kicker">__KICKER__</div>
  <h1 id="head">__HEAD__</h1>
  __SUB__
  <div class="bar"></div>
  <div class="tags">__TAGS__</div>
</main>
<div class="site">jonghoonpark.com</div>
<script>
  /* 줄 수 제한 안에 들어올 때까지 글자 크기를 줄인다. */
  function fit(el, start, min, lines) {
    if (!el) return;
    var size = start;
    el.style.fontSize = size + "px";
    while (size > min && el.getBoundingClientRect().height > size * parseFloat(getComputedStyle(el).lineHeight) / size * lines + 2) {
      size -= 2;
      el.style.fontSize = size + "px";
    }
  }
  fit(document.getElementById("head"), __HEAD_SIZE__, 48, 2);
  fit(document.getElementById("sub"), 42, 30, 2);
</script>
"""


def find_chrome():
    if os.environ.get("CHROME"):
        return os.environ["CHROME"]
    found = sorted(glob.glob(os.path.expanduser("~/.cache/ms-playwright/chromium-*/chrome-linux/chrome")))
    if not found:
        sys.exit("Chromium을 찾지 못했습니다. CHROME 환경변수로 경로를 지정하세요.")
    return found[-1]


def graph_svg(seed):
    """글마다 모양이 다른 점-선 장식. 같은 글이면 항상 같은 모양이 나온다."""
    rnd = random.Random(seed)
    cx, cy = 960, 300
    nodes = [(cx + rnd.randint(-40, 40), cy + rnd.randint(-40, 40), rnd.choice([9, 11]))]
    count = rnd.randint(7, 9)
    for i in range(count):
        angle = 2 * math.pi * i / count + rnd.uniform(-0.25, 0.25)
        radius = rnd.uniform(150, 255)
        nodes.append((cx + radius * math.cos(angle), cy + radius * math.sin(angle) * 0.95, rnd.choice([5, 6, 8])))
    edges = set()
    for i in range(1, len(nodes)):
        edges.add((i, i % count + 1))
        if rnd.random() < 0.55:
            edges.add((0, i))
    parts = ['<svg width="1200" height="630" viewBox="0 0 1200 630">']
    for a, b in sorted(edges):
        parts.append('<line x1="%.0f" y1="%.0f" x2="%.0f" y2="%.0f" stroke="#8b93c4" stroke-opacity=".28" stroke-width="1.5"/>'
                     % (nodes[a][0], nodes[a][1], nodes[b][0], nodes[b][1]))
    for x, y, r in nodes:
        parts.append('<circle cx="%.0f" cy="%.0f" r="%d" fill="#4a5080" fill-opacity=".75"/>' % (x, y, r))
    parts.append("</svg>")
    return "".join(parts)


def split_title(title, data):
    """제목을 (작은 머리말, 큰 제목, 부제)로 나눈다."""
    tags = [str(t) for t in (data.get("tags") or [])]
    categories = [str(c) for c in (data.get("categories") or [])]
    kicker = tags[0] if tags else (categories[0] if categories else "Tech")

    m = re.match(r"^((?:JDK-\d+)(?:\s*/\s*JDK-\d+)*)\s*([^:]*):\s*(.+)$", title)
    if m:
        return ("OpenJDK " + m.group(2).strip()).strip(), m.group(1), m.group(3)
    for sep in (": ", " – ", " — "):
        if sep in title:
            head, sub = title.split(sep, 1)
            return kicker, head.strip(), sub.strip()
    m = re.match(r"^(.+?)\s*\(([^()]+)\)$", title)
    if m and len(m.group(1)) >= 6:
        return kicker, m.group(1), m.group(2)
    return kicker, title, ""


def render(post_path, data, out_path, chrome):
    kicker, head, sub = split_title(str(data["title"]), data)
    tags = [str(t) for t in (data.get("tags") or [])]
    tags = [t for t in tags if t != kicker][:4]
    long_text = len(head) > 14 or bool(sub)
    page = (TEMPLATE
            .replace("__WIDTH__", "1010" if long_text else "720")
            .replace("__GRAPH__", graph_svg(os.path.basename(post_path)))
            .replace("__KICKER__", html.escape(kicker))
            # "JDK-1234567"이 하이픈에서 줄바꿈되지 않게 한다.
            .replace("__HEAD__", re.sub(r"(JDK-\d+)", r'<span style="white-space:nowrap">\1</span>', html.escape(head)))
            .replace("__HEAD_SIZE__", "112" if len(head) <= 14 else "76")
            .replace("__SUB__", '<h2 id="sub">%s</h2>' % html.escape(sub) if sub else "")
            .replace("__TAGS__", html.escape(" · ".join(tags))))
    with tempfile.TemporaryDirectory() as tmp:
        src, png = os.path.join(tmp, "t.html"), os.path.join(tmp, "t.png")
        with open(src, "w", encoding="utf-8") as f:
            f.write(page)
        subprocess.run([chrome, "--headless=old", "--no-sandbox", "--hide-scrollbars", "--window-size=1200,630",
                        "--screenshot=" + png, "file://" + src],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        Image.open(png).convert("RGB").save(out_path, "JPEG", quality=88, optimize=True)


def main():
    args = sys.argv[1:]
    force = "--force" in args
    paths = [a for a in args if a != "--force"] or sorted(glob.glob(os.path.join(ROOT, "_posts", "*.md")))
    chrome = find_chrome()
    for path in paths:
        text = io.open(path, encoding="utf-8").read()
        m = re.match(r"^---\n(.*?)\n---\n", text, flags=re.S)
        if not m:
            continue
        data = yaml.safe_load(m.group(1)) or {}
        if data.get("image") and not force:
            continue
        name = os.path.splitext(os.path.basename(path))[0]
        out = os.path.join(OUT_DIR, name + ".jpg")
        if force or not os.path.exists(out):
            render(path, data, out, chrome)
            print("made  ", os.path.relpath(out, ROOT))
        if not data.get("image"):
            front = m.group(1) + '\nimage:\n  path: "/assets/thumbnails/%s.jpg"' % name
            io.open(path, "w", encoding="utf-8").write("---\n" + front + "\n---\n" + text[m.end():])
            print("linked", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()

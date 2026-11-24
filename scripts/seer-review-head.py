#!/usr/bin/env python3
"""Print the test fixture's review head from desk/app/seer/index.hoon.

The desk emits its HTML manx through en-xml:html: no doctype, ` />` for
empty void elements, explicit end tags for scripts, and raw script/style text.
Usage: python3 scripts/seer-review-head.py <srrs> > App/SeerTestSupport/seer-review-head.html
"""
import re
import sys
from pathlib import Path
from textwrap import dedent

source = (Path(sys.argv[1]) / 'desk/app/seer/index.hoon').read_text()
head = source.split('  ++  document\n', 1)[1].split('      ;body\n', 1)[0]
blocks = re.findall(r"(?ms)^\s*;(script|style):'''\n(.*?)^\s*'''\s*$", head)
assert [tag for tag, _ in blocks] == ['script', 'style', 'style', 'style']
start = ('<html><head><meta charset="utf-8" />'
         '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover" />'
         '<meta name="theme-color" content="#f7f7f6" media="(prefers-color-scheme: light)" />'
         '<meta name="theme-color" content="#111110" media="(prefers-color-scheme: dark)" />'
         '<link rel="icon" type="image/png" href="/apps/seer/tile.png" />'
         '<title>Seer</title><script src="/apps/seer/htmx-min.js"></script>')
sys.stdout.write(start + ''.join(f'<{tag}>{dedent(text).rstrip()}</{tag}>' for tag, text in blocks) + '</head>')

#!/usr/bin/env python3
"""Print 'x y' for the first big clickable photo tile in a uiautomator dump."""
import re
import sys
import xml.etree.ElementTree as ET

try:
    tree = ET.parse(sys.argv[1])
except Exception:
    print('')
    raise SystemExit

for node in tree.iter('node'):
    desc = (node.get('content-desc') or '')
    if node.get('clickable') != 'true':
        continue
    low = desc.lower()
    if not ('photo' in low or 'image' in low or 'video' in low):
        continue
    m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', node.get('bounds') or '')
    if not m:
        continue
    x1, y1, x2, y2 = map(int, m.groups())
    if x2 - x1 > 100 and y2 - y1 > 100:
        print('%d %d' % ((x1 + x2) // 2, (y1 + y2) // 2))
        raise SystemExit
print('')

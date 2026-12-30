#!/usr/bin/env bash
# Quran 8.4 tap proof: does the next-surah button actually advance playback, and
# does previous bring it back?
#
# It does not hardcode coordinates. It dumps the accessibility tree, prints every
# clickable node with its bounds, taps the node whose label looks like "next"
# (Arabic or English), then reads the app's own saved state to see whether the
# surah index moved. If nothing labelled is found it prints the tree and the
# screenshot so the next attempt can be aimed properly instead of guessed.
set -x

PKG=com.instinct.quran2
DATA=/data/data/$PKG
mkdir -p shots

curl -sSL "$APK_URL" -o /tmp/quran.apk
ls -l /tmp/quran.apk

adb wait-for-device
adb root >/dev/null 2>&1 || true
sleep 6
adb wait-for-device
adb install -r -g /tmp/quran.apk 2>&1 | tail -3

prefs() {
  for f in quran read dl selfcheck; do
    echo "--- prefs $f ---"
    adb shell "cat $DATA/shared_prefs/$f.xml" 2>&1
  done
}

dump_ui() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml shots/ui-$1.xml >/dev/null 2>&1
  echo "===== UI TREE ($1) ====="
  cat shots/ui-$1.xml 2>/dev/null
}

adb shell am force-stop $PKG
adb shell pm clear $PKG >/dev/null 2>&1 || true
adb shell am start -W -n $PKG/$PKG.MainActivity >/dev/null 2>&1 || true
echo "waiting for playback to start"
sleep 25
adb exec-out screencap -p > shots/quran-before.png || true
prefs
dump_ui before

# every clickable node, with bounds, so a tap can be aimed from evidence
python3 - <<'PY'
import re, xml.etree.ElementTree as ET
try:
    tree = ET.parse('shots/ui-before.xml')
except Exception as e:
    print("no tree:", e); raise SystemExit(0)
nodes = []
for n in tree.iter('node'):
    if n.get('clickable') == 'true' or n.get('long-clickable') == 'true':
        b = n.get('bounds') or ''
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b)
        if not m: continue
        x1, y1, x2, y2 = map(int, m.groups())
        nodes.append({
            'text': (n.get('text') or '').strip(),
            'desc': (n.get('content-desc') or '').strip(),
            'cls': n.get('class') or '',
            'cx': (x1 + x2) // 2, 'cy': (y1 + y2) // 2,
            'w': x2 - x1, 'h': y2 - y1,
        })
print("CLICKABLE_NODES", len(nodes))
for i, n in enumerate(nodes):
    print(f"  [{i}] cx={n['cx']} cy={n['cy']} {n['w']}x{n['h']} cls={n['cls']} text={n['text']!r} desc={n['desc']!r}")
open('shots/nodes.txt', 'w').write("\n".join(
    f"{i}\t{n['cx']}\t{n['cy']}\t{n['text']}\t{n['desc']}" for i, n in enumerate(nodes)))

NEXT_WORDS = ['بعد', 'تالي', 'التالي', 'next']
PREV_WORDS = ['قبل', 'سابق', 'السابق', 'prev']
def pick(words):
    for i, n in enumerate(nodes):
        blob = (n['text'] + ' ' + n['desc']).lower()
        if any(w in blob for w in words):
            return n
    return None
nxt, prv = pick(NEXT_WORDS), pick(PREV_WORDS)
print("NEXT_NODE", nxt)
print("PREV_NODE", prv)
open('shots/pick.txt', 'w').write(f"{nxt['cx'] if nxt else 0} {nxt['cy'] if nxt else 0} {prv['cx'] if prv else 0} {prv['cy'] if prv else 0}")
PY

read -r NX NY PX PY < shots/pick.txt 2>/dev/null || { NX=0; NY=0; PX=0; PY=0; }
echo "tap targets: next=($NX,$NY) prev=($PX,$PY)"

if [ "$NX" != "0" ]; then
  adb shell input tap $NX $NY
  sleep 4
  adb exec-out screencap -p > shots/quran-after-next.png || true
  echo "===== after NEXT ====="
  prefs
  dump_ui after-next
fi

if [ "$PX" != "0" ]; then
  adb shell input tap $PX $PY
  sleep 4
  adb exec-out screencap -p > shots/quran-after-prev.png || true
  echo "===== after PREV ====="
  prefs
fi

echo "===== logcat (quran only) ====="
adb logcat -d -t 400 2>/dev/null | grep -i -E "quran|ExoPlayer|MediaPlayer|surah|سورة" | tail -60

git config user.email "instinct@localhost"
git config user.name "instinct"
git add shots || true
git commit -m "quran tap proof" || true
git push || true

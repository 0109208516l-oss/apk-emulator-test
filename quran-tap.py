import re
import subprocess
import sys
import time

PKG = "com.instinct.quran2"
FATIHA = "الفاتحة"
BAQARA = "البقرة"
ALNAS = "الناس"


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def prefs(tag):
    print(f"===== PREFS {tag} =====")
    for f in ["quran", "read", "dl", "selfcheck"]:
        print(f"--- {f} ---")
        print(sh(f"adb shell cat /data/data/{PKG}/shared_prefs/{f}.xml"))


def shot(tag):
    sh(f"adb exec-out screencap -p > shots/{tag}.png")


def media():
    """What the player is actually doing, from the media session — the UI clock is
    a custom-drawn view and does not reliably reach the accessibility tree."""
    out = sh("adb shell dumpsys media_session")
    pos = None
    state = None
    m = re.search(r"state=PlaybackState \{state=(\d+), position=(\d+)", out)
    if m:
        state, pos = int(m.group(1)), int(m.group(2))
    title = ""
    for line in out.splitlines():
        if "metadata" in line.lower() and ("=" in line):
            for name in (FATIHA, BAQARA, ALNAS):
                if name in line:
                    title = name
    if not title:
        # the bluetooth wrapper logs the title on every update
        log = sh("adb logcat -d -t 300 2>/dev/null | grep -i 'trySendMediaUpdate' | tail -1")
        for name in (FATIHA, BAQARA, ALNAS):
            if name in log:
                title = name
    return state, pos, title


def tap_desc(word):
    """Find a control by its content description OR its visible text — the repair
    chip carries its label as text, the transport buttons as content descriptions."""
    sh("adb shell uiautomator dump /sdcard/ui.xml")
    sh("adb pull /sdcard/ui.xml shots/ui-tap.xml")
    xml = sh("cat shots/ui-tap.xml")
    for node in re.finditer(r"<node[^>]*>", xml):
        tag = node.group(0)
        if 'clickable="true"' not in tag and 'Button' not in tag:
            continue
        label = ""
        for attr in ("content-desc", "text"):
            m = re.search(attr + r'="([^"]*)"', tag)
            if m and m.group(1).strip():
                label = m.group(1)
                break
        if not label or word not in label:
            continue
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        cx, cy = (x1 + x2) // 2, (y1 + y2) // 2
        print(f"TAP {label!r} at ({cx},{cy})")
        sh(f"adb shell input tap {cx} {cy}")
        return True
    print(f"no node with {word!r} found")
    return False


print("############ PHASE 0: wait for the player to be running ############")
prefs("t0")
shot("quran-t0")

state = pos = None
title = ""
deadline = time.time() + 180
while time.time() < deadline:
    state, pos, title = media()
    print(f"media state={state} pos={pos} title={title!r}")
    if pos and pos > 3000:
        break
    if state != 3:
        tap_desc("تشغيل")
    time.sleep(10)

if not pos or pos <= 3000:
    print("PLAYER NEVER RAN — no position reported by the media session")
    prefs("no-playback")
    sys.exit(2)

print(f"PLAYER RUNNING pos={pos}ms title={title!r}")

print("############ PHASE 1: auto-advance, no input ############")
start_title = title
start_pos = pos
time.sleep(65)
state2, pos2, title2 = media()
print(f"after 65s: state={state2} pos={pos2}ms title={title2!r}")
prefs("after-auto")
shot("quran-after-auto")
if title2 and start_title and title2 != start_title:
    print(f"AUTO_ADVANCE PASS {start_title} -> {title2}")
elif pos2 and pos2 > start_pos:
    print(f"AUTO_ADVANCE INCONCLUSIVE title stayed {title2!r} but position moved {start_pos} -> {pos2}")
else:
    print("AUTO_ADVANCE FAIL: position did not move")

print("############ PHASE 2: manual buttons ############")
tap_desc("التالي")
time.sleep(6)
st, ps, ti = media()
prefs("after-next")
shot("quran-after-next")
print(f"AFTER_NEXT state={st} pos={ps} title={ti!r}")

tap_desc("السابق")
time.sleep(6)
st, ps, ti = media()
prefs("after-prev")
shot("quran-after-prev")
print(f"AFTER_PREV state={st} pos={ps} title={ti!r}")

print("############ PHASE 3: the repair button reaches the server ############")
if tap_desc("إصلاح"):
    time.sleep(10)
    prefs("after-repair")
    shot("quran-after-repair")
    st, ps, ti = media()
    print(f"AFTER_REPAIR state={st} pos={ps} title={ti!r}")
else:
    print("no repair button found")

print("DONE")

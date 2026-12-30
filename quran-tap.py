import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "com.instinct.quran2"
FATIHA = "الفاتحة"
BAQARA = "البقرة"


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def prefs(tag):
    print(f"===== PREFS {tag} =====")
    for f in ["quran", "read", "dl", "selfcheck"]:
        print(f"--- {f} ---")
        print(sh(f"adb shell cat /data/data/{PKG}/shared_prefs/{f}.xml"))


def tree(tag):
    sh("adb shell uiautomator dump /sdcard/ui.xml")
    sh(f"adb pull /sdcard/ui.xml shots/ui-{tag}.xml")
    try:
        return ET.parse(f"shots/ui-{tag}.xml")
    except Exception as e:
        print("no tree:", e)
        return None


def texts(tag):
    t = tree(tag)
    if t is None:
        return []
    out = []
    for n in t.iter("node"):
        for key in ("text", "content-desc"):
            v = (n.get(key) or "").strip()
            if v:
                out.append(v)
    return out


def clickables(tag):
    t = tree(tag)
    if t is None:
        return []
    out = []
    for n in t.iter("node"):
        if n.get("clickable") != "true" and n.get("long-clickable") != "true":
            continue
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds") or "")
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        out.append({
            "text": (n.get("text") or "").strip(),
            "desc": (n.get("content-desc") or "").strip(),
            "cx": (x1 + x2) // 2,
            "cy": (y1 + y2) // 2,
        })
    return out


def shot(tag):
    sh(f"adb exec-out screencap -p > shots/{tag}.png")


def clocks(txts):
    return [x for x in txts if re.fullmatch(r"\d+:\d\d", x)]


def secs(hhmm):
    try:
        a, b = hhmm.split(":")
        return int(a) * 60 + int(b)
    except Exception:
        return 0


def which_surah(txts):
    for name in (FATIHA, BAQARA, "آل عمران", "الناس"):
        if name in txts:
            return name
    return "?"


def tap_play():
    for n in clickables("poll"):
        blob = (n["text"] + " " + n["desc"]).lower()
        if "تشغيل" in blob or "play" in blob:
            print(f"TAP play at ({n['cx']},{n['cy']})")
            sh(f"adb shell input tap {n['cx']} {n['cy']}")
            return True
    return False


print("############ PHASE 0: wait until it is really playing ############")
prefs("t0")
t0 = texts("t0")
shot("quran-t0")
s0 = which_surah(t0)
print(f"START {s0} clocks={clocks(t0)}")

started = False
pos = 0
tapped = False
deadline = time.time() + 180
while time.time() < deadline:
    c = clocks(texts("poll"))
    pos = secs(c[0]) if c else 0
    print(f"poll clocks={c} pos={pos}s")
    if pos > 0:
        started = True
        break
    if not tapped:
        tapped = tap_play()
    time.sleep(10)

print(f"PLAYBACK_STARTED {started} pos={pos}s")
if not started:
    print("PLAYBACK NEVER STARTED in 180s — this emulator could not download/play the file, "
          "so auto-advance cannot be judged from this run")
    prefs("no-playback")
    shot("quran-no-playback")
    sys.exit(2)

print("############ PHASE 1: auto-advance, no input for 65s ############")
before = which_surah(texts("pre-auto"))
time.sleep(65)
after_txt = texts("after-auto")
shot("quran-after-auto")
after = which_surah(after_txt)
print(f"AUTO_ADVANCE {before} -> {after} ({'PASS' if after != before else 'FAIL'})")
prefs("after-auto")

print("############ PHASE 2: the manual buttons ############")
nodes = clickables("after-auto")


def pick(words):
    for n in nodes:
        blob = (n["text"] + " " + n["desc"]).lower()
        if any(w.lower() in blob for w in words):
            return n
    return None


nxt, prv = pick(["التالي", "بعد", "next"]), pick(["السابق", "قبل", "prev"])
print("NEXT_NODE", nxt)
print("PREV_NODE", prv)

if nxt:
    print(f"TAP next at ({nxt['cx']},{nxt['cy']})")
    sh(f"adb shell input tap {nxt['cx']} {nxt['cy']}")
    time.sleep(6)
    tn = texts("after-next")
    shot("quran-after-next")
    prefs("after-next")
    print(f"AFTER_NEXT {which_surah(tn)}")

if prv:
    print(f"TAP prev at ({prv['cx']},{prv['cy']})")
    sh(f"adb shell input tap {prv['cx']} {prv['cy']}")
    time.sleep(6)
    tp = texts("after-prev")
    shot("quran-after-prev")
    prefs("after-prev")
    print(f"AFTER_PREV {which_surah(tp)}")

print("DONE")

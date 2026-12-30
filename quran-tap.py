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
    print(f"TEXTS {tag}: " + " | ".join(out))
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
    print(f"CLICKABLE_NODES {len(out)} ({tag})")
    for i, n in enumerate(out):
        print(f"  [{i}] cx={n['cx']} cy={n['cy']} text={n['text']!r} desc={n['desc']!r}")
    return out


def shot(tag):
    sh(f"adb exec-out screencap -p > shots/{tag}.png")


def which_surah(txts):
    for name in (FATIHA, BAQARA, "آل عمران", "الناس"):
        if name in txts:
            return name
    return "?"


def dl_has(n):
    return f"rd:" in sh(f"adb shell cat /data/data/{PKG}/shared_prefs/dl.xml") and f"/{n:03d}" in sh(
        f"adb shell cat /data/data/{PKG}/shared_prefs/dl.xml")


def times(txts):
    out = [x for x in txts if re.fullmatch(r"\d+:\d\d", x)]
    return out


def playing(tag):
    """position seconds from the screen's clock, and whether it is moving"""
    a = times(texts(tag))
    return a


print("############ PHASE 0: make sure playback is actually running ############")
prefs("t0")
t0 = texts("t0")
shot("quran-t0")
s0 = which_surah(t0)
print(f"PLAYING_AT_START {s0} clocks={times(t0)}")

nodes0 = clickables("t0")
play = None
for n in nodes0:
    if "تشغيل" in (n["text"] + " " + n["desc"]) or "play" in (n["text"] + " " + n["desc"]).lower():
        play = n
if play:
    print(f"TAP play at ({play['cx']},{play['cy']})")
    sh(f"adb shell input tap {play['cx']} {play['cy']}")
    time.sleep(8)

c1 = times(texts("t1"))
print(f"CLOCKS after play tap: {c1}")
shot("quran-t1")
started = False
try:
    pos = int(c1[0].split(":")[0]) * 60 + int(c1[0].split(":")[1]) if c1 else 0
    started = pos > 0
except Exception:
    started = False
print(f"PLAYBACK_STARTED {started}")

if not started:
    print("PLAYBACK NEVER STARTED — the emulator has no audio device and the player did not begin; "
          "auto-advance cannot be judged from this run")
    prefs("no-playback")
    sys.exit(2)

print("############ PHASE 1: auto-advance, no taps ############")

print("waiting 65s with no input at all (Al-Fatiha is 0:44)")
time.sleep(65)
prefs("after-auto")
t1 = texts("after-auto")
shot("quran-after-auto")
s1 = which_surah(t1)
print(f"PLAYING_AFTER_WAIT {s1}")
print(f"AUTO_ADVANCE {'PASS' if s1 == BAQARA else 'FAIL'} ({s0} -> {s1})")

print("############ PHASE 2: manual next / previous ############")
nodes = clickables("after-auto")


def pick(words):
    for n in nodes:
        blob = (n["text"] + " " + n["desc"]).lower()
        if any(w.lower() in blob for w in words):
            return n
    return None


nxt = pick(["التالي", "بعد", "next"])
prv = pick(["السابق", "قبل", "prev"])
print("NEXT_NODE", nxt)
print("PREV_NODE", prv)

if nxt:
    print(f"TAP next at ({nxt['cx']},{nxt['cy']})")
    sh(f"adb shell input tap {nxt['cx']} {nxt['cy']}")
    time.sleep(6)
    prefs("after-next")
    tn = texts("after-next")
    shot("quran-after-next")
    print(f"AFTER_NEXT {which_surah(tn)}")

if prv:
    print(f"TAP prev at ({prv['cx']},{prv['cy']})")
    sh(f"adb shell input tap {prv['cx']} {prv['cy']}")
    time.sleep(6)
    prefs("after-prev")
    tp = texts("after-prev")
    shot("quran-after-prev")
    print(f"AFTER_PREV {which_surah(tp)}")

if s1 != BAQARA:
    print("VERDICT: auto-advance did NOT happen")
    sys.exit(1)
print("VERDICT: auto-advance happened with no input")

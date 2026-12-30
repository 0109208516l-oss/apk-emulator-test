import re
import subprocess
import time
import xml.etree.ElementTree as ET

PKG = "com.instinct.quran2"


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def prefs(tag):
    print(f"===== PREFS {tag} =====")
    for f in ["quran", "read", "dl", "selfcheck"]:
        print(f"--- {f} ---")
        print(sh(f"adb shell cat /data/data/{PKG}/shared_prefs/{f}.xml"))


def nodes_now(tag):
    sh("adb shell uiautomator dump /sdcard/ui.xml")
    sh(f"adb pull /sdcard/ui.xml shots/ui-{tag}.xml")
    try:
        tree = ET.parse(f"shots/ui-{tag}.xml")
    except Exception as e:
        print("no tree:", e)
        return []
    out = []
    for n in tree.iter("node"):
        if n.get("clickable") != "true" and n.get("long-clickable") != "true":
            continue
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds") or "")
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        out.append({
            "text": (n.get("text") or "").strip(),
            "desc": (n.get("content-desc") or "").strip(),
            "cls": n.get("class") or "",
            "cx": (x1 + x2) // 2,
            "cy": (y1 + y2) // 2,
        })
    print(f"CLICKABLE_NODES {len(out)} ({tag})")
    for i, n in enumerate(out):
        print(f"  [{i}] cx={n['cx']} cy={n['cy']} cls={n['cls']} text={n['text']!r} desc={n['desc']!r}")
    return out


NEXT = ["التالي", "بعد", "next"]
PREV = ["السابق", "قبل", "prev"]


def pick(nodes, words):
    for n in nodes:
        blob = (n["text"] + " " + n["desc"]).lower()
        if any(w.lower() in blob for w in words):
            return n
    return None


prefs("before")
nodes = nodes_now("before")
nxt, prv = pick(nodes, NEXT), pick(nodes, PREV)
print("NEXT_NODE", nxt)
print("PREV_NODE", prv)

if nxt:
    print(f"TAP next at ({nxt['cx']},{nxt['cy']})")
    sh(f"adb shell input tap {nxt['cx']} {nxt['cy']}")
    time.sleep(5)
    sh("adb exec-out screencap -p > shots/quran-after-next.png")
    prefs("after-next")
    nodes_now("after-next")
else:
    print("NO NEXT NODE FOUND — tree printed above")

if prv:
    print(f"TAP prev at ({prv['cx']},{prv['cy']})")
    sh(f"adb shell input tap {prv['cx']} {prv['cy']}")
    time.sleep(5)
    sh("adb exec-out screencap -p > shots/quran-after-prev.png")
    prefs("after-prev")
else:
    print("NO PREV NODE FOUND")

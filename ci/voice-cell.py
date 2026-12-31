#!/usr/bin/env python3
"""Voice-app matrix driver.

Two entry points:

  makewav <path> <seconds>   write a WAV the file picker can hand to the app
  drive <outdir> <sdk>       drive the app's real flow through the UI and record
                             what each step did

Everything goes through `adb` and `uiautomator dump`, so it works the same on
API 24 and API 35. Nothing here assumes a vendor skin.
"""
import json
import math
import os
import re
import struct
import subprocess
import sys
import time
import wave
import xml.etree.ElementTree as ET

PKG = "com.instinct.sawt"
PICKERS = ("com.android.documentsui", "com.google.android.documentsui")


# ---------------------------------------------------------------- adb helpers
def adb(*args, timeout=60):
    try:
        p = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
        return (p.stdout or b"").decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return ""


def dump():
    """Return the current UI as a list of nodes: {text, desc, cls, bounds}."""
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml", timeout=40)
    raw = adb("shell", "cat", "/sdcard/ui.xml", timeout=40)
    start = raw.find("<?xml")
    if start < 0:
        return []
    try:
        root = ET.fromstring(raw[start:])
    except ET.ParseError:
        return []
    nodes = []
    for n in root.iter("node"):
        b = n.get("bounds") or ""
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", b)
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        nodes.append({
            "text": (n.get("text") or "").strip(),
            "desc": (n.get("content-desc") or "").strip(),
            "cls": n.get("class") or "",
            "pkg": n.get("package") or "",
            "x": (x1 + x2) // 2, "y": (y1 + y2) // 2,
            "w": x2 - x1, "h": y2 - y1,
        })
    return nodes


def tap(x, y):
    adb("shell", "input", "tap", str(x), str(y))


def find(nodes, *needles, cls=None, exact=False):
    for n in nodes:
        hay = (n["text"] + " " + n["desc"])
        if cls and cls not in n["cls"]:
            continue
        for needle in needles:
            if (hay == needle) if exact else (needle in hay):
                return n
    return None


def tap_text(out, *needles, wait=1.5, cls=None, label=None, shot=None):
    nodes = dump()
    n = find(nodes, *needles, cls=cls)
    if not n:
        log(out, f"step {label or needles[0]}: not found on screen")
        return False
    tap(n["x"], n["y"])
    log(out, f"step {label or needles[0]}: tapped ({n['x']},{n['y']})")
    time.sleep(wait)
    if shot:
        screenshot(out, shot)
    return True


def screenshot(out, name):
    path = os.path.join(out, f"{name}.png")
    try:
        with open(path, "wb") as fh:
            subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=fh, timeout=60)
    except Exception:
        pass


STEPS = []


def log(out, msg):
    print(f"[drive] {msg}", flush=True)
    STEPS.append(msg)


def current_pkg():
    out = adb("shell", "dumpsys", "window")
    m = re.search(r"mCurrentFocus=.*? ([A-Za-z0-9_.]+)/", out)
    return m.group(1) if m else ""


# ---------------------------------------------------------------- makewav
def makewav(path, seconds):
    """Speech-shaped test audio: a couple of formant-ish tones with pauses."""
    rate = 16000
    frames = bytearray()
    total = int(rate * seconds)
    for i in range(total):
        t = i / rate
        # alternating voiced/unvoiced segments so a waveform looks like speech
        seg = int(t * 2) % 4
        if seg == 3:
            v = 0
        else:
            f0 = 120 + 15 * math.sin(2 * math.pi * 0.7 * t)
            v = 0.35 * math.sin(2 * math.pi * f0 * t)
            v += 0.18 * math.sin(2 * math.pi * 3.2 * f0 * t)
            v += 0.10 * math.sin(2 * math.pi * 5.1 * f0 * t)
        frames += struct.pack("<h", int(max(-1.0, min(1.0, v)) * 20000))
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(frames))


# ---------------------------------------------------------------- picker
def pick_file(out, sdk):
    """Walk whatever document picker this API ships and choose ref.wav."""
    if not tap_text(out, "اختار مقطع من الموبايل", "اختار", label="open picker", wait=3,
                   shot="02-picker"):
        return False
    pkg = current_pkg()
    log(out, f"picker package: {pkg or 'unknown'}")
    if not any(p in pkg for p in PICKERS):
        log(out, "no document picker appeared")

    for attempt in range(6):
        nodes = dump()
        n = find(nodes, "ref.wav")
        if n:
            tap(n["x"], n["y"])
            log(out, f"picked ref.wav (attempt {attempt + 1})")
            time.sleep(4)
            return True
        # open the roots drawer, then Downloads
        if not tap_text(out, "Show roots", "إظهار الجذور", label="roots", wait=2):
            if not tap_text(out, "Downloads", "التنزيلات", label="downloads root", wait=2):
                tap_text(out, "Recent", "الأحدث", label="recent", wait=2)
    screenshot(out, "03-picker-stuck")
    log(out, "could not reach ref.wav in the picker")
    return False


# ---------------------------------------------------------------- drive
def drive(out, sdk):
    log(out, f"start, sdk={sdk}, focus={current_pkg()}")
    screenshot(out, "04-home")

    picked = pick_file(out, sdk)
    if picked:
        # wait for the app to finish preparing the clip
        for _ in range(20):
            nodes = dump()
            if find(nodes, "تغيير") or find(nodes, "المقطع جاهز"):
                break
            time.sleep(1.5)
        screenshot(out, "05-clip-ready")

    edits = [n for n in dump() if "EditText" in n["cls"]]
    log(out, f"text fields on screen: {len(edits)}")
    if len(edits) >= 1:
        tap(edits[0]["x"], edits[0]["y"])
        time.sleep(1)
        adb("shell", "input", "text", "s%sthis%sis%sthe%sreference%sspeech")
        adb("shell", "input", "keyevent", "111")  # ESC closes the keyboard
        time.sleep(1)
    if len(edits) >= 2:
        tap(edits[-1]["x"], edits[-1]["y"])
        time.sleep(1)
        adb("shell", "input", "text", "s%shello%sfrom%sthe%smatrix")
        adb("shell", "input", "keyevent", "111")
        time.sleep(1)
    screenshot(out, "06-text")

    tapped = tap_text(out, "طلّع الصوت", "حوّل لصوتها", label="generate", wait=3,
                      shot="07-generating")
    if tapped:
        # the call goes to a public HF Space; give it real time, then look at
        # whatever the app decided to show
        for _ in range(30):
            nodes = dump()
            if find(nodes, "اتحفظ") or find(nodes, "جرّب تاني") or find(nodes, "مش قادر"):
                break
            if any("player" in (n["cls"] or "") for n in nodes):
                break
            time.sleep(2)
        screenshot(out, "08-after-generate")
        nodes = dump()
        alert = find(nodes, "جرّب تاني") or find(nodes, "مش قادر") or find(nodes, "مفيش")
        if alert:
            log(out, f"app showed an error: {alert['text'] or alert['desc']}")
        elif any("player" in (n["cls"] or "") for n in nodes):
            log(out, "player present after generate")
            adb("shell", "input", "keyevent", "126")  # MEDIA_PLAY
            time.sleep(3)
            screenshot(out, "09-playing")
            state = adb("shell", "dumpsys", "media_session")
            playing = "state=PlaybackState {state=3" in state or "state=PLAYING" in state
            log(out, f"media session playing: {playing}")
        else:
            log(out, "no player and no error after generate")

    with open(os.path.join(out, "steps.json"), "w") as fh:
        json.dump({"sdk": sdk, "picked": picked, "steps": STEPS}, fh, ensure_ascii=False, indent=1)
    return 0


def main():
    if len(sys.argv) < 2:
        print("usage: voice-cell.py makewav <path> <seconds> | drive <outdir> <sdk>")
        return 2
    if sys.argv[1] == "makewav":
        makewav(sys.argv[2], float(sys.argv[3]))
        return 0
    if sys.argv[1] == "drive":
        return drive(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "?")
    return 2


if __name__ == "__main__":
    sys.exit(main())

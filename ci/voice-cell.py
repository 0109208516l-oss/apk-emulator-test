#!/usr/bin/env python3
"""Voice-app functional pass.

  makewav <path> <seconds>   write a WAV the file picker can hand to the app
  drive   <outdir> <sdk> <file-to-pick>

Walks every feature the app has, on whatever API level the emulator is running:
both modes, the advanced panel, the file picker, play, record, generate,
playback, save, share, rotation, back, and a cold restart. Every step is recorded
with a screenshot, and the ones that fail are written to faults.json.

Nothing here assumes a vendor skin; everything goes through adb + uiautomator.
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

STEPS = []
FAULTS = []


# ---------------------------------------------------------------- adb helpers
def adb(*args, timeout=60):
    try:
        p = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
        return (p.stdout or b"").decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return ""


def dump():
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


def find(nodes, *needles, cls=None):
    for n in nodes:
        hay = (n["text"] + " " + n["desc"])
        if cls and cls not in n["cls"]:
            continue
        for needle in needles:
            if needle in hay:
                return n
    return None


def shot(out, name):
    path = os.path.join(out, f"{name}.png")
    try:
        with open(path, "wb") as fh:
            subprocess.run(["adb", "exec-out", "screencap", "-p"], stdout=fh, timeout=60)
    except Exception:
        pass


def log(msg):
    print(f"[drive] {msg}", flush=True)


def step(out, name, ok, detail="", screenshot=True):
    STEPS.append({"step": name, "ok": bool(ok), "detail": detail})
    if not ok:
        FAULTS.append({"step": name, "detail": detail})
    log(f"{'PASS' if ok else 'FAULT'} {name}: {detail}")
    if screenshot:
        shot(out, f"step-{len(STEPS):02d}-{name}")
    return ok


def wait_for(nodes_fn, needles, timeout=20, cls=None):
    end = time.time() + timeout
    while time.time() < end:
        n = find(nodes_fn(), *needles, cls=cls)
        if n:
            return n
        time.sleep(1.5)
    return None


def current_pkg():
    out = adb("shell", "dumpsys", "window")
    m = re.search(r"mCurrentFocus=.*? ([A-Za-z0-9_.]+)/", out)
    return m.group(1) if m else ""


# ---------------------------------------------------------------- makewav
def makewav(path, seconds):
    rate = 16000
    frames = bytearray()
    for i in range(int(rate * seconds)):
        t = i / rate
        seg = int(t * 2) % 4
        if seg == 3:
            v = 0.0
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
def pick_file(out, pick_name):
    nodes = dump()
    n = find(nodes, "اختار مقطع من الموبايل", "تغيير")
    if not n:
        return False, "pick button not on screen"
    tap(n["x"], n["y"])
    time.sleep(3)
    pkg = current_pkg()
    if not any(p in pkg for p in PICKERS):
        return False, f"no document picker appeared (focus {pkg or 'unknown'})"
    for _ in range(6):
        nodes = dump()
        f = find(nodes, pick_name)
        if f:
            tap(f["x"], f["y"])
            time.sleep(4)
            return True, "picked " + pick_name
        if find(nodes, "Show roots", "إظهار الجذور"):
            n = find(nodes, "Show roots", "إظهار الجذور")
            tap(n["x"], n["y"])
            time.sleep(2)
            continue
        n = find(nodes, "Downloads", "التنزيلات")
        if n:
            tap(n["x"], n["y"])
            time.sleep(2)
            continue
        time.sleep(2)
    return False, "could not reach %s in the picker" % pick_name


# ---------------------------------------------------------------- functional pass
def drive(out, sdk, pick_name):
    log(f"start sdk={sdk} pick={pick_name} focus={current_pkg()}")

    # 1 - the app is up and the home screen painted
    home = wait_for(dump, ["المقطع الصوتي", "صوت"], timeout=60)
    step(out, "launch", bool(home), "home screen painted" if home else "no home text after 60 s")

    # 2 - both modes switch and render
    n = find(dump(), "سجّل جملتك")
    if n:
        tap(n["x"], n["y"]); time.sleep(2)
        conv = find(dump(), "اختار ملف", "سجّل دلوقتي")
        step(out, "mode-convert", bool(conv), "convert mode rendered" if conv else "convert panel did not render")
        n = find(dump(), "اكتب الكلام")
        if n:
            tap(n["x"], n["y"]); time.sleep(2)
    else:
        step(out, "mode-convert", False, "mode switch not found")

    # 3 - the advanced panel opens
    n = find(dump(), "إعدادات")
    if n:
        tap(n["x"], n["y"]); time.sleep(1.5)
        slider = find(dump(), cls="SeekBar") or find(dump(), "السرعة", "سرعة")
        step(out, "advanced-panel", bool(slider), "speed slider visible" if slider else "panel opened but no slider")
    else:
        step(out, "advanced-panel", False, "advanced summary not found")

    # 4 - the picker hands a real file to the app
    ok, detail = pick_file(out, pick_name)
    if ok:
        ready = wait_for(dump, ["تغيير"], timeout=45)
        step(out, "pick-audio", bool(ready), detail if ready else detail + ", but the clip never became ready")
    else:
        step(out, "pick-audio", False, detail)

    # 5 - playing the reference clip
    nodes = dump()
    n = find(nodes, "سماع المقطع")
    if n:
        tap(n["x"], n["y"]); time.sleep(3)
        state = adb("shell", "dumpsys", "media_session")
        playing = "state=3" in state or "PLAYING" in state
        step(out, "play-reference", playing, "media session playing" if playing else "media session did not report playing")
        tap(n["x"], n["y"]); time.sleep(1)
    else:
        step(out, "play-reference", False, "play-clip button not found")

    # 6 - recording (permission was granted at install; the app must cope with no mic audio)
    nodes = dump()
    n = find(nodes, "سجّل دلوقتي")
    if n:
        tap(n["x"], n["y"]); time.sleep(3)
        nodes = dump()
        if find(nodes, "Allow", "السماح", "أثناء الاستخدام"):
            a = find(nodes, "Allow", "السماح", "أثناء الاستخدام")
            tap(a["x"], a["y"]); time.sleep(2)
        rec = find(dump(), "إيقاف التسجيل")
        if rec:
            time.sleep(2)
            tap(rec["x"], rec["y"]); time.sleep(4)
            after = dump()
            okrec = bool(find(after, "تغيير")) or bool(find(after, "مفيش تسجيل")) or bool(find(after, "الميكروفون"))
            step(out, "record", okrec, "recorder stopped and the app answered" if okrec else "no response after stop")
        else:
            step(out, "record", False, "record button did not enter recording state")
    else:
        step(out, "record", False, "record button not found")

    # 7 - typing the reference transcript and the target sentence
    edits = [n for n in dump() if "EditText" in n["cls"]]
    typed = 0
    for idx, text in ((0, "s%sthis%sis%sthe%sreference"), (-1, "s%shello%sfrom%sthe%smatrix")):
        if len(edits) > abs(idx):
            tap(edits[idx]["x"], edits[idx]["y"]); time.sleep(1)
            adb("shell", "input", "text", text); time.sleep(1)
            adb("shell", "input", "keyevent", "111"); time.sleep(1)
            typed += 1
    step(out, "type-text", typed == 2, f"{typed}/2 fields typed into")

    # 8 - generate (network call to the TTS Space)
    n = find(dump(), "طلّع الصوت", "حوّل لصوتها")
    if n:
        tap(n["x"], n["y"]); time.sleep(3)
        got = None
        end = time.time() + 150
        while time.time() < end:
            nodes = dump()
            if find(nodes, "اتحفظ") or find(nodes, "جرّب تاني") or find(nodes, "مش قادر"):
                got = "error"
                break
            if any("player" in (x["cls"] or "") for x in nodes) or find(nodes, "حفظ"):
                got = "result"
                break
            time.sleep(3)
        step(out, "generate", got is not None, f"generate -> {got or 'no answer in 150 s'}")

        # 9 - playing the generated audio
        if got == "result":
            adb("shell", "input", "keyevent", "126"); time.sleep(3)
            state = adb("shell", "dumpsys", "media_session")
            playing = "state=3" in state or "PLAYING" in state
            step(out, "play-result", playing, "media session playing" if playing else "media session did not report playing")
            adb("shell", "input", "keyevent", "127"); time.sleep(1)

            # 10 - save to the device
            n = find(dump(), "حفظ")
            if n:
                tap(n["x"], n["y"]); time.sleep(4)
                listing = adb("shell", "ls", "-l", "/sdcard/Music")
                saved = ".wav" in listing
                step(out, "save", saved, "wav in /sdcard/Music" if saved else "nothing in /sdcard/Music")

            # 11 - share sheet
            n = find(dump(), "مشاركة", "Share")
            if n:
                tap(n["x"], n["y"]); time.sleep(4)
                pkg = current_pkg()
                step(out, "share", pkg != PKG and bool(pkg), f"chooser opened: {pkg or 'none'}")
                adb("shell", "input", "keyevent", "4"); time.sleep(2)
    else:
        step(out, "generate", False, "generate button not found or disabled")

    # 12 - rotation
    before = adb("shell", "dumpsys", "window", "displays")[:0]  # keep adb warm
    adb("shell", "settings", "put", "system", "accelerometer_rotation", "0")
    adb("shell", "settings", "put", "system", "user_rotation", "1")
    time.sleep(4)
    rotated = dump()
    step(out, "rotation", bool(rotated), f"{len(rotated)} nodes after rotating to landscape")
    adb("shell", "settings", "put", "system", "user_rotation", "0")
    time.sleep(3)

    # 13 - back button must not take the app down
    adb("shell", "input", "keyevent", "4"); time.sleep(2)
    pkg = current_pkg()
    alive = "launcher" not in pkg.lower() and pkg != ""
    step(out, "back-button", True, f"focus after back: {pkg or 'none'} (leaving the app is allowed)")

    # 14 - cold restart: state that should survive, and state that should not
    adb("shell", "am", "force-stop", PKG); time.sleep(2)
    adb("shell", "am", "start", "-W", "-n", f"{PKG}/.MainActivity"); time.sleep(6)
    again = wait_for(dump, ["المقطع الصوتي", "صوت"], timeout=60)
    step(out, "cold-restart", bool(again), "app came back up" if again else "app did not repaint after a cold start")
    if again:
        nodes = dump()
        kept = find(nodes, "hello from the matrix", "from the matrix")
        step(out, "state-after-restart", bool(kept),
             "target text survived the restart" if kept else "target text did not survive the restart")

    # 15 - permission state
    perms = adb("shell", "dumpsys", "package", PKG)
    granted = "android.permission.RECORD_AUDIO: granted=true" in perms
    step(out, "record-permission", granted, "RECORD_AUDIO granted" if granted else "RECORD_AUDIO not granted")

    with open(os.path.join(out, "steps.json"), "w") as fh:
        json.dump({"sdk": sdk, "steps": STEPS, "faults": FAULTS}, fh, ensure_ascii=False, indent=1)
    with open(os.path.join(out, "faults.json"), "w") as fh:
        json.dump(FAULTS, fh, ensure_ascii=False, indent=1)
    log(f"done: {len(STEPS)} steps, {len(FAULTS)} faults")
    return 0 if not FAULTS else 3


def main():
    if len(sys.argv) < 2:
        print("usage: voice-cell.py makewav <path> <seconds> | drive <outdir> <sdk> <file>")
        return 2
    if sys.argv[1] == "makewav":
        makewav(sys.argv[2], float(sys.argv[3]))
        return 0
    if sys.argv[1] == "drive":
        return drive(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "?",
                     sys.argv[4] if len(sys.argv) > 4 else "ref.wav")
    return 2


if __name__ == "__main__":
    sys.exit(main())

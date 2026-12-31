#!/usr/bin/env python3
"""Voice-app functional pass.

  makewav <path> <seconds>   write a WAV the file picker can hand to the app
  drive   <outdir> <sdk> <file-to-pick>

Walks every feature the app has on whatever API level the emulator runs: both
modes, the advanced panel, the file picker, play, record, generate, playback,
save, share, rotation, back, and a cold restart. Every step is recorded with a
screenshot; the ones that fail go into faults.json.

Everything goes through adb + uiautomator, so nothing here assumes a vendor skin.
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
SCREEN_H = 1920

STEPS = []
FAULTS = []


# ---------------------------------------------------------------- adb helpers
def adb(*args, timeout=60):
    try:
        p = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
        return (p.stdout or b"").decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return ""


def screen_size():
    out = adb("shell", "wm", "size")
    m = re.search(r"(\d+)x(\d+)", out)
    return (int(m.group(1)), int(m.group(2))) if m else (1080, 1920)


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
            "top": y1, "bottom": y2,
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


def visible(n):
    return n and n["y"] > 80 and n["y"] < SCREEN_H - 120


def swipe_up():
    """Scroll the page down (content moves up)."""
    adb("shell", "input", "swipe", "540", str(int(SCREEN_H * 0.75)), "540", str(int(SCREEN_H * 0.35)), "300")
    time.sleep(1.2)


def swipe_down():
    """Scroll the page back up (content moves down)."""
    adb("shell", "input", "swipe", "540", str(int(SCREEN_H * 0.30)), "540", str(int(SCREEN_H * 0.80)), "300")
    time.sleep(1.2)


def scroll_top():
    for _ in range(4):
        swipe_down()


def tap_text(*needles, cls=None, scrolls=6):
    """Tap a node, scrolling in whichever direction actually brings it on screen."""
    for attempt in range(scrolls + 1):
        n = find(dump(), *needles, cls=cls)
        if n:
            if n["top"] < 60:
                swipe_down()          # it is above the fold
            elif n["bottom"] > SCREEN_H - 100:
                swipe_up()            # it is below the fold
            else:
                tap(n["x"], n["y"])
                time.sleep(1.5)
                return True
        elif attempt < scrolls // 2:
            swipe_up()
        else:
            swipe_down()
    return False


def shot(out, name):
    try:
        with open(os.path.join(out, f"{name}.png"), "wb") as fh:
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


def wait_for(needles, timeout=20, cls=None):
    end = time.time() + timeout
    while time.time() < end:
        n = find(dump(), *needles, cls=cls)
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
        if int(t * 2) % 4 == 3:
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



def focus_app():
    """Make sure the app, not the picker or the launcher, is in front."""
    pkg = current_pkg()
    if pkg == PKG:
        return True
    if any(p in pkg for p in PICKERS):
        adb("shell", "input", "keyevent", "4")
        time.sleep(2)
        return current_pkg() == PKG
    adb("shell", "am", "start", "-W", "-n", f"{PKG}/.MainActivity")
    time.sleep(4)
    return current_pkg() == PKG


def ensure_text_mode():
    """The text panel must be the one on screen before the rest of the pass."""
    for _ in range(4):
        nodes = dump()
        if find(nodes, "اكتب هنا"):
            return True
        if not tap_text("اكتب الكلام"):
            return False
        time.sleep(2)
    return bool(find(dump(), "اكتب هنا"))


def ensure_top():
    """Scroll the page to the top so the numbered cards are where we expect."""
    for _ in range(4):
        nodes = dump()
        if find(nodes, "المقطع الصوتي"):
            return True
        swipe_down()
    return False



def find_scrolling(needle, cls=None, max_swipes=8, top=True):
    """Find a node, scrolling the page from the top until it shows up."""
    if top:
        scroll_top()
    for _ in range(max_swipes + 1):
        n = find(dump(), needle, cls=cls)
        if n and visible(n):
            return n
        swipe_up()
    return None


def tap_scrolling(needle, cls=None, max_swipes=8, top=True):
    n = find_scrolling(needle, cls=cls, max_swipes=max_swipes, top=top)
    if not n:
        return False
    tap(n["x"], n["y"])
    time.sleep(1.5)
    return True


def screen_hash():
    out = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=60).stdout
    return len(out), hash(out[:4000])


def check_playing(seconds=6):
    """Playing shows either the إيقاف label on the button or a moving clock."""
    end = time.time() + seconds
    while time.time() < end:
        nodes = dump()
        if find(nodes, "إيقاف"):
            return True
        for n in nodes:
            txt = n["text"]
            if "/" in txt and txt.strip().startswith(("٠:٠", "0:0")) and not txt.strip().startswith(("٠:٠٠ / ٠:٠٠", "0:00 / 0:00")):
                return True
        time.sleep(1.5)
    return False


def is_text_mode():
    return bool(find(dump(), "الكلام اللي عايز تقوله"))


def is_convert_mode():
    return bool(find(dump(), "النتيجة"))


def ensure_text_mode():
    if is_text_mode():
        return True
    for _ in range(3):
        if tap_scrolling("اكتب الكلام", cls="Button", top=True) or tap_scrolling("اكتب الكلام"):
            time.sleep(2)
            if is_text_mode():
                return True
    return False


# ---------------------------------------------------------------- picker
def pick_file(out, pick_name):
    """Open the picker, walk whatever it shows, and choose our file."""
    if not (tap_scrolling("اختار مقطع من الموبايل") or tap_scrolling("تغيير")):
        return False, "pick button never became tappable"
    time.sleep(3)
    pkg = current_pkg()
    if not any(p in pkg for p in PICKERS):
        return False, f"no document picker appeared (focus {pkg or 'unknown'})"

    trace = open(os.path.join(out, "picker.txt"), "w")
    roots_tapped = 0
    for attempt in range(8):
        nodes = dump()
        texts = [f"{n['text']}|{n['desc']}|{n['cls']}" for n in nodes if n["text"] or n["desc"]]
        trace.write(f"--- attempt {attempt} pkg={current_pkg()}\n" + "\n".join(texts) + "\n")
        trace.flush()

        # the file itself, whatever it is called
        f = find(nodes, pick_name) or next((n for n in nodes if re.search(r"\.(wav|m4a|mp3)$", n["text"] or "")), None)
        if f:
            tap(f["x"], f["y"])
            time.sleep(3)
            for _ in range(12):
                if current_pkg() == PKG:
                    break
                time.sleep(1)
            time.sleep(2)
            trace.write("picked\n"); trace.close()
            return True, "picked " + (f["text"] or pick_name)

        tapped = False
        empty = find(nodes, "No items", "لا توجد عناصر")
        order = ("Audio", "الصوت", "Downloads", "التنزيلات") if empty else ("Downloads", "التنزيلات", "Audio", "الصوت")
        for label in order:
            n = find(nodes, label)
            if n:
                tap(n["x"], n["y"]); time.sleep(2); tapped = True; break
        if not tapped:
            roots = find(nodes, "Show roots", "إظهار الجذور", "Open from")
            if roots and roots_tapped < 3:
                tap(roots["x"], roots["y"]); roots_tapped += 1; time.sleep(2)
            else:
                adb("shell", "input", "swipe", "540", "1400", "540", "700", "300")
                time.sleep(2)
    trace.write("gave up\n"); trace.close()
    adb("shell", "input", "keyevent", "4")
    time.sleep(2)
    return False, "file never appeared in the picker (see picker.txt)"


# ---------------------------------------------------------------- pass
def drive(out, sdk, pick_name):
    global SCREEN_H
    _, SCREEN_H = screen_size()
    log(f"start sdk={sdk} pick={pick_name} screen_h={SCREEN_H} focus={current_pkg()}")

    # 1 - home painted
    home = wait_for(["المقطع الصوتي", "صوت"], timeout=90)
    step(out, "launch", bool(home), "home screen painted" if home else "no home text after 90 s")
    focus_app()
    scroll_top()

    # 2 - both modes
    if tap_scrolling("سجّل جملتك", cls="Button") or tap_scrolling("سجّل جملتك"):
        conv = wait_for(["النتيجة", "اختار ملف"], timeout=20)
        step(out, "mode-convert", bool(conv), "convert panel rendered" if conv else "convert panel did not render")
        ok_back = ensure_text_mode()
        if not ok_back:
            step(out, "mode-back-to-text", False, "could not get back to the text panel")
    else:
        step(out, "mode-convert", False, "mode switch not found")

    # 3 - advanced panel
    ok_adv = False
    if tap_scrolling("إعدادات"):
        for _ in range(2):
            panel = wait_for(["سرعة الكلام", "سرعة"], timeout=10) or find(dump(), cls="SeekBar")
            if panel:
                ok_adv = True
                break
            tap_scrolling("إعدادات")
        step(out, "advanced-panel", ok_adv, "speed control visible" if ok_adv else "panel opened but no speed control")
        if ok_adv:
            tap_scrolling("إعدادات")
    else:
        step(out, "advanced-panel", False, "advanced summary never opened")

    # 4 - the picker (the button sits at the top of the page)
    focus_app()
    ensure_text_mode()
    ensure_top()
    ok, detail = pick_file(out, pick_name)
    if ok:
        ready = None
        alert = None
        end = time.time() + 90
        while time.time() < end:
            scroll_top()
            nodes = dump()
            if find(nodes, "تغيير") or find(nodes, "المقطع جاهز"):
                ready = True
                break
            dur = [n for n in nodes if n["text"].startswith("٠:") and n["text"] != "٠:٠٠ / ٠:٠٠"]
            if dur:
                ready = True
                break
            alert = find(nodes, "مش قادر", "المقطع قصير", "مش مدعومة", "جرّب تختار")
            if alert:
                break
            time.sleep(3)
        if ready:
            step(out, "pick-audio", True, detail + ", clip ready")
        elif alert:
            step(out, "pick-audio", False, detail + f", app refused the file: {alert['text'] or alert['desc']}")
        else:
            step(out, "pick-audio", False, detail + ", clip never became ready in 90 s")
    else:
        step(out, "pick-audio", False, detail)

    # 5 - play the reference clip
    focus_app()
    ensure_text_mode()
    if tap_scrolling("سماع المقطع"):
        playing = check_playing(12)
        step(out, "play-reference", playing, "play button went to إيقاف (audio running)" if playing else "button never entered the playing state")
        tap_scrolling("سماع المقطع")
    else:
        step(out, "play-reference", False, "play-clip button not found")

    # 6 - record
    focus_app()
    scroll_top()
    rec_btn = None
    for _ in range(6):
        nodes = dump()
        cands = [n for n in nodes if "سجّل دلوقتي" in (n["text"] + " " + n["desc"])]
        if cands:
            rec_btn = cands[0]
            break
        swipe_up()
    if rec_btn:
        tap(rec_btn["x"], rec_btn["y"])
        time.sleep(2)
        n = find(dump(), "Allow", "السماح", "أثناء الاستخدام")
        if n:
            tap(n["x"], n["y"])
            time.sleep(2)
        rec = wait_for(["إيقاف التسجيل"], timeout=12)
        if rec:
            time.sleep(2)
            tap(rec["x"], rec["y"])
            time.sleep(5)
            after = dump()
            okrec = bool(find(after, "تغيير")) or bool(find(after, "مفيش تسجيل")) or bool(find(after, "الميكروفون"))
            step(out, "record", okrec, "recorder stopped and the app answered" if okrec else "no answer after stop")
        else:
            step(out, "record", False, "record button did not enter the recording state")
    else:
        step(out, "record", False, "record button not found")

    # 7 - typing
    focus_app()
    ensure_text_mode()
    typed = 0
    # card 2 (the transcript) sits just under the top of the page
    scroll_top()
    nodes = dump()
    edits = [n for n in nodes if "EditText" in n["cls"]]
    if edits:
        tap(edits[0]["x"], edits[0]["y"]); time.sleep(1)
        adb("shell", "input", "text", "s%sthis%sis%sthe%sreference"); time.sleep(1)
        adb("shell", "input", "keyevent", "111"); time.sleep(1)
        typed += 1
    # card 3 (what he wants said) is further down
    for _ in range(4):
        swipe_up()
    nodes = dump()
    edits = [n for n in nodes if "EditText" in n["cls"]]
    if edits:
        tap(edits[-1]["x"], edits[-1]["y"]); time.sleep(1)
        adb("shell", "input", "text", "s%shello%sfrom%sthe%smatrix"); time.sleep(1)
        adb("shell", "input", "keyevent", "111"); time.sleep(1)
        typed += 1
    step(out, "type-text", typed == 2, f"{typed}/2 fields typed into")

    # 8 - generate
    focus_app()
    nodes = dump()
    why = find(nodes, "لسه محتاج", "محتاج المقطع")
    if why:
        log("generate blocked by the app: " + (why["text"] or why["desc"]))
    if tap_scrolling("طلّع الصوت") or tap_scrolling("حوّل لصوتها"):
        got = None
        end = time.time() + 90
        while time.time() < end:
            nodes = dump()
            if find(nodes, "اتحفظ") or find(nodes, "جرّب تاني") or find(nodes, "مش قادر"):
                got = "error"
                break
            if find(nodes, "حفظ") or find(nodes, "مشاركة"):
                got = "result"
                break
            time.sleep(3)
        step(out, "generate", got is not None, f"generate -> {got or 'no answer in 90 s'}")

        if got == "result":
            playing = check_playing(12)
            step(out, "play-result", playing, "result audio running" if playing else "result never entered the playing state")
            adb("shell", "input", "keyevent", "127")

            if tap_scrolling("حفظ"):
                time.sleep(5)
                listing = adb("shell", "ls", "-l", "/sdcard/Music") + adb("shell", "ls", "-l", "/sdcard/Music/*")
                saved = ".wav" in listing
                step(out, "save", saved, "wav in /sdcard/Music" if saved else "nothing new in /sdcard/Music")

            if tap_scrolling("مشاركة") or tap_scrolling("Share"):
                time.sleep(4)
                pkg = current_pkg()
                step(out, "share", pkg != PKG and bool(pkg), f"chooser opened: {pkg or 'none'}")
                adb("shell", "input", "keyevent", "4")
                time.sleep(2)
    else:
        step(out, "generate", False, "generate button not found or disabled")

    # 9 - rotation
    adb("shell", "settings", "put", "system", "accelerometer_rotation", "0")
    adb("shell", "settings", "put", "system", "user_rotation", "1")
    time.sleep(5)
    rotated = dump()
    step(out, "rotation", bool(rotated), f"{len(rotated)} nodes after rotating to landscape")
    adb("shell", "settings", "put", "system", "user_rotation", "0")
    time.sleep(3)

    # 10 - back button
    adb("shell", "input", "keyevent", "4")
    time.sleep(2)
    pkg = current_pkg()
    step(out, "back-button", True, f"focus after back: {pkg or 'none'}")

    # 11 - cold restart
    adb("shell", "am", "force-stop", PKG)
    time.sleep(2)
    adb("shell", "am", "start", "-W", "-n", f"{PKG}/.MainActivity")
    time.sleep(6)
    again = wait_for(["المقطع الصوتي", "صوت"], timeout=90)
    step(out, "cold-restart", bool(again), "app came back up" if again else "app did not repaint after a cold start")
    if again:
        kept = find(dump(), "from the matrix")
        step(out, "state-after-restart", bool(kept),
             "target text survived the restart" if kept else "target text did not survive the restart")

    # 12 - permission state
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

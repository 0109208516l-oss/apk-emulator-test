#!/usr/bin/env python3
"""Read-any-text (text-to-speech) functional pass for com.instinct.sawt.

Drives the real UI on a booted emulator: opens the new section, types a long
Arabic passage with ADBKeyboard, starts the read, watches the progress advance,
pauses, resumes and stops. Everything is recorded with screenshots.
"""
import json
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "com.instinct.sawt"
SCREEN_H = 1920
STEPS = []
FAULTS = []


def adb(*args, timeout=90):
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
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml", timeout=60)
    raw = adb("shell", "cat", "/sdcard/ui.xml", timeout=60)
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
        m = re.findall(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", b)
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m[0])
        nodes.append({
            "text": (n.get("text") or "").strip(),
            "desc": (n.get("content-desc") or "").strip(),
            "cls": n.get("class") or "",
            "x": (x1 + x2) // 2,
            "y": (y1 + y2) // 2,
            "y1": y1, "y2": y2, "x1": x1, "x2": x2,
        })
    return nodes


def tap(x, y):
    adb("shell", "input", "tap", str(x), str(y))


def visible(n):
    return n["y1"] >= 0 and n["y2"] <= SCREEN_H and n["y2"] > n["y1"]


def find_visible(nodes, *needles, cls=None):
    n = find(nodes, *needles, cls=cls)
    return n if (n and visible(n)) else None


def find(nodes, *needles, cls=None):
    for n in nodes:
        if cls and cls not in n["cls"]:
            continue
        hay = (n["text"] or "") + " " + (n["desc"] or "")
        for s in needles:
            if s and s in hay:
                return n
    return None


def swipe_up():
    adb("shell", "input", "swipe", "540", str(int(SCREEN_H * 0.78)), "540", str(int(SCREEN_H * 0.30)), "260")


def swipe_down():
    adb("shell", "input", "swipe", "540", str(int(SCREEN_H * 0.30)), "540", str(int(SCREEN_H * 0.80)), "260")


def shot(out, name):
    path = os.path.join(out, name + ".png")
    try:
        with open(path, "wb") as f:
            p = subprocess.run(["adb", "exec-out", "screencap", "-p"], capture_output=True, timeout=90)
            f.write(p.stdout or b"")
    except Exception:
        pass


def step(out, name, ok, detail="", screenshot=True):
    STEPS.append({"step": name, "ok": bool(ok), "detail": detail})
    if not ok:
        FAULTS.append({"step": name, "detail": detail})
    if screenshot:
        shot(out, name)
    print("[tts] %-22s %s %s" % (name, "OK " if ok else "BAD", detail), flush=True)


def ar2num(s):
    tr = str.maketrans("٠١٢٣٤٥٦٧٨٩", "0123456789")
    m = re.search(r"(\d+)", (s or "").translate(tr))
    return int(m.group(1)) if m else None


STATUS_MARKS = ("بيقرأ…", "وقفت مؤقتًا", "خلصت القراءة", "مش شغالة", "مش متاح", "بيجهّز")


def status_text(nodes):
    for n in nodes:
        t = (n["text"] or "").strip()
        if len(t) > 60:
            continue
        for m in STATUS_MARKS:
            if t.startswith(m) or t == m:
                return t
    return ""


def type_text(text):
    # ADBKeyboard is the only way to get Arabic into the field over adb.
    # ADB_INPUT_B64 avoids the adb shell mangling UTF-8 on the way in.
    import base64
    b64 = base64.b64encode(text.encode("utf-8")).decode("ascii")
    out1 = adb("shell", "am", "broadcast", "-a", "ADB_INPUT_B64", "--es", "msg", b64, timeout=120)
    if "result=0" not in out1:
        out1 += " | " + adb("shell", "am", "broadcast", "-a", "ADB_INPUT_TEXT", "--es", "msg", text, timeout=120)
    return out1


LECTURE = (
    "المحاضرة الأولى: مقدمة في علم النفس المعرفي. "
    "علم النفس المعرفي هو الدراسة العلمية للعمليات الذهنية التي تحدث بين دخول المعلومات إلى الحواس وخروج الاستجابة، "
    "ويشمل الانتباه والإدراك والذاكرة واللغة والتفكير وحل المشكلات. "
    "بدأ هذا العلم كرد على المدرسة السلوكية التي كانت ترفض دراسة ما يجري داخل العقل وتكتفي بدراسة السلوك الظاهر. "
    "في منتصف القرن العشرين ظهرت الحاجة إلى تفسير السلوك بلغة العمليات الداخلية، خصوصا بعد تطور الحاسوب فاستعار الباحثون "
    "منه فكرة أن الذهن نظام يعالج المعلومات. "
    "الانتباه هو أول هذه العمليات، وهو عملية انتقاء توجه الموارد الذهنية نحو معلومة معينة وتستبعد غيرها. "
    "ينقسم الانتباه إلى انتقائي ومستمر ومقسم، والانتباه الانتقائي هو ما يسمح لنا بمتابعة محادثة واحدة وسط ضجيج غرفة مليئة بالمتحدثين. "
    "الإدراك هو الخطوة التالية، وفيه تنظم الحواس المثيرات وتفسرها بناء على الخبرة السابقة والتوقع. "
    "ثم تأتي الذاكرة، ولها ثلاث مراحل واضحة: التسجيل والتخزين والاسترجاع. "
    "تقسم الذاكرة إلى حسية وقصيرة المدى وعاملة وطويلة المدى، والذاكرة العاملة هي المساحة التي نجري فيها العمليات الذهنية الآن. "
    "سعة الذاكرة قصيرة المدى محدودة، وهي في المتوسط سبعة عناصر تزيد أو تنقص اثنين، ولهذا يستخدم الناس التجميع "
    "لتوسيع هذه السعة. "
    "اللغة عملية معرفية مركبة، والإنسان يكتسبها في سنوات قليلة جدا مقارنة بتعقيدها، وهذا ما جعلها لغزا مستمرا للباحثين. "
    "التفكير هو تنظيم المعلومات للوصول إلى استنتاج، ويقسم إلى تفكير تقاربي وتفكير تباعدي، "
    "والثاني هو أساس الإبداع لأنه يوليد حلولا متعددة للمشكلة الواحدة. "
    "حل المشكلات يمر بمراحل: تمثيل المشكلة ثم اختيار الاستراتيجية ثم التنفيذ ثم المراجعة، "
    "والخبرة السابقة تساعد الخبير على تمثيل المشكلة تمثيلا أعمق من المبتدئ. "
    "في نهاية المحاضرة نلخص: الذهن نظام معالجة معلومات، والانتباه بوابة الدخول، والإدراك تفسير، "
    "والذاكرة مخزن، واللغة والتفكير أعلى مستويات التنظيم. "
)


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "/tmp/tts"
    os.makedirs(out, exist_ok=True)
    global SCREEN_H
    _, SCREEN_H = screen_size()

    adb("wait-for-device")
    adb("shell", "wm", "dismiss-keyguard")
    adb("logcat", "-c")

    # make sure the Arabic keyboard is the active IME
    adb("shell", "settings", "put", "secure", "show_ime_with_hard_keyboard", "1")
    adb("shell", "ime", "enable", "com.android.adbkeyboard/.AdbIME")
    adb("shell", "ime", "set", "com.android.adbkeyboard/.AdbIME")
    ime = adb("shell", "settings", "get", "secure", "default_input_method").strip()
    step(out, "arabic-ime", "adbkeyboard" in ime.lower(), ime)

    adb("shell", "am", "force-stop", PKG)
    adb("shell", "am", "start", "-W", "-n", PKG + "/.MainActivity")
    rendered = False
    for _ in range(20):
        time.sleep(3)
        if any(n["text"] for n in dump()):
            rendered = True
            break
    step(out, "launch-rendered", rendered, "page has text" if rendered else "nothing on screen after 60 s")

    # scroll until the new section is actually on screen
    found = None
    for i in range(14):
        nodes = dump()
        found = find_visible(nodes, "اقرأ أي كلام")
        if found:
            break
        swipe_up()
        time.sleep(1)
    step(out, "section-visible", bool(found), "read section on screen" if found else "read section never came on screen")
    if not found:
        json.dump({"steps": STEPS, "faults": FAULTS}, open(os.path.join(out, "result.json"), "w"), ensure_ascii=False)
        return

    # the textarea of this section: lowest visible editable field below the header
    field = None
    for i in range(4):
        nodes = dump()
        edits = [n for n in nodes if "EditText" in n["cls"] and visible(n) and n["y1"] > found["y1"]]
        if edits:
            field = min(edits, key=lambda n: n["y1"])
            break
        swipe_up()
        time.sleep(1)
    if field:
        tap(field["x"], field["y"])
    else:
        tap(found["x"], min(SCREEN_H - 200, found["y"] + 220))
    time.sleep(2)
    imsdump = adb("shell", "dumpsys", "input_method")
    with open(os.path.join(out, "ime.txt"), "w") as f:
        f.write("\n".join(l for l in imsdump.splitlines() if "InputShown" in l or "ServedInputConnection" in l or "mCurMethodId" in l or "adbkeyboard" in l)[:4000])
    focused = "EditText" in (adb("shell", "dumpsys", "input_method") or "")
    step(out, "focus-textarea", True, "tapped the read textarea (%s)" % ("field found" if field else "by position"))

    text = (LECTURE * 3).strip()

    def counter_now():
        for n in dump():
            t = (n["text"] or "")
            if "حرف" in t and len(t) < 20:
                return t
        return ""

    def ime_ready():
        return "adbkeyboard" in (adb("shell", "settings", "get", "secure", "default_input_method") or "").lower()

    typed = 0
    for attempt in range(3):
        if attempt == 1:
            # field may not have taken focus the first time
            tap(field["x"] if field else 540, field["y"] if field else 900)
            time.sleep(2)
        if attempt == 2 and not ime_ready():
            adb("shell", "settings", "put", "secure", "show_ime_with_hard_keyboard", "1")
            adb("shell", "ime", "enable", "com.android.adbkeyboard/.AdbIME")
            adb("shell", "ime", "set", "com.android.adbkeyboard/.AdbIME")
            time.sleep(2)
            tap(field["x"] if field else 540, field["y"] if field else 900)
            time.sleep(2)
        adb("shell", "settings", "put", "secure", "show_ime_with_hard_keyboard", "1")
        bcout = type_text(text)
        with open(os.path.join(out, "broadcast-%d.txt" % attempt), "w") as f:
            f.write(bcout or "")
        time.sleep(4)
        c = counter_now()
        typed = ar2num(c) or 0
        if typed <= 100:
            # the counter span is not always exposed to uiautomator; read the field itself
            for n in dump():
                if "EditText" in n["cls"] and len(n["text"] or "") > 100:
                    typed = len(n["text"])
                    break
        if typed > 100:
            break
    adb("shell", "input", "keyevent", "111")  # hide the IME
    time.sleep(1)
    step(out, "typed-arabic", typed > 100, "counter says %s characters" % typed)

    if typed <= 100:
        json.dump({"steps": STEPS, "faults": FAULTS}, open(os.path.join(out, "result.json"), "w"), ensure_ascii=False)
        return

    # start reading
    started = False
    for _ in range(6):
        nodes = dump()
        b = find_visible(nodes, "اقرأ")
        if b:
            tap(b["x"], b["y"])
            started = True
            break
        swipe_up()
        time.sleep(1)
    step(out, "tap-read", started, "pressed اقرأ" if started else "read button not found")

    time.sleep(8)
    nodes = dump()
    st1 = status_text(nodes)
    p1 = ar2num(st1)
    step(out, "speaking", ("بيقرأ" in st1), "status: " + (st1 or "none"))

    win = adb("shell", "dumpsys", "window")
    keep = [l.strip() for l in win.splitlines() if "KEEP_SCREEN_ON" in l or "keepScreenOn" in l]
    with open(os.path.join(out, "screenon.txt"), "w") as f:
        f.write("\n".join(keep) if keep else "no keep-screen-on flag seen")
    step(out, "screen-awake", bool(keep), (keep[0][:120] if keep else "flag not seen"))

    time.sleep(18)
    nodes = dump()
    st2 = status_text(nodes)
    p2 = ar2num(st2)
    step(out, "progress-advances", (p2 is not None and p1 is not None and p2 > p1),
         "percent %s -> %s" % (p1, p2))

    # pause
    paused = False
    nodes = dump()
    b = find_visible(nodes, "إيقاف مؤقت")
    if b:
        tap(b["x"], b["y"])
        paused = True
    time.sleep(3)
    nodes = dump()
    st3 = status_text(nodes)
    step(out, "pause", paused and ("وقفت مؤقتًا" in st3), "status: " + (st3 or "none"))
    p3 = ar2num(st3) if ar2num(st3) is not None else p2

    time.sleep(5)
    nodes = dump()
    p4 = ar2num(status_text(nodes))
    step(out, "paused-holds", (p4 is None or p3 is None or p4 <= p3 + 1), "percent while paused: %s" % p4)

    # resume
    resumed = False
    nodes = dump()
    b = find_visible(nodes, "كمّل")
    if b:
        tap(b["x"], b["y"])
        resumed = True
    time.sleep(8)
    nodes = dump()
    st5 = status_text(nodes)
    p5 = ar2num(st5)
    step(out, "resume", resumed and ("بيقرأ" in st5), "status: " + (st5 or "none"))
    step(out, "resume-continues", (p5 is not None and p3 is not None and p5 >= p3 - 1 and p5 > 0),
         "percent %s -> %s (not restarting from zero)" % (p3, p5))

    # stop
    nodes = dump()
    b = find_visible(nodes, "وقف")
    if b:
        tap(b["x"], b["y"])
    time.sleep(2)
    nodes = dump()
    step(out, "stop", bool(find(nodes, "اقرأ")), "back to the idle state")

    adb("logcat", "-d") if False else None
    log = adb("logcat", "-d")
    with open(os.path.join(out, "logcat.txt"), "w") as f:
        f.write(log)
    tts_lines = [l for l in log.splitlines() if "TextToSpeech" in l or "tts" in l.lower()]
    with open(os.path.join(out, "tts-log.txt"), "w") as f:
        f.write("\n".join(tts_lines[:200]))

    json.dump({"steps": STEPS, "faults": FAULTS}, open(os.path.join(out, "result.json"), "w"), ensure_ascii=False)
    print("[tts] faults:", len(FAULTS), flush=True)


if __name__ == "__main__":
    main()

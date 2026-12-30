import re
import subprocess


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


sh("adb shell uiautomator dump /sdcard/ui.xml")
sh("adb pull /sdcard/ui.xml shots/ui-home.xml")
xml = sh("cat shots/ui-home.xml")
labels = []
for m in re.finditer(r"<node[^>]*>", xml):
    tag = m.group(0)
    for attr in ("text", "content-desc"):
        mm = re.search(attr + r'="([^"]*)"', tag)
        if mm and mm.group(1).strip():
            labels.append(mm.group(1).strip())
            break
print("HOME_LABELS:", " | ".join(labels[:40]))
for want in ["مهام الموبايل", "البطارية", "قواعد", "إصلاح", "المدخرات"]:
    print(f"HAS {want}: {any(want in x for x in labels)}")

import re
import subprocess
import sys
import time

PKG = "com.dollarbank.app"


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def shot(tag):
    sh(f"adb exec-out screencap -p > shots/{tag}.png")


def nodes(tag):
    sh("adb shell uiautomator dump /sdcard/ui.xml")
    sh(f"adb pull /sdcard/ui.xml shots/ui-{tag}.xml")
    xml = sh(f"cat shots/ui-{tag}.xml")
    out = []
    for m in re.finditer(r"<node[^>]*>", xml):
        tagx = m.group(0)
        label = ""
        for attr in ("text", "content-desc"):
            mm = re.search(attr + r'="([^"]*)"', tagx)
            if mm and mm.group(1).strip():
                label = mm.group(1)
                break
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tagx)
        if not b:
            continue
        x1, y1, x2, y2 = map(int, b.groups())
        out.append({
            "label": label,
            "clickable": 'clickable="true"' in tagx,
            "cx": (x1 + x2) // 2,
            "cy": (y1 + y2) // 2,
        })
    return out, xml


print("############ the game loads and the repair chip is there ############")
time.sleep(8)
shot("db-start")
ns, xml = nodes("start")
labels = [n["label"] for n in ns if n["label"]]
print("LABELS:", " | ".join(labels[:30]))
webview = "android.webkit.WebView" in xml or "WebView" in xml
print(f"WEBVIEW_PRESENT {webview}")

# the chip is drawn inside the page, so it shows up as a node with the label إصلاح
hit = None
for n in ns:
    if "إصلاح" in n["label"]:
        hit = n
        break
print("REPAIR_NODE", hit)
if not hit:
    print("NO REPAIR CHIP VISIBLE — dumping the tree for the next attempt")
    print(xml[:4000])
    sys.exit(3)

print(f"TAP repair at ({hit['cx']},{hit['cy']})")
sh(f"adb shell input tap {hit['cx']} {hit['cy']}")
time.sleep(10)
shot("db-after-repair")
ns2, xml2 = nodes("after")
labels2 = [n["label"] for n in ns2 if n["label"]]
print("LABELS AFTER:", " | ".join(labels2[:30]))
print("PANEL_PRESENT", any(("إصلاح" in x) or ("مفيش حاجة غلط" in x) or ("السيرفر" in x) for x in labels2))

print("############ the game still plays: tap and look for the number to move ############")
print(sh("adb shell dumpsys window | grep -i mCurrentFocus | head -2"))
print("DONE")

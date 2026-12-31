#!/usr/bin/env bash
# حساب أرقام: launch, tap «اختار صورة» by coordinates (WebView content is not in
# the uiautomator tree), pick the pushed receipt image in the system picker, wait
# for the OCR, then capture the totals screen.
set -uo pipefail
APK="$1"; LABEL="$2"; OUT="/tmp/diag/$LABEL"; mkdir -p "$OUT"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
AAPT=$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt
adb wait-for-device
for _ in $(seq 1 60); do b=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r'); [ "$b" = "1" ] && break; sleep 3; done
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global "$s" 0 >/dev/null 2>&1 || true; done
bad=$("$AAPT" dump badging "$APK" 2>&1); echo "$bad" > "$OUT/badging.txt"
pkg=$(printf '%s' "$bad" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
act=$(printf '%s' "$bad" | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
adb push /tmp/receipt-test.png /sdcard/Pictures/receipt-test.png >/dev/null 2>&1
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Pictures/receipt-test.png >/dev/null 2>&1
adb install -r -g "$APK" > "$OUT/install.txt" 2>&1; tail -2 "$OUT/install.txt"
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -W -n "$pkg/$act" > "$OUT/launch.txt" 2>&1; tail -3 "$OUT/launch.txt"
sleep 6; adb exec-out screencap -p > "$OUT/shot-1-launch.png"
adb shell input tap 540 540
sleep 5; adb exec-out screencap -p > "$OUT/shot-2-picker.png"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-picker.xml" >/dev/null 2>&1
python3 - "$OUT/ui-picker.xml" > /tmp/tap.txt <<'PY'
import sys, re, xml.etree.ElementTree as ET
try: t=ET.parse(sys.argv[1])
except Exception: print(''); raise SystemExit
for n in t.iter('node'):
    tx=(n.get('text') or '')+' '+(n.get('content-desc') or '')
    if 'receipt' in tx.lower():
        m=re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', n.get('bounds') or '')
        if m:
            x1,y1,x2,y2=map(int,m.groups()); print('%d %d'%((x1+x2)//2,(y1+y2)//2)); raise SystemExit
print('')
PY
TAP=$(cat /tmp/tap.txt); echo "image tap: ${TAP:-none}"
if [ -z "$TAP" ]; then TAP="178 1550"; echo "no text node for the thumbnail; tapping the first tile at $TAP"; fi
adb shell input tap $TAP
sleep 3; adb exec-out screencap -p > "$OUT/shot-2b-after-pick.png"
sleep 40; adb exec-out screencap -p > "$OUT/shot-3-result.png"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-result.xml" >/dev/null 2>&1
sleep 3; adb exec-out screencap -p > "$OUT/shot-9-final.png"
adb logcat -d > "$OUT/logcat-full.txt" 2>/dev/null
grep -iE 'FATAL|ANR in|chromium|console|numocr|tesseract' "$OUT/logcat-full.txt" | tail -80 > "$OUT/logcat-app.txt"
adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
ls -l "$OUT"

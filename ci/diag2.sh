#!/usr/bin/env bash
# Verify one APK on the running emulator.
#   diag2.sh <apk> <label> <mode>      mode = launch | picker | chip
set -uo pipefail
APK="$1"; LABEL="$2"; MODE="${3:-launch}"; OUT="/tmp/diag/$LABEL"; mkdir -p "$OUT"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
AAPT=$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt
adb wait-for-device
for _ in $(seq 1 60); do b=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r'); [ "$b" = "1" ] && break; sleep 3; done
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global "$s" 0 >/dev/null 2>&1 || true; done
echo "sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
adb shell dumpsys webviewupdate 2>/dev/null | grep -iE 'Current WebView package' | head -2 | tee "$OUT/webview.txt"
bad=$("$AAPT" dump badging "$APK" 2>&1); echo "$bad" > "$OUT/badging.txt"
pkg=$(printf '%s' "$bad" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
act=$(printf '%s' "$bad" | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
echo "pkg=$pkg act=$act" | tee "$OUT/apk.txt"
adb logcat -c >/dev/null 2>&1 || true
adb install -r -g "$APK" > "$OUT/install.txt" 2>&1; tail -2 "$OUT/install.txt"
adb root >/dev/null 2>&1 || true; sleep 3; adb wait-for-device

tap_text() { # dump ui, tap the first node whose text/desc contains $1
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
  local c
  c=$(python3 - "$1" <<'PY'
import sys, re, xml.etree.ElementTree as ET
needle = sys.argv[1]
try:
    t = ET.parse('/tmp/ui.xml')
except Exception:
    print(''); raise SystemExit
for n in t.iter('node'):
    tx = (n.get('text') or '') + ' ' + (n.get('content-desc') or '')
    if needle in tx:
        b = n.get('bounds') or ''
        m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b)
        if m:
            x1,y1,x2,y2 = map(int, m.groups())
            print('%d %d' % ((x1+x2)//2, (y1+y2)//2)); raise SystemExit
print('')
PY
)
  if [ -n "$c" ]; then echo "tap '$1' at $c"; adb shell input tap $c; return 0; fi
  echo "no node matching '$1'"; return 1
}

if [ "$MODE" = "picker" ]; then
  adb push /tmp/receipt-test.png /sdcard/Pictures/receipt-test.png >/dev/null 2>&1
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Pictures/receipt-test.png >/dev/null 2>&1
  sleep 2
fi

adb shell am start -W -n "$pkg/$act" > "$OUT/launch.txt" 2>&1; tail -4 "$OUT/launch.txt"
sleep 6
# the immersive-mode bubble ("Viewing full screen") sits over the app's header: dismiss it
tap_text "Got it" || tap_text "GOT IT" || true
sleep 2; adb exec-out screencap -p > "$OUT/shot-1-launch.png"

if [ "$MODE" = "chip" ]; then
  tap_text "عمرو" || true
  sleep 3; adb exec-out screencap -p > "$OUT/shot-2-after-chip.png"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-after-chip.xml" >/dev/null 2>&1
fi

if [ "$MODE" = "picker" ]; then
  tap_text "اختار صورة" || true
  sleep 4; adb exec-out screencap -p > "$OUT/shot-2-picker.png"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-picker.xml" >/dev/null 2>&1
  tap_text "receipt-test" || tap_text "receipt" || tap_text "Images" || tap_text "صور" || true
  sleep 25; adb exec-out screencap -p > "$OUT/shot-3-result.png"
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-result.xml" >/dev/null 2>&1
fi

sleep 4; adb exec-out screencap -p > "$OUT/shot-9-final.png"
adb logcat -d > "$OUT/logcat-full.txt" 2>/dev/null
grep -iE 'FATAL EXCEPTION|AndroidRuntime: E|ANR in |chromium|console|Habibti|numocr' "$OUT/logcat-full.txt" | tail -120 > "$OUT/logcat-app.txt"
for p in /data/data/$pkg/files/last_crash.txt /sdcard/Android/data/$pkg/files/last_crash.txt; do echo "--- $p" >> "$OUT/crashfile.txt"; adb shell cat "$p" 2>&1 | head -40 >> "$OUT/crashfile.txt"; done
adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
ls -l "$OUT"

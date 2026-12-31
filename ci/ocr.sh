#!/usr/bin/env bash
# حساب أرقام: launch, open the picker, wait for the pushed receipt tile to appear,
# tap it, wait for the OCR, then capture the totals screen.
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

TAP=""
for i in $(seq 1 12); do
  adb shell uiautomator dump /sdcard/ui2.xml >/dev/null 2>&1
  adb pull /sdcard/ui2.xml /tmp/ui2.xml >/dev/null 2>&1
  TAP=$(python3 ci/pick.py /tmp/ui2.xml)
  if [ -n "$TAP" ]; then break; fi
  echo "waiting for the photo tile ($i)"
  sleep 3
done
echo "image tap: ${TAP:-none}"
if [ -n "$TAP" ]; then adb shell input tap $TAP; fi
sleep 3; adb exec-out screencap -p > "$OUT/shot-2b-after-pick.png"
sleep 40; adb exec-out screencap -p > "$OUT/shot-3-result.png"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui-result.xml" >/dev/null 2>&1
sleep 3; adb exec-out screencap -p > "$OUT/shot-9-final.png"
adb logcat -d > "$OUT/logcat-full.txt" 2>/dev/null
grep -iE 'FATAL|ANR in|chromium|console|numocr|tesseract' "$OUT/logcat-full.txt" | tail -80 > "$OUT/logcat-app.txt"
adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
ls -l "$OUT"

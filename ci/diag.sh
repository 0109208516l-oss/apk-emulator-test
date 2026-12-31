#!/usr/bin/env bash
# Diagnose one APK on the running emulator: install, launch, capture screenshots
# over time, the full app logcat, the WebView console, the UI tree and any crash
# file the app itself wrote.
set -uo pipefail
APK="$1"; LABEL="$2"; OUT="/tmp/diag/$LABEL"
mkdir -p "$OUT"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
AAPT=$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt
adb wait-for-device
for _ in $(seq 1 60); do b=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r'); [ "$b" = "1" ] && break; sleep 3; done
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
for s in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global "$s" 0 >/dev/null 2>&1 || true; done
echo "sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
adb shell dumpsys webviewupdate 2>/dev/null | grep -iE 'Current WebView package|versionName' | head -4 | tee "$OUT/webview.txt"
bad=$("$AAPT" dump badging "$APK" 2>&1); echo "$bad" > "$OUT/badging.txt"
pkg=$(printf '%s' "$bad" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
act=$(printf '%s' "$bad" | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
echo "pkg=$pkg act=$act" | tee "$OUT/apk.txt"
adb logcat -c >/dev/null 2>&1 || true
adb install -r -g "$APK" > "$OUT/install.txt" 2>&1; tail -3 "$OUT/install.txt"
adb root >/dev/null 2>&1 || true; sleep 3; adb wait-for-device
adb shell am start -W -n "$pkg/$act" > "$OUT/launch.txt" 2>&1; tail -5 "$OUT/launch.txt"
sleep 5;  adb exec-out screencap -p > "$OUT/shot-05s.png"
sleep 5;  adb exec-out screencap -p > "$OUT/shot-10s.png"
sleep 8;  adb exec-out screencap -p > "$OUT/shot-18s.png"
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "$OUT/ui.xml" >/dev/null 2>&1
adb shell dumpsys window 2>/dev/null | grep -iE 'mCurrentFocus|mFocusedApp' | head -3 > "$OUT/focus.txt"
adb logcat -d > "$OUT/logcat-full.txt" 2>/dev/null
grep -iE 'FATAL EXCEPTION|AndroidRuntime|ANR in |chromium|console|Habibti|WebView|numocr|habibti' "$OUT/logcat-full.txt" | tail -200 > "$OUT/logcat-app.txt"
for p in /data/data/$pkg/files/last_crash.txt /sdcard/Android/data/$pkg/files/last_crash.txt /storage/emulated/0/Android/data/$pkg/files/last_crash.txt; do
  echo "--- $p" >> "$OUT/crashfile.txt"; adb shell cat "$p" 2>&1 | head -60 >> "$OUT/crashfile.txt"
done
adb shell ls -la /data/data/$pkg/files /sdcard/Android/data/$pkg/files >> "$OUT/crashfile.txt" 2>&1
adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
echo "== files:"; ls -l "$OUT"

#!/usr/bin/env bash
mkdir -p shots
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
export PATH="$SDK/platform-tools:$SDK/emulator:$PATH"

adb wait-for-device
for _ in $(seq 1 90); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 3
done
adb shell input keyevent 82 >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
for s in window_animation_scale transition_animation_scale animator_duration_scale; do
  adb shell settings put global "$s" 0 >/dev/null 2>&1 || true
done
adb shell svc power stayon true >/dev/null 2>&1 || true

SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
REL=$(adb shell getprop ro.build.version.release | tr -d '\r')
echo "sdk=$SDK release=$REL" | tee shots/micproof-sdk.txt

echo "== download app"
gdown "https://drive.google.com/uc?id=13J1fALn6jCZWmAk3DKGee2T8dC26-QGO&export=download" -O /tmp/app.apk >/dev/null 2>&1
ls -la /tmp/app.apk || true

echo "== download shizuku"
curl -sSL --retry 3 -o /tmp/shizuku.apk "https://github.com/RikkaApps/Shizuku/releases/download/v13.6.0/shizuku-v13.6.0.r1086.2650830c-release.apk"
ls -la /tmp/shizuku.apk || true

adb install -r /tmp/shizuku.apk > shots/micproof-shizuku-install.txt 2>&1
adb install -r /tmp/app.apk > shots/micproof-install.txt 2>&1
tail -2 shots/micproof-install.txt
adb shell dumpsys package com.instinct.micproof2 2>/dev/null | grep -iE "versionCode|versionName|minSdk|targetSdk" | head -5 | tee shots/micproof-pkg.txt

echo "== keep shizuku app alive (it was frozen last run)"
adb shell settings put global cached_apps_freezer disabled >/dev/null 2>&1 || true
adb shell dumpsys deviceidle whitelist +moe.shizuku.privileged.api >/dev/null 2>&1 || true
adb shell cmd deviceidle whitelist +moe.shizuku.privileged.api >/dev/null 2>&1 || true

echo "== start shizuku as shell"
APKPATH=$(adb shell pm path moe.shizuku.privileged.api | tr -d '\r' | sed -n 's/^package://p' | head -1)
DIR=$(dirname "$APKPATH")
ABI=$(adb shell "ls $DIR/lib" 2>/dev/null | tr -d '\r' | head -1)
echo "apk=$APKPATH dir=$DIR abi=$ABI" | tee shots/micproof-shizuku-start.txt
adb shell "$DIR/lib/$ABI/libshizuku.so" >> shots/micproof-shizuku-start.txt 2>&1
sleep 6
adb shell ps -A 2>/dev/null | grep -i shizuku >> shots/micproof-shizuku-start.txt 2>&1
cat shots/micproof-shizuku-start.txt

dump_ui() {
  adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml "$1" >/dev/null 2>&1
  grep -o 'text="[^"]*"' "$1" 2>/dev/null | sort -u | head -20
}

tap_text() {
  adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
  xy=$(python3 - "$@" <<'PY'
import sys, re
wants = sys.argv[1:]
try:
    s = open('/tmp/ui.xml', encoding='utf-8').read()
except Exception:
    print(''); raise SystemExit
for m in re.finditer(r'<node[^>]*>', s):
    tag = m.group(0)
    tm = re.search(r'text="([^"]*)"', tag)
    dm = re.search(r'content-desc="([^"]*)"', tag)
    label = ((tm.group(1) if tm else '') + ' ' + (dm.group(1) if dm else ''))
    for w in wants:
        if w and w in label:
            b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
            if b:
                x1, y1, x2, y2 = map(int, b.groups())
                print('%d %d' % ((x1 + x2) // 2, (y1 + y2) // 2))
                raise SystemExit
print('')
PY
)
  if [ -n "$xy" ]; then adb shell input tap $xy; echo "tapped [$*] at $xy"; else echo "no match for [$*]"; fi
}

adb logcat -c >/dev/null 2>&1 || true
echo "== open shizuku app first so its process is alive"
{
  echo "-- resolve activity"
  adb shell cmd package resolve-activity --brief moe.shizuku.privileged.api 2>&1
  ACT=$(adb shell cmd package resolve-activity --brief moe.shizuku.privileged.api 2>/dev/null | tail -1 | tr -d '\r')
  echo "ACT=$ACT"
  if [ -n "$ACT" ]; then adb shell am start -n "$ACT" 2>&1; fi
  sleep 8
  adb exec-out screencap -p > shots/micproof-shizuku-ui.png
  adb shell uiautomator dump /sdcard/sui.xml >/dev/null 2>&1; adb pull /sdcard/sui.xml shots/micproof-shizuku-ui.xml >/dev/null 2>&1
  echo "-- shizuku ui texts"
  grep -o 'text="[^"]*"' shots/micproof-shizuku-ui.xml 2>/dev/null | sort -u | head -20
} > shots/micproof-shizuku-ui.txt 2>&1
cat shots/micproof-shizuku-ui.txt
sleep 1
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
sleep 2
adb shell ps -A 2>/dev/null | grep -i shizuku >> shots/micproof-shizuku-ui.txt 2>&1
cat shots/micproof-shizuku-ui.txt
adb shell am start -n com.instinct.micproof2/com.instinct.micproof.MainActivity > shots/micproof-launch.txt 2>&1
cat shots/micproof-launch.txt
sleep 6
adb exec-out screencap -p > shots/micproof-1.png
echo "-- ui1"; dump_ui shots/micproof-ui1.xml

echo "== tap start"
tap_text "ابدأ الاختبار" "ابدأ" "الاختبار"
sleep 5
adb exec-out screencap -p > shots/micproof-2.png
echo "-- ui2"; dump_ui shots/micproof-ui2.xml

echo "== allow shizuku if asked"
for i in 1 2 3 4 5 6 7 8; do
  tap_text "Allow" "ALLOW" "السماح" "سماح" "OK" "موافق" "Start" "ابدأ" "Grant"
  sleep 5
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml "shots/micproof-try$i.xml" >/dev/null 2>&1
  adb exec-out screencap -p > shots/micproof-3.png
  echo "-- ui3 try $i"; dump_ui shots/micproof-ui3.xml
done

sleep 25
adb exec-out screencap -p > shots/micproof-4.png
echo "-- ui4"; dump_ui shots/micproof-ui4.xml

adb logcat -d -v threadtime > shots/micproof-logcat.txt 2>&1
grep -iE "micproof|AudioPolicy|registerAudioPolicy|Shizuku|SecurityException" shots/micproof-logcat.txt | tail -60 > shots/micproof-logcat-filtered.txt 2>&1
cat shots/micproof-logcat-filtered.txt | tail -30
echo "== done"

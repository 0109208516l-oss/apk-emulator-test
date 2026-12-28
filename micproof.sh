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

echo "== start shizuku as shell"
APKPATH=$(adb shell pm path moe.shizuku.privileged.api | tr -d '\r' | sed -n 's/^package://p' | head -1)
DIR=$(dirname "$APKPATH")
ABI=$(adb shell "ls $DIR/lib" 2>/dev/null | tr -d '\r' | head -1)
echo "apk=$APKPATH dir=$DIR abi=$ABI" | tee shots/micproof-shizuku-start.txt
adb shell "$DIR/lib/$ABI/libshizuku.so" >> shots/micproof-shizuku-start.txt 2>&1
sleep 5
adb shell ps -A 2>/dev/null | grep -i shizuku >> shots/micproof-shizuku-start.txt 2>&1
cat shots/micproof-shizuku-start.txt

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

adb shell am start -W -n com.instinct.micproof/.MainActivity > shots/micproof-launch.txt 2>&1
sleep 15
adb shell dumpsys activity activities > shots/micproof-activities.txt 2>&1
grep -E 'mResumedActivity|topResumedActivity' shots/micproof-activities.txt > shots/micproof-resumed.txt 2>&1 || true
adb exec-out screencap -p > shots/micproof-1.png

echo "== tap start"
tap_text "ابدأ الاختبار"
sleep 5
adb exec-out screencap -p > shots/micproof-2.png
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml shots/micproof-ui2.xml >/dev/null 2>&1
cat shots/micproof-ui2.xml 2>/dev/null | grep -o 'text="[^"]*"' | sort -u | head -20

echo "== allow shizuku if asked"
tap_text "Allow" "ALLOW" "السماح" "سماح" "OK"
sleep 6
adb exec-out screencap -p > shots/micproof-3.png
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml shots/micproof-ui3.xml >/dev/null 2>&1

sleep 10
adb exec-out screencap -p > shots/micproof-4.png
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1; adb pull /sdcard/ui.xml shots/micproof-ui4.xml >/dev/null 2>&1
cat shots/micproof-ui4.xml 2>/dev/null | grep -o 'text="[^"]*"' | sort -u | head -20

adb logcat -d -v threadtime > shots/micproof-logcat.txt 2>&1
grep -iE "micproof|AudioPolicy|registerAudioPolicy|Shizuku" shots/micproof-logcat.txt | tail -40 > shots/micproof-logcat-filtered.txt 2>&1
echo "== done"

#!/usr/bin/env bash
# Playhead + live counter + play/stop button proof for the sawt recorder build.
set -uo pipefail
mkdir -p shots
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

adb wait-for-device
for _ in $(seq 1 60); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 3
done
adb shell input keyevent 82 >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
adb shell settings put system screen_off_timeout 1800000 >/dev/null 2>&1 || true

APK=/tmp/sawt-playtest.apk
curl -sSL --retry 3 --max-time 900 -o "$APK" https://raw.githubusercontent.com/0109208516l-oss/apk-emulator-test/main/apks/sawt-1.3-playtest.apk
{ ls -l "$APK"; sha256sum "$APK"; } > shots/sawtplay-apk.txt 2>&1

adb install -r -g "$APK" > shots/sawtplay-install.txt 2>&1
cat shots/sawtplay-install.txt
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -W -n com.instinct.sawt/com.instinct.sawt.MainActivity > shots/sawtplay-launch.txt 2>&1

grab () {
  adb exec-out screencap -p > "shots/sawtplay-$1.png"
  adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/sawtplay-$1-ui.xml" >/dev/null 2>&1
  echo "captured $1"
}

sleep 9;  grab 1
sleep 7;  grab 2
sleep 14; grab 3

adb logcat -d -v threadtime > shots/sawtplay-logcat.txt 2>&1
echo "== done"

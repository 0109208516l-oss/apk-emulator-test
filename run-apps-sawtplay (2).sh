#!/usr/bin/env bash
# صوت recorder proof: (a) the live elapsed counter while recording, (b) the
# playhead + current/total counter during playback, (c) the play button in its
# stop state, (d) the button back to play after the clip ends.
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

APK=/tmp/sawt-playtest2.apk
curl -sSL --retry 3 --max-time 900 -o "$APK" https://raw.githubusercontent.com/0109208516l-oss/apk-emulator-test/main/apks/sawt-1.3-playtest2.apk
{ ls -l "$APK"; sha256sum "$APK"; } > shots/sawtplay2-apk.txt 2>&1

adb install -r -g "$APK" > shots/sawtplay2-install.txt 2>&1
cat shots/sawtplay2-install.txt
adb logcat -c >/dev/null 2>&1 || true
adb shell am start -W -n com.instinct.sawt/com.instinct.sawt.MainActivity > shots/sawtplay2-launch.txt 2>&1

grab () {
  adb exec-out screencap -p > "shots/sawtplay2-$1.png"
  adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/sawtplay2-$1-ui.xml" >/dev/null 2>&1
  echo "captured $1"
}

sleep 5;  grab rec        # recording, elapsed counter running
sleep 11; grab play1      # mid playback, playhead + counter, stop button
sleep 7;  grab play2      # further along, counter advanced
sleep 15; grab end        # clip finished: play button back

adb logcat -d -v threadtime > shots/sawtplay2-logcat.txt 2>&1
echo "== done"

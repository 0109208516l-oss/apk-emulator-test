#!/usr/bin/env bash
mkdir -p shots
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
export PATH="$SDK/platform-tools:$SDK/emulator:$PATH"

adb wait-for-device
for _ in $(seq 1 90); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 3
done
adb shell svc power stayon true >/dev/null 2>&1 || true

SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
REL=$(adb shell getprop ro.build.version.release | tr -d '\r')
echo "sdk=$SDK release=$REL" | tee shots/shelltest15-sdk.txt

ls -la micproof-shelltest.jar | tee shots/shelltest15-file.txt
adb push micproof-shelltest.jar /data/local/tmp/micproof-shelltest.jar >> shots/shelltest15-file.txt 2>&1
adb shell ls -la /data/local/tmp/micproof-shelltest.jar >> shots/shelltest15-file.txt 2>&1
cat shots/shelltest15-file.txt

echo "== run as shell (uid 2000) via app_process"
adb logcat -c >/dev/null 2>&1 || true
adb shell 'id' > shots/shelltest15-id.txt 2>&1
timeout 90 adb shell 'CLASSPATH=/data/local/tmp/micproof-shelltest.jar app_process /system/bin com.instinct.micproof.ShellTest' > shots/shelltest15.txt 2>&1
echo "exit=$?" | tee -a shots/shelltest15.txt
cat shots/shelltest15.txt

echo "== logcat for our tag"
adb logcat -d -v threadtime > shots/shelltest15-logcat.txt 2>&1
grep -iE 'MICPROOF_SHELL|AudioPolicy|registerAudioPolicy|audioserver|MODIFY_AUDIO_ROUTING|SecurityException' shots/shelltest15-logcat.txt | tail -80 > shots/shelltest15-logcat-filtered.txt 2>&1
cat shots/shelltest15-logcat-filtered.txt | tail -40

echo "== logcat after timeout"
adb logcat -d -v threadtime | grep -iE "MICPROOF_SHELL" | tail -60 > shots/shelltest15-tag.txt 2>&1
cat shots/shelltest15-tag.txt
echo "== done"

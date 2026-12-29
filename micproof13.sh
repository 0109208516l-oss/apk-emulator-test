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
adb shell input keyevent 82 >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true

SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
REL=$(adb shell getprop ro.build.version.release | tr -d '\r')
echo "sdk=$SDK release=$REL" | tee shots/rectest-sdk.txt
adb shell 'id' > shots/rectest-id.txt 2>&1

adb push micproof-rectest.jar /data/local/tmp/micproof-rectest.jar > shots/rectest-file.txt 2>&1
adb shell ls -la /data/local/tmp/micproof-rectest.jar >> shots/rectest-file.txt 2>&1
adb shell appops get com.android.shell RECORD_AUDIO >> shots/rectest-file.txt 2>&1
cat shots/rectest-file.txt

echo "== run recorder test as shell"
adb logcat -c >/dev/null 2>&1 || true
timeout 150 adb shell 'CLASSPATH=/data/local/tmp/micproof-rectest.jar app_process /system/bin com.instinct.micproof.ShellRecordTest' > shots/rectest.txt 2>&1
echo "exit=$?" | tee -a shots/rectest.txt
cat shots/rectest.txt

echo "== pull recording"
adb pull /data/local/tmp/micproof-rec.wav shots/micproof-rec.wav >> shots/rectest.txt 2>&1
ls -la shots/micproof-rec.wav >> shots/rectest.txt 2>&1
tail -3 shots/rectest.txt

adb logcat -d -v threadtime > shots/rectest-logcat.txt 2>&1
grep -iE 'MICPROOF_REC|AudioRecord|AudioFlinger|AudioPolicy' shots/rectest-logcat.txt | tail -60 > shots/rectest-logcat-filtered.txt 2>&1
tail -20 shots/rectest-logcat-filtered.txt
echo "== done"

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
echo "sdk=$SDK release=$REL" | tee shots/e2e-sdk.txt

echo "== install recorder app"
adb install -r Recorder-1.0.apk > shots/e2e-install.txt 2>&1
tail -2 shots/e2e-install.txt
adb shell pm grant com.instinct.recorder android.permission.RECORD_AUDIO >> shots/e2e-install.txt 2>&1
adb shell appops set com.instinct.recorder RECORD_AUDIO allow >> shots/e2e-install.txt 2>&1
adb shell dumpsys package com.instinct.recorder | grep -i RECORD_AUDIO >> shots/e2e-install.txt 2>&1
tail -4 shots/e2e-install.txt

echo "== push injector"
adb push micproof-inject.jar /data/local/tmp/micproof-inject.jar >> shots/e2e-install.txt 2>&1
tail -1 shots/e2e-install.txt

echo "== start injector in background (shell uid, registers policy, plays tone 30s)"
adb logcat -c >/dev/null 2>&1 || true
adb shell 'CLASSPATH=/data/local/tmp/micproof-inject.jar app_process /system/bin com.instinct.micproof.ShellRecordTest inject' > shots/e2e-inject.txt 2>&1 &
INJPID=$!
sleep 6
cat shots/e2e-inject.txt

echo "== start recorder app"
adb shell am start -n com.instinct.recorder/com.instinct.recorder.RecorderActivity > shots/e2e-launch.txt 2>&1
cat shots/e2e-launch.txt
sleep 22
adb exec-out screencap -p > shots/e2e-screen.png

echo "== pull recording"
adb shell ls -la /sdcard/Android/data/com.instinct.recorder/files/ >> shots/e2e-pull.txt 2>&1
adb pull /sdcard/Android/data/com.instinct.recorder/files/rec.wav shots/e2e-rec.wav >> shots/e2e-pull.txt 2>&1
ls -la shots/e2e-rec.wav >> shots/e2e-pull.txt 2>&1
cat shots/e2e-pull.txt

echo "== stop injector (do not wait: app_process stays alive)"
adb shell 'pkill -f app_process' >/dev/null 2>&1 || true
kill $INJPID 2>/dev/null || true
sleep 1
echo "== injector output"
cat shots/e2e-inject.txt

adb logcat -d -v threadtime > shots/e2e-logcat.txt 2>&1
grep -iE 'MICPROOF_APP|MICPROOF_REC|startInput|registerAudioPolicy|REMOTE_SUBMIX' shots/e2e-logcat.txt | tail -80 > shots/e2e-logcat-filtered.txt 2>&1
tail -30 shots/e2e-logcat-filtered.txt
echo "== done"

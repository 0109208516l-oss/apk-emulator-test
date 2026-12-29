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
echo "sdk=$SDK release=$REL" | tee shots/apptest-sdk.txt

echo "== install recorder app"
adb install -r Recorder-1.0.apk > shots/apptest-install.txt 2>&1
tail -2 shots/apptest-install.txt
adb shell pm grant com.instinct.recorder android.permission.RECORD_AUDIO >> shots/apptest-install.txt 2>&1
adb shell appops set com.instinct.recorder RECORD_AUDIO allow >> shots/apptest-install.txt 2>&1
adb shell dumpsys package com.instinct.recorder | grep -i RECORD_AUDIO >> shots/apptest-install.txt 2>&1
tail -4 shots/apptest-install.txt

echo "== push injector"
adb push micproof-inject.jar /data/local/tmp/micproof-inject.jar >> shots/apptest-install.txt 2>&1
tail -1 shots/apptest-install.txt

echo "== start injector in background (shell uid, registers policy, plays tone 30s)"
adb logcat -c >/dev/null 2>&1 || true
adb shell 'CLASSPATH=/data/local/tmp/micproof-inject.jar app_process /system/bin com.instinct.micproof.ShellRecordTest inject' > shots/apptest-inject.txt 2>&1 &
INJPID=$!
sleep 6
cat shots/apptest-inject.txt

echo "== start recorder app"
adb shell am start -n com.instinct.recorder/com.instinct.recorder.RecorderActivity > shots/apptest-launch.txt 2>&1
cat shots/apptest-launch.txt
sleep 22
adb exec-out screencap -p > shots/apptest-screen.png

echo "== pull recording"
adb shell ls -la /sdcard/Android/data/com.instinct.recorder/files/ >> shots/apptest-pull.txt 2>&1
adb pull /sdcard/Android/data/com.instinct.recorder/files/rec.wav shots/app-rec.wav >> shots/apptest-pull.txt 2>&1
ls -la shots/app-rec.wav >> shots/apptest-pull.txt 2>&1
cat shots/apptest-pull.txt

wait $INJPID 2>/dev/null || true
echo "== injector output"
cat shots/apptest-inject.txt

adb logcat -d -v threadtime > shots/apptest-logcat.txt 2>&1
grep -iE 'MICPROOF_APP|MICPROOF_REC|startInput|registerAudioPolicy|REMOTE_SUBMIX' shots/apptest-logcat.txt | tail -80 > shots/apptest-logcat-filtered.txt 2>&1
tail -30 shots/apptest-logcat-filtered.txt
echo "== done"

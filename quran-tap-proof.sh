#!/usr/bin/env bash
# Quran 8.4 tap proof: does the next-surah button actually advance playback, and
# does previous bring it back?
#
# No hardcoded coordinates: it dumps the accessibility tree, prints every
# clickable node with its bounds, taps the node labelled «التالي» / «السابق»
# (the build gives them content descriptions), and reads the app's own saved
# state after each tap to see whether the surah index moved.
set -x

PKG=com.instinct.quran2
DATA=/data/data/$PKG
mkdir -p shots

curl -sSL "$APK_URL" -o /tmp/quran.apk
ls -l /tmp/quran.apk

adb wait-for-device
adb root >/dev/null 2>&1 || true
sleep 6
adb wait-for-device
adb install -r -g /tmp/quran.apk 2>&1 | tail -3

adb shell am force-stop $PKG
adb shell pm clear $PKG >/dev/null 2>&1 || true
adb shell am start -W -n $PKG/$PKG.MainActivity >/dev/null 2>&1 || true
echo "waiting for playback to start"
sleep 25
adb exec-out screencap -p > shots/quran-before.png || true

# From here on python drives adb, so no state has to survive between shell steps.
python3 ./quran-tap.py

echo "===== logcat (player only) ====="
adb logcat -d -t 600 2>/dev/null | grep -i -E "quran|ExoPlayer|MediaPlayer|surah|سورة" | tail -80

git config user.email "instinct@localhost"
git config user.name "instinct"
git add shots || true
git commit -m "quran tap proof" || true
git push || true

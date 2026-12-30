#!/usr/bin/env bash
# Quran player proof on a real emulator, in two phases:
#   1. auto-advance: start on Al-Fatiha, wait 65s with no input, confirm it moved
#      on to Al-Baqara by itself.
#   2. the manual buttons: tap «التالي» and «السابق» from the accessibility tree and
#      confirm the surah moves each time.
# Nothing is hardcoded: the surah is read from the screen's own text, and the
# buttons are found by their content descriptions.
set -x

PKG=com.instinct.quran2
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
echo "letting playback start before the no-input window"
sleep 25

python3 ./quran-tap.py
RC=$?

echo "===== logcat (player only) ====="
adb logcat -d -t 800 2>/dev/null | grep -i -E "quran|ExoPlayer|MediaPlayer|surah|سورة" | tail -80

git config user.email "instinct@localhost"
git config user.name "instinct"
git add shots || true
git commit -m "quran auto-advance + tap proof" || true
git push || true

exit $RC

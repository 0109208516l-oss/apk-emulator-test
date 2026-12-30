#!/usr/bin/env bash
# Dollar Bank proof: the repaired build installs, the game loads, the «إصلاح» chip
# is on the page, and tapping it reaches the private server.
set -x
PKG=com.dollarbank.app
mkdir -p shots
curl -sSL "$APK_URL" -o /tmp/db.apk
ls -l /tmp/db.apk
adb wait-for-device
adb root >/dev/null 2>&1 || true
sleep 6
adb wait-for-device
adb install -r -g /tmp/db.apk 2>&1 | tail -3
adb shell am force-stop $PKG
adb shell am start -W -n $PKG/$PKG.MainActivity >/dev/null 2>&1 || true
python3 ./dollarbank-proof.py
RC=$?
echo "===== logcat (webview/console) ====="
adb logcat -d -t 600 2>/dev/null | grep -i -E "chromium|console|webview|dollarbank" | tail -40
git config user.email "instinct@localhost"
git config user.name "instinct"
git add shots || true
git commit -m "dollarbank proof" || true
git push || true
exit $RC

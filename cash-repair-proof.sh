#!/usr/bin/env bash
# Proof for the CaSh «إصلاح» path against the private repair server.
# Called by .github/workflows/cash-repair-proof.yml inside the emulator step.
#
# RUNS=offline : network off -> launch -> the automatic heal must repair the seeded
#                state locally and its report must say the server was unreachable.
# RUNS=online  : same seeded state, network on -> the heal must come from the server.
# RUNS=both    : offline first, then online.
set -x

PKG=com.manhazem.felousy
PREFS=/data/data/$PKG/shared_prefs/felousy_v1.xml
mkdir -p shots

curl -sSL "$APK_URL" -o /tmp/cash.apk
ls -l /tmp/cash.apk

adb wait-for-device
adb root >/dev/null 2>&1 || true
sleep 6
adb wait-for-device
adb install -r -g /tmp/cash.apk 2>&1 | tail -3

seed() {
  printf '%s\n' \
    "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>" \
    "<map>" \
    "<float name=\"balance\" value=\"802.65\" />" \
    "<string name=\"savings\">[{\"id\":\"s1\",\"amount\":130.0,\"ts\":1766200000000,\"src\":\"manual\"},{\"id\":\"s2\",\"amount\":672.65,\"ts\":1766788680000,\"src\":\"sunday\"}]</string>" \
    "<string name=\"movements\">[{\"id\":\"m1\",\"title\":\"نقل للمدخرات\",\"amount\":0.0,\"ts\":1766788680000,\"kind\":\"savings\",\"note\":\"672.65\",\"confirmed\":true,\"src\":\"auto\",\"pending\":false}]</string>" \
    "<string name=\"smsReads\">[{\"ts\":1767052800000,\"body\":\"دخل 802.65\",\"summary\":\"دخل 802.65\"}]</string>" \
    "<int name=\"parserV\" value=\"2\" />" \
    "<int name=\"dupFixV\" value=\"2\" />" \
    "<int name=\"savingsModelV\" value=\"2\" />" \
    "<int name=\"sweepV\" value=\"2\" />" \
    "<int name=\"sweepDay\" value=\"7\" />" \
    "<int name=\"sweepHour\" value=\"23\" />" \
    "<int name=\"sweepMinute\" value=\"58\" />" \
    "</map>" > /tmp/seed.xml
  adb shell am force-stop $PKG
  adb shell pm clear $PKG >/dev/null 2>&1 || true
  adb shell "mkdir -p /data/data/$PKG/shared_prefs"
  adb push /tmp/seed.xml /data/local/tmp/seed.xml >/dev/null 2>&1
  adb shell "cp /data/local/tmp/seed.xml $PREFS"
  adb shell "chown \$(stat -c %u /data/data/$PKG):\$(stat -c %g /data/data/$PKG) $PREFS"
  adb shell "chmod 660 $PREFS"
  echo "----- prefs as seeded -----"
  adb shell "cat $PREFS"
}

netoff() {
  adb shell cmd connectivity airplane-mode enable || true
  adb shell svc wifi disable || true
  adb shell svc data disable || true
  sleep 3
}

neton() {
  adb shell cmd connectivity airplane-mode disable || true
  adb shell svc data enable || true
  adb shell svc wifi enable || true
  sleep 8
}

run_one() {
  LABEL=$1
  echo "===== RUN $LABEL ====="
  seed
  adb shell am start -W -n $PKG/$PKG.MainActivity >/dev/null 2>&1 || true
  sleep 25
  adb exec-out screencap -p > shots/$LABEL.png || true
  echo "===== $LABEL home screen ====="
  python3 ./cash-labels.py || true
  adb logcat -d -t 300 2>/dev/null | grep -i -E "FATAL|AndroidRuntime|com.manhazem.felousy" | tail -15
  echo "===== $LABEL prefs after ====="
  adb shell "cat $PREFS"
  echo "===== $LABEL app data dir ====="
  adb shell "ls -la /data/data/$PKG" 2>&1 | head -20
  adb shell am force-stop $PKG
  sleep 2
}

if [ "$RUNS" = "offline" ] || [ "$RUNS" = "both" ]; then
  netoff
  run_one offline
  neton
fi

if [ "$RUNS" = "online" ] || [ "$RUNS" = "both" ]; then
  neton
  run_one online
fi

git config user.email "instinct@localhost"
git config user.name "instinct"
git add shots || true
git commit -m "repair proof shots" || true
git push || true

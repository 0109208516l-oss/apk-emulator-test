#!/usr/bin/env bash
# One cell for the read-any-text (TTS) pass: install the app + an Arabic-capable
# ADB keyboard, then drive the new section end to end.
# args: <api> <apk_url>
set -u
API="${1:-0}"; APK_URL="${2:-}"
OUT=/tmp/cell; mkdir -p "$OUT"
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
PKG=com.instinct.sawt

log() { echo "[tts $API] $*"; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true; }

finish() {
  python3 - "$OUT/result.json" "$API" "$SDK" "$VERDICT" "$NOTE" <<'RQ'
import json,sys
path,api,sdk,verdict,note=sys.argv[1:6]
try:
    d=json.load(open(path))
except Exception:
    d={"steps":[],"faults":[]}
d.update({"api":api,"sdk":sdk,"verdict":verdict,"note":note})
json.dump(d,open(path,"w"),ensure_ascii=False)
print(json.dumps({"api":api,"sdk":sdk,"verdict":verdict,"note":note},ensure_ascii=False))
RQ
  exit 0
}

adb wait-for-device
BOOT=""
for i in $(seq 1 60); do
  BOOT=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$BOOT" = "1" ] && break
  sleep 5
done
[ "$BOOT" = "1" ] || { SDK="?"; VERDICT=fail; NOTE="boot never completed"; finish; }
SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
WEBVIEW=$(adb shell dumpsys package com.google.android.webview 2>/dev/null | grep -m1 versionName | tr -d '\r')
TTSAPP=$(adb shell pm list packages 2>/dev/null | grep -iE 'tts|pico|svox' | tr '\n' ' ')
TTSSTATE=$(adb shell dumpsys package com.google.android.tts 2>/dev/null | grep -m1 -E 'enabled=|User 0' | tr -d '\r')
{
  echo "sdk=$SDK"; echo "webview=$WEBVIEW"; echo "tts_packages=$TTSAPP"
  echo "model=$(adb shell getprop ro.product.model | tr -d '\r')"
  echo "google_tts_state=$TTSSTATE"
  adb shell settings get secure tts_default_synth 2>/dev/null
} > "$OUT/device.txt" 2>&1
log "sdk=$SDK webview=${WEBVIEW:-?} tts=[$TTSAPP]"

adb shell settings put global window_animation_scale 0 >/dev/null 2>&1 || true
adb shell settings put global transition_animation_scale 0 >/dev/null 2>&1 || true
adb shell settings put global animator_duration_scale 0 >/dev/null 2>&1 || true

# Arabic-capable input for the test only
curl -sSL --retry 3 -m 120 -o /tmp/adbkb.apk https://github.com/senzhk/ADBKeyBoard/raw/master/ADBKeyboard.apk
adb install -r -g /tmp/adbkb.apk > "$OUT/adbkb-install.txt" 2>&1 || true
# make sure a text-to-speech engine is actually available and is the default
adb shell pm enable --user 0 com.google.android.tts >/dev/null 2>&1 || true
# opening the system TTS settings forces the engine service to bind once
adb shell am start -a com.android.settings.TTS_SETTINGS >/dev/null 2>&1 || true
sleep 6
adb shell input keyevent 4 >/dev/null 2>&1 || true
adb shell settings put secure tts_default_synth com.google.android.tts >/dev/null 2>&1 || true
adb shell pm enable com.svox.pico >/dev/null 2>&1 || true
adb shell settings put secure tts_default_synth com.google.android.tts >/dev/null 2>&1 || true
adb shell settings put secure tts_default_rate 100 >/dev/null 2>&1 || true
adb shell settings put secure show_ime_with_hard_keyboard 1 >/dev/null 2>&1 || true
adb shell settings put secure show_ime_with_hard_keyboard 1
adb shell ime enable com.android.adbkeyboard/.AdbIME >/dev/null 2>&1 || true
adb shell ime set com.android.adbkeyboard/.AdbIME >/dev/null 2>&1 || true

# the app
if [ -z "$APK_URL" ]; then VERDICT=fail; NOTE="no apk url"; finish; fi
curl -sSL --retry 3 -m 300 -o /tmp/sawt.apk "$APK_URL"
APK_SHA=$(sha256sum /tmp/sawt.apk | cut -d' ' -f1)
echo "apk_sha256=$APK_SHA size=$(stat -c%s /tmp/sawt.apk)" >> "$OUT/device.txt"
INSTALL=$(adb install -r -g /tmp/sawt.apk 2>&1 | tr -d '\r')
echo "$INSTALL" > "$OUT/install.txt"
if ! echo "$INSTALL" | grep -qi success; then VERDICT=fail; NOTE="install failed: $(echo "$INSTALL" | tail -1)"; finish; fi
adb shell pm grant $PKG android.permission.RECORD_AUDIO >/dev/null 2>&1 || true

bash "$SELF_DIR/tts-cell-drive.sh" "$OUT" 2>/dev/null || true
python3 "$SELF_DIR/tts-cell.py" "$OUT"
DRC=$?
if [ "$DRC" != "0" ]; then
  echo "[tts $API] driver exited $DRC"
  rm -f "$OUT/result.json"
fi
shot 99-final

if [ ! -f "$OUT/result.json" ]; then
  VERDICT=fail; NOTE="the test driver crashed (see the job log)"; finish
fi
FAULTS=$(python3 -c "import json;d=json.load(open('$OUT/result.json'));print(len(d.get('faults',[])))" 2>/dev/null || echo 0)
NAMES=$(python3 -c "import json;d=json.load(open('$OUT/result.json'));print(','.join(f['step'] for f in d.get('faults',[])))" 2>/dev/null || echo "")
if [ "${FAULTS:-0}" = "0" ]; then VERDICT=pass; NOTE="all tts steps ok"; else VERDICT=check; NOTE="faults($FAULTS): $NAMES"; fi
adb logcat -d > "$OUT/logcat-full.txt" 2>/dev/null || true
finish

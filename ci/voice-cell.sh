#!/usr/bin/env bash
# One matrix cell: install the voice app on a booted emulator, launch it, drive
# as much of the real flow as the API level allows, and leave evidence behind.
# Called by voice-matrix.yml inside reactivecircus/android-emulator-runner.
#
# args: <api> <cell> <deep:true|false> <apk_url>
#   cell looks like small-480x800-1gb or small-480x800-1gb-hugefile
set -u

API="${1:-0}"; CELL="${2:-?}"; DEEP="${3:-false}"; APK_URL="${4:-}"
OUT=/tmp/cell; mkdir -p "$OUT"
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
DRIVER="$SELF_DIR/voice-cell.py"
cp "$DRIVER" /tmp/voice-cell.py 2>/dev/null || true
PKG=com.instinct.sawt
RESULT="$OUT/result.json"
NOTE=""
PICK_NAME=ref.wav

log() { echo "[cell $API/$CELL] $*"; }
note() { NOTE="${NOTE:+$NOTE; }$*"; }

shot() {
  adb exec-out screencap -p > "$OUT/$1.png" 2>/dev/null || true
  log "shot $1 ($(stat -c%s "$OUT/$1.png" 2>/dev/null || echo 0) bytes)"
}

finish() {
  if [ -z "$NOTE" ]; then VERDICT=pass; else VERDICT=check; fi
  python3 - "$RESULT" "$API" "$CELL" "$SDK" "$VERDICT" "$NOTE" <<'RQ7M'
import json,sys
path,api,cell,sdk,verdict,note=sys.argv[1:7]
json.dump({"api":api,"cell":cell,"sdk":sdk,"verdict":verdict,"note":note},open(path,"w"),ensure_ascii=False)
RQ7M
  cat "$RESULT"
  log "done: $VERDICT ${NOTE:-clean}"
  exit 0
}

# ---------------------------------------------------------------- environment
adb wait-for-device
BOOT=""
for i in $(seq 1 60); do
  BOOT=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$BOOT" = "1" ] && break
  sleep 5
done
[ "$BOOT" = "1" ] || { SDK="?"; note "boot never completed"; finish; }

SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
MODEL=$(adb shell getprop ro.product.model | tr -d '\r')
DENSITY=$(adb shell wm density | tr -d '\r')
SIZE=$(adb shell wm size | tr -d '\r')
MEM=$(adb shell cat /proc/meminfo 2>/dev/null | head -1 | tr -d '\r')
WEBVIEW=$(adb shell dumpsys package com.google.android.webview 2>/dev/null | grep -m1 versionName | tr -d '\r')
{
  echo "api_requested=$API"; echo "sdk=$SDK"; echo "model=$MODEL"
  echo "density=$DENSITY"; echo "size=$SIZE"; echo "mem=$MEM"
  echo "webview=$WEBVIEW"
  adb shell getprop ro.build.version.release
} > "$OUT/device.txt" 2>&1
log "device: sdk=$SDK model=$MODEL $SIZE $DENSITY $MEM webview=${WEBVIEW:-unknown}"

# ---------------------------------------------------------------- apk
if [ -z "$APK_URL" ]; then note "no apk url"; else
  curl -sSL --retry 3 -m 180 -o /tmp/voice.apk "$APK_URL"
  APK_SHA=$(sha256sum /tmp/voice.apk | cut -d' ' -f1)
  APK_SIZE=$(stat -c%s /tmp/voice.apk)
  echo "apk_sha256=$APK_SHA apk_size=$APK_SIZE" >> "$OUT/device.txt"
  log "apk $APK_SIZE bytes sha $APK_SHA"
fi

adb logcat -c || true
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

# ---------------------------------------------------------------- install
INSTALL=$(adb install -r -g /tmp/voice.apk 2>&1 | tr -d '\r')
echo "install: $INSTALL" >> "$OUT/device.txt"
echo "$INSTALL" > "$OUT/install.txt"
if ! echo "$INSTALL" | grep -qi success; then
  note "install failed: $(echo "$INSTALL" | tail -1)"
  adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
  finish
fi
log "installed"

adb shell pm grant $PKG android.permission.RECORD_AUDIO 2>/dev/null || true
if [ "$SDK" -lt 29 ] 2>/dev/null; then
  adb shell pm grant $PKG android.permission.WRITE_EXTERNAL_STORAGE 2>/dev/null || true
fi
adb shell pm grant $PKG android.permission.READ_EXTERNAL_STORAGE 2>/dev/null || true

# ---------------------------------------------------------------- test audio
# Default: 15 s synthetic WAV. The hugefile cell uses a several-minute m4a,
# which is closer to what he actually feeds it and is where memory shows.
if [ "${CELL##*-}" = "hugefile" ]; then
  PICK_NAME=long.m4a
  if command -v ffmpeg > /dev/null 2>&1; then
    python3 "$DRIVER" makewav /tmp/long.wav 240 || note "could not make long wav"
    ffmpeg -loglevel error -y -i /tmp/long.wav -c:a aac -b:a 64k /tmp/long.m4a \
      || note "ffmpeg could not encode the m4a"
  else
    note "ffmpeg missing, falling back to a 240 s wav"
    PICK_NAME=long.wav
    python3 "$DRIVER" makewav /tmp/long.wav 240 || note "could not make long wav"
  fi
  [ -f /tmp/long.m4a ] && PICK_NAME=long.m4a && SRC=/tmp/long.m4a || SRC=/tmp/long.wav
else
  SRC=/tmp/ref.wav
  python3 "$DRIVER" makewav /tmp/ref.wav 15 || note "could not make test wav"
fi
adb push "$SRC" "/sdcard/Download/$PICK_NAME" > /dev/null 2>&1 || note "could not push $PICK_NAME"
echo "payload=$PICK_NAME size=$(stat -c%s "$SRC" 2>/dev/null)" >> "$OUT/device.txt"
adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Download/$PICK_NAME" > /dev/null 2>&1 || true
# index it in MediaStore too, which is what the newer pickers read
adb shell content insert --uri content://media/external/audio/media \
  --bind _data:s:/sdcard/Download/$PICK_NAME \
  --bind _display_name:s:$PICK_NAME \
  --bind mime_type:s:audio/wav > /dev/null 2>&1 || true
adb shell ls -l /sdcard/Download >> "$OUT/device.txt" 2>&1 || true

# ---------------------------------------------------------------- launch
LAUNCH=$(adb shell am start -W -n $PKG/.MainActivity 2>&1 | tr -d '\r')
echo "$LAUNCH" > "$OUT/launch.txt"
log "$(echo "$LAUNCH" | tr '\n' ' ' | cut -c1-160)"
# WebView first paint on a cold emulator can take 10-30 s. Wait until the page
# actually has text on it instead of screenshotting a black rectangle.
RENDERED=0
for i in $(seq 1 30); do
  sleep 3
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  TXT=$(adb shell cat /sdcard/ui.xml 2>/dev/null | grep -o 'text="[^"]' | wc -l || true)
  if [ "${TXT:-0}" -gt 0 ] 2>/dev/null; then RENDERED=$((i*3)); break; fi
done
echo "first_paint_after_s=$RENDERED" >> "$OUT/device.txt"
[ "$RENDERED" = "0" ] && note "no text on screen after 90 s"
shot 01-launch
FOCUS=$(adb shell dumpsys window 2>/dev/null | grep -m1 -E 'mCurrentFocus|mFocusedApp' | tr -d '\r')
echo "focus: $FOCUS" >> "$OUT/device.txt"
case "$FOCUS" in
  *$PKG*) ;;
  *) note "app not focused after launch" ;;
esac
echo "$LAUNCH" | grep -qi "Error\|Exception" && note "launch error"

# ---------------------------------------------------------------- deep flow
if [ "$DEEP" = "true" ]; then
  python3 "$DRIVER" drive "$OUT" "$SDK" "$PICK_NAME" || true
  if [ -f "$OUT/faults.json" ]; then
    NF=$(python3 -c "import json;print(len(json.load(open('$OUT/faults.json'))))" 2>/dev/null || echo 0)
    NAMES=$(python3 -c "import json;print(','.join(f['step'] for f in json.load(open('$OUT/faults.json'))))" 2>/dev/null || echo "")
    echo "faults=$NF faults_list=$NAMES" >> "$OUT/device.txt"
    [ "${NF:-0}" != "0" ] && note "faults($NF): $NAMES"
  fi
  shot 09-final
fi

# ---------------------------------------------------------------- crash scan
sleep 2
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
CRASH=$(grep -cE "FATAL EXCEPTION|ANR in $PKG|Process: $PKG.*has died|OutOfMemoryError" "$OUT/logcat.txt" 2>/dev/null || true)
CRASH=${CRASH:-0}
CRASH=$(echo "$CRASH" | head -1)
echo "crash_lines=$CRASH" >> "$OUT/device.txt"
[ "$CRASH" != "0" ] && note "crash/OOM in logcat ($CRASH lines)"
adb shell dumpsys meminfo $PKG > "$OUT/meminfo.txt" 2>/dev/null || true

finish

#!/usr/bin/env bash
# Full-logcat capture for one batch of APKs on the running emulator.
# Reads /tmp/targets-input.txt: lines of 'label | apk-url-or-drive-id'.
# Saves, per app: full logcat, two screenshots (20s, 30s), badging + ABI list,
# activities, the app's own files dir, and a fresh UI dump.
set -uo pipefail
mkdir -p shots
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

echo "== waiting for the emulator"
adb wait-for-device
boot=""
for _ in $(seq 1 60); do
  boot=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$boot" = "1" ] && break
  sleep 3
done
echo "sys.boot_completed=${boot:-none}"
adb shell input keyevent 82 >/dev/null 2>&1 || true
adb shell wm dismiss-keyguard >/dev/null 2>&1 || true
for s in window_animation_scale transition_animation_scale animator_duration_scale; do
  adb shell settings put global "$s" 0 >/dev/null 2>&1 || true
done
echo "sdk=$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
adb shell dumpsys webviewupdate > shots/_webview-version.txt 2>&1 || true
adb shell getprop ro.product.cpu.abilist > shots/_abi-list.txt 2>&1 || true

AAPT=$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt
echo "aapt=${AAPT:-none}"

LIST=/tmp/targets-input.txt
[ -s "$LIST" ] || { echo "no targets"; exit 0; }

n=0
while IFS= read -r raw <&3; do
  line=$(printf '%s' "$raw" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  [ -z "$line" ] && continue
  n=$((n+1))
  label=$(printf '%s' "$line" | cut -d'|' -f1 | tr -d '[:space:]')
  src=$(printf '%s' "$line" | cut -d'|' -f2 | tr -d '[:space:]')
  tap=$(printf '%s' "$line" | cut -d'|' -f3- | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  [ -z "$label" ] && label="app-$n"
  apk="/tmp/apk-$label.apk"
  rm -f "$apk"
  echo
  echo "===== [$n] $label  <-  $src"
  case "$src" in
    http://*|https://*)
      if printf '%s' "$src" | grep -q 'drive.google.com'; then
        gdown --fuzzy "$src" -O "$apk" >/dev/null 2>&1
      else
        curl -sSL --retry 3 --max-time 900 -o "$apk" "$src"
      fi
      ;;
    *)
      gdown "https://drive.google.com/uc?id=$src&export=download" -O "$apk" >/dev/null 2>&1
      ;;
  esac
  if [ ! -s "$apk" ] || [ "$(head -c 2 "$apk")" != "PK" ]; then
    echo "download failed for $label"
    echo "download failed for $src" > "shots/$label-error.txt"
    continue
  fi
  {
    "$AAPT" dump badging "$apk" 2>&1 | head -10
    echo "-- native libs by abi:"
    unzip -l "$apk" | grep -E ' lib/' | awk '{print $4}' | cut -d/ -f2 | sort | uniq -c
    echo "-- dex:"
    unzip -l "$apk" | grep -E 'classes.*dex' | awk '{print $4}'
  } > "shots/$label-badging.txt"
  pkg=$("$AAPT" dump badging "$apk" 2>/dev/null | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
  act=$("$AAPT" dump badging "$apk" 2>/dev/null | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
  { echo "package=${pkg:-unknown}"; echo "activity=${act:-none}"; } > "shots/$label-apk.txt"
  adb logcat -c >/dev/null 2>&1 || true
  install=$(adb install -r -g "$apk" 2>&1)
  printf '%s\n' "$install" > "shots/$label-install.txt"
  echo "$install" | tail -2
  if [ -n "$pkg" ]; then
    if [ -n "$act" ]; then
      adb shell am start -W -n "$pkg/$act" > "shots/$label-launch.txt" 2>&1
    else
      adb shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 > "shots/$label-launch.txt" 2>&1
    fi
    sleep 20
    adb exec-out screencap -p > "shots/$label.png"
    sleep 10
    adb exec-out screencap -p > "shots/$label-2.png"
    adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/$label-ui.xml" >/dev/null 2>&1
    if [ -n "${tap:-}" ]; then
      step=0
      printf '%s' "$tap" | tr '>' '\n' > /tmp/tap-list.txt
      while IFS= read -r one <&4; do
      one=$(printf '%s' "$one" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
      [ -z "$one" ] && continue
      step=$((step+1))
      if printf '%s' "$one" | grep -qE '^[0-9]+,[0-9]+$'; then
        echo "tap $step coords '$one'"
        adb shell input tap ${one%,*} ${one#*,}
        sleep 5
        adb exec-out screencap -p > "shots/$label-after.png"
        adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
        adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/$label-after-ui.xml" >/dev/null 2>&1
        adb logcat -d -v threadtime > "shots/$label-full-logcat.txt" 2>&1
        continue
      fi
      rm -f /tmp/tap-ui.xml
      for _try in 1 2 3; do
        adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
        adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
        adb pull /sdcard/ui.xml /tmp/tap-ui.xml >/dev/null 2>&1
        if [ -s /tmp/tap-ui.xml ] && grep -q '<hierarchy' /tmp/tap-ui.xml; then break; fi
        sleep 2
      done
      xy=$(python3 - "$one" <<'PYTAP'
import sys, re
want = sys.argv[1]
try:
    s = open('/tmp/tap-ui.xml', encoding='utf-8').read()
except Exception:
    print('')
    raise SystemExit
for m in re.finditer(r'<node[^>]*>', s):
    tag = m.group(0)
    t = re.search(r'text="([^"]*)"', tag)
    d = re.search(r'content-desc="([^"]*)"', tag)
    label = ((t.group(1) if t else '') + ' ' + (d.group(1) if d else ''))
    if want and want in label:
        b = re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', tag)
        if b:
            x1, y1, x2, y2 = map(int, b.groups())
            cy = y1 + int((y2 - y1) * 0.9)
            print('%d %d' % ((x1 + x2) // 2, cy))
            break
PYTAP
)
      echo "tap $step target '$one' -> [$xy]"
      if [ -n "$xy" ]; then
        adb shell input tap $xy
        sleep 5
        adb exec-out screencap -p > "shots/$label-after.png"
        adb shell rm -f /sdcard/ui.xml >/dev/null 2>&1 || true
        adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/$label-after-ui.xml" >/dev/null 2>&1
        adb logcat -d -v threadtime > "shots/$label-full-logcat.txt" 2>&1
      else
        echo "tap target not found in UI dump"
      fi
      done 4< /tmp/tap-list.txt
    fi
    adb logcat -d -v threadtime > "shots/$label-full-logcat.txt" 2>&1
    adb shell dumpsys activity activities > "shots/$label-activities.txt" 2>&1
    adb shell run-as "$pkg" sh -c 'ls -R files 2>/dev/null; echo ---; cat files/last_crash.txt 2>/dev/null' > "shots/$label-appfiles.txt" 2>&1 || true
    adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
  fi
  echo "saved shots for $label"
done 3< "$LIST"

echo
echo "== done: $(ls -1 shots | wc -l) files in shots/"

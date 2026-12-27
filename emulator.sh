#!/usr/bin/env bash
# Installs every APK listed in targets.txt on the running Android emulator,
# launches each app, and saves screenshots + UI dumps into shots/.
#
# targets.txt format, one app per line:
#   label | <google drive file id OR any direct http(s) apk url>
# Blank lines and lines starting with # are ignored.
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

AAPT=$(ls -d "$ANDROID_HOME"/build-tools/*/ 2>/dev/null | sort -V | tail -1)aapt
echo "aapt=${AAPT:-none}"

LIST=targets.txt
if [ -n "${TARGETS_INPUT:-}" ]; then
  LIST=/tmp/targets-input.txt
  printf '%s\n' "$TARGETS_INPUT" | tr ';' '\n' > "$LIST"
  echo "== using the targets typed at dispatch time"
fi

grab() { # label, source -> /tmp/apk-<label>.apk
  label="$1"; src="$2"; apk="/tmp/apk-$label.apk"
  rm -f "$apk"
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
  [ -s "$apk" ] || return 1
  if [ "$(head -c 2 "$apk")" != "PK" ]; then
    echo "downloaded file is not an APK (probably a Drive sign-in or quota page)"
    rm -f "$apk"
    return 1
  fi
  return 0
}

n=0
# The list is read on fd 3 so nothing inside the loop (gdown, adb, curl) can
# swallow the remaining lines by reading stdin.
while IFS= read -r raw <&3; do
  line=$(printf '%s' "$raw" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  [ -z "$line" ] && continue
  n=$((n+1))
  label=$(printf '%s' "$line" | cut -d'|' -f1 | tr -d '[:space:]')
  src=$(printf '%s' "$line" | cut -d'|' -f2- | tr -d '[:space:]')
  [ -z "$label" ] && label="app-$n"
  echo
  echo "===== [$n] $label  <-  $src"
  if [ -z "$src" ]; then
    echo "no source given" > "shots/$label-error.txt"
    continue
  fi
  if ! grab "$label" "$src"; then
    echo "download failed for $label"
    echo "download failed for $src" > "shots/$label-error.txt"
    continue
  fi
  apk="/tmp/apk-$label.apk"
  badging=$("$AAPT" dump badging "$apk" 2>&1)
  pkg=$(printf '%s' "$badging" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
  act=$(printf '%s' "$badging" | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
  before=$(adb shell pm list packages -3 2>/dev/null | tr -d '\r' | sort)
  install=$(adb install -r -g "$apk" 2>&1)
  echo "$install" | tail -3
  printf '%s\n' "$install" > "shots/$label-install.txt"
  if [ -z "$pkg" ]; then
    after=$(adb shell pm list packages -3 2>/dev/null | tr -d '\r' | sort)
    pkg=$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | sed 's/^package://' | head -1)
  fi
  echo "package=${pkg:-unknown} activity=${act:-none}"
  { echo "package=${pkg:-unknown}"; echo "activity=${act:-none}"; } > "shots/$label-apk.txt"
  if [ -n "$pkg" ]; then
    if [ -n "$act" ]; then
      adb shell am start -W -n "$pkg/$act" > "shots/$label-launch.txt" 2>&1
    else
      adb shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 > "shots/$label-launch.txt" 2>&1
    fi
    tail -4 "shots/$label-launch.txt"
    sleep 10
    adb exec-out screencap -p > "shots/$label.png"
    sleep 6
    adb exec-out screencap -p > "shots/$label-2.png"
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "shots/$label-ui.xml" >/dev/null 2>&1
    adb logcat -d -t 500 2>/dev/null | grep -iE 'FATAL EXCEPTION|ANR in |AndroidRuntime' | tail -30 > "shots/$label-logcat.txt"
    adb shell am force-stop "$pkg" >/dev/null 2>&1 || true
  else
    adb exec-out screencap -p > "shots/$label.png"
  fi
  echo "saved shots/$label.png"
done 3< "$LIST"

echo
echo "== done: $(ls -1 shots | wc -l) files in shots/"
ls -l shots | tail -20

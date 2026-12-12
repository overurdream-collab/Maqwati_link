#!/usr/bin/env bash
# Run only on disposable Android emulator with an APK built without API origin.
set -Eeuo pipefail
serial="${1:?serial required}"
apk="${2:?debug APK required}"
out="${3:?evidence directory required}"
[[ "$serial" =~ ^emulator-[0-9]+$ ]]
mkdir -p "$out"
adb() { command adb -s "$serial" "$@"; }
pkg=com.maqwati.qat_link
dump() {
  adb shell uiautomator dump /sdcard/maqwati-ui.xml >/dev/null 2>&1 || return 1
  adb exec-out cat /sdcard/maqwati-ui.xml > "$out/last-ui.xml"
}
match() {
  python3 - "$out/last-ui.xml" "$1" <<'PY'
import re, sys, xml.etree.ElementTree as E
try:
    root = E.parse(sys.argv[1])
except (E.ParseError, OSError):
    sys.exit(1)
for node in root.iter("node"):
    if sys.argv[2] not in (node.get("text", ""), node.get("content-desc", "")):
        continue
    value = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
    if value:
        l,t,r,b = map(int,value.groups())
        if r > l and b > t:
            print((l+r)//2, (t+b)//2)
            sys.exit(0)
sys.exit(1)
PY
}
wait_match() {
  for i in {1..10}; do
    if dump && match "$1"; then return; fi
    sleep 1
  done
  echo "UI evidence missing the expected screen: $1" >&2
  return 1
}
finish() {
  local result=$?
  trap - EXIT
  adb logcat -b crash -d > "$out/android-crash.txt" || true
  adb exec-out screencap -p > "$out/final-screen.png" || true
  exit "$result"
}
trap finish EXIT
adb shell getprop ro.build.version.sdk > "$out/android-api.txt"
adb shell wm size > "$out/display.txt"
adb logcat -b crash -c
adb install "$apk" | tee "$out/install.txt"
grep -Fxq Success "$out/install.txt"
adb shell pm path "$pkg" | tee "$out/package.txt"
grep -q '^package:' "$out/package.txt"
adb shell am start -W "$pkg/.MainActivity" | tee "$out/launch.txt"
grep -iq '^Status: ok' "$out/launch.txt"
wait_match 'تسجيل الدخول' > /dev/null
adb exec-out screencap -p > "$out/login.png"
cp "$out/last-ui.xml" "$out/login.xml"
if ! xy="$(match 'إنشاء حساب جديد')"; then
  size="$(adb shell wm size | tr -d '\r' | sed -nE 's/^.* ([0-9]+)x([0-9]+)$/\1 \2/p' | tail -1)"
  read -r w h <<< "$size"
  adb shell input swipe "$((w/2))" "$((h*8/10))" "$((w/2))" "$((h*4/10))" 350
  xy="$(wait_match 'إنشاء حساب جديد')"
fi
read -r x y <<< "$xy"
adb shell input tap "$x" "$y"
wait_match 'اختر فئة حسابك' > /dev/null
adb exec-out screencap -p > "$out/registration.png"
cp "$out/last-ui.xml" "$out/registration.xml"
adb shell input keyevent KEYCODE_BACK
wait_match 'تسجيل الدخول' > /dev/null
adb shell pidof "$pkg" > "$out/package-pid.txt"
adb logcat -b crash -d > "$out/android-crash.txt"
if grep -Eq 'FATAL EXCEPTION|Fatal signal' "$out/android-crash.txt"; then
  echo "The fresh emulator recorded a fatal exception or signal" >&2
  exit 1
fi
printf 'PASS: APK installed; login -> registration -> login on a disposable emulator.\n' | tee "$out/result.txt"

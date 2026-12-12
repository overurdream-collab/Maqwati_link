#!/usr/bin/env bash
set -Eeuo pipefail
serial="${1:?emulator}"
role="${2:?role}"
apk="${3:?APK}"
dir="${4:?evidence}"
[[ "$serial" =~ ^emulator-(5554|5556)$ ]]
[[ "$role" == Merchant || "$role" == Customer ]]
mkdir -p "$dir"
d() { adb -s "$serial" "$@"; }
locate() {
  timeout 15 adb -s "$serial" shell uiautomator dump /sdcard/android-https.xml >/dev/null 2>&1 || return 1
  d exec-out cat /sdcard/android-https.xml > "$dir/last.xml"
  python3 - "$dir/last.xml" "$1" <<'PY'
import re,sys,xml.etree.ElementTree as E
try: root=E.parse(sys.argv[1])
except E.ParseError: sys.exit(1)
for n in root.iter("node"):
    if sys.argv[2] not in (n.get("text",""),n.get("content-desc","")): continue
    b=re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]",n.get("bounds",""))
    if b:
        l,t,r,b=map(int,b.groups())
        if r>l and b>t: print((l+r)//2,(t+b)//2); sys.exit(0)
sys.exit(1)
PY
}
await_label() {
  for i in {1..12}; do if locate "$1"; then return 0; fi; sleep 1; done
  printf 'Missing native screen marker: %s\n' "$1" >&2
  return 1
}
finish() {
  local rc=$?
  d exec-out screencap -p > "$dir/final.png" || true
  d logcat -b crash -d > "$dir/crash.txt" || true
  return "$rc"
}
trap finish EXIT
d shell getprop ro.build.version.sdk > "$dir/android-api.txt"
printf '%s %s\n' "$serial" "$role" > "$dir/device-actor.txt"
d shell input keyevent 82
d logcat -b crash -c
d install "$apk" | tee "$dir/install.txt"
grep -Fxq Success "$dir/install.txt"
# am start's short cold timing isn't the readiness oracle. The native QA
# control and the real role workspace below must actually become visible.
d shell am start com.maqwati.qat_link/.MainActivity | tee "$dir/launch.txt"
grep -Fq 'com.maqwati.qat_link/.MainActivity' "$dir/launch.txt"
if grep -Eiq 'error|exception' "$dir/launch.txt"; then exit 1; fi
xy="$(await_label "QA $role")"
read -r x y <<< "$xy"
d shell input tap "$x" "$y"
if [[ "$role" == Merchant ]]; then marker='أرصدة المتجر'; else marker='ملخص الحسابات'; fi
await_label "$marker" >/dev/null
cp "$dir/last.xml" "$dir/native-home.xml"
d exec-out screencap -p > "$dir/native-home.png"
d shell pidof com.maqwati.qat_link
d logcat -b crash -d > "$dir/crash.txt"
if grep -Eq 'FATAL EXCEPTION|Fatal signal' "$dir/crash.txt"; then exit 1; fi
printf 'PASS: %s (%s) opened its native workspace after an authenticated HTTPS snapshot\n' "$role" "$serial" | tee "$dir/result.txt"

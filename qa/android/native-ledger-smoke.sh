#!/usr/bin/env bash
set -Eeuo pipefail
dir="${1:?evidence directory}"
mkdir -p "$dir"
merchant=emulator-5554 customer=emulator-5556
serial="$merchant"
d() { adb -s "$serial" "$@"; }
find_label() {
  timeout 12 adb -s "$serial" shell uiautomator dump /sdcard/android-ledger.xml >/dev/null 2>&1 || return 1
  d exec-out cat /sdcard/android-ledger.xml > "$dir/${serial}-last.xml"
  python3 - "$dir/${serial}-last.xml" "$1" <<'PY'
import re,sys,xml.etree.ElementTree as E
root=E.parse(sys.argv[1])
matches=[]
pattern=sys.argv[2]
edit_index=0
for n in root.iter("node"):
    labels=(n.get("text",""),n.get("content-desc",""))
    if pattern.startswith("EDIT:"):
        if n.get("class") != "android.widget.EditText": continue
        edit_index+=1
        if edit_index != int(pattern.split(":",1)[1]): continue
    elif not any(re.search(pattern,x) for x in labels): continue
    b=re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]",n.get("bounds",""))
    if b and n.get("enabled") != "false":
        l,t,r,b=map(int,b.groups())
        if r>l and b>t:
            matches.append((n.get("clickable") == "true", (r-l)*(b-t), (l+r)//2,(t+b)//2))
if not matches: sys.exit(1)
_,_,x,y=sorted(matches,key=lambda q:(not q[0],q[1]))[0]
print(x,y)
PY
}
snap() {
  d exec-out screencap -p > "$dir/$1.png"
  cp "$dir/${serial}-last.xml" "$dir/$1.xml" || true
}
trap 'if [[ "$(d get-state 2>/dev/null)" == device ]]; then snap "last-${2}-${serial}" || true; fi' EXIT
click() {
  local regex="$1" coords x y
  for i in {1..10}; do
    if coords="$(find_label "$regex")"; then
      read -r x y <<< "$coords"
      d shell input tap "$x" "$y"
      printf '%s\t%s\n' "$serial" "$regex"
      return
    fi
    if [[ "$i" == 4 || "$i" == 7 ]]; then
      local dims height width
      dims="$(d shell wm size | tail -1 | grep -Eo '[0-9]+x[0-9]+')"
      IFS=x read -r width height <<< "$dims"
      d shell input swipe "$((width/2))" "$((height*3/4))" "$((width/2))" "$((height/3))" 450
    fi
    sleep 1
  done
  printf 'Missing native marker %s on %s\n' "$regex" "$serial" >&2; return 1
}
typed() {
  click "$1"
  sleep 1
  d shell input text "$2"
  d shell input keyevent 4
}
read_state() { curl -fsS --max-time 4 http://127.0.0.1:8788/qa/state | node qa/android/ledger-oracle.mjs "$1"; }
expect() {
  for i in {1..20}; do
    if read_state "$1" > "$dir/$1.json" 2> "$dir/$1-error.txt"; then return; fi
    sleep 1
  done
  cat "$dir/$1-error.txt" >&2; return 1
}
resume_qa_if_restarted() {
  local role="$1"
  if find_label "^QA $role\$" >/dev/null; then
    printf '%s resumed synthesized session after Android activity restart\n' "$serial"
    click "^QA $role\$"
    if [[ "$role" == Merchant ]]; then
      find_label '^أرصدة المتجر$' >/dev/null || sleep 2
    else
      find_label '^ملخص الحسابات$' >/dev/null || sleep 2
    fi
  fi
}
approve() {
  click '^تحتاج إلى مراجعتك'
  click '^(موافقة|موافق)$'
  click '^تأكيد$'
}
case "${2:?native ledger stage}" in
create)
  expect initial
  serial="$merchant"
  click '^العملاء$'
  click '^عميل مرتبط(\s|$)'
  click '^إضافة دين$'
  typed 'EDIT:1' 100.0001
  typed 'EDIT:2' ANDROIDQADEBT
  curl -fsS --max-time 4 http://127.0.0.1:8788/qa/drop-next >/dev/null
  click '^حفظ كدين معلق$'
  expect debtPending
  click '^حفظ كدين معلق$'
  expect debtReplayed
  ;;
customer)
  serial="$customer"
  resume_qa_if_restarted Customer
  approve
  expect debtPosted
  ;;
payment)
  serial="$customer"
  resume_qa_if_restarted Customer
  click '^التجار$'
  click '^دخول المتجر$'
  click '^معاينة كشف الحساب$'
  click '^تسجيل دفعة$'
  typed 'EDIT:1' 20
  click '^إرسال الطلب$'
  expect paymentPending
  ;;
merchant)
  serial="$merchant"
  resume_qa_if_restarted Merchant
  click '^الرئيسية$'
  approve
  expect final
  ;;
*) exit 2 ;;
esac

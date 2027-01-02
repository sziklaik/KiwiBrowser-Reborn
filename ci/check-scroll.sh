#!/usr/bin/env bash
# The caller has opened test-scroll.html on the offline Pixel 5 AVD.
set -euo pipefail
[[ ${ANDROID_SERIAL:?} == emulator-5554 ]]
[[ $(adb shell settings get global airplane_mode_on | tr -d '\r') == 1 ]]
log=startup-results/fixture.log
check_event() {
  local name=$1
  for _ in {1..15}; do
    if grep -Fq "GET /seen.txt?$name" "$log"; then return; fi
    sleep 1
  done
  echo "Missing page event $name" >&2
  tail -n 16 "$log" >&2
  return 1
}

check_event load-
# Start at the top. A second load can happen via revalidation or cache.
adb shell input swipe 540 700 540 1820 550
sleep 5
echo "Touch check document loads after a pull"
grep -F 'GET /seen.txt?load-' "$log"
adb shell input tap 540 1060
check_event tap
adb shell input swipe 540 1060 540 1060 1150
check_event long
echo "Touch check tap and long press passed"
sleep 2
# At 440 dpi both components of this drag are below the system touch slop.
adb shell input swipe 540 1340 534 1327 380
sleep 3
echo "Touch check page signals after a diagonal drag"
grep -F 'GET /seen.txt?' "$log" | tail -n 10

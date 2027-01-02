#!/usr/bin/env bash
# Run only on a fresh CI emulator with an ARM64 native bridge.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${API_LEVEL:?}" "${APK:?}"
out=$PWD/startup-results
mkdir -p "$out"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export ANDROID_SERIAL=emulator-5554
# Do not rely on the command-line tools and emulator using the same default
# AVD directory on a hosted runner.
export ANDROID_USER_HOME="$RUNNER_TEMP/kiwi-android"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
package=com.kiwibrowser.reborn
image="system-images;android-$API_LEVEL;google_apis;x86_64"
sdkmanager --install "emulator" "platform-tools" "$image" > "$out/setup.log" || { tail -c 1000 "$out/setup.log"; exit 1; }
sudo chown "$(id -un)" /dev/kvm
avdmanager create avd --force -n kiwi -k "$image" --device pixel_5 \
    -p "$ANDROID_AVD_HOME/kiwi.avd" <<< no
avdmanager list avd
test -s "$ANDROID_AVD_HOME/kiwi.avd/config.ini"
if [[ ! -s "$ANDROID_AVD_HOME/kiwi.ini" ]]; then
  printf 'avd.ini.encoding=UTF-8\npath=%s\ntarget=android-%s\n' \
      "$ANDROID_AVD_HOME/kiwi.avd" "$API_LEVEL" > "$ANDROID_AVD_HOME/kiwi.ini"
fi
emulator -list-avds | grep -Fx kiwi
touch "$out/launch.txt"
emulator -avd kiwi -port 5554 -no-audio -no-window -no-snapshot -no-boot-anim \
    -gpu swiftshader -cores 2 -memory 3584 -camera-back none -camera-front none \
    > "$out/emulator.log" 2>&1 &
emu=$!
cleanup() {
  set +e
  if [[ -n ${server_pid:-} ]]; then kill "$server_pid" 2>/dev/null; fi
  if [[ -n ${log_pid:-} ]]; then
    kill "$log_pid" 2>/dev/null
    wait "$log_pid" 2>/dev/null
  fi
  timeout 8 adb shell dumpsys activity exit-info "$package" > "$out/exit-info.txt"
  timeout 6 adb logcat -b crash -d -v threadtime > "$out/crash.txt"
  timeout 8 adb logcat -d -v threadtime > "$out/logcat.txt"
  head -n 24 "$out/exit-info.txt"
  grep -Ei 'AndroidRuntime|kiwibrowser|FATAL|Fatal signal|chromium|UnsatisfiedLink|[[:space:]]DEBUG[[:space:]]*:' "$out/launch.txt" | tail -n 180 | cut -c1-480
  tail -n 95 "$out/crash.txt" | cut -c1-480
  tail -n 10 "$out/emulator.log"
  timeout 6 adb emu kill >/dev/null
}
trap cleanup EXIT
for _ in {1..120}; do
  kill -0 "$emu" || exit 1
  [[ "$(timeout 3 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]] && break
  sleep 2
done
[[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]
abi=$(adb shell getprop ro.product.cpu.abilist)
echo "API level $API_LEVEL / $abi"
[[ "$abi" == *arm64-v8a* ]]
adb shell settings put system screen_off_timeout 600000
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
if [[ -n ${PREVIOUS_APK:-} ]]; then
  # Exercise the real upgrade path, including any partially written profile
  # from a previous failed launch. Retain the old crash log separately.
  adb install --no-streaming "$PREVIOUS_APK"
  adb logcat -b all -c
  timeout 45 adb shell am start -W -a android.intent.action.MAIN \
      -c android.intent.category.LAUNCHER -p "$package" || true
  sleep 16
  adb shell am force-stop "$package"
  adb logcat -b crash -d -v threadtime > "$out/previous-crash.txt"
  adb install --no-streaming -r "$APK"
else
  adb install --no-streaming "$APK"
fi
adb shell dumpsys package "$package" | grep -E 'versionCode=|versionName='
adb logcat -b all -c
adb logcat -v threadtime > "$out/launch.txt" &
log_pid=$!
snapshot() {
  local remote="/sdcard/kiwi-$1.xml" attempt
  adb shell dumpsys activity activities > "$out/$1-activities.txt"
  grep -E 'ResumedActivity|mFocusedApp' "$out/$1-activities.txt" | head -4 || true
  adb exec-out screencap -p > "$out/$1.png" || true
  # UiAutomation sometimes exits with a Binder error during teardown.
  # Retry the observation only, never the action or the browser launch.
  rm -f "$out/$1.xml"
  for attempt in 1 2 3; do
    adb shell rm -f "$remote"
    if timeout 12 adb shell uiautomator dump "$remote" >/dev/null &&
        adb pull "$remote" "$out/$1.xml" >/dev/null &&
        grep -q '</hierarchy>' "$out/$1.xml"; then
      return 0
    fi
    rm -f "$out/$1.xml"
    if [[ $1 == first || $attempt == 3 ]]; then break; fi
    sleep 2
  done
  echo "No UI hierarchy captured for $1"
}
diagnose_stall() {
  local pid
  # Chromium's crash handler can appear under the same name in pidof.
  # Select the actual process attached to the foreground Activity.
  pid=$(awk -v app="$package" '/app=ProcessRecord/ {
    split($2, fields, /[:\/]/)
    if (fields[2] == app) {print fields[1]; exit}
  }' "$out/retry-activities.txt")
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  echo "No interactive browser UI. Recording main process stacks for PID $pid."
  # debuggerd requires a root shell. Only restart adbd on this disposable,
  # userdebug AVD after the normal launch test has already failed.
  if [[ "$(adb shell getprop ro.debuggable | tr -d '\r')" == 1 ]]; then
    adb root
    timeout 20 adb wait-for-device
  fi
  adb shell id
  timeout 8 adb shell ps -T -p "$pid" -o PID,TID,NAME,STAT,WCHAN,TIME > "$out/threads.txt" || true
  timeout 25 adb shell debuggerd -b "$pid" > "$out/native.txt" 2>&1 || true
  timeout 25 adb shell debuggerd "$pid" > "$out/stacks.txt" 2>&1 || true
  head -n 40 "$out/native.txt"
  timeout 8 adb shell dumpsys activity top > "$out/top.txt" || true
  timeout 8 adb shell input tap 540 850 || true
  sleep 12
  timeout 8 adb shell dumpsys activity lastanr > "$out/anr.txt" || true
  timeout 8 adb shell dumpsys activity lastanr-traces > "$out/traces.txt" || true
  snapshot unresponsive
}
interactive() {
  python3 - "$out/$1.xml" "$package" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

p = Path(sys.argv[1])
if not p.exists() or not p.stat().st_size:
    sys.exit(1)
nodes = [n for n in ET.parse(p).iter("node") if n.get("package") == sys.argv[2]]
controls = [n for n in nodes if n.get("enabled") == "true" and
            n.get("clickable") == "true" and n.get("class") != "android.widget.ProgressBar"]
print("Visible browser controls:", [n.get("resource-id") for n in controls][:12])
sys.exit(0 if controls else 1)
PY
}
launch() {
  timeout 50 adb shell am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p "$package"
}
check_app() {
  adb shell pidof "$package" || { echo "Browser process exited"; return 1; }
  adb shell dumpsys window windows | grep -E 'mCurrentFocus|mFocusedApp' || true
  adb shell dumpsys activity activities | grep -F 'ResumedActivity' | grep -F "$package" >/dev/null
}
launch || true
sleep 5
snapshot first
sleep 20
snapshot settled
check_app
if ! interactive settled; then
  sleep 25
  snapshot retry
  check_app
  if ! interactive retry; then
    diagnose_stall
    exit 1
  fi
fi
adb shell am force-stop "$package"
launch
sleep 12
snapshot second
check_app
if ! interactive second; then
  sleep 20
  snapshot restarted
  check_app
  interactive restarted
fi

if [[ ${BROWSER_CHECK:-false} != true ]]; then exit 0; fi
# Separate offline WebUI check, after both unmodified launches. The x86
# emulator's ARM bridge cannot run the isolated ARM renderer reliably.
# Use Chromium's in-process test mode only for local pages on this AVD.
adb shell am force-stop "$package"
adb shell cmd connectivity airplane-mode enable
adb shell svc wifi disable
adb shell svc data disable
[[ "$(adb shell settings get global airplane_mode_on | tr -d '\r')" == 1 ]]
# Let the emulator finish restarting its network and font providers before
# Chromium starts using them. Android kills dependent apps on provider exit.
sleep 16
printf '%s\n' '_ --disable-fre --single-process --disable-background-networking --proxy-server=127.0.0.1:9 --host-resolver-rules="MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"' > "$out/browser-flags.txt"
if [[ ${CHECK_TWO_FINGER_NAV:-false} != true ]]; then
  # The extension controls are rendered inside WebUI. Keep their accessibility
  # nodes available between individual uiautomator dumps on this offline pass.
  sed -i 's/$/ --force-renderer-accessibility/' "$out/browser-flags.txt"
fi
if [[ ${CHECK_TWO_FINGER_NAV:-false} == true ]]; then
  # The failure requires reusing the input stream across a document change.
  # A fresh render widget would not have the ongoing touch sequence.
  sed -i 's/$/ --disable-features=BackForwardCache,RenderDocument --validate-input-event-stream/' "$out/browser-flags.txt"
fi
adb push "$out/browser-flags.txt" /data/local/tmp/chrome-command-line
launch || true
sleep 20
snapshot browser
if grep -q 'permissioncontroller:id/permission_deny_button' "$out/browser.xml"; then
  cp "$out/browser.png" "$out/notification.png"
  adb shell input keyevent KEYCODE_BACK
  sleep 6
  snapshot browser
fi
check_app
if ! interactive browser; then
  sleep 25
  snapshot retry
  check_app
  if ! interactive retry; then
    diagnose_stall
    exit 1
  fi
  cp "$out/retry.xml" "$out/browser.xml"
fi
if grep -q 'id/sad_tab_title' "$out/browser.xml"; then
  echo "Renderer failed to load a tab."
  exit 1
fi
tap_browser_control() {
  local coords x y
  coords=$(python3 - "$out/$1.xml" "${CONTROL_PACKAGE:-$package}" "${@:2}" <<'PY'
import re, sys, xml.etree.ElementTree as ET
nodes = [n for n in ET.parse(sys.argv[1]).iter("node") if n.get("package")==sys.argv[2]]
for rid in sys.argv[3:]:
    for n in nodes:
        if n.get("resource-id","").endswith("/"+rid) or n.get("text")==rid:
            x1,y1,x2,y2 = map(int,re.findall(r"\d+", n.get("bounds","")))
            if x1<x2 and y1<y2:
                print((x1+x2)//2, (y1+y2)//2)
                sys.exit(0)
sys.exit(1)
PY
  ) || return 1
  read -r x y <<< "$coords"
  adb shell input tap "$x" "$y"
}
browser_pid() {
  awk -v app="$package" '/app=ProcessRecord/ {
    split($2, fields, /[:\/]/)
    if (fields[2] == app) {print fields[1]; exit}
  }' "$out/$1-activities.txt"
}
page_requests() {
  grep -Ec 'GET /(finished\.html)? HTTP/.* (200|304) ' "$out/fixture.log"
}
test_settings() {
  local page=$1 round menu result pid before
  pid=$(browser_pid "$page")
  [[ "$pid" =~ ^[0-9]+$ ]]
  if [[ $page == site ]]; then
    # Toggle twice, verifying that the browser reloads the local page.
    # The screenshots also capture the checkbox before and after each tap.
    for round in 1 2; do
      tap_browser_control site menu_button
      sleep 1
      menu="site_adblock_$round"
      snapshot "$menu"
      check_app
      if ! grep -q '/adblock_id"' "$out/$menu.xml"; then
        adb shell input swipe 800 1640 800 440 500
        sleep 1
        snapshot "${menu}_scroll"
        menu="${menu}_scroll"
      fi
      before=$(page_requests)
      tap_browser_control "$menu" adblock_id
      sleep 5
      snapshot "site_reload_$round"
      check_app
      grep -q '127.0.0.1' "$out/site_reload_$round.xml"
      grep -q '/menu_button"' "$out/site_reload_$round.xml"
      grep -Fq " $pid:$package/" "$out/site_reload_$round-activities.txt"
      # Each tap must cause a new request to reach the server.
      # The test page may be revalidated from cache (HTTP 304).
      (( $(page_requests) > before ))
      echo "Ad blocking toggle $round passed"
    done
  fi
  for round in 1 2 3 4; do
    menu="${page}_menu_$round"
    result="${page}_settings_$round"
    tap_browser_control "$page" menu_button
    sleep 1
    snapshot "$menu"
    check_app
    grep -Eq 'new_tab_menu_id|new_incognito_tab_menu_id' "$out/$menu.xml"
    if [[ $round == 1 || $round == 3 ]]; then
      adb shell input keyevent KEYCODE_BACK
    else
      if [[ $page == site ]] || ! tap_browser_control "$menu" preferences_id Settings; then
        adb shell input swipe 800 1640 800 440 500
        sleep 1
        snapshot "${menu}_scroll"
        tap_browser_control "${menu}_scroll" preferences_id Settings
      fi
      sleep 6
      snapshot "$result"
      # On Android 13+ the system can ask again on entering Settings if the
      # first notification prompt was dismissed with Back. Decline it on
      # this disposable emulator and verify the actual Settings view.
      if grep -q 'send you notifications' "$out/$result.xml" &&
          grep -q 'permissioncontroller:id/permission_deny_button' "$out/$result.xml"; then
        cp "$out/$result.png" "$out/${result}_prompt.png"
        CONTROL_PACKAGE=com.google.android.permissioncontroller \
          tap_browser_control "$result" permission_deny_button
        sleep 3
        snapshot "$result"
      fi
      check_app
      grep -F 'ResumedActivity' "$out/$result-activities.txt" | grep -q 'SettingsActivity'
      interactive "$result"
      grep -Fq " $pid:$package/" "$out/$result-activities.txt"
      grep -Eq 'Search engine|Homepage|Passwords|Autofill' "$out/$result.xml"
      adb shell input keyevent KEYCODE_BACK
    fi
    sleep 2
    check_app
    snapshot "${page}_back_$round"
    grep -q '/menu_button"' "$out/${page}_back_$round.xml"
    grep -Fq " $pid:$package/" "$out/${page}_back_$round-activities.txt"
    echo "Menu cycle $page $round passed"
  done
}
if [[ ${CHECK_SITE_MENU:-false} == true || ${CHECK_TWO_FINGER_NAV:-false} == true ]]; then
  # The ADS row is not present on Chromium internal pages. Serve one page
  # over loopback while airplane mode and external network blocking stay on.
  fixture="$RUNNER_TEMP/kiwi-menu-site"
  mkdir -p "$fixture"
  printf '%s\n' '<!doctype html><meta name="viewport" content="width=device-width"><title>Kiwi test page</title><h1>Local menu test</h1>' > "$fixture/index.html"
  if [[ ${CHECK_TWO_FINGER_NAV:-false} == true ]]; then
    cat >> "$fixture/index.html" <<'HTML'
<script>
document.addEventListener('touchstart', event => {
  event.preventDefault();
  if (event.touches.length === 2) setTimeout(() => location.assign('/finished.html'), 400);
}, {passive: false});
</script>
HTML
    cp ci/test-scroll.html "$fixture/finished.html"
    printf 'ok\n' > "$fixture/seen.txt"
  fi
  if [[ ${CHECK_SITE_MENU:-false} == true && ${CHECK_SETTINGS:-false} == true ]]; then
    # The observer reports a change to the shared DOM. No page script invokes
    # the browser's shortcut or reads the saved action.
    cat >> "$fixture/index.html" <<'HTML'
<script>
new MutationObserver(() => {
  if (document.body.textContent === '739139') fetch('/clicked.txt');
}).observe(document.body, {childList: true});
</script>
HTML
    printf 'ok\n' > "$fixture/clicked.txt"
    printf '%s\n' '<!doctype html><html amp><link rel="canonical" href="/article.html"><h1>AMP</h1></html>' > "$fixture/amp.html"
    printf '%s\n' '<!doctype html><h1>Canonical article</h1>' > "$fixture/article.html"
  fi
  python3 -m http.server 18791 --bind 127.0.0.1 --directory "$fixture" > "$out/fixture.log" 2>&1 &
  server_pid=$!
  adb reverse tcp:18791 tcp:18791
  if [[ ${CHECK_SITE_MENU:-false} == true && ${CHECK_SETTINGS:-false} == true ]]; then
    CHECK_TILE=true python3 ci/test-toolbar.py
  else
    tap_browser_control browser search_box_text search_box url_bar location_bar
    sleep 2
    adb shell input text 'http://127.0.0.1:18791/'
    adb shell input keyevent KEYCODE_ENTER
  fi
  sleep 10
  snapshot site
  check_app
  grep -q 'GET / HTTP/.* 200' "$out/fixture.log"
  grep -q '127.0.0.1' "$out/site.xml"
  if [[ ${CHECK_TWO_FINGER_NAV:-false} == true ]]; then
    initial_pid=$(browser_pid site)
    [[ "$initial_pid" =~ ^[0-9]+$ ]]
    bash ci/touch-test/run.sh
    sleep 5
    snapshot navigation
    grep -q 'GET /finished.html HTTP/.* 200' "$out/fixture.log"
    check_app
    [[ "$(browser_pid navigation)" == "$initial_pid" ]]
    grep -q '/menu_button"' "$out/navigation.xml"
    if grep -q 'id/sad_tab_title' "$out/navigation.xml"; then exit 1; fi
    echo "Navigation with two pressed pointers passed"
    bash ci/check-scroll.sh
    snapshot direct_scroll
    check_app
  fi
  if [[ ${CHECK_SITE_MENU:-false} == true ]]; then
    test_settings site
    if [[ ${CHECK_SETTINGS:-false} == true ]]; then
      python3 ci/test-toolbar.py
    else
      CHECK_BOTTOM=true python3 ci/test-toolbar.py
      # Use the platform resolver (no explicit component) and a real plain-text share.
      # The selected link must come from EXTRA_TEXT rather than any earlier URL.
      printf '%s\n' '<!doctype html><h1>Shared web address</h1>' > "$fixture/shared.html"
      timeout 45 adb shell am start -W -a android.intent.action.SEND -t text/plain \
          -p "$package" --es android.intent.extra.TEXT \
          "'Read http://127.0.0.1:18791/earlier.html then http://127.0.0.1:18791/shared.html today'"
      sleep 8
      snapshot shared
      check_app
      grep -q 'GET /shared.html HTTP/.* 200' "$out/fixture.log"
      if grep -q 'GET /earlier.html ' "$out/fixture.log"; then exit 1; fi
      grep -q '127.0.0.1:18791/shared.html' "$out/shared.xml"
      echo "Opened the last link from a plain-text Android share"
      # A browser-internal URL in untrusted shared text must not replace the current page.
      timeout 45 adb shell am start -W -a android.intent.action.SEND -t text/plain \
          -p "$package" --es android.intent.extra.TEXT 'chrome://version/'
      sleep 2
      snapshot ignored_share
      check_app
      grep -q '127.0.0.1:18791/shared.html' "$out/ignored_share.xml"
      echo "Ignored a share without a web link"
    fi
    check_app
  fi
  adb reverse --remove tcp:18791
  exit 0
fi
if [[ ${CHECK_SETTINGS:-false} == true ]]; then test_settings browser; fi
if [[ ${BROWSER_VIA_MENU:-false} == true ]]; then
  tap_browser_control browser menu_button
  sleep 2
  snapshot menu
  if ! tap_browser_control menu extensions_id Extensions; then
    adb shell input swipe 800 1640 800 440 500
    sleep 2
    snapshot menu_scroll
    tap_browser_control menu_scroll extensions_id Extensions
  fi
else
  tap_browser_control browser search_box_text search_box url_bar location_bar
  sleep 2
  adb shell input text 'chrome://extensions/'
  adb shell input keyevent KEYCODE_ENTER
fi
sleep 12
snapshot extensions
check_app
interactive extensions
if grep -q 'id/sad_tab_title' "$out/extensions.xml"; then
  echo "Renderer failed to load extensions."
  exit 1
fi
grep -Ei '([/:]extensions|Developer mode|from store|Search extensions)' "$out/extensions.xml" > /dev/null
if [[ ${CHECK_SETTINGS:-false} == true ]]; then
  test_settings extensions
  python3 ci/test-toolbar.py
  check_app
elif [[ ${BROWSER_VIA_MENU:-false} == true ]]; then
  CHECK_EXTENSION_ZIP=true python3 ci/test-toolbar.py
  check_app
fi
if [[ ${CHECK_SETTINGS:-false} != true && ${BROWSER_VIA_MENU:-false} != true ]]; then
  # The normal tap has a separate path from the long-press action menu.
  initial_pid=$(browser_pid extensions)
  tap_browser_control extensions tab_switcher_button
  sleep 5
  snapshot overview
  check_app
  interactive overview
  [[ "$(browser_pid overview)" == "$initial_pid" ]]
  grep -Eq 'id/(tab_list|tab_grid|tab_title|tab_close|tab_switcher_view_holder|accessibility_tab)' "$out/overview.xml"
  adb shell input keyevent KEYCODE_BACK
  sleep 4
  snapshot overview_closed
  check_app
  [[ "$(browser_pid overview_closed)" == "$initial_pid" ]]
  grep -Fq 'id/url_bar' "$out/overview_closed.xml"
  echo "Default tab switcher open and close passed"
  CHECK_TAB_STYLES=true python3 ci/test-toolbar.py
  check_app
fi

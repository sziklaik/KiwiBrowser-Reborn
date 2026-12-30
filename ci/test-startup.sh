#!/usr/bin/env bash
# Run only on a fresh CI emulator with an ARM64 native bridge.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${API_LEVEL:?}" "${APK:?}"
out=$PWD/startup-results
mkdir -p "$out"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export ANDROID_SERIAL=emulator-5554
package=com.kiwibrowser.reborn
image="system-images;android-$API_LEVEL;google_apis;x86_64"
sdkmanager --install "emulator" "platform-tools" "$image" > "$out/setup.log" || { tail -c 1000 "$out/setup.log"; exit 1; }
sudo chown "$(id -un)" /dev/kvm
echo no | avdmanager create avd --force -n kiwi -k "$image" --device pixel_5
emulator -avd kiwi -port 5554 -no-audio -no-window -no-snapshot -no-boot-anim \
    -gpu swiftshader_indirect -cores 2 -memory 3584 -camera-back none -camera-front none \
    > "$out/emulator.log" 2>&1 &
emu=$!
cleanup() {
  set +e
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
for i in {1..120}; do
  kill -0 "$emu" || exit 1
  [[ "$(timeout 3 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]] && break
  sleep 2
done
[[ "$(adb shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]
abi=$(adb shell getprop ro.product.cpu.abilist)
echo "API level $API_LEVEL / $abi"
[[ "$abi" == *arm64-v8a* ]]
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb install --no-streaming "$APK"
adb logcat -b all -c
adb logcat -v threadtime > "$out/launch.txt" &
log_pid=$!
snapshot() {
  adb shell dumpsys activity activities > "$out/$1-activities.txt"
  grep -E 'ResumedActivity|mFocusedApp' "$out/$1-activities.txt" | head -4 || true
  adb exec-out screencap -p > "$out/$1.png" || true
  timeout 12 adb shell uiautomator dump /sdcard/kiwi-ui.xml >/dev/null && adb pull /sdcard/kiwi-ui.xml "$out/$1.xml" >/dev/null || true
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
adb shell am force-stop "$package"
launch
sleep 12
snapshot second
check_app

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
if [[ ${UKM_PROBE:-false} == true ]]; then
  # Offline, one-build experiment only. Does canonical whitespace get #35
  # through component startup? Keep all original policy tokens and checks.
  adb shell cmd connectivity airplane-mode enable
  adb shell svc wifi disable
  adb shell svc data disable
  echo "f98d0e1581f6905199f734b5be282d81913b6b2d6aa33437360164b5129ae220  $APK" | sha256sum -c
  scratch=$(mktemp -d)
  bt=$(find "$ANDROID_HOME/build-tools" -type f -name apksigner | sort -V | tail -1)
  bt=$(dirname "$bt")
  python3 - "$APK" "$scratch/temp.apk" <<'PY'
import sys, zipfile
policy = b"script-src 'self' blob: filesystem: 'wasm-eval'; object-src 'self' blob: filesystem:;"
count = 0
with zipfile.ZipFile(sys.argv[1]) as src, zipfile.ZipFile(sys.argv[2], "w") as dst:
    for info in src.infolist():
        if info.filename.startswith("META-INF/"):
            continue
        data = src.read(info)
        if info.filename == "lib/arm64-v8a/crazy.libchrome.so":
            count += data.count(policy + b" \x00")
            data = data.replace(policy + b" \x00", policy + b"\x00\x00")
        info.extra = b""
        dst.writestr(info, data)
assert count == 1
PY
  "$bt/zipalign" -f -p 4 "$scratch/temp.apk" "$scratch/aligned.apk"
  keytool -genkeypair -alias avd -keystore "$scratch/avd.p12" -storepass android \
      -keyalg RSA -validity 1 -dname "CN=Offline disposable AVD test"
  "$bt/apksigner" sign --ks "$scratch/avd.p12" --ks-pass pass:android \
      --out "$scratch/probe.apk" "$scratch/aligned.apk"
  APK="$scratch/probe.apk"
  # Resolve AHardwareBuffer through both handles on the ARM64 bridge in a tiny
  # separate NativeActivity. Do not copy any of this code into the browser.
  (
    cd "$scratch"
    ndk=$(find "$ANDROID_HOME/ndk" -name aarch64-linux-android26-clang | sort -V | tail -1)
    platform=$(find "$ANDROID_HOME/platforms" -name android.jar | sort -V | tail -1)
    test -n "$ndk" && test -n "$platform" || exit 1
    mkdir -p resdir/lib/arm64-v8a
    cat > abi.c <<'C'
#include <android/native_activity.h>
#include <android/log.h>
#include <dlfcn.h>
#include <stdio.h>
void ANativeActivity_onCreate(ANativeActivity* a, void* state, size_t size) {
  void* main_lib = dlopen(NULL, RTLD_NOW);
  void* android_lib = dlopen("libandroid.so", RTLD_NOW);
  const char* names[] = {"allocate","acquire","describe","lock","recvHandleFromUnixSocket","release","sendHandleToUnixSocket","unlock"};
  for (int i=0; i<8; ++i) {
    char name[96];
    snprintf(name, sizeof(name), "AHardwareBuffer_%s", names[i]);
    __android_log_print(ANDROID_LOG_INFO,"KiwiBufferTest","%s main=%i android=%i",name,
        !!dlsym(main_lib,name), !!(android_lib && dlsym(android_lib,name)));
  }
  ANativeActivity_finish(a);
}
C
    "$ndk" -shared -fPIC abi.c -o resdir/lib/arm64-v8a/libprobe.so -landroid -llog -ldl
    cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.kiwi.buffer">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="31"/>
  <application android:hasCode="false">
    <activity android:name="android.app.NativeActivity" android:exported="true">
      <meta-data android:name="android.app.lib_name" android:value="probe"/>
    </activity>
  </application>
</manifest>
XML
    "$bt/aapt" package -f -I "$platform" -M AndroidManifest.xml -F check.apk resdir/
    "$bt/zipalign" -f -p 4 check.apk checked.apk
    "$bt/apksigner" sign --ks avd.p12 --ks-pass pass:android --out abi.apk checked.apk
    adb install --no-streaming abi.apk
    adb shell am start -W -n test.kiwi.buffer/android.app.NativeActivity
    sleep 2
    adb logcat -d -s KiwiBufferTest:I | tee "$out/buffer-support.txt"
    adb shell am force-stop test.kiwi.buffer
  ) || echo "No native buffer comparison available"

  EXTRA_TEST_FLAGS='--enable-features=Ukm --disable-features=AndroidSurfaceControl --js-flags=--jitless --metrics-recording-only --disable-background-networking --disable-default-apps --proxy-server=127.0.0.1:9 --host-resolver-rules="MAP * ~NOTFOUND"'
  printf '%s\n' "_ $EXTRA_TEST_FLAGS" \
      > "$out/chrome-command-line"
  adb push "$out/chrome-command-line" /data/local/tmp/chrome-command-line
fi
adb install --no-streaming "$APK"
adb logcat -b all -c
adb logcat -v threadtime > "$out/launch.txt" &
log_pid=$!
snapshot() {
  adb shell dumpsys activity activities > "$out/$1-activities.txt"
  grep -E 'ResumedActivity|mFocusedApp' "$out/$1-activities.txt" | head -4 || true
  adb exec-out screencap -p > "$out/$1.png" || true
  if timeout 12 adb shell uiautomator dump "/sdcard/kiwi-$1.xml" >/dev/null; then
    adb pull "/sdcard/kiwi-$1.xml" "$out/$1.xml" >/dev/null || true
  fi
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

if [[ ${UKM_PROBE:-false} != true ]]; then exit 0; fi
# Separate browser-only check on a disposable offline AVD. Never automate
# the first-run consent buttons or create a real account.
adb shell am force-stop "$package"
adb shell svc wifi disable
adb shell svc data disable
printf '%s\n' "_ ${EXTRA_TEST_FLAGS:-} --disable-fre" > "$out/browser-flags.txt"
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
# Find the search box on both the new-tab page and the normal toolbar.
coords=$(python3 - "$out/browser.xml" "$package" <<'PY'
import re, sys, xml.etree.ElementTree as ET
nodes = [n for n in ET.parse(sys.argv[1]).iter("node") if n.get("package")==sys.argv[2]]
for rid in ("search_box_text","search_box","url_bar","location_bar"):
    for n in nodes:
        if n.get("resource-id","").endswith("/"+rid):
            x1,y1,x2,y2 = map(int,re.findall(r"\d+", n.get("bounds","")))
            if x1<x2 and y1<y2:
                print((x1+x2)//2, (y1+y2)//2)
                sys.exit(0)
sys.exit(1)
PY
)
read -r x y <<< "$coords"
adb shell input tap "$x" "$y"
sleep 2
adb shell input text 'chrome://extensions/'
adb shell input keyevent KEYCODE_ENTER
sleep 12
snapshot extensions
check_app
interactive extensions

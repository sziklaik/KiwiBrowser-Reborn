#!/usr/bin/env bash
# Build the UI driver with the SDK installed on the Android test runner.
set -euo pipefail
: "${ANDROID_HOME:?}" "${RUNNER_TEMP:?}" "${ANDROID_SERIAL:?}"
[[ $ANDROID_SERIAL == emulator-5554 ]]
src=$(cd "$(dirname "$0")" && pwd)
sdk=$(find "$ANDROID_HOME/platforms" -name android.jar | sort -V | tail -1)
tools=$(find "$ANDROID_HOME/build-tools" -name aapt2 | sort -V | tail -1)
tools=$(dirname "$tools")
work=$(mktemp -d "$RUNNER_TEMP/two-finger-XXXXXX")
cd "$work"
javac --release 8 -cp "$sdk" -d . "$src/TwoFingerNavigation.java"
"$tools/d8" --min-api 30 --lib "$sdk" --output . test/kiwi/touch/*.class
"$tools/aapt2" link --manifest "$src/AndroidManifest.xml" -I "$sdk" -o unsigned.apk
zip -q -0 unsigned.apk classes.dex
"$tools/zipalign" -f 4 unsigned.apk aligned.apk
keytool -genkeypair -keystore driver.jks -alias driver -keyalg RSA -keysize 2048 \
    -dname "CN=Local Emulator Driver" -storepass android -keypass android -validity 1
"$tools/apksigner" sign --ks driver.jks --ks-pass pass:android --out driver.apk aligned.apk
adb install --no-streaming driver.apk
timeout 35 adb shell am instrument -w -e gesture "${1:-navigation}" test.kiwi.touch/.TwoFingerNavigation | tee driver-result.txt
grep -q 'INSTRUMENTATION_CODE: -1' driver-result.txt

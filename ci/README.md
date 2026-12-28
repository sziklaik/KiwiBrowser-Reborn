# ARM64 test builds

Open [Kiwi Reborn ARM64](https://github.com/sziklaik/KiwiBrowser-Reborn/actions/workflows/build_apk.yml)
and run it on the **kiwi** branch. Choose **prepare** to check the Chromium
checkout, dependencies, overlay and Ninja graph, or **apk** to also compile,
check and upload the APK and SHA-256 file. A push to the build configuration
normally runs only the quick source check. On the `kiwi` branch, prefix a build
configuration commit message with `[prepare]` or `[apk]` followed by a space
to request the corresponding mode. The inherited release workflow still targets
the original project's infrastructure and is not part of this build.

The source of truth is the Kiwi overlay on Chromium 105.0.5195.24. The upstream
tag must resolve to the commit in `ci/kiwi.sh`. The two Chromium reference
branches are not merged into the build. The full Chromium source, Android
dependencies and build tools are fetched on the GitHub-hosted Linux runner.
No Kiwi server, private release credentials or self-hosted builder are required.

The test package `com.kiwibrowser.reborn` uses native size optimization and
R8 shrinking. The signing step replaces Chromium's development signature
with AOSP testkey and checks the certificate fingerprint and all three APK
signatures. v1 covers Android 6 (API 23), v2 starts at Android 7 and v3 at
Android 9. The test key is public and the engine is obsolete. Use the
build only to test the interface, without accounts or sensitive data.

After download, unzip the artifact and run `sha256sum -c *.sha256` in it.
GitHub Actions retains the artifact for seven days. The build reserves time
to save up to 4 GB of compiler cache. If the time budget expires, rerun the
job to reuse cached objects. This is a compiler cache, not a full snapshot.
Dependency, GN, compilation, signing and disk errors require a fix rather
than repeated runs. Check the first failing step and its log.

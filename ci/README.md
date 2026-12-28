# ARM64 test builds

Open [Kiwi Reborn ARM64](https://github.com/sziklaik/KiwiBrowser-Reborn/actions/workflows/build_apk.yml)
and run it on the **kiwi** branch. Choose **prepare** to check the Chromium
checkout, dependencies, overlay and Ninja graph, or **apk** to also compile,
check and upload the APK and SHA-256 file. A push to the build configuration
normally runs only the quick source check. On the `kiwi` branch, prefix a
build configuration commit with `[prepare] ` to run the same preparation
checks as the manual **prepare** option. Only a manual **apk** request
can start compilation. The inherited release workflow still targets
the original project's infrastructure and is not part of this build.

The source of truth is the Kiwi overlay on Chromium 105.0.5195.24. The upstream
tag must resolve to the commit in `ci/kiwi.sh`. The two Chromium reference
branches are not merged into the build. The full Chromium source, Android
dependencies and build tools are fetched on the GitHub-hosted Linux runner.
No Kiwi server, private keys or self-hosted builder are required.

The APK uses Chromium's public development signing key and the separate
package `com.kiwibrowser.reborn`. It is for testing the old interface, not a
release or an update for the official Kiwi package. The engine is obsolete.
Do not use this test build for accounts or sensitive browsing.

After download, unzip the artifact and run `sha256sum -c *.sha256` in it.
GitHub Actions retains the artifact for seven days. The build reserves time
to save up to 4 GB of compiler cache. If the time budget expires, rerun the
job to reuse cached objects. This is a compiler cache, not a full snapshot.
Dependency, GN, compilation, signing and disk errors require a fix rather
than repeated runs. Check the first failing step and its log.

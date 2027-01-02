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

The launcher label is **Kiwi Browser Reborn**. The regular, round and themed
icons use the hatchling design. Upgrading from build 103 keeps the package
name and signing certificate. The settings and toolbar test also checks the
existing browser profile after an in-place update when given a previous run.

After download, unzip the artifact and run `sha256sum -c *.sha256` in it.
GitHub Actions retains the artifact for seven days. The build reserves time
to save up to 4 GB of compiler cache. If the time budget expires, rerun the
job to reuse cached objects. This is a compiler cache, not a full snapshot.
Dependency, GN, compilation, signing and disk errors require a fix rather
than repeated runs. Check the first failing step and its log.

## Reproduce an Android startup failure

The [startup test](https://github.com/sziklaik/KiwiBrowser-Reborn/actions/workflows/test_startup.yml)
uses the signed APK from a successful ARM64 run on `kiwi`. Enter the numeric
Actions run ID from the build URL and select API 30, 34 or 35. A push starting
with `[startup] <run ID> <API>` selects the same test. Successful `[apk]`
push builds start it automatically on API 35. The test verifies the checksum,
checks the ARM64 bridge, then tests a fresh launch and a forced restart.
The startup artifact contains emulator screenshots, activity state, process
exit reasons and logcat. Emulator results do not cover vendor-specific behavior.

To reproduce an update, supply the previous build's run ID or include
`[from=RUN_ID]` after the API level in a startup request. The older build
is started first, then replaced with `adb install -r` without clearing storage.
Its crash log is kept separately. The optional `[browser]` check starts a
third time in airplane mode, skips onboarding and opens the extensions page.
Only that offline pass uses Chromium's in-process test renderer because the
x86 emulator's ARM translation can fail in a separate renderer process.
Neither normal launch uses test flags. Test switches are never packaged.
By default the offline check types the URL and presses Enter. Add `[menu]`
alongside `[browser]` to use the Extensions item of the app menu.
With no additional options, `[browser]` also opens and closes the default
tab switcher. It checks all six phone layouts with two different tabs,
checks the centered card before and after each horizontal swipe, and reopens
the overview after leaving a different card in the center without selecting it.
The active tab must remain selected and return to the center on reopening.
The legacy layouts sample both upper corners of the selected card and the
lower part of the Extensions preview. The vertical stacks must expose both
titles. The default stack test selects each page by its title and checks the
resulting address. This also covers a profile installed over an older build.
It also checks the bottom address bar after a restart. Use `[browser] [site]`
without `[settings]` to
test bottom placement separately on the local site.
The `[browser] [menu]` combination loads a permission-free
Manifest V3 ZIP through Android's file picker and opens its popup from
the Extensions shortcut. The test creates this ZIP on the runner. It fails
if the browser requests a capture permission before opening the picker.

Use `[browser] [settings]` to repeat opening and dismissing the overflow
menu and navigating to Settings on the new tab and Extensions pages.
The same offline test checks the toolbar switches, the Privacy page, both
theme backgrounds, URL focus and the long-press tab menu. After a theme
change it checks the selected shortcut's label, opens its settings by
long-pressing it, and navigates from the version page to Extensions with
a tap. This tests that the icon still has both actions. It measures the
right edge of the URL field with animator duration scale set to 10 on the
disposable Pixel 5 emulator, then restores the previous scale.
Use `[browser] [site]` to run the same checks against a loopback-only HTTP
fixture. The web page also exercises the ad blocking control, which is not
present on internal pages. These checks do not need an external test site.

Use `[browser] [touch]` to test navigation while two fingers are down. A
disposable instrumentation APK drives the emulator. It targets only itself.
The offline fixture navigates to a second local document on the second
pointer down. Neither the fixture nor the UI driver is part of the browser.

## Kiwi UI and page behavior

To open a shared web link, select Kiwi in Android's share sheet for plain text.
With several links, Kiwi opens the last HTTPS link or the last HTTP link if
none uses HTTPS. Text without a web link is ignored. The offline test with
`[browser] [site]` checks this route using Android's intent resolver after
the bottom toolbar test.

Settings has separate **Toolbar** and **Toolbar shortcut** screens. The latter
selects a built-in action or a named script. Only an explicit tap runs a
script on the visible HTTP(S) page. The script can change that page's DOM,
but runs in a separate world from the site's own JavaScript. Browser,
extension and Web Store documents do not accept these actions.

The phone overview uses the tab management module for every style.
**Default** and **Original** stack square-cornered previews vertically. Each
document uses 90% of the screen width. The spacing adapts to the window and
tab count. Spread or pinch two fingers to change the spacing while browsing
the stack. Reopen the switcher to restore the initial spacing. The current
tab keeps its selected state without tinting its header or border. The same
page styling applies in **Vertical**. In **Horizontal**, swipe sideways to
switch previews or vertically to close one. The regular tab overview menu
opens the existing clear browsing data screen for confirmation. **Vertical** and
**Grid** support groups. **List** shows compact rows. **Desktop** places a
tab strip above the address bar and keeps the site user agent unchanged.
Choose a style under **Tab switcher** and relaunch to apply it.

On the regular new-tab page, use `Add new website` to pin a shortcut. Long-press
and release to edit or delete it, or drag to another shortcut to reorder.
Site icons come from the local browser profile.

Use **Accessibility** for text reflow and **Privacy and security** for AMP
handling and incognito protection. Reflow is off by default. Incognito
protection remains on by default for upgrades. AMP handling uses a matching
publisher's canonical URL and leaves ordinary pages alone.

Run `node ci/test-page-preferences.js` to test the page helper without a network.
The emulator combination `[browser] [site] [settings]` adds a loopback site
tile, opens it, checks a custom action and a canonical AMP navigation,
then checks that both the desktop strip and the selected action survive
a restart. The Android emulator is
offline throughout these UI checks. They do not install store extensions.

### Page gestures

The browser accepts horizontal history gestures at the viewport edges.
Vertical overscroll cannot reload the document. Manual reload, page scripts
and CSS overscroll behavior still work independently.

The Android gesture detector forwards changed finger coordinates without
deducting a drag threshold or locking an axis. The compositor drains the touch
gesture queue on receipt, without scroll prediction. Keep the renderer's
touch-action, preventDefault and cancellation handling intact. Test a stationary
tap, long press, short drag, diagonal drag and two-pointer navigation separately.

# Chromium 159 Android port

This target tracks Android stable 159.0.8154.112. It pins the Chromium tag,
V8 and depot_tools to the matching revisions. On a fresh Linux Android build
host, export RUNNER_TEMP to an empty writable directory and run the two
commands in order.

```sh
bash ci/engine159/build.sh sync
bash ci/engine159/build.sh compile
```

The Kiwi target is //kiwi:engine. Its dependencies include content, Blink, V8,
the extensions backend and the embedder user agent implementation. The
compile step selects the Java page boundary and the changed native objects.
It rejects a dependency on the Chrome Android app. It does not publish an APK.

KiwiPage receives an existing WebContents, preserves LoadUrlParams, keeps
the visible and committed URL separate and exposes history gestures to the
host. Detach it before replacing the tab's WebContents. The host still owns
the profile and the tab. Page reload goes through explicit navigation.

The native bridge lists enabled, visible extension actions by tab ID in
Kiwi's menu format. It runs the existing rewrap and AMP helper in a world
separate from explicit custom actions and extension content scripts.
Menus, shortcut execution, profile setup and APK packaging are separate
integration steps. The build reads the page helper from the checked-out
Kiwi source and reserves the world IDs in the pinned source tree.

The installable app remains on its existing pin until tab creation, native
startup, extensions, profile migration and the UI have passed integration
tests. Never change the advertised milestone independently of the engine.

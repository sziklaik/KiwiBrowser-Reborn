# Chromium 159 Android port

This target tracks Android stable 159.0.8154.112. It pins the Chromium tag,
V8 and depot_tools to the matching revisions. On a fresh Linux Android build
host, export RUNNER_TEMP to an empty writable directory and run the two
commands in order.

```sh
bash ci/engine159/build.sh sync
bash ci/engine159/build.sh compile
```

The GN root is //kiwi:engine. Its dependencies include content, Blink, V8,
the extensions backend and the embedder user agent implementation. The
compile step selects the Java page boundary and the changed native objects.
It rejects a dependency on the Chrome Android app. It does not publish an APK.

KiwiPage receives an existing WebContents, preserves LoadUrlParams, keeps
the visible and committed URL separate and exposes history gestures to the
host. Detach it before replacing the tab's WebContents. The host still owns
the profile and the tab. Page reload goes through explicit navigation.

The installable app remains on its existing pin until tab creation, native
startup, extensions, profile migration and the UI have passed integration
tests. Never change the advertised milestone independently of the engine.

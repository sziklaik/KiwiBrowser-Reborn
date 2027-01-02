#!/usr/bin/env bash
# Run in a fresh checkout. The full Chromium tree lives outside the fork.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
version=105.0.5195.24
chromium=64038a114b86434efcce9c36697be10e333f911a
depot=f16280dcfa3b87960a46ddd57f019f0f6a66c683
trees=(base chrome components content extensions net remoting services third_party ui)
work="${RUNNER_TEMP:?}/reborn"
src=$work/src
out=out/Reborn
export PATH="$work/depot_tools:$PATH"
export DEPOT_TOOLS_UPDATE=0
export GIT_TERMINAL_PROMPT=0

check() {
    diff -u <(printf 'CHROMIUM_MAJOR=105\nCHROMIUM_MINOR=0\nCHROMIUM_BUILD=5195\nCHROMIUM_PATCH=24\n') CHROMIUM_VERSION
    diff -u <(sed 's/^CHROMIUM_//' CHROMIUM_VERSION) chrome/VERSION
    for tree in "${trees[@]}"; do test -d "$tree"; done
    grep -Fq 'kiwi_java_sources = [' chrome/android/chrome_java_sources.gni
    grep -Fq 'kiwi_java_resources = [' chrome/android/chrome_java_resources.gni
    grep -Fq 'chrome_public_apk_or_module_tmpl("chrome_public_apk")' chrome/android/BUILD.gn
    python3 ci/check_inputs.py "$repo"
    if command -v node >/dev/null; then node ci/test-page-preferences.js; fi
    python3 -c 'import ast; ast.parse(open("ci/gclient").read())'
    echo "Kiwi overlay targets Chromium $version ($chromium)"
}

sync() {
    check
    mkdir -p "$work"
    cp ci/gclient "$work/.gclient"
    cd "$work"
    git init -q depot_tools
    git -C depot_tools fetch -q --depth=1 https://chromium.googlesource.com/chromium/tools/depot_tools.git "$depot"
    git -C depot_tools checkout -q --detach "$depot"
    ./depot_tools/ensure_bootstrap
    git init -q src
    git -C src remote add origin https://chromium.googlesource.com/chromium/src.git
    git -C src fetch --depth=1 origin "refs/tags/$version"
    test "$(git -C src rev-parse 'FETCH_HEAD^{commit}')" = "$chromium"
    git -C src checkout -q --detach "$chromium"
    gclient sync --no-history --nohooks --jobs 4 --revision "src@$chromium"
    test "$(git -C src rev-parse HEAD)" = "$chromium"
    gclient runhooks
    df -h "$work"
}

overlay() {
    test "$(git -C "$src" rev-parse HEAD)" = "$chromium"
    for path in BUILD.gn DEPS ui/events/gesture_detection/gesture_detector.cc; do
        test -s "$src/$path" || { echo "Missing Chromium input: $path" >&2; exit 1; }
    done
    # Copy only tracked source paths. Keep Chromium's root build files, DEPS
    # checkouts and all upstream files that the fork doesn't replace.
    git ls-files -z -- "${trees[@]}" | tar --null -T - -cf - | tar -xf - -C "$src"
    # Keep M105's matching tab list, switcher, menu dispatch and toolbar JNI.
    # These paths stay in the fork for reference, but target older APIs.
    git -C "$src" restore --source="$chromium" --worktree \
        --pathspec-from-file="$repo/ci/chromium-java.txt"
    # Use the pinned Android startup, IPC, download and profile APIs.
    git -C "$src" restore --source="$chromium" --worktree \
        --pathspec-from-file="$repo/ci/chromium-native.txt"
    git -C "$src" apply "$repo/ci/android-extensions.patch"
    git -C "$src" apply "$repo/ci/kiwi-android.patch"
    git -C "$src" apply "$repo/ci/compile-fixes.patch"
    git -C "$src" apply "$repo/ci/android-java.patch"
    git -C "$src" apply "$repo/ci/android-native.patch"
    git -C "$src" apply "$repo/ci/android-components.patch"
    git -C "$src" apply "$repo/ci/android-downloads.patch"
    git -C "$src" apply "$repo/ci/android-link.patch"
    git -C "$src" apply "$repo/ci/android-extension-services.patch"
    git -C "$src" apply "$repo/ci/android-tabs.patch"
    git -C "$src" apply "$repo/ci/android-platform.patch"
    git -C "$src" apply "$repo/ci/android-kiwi.patch"
    git -C "$src" apply "$repo/ci/android-extension-runtime.patch"
    git -C "$src" apply "$repo/ci/android-startup.patch"
    git -C "$src" apply "$repo/ci/android-touch-cancel.patch"
    git -C "$src" apply "$repo/ci/direct-scroll.patch"
    git -C "$src" apply "$repo/ci/android-toolbar.patch"
    git -C "$src" apply "$repo/ci/android-parity.patch"
    git -C "$src" apply "$repo/ci/android-webstore.patch"
    git -C "$src" apply "$repo/ci/android-tiles.patch"
    git -C "$src" apply "$repo/ci/android-shortcut.patch"
    git -C "$src" apply "$repo/ci/android-feed.patch"
    # The upstream checkout can retain files which have been removed from our
    # source lists. Remove them here as well, before generating Android targets.
    rm -f "$src/chrome/android/java/src/org/chromium/chrome/browser/SwipeRefreshHandler.java"
    rm -f "$src/chrome/browser/feed/android/java/src/org/chromium/chrome/browser/feed/"{FeedSwipeRefreshLayout,RefreshIphScrollListener}.java
    cmp chrome/android/chrome_java_sources.gni "$src/chrome/android/chrome_java_sources.gni"
    cmp chrome/android/chrome_java_resources.gni "$src/chrome/android/chrome_java_resources.gni"
}

generate() {
    overlay
    # Keep the complete list even if GN or Ninja stops at the first missing file.
    local input_status=0
    python3 ci/check_inputs.py "$src" || input_status=$?
    cd "$src"
    mkdir -p "$out"
    cp "$repo/ci/arm64.gn" "$out/args.gn"
    printf 'android_override_version_code = "%s"\nandroid_override_version_name = "%s-reborn.%s"\n' \
        "${GITHUB_RUN_NUMBER:?}" "$version" "$GITHUB_RUN_NUMBER" >> "$out/args.gn"
    # Restrict generation to the public APK closure on GN versions with filtering.
    local -a scope=()
    if buildtools/linux64/gn help dotfile | grep -w root_patterns >/dev/null; then
        scope=(--root-target=//chrome/android:chrome_public_apk
               --root-pattern=//chrome/android:chrome_public_apk)
    fi
    buildtools/linux64/gn --version
    echo "GN scope: ${scope[*]:-full tree}"
    buildtools/linux64/gn gen "$out" --fail-on-unused-args "${scope[@]}"
    local ninja=${NINJA_BIN:-/usr/bin/ninja}
    if ! "$ninja" -C "$out" -n chrome_public_apk > "$work/plan.log"; then
        # Ninja stops at the first missing input. Report other source paths
        # in the same graph so a single repair can cover all of them.
        "$ninja" -C "$out" -t inputs chrome_public_apk > "$work/inputs.txt"
        (cd "$out" && python3 - "$work/inputs.txt" <<'PYTHON'
from pathlib import Path
import sys

paths = Path(sys.argv[1]).read_text().splitlines()
missing = [p for p in paths if p.startswith("../../") and not Path(p).exists()]
print(f"Missing files under the Chromium source root: {len(missing)}")
for path in sorted(missing)[:200]:
    print(path)
PYTHON
        )
        return 1
    fi
    "$ninja" -C "$out" -t inputs chrome_public_apk > "$work/apk-inputs.txt"
    if grep -E '/(SwipeRefreshHandler|FeedSwipeRefreshLayout|RefreshIphScrollListener)\.java$|/third_party/android_swipe_refresh/' "$work/apk-inputs.txt"; then
        echo "Unexpected Android refresh gesture source in the app" >&2
        return 1
    fi
    echo "Web and feed gestures absent from APK inputs"
    tail -n 3 "$work/plan.log"
    df -h "$work"
    return "$input_status"
}

compile() {
    cd "$src"
    # Fresh checkout timestamps must not invalidate the entire compiler cache.
    export CCACHE_BASEDIR="$src"
    export CCACHE_COMPILERCHECK
    CCACHE_COMPILERCHECK="string:$(sha256sum third_party/llvm-build/Release+Asserts/bin/clang | cut -d' ' -f1)"
    ccache --zero-stats
    trap 'ccache --show-stats; df -h "$work"' EXIT
    # Keep a time reserve for cache upload before GitHub stops the runner.
    budget=$(( STARTED + 320 * 60 - $(date +%s) ))
    if (( budget < 60 )); then echo '::error::No compile time left after sync'; exit 1; fi
    local ninja=${NINJA_BIN:-/usr/bin/ninja}
    local -a goals=(chrome_public_apk)
    # Keep compiling independent targets within the existing time limit.
    local errors=0
    if [[ $1 == priority ]]; then
        # Run the APK's Java and resource actions before the bulk of C++.
        # Use the same output directory, so Ninja reuses completed actions.
        "$ninja" -C "$out" -t targets all > "$work/targets.txt"
        local target
        goals=()
        for target in chrome/android:chrome_java \
            obj/chrome/android/chrome_java.javac.jar \
            obj/chrome/android/chrome_base_module_resources.resources.zip \
            obj/chrome/android/chrome_public_apk_base_module_resources.resources.zip \
            gen/ui/webui/resources/library.manifest gen/chrome/grit/browser_resources.h \
            obj/net/net/url_request_http_job.o clang_x64/obj/net/net/url_request_http_job.o \
            obj/chrome/browser/extensions/extensions/downloads_api.o \
            obj/chrome/browser/extensions/extensions/cookies_api.o \
            obj/chrome/browser/extensions/extensions/desktop_capture_base.o \
            obj/chrome/browser/extensions/extensions/chrome_extension_function_details.o \
            obj/chrome/browser/extensions/extensions/chrome_content_browser_client_extensions_part.o \
            obj/chrome/browser/ui/ui/extension_install_ui_default.o \
            obj/chrome/browser/browser/browser_process_impl.o \
            obj/chrome/browser/browser/chrome_browser_main_extra_parts_profiles.o \
            obj/chrome/browser/browser/media_capture_devices_dispatcher.o \
            obj/chrome/browser/extensions/extensions/extension_tab_util.o \
            obj/chrome/browser/extensions/extensions/tabs_api.o \
            obj/chrome/browser/extensions/extensions/tabs_event_router.o \
            obj/chrome/browser/extensions/extensions/tab_groups_api.o \
            obj/chrome/browser/extensions/extensions/developer_private_api.o \
            obj/chrome/browser/extensions/extensions/extension_install_prompt.o \
            obj/chrome/browser/extensions/extensions/extension_disabled_ui.o \
            obj/chrome/browser/extensions/extensions/extension_uninstall_dialog.o \
            obj/chrome/browser/extensions/extensions/external_install_error.o \
            obj/chrome/browser/browser/chrome_extension_options_guest_delegate.o \
            obj/chrome/browser/ui/ui/tab_contents_synced_tab_delegate.o \
            obj/chrome/browser/extensions/extensions/chrome_extensions_api_client.o \
            obj/chrome/browser/extensions/extensions/chrome_management_api_delegate.o \
            obj/chrome/browser/extensions/extensions/webstore_private_api.o \
            obj/chrome/browser/extensions/extensions/sessions_api.o \
            obj/chrome/browser/extensions/extensions/search_api.o \
            obj/chrome/browser/extensions/extensions/tab_capture_api.o \
            obj/chrome/browser/extensions/extensions/debugger_api.o \
            obj/chrome/browser/extensions/extensions/command_service.o \
            obj/chrome/browser/extensions/extensions/bookmark_manager_private_api.o \
            obj/chrome/browser/extensions/extensions/safe_browsing_private_event_router.o \
            obj/chrome/browser/extensions/extensions/enterprise_reporting_private_api.o \
            obj/chrome/browser/browser/capture_access_handler_base.o \
            obj/chrome/browser/ui/ui/web_app_ui_manager_impl.o \
            obj/chrome/browser/web_applications/web_applications/web_app_stubs.o \
            obj/chrome/browser/ui/ui/tab_utils.o \
            obj/chrome/browser/ui/ui/tab_model_jni_bridge.o \
            obj/chrome/browser/browser/download_crx_util.o \
            obj/chrome/browser/browser/kiwi_app_menu_bridge.o; do
            if grep -Fq "$target: " "$work/targets.txt"; then
                goals+=("$target")
            fi
        done
        if (( ${#goals[@]} == 0 )); then echo 'Missing priority targets' >&2; exit 1; fi
        printf 'Building %s\n' "${goals[@]}"
    fi
    # Keep errors from independent actions together for the next incremental run.
    timeout --signal=INT --kill-after=90s "$budget" "$ninja" \
        -C "$out" -j4 -k "$errors" "${goals[@]}" 2>&1 | tee "$work/build.log" |
        awk '
            /^\[[0-9]+\/[0-9]+\]/ && ++progress % 500 != 1 { next }
            /^ld.lld: error:/ { refs = 0; ++link_errors }
            /^>>>/ && ++refs > 2 { next }
            { print substr($0, 1, 1500); fflush() }
            END { if (link_errors) print "Link errors:", link_errors }
        ' || {
        rc=$?
        grep -E 'FAILED:|: (fatal )?error:|^Error|^Exception|^ninja:|^Traceback|^Caused by:' \
            "$work/build.log" | cut -c1-350 | tail -n 120 || true
        if (( rc == 124 )); then
            echo '::error::Time budget reached. Re-run the workflow to reuse cached objects.'
        fi
        exit "$rc"
    }
}

verify() {
    cd "$src"
    mkdir -p "$repo/dist"
    dest="KiwiBrowser-Reborn-arm64-$GITHUB_RUN_NUMBER.apk"
    bash "$repo/ci/sign-apk.sh" sign "$src/$out/apks/ChromePublic.apk" "$repo/dist/$dest"
    cd "$repo/dist"
    sha256sum "$dest" | tee "$dest.sha256"
}

case "${1:-}" in
    check) check ;;
    sync) sync ;;
    generate) generate ;;
    priority|compile) compile "$1" ;;
    verify) verify ;;
    *) echo "Usage: $0 check|sync|generate|priority|compile|verify" >&2; exit 2 ;;
esac

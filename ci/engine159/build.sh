#!/usr/bin/env bash
# Build the engine boundary in a disposable tree. Do not copy M105 into M159.
set -euo pipefail
stage=$(cd "$(dirname "$0")" && pwd)
work=${RUNNER_TEMP:?}/kiwi-m159
version=159.0.8154.112
revision=320e043c27115e490236803d38a3bac84239eff5
v8=ac27cdef9f6b34eb0df0842974001cc4fcca4dbc
depot=c4cdaeebba9b9ed92d041997317ffdbd042158ac
export PATH="$work/depot_tools:$PATH"
export GIT_TERMINAL_PROMPT=0 DEPOT_TOOLS_UPDATE=0
out=out/Engine

checkout() {
    mkdir -p "$work"
    cd "$work"
    cp "$stage/../gclient" .gclient
    git init -q depot_tools
    git -C depot_tools fetch -q --depth=1 https://chromium.googlesource.com/chromium/tools/depot_tools.git "$depot"
    git -C depot_tools checkout -q --detach "$depot"
    ./depot_tools/ensure_bootstrap
    git init -q src
    git -C src remote add origin https://chromium.googlesource.com/chromium/src.git
    git -C src fetch -q --depth=1 origin "refs/tags/$version"
    test "$(git -C src rev-parse 'FETCH_HEAD^{commit}')" = "$revision"
    git -C src checkout -q --detach "$revision"
    test "$(cut -d= -f2 src/chrome/VERSION | paste -sd.)" = "$version"
    grep -Fq "$depot" src/DEPS
    gclient sync --no-history --nohooks --jobs 4 --revision "src@$revision"
    test "$(git -C src rev-parse HEAD)" = "$revision"
    test "$(git -C src/v8 rev-parse HEAD)" = "$v8"
    gclient runhooks
    echo "Verified Chromium $version ($revision), V8 $v8"
    df -h "$work"
}

compile() {
    cd "$work/src"
    test "$(git rev-parse HEAD)" = "$revision"
    git apply --check "$stage/scroll.patch"
    git apply "$stage/scroll.patch"
    cp "$stage"/overscroll_refresh.{cc,h} ui/android/
    cp -R "$stage/kiwi" .
    mkdir -p "$out"
    cp "$stage/args.gn" "$out/"
    local gn=buildtools/linux64/gn
    "$gn" gen "$out" --fail-on-unused-args --root-target=//kiwi:engine --root-pattern=//kiwi:engine
    "$gn" desc "$out" //kiwi:engine deps --all > "$work/deps.txt"
    for dep in //extensions/browser //extensions/renderer //content/public/android:content_java //components/embedder_support:user_agent; do
        grep -Fq "$dep" "$work/deps.txt"
    done
    if grep -E '^[[:space:]]*//chrome/android(:|/)' "$work/deps.txt"; then
        echo "Unexpected dependency on Chrome Android UI" >&2
        exit 1
    fi
    ninja -C "$out" -t targets all > "$work/targets"
    local object target
    local -a goals=(kiwi:kiwi_contents_java)
    for object in overscroll_refresh gesture_detector gesture_configuration_android gesture_provider input_handler_proxy user_agent_utils; do
        target=$(awk -F: -v file="/$object.o" 'index($1,"obj/")==1 && substr($1,length($1)-length(file)+1)==file {print $1; exit}' "$work/targets")
        test -n "$target" || { echo "Missing native target $object"; exit 1; }
        goals+=("$target")
    done
    printf 'Engine target %s\n' "${goals[@]}"
    ninja -C "$out" -j4 -k 8 "${goals[@]}" 2>&1 |
        awk '/^\[[0-9]+\/[0-9]+\]/ && ++i%500!=1 {next} {print substr($0,1,1600);fflush()}'
    echo "Kiwi M159 WebContents interface and ARM64 objects compiled"
}

case "${1:-}" in
    sync) checkout ;;
    compile) compile ;;
    *) echo "Use sync or compile" >&2; exit 2 ;;
esac

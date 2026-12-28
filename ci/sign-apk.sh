#!/usr/bin/env bash
# Public Android test key only. No private release credentials are used.
set -euo pipefail
export LC_ALL=C
work="${RUNNER_TEMP:?}/reborn"
tools=$work/src/third_party/android_sdk/public/build-tools/31.0.0
keys=$work/aosp-testkey
revision=897e2ff8232b9f7a96493855e57f7a01f999109e
fingerprint=a40da80a59d170caa950cf15c18c454d47a39b26989d8b640ecd745ba71bf5dc

check_key() {
    (cd "$keys" && sha256sum --check <<'DIGESTS'
495675d32e89a149d5abe191f4e9c0e218b9068714e9b53a7c91e164a0741a23  testkey.pk8
a4384ba815b9499a5ce349b4e33c1755278873fe2eac150a068823f526e6dbde  testkey.x509.pem
DIGESTS
    )
}

setup() {
    local file
    mkdir -p "$keys"
    for file in testkey.x509.pem testkey.pk8; do
        curl --fail --silent --show-error --retry 3 --max-time 60 \
            "https://raw.githubusercontent.com/aosp-mirror/platform_build/$revision/target/product/security/$file" \
            -o "$keys/$file"
    done
    check_key
    "$tools/apksigner" version
    "$tools/aapt" version
}

sign() {
    local input=$1 apk=$2 scheme
    test -s "$input"
    check_key
    # The Chromium packaging step already aligned the input. Preserve that
    # alignment while replacing its development signature with AOSP testkey.
    "$tools/apksigner" sign --key "$keys/testkey.pk8" --cert "$keys/testkey.x509.pem" \
        --v1-signing-enabled true --v2-signing-enabled true \
        --v3-signing-enabled true --v4-signing-enabled false \
        --out "$apk" "$input"
    "$tools/apksigner" verify --verbose --print-certs "$apk" | tee "$work/signer.txt"
    for scheme in 1 2 3; do
        grep -Eq "^Verified using v$scheme scheme .*: true$" "$work/signer.txt"
    done
    grep -Fxi "Signer #1 certificate SHA-256 digest: $fingerprint" "$work/signer.txt"
    "$tools/aapt" dump badging "$apk" > "$work/badging.txt"
    grep -F "package: name='com.kiwibrowser.reborn'" "$work/badging.txt"
    grep -Fx "sdkVersion:'23'" "$work/badging.txt"
    unzip -Z1 "$apk" > "$work/entries.txt"
    grep -Eq '^lib/arm64-v8a/[^/]+\.so$' "$work/entries.txt"
    stat -c 'Signed APK size in bytes: %s' "$apk"
}

case "${1:-}" in
    setup) setup ;;
    sign) sign "${2:?Input APK required}" "${3:?Output APK required}" ;;
    *) echo "Usage: $0 setup | sign INPUT OUTPUT" >&2; exit 2 ;;
esac

#!/bin/bash
# Signs Hoot.app and puts it in a disk image for a GitHub release. `make release` runs it after the build.
#
# Usage: scripts/package-release.sh path/to/Hoot.app path/to/Hoot.dmg   (from the repository's root)
#
# Nothing set               ad-hoc signed, so anyone can build Hoot from source
# SIGN_IDENTITY             a Developer ID Application certificate in your keychain (its name or SHA-1)
# SIGN_IDENTITY and all of  both also notarized by Apple, with the tickets stapled to them
#   NOTARY_KEY_PATH         the App Store Connect API key file (AuthKey_XXXX.p8)
#   NOTARY_KEY_ID           its key ID
#   NOTARY_ISSUER_ID        its issuer ID
set -euo pipefail

app=$1
dmg=$2
entitlements=Hoot/Hoot.entitlements
identity=${SIGN_IDENTITY:--}
key=${NOTARY_KEY_PATH:-}
key_id=${NOTARY_KEY_ID:-}
issuer=${NOTARY_ISSUER_ID:-}

fail() {
    echo "error: $*" >&2
    exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Sends a file to Apple and waits for the verdict.
notarize() {
    local name result status
    name=$(basename "$1")
    result="$work/result.json"
    local credentials=(--key "$key" --key-id "$key_id" --issuer "$issuer")
    echo "Notarizing $name: Apple usually takes a few minutes"
    xcrun notarytool submit "$1" "${credentials[@]}" --wait --timeout 30m --output-format json >"$result" ||
        { cat "$result" >&2; fail "couldn't notarize $name"; }
    # A rejected build isn't an error for notarytool, so read the status.
    status=$(plutil -extract status raw -o - "$result")
    if [ "$status" != "Accepted" ]; then
        xcrun notarytool log "$(plutil -extract id raw -o - "$result")" "${credentials[@]}" >&2 || true
        fail "Apple didn't accept $name: $status"
    fi
}

make_dmg() {
    python3 -m venv "$work/venv"
    "$work/venv/bin/pip" install --quiet --disable-pip-version-check --require-hashes --only-binary :all: \
        -r scripts/dmg/requirements.txt
    rm -f "$dmg"
    "$work/venv/bin/dmgbuild" -s scripts/dmg/settings.py -D app="$app" Hoot "$dmg" >/dev/null
}

# Half a setup must not quietly produce a build that isn't notarized.
notarize=no
if [ -n "$key$key_id$issuer" ]; then
    [ -n "$key" ] && [ -n "$key_id" ] && [ -n "$issuer" ] ||
        fail "set all of NOTARY_KEY_PATH, NOTARY_KEY_ID and NOTARY_ISSUER_ID, or none of them"
    [ -f "$key" ] || fail "NOTARY_KEY_PATH isn't a file"
    [ "$identity" != "-" ] || fail "notarizing needs SIGN_IDENTITY, a Developer ID Application certificate"
    notarize=yes
fi

if [ "$identity" = "-" ]; then
    codesign --force --options runtime --timestamp=none --sign - --entitlements "$entitlements" "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" --entitlements "$entitlements" "$app"
    details=$(codesign --display --verbose=2 "$app" 2>&1)
    grep -q "^Authority=Developer ID Application" <<<"$details" ||
        fail "SIGN_IDENTITY isn't a Developer ID Application certificate, so other Macs wouldn't open this build"
fi
codesign --verify --deep --strict "$app"

# The app gets its own ticket, so it opens without a connection once it's out of the disk image.
if [ "$notarize" = yes ]; then
    ditto -c -k --sequesterRsrc --keepParent "$app" "$work/Hoot.zip"
    notarize "$work/Hoot.zip"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
fi

make_dmg
if [ "$identity" != "-" ]; then
    codesign --force --timestamp --sign "$identity" "$dmg"
fi

if [ "$notarize" = yes ]; then
    notarize "$dmg"
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
    kind="signed and notarized"
elif [ "$identity" != "-" ]; then
    kind="signed but not notarized: macOS will still block it when it's downloaded"
else
    kind="ad-hoc signed"
fi

echo "$dmg: Hoot $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist"), $kind"

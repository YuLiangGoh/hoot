#!/bin/bash
# Signs Hoot.app and zips it for a GitHub release. `make release` runs it after the build.
#
# Usage: scripts/package-release.sh path/to/Hoot.app path/to/Hoot.zip
#
# Nothing set               ad-hoc signed, so anyone can build Hoot from source
# SIGN_IDENTITY             a Developer ID Application certificate in your keychain (its name or SHA-1)
# SIGN_IDENTITY and all of  also notarized by Apple, with the ticket stapled to the app
#   NOTARY_KEY_PATH         the App Store Connect API key file (AuthKey_XXXX.p8)
#   NOTARY_KEY_ID           its key ID
#   NOTARY_ISSUER_ID        its issuer ID
set -euo pipefail

app=$1
zip=$2
entitlements="$(dirname "$0")/../Hoot/Hoot.entitlements"
identity=${SIGN_IDENTITY:--}
key=${NOTARY_KEY_PATH:-}
key_id=${NOTARY_KEY_ID:-}
issuer=${NOTARY_ISSUER_ID:-}

fail() {
    echo "error: $*" >&2
    exit 1
}

zip_app() {
    rm -f "$zip"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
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
zip_app

if [ "$notarize" = yes ]; then
    credentials=(--key "$key" --key-id "$key_id" --issuer "$issuer")
    result=$(mktemp)
    trap 'rm -f "$result"' EXIT
    echo "Notarizing: Apple usually takes a few minutes"
    xcrun notarytool submit "$zip" "${credentials[@]}" --wait --timeout 30m --output-format json >"$result" ||
        { cat "$result" >&2; fail "couldn't notarize"; }
    # A rejected build isn't an error for notarytool, so read the status.
    status=$(plutil -extract status raw -o - "$result")
    if [ "$status" != "Accepted" ]; then
        xcrun notarytool log "$(plutil -extract id raw -o - "$result")" "${credentials[@]}" >&2 || true
        fail "Apple didn't accept the build: $status"
    fi
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
    zip_app # again, now with the ticket inside the app
    kind="signed and notarized"
elif [ "$identity" != "-" ]; then
    kind="signed but not notarized: macOS will still block it when it's downloaded"
else
    kind="ad-hoc signed"
fi

echo "$zip: Hoot $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist"), $kind"

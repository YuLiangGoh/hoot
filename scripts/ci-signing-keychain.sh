#!/bin/bash
# For the Release workflow: puts the signing certificate in a temporary keychain, and takes it away again.
#
# Usage: scripts/ci-signing-keychain.sh create|delete path/to/signing.keychain-db
#
# create reads DEVELOPER_ID_P12 (the exported certificate and its key, base64) and
# DEVELOPER_ID_P12_PASSWORD, and prints the certificate's SHA-1 for SIGN_IDENTITY.
set -euo pipefail

command=$1
keychain=$2

case "$command" in
create)
    password=$(openssl rand -hex 24)
    p12=$(mktemp)
    trap 'rm -f "$p12"' EXIT
    base64 --decode <<<"$DEVELOPER_ID_P12" >"$p12"
    {
        security create-keychain -p "$password" "$keychain"
        security set-keychain-settings -lut 7200 "$keychain"
        security unlock-keychain -p "$password" "$keychain"
        security import "$p12" -k "$keychain" -f pkcs12 -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
        # Without this, codesign waits for someone to click Allow.
        security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain"
        # codesign only looks in the search list. Keep what's there.
        existing=()
        while IFS= read -r line; do
            line=${line#*\"}
            existing+=("${line%\"*}")
        done < <(security list-keychains -d user)
        security list-keychains -d user -s "$keychain" ${existing[@]+"${existing[@]}"}
    } >/dev/null
    sha1=$(security find-identity -p codesigning "$keychain" |
        sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*/\1/p' | head -1)
    if [ -z "$sha1" ]; then
        echo "error: DEVELOPER_ID_P12 has no Developer ID Application certificate with its private key" >&2
        exit 1
    fi
    echo "$sha1"
    ;;
delete)
    # Also takes it out of the search list.
    if [ -f "$keychain" ]; then security delete-keychain "$keychain"; fi
    ;;
*)
    echo "usage: $0 create|delete keychain" >&2
    exit 2
    ;;
esac

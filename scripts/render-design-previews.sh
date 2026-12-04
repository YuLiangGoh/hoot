#!/bin/bash
# Renders the Claude Design component previews (doc/Hoot/components/*/preview.html) to PNGs with
# headless Chrome, so the SwiftUI gallery can be compared against them image to image.
#
# Usage: scripts/render-design-previews.sh [output-dir]   (default: build/design-previews)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DESIGN="$ROOT/doc/Hoot"
OUT="${1:-$ROOT/build/design-previews}"
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "Google Chrome is needed to render the previews" >&2; exit 1; }

mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

for preview in "$DESIGN"/components/*/preview.html; do
    name="$(basename "$(dirname "$preview")")"
    card="$(grep -o '@dsCard[^>]*' "$preview" || true)"
    width="$(sed -nE 's/.*width=([0-9]+).*/\1/p' <<<"$card")"
    height="$(sed -nE 's/.*height=([0-9]+).*/\1/p' <<<"$card")"
    page="$WORK/$name.html"
    {
        echo '<!DOCTYPE html><html><head><meta charset="utf-8">'
        echo "<style>$(cat "$DESIGN/tokens.css")</style>"
        echo "<style>$(cat "$DESIGN/components/bundle.css") body{margin:0;padding:16px;background:#fff}</style>"
        echo "<script>$(cat "$DESIGN/components/bundle.js")</script>"
        echo '</head><body>'
        cat "$preview"
        echo '</body></html>'
    } >"$page"
    "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
        --window-size="${width:-840},${height:-600}" --screenshot="$OUT/$name.png" "file://$page" >/dev/null 2>&1
    echo "$OUT/$name.png"
done

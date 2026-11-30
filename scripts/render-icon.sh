#!/bin/zsh
# Re-render the app icon after changing Bylta/Views/Logo.swift.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
swiftc -parse-as-library -o "$tmp/render" Bylta/Views/Logo.swift scripts/render-icon.swift
"$tmp/render" Bylta/Assets.xcassets/AppIcon.appiconset/AppIcon.png
# App Store icons must be opaque: round-trip through JPEG to drop the alpha channel.
f=Bylta/Assets.xcassets/AppIcon.appiconset/AppIcon.png
sips -s format jpeg -s formatOptions 100 "$f" --out "$tmp/i.jpg" >/dev/null
sips -s format png "$tmp/i.jpg" --out "$f" >/dev/null

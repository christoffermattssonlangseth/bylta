#!/bin/zsh
# Build Bylta and install it on a paired iPhone over Wi-Fi.
# Needs: Xcode → Settings → Accounts signed in to the Apple ID of TEAM.
# Usage: scripts/install-device.sh [device-udid] [team-id]
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE=${1:-00008150-001E0480267A401C}
TEAM=${2:-7R6QL53THM}
DD=build/device
xcodebuild -project Bylta.xcodeproj -scheme Bylta -configuration Debug \
  -destination "id=$DEVICE" -derivedDataPath "$DD" -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="se.bylta.app.$TEAM" build
xcrun devicectl device install app --device "$DEVICE" "$DD/Build/Products/Debug-iphoneos/Bylta.app"
xcrun devicectl device process launch --device "$DEVICE" "se.bylta.app.$TEAM" || true

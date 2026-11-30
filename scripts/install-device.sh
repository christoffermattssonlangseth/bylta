#!/bin/zsh
# Build Bylta (app + widgets) and install it on a paired iPhone over Wi-Fi.
# Needs: Xcode → Settings → Apple Accounts signed in to team 7R6QL53THM.
# Usage: scripts/install-device.sh [device-udid]
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE=${1:-00008150-001E0480267A401C}
DD=build/device
xcodebuild -project Bylta.xcodeproj -scheme Bylta -configuration Debug \
  -destination "id=$DEVICE" -derivedDataPath "$DD" -allowProvisioningUpdates build
xcrun devicectl device install app --device "$DEVICE" "$DD/Build/Products/Debug-iphoneos/Bylta.app"
xcrun devicectl device process launch --device "$DEVICE" se.bylta.app.7R6QL53THM || true

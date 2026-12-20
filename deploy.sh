#!/usr/bin/env bash
# Nahraje zvukar na iPhone SE (iOS 15) kabelem přes ios-deploy (Xcode 27 iOS 15 nespáruje, viz userchat-lite).
# Použití: ios/deploy.sh [UDID]   (bez UDID vezme Owner SE)
set -euo pipefail
cd "$(dirname "$0")"
UDID="${1:-YOUR_DEVICE_UDID}"
D="$(mktemp -d)"
trap 'rm -rf "$D"' EXIT
command -v xcodegen >/dev/null && xcodegen generate -q
xcodebuild -project Zvukar.xcodeproj -scheme Zvukar -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$D" -allowProvisioningUpdates build -quiet
ios-deploy -b "$D/Build/Products/Release-iphoneos/Zvukar.app" -i "$UDID"

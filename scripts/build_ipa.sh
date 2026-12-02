#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> 1. Checking prerequisites..."
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Error: xcodebuild not found. Please run this script on macOS with Xcode installed."
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Installing xcodegen via Homebrew..."
  brew install xcodegen
fi

echo "==> 2. Generating AppIcon & Xcode project..."
python3 scripts/generate_assets.py
xcodegen generate

mkdir -p dist

echo "==> 3. Building JP2ViLiveSub (Full: ReplayKit Broadcast + PiP)..."
xcodebuild build \
  -project JP2ViLiveSub.xcodeproj \
  -scheme JP2ViLiveSub \
  -sdk iphoneos \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath build/FullDerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""

rm -rf build/PayloadFull
mkdir -p build/PayloadFull/Payload
FULL_APP="build/FullDerivedData/Build/Products/Release-iphoneos/JP2ViLiveSub.app"
if [ ! -d "$FULL_APP/PlugIns/JP2ViBroadcastExtension.appex" ]; then
  echo "Error: Embedded Broadcast Extension missing at $FULL_APP/PlugIns/JP2ViBroadcastExtension.appex"
  exit 1
fi
cp -R "$FULL_APP" build/PayloadFull/Payload/
(cd build/PayloadFull && zip -qry ../../dist/JP2ViLiveSub.ipa Payload)
cp dist/JP2ViLiveSub.ipa dist/JP2ViLiveSub.tipa

echo "==> 4. Building JP2ViLiveSubLite (1 App ID for Free Sideload)..."
xcodebuild build \
  -project JP2ViLiveSub.xcodeproj \
  -scheme JP2ViLiveSubLite \
  -sdk iphoneos \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath build/LiteDerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""

rm -rf build/PayloadLite
mkdir -p build/PayloadLite/Payload
LITE_APP="build/LiteDerivedData/Build/Products/Release-iphoneos/JP2ViLiveSubLite.app"
cp -R "$LITE_APP" build/PayloadLite/Payload/
(cd build/PayloadLite && zip -qry ../../dist/JP2ViLiveSub-Lite.ipa Payload)

echo "==> Done! Generated files in dist/:"
ls -lh dist/

#!/bin/bash
# Builds an unsigned IPA. Sign it yourself afterwards (Sideloadly, AltStore, ESign, codesign, ...).
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build/ipa
xcodebuild build -quiet -project PhotoOptimizer.xcodeproj -scheme PhotoOptimizer -configuration Release \
  -sdk iphoneos -destination "generic/platform=iOS" -derivedDataPath build/ipa \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
mkdir -p build/ipa/Payload
cp -R build/ipa/Build/Products/Release-iphoneos/PhotoOptimizer.app build/ipa/Payload/
(cd build/ipa && zip -qry ../PhotoOptimizer-unsigned.ipa Payload)
ls -l build/PhotoOptimizer-unsigned.ipa

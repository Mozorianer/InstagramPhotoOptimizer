#!/bin/bash
# Builds the Mac app for Apple silicon and Intel as a DMG. It is signed locally only ("ad hoc"), not notarized by Apple.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build/mac build/PhotoOptimizer-Mac.dmg
xcodebuild build -quiet -project PhotoOptimizer.xcodeproj -scheme PhotoOptimizerMac -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath build/mac
mkdir build/mac/dmg
cp -R "build/mac/Build/Products/Release/Photo Optimizer.app" build/mac/dmg/
ln -s /Applications build/mac/dmg/Applications
codesign --verify --deep --strict "build/mac/dmg/Photo Optimizer.app"
lipo -archs "build/mac/dmg/Photo Optimizer.app/Contents/MacOS/Photo Optimizer"
# hdiutil sometimes reports "Resource busy" for a moment.
for try in 1 2 3; do
  hdiutil create -quiet -volname "Photo Optimizer" -srcfolder build/mac/dmg -format UDZO -ov build/PhotoOptimizer-Mac.dmg && break
  [ "$try" = 3 ] && exit 1
  sleep 5
done
ls -l build/PhotoOptimizer-Mac.dmg

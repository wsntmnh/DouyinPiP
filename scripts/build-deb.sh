#!/bin/bash
# 编译 DouyinPiP.dylib 并打包 rootless .deb（GitHub Actions macOS runner 上跑）
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep '^Version:' control | awk '{print $2}')
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
STAGE=build/stage
DYLIB_DIR="$STAGE/var/jb/Library/MobileSubstrate/DynamicLibraries"
rm -rf build
mkdir -p "$DYLIB_DIR"

echo "==> 编译 dylib (arm64 + arm64e, iOS 14+)"
xcrun clang -arch arm64 -arch arm64e \
  -isysroot "$SDK" \
  -miphoneos-version-min=14.0 \
  -fobjc-arc \
  -dynamiclib \
  -install_name @rpath/DouyinPiP.dylib \
  -framework UIKit -framework AVFoundation -framework AVKit -framework Foundation \
  -framework CoreGraphics -framework QuartzCore -framework CoreMedia \
  -o "$DYLIB_DIR/DouyinPiP.dylib" \
  Tweak.m

echo "==> ad-hoc 签名"
codesign -f -s - "$DYLIB_DIR/DouyinPiP.dylib"

cp layout/var/jb/Library/MobileSubstrate/DynamicLibraries/DouyinPiP.plist "$DYLIB_DIR/"

echo "==> 打包 .deb"
python3 scripts/package_deb.py "$VERSION"
ls -la build/*.deb

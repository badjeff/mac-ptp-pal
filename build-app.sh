#!/bin/bash
#
# Copyright (c) 2026 badjeff
# SPDX-License-Identifier: MIT
#
# Builds mac-ptp-pal.app without opening Xcode.
#
# `swift build` produces a Mach-O with an embedded Info.plist; this script
# wraps it in a real .app with its icon, an on-disk Info.plist that
# LaunchServices can read, and an ad-hoc signature.
#
# Usage:
#   ./build-app.sh             release, universal (x86_64 + arm64)
#   ./build-app.sh debug       debug, host arch only
#   ./build-app.sh --quick     debug, host arch only, icon reused
#

set -euo pipefail

cd "$(dirname "$0")"

APP="build/mac-ptp-pal.app"
SOURCES="Sources/macPtpPal"
VERSION="0.1.0"
CACHED_ICON="build/AppIcon.icns"

CONFIG="release"
QUICK=0

while [ $# -gt 0 ]; do
  case "$1" in
    debug|release) CONFIG="$1" ;;
    --quick|-q) QUICK=1; CONFIG="debug" ;;
    -h|--help)
      sed -n '12,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "error: unknown argument '$1'"; exit 2 ;;
  esac
  shift
done

if [ "$CONFIG" = "debug" ]; then
  ARCHES=( "$(uname -m)" )
else
  ARCHES=(x86_64 arm64)
fi

echo "==> Building ($CONFIG, ${ARCHES[*]})"
SLICES=()
for ARCH in "${ARCHES[@]}"; do
  SCRATCH=".build/$CONFIG/$ARCH"
  echo "    [$ARCH]"
  swift build -c "$CONFIG" --product mac-ptp-pal --arch "$ARCH" \
    --scratch-path "$SCRATCH" -Xswiftc -warnings-as-errors 2>&1 | sed 's/^/    /'
  SLICE="$(swift build -c "$CONFIG" --show-bin-path --arch "$ARCH" \
    --scratch-path "$SCRATCH")/mac-ptp-pal"
  [ -x "$SLICE" ] || { echo "error: no $ARCH binary at $SLICE"; exit 1; }
  SLICES+=("$SLICE")
done

EXECUTABLE="$APP/Contents/MacOS/mac-ptp-pal"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [ "${#SLICES[@]}" -eq 1 ]; then
  cp "${SLICES[0]}" "$EXECUTABLE"
else
  lipo -create "${SLICES[@]}" -output "$EXECUTABLE"
fi
chmod 755 "$EXECUTABLE"
cp "$SOURCES/Info.plist" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" \
  "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [ "$QUICK" = 1 ] && [ -f "$CACHED_ICON" ] \
   && [ "$CACHED_ICON" -nt Tools/make-icon.swift ]; then
  echo "==> Reusing cached icon"
  cp "$CACHED_ICON" "$APP/Contents/Resources/AppIcon.icns"
else
  echo "==> Rendering icon"
  swift Tools/make-icon.swift build >/dev/null
  iconutil -c icns build/macPtpPal.iconset -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf build/macPtpPal.iconset
  mkdir -p build
  cp "$APP/Contents/Resources/AppIcon.icns" "$CACHED_ICON"
fi

echo "==> Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP" 2>&1 | sed 's/^/    /'

echo "==> Verifying"
echo "    archs: $(lipo -archs "$EXECUTABLE")"
codesign --verify --verbose=1 "$APP" 2>&1 | sed 's/^/    /'

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
echo
if [ "$CONFIG" = "debug" ] || [ "$QUICK" = 1 ]; then
  echo "Built $APP  (v$VERSION, debug, host arch only — not for shipping)"
else
  echo "Built $APP  (v$VERSION)"
fi

#!/bin/zsh
# Builds SpotRoute 0.15.
#   SPOTROUTE_EDITION=full (default): open core + the closed Pro module (Pro/), the official build.
#   SPOTROUTE_EDITION=core: open core only; builds without the Pro/ folder (it may be absent).
# Output: build/v015/SpotRoute.app (full) or build/v015-core/SpotRoute.app (core).
# Bundle id: ru.spotroute.app (full; takes the settings of earlier versions), ru.spotroute.app.core (core,
# own settings, so it can run tests side by side). Override with SPOTROUTE_BUNDLE_ID / SPOTROUTE_OUT.
# Never touches /Applications.
set -euo pipefail

ROOT="${0:A:h:h}"
EDITION="${SPOTROUTE_EDITION:-full}"
VERSION="0.15.0"
BUILD_NUMBER="41"
if [[ "$EDITION" == "core" ]]; then
  OUT="${SPOTROUTE_OUT:-$ROOT/build/v015-core}"; BUNDLE_ID="${SPOTROUTE_BUNDLE_ID:-ru.spotroute.app.core}"
else
  OUT="${SPOTROUTE_OUT:-$ROOT/build/v015}"; BUNDLE_ID="${SPOTROUTE_BUNDLE_ID:-ru.spotroute.app}"
  [[ -d "$ROOT/Pro" ]] || { echo "Pro/ is missing: use SPOTROUTE_EDITION=core" >&2; exit 2; }
fi
APP_NAME="${SPOTROUTE_APP_NAME:-SpotRoute}"
APP="$OUT/$APP_NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
IDENTITY="${SPOTROUTE_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  if /usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/grep -Fq '"SpotRoute Local Code Signing"'; then
    IDENTITY="SpotRoute Local Code Signing"
  else
    IDENTITY="-"
  fi
fi
ARCHS=(${=SPOTROUTE_ARCHS:-arm64 x86_64})
ARCH_FLAGS=()
for a in $ARCHS; do ARCH_FLAGS+=(-arch "$a"); done
MIN_OS=14.2

ENGINE=("$ROOT"/Sources/*.m)
SOURCES=("${ENGINE[@]}" "$ROOT"/App/*.m)
INCLUDES=(-I "$ROOT/Sources" -I "$ROOT/App")
LINK_EXTRA=()
DEFINES=()

/bin/rm -rf "$APP"
/bin/mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
WORK="$OUT/obj"
/bin/rm -rf "$WORK"; /bin/mkdir -p "$WORK"

if [[ "$EDITION" == "full" ]]; then
  DEFINES+=(-DSPOTROUTE_FULL=1)
  if [[ "${SPOTROUTE_RELEASE:-0}" == "1" ]]; then DEFINES+=(-DSPOTROUTE_RELEASE=1); fi
  # Swift part of the closed module (license check with CryptoKit): one object per arch, then one fat object.
  SWIFT_DEFS=()
  [[ "${SPOTROUTE_RELEASE:-0}" == "1" ]] || SWIFT_DEFS+=(-D SPOTROUTE_DEV_KEYS)
  SLICES=()
  for a in $ARCHS; do
    xcrun swiftc -parse-as-library -O -module-name SpotRoutePro -target "$a-apple-macos$MIN_OS" -sdk "$SDK" \
      $SWIFT_DEFS -emit-objc-header -emit-objc-header-path "$WORK/SpotRoutePro-Swift.h" \
      -c "$ROOT"/Pro/*.swift -o "$WORK/pro-swift-$a.o"
    SLICES+=("$WORK/pro-swift-$a.o")
  done
  /usr/bin/lipo -create $SLICES -output "$WORK/pro-swift.o"
  TOOLCHAIN_SWIFT="$(dirname "$(xcrun --find swiftc)")/../lib/swift/macosx"
  SOURCES+=("$ROOT"/Pro/*.m "$WORK/pro-swift.o")
  INCLUDES+=(-I "$ROOT/Pro" -I "$WORK")
  LINK_EXTRA+=(-L "$SDK/usr/lib/swift" -L "$TOOLCHAIN_SWIFT" -Xlinker -rpath -Xlinker /usr/lib/swift)
fi

xcrun clang -fobjc-arc -fblocks -O2 $ARCH_FLAGS -Wall -Wextra -Wno-unused-parameter -Wno-gnu-folding-constant \
  -mmacosx-version-min=$MIN_OS -isysroot "$SDK" $DEFINES $INCLUDES \
  -framework Cocoa -framework Accelerate -framework CoreAudio -framework AudioToolbox \
  -framework AVFoundation -framework QuartzCore -framework CoreText -framework ApplicationServices -framework OSLog \
  -framework IOKit -framework CoreImage \
  $LINK_EXTRA "${SOURCES[@]}" \
  -o "$APP/Contents/MacOS/SpotRoute"

if [[ "$EDITION" == "full" ]]; then
  # Tabs bridge: the native messaging host browsers start for the SpotRoute extension (Pro).
  /bin/mkdir -p "$APP/Contents/Helpers"
  xcrun clang -fobjc-arc -O2 $ARCH_FLAGS -Wall -Wextra -mmacosx-version-min=$MIN_OS -isysroot "$SDK" \
    -framework Foundation "$ROOT/Pro/Helper/SRTabsHost.m" -o "$APP/Contents/Helpers/spotroute-tabs-host"
  /bin/cp -R "$ROOT/Pro/Extension" "$APP/Contents/Resources/Extension"
fi

PLIST="$APP/Contents/Info.plist"
/bin/cp "$ROOT/Resources/Info.plist" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$PLIST"
/usr/libexec/PlistBuddy -c "Delete :CFBundleDisplayName" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $APP_NAME" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleDevelopmentRegion en" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :NSAudioCaptureUsageDescription SpotRoute captures the sound of the apps you route, to send it to the output you pick and to draw the analyzer. Sound is never recorded or sent anywhere." "$PLIST"
/usr/libexec/PlistBuddy -c "Set :NSAppleEventsUsageDescription SpotRoute reads and sets only the volume of players that publish it, so the app slider and the SpotRoute slider stay one control." "$PLIST"
# spotroute://activate?key=… opens the app and activates a thank-you key.
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0 dict" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLName string $BUNDLE_ID.activate" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes array" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string spotroute" "$PLIST"
/bin/cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
/bin/cp "$ROOT/Resources/StatusIconTemplate.png" "$ROOT/Resources/StatusIconTemplate@2x.png" "$APP/Contents/Resources/"
/bin/cp "$ROOT/Resources/Fonts/"* "$APP/Contents/Resources/Fonts/"
/usr/bin/plutil -lint "$PLIST" >/dev/null
/bin/rm -rf "$WORK"
# Hardened runtime on both binaries: no code injection (DYLD_*), no unsigned libraries, no debugger
# attach; so no other program can ride on SpotRoute's audio capture permission.
if [[ -f "$APP/Contents/Helpers/spotroute-tabs-host" ]]; then
  /usr/bin/codesign --force --options runtime --sign "$IDENTITY" "$APP/Contents/Helpers/spotroute-tabs-host"
fi
/usr/bin/codesign --force --options runtime --entitlements "$ROOT/Resources/SpotRoute.entitlements" --sign "$IDENTITY" "$APP"
echo "$APP"

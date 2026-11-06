#!/bin/bash
#
# Build KwikBattery WITHOUT Xcode — only needs Apple's Command Line Tools:
#     xcode-select --install
#
# Usage:
#     bash build.sh             build to ./build/KwikBattery.app and launch it
#     bash build.sh --install   build, copy to ~/Applications and launch it
#     bash build.sh --watch     keep running; rebuild + relaunch whenever the code changes
#     bash build.sh --release   universal (Apple silicon + Intel) build, zipped in ./release/
#     bash build.sh --test      run the power, charge-policy and insights tests (no app is built)
#     bash install-helper.sh    (with sudo) install the charge-control helper from source
#
# Optional, for --release with an Apple Developer account:
#     SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#     NOTARY_PROFILE="profile-name"     # created with: xcrun notarytool store-credentials
#
# Every build's output is saved to last-build.log next to this script.
#
set -euo pipefail
cd "$(dirname "$0")"
SCRIPT_DIR="$(pwd)"
LOG="$SCRIPT_DIR/last-build.log"
MODE="${1:-}"

APP_NAME="KwikBattery"
BUNDLE_ID="com.kwikbattery.KwikBattery"
VERSION="1.12.1"
BUILD_NUMBER="1"
MIN_MACOS="14.0"

SRC="KwikBattery"

# ---------------------------------------------------------------------------
# Watch mode: poll the sources every 2 s; once they've stopped changing for a
# moment (so half-copied updates don't trigger a build), rebuild and relaunch.
# ---------------------------------------------------------------------------
if [[ "$MODE" == "--watch" ]]; then
  fingerprint() {
    cat "$SRC"/*.swift "$SRC"/Info.plist "$SRC"/*.entitlements 2>/dev/null | shasum | cut -d' ' -f1
  }
  echo "👀 Watching $APP_NAME for changes. Leave this window open (Ctrl+C to stop)."
  built=""
  while true; do
    current="$(fingerprint)"
    if [[ "$current" != "$built" ]]; then
      sleep 3
      if [[ "$(fingerprint)" != "$current" ]]; then
        continue   # still changing — wait for it to settle
      fi
      echo ""
      echo "🔨 $(date '+%H:%M:%S') Change detected — building…"
      if bash "$SCRIPT_DIR/build.sh" --install; then
        echo "✅ $(date '+%H:%M:%S') Build succeeded, $APP_NAME relaunched."
      else
        echo "❌ $(date '+%H:%M:%S') Build failed — details in last-build.log. Waiting for the next change…"
      fi
      built="$current"
    fi
    sleep 2
  done
fi

# Save all output of this build to last-build.log (and still show it).
exec > >(tee "$LOG") 2>&1
echo "Build started $(date)"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Install the Command Line Tools first:"
  echo "    xcode-select --install"
  exit 1
fi

SDK="$(xcrun --show-sdk-path --sdk macosx)"

# --- SwiftUI's macro plugin --------------------------------------------------
# macOS 27 turned SwiftUI's @State, @AppStorage and friends into Swift macros,
# which a plugin binary expands at build time. Two things make that awkward here:
#
#   1. The plugin ships only with Xcode. The Command Line Tools carry
#      libSwiftMacros and libObservationMacros, but not libSwiftUIMacros.
#   2. Even with Xcode installed, it lives under the *platform* directory
#      (Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins), not in
#      the toolchain next to swiftc. Xcode passes that path itself when it drives
#      a build; bare swiftc doesn't, so we pass it with -plugin-path below.
#
# Without it the build fails with a few hundred lines of "external macro
# implementation type ... could not be found", which points at the wrong thing
# entirely, so check up front and say what's actually wrong.
PLATFORM_PLUGINS="$(xcrun --show-sdk-platform-path --sdk macosx 2>/dev/null || true)/Developer/usr/lib/swift/host/plugins"
TOOLCHAIN_PLUGINS="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins"

PLUGIN_ARGS=()
if [[ -d "$PLATFORM_PLUGINS" ]]; then
  PLUGIN_ARGS+=(-plugin-path "$PLATFORM_PLUGINS")
fi

SDK_MAJOR="$(xcrun --show-sdk-version 2>/dev/null | cut -d. -f1)"
if [[ "$SDK_MAJOR" =~ ^[0-9]+$ ]] && (( SDK_MAJOR >= 27 )) \
   && [[ ! -f "$PLATFORM_PLUGINS/libSwiftUIMacros.dylib" \
      && ! -f "$TOOLCHAIN_PLUGINS/libSwiftUIMacros.dylib" ]]; then
  echo "SwiftUI's macro plugin (libSwiftUIMacros.dylib) wasn't found in either:"
  echo "    $PLATFORM_PLUGINS"
  echo "    $TOOLCHAIN_PLUGINS"
  echo ""
  echo "On the macOS $SDK_MAJOR SDK, SwiftUI's @State is a Swift macro and only"
  echo "Xcode ships the plugin that expands it. The Command Line Tools are not"
  echo "enough on their own."
  echo ""
  echo "Install Xcode, open it once, then point the toolchain at it:"
  echo "    sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

# --test: build and run the power-calculation tests. No Xcode test target is
# needed: BatteryInfo.swift only imports Foundation, so it compiles on its own
# alongside Tests/PowerTests.swift into a small program that exits non-zero if
# any check fails.
if [[ "$MODE" == "--test" ]]; then
  TEST_OUT="${TMPDIR:-/tmp}/kwikbattery-tests"
  rm -rf "$TEST_OUT"
  mkdir -p "$TEST_OUT"
  echo "==> Compiling power tests"
  xcrun swiftc \
    -parse-as-library \
    -swift-version 5 \
    -target "$(uname -m)-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    "$SRC/BatteryInfo.swift" Tests/PowerTests.swift \
    -o "$TEST_OUT/power-tests"
  echo "==> Compiling charge-policy tests"
  xcrun swiftc \
    -parse-as-library \
    -swift-version 5 \
    -target "$(uname -m)-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    "$SRC/ChargePolicy.swift" "$SRC/LowPowerPolicy.swift" Tests/ChargePolicyTests.swift \
    -o "$TEST_OUT/policy-tests"
  echo "==> Compiling insights tests"
  xcrun swiftc \
    -parse-as-library \
    -swift-version 5 \
    -target "$(uname -m)-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    "$SRC/BatteryInfo.swift" "$SRC/BatteryInsights.swift" "$SRC/EnergyLedger.swift" \
    "$SRC/UsageInsights.swift" "$SRC/ChargePolicy.swift" "$SRC/LowPowerPolicy.swift" \
    "$SRC/HealthForecast.swift" "$SRC/LimitPayoff.swift" "$SRC/AppEnergyAlerts.swift" \
    Tests/InsightsTests.swift Tests/UsageInsightsTests.swift Tests/FeatureTests.swift \
    -o "$TEST_OUT/insights-tests"
  echo "==> Compiling Isle link tests"
  xcrun swiftc \
    -parse-as-library \
    -swift-version 5 \
    -target "$(uname -m)-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    "$SRC/IslandLink.swift" Tests/IslandLinkTests.swift \
    -o "$TEST_OUT/island-link-tests"
  echo "==> Running"
  TEST_STATUS=0
  "$TEST_OUT/power-tests" || TEST_STATUS=1
  "$TEST_OUT/policy-tests" || TEST_STATUS=1
  "$TEST_OUT/insights-tests" || TEST_STATUS=1
  "$TEST_OUT/island-link-tests" || TEST_STATUS=1
  exit $TEST_STATUS
fi

# Build in a temp folder: iCloud-synced folders like Documents attach
# Finder metadata that makes codesign fail ("resource fork ... detritus").
OUT="${TMPDIR:-/tmp}/kwikbattery-build"
APP="$OUT/$APP_NAME.app"

echo "==> Cleaning"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

compile() {  # $1 = arch, $2 = output path
  # -parse-as-library: the app uses @main instead of a main.swift file.
  xcrun swiftc \
    -O \
    -parse-as-library \
    -swift-version 5 \
    -target "$1-apple-macos$MIN_MACOS" \
    -sdk "$SDK" \
    -module-name "$APP_NAME" \
    ${PLUGIN_ARGS[@]+"${PLUGIN_ARGS[@]}"} \
    "$SRC"/*.swift \
    -o "$2"
}

if [[ "$MODE" == "--release" ]]; then
  echo "==> Compiling Swift (universal: arm64 + x86_64, macOS $MIN_MACOS+)"
  compile arm64 "$OUT/$APP_NAME-arm64"
  compile x86_64 "$OUT/$APP_NAME-x86_64"
  lipo -create "$OUT/$APP_NAME-arm64" "$OUT/$APP_NAME-x86_64" -output "$APP/Contents/MacOS/$APP_NAME"
else
  ARCH="$(uname -m)"
  echo "==> Compiling Swift ($ARCH, macOS $MIN_MACOS+)"
  compile "$ARCH" "$APP/Contents/MacOS/$APP_NAME"
fi

echo "==> Compiling charge-control helper (optional)"
# The helper is an optional extra. If it fails to compile, the app is still built
# without it, and Settings → Charge control simply won't offer to install it.
helper_arch() {  # $1 = arch, $2 = output
  xcrun swiftc -O -swift-version 5 -target "$1-apple-macos$MIN_MACOS" -sdk "$SDK" \
    Helper/main.swift "$SRC/ChargePolicy.swift" "$SRC/LowPowerPolicy.swift" -o "$2"
}
HELPER_OK=1
if [[ "$MODE" == "--release" ]]; then
  { helper_arch arm64 "$OUT/kwikbatteryd-arm64" && helper_arch x86_64 "$OUT/kwikbatteryd-x86_64" \
    && lipo -create "$OUT/kwikbatteryd-arm64" "$OUT/kwikbatteryd-x86_64" -output "$APP/Contents/Resources/kwikbatteryd"; } || HELPER_OK=0
else
  helper_arch "$(uname -m)" "$APP/Contents/Resources/kwikbatteryd" || HELPER_OK=0
fi
if [[ "$HELPER_OK" == "1" ]]; then
  codesign --force --sign - "$APP/Contents/Resources/kwikbatteryd"
  cp install-helper.sh uninstall-helper.sh "$APP/Contents/Resources/"
else
  echo "⚠️  The charge-control helper didn't compile; building KwikBattery without it."
  rm -f "$APP/Contents/Resources/kwikbatteryd"
fi

echo "==> Writing Info.plist"
# The Xcode Info.plist uses $(BUILD_SETTING) placeholders; fill them in here.
sed \
  -e "s/\$(DEVELOPMENT_LANGUAGE)/en/g" \
  -e "s/\$(EXECUTABLE_NAME)/$APP_NAME/g" \
  -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/g" \
  -e "s/\$(PRODUCT_NAME)/$APP_NAME/g" \
  -e "s/\$(PRODUCT_BUNDLE_PACKAGE_TYPE)/APPL/g" \
  -e "s/\$(MARKETING_VERSION)/$VERSION/g" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/$BUILD_NUMBER/g" \
  -e "s/\$(MACOSX_DEPLOYMENT_TARGET)/$MIN_MACOS/g" \
  "$SRC/Info.plist" > "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Building app icon"
# Xcode's asset compiler isn't available without Xcode, so convert the
# icon PNGs into an .icns file with the built-in iconutil tool instead.
ICONSET="$OUT/AppIcon.iconset"
mkdir -p "$ICONSET"
cp "$SRC/Assets.xcassets/AppIcon.appiconset/"icon_*.png "$ICONSET/"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

xattr -cr "$APP"
if [[ "$MODE" == "--release" && -n "${SIGN_IDENTITY:-}" ]]; then
  echo "==> Signing with $SIGN_IDENTITY (hardened runtime)"
  codesign --force --options runtime --timestamp \
    --entitlements "$SRC/$APP_NAME.entitlements" \
    --sign "$SIGN_IDENTITY" "$APP"
else
  echo "==> Signing (ad-hoc, runs on this Mac)"
  codesign --force --sign - \
    --entitlements "$SRC/$APP_NAME.entitlements" \
    "$APP"
fi
codesign --verify "$APP"

if [[ "$MODE" == "--release" ]]; then
  mkdir -p release
  ZIP="release/$APP_NAME-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

  if [[ -n "${SIGN_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    echo "==> Notarizing (this can take a few minutes)"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
    ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
  fi

  echo ""
  echo "✅ Release ready: $SCRIPT_DIR/$ZIP"
  echo "   Upload it to a GitHub release (see README)."
  exit 0
fi

echo "==> Live sensor (SMC) check"
"$APP/Contents/MacOS/$APP_NAME" --smc-diag 2>&1 | head -60 || true

if [[ "$MODE" == "--install" ]]; then
  echo "==> Installing to ~/Applications"
  mkdir -p "$HOME/Applications"
  pkill -x "$APP_NAME" 2>/dev/null || true
  rm -rf "$HOME/Applications/$APP_NAME.app"
  ditto --norsrc --noextattr "$APP" "$HOME/Applications/$APP_NAME.app"
  APP="$HOME/Applications/$APP_NAME.app"
else
  # Keep a copy next to the project for convenience.
  rm -rf build
  mkdir -p build
  ditto --norsrc --noextattr "$APP" "build/$APP_NAME.app"
  APP="build/$APP_NAME.app"
fi

echo "==> Launching $APP"
pkill -x "$APP_NAME" 2>/dev/null || true
open "$APP"
echo "Done. Look for the battery icon in your menu bar."

#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD_ROOT="$ROOT/.build"
APP="${APP_BUNDLE_PATH:-$ROOT/build/mxlt-utils.app}"
CONFIGURATION="${CONFIGURATION:-release}"
SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"

case "$CONFIGURATION" in
  debug|release) ;;
  *) echo "CONFIGURATION must be debug or release." >&2; exit 1 ;;
esac

mkdir -p "$BUILD_ROOT/cache" "$BUILD_ROOT/config" "$BUILD_ROOT/security" "$BUILD_ROOT/ModuleCache" "$ROOT/build"
export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/ModuleCache"
export MACOSX_DEPLOYMENT_TARGET=14.0

GUARD="$ROOT/scripts/bundle-guard.py"
DEST="$APP"
CHECK=("$DEST" MxltUtils com.mxlted.mxlt-utils "$SIGN_IDENTITY")
EXPECTED="$("$GUARD" inspect "${CHECK[@]}")"
WORK="$(mktemp -d "$(dirname "$DEST")/.bundle.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
umask 022
APP="$WORK/$(basename "$DEST")"
SWIFT_FLAGS=(--package-path "$ROOT" --scratch-path "$BUILD_ROOT/swiftpm" --cache-path "$BUILD_ROOT/cache" --config-path "$BUILD_ROOT/config" --security-path "$BUILD_ROOT/security" --disable-sandbox --configuration "$CONFIGURATION")
# Swift Build can pass the deployment target as the linked SDK version,
# which puts native controls in compatibility mode even on a current Mac.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
if (( ${SDK_VERSION%%.*} >= 26 )); then
  SWIFT_FLAGS+=(--sdk "$(xcrun --sdk macosx --show-sdk-path)"
                -Xlinker -platform_version -Xlinker macos
                -Xlinker "$MACOSX_DEPLOYMENT_TARGET" -Xlinker "$SDK_VERSION")
fi
swift build "${SWIFT_FLAGS[@]}" --product MxltUtils
BIN_DIR="$(swift build "${SWIFT_FLAGS[@]}" --show-bin-path)"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "${BIN_DIR}/MxltUtils" "$APP/Contents/MacOS/MxltUtils"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/docs/PROVENANCE.md" "$APP/Contents/Resources/PROVENANCE.md"
printf 'APPL????' > "$APP/Contents/PkgInfo"

chmod 755 "$APP/Contents/MacOS/MxltUtils"
"$GUARD" modes - "$APP" MxltUtils
SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY" --options runtime --entitlements "$ROOT/Resources/MxltUtils.entitlements")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  SIGN_FLAGS+=(--timestamp)
fi
codesign "${SIGN_FLAGS[@]}" "$APP"
"$GUARD" publish "${CHECK[@]}" "$EXPECTED" "$APP"
APP="$DEST"
echo "Built $APP"
echo "Signing identity: $SIGN_IDENTITY (a dash means local ad hoc signing)"

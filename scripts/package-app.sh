#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="OnlyUsage"
BUNDLE_ID="dev.onlyusage.app"
VERSION="0.4.0"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
INSTALL_TO_APPS=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_TO_APPS=true ;;
    *) echo "Unknown argument: $arg"; exit 1 ;;
  esac
done

echo "==> Building ${APP_NAME} (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$BUILD_DIR/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: release binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

iconutil -c icns "$ROOT_DIR/Sources/OnlyUsageApp/Resources/AppIcon.iconset" \
  -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/LICENSE"
cp -R "$ROOT_DIR/LICENSES" "$APP_BUNDLE/Contents/Resources/"

# Bundle SwiftPM resource bundle so Bundle.module resolves icons inside .app
RES_BUNDLE="$BUILD_DIR/${APP_NAME}_OnlyUsageApp.bundle"
if [[ -d "$RES_BUNDLE" ]]; then
  cp -R "$RES_BUNDLE" "$APP_BUNDLE/Contents/Resources/"
  # The installed app reads the compiled ICNS, not the SwiftPM development tiles.
  rm -rf "$APP_BUNDLE/Contents/Resources/$(basename "$RES_BUNDLE")/Contents/Resources/Resources/AppIcon.iconset"
fi
# Also mirror Icons directly under Contents/Resources/Icons for Bundle.main fallback
if [[ -d "$ROOT_DIR/Sources/OnlyUsageApp/Resources/Icons" ]]; then
  cp -R "$ROOT_DIR/Sources/OnlyUsageApp/Resources/Icons" "$APP_BUNDLE/Contents/Resources/Icons"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Only Usage</string>
    <key>CFBundleDisplayName</key>
    <string>Only Usage</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Built: ${APP_BUNDLE}"

if [[ "$INSTALL_TO_APPS" == "true" ]]; then
  echo "==> Installing to /Applications/${APP_NAME}.app..."
  codesign --verify --deep --strict "$APP_BUNDLE"
  swift - <<'SWIFT'
import AppKit
for id in ["dev.magpieusage.app", "dev.usageinmenu.app", "dev.onlyusage.app"] {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
        guard app.terminate() else { exit(1) }
        let limit = Date().addingTimeInterval(15)
        while !app.isTerminated && Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard app.isTerminated else { exit(1) }
    }
}
SWIFT
  target="/Applications/${APP_NAME}.app"
  stage=$(mktemp -d /Applications/.usage-install.XXXXXX)
  trap 'rm -rf "$stage"' EXIT
  ditto "$APP_BUNDLE" "$stage/${APP_NAME}.app"
  codesign --verify --deep --strict "$stage/${APP_NAME}.app"
  if [[ -d "$target" ]]; then mv "$target" "$stage/previous.app"; fi
  if ! mv "$stage/${APP_NAME}.app" "$target"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
    exit 1
  fi
  register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
  "$register" -f "$target"
  mkdir -p "$HOME/.local/bin"
  install -m 700 "$BUILD_DIR/only-usage-import" "$HOME/.local/bin/only-usage-import"

  # Retire only verified predecessors, after the replacement has been registered.
  for legacy in UsageInMenu MagpieUsage; do
    old="/Applications/$legacy.app"
    identifier=$(printf '%s' "$legacy" | tr '[:upper:]' '[:lower:]')
    if [[ -d "$old" && ! -L "$old" ]] && [[ $(plutil -extract CFBundleIdentifier raw "$old/Contents/Info.plist") == "dev.$identifier.app" ]]; then
      "$register" -u "$old" || true
      rm -rf "$old"
    fi
  done
  for legacy in usage-in-menu-import magpie-usage-import; do
    old="$HOME/.local/bin/$legacy"
    if [[ -f "$old" && ! -L "$old" ]] && codesign -dv "$old" 2>&1 | grep -Fxq "Identifier=$legacy"; then
      rm -f "$old"
    fi
  done
  echo "==> Installed: /Applications/${APP_NAME}.app"
fi

#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root/bridge"
if [[ ! -f macos/Runner/Info.plist ]]; then
  flutter create --platforms=macos --project-name mudra_bridge --org com.mudra.web .
fi
python3 "$root/installer/prepare_macos.py"
flutter pub get
revision="${GITHUB_SHA:-$(git rev-parse HEAD)}"
flutter build macos --release --dart-define=BRIDGE_REVISION="$revision"
app="$root/bridge/build/macos/Build/Products/Release/Mudra Bridge.app"
[[ -d "$app" ]] || { echo "Expected Mudra Bridge.app not found"; exit 1; }
plist="$app/Contents/Info.plist"
execname="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")"
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/$execname"
lipo -verify_arch arm64 x86_64 "$app/Contents/Frameworks/FlutterMacOS.framework/FlutterMacOS"
lipo -verify_arch arm64 x86_64 "$app/Contents/Frameworks/App.framework/App"
/usr/libexec/PlistBuddy -c 'Print :NSBluetoothAlwaysUsageDescription' "$plist"
codesign --verify --deep --strict "$app"
echo "Built universal macOS application: $app"

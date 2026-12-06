#!/usr/bin/env bash
# Sign the bridge inside-out and notarize both the app and distribution DMG.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app="$root/bridge/build/macos/Build/Products/Release/Mudra Bridge.app"
[[ -d "$app" ]] || { echo "Run make bridge-macos first."; exit 1; }
identity="${MUDRA_CODESIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identities="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/{print $2}')"
  count="$(printf '%s\n' "$identities" | grep -c '[0-9A-F]' || true)"
  if [[ "$count" != 1 ]]; then
    echo "Expected one Developer ID Application identity in Keychain. Set MUDRA_CODESIGN_IDENTITY to its SHA-1 if multiple are installed."
    exit 1
  fi
  identity="$identities"
fi
security find-identity -v -p codesigning | grep -F "$identity" | grep -Fq 'Developer ID Application:' || { echo "A valid Developer ID Application identity is required, not an Apple Distribution/TestFlight certificate."; exit 1; }
profile="${MUDRA_NOTARY_PROFILE:-mudra-notary}"
notary_args=(--keychain-profile "$profile")
sign_args=(--force --sign "$identity" --timestamp)
if [[ -n "${MUDRA_NOTARY_KEYCHAIN:-}" ]]; then
  notary_args+=(--keychain "$MUDRA_NOTARY_KEYCHAIN")
  sign_args+=(--keychain "$MUDRA_NOTARY_KEYCHAIN")
fi
# Sign nested code before its containing bundles. Do not use --deep to sign.
while IFS= read -r -d '' item; do
  codesign "${sign_args[@]}" --options runtime "$item"
done < <(find "$app/Contents" -depth \( -type f \( -name '*.dylib' -o -name '*.so' \) -o -type d \( -name '*.framework' -o -name '*.xpc' -o -name '*.app' \) \) -print0)
codesign "${sign_args[@]}" --options runtime --entitlements "$root/bridge/macos/Runner/Release.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

stage="$(mktemp -d)"
mount="$(mktemp -d)"
mounted=0
cleanup(){
  if [[ "$mounted" == 1 ]]; then hdiutil detach "$mount" -quiet || hdiutil detach "$mount" -force -quiet || true; fi
  rm -rf "$stage"
  rmdir "$mount" || true
}
trap cleanup EXIT
notarize(){
  local artifact="$1" result="$stage/notary.json" id status rc=0
  xcrun notarytool submit "$artifact" "${notary_args[@]}" --wait --output-format json > "$result" || rc=$?
  id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$result" 2>/dev/null || true)"
  status="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$result" 2>/dev/null || true)"
  if [[ "$rc" != 0 || "$status" != "Accepted" ]]; then
    echo "Notarization did not succeed: ${status:-unknown} (exit $rc)"
    if [[ -n "$id" ]]; then xcrun notarytool log "$id" "${notary_args[@]}" || true; fi
    exit 1
  fi
}
ditto -c -k --keepParent "$app" "$stage/app.zip"
notarize "$stage/app.zip"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
mkdir -p "$stage/dmg" "$root/dist"
ditto "$app" "$stage/dmg/Mudra Bridge.app"
ln -s /Applications "$stage/dmg/Applications"
dmg="$root/dist/MudraBridge-macOS.dmg"
hdiutil create -ov -volname "Mudra Bridge" -srcfolder "$stage/dmg" -format UDZO "$dmg"
codesign "${sign_args[@]}" "$dmg"
notarize "$dmg"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mount"
mounted=1
[[ -L "$mount/Applications" ]]
codesign --verify --deep --strict "$mount/Mudra Bridge.app"
xcrun stapler validate "$mount/Mudra Bridge.app"
hdiutil detach "$mount"
mounted=0
shasum -a 256 "$dmg"

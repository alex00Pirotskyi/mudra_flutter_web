#!/usr/bin/env bash
set -euo pipefail
platform="$1"
revision="${GITHUB_SHA:?missing GITHUB_SHA}"
[[ "$revision" =~ ^[a-f0-9]{40}$ ]] || exit 1
case "$platform" in
  windows|windows-signed) source=dist/MudraBridgeSetup.exe; name="MudraBridgeSetup-${revision:0:12}.exe";;
  windows-test-signed) source=dist/MudraBridgeSetup.exe; name="MudraBridgeSetup-test-signed-${revision:0:12}.exe";;
  macos) source=dist/MudraBridge-macOS.dmg; name="MudraBridge-macOS-${revision:0:12}.dmg";;
  *) exit 1;;
esac
test -s "$source"
tag="bridge-$platform-$revision"
mkdir -p publish
cp "$source" "publish/$name"
(cd publish && sha256sum "$name" > "$name.sha256")
if gh release view "$tag" --json isDraft,assets > publish/existing.json 2>/dev/null; then
  if jq -e --arg n "$name" '.isDraft == false and ([.assets[].name] | index($n) != null) and ([.assets[].name] | index($n+".sha256") != null)' publish/existing.json >/dev/null; then
    echo "Revision already published; refusing to replace existing assets."
    exit 0
  fi
  echo "Incomplete release $tag; inspect before retrying." >&2
  exit 1
fi
notes="Build ${revision:0:12}; source commit $revision. Installation checks do not establish absence of malware."
if [[ "$platform" == windows ]]; then notes="$notes Unsigned proof-of-concept installer."; fi
if [[ "$platform" == macos ]]; then notes="$notes Developer ID signed and notarized."; fi
if [[ "$platform" == windows-signed ]]; then notes="$notes Authenticode signed and timestamped."; fi
if [[ "$platform" == windows-test-signed ]]; then notes="$notes Self-signed test certificate; not a publicly trusted publisher. SmartScreen warnings can still occur."; fi
gh release create "$tag" "publish/$name" "publish/$name.sha256" --target "$revision" --prerelease --title "Mudra Bridge $platform ${revision:0:12}" --notes "$notes"

#!/bin/bash
# Собирает Holix Desktop.app и диск Holix Desktop.dmg.
# На диске приложение и ссылка «Программы»: перетащите иконку, как принято на Mac.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
derived="${DERIVED_DATA:-/tmp/HolixDesktopRelease}"
dist="$root/dist"
app_name="Holix Desktop.app"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

xcodebuild \
  -project "$root/HolixDesktop.xcodeproj" \
  -scheme "HolixDialogue macOS" \
  -configuration Release \
  -derivedDataPath "$derived" \
  build

built="$derived/Build/Products/Release/$app_name"
if [[ ! -d "$built" ]]; then
  echo "Не найден $built" >&2
  exit 1
fi

mkdir -p "$dist"
ditto "$built" "$stage/$app_name"
ln -s /Applications "$stage/Applications"

dmg="$dist/Holix Desktop.dmg"
rm -f "$dmg"
hdiutil create \
  -volname "Holix Desktop" \
  -srcfolder "$stage" \
  -ov \
  -format UDZO \
  "$dmg"
echo "Готово: $dmg"

#!/bin/bash
set -euo pipefail

mac_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$mac_dir/../.." && pwd)"
output="${1:-$repo_dir/build/macos}"
configuration="${CONFIGURATION:-debug}"
scratch="${SWIFT_BUILD_PATH:-$repo_dir/build/macos-swift}"
app="$output/Leafhour.app"

build_args=(--package-path "$mac_dir" --scratch-path "$scratch" -c "$configuration")
if [[ "${LEAFHOUR_DISABLE_SWIFTPM_SANDBOX:-0}" == "1" ]]; then
  build_args+=(--disable-sandbox)
fi
swift build "${build_args[@]}" >&2
bin="$(swift build "${build_args[@]}" --show-bin-path)"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/LeafhourMac" "$app/Contents/MacOS/LeafhourMac"
install -m 644 "$mac_dir/Info.plist" "$app/Contents/Info.plist"
plutil -replace CFBundleExecutable -string LeafhourMac "$app/Contents/Info.plist"
if [[ "$configuration" == "debug" ]]; then
  plutil -replace LeafhourSourceCheckout -string "$repo_dir" "$app/Contents/Info.plist"
else
  plutil -remove LeafhourSourceCheckout "$app/Contents/Info.plist"
fi
install -m 644 "$mac_dir/Resources/ArgmaxThirdPartyLicense.txt" "$app/Contents/Resources/ArgmaxThirdPartyLicense.txt"
for localization in "$mac_dir"/Resources/*.lproj; do
  localized_resources="$app/Contents/Resources/${localization##*/}"
  mkdir -p "$localized_resources"
  install -m 644 "$localization"/*.strings "$localized_resources/"
done
install -m 644 "$repo_dir/app/auth-assets/google.png" "$repo_dir/app/auth-assets/apple.svg" \
  "$repo_dir/app/brand-assets/leafhour-mark.svg" "$app/Contents/Resources/"
for asset in reading-window; do
  install -m 644 "$repo_dir/app/brand-assets/$asset.webp" "$app/Contents/Resources/$asset.webp"
done
atmosphere_source="$repo_dir/app/assets/atmospheres"
atmosphere_resources="$app/Contents/Resources/atmospheres"
mkdir -p "$atmosphere_resources"
install -m 644 "$atmosphere_source"/*.{jpg,mp3} "$atmosphere_source/NOTICE.md" "$atmosphere_source/manifest.json" "$atmosphere_resources/"
for book in alice meditations walden; do
  install -m 644 "$repo_dir/catalog/$book.txt" "$app/Contents/Resources/$book.txt"
  install -m 644 "$repo_dir/app/book-covers/$book-320.webp" "$app/Contents/Resources/$book-320.webp"
done
node "$mac_dir/prepare-classics.mjs" "$app/Contents/Resources"
icon_png="$repo_dir/apps/ios/Leafhour/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
icon_work="$(mktemp -d)"
trap 'rm -rf "$icon_work"' EXIT
for size in 16 32 64 128 256 512; do
  sips -z "$size" "$size" "$icon_png" --out "$icon_work/$size.png" >/dev/null
done
install -m 644 "$icon_png" "$icon_work/1024.png"
swift "$mac_dir/MakeIcon.swift" "$icon_work" "$app/Contents/Resources/Leafhour.icns"
codesign --force --sign - "$app" >&2
printf '%s\n' "$app"

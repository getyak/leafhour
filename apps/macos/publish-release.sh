#!/bin/bash
set -euo pipefail
umask 077

usage() {
  printf 'Usage: %s <notarized Leafhour.dmg> [release notes file]\n' "$0" >&2
  exit 2
}
[[ $# -ge 1 && $# -le 2 && -f "$1" ]] || usage
input="$1"
notes="${2:-}"
[[ -z "$notes" || -f "$notes" ]] || usage

repo_root=$(cd "$(dirname "$0")/../.." && pwd)
repo=getyak/leafhour
team=6RG2F8YY59
release_host=${LEAFHOUR_RELEASE_HOST:-smile-vps-public}
[[ "$release_host" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage
work=$(mktemp -d "${TMPDIR:-/tmp}/leafhour-macos-publish.XXXXXX")
mount="$work/mount"
attached=false
cleanup() {
  if [[ "$attached" == true ]]; then
    hdiutil detach "$mount" >/dev/null || return
  fi
  rm -r -- "$work"
}
trap cleanup EXIT
mkdir "$mount"
dmg="$work/Leafhour.dmg"
ditto "$input" "$dmg"

verify_team() {
  codesign -d --verbose=4 "$1" 2>&1 | awk -v expected="TeamIdentifier=$team" '
    $0==expected { found=1 } END { exit !found }'
}

codesign --verify --strict "$dmg"
verify_team "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature -vv "$dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg" >/dev/null
attached=true
app="$mount/Leafhour.app"
info="$app/Contents/Info.plist"
codesign --verify --strict --deep "$app"
verify_team "$app"
xcrun stapler validate "$app"
spctl --assess --type execute -vv "$app"

test "$(plutil -extract CFBundleIdentifier raw "$info")" = org.leafhour.macos
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
tree=$(plutil -extract LeafhourSourceTree raw "$info")
commit=$(sed -n 's/^Build commit: //p' "$mount/SOURCE.txt")
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ &&
   "$build" =~ ^[1-9][0-9]{0,8}$ &&
   "$commit" =~ ^[a-f0-9]{40}$ && "$tree" =~ ^[a-f0-9]{40}$ ]]
git -C "$repo_root" fetch origin main
git -C "$repo_root" merge-base --is-ancestor "$commit" origin/main
test "$(git -C "$repo_root" rev-parse "$commit^{tree}")" = "$tree"
grep -Fx "Source tree: $tree" "$mount/SOURCE.txt" >/dev/null
git -C "$repo_root" show "$commit:LICENSE" | cmp - "$mount/LICENSE.txt"
hdiutil detach "$mount" >/dev/null
attached=false

tag="macos-v$version"
digest=$(shasum -a 256 "$dmg" | cut -d' ' -f1)
checksum="$work/Leafhour.dmg.sha256"
printf '%s  Leafhour.dmg\n' "$digest" > "$checksum"
checksum_digest=$(shasum -a 256 "$checksum" | cut -d' ' -f1)
record="$work/channel.json"
jq -n --arg version "$version" --argjson build "$build" --arg sha "$digest" --arg source "$commit" \
  '{version:$version, build:$build, sha256:$sha, sourceCommit:$source}' > "$record"

release_info() {
  gh release view "$tag" --repo "$repo" --json tagName,isDraft,isPrerelease,targetCommitish,assets
}

if ! release_info > "$work/release.json" 2> "$work/github-error"; then
  if ! grep -Fxi 'release not found' "$work/github-error" >/dev/null; then
    cat "$work/github-error" >&2
    exit 1
  fi
  if [[ -z "$notes" ]]; then
    notes="$work/release-notes.md"
    printf 'Leafhour %s, build %s. Signed and notarized for macOS.\n\n[Corresponding source](https://github.com/getyak/leafhour/tree/%s)\n' \
      "$version" "$build" "$commit" > "$notes"
  fi
  gh release create "$tag" --repo "$repo" --target "$commit" --draft --prerelease \
    --title "Leafhour for macOS $version" --notes-file "$notes"
fi

verify_release_identity() {
  jq -e --arg tag "$tag" --arg source "$commit" \
    '.tagName==$tag and .targetCommitish==$source and .isPrerelease' "$work/release.json" >/dev/null
}
verify_assets() {
  jq -e --arg dmg "sha256:$digest" --arg checksum "sha256:$checksum_digest" '
    any(.assets[]; .name=="Leafhour.dmg" and .digest==$dmg and .state=="uploaded") and
    any(.assets[]; .name=="Leafhour.dmg.sha256" and .digest==$checksum and .state=="uploaded")
  ' "$work/release.json" >/dev/null
}

release_info > "$work/release.json"
verify_release_identity
if jq -e '.isDraft' "$work/release.json" >/dev/null; then
  for asset in "$dmg" "$checksum"; do
    if jq -e --arg name "${asset##*/}" 'all(.assets[]; .name!=$name)' "$work/release.json" >/dev/null; then
      gh release upload "$tag" "$asset" --repo "$repo"
    fi
  done
  release_info > "$work/release.json"
  verify_release_identity
  verify_assets
  gh release edit "$tag" --repo "$repo" --draft=false
fi
release_info > "$work/release.json"
verify_release_identity
verify_assets
jq -e '.isDraft==false' "$work/release.json" >/dev/null
tagged=$(git -C "$repo_root" ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1)
test "$tagged" = "$commit"

mkdir "$work/public"
for name in Leafhour.dmg Leafhour.dmg.sha256; do
  curl -fsSL --retry 3 --connect-timeout 10 --max-time 180 \
    "https://github.com/$repo/releases/download/$tag/$name" -o "$work/public/$name"
done
cmp "$checksum" "$work/public/Leafhour.dmg.sha256"
(cd "$work/public" && shasum -a 256 -c Leafhour.dmg.sha256)

# Existing SSH access publishes only the small channel record, under its own
# lock. The hosted reader opens this file on each request.
ssh -o BatchMode=yes -o ConnectTimeout=8 "$release_host" \
  'sudo -n -u leafhour flock -w 30 /var/lib/leafhour/data/macos-release.lock /opt/leafhour/runtime/node-v22.23.3-linux-x64/bin/node /opt/leafhour/current/tools/macos-release-channel.mjs promote /var/lib/leafhour/data' \
  < "$record"
node "$repo_root/tools/macos-release-channel.mjs" verify < "$record"

#!/usr/bin/env bash
# Turns the dev build's IPA into the release app without building the same code again (CI, on a merge to main): the
# release bundle ids, name, URL scheme, icon and version go into the Info.plists, then it's ad-hoc signed again.
#   scripts/release_from_dev.sh <dev.ipa> <out.ipa> <app id> <name> <scheme> <icon> <version> <build> <entitlements>
# Fails (so CI builds from source instead) when the dev build doesn't carry the release icon.
set -euo pipefail
dev=$1 out=$(cd "$(dirname "$2")" && pwd)/$(basename "$2") id=$3 name=$4 scheme=$5 icon=$6 version=$7 build=$8 ent=$9
work=$(mktemp -d)
unzip -q "$dev" -d "$work"
app="$work/Payload/Productium.app"
plist="$app/Info.plist"

# Built with every app icon (ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS), so the release one is an alternate.
plutil -extract "CFBundleIcons.CFBundleAlternateIcons.$icon" xml1 -o /dev/null "$plist"
files=$(plutil -extract "CFBundleIcons.CFBundleAlternateIcons.$icon.CFBundleIconFiles" json -o - "$plist" 2>/dev/null \
  || echo "[\"${icon}60x60\"]")
plutil -replace CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName -string "$icon" "$plist"
plutil -replace CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconFiles -json "$files" "$plist"
plutil -remove "CFBundleIcons.CFBundleAlternateIcons.$icon" "$plist"

identity() {
  plutil -replace CFBundleDisplayName -string "$name" "$1"
  plutil -replace ProductiumURLScheme -string "$scheme" "$1"
  plutil -replace CFBundleShortVersionString -string "$version" "$1"
  plutil -replace CFBundleVersion -string "$build" "$1"
}
plutil -replace CFBundleIdentifier -string "$id" "$plist"
identity "$plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLName -string "$scheme" "$plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes.0 -string "$scheme" "$plist"
for x in "$app"/PlugIns/*.appex; do
  plutil -replace CFBundleIdentifier -string "$id.$(plutil -extract CFBundleIdentifier raw "$x/Info.plist" | awk -F. '{print $NF}')" "$x/Info.plist"
  identity "$x/Info.plist"
  codesign -f -s - "$x"
done
codesign -f -s - --entitlements "$ent" "$app"
plutil -p "$plist" | grep -E '"(CFBundleIdentifier|CFBundleDisplayName|ProductiumURLScheme|CFBundleShortVersionString|CFBundleVersion)"'

rm -f "$out"
(cd "$work" && zip -qry "$out" Payload)

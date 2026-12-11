#!/usr/bin/env bash
# Ad-hoc signs a built app and its extensions, so the re-signer keeps the app's entitlements (HealthKit).
#   scripts/adhoc_sign.sh <Productium.app> <entitlements plist>
set -euo pipefail
app=$1 ent=$2
for x in "$app"/PlugIns/*.appex; do codesign -f -s - "$x"; done
codesign -f -s - --entitlements "$ent" "$app"

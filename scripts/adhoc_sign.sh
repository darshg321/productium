#!/usr/bin/env bash
# Ad-hoc signs a built app and its extensions, so the re-signer keeps their entitlements (HealthKit, the App Group).
#   scripts/adhoc_sign.sh <Productium.app> <app entitlements> [<widget entitlements>, default widget.ent beside the app's]
set -euo pipefail
app=$1 ent=$2 wext=${3:-$(dirname "$2")/widget.ent}
for x in "$app"/PlugIns/*.appex; do
  if [ -f "$wext" ]; then codesign -f -s - --entitlements "$wext" "$x"; else codesign -f -s - "$x"; fi
done
codesign -f -s - --entitlements "$ent" "$app"

#!/usr/bin/env bash
# What the app is built from (the trees of App, Shared, Packages, Widgets and project.yml): a dev build with the same key
# can be released from main without building again (.github/workflows/ios.yml).
set -euo pipefail
cd "$(dirname "$0")/.."
git ls-tree -r HEAD -- App Shared Packages Widgets project.yml | awk '$4 !~ /^Packages\/[^\/]+\/Tests\//' | shasum -a 256 | cut -c1-16

#!/usr/bin/env bash
# The gate every change passes: package tests on the Mac, then a tvOS simulator build.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --quiet
(cd Packages/ZenKit && swift test 2>&1 | { grep -E "Test run|✘|error:" || true; })
xcodebuild -project ZenMedia.xcodeproj -scheme ZenMedia \
  -destination 'generic/platform=tvOS Simulator' -derivedDataPath build/DerivedData \
  build -quiet 2>&1 | { grep -Ev "^(note:|$)|IDESchemeActionsInvocationRecord" || true; } | tail -n 20
echo "check: ok"

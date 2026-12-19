#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d "${TMPDIR:-/tmp}/DockDodgeTests.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
xcrun clang -fsyntax-only -Wall -Werror -fobjc-arc -mmacosx-version-min=13.0 DockDodge.m Sources/*.m
xcrun clang -O2 -Wall -Werror -fobjc-arc -ISources -framework Cocoa -framework ApplicationServices \
    -include Tests/Fixtures.h Tests/Tests.m Sources/{DDMonitor,DDGesture,DDMotion,DDPreferences,DDTitleBar,DDWindowTracker}.m \
    -o "$stage/tests"
"$stage/tests"

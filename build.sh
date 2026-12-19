#!/bin/zsh
# Build and package a Universal 2 app with the macOS Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw Info.plist)
name="DockDodge-${version}-macOS-universal.zip"
output="${1:-dist}"
mkdir -p "$output"
stage=$(mktemp -d "${TMPDIR:-/tmp}/DockDodge.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/DockDodge.app"
bin="$app/Contents/MacOS/DockDodge"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$stage/DockDodge.iconset"
# Render once on the build host. The app only needs the small menu template.
xcrun clang -Os -Wall -Werror -fobjc-arc -framework Cocoa Tools/DrawIcon.m -o "$stage/draw-icon"
"$stage/draw-icon" "$stage/DockDodge.iconset" "$resources"
iconutil -c icns "$stage/DockDodge.iconset" -o "$resources/DockDodge.icns"
cp -X Info.plist "$app/Contents/"
xcrun clang -Os -Wall -fvisibility=hidden -Wl,-dead_strip -fobjc-arc -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
  -framework Cocoa -framework ApplicationServices -framework ServiceManagement \
  DockDodge.m Sources/*.m -o "$bin"
for arch in arm64 x86_64; do
  lipo -archs "$bin" | tr " " "\n" | grep -qx "$arch"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict --all-architectures "$app"
(cd "$stage" && /usr/bin/zip -q -X -r "$name" DockDodge.app)
mv "$stage/$name" "$output/$name"
(cd "$output" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")

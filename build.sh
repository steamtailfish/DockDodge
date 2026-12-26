#!/bin/zsh
# Build a signed Universal 2 bundle without replacing a published archive.
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v cargo >/dev/null; then export PATH="$HOME/.cargo/bin:$PATH"; fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
crate_version=$(cargo metadata --locked --format-version 1 --no-deps | plutil -extract packages.0.version raw -)
if [[ "$crate_version" != "$version" ]]; then
    echo "Version mismatch between Cargo.toml ($crate_version) and Info.plist ($version)" >&2
    exit 1
fi
name="DockDodge-${version}-macOS-universal.zip"
output="${1:-target/packages}"
mkdir -p "$output"
stage=$(mktemp -d "${TMPDIR:-/tmp}/DockDodge.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/DockDodge.app"
bin="$app/Contents/MacOS/DockDodge"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$stage/DockDodge.iconset"

export MACOSX_DEPLOYMENT_TARGET=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
cargo build --locked --release --bin DockDodge \
    --target aarch64-apple-darwin --target x86_64-apple-darwin
lipo -create "$CARGO_TARGET_DIR"/{aarch64,x86_64}-apple-darwin/release/DockDodge -output "$bin"
for arch in arm64 x86_64; do lipo -archs "$bin" | tr " " "\n" | grep -qx "$arch"; done

cargo run --locked --bin draw-icon --features artwork -- "$stage/DockDodge.iconset" "$resources"
iconutil -c icns "$stage/DockDodge.iconset" -o "$resources/DockDodge.icns"
cp -X Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --deep --strict --all-architectures "$app"
(cd "$stage" && /usr/bin/zip -q -X -r "$name" DockDodge.app)
mv "$stage/$name" "$output/$name"
(cd "$output" && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")

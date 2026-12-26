#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
if ! command -v cargo >/dev/null; then export PATH="$HOME/.cargo/bin:$PATH"; fi
cargo test --locked --bin DockDodge
if [[ "$(uname -s)" == Darwin ]]; then
    cargo check --locked --features artwork --bin draw-icon
fi

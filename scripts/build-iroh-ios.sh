#!/usr/bin/env bash
# Cross-compile iroh tunnel static library for iOS (aarch64-apple-ios).
#
# Why static .a: iOS forbids fork+exec of bundled executables and embedded
# dynamic frameworks. libiroh_serve.a is linked into Runner.app, and Dart calls
# iroh_serve_start via DynamicLibrary.process() (same C ABI as HarmonyOS).
#
# Requires: cargo/rustup with aarch64-apple-ios target, macOS + Xcode SDK.
# Output: app/ios/Runner/libiroh_serve.a (gitignored).
# Usage:
#   bash scripts/build-iroh-ios.sh
#   SKIP_COPY=1 bash scripts/build-iroh-ios.sh   # compile and verify symbols only
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
crate_dir="${IROH_CRATE_DIR:-$repo_root/../dsh-remote-bridge/iroh-serve}"
target_triple="aarch64-apple-ios"
dest="$repo_root/app/ios/Runner/libiroh_serve.a"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ -d "$crate_dir" ]] || fail "iroh crate not found: $crate_dir (override with IROH_CRATE_DIR)"
[[ -f "$crate_dir/Cargo.toml" ]] || fail "no Cargo.toml in $crate_dir"

if ! command -v cargo >/dev/null 2>&1; then
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi
command -v cargo >/dev/null 2>&1 || fail "cargo not found; install Rust from https://rustup.rs"
command -v rustup >/dev/null 2>&1 || fail "rustup not found"
rustup target list --installed | grep -qx "$target_triple" ||
  fail "missing Rust target $target_triple; run: rustup target add $target_triple"

[[ "$(uname -s)" == "Darwin" ]] || fail "iOS build requires macOS + Xcode (current: $(uname -s))"

echo "==> Building $target_triple static library"
(cd "$crate_dir" && cargo rustc --release --lib --target "$target_triple" --crate-type staticlib)

built="$crate_dir/target/$target_triple/release/libiroh_serve.a"
[[ -f "$built" ]] || fail "build did not produce $built"

nm_bin="${NM:-/usr/bin/nm}"
if [[ -n "${NM:-}" && -x "$nm_bin" ]]; then
  if ! "$nm_bin" -g "$built" 2>/dev/null | grep -q 'iroh_serve_start'; then
    echo "WARNING: iroh_serve_start not found by $nm_bin; will verify at Xcode link stage" >&2
  fi
fi

if [[ "${SKIP_COPY:-0}" == "1" ]]; then
  echo "OK: compiled (not copied): $built"
  exit 0
fi

cp -f "$built" "$dest"
echo "OK: copied $dest ($(du -h "$dest" | cut -f1))"
echo "Next: cd app && flutter build ios --release --no-codesign"

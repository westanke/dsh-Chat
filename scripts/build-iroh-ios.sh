#!/usr/bin/env bash
# 交叉编译 iroh 隧道原生库给 **iOS**（aarch64-apple-ios，静态库）。
#
# 为什么是静态库：iOS 不允许 App 自带动态库（Embedded Frameworks）且沙箱不允许
# fork+exec 可执行文件；把 `libiroh_serve.a` 静态链接进 Runner.app，Dart 侧用
# `DynamicLibrary.process()` 调 `iroh_serve_start` 即可进程内起隧道，与鸿蒙同一套 C ABI。
#
# 依赖（缺一明确报错）：
#   1. cargo / rustup + `rustup target add aarch64-apple-ios`
#   2. Xcode / iOS SDK（只有 macOS 有；本机 Linux 编不了）
#
# 产物：`app/ios/Runner/libiroh_serve.a`（不入库，CI 的 iOS job 在构建前跑本脚本）。
# 用法：
#   bash scripts/build-iroh-ios.sh
#   SKIP_COPY=1 bash scripts/build-iroh-ios.sh   # 只编不拷，核对符号
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
crate_dir="${IROH_CRATE_DIR:-$repo_root/../dsh-remote-bridge/iroh-serve}"
target_triple="aarch64-apple-ios"
dest="$repo_root/app/ios/Runner/libiroh_serve.a"

fail() {
  echo "✗ $*" >&2
  exit 1
}

[[ -d "$crate_dir" ]] || fail "找不到 iroh crate 目录：$crate_dir（可用 IROH_CRATE_DIR 覆盖）"
[[ -f "$crate_dir/Cargo.toml" ]] || fail "$crate_dir 里没有 Cargo.toml"

if ! command -v cargo >/dev/null 2>&1; then
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi
command -v cargo >/dev/null 2>&1 || fail "没有 cargo。先装 Rust：https://rustup.rs"
command -v rustup >/dev/null 2>&1 || fail "没有 rustup"
rustup target list --installed | grep -qx "$target_triple" ||
  fail "缺 Rust target $target_triple。先跑：rustup target add $target_triple"

[[ "$(uname -s)" == "Darwin" ]] || fail "iOS 交叉编译需要 macOS + Xcode（本机 $(uname -s) 不支持）"

echo "→ 编译 $target_triple（静态库）"
(cd "$crate_dir" && cargo build --release --target "$target_triple" --lib)

built="$crate_dir/target/$target_triple/release/libiroh_serve.a"
[[ -f "$built" ]] || fail "编译没产出 $built"

nm_bin="${NM:-/usr/bin/nm}"
if [[ -x "$nm_bin" ]]; then
  "$nm_bin" -g "$built" 2>/dev/null | grep -q '_iroh_serve_start$' ||
    fail "$built 里没有导出 _iroh_serve_start（检查 iroh-serve/src/ffi_bridge.rs 的 cfg）"
fi

if [[ "${SKIP_COPY:-0}" == "1" ]]; then
  echo "✓ 已编译（未拷贝）：$built"
  exit 0
fi

cp -f "$built" "$dest"
echo "✓ 已拷贝：$dest（$(du -h "$dest" | cut -f1)）"
echo "  下一步：cd app && flutter build ios --release --no-codesign"

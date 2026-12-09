#!/usr/bin/env bash
# 交叉编译 iroh 隧道原生库给 **鸿蒙**（OpenHarmony / aarch64）。
#
# 为什么要有这个脚本：鸿蒙沙箱不允许 fork+exec 自带可执行文件，端侧只能进程内
# `.so`（`dart:ffi` 直调 C ABI）。产物 7 MB 出头，**不入库**（.gitignore 已拉黑）：
# 新 clone、CI 打 HAP 之前必须先跑一次本脚本，否则 `DynamicLibrary.open` 失败、
# 设置页 iroh 开关打开也只回落地址表。
#
# 与 `scripts/build-iroh-android.sh` 的关系：同一个 Rust crate（姊妹仓
# `dsh-remote-bridge/iroh-serve`），只是换 target 与链接器；Android 那份产物叫
# `libiroh_bridge.so`（JNI 入口），鸿蒙这份同名但入口是纯 C ABI（`ffi_bridge.rs`）。
#
# 依赖（缺一会**明确报错**，而不是静默出坏包）：
#   1. cargo / rustup（`source ~/.cargo/env`）
#   2. `rustup target add aarch64-unknown-linux-ohos`
#   3. OHOS NDK：`$DSH_TOOLS/ohos-sdk/sdk/default/openharmony/native`（= `source tools/env.sh` 之后的 `DEVECO_SDK_HOME` 同级目录）
#
# 用法：
#   bash scripts/build-iroh-ohos.sh            # 编到 app/ohos/entry/libs/arm64-v8a/
#   SKIP_COPY=1 bash scripts/build-iroh-ohos.sh  # 只编不拷（看符号、量体积）
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
crate_dir="${IROH_CRATE_DIR:-$repo_root/../dsh-remote-bridge/iroh-serve}"
# 允许用环境变量覆盖 OHOS NDK 根（换机器 / CI 时用）
ohos_native="${OHOS_NDK_NATIVE:-/media/wangke/OFFICE/workspace/tools/ohos-sdk/sdk/default/openharmony/native}"

target_triple="aarch64-unknown-linux-ohos"
lib_name="libiroh_bridge.so"
# 鸿蒙工程的 native 库目录（`entry/libs/<abi>/`，装机后落在 bundle 的 libs/arm64）
dest_dir="$repo_root/app/ohos/entry/libs/arm64-v8a"

fail() {
  echo "✗ $*" >&2
  exit 1
}

[[ -d "$crate_dir" ]] || fail "找不到 iroh crate 目录：$crate_dir（可用 IROH_CRATE_DIR 覆盖）"
[[ -f "$crate_dir/Cargo.toml" ]] || fail "$crate_dir 里没有 Cargo.toml"

# cargo 可能还没进 PATH（非交互 shell 常见）
if ! command -v cargo >/dev/null 2>&1; then
  # shellcheck disable=SC1090
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi
command -v cargo >/dev/null 2>&1 || fail "没有 cargo。先装 Rust：https://rustup.rs （或 source ~/.cargo/env）"

command -v rustup >/dev/null 2>&1 || fail "没有 rustup（本脚本要用它确认 target）"
rustup target list --installed | grep -qx "$target_triple" ||
  fail "缺 Rust target $target_triple。先跑：rustup target add $target_triple"

llvm_bin="$ohos_native/llvm/bin"
sysroot="$ohos_native/sysroot"
clang="$llvm_bin/aarch64-unknown-linux-ohos-clang"
[[ -x "$clang" ]] || fail "找不到 OHOS clang：$clang（可用 OHOS_NDK_NATIVE 覆盖 NDK 根目录）"
[[ -d "$sysroot" ]] || fail "找不到 OHOS sysroot：$sysroot"

# env 变量而不是 .cargo/config：脚本要能在任意 workspace 下复现，且不污染用户全局配置
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$clang"
export CC_aarch64_unknown_linux_ohos="$clang"
export AR_aarch64_unknown_linux_ohos="$llvm_bin/llvm-ar"
export RUSTFLAGS="-C link-arg=--sysroot=$sysroot"

echo "→ 编译 $target_triple（NDK: $ohos_native）"
(cd "$crate_dir" && cargo build --release --target "$target_triple")

built="$crate_dir/target/$target_triple/release/libiroh_serve.so"
[[ -f "$built" ]] || fail "编译没产出 $built"

# 导出符号自检：没有 `iroh_serve_start` 说明编的是旧代码（或 cfg 没生效）
nm_bin="$llvm_bin/llvm-nm"
if [[ -x "$nm_bin" ]]; then
  "$nm_bin" -D --defined-only "$built" 2>/dev/null | grep -q ' iroh_serve_start$' ||
    fail "$built 里没有导出 iroh_serve_start（检查 iroh-serve/src/ffi_bridge.rs 是否被 cfg(target_env=\"ohos\") 选中）"
fi

if [[ "${SKIP_COPY:-0}" == "1" ]]; then
  echo "✓ 已编译（未拷贝）：$built"
  exit 0
fi

mkdir -p "$dest_dir"
cp -f "$built" "$dest_dir/$lib_name"
# 只留符号表之外不必要的东西没用，但保留 --strip-debug 的一致性：不 strip，
# 方便现场用 llvm-nm 核对导出（体积差 ~1 MB，测试包可接受）。
size=$(du -h "$dest_dir/$lib_name" | cut -f1)
echo "✓ 已拷贝：$dest_dir/$lib_name（$size）"
echo "  下一步：cd app && flutter build hap --debug --no-codesign"

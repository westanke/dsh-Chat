#!/usr/bin/env bash
# 编 Android arm64 的 iroh JNI 库。
#
# 客户端 `System.loadLibrary("iroh_bridge")` 要的是 `libiroh_bridge.so`，而源码在
# 姊妹仓 `dsh-remote-bridge/iroh-serve`（`[lib] cdylib`，产物名 `libiroh_serve.so`），
# 所以这里编完必须**改名**再落到 `app/android/app/src/main/jniLibs/arm64-v8a/`。
#
# 为什么不入库：7–12 MB 的原生库跟着内核 crate 变，进 git 只会让 clone 变慢且很快过期。
# 构建 APK 前先跑本脚本（`docs/project/RELEASE.md` 的发版阶段 A 已把它列为前置）。
#
# 用法：
#   bash scripts/build-iroh-android.sh            # 编 release（默认，strip + LTO）
#   bash scripts/build-iroh-android.sh --debug    # 编 debug（快，体积大）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CRATE="${IROH_SERVE_CRATE:-$ROOT/../dsh-remote-bridge/iroh-serve}"
OUT="$ROOT/app/android/app/src/main/jniLibs/arm64-v8a"
PROFILE="release"
CARGO_FLAG="--release"
if [ "${1:-}" = "--debug" ]; then
  PROFILE="debug"
  CARGO_FLAG=""
fi

[ -f "$CRATE/Cargo.toml" ] || {
  echo "找不到 iroh-serve crate：$CRATE" >&2
  echo "用 IROH_SERVE_CRATE=/path/to/iroh-serve 指定桥仓位置。" >&2
  exit 1
}

# Rust 工具链与 Android NDK 都从工具链根目录拿（AGENTS.md §6：不 source 会踩系统 SDK）。
# shellcheck disable=SC1091
[ -f "$ROOT/../tools/env.sh" ] && source "$ROOT/../tools/env.sh" >/dev/null 2>&1 || true
# shellcheck disable=SC1090
[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env"

NDK_DIR="${ANDROID_NDK_HOME:-}"
if [ -z "$NDK_DIR" ]; then
  NDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$ROOT/../tools/sdk}}/ndk"
  NDK_DIR="$(ls -d "$NDK_ROOT"/* 2>/dev/null | sort -V | tail -1 || true)"
fi
[ -d "$NDK_DIR" ] || {
  echo "找不到 Android NDK（试过 \$ANDROID_NDK_HOME 与 \$ANDROID_HOME/ndk/*）" >&2
  exit 1
}

HOST_TAG=linux-x86_64
TOOLCHAIN="$NDK_DIR/toolchains/llvm/prebuilt/$HOST_TAG"
# minSdk 24（见 app/android/app/build.gradle.kts），取 24 的 clang 才能编出可用的 ABI。
API="${IROH_ANDROID_API:-24}"
CC_BIN="$TOOLCHAIN/bin/aarch64-linux-android${API}-clang"
[ -x "$CC_BIN" ] || {
  echo "找不到 $CC_BIN" >&2
  exit 1
}

rustup target add aarch64-linux-android >/dev/null 2>&1 || true

echo "==> 编 $PROFILE 目标 aarch64-linux-android（NDK $(basename "$NDK_DIR")，API $API）"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_BIN"
export CC_aarch64_linux_android="$CC_BIN"
export AR_aarch64_linux_android="$TOOLCHAIN/bin/llvm-ar"
export RANLIB_aarch64_linux_android="$TOOLCHAIN/bin/llvm-ranlib"
# shellcheck disable=SC2086
cargo build $CARGO_FLAG --lib --target aarch64-linux-android --manifest-path "$CRATE/Cargo.toml"

BUILT="$CRATE/target/aarch64-linux-android/$PROFILE/libiroh_serve.so"
[ -f "$BUILT" ] || {
  echo "编译没有产出 $BUILT" >&2
  exit 1
}

mkdir -p "$OUT"
STRIP="$TOOLCHAIN/bin/llvm-strip"
if [ -x "$STRIP" ]; then
  "$STRIP" --strip-unneeded "$BUILT" -o "$OUT/libiroh_bridge.so"
else
  cp "$BUILT" "$OUT/libiroh_bridge.so"
fi

echo "==> 产物 $(ls -lh "$OUT/libiroh_bridge.so" | awk '{print $5}') → $OUT/libiroh_bridge.so"
file "$OUT/libiroh_bridge.so" | sed 's/^/    /'

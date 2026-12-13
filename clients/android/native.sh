#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
ndk="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}"
host=linux-x86_64
if [[ $(uname) == Darwin ]]; then host=darwin-x86_64; fi
export PATH="$ndk/toolchains/llvm/prebuilt/$host/bin:$PATH"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=aarch64-linux-android26-clang
export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER=x86_64-linux-android26-clang
export CC_aarch64_linux_android=aarch64-linux-android26-clang
export CC_x86_64_linux_android=x86_64-linux-android26-clang
export AR_aarch64_linux_android=llvm-ar
export AR_x86_64_linux_android=llvm-ar
cargo build --locked --release --manifest-path ../../engine/Cargo.toml --target aarch64-linux-android --target x86_64-linux-android
for abi in arm64-v8a x86_64; do
    arch=${abi/arm64-v8a/aarch64}
    mkdir -p "app/src/main/jniLibs/$abi"
    cp "../../engine/target/$arch-linux-android/release/libplanner_engine.so" "app/src/main/jniLibs/$abi/"
done

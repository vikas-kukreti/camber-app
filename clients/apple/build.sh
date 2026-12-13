#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
platform="${1:-macosx}"
case "$platform" in
    macosx) targets=(aarch64-apple-darwin x86_64-apple-darwin); scheme=Desktop ;;
    iphoneos) targets=(aarch64-apple-ios); scheme=Phone ;;
    iphonesimulator) targets=(aarch64-apple-ios-sim x86_64-apple-ios); scheme=Phone ;;
    *) exit 2 ;;
esac
libs=()
for target in "${targets[@]}"; do
    rustup target add "$target"
    cargo build --manifest-path ../../engine/Cargo.toml --release --locked --target "$target"
    libs+=("../../engine/target/$target/release/libplanner_engine.a")
done
mkdir -p "lib/$platform"
lipo -create "${libs[@]}" -output "lib/$platform/libplanner_engine.a"
xcodegen generate
xcodebuild -project Planner.xcodeproj -scheme "$scheme" -configuration Release -sdk "$platform" \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
platform="${1:-macosx}"
case "$platform" in
    macosx) target=aarch64-apple-darwin; scheme=Desktop ;;
    iphoneos) target=aarch64-apple-ios; scheme=Phone ;;
    iphonesimulator) target=aarch64-apple-ios-sim; scheme=Phone ;;
    *) exit 2 ;;
esac
# Match Xcode's deployment targets for both Rust and its native dependencies.
if [[ "$platform" == macosx ]]; then
    export MACOSX_DEPLOYMENT_TARGET=14.0
else
    export IPHONEOS_DEPLOYMENT_TARGET=17.0
fi
rustup target add "$target"
cargo rustc --manifest-path ../../engine/Cargo.toml --lib --crate-type staticlib \
    --release --locked --target "$target"
mkdir -p "lib/$platform"
cp "../../engine/target/$target/release/libplanner_engine.a" "lib/$platform/"
xcodegen generate
xcodebuild -project Planner.xcodeproj -scheme "$scheme" -configuration Release -sdk "$platform" \
    -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

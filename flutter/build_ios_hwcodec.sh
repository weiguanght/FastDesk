#!/usr/bin/env bash
set -euo pipefail

# Build the native core too: replacing only App.framework leaves H.264 disabled.
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
: "${VCPKG_ROOT:?Set VCPKG_ROOT to a prefix with installed/arm64-ios and host libraries}"
: "${BUILD_NUMBER:?Set a new numeric iOS build number}"
FLUTTER=${FLUTTER:-flutter}
WORK="$ROOT/target/ios-hwcodec"
mkdir -p "$WORK" "$ROOT/构建产物"
TC="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr"
export PATH="$TC/bin:$PATH"
export CC="$TC/bin/clang" CXX="$TC/bin/clang++"
export CC_aarch64_apple_ios="$CC" CXX_aarch64_apple_ios="$CXX"
export CLANG_PATH="$CC" LIBCLANG_PATH="$TC/lib"
export MACOSX_DEPLOYMENT_TARGET=13.0 IPHONEOS_DEPLOYMENT_TARGET=13.0
MAC_SDK=$(xcrun --sdk macosx --show-sdk-path)
IOS_SDK=$(xcrun --sdk iphoneos --show-sdk-path)
export HOST_CFLAGS="${HOST_CFLAGS:+$HOST_CFLAGS }-isysroot $MAC_SDK"
export HOST_CXXFLAGS="${HOST_CXXFLAGS:+$HOST_CXXFLAGS }-isysroot $MAC_SDK"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios="--target=arm64-apple-ios13.0 -isysroot $IOS_SDK -I$VCPKG_ROOT/installed/arm64-ios/include"
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-2}

cargo build --locked --features flutter,hwcodec,ios-native-texture --release \
    --target aarch64-apple-ios --lib 2>&1 | tee "$WORK/native-build.log"
LIB="$ROOT/target/aarch64-apple-ios/release/liblibrustdesk.a"
[[ $(lipo -archs "$LIB") == arm64 ]]
# Apple nm cannot read newer Rust bitcode members; inspect the archive here
# and verify the linked Mach-O symbols in package_hwcodec.py below.
python3 - "$LIB" <<'PY'
from pathlib import Path
import sys
archive = Path(sys.argv[1]).read_bytes()
for required in (b'_ff_h264_videotoolbox_hwaccel', b'_VTIsHardwareDecodeSupported', b'iOS VideoToolbox '):
    if required not in archive:
        raise RuntimeError(f'Native hardware decoder missing: {required!r}')
PY

cd "$ROOT/flutter"
# Xcode's device clang rejects simultaneous macOS and iOS deployment targets.
unset MACOSX_DEPLOYMENT_TARGET
"$FLUTTER" build ios --release --no-codesign --build-number="$BUILD_NUMBER" \
    2>&1 | tee "$WORK/flutter-build.log"
python3 ios/package_hwcodec.py build/ios/iphoneos/Runner.app \
    "$ROOT/构建产物/FastDesk-iOS-arm64-H264-$BUILD_NUMBER-TrollStore.ipa"

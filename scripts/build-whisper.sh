#!/bin/bash
# Build only the macOS slice of the upstream Apple framework.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.9.6
revision=96ec4d9823e9d0211944172da35f9f29134af990
root="$PWD/.build/whisper-$version"
mkdir -p "$root"
cd "$root"
if [[ ! -d source ]]; then
    git clone --depth 1 --branch "v$version" https://github.com/ggml-org/whisper.cpp.git source
fi
cd source
[[ "$(git rev-parse HEAD)" = "$revision" ]] || { echo "Unexpected whisper.cpp revision" >&2; exit 1; }
if [[ -f ../whisper.xcframework/macos-arm64/whisper.framework/whisper ]]; then exit 0; fi

# The pinned build script also runs every mobile SDK. Reuse its CMake flags,
# packaging functions and macOS build, without requiring the other SDKs.
# Limit both CMake and the framework linker to the app’s arm64 architecture.
{
    sed '/^echo "Building for iOS simulator/,$d' build-xcframework.sh
    sed -n '/^echo "Building for macOS/,/^cmake --build build-macos/p' build-xcframework.sh
    grep -E '^(setup_framework_structure|combine_static_libraries) "build-macos"' build-xcframework.sh
} | sed 's/arm64;x86_64/arm64/g; s/arm64 x86_64/arm64/g' > ../build-macos.sh
bash ../build-macos.sh
[[ "$(xcrun lipo -archs build-macos/framework/whisper.framework/whisper)" = "arm64" ]] || exit 1
xcodebuild -create-xcframework \
    -framework "$PWD/build-macos/framework/whisper.framework" \
    -debug-symbols "$PWD/build-macos/dSYMs/whisper.dSYM" \
    -output "$root/whisper.xcframework"

#!/bin/bash
# Build a stand-alone runner in the chosen scratch directory. The private app
# build's installed framework, preferences and resource bundle are never touched.
set -euo pipefail
root="$1"
mkdir -p "$root/Frameworks"
out="$(cd "$root" && pwd)"
cd "$(dirname "$0")/../.."
fw=.build/whisper-1.9.6/whisper.xcframework/macos-arm64
if [[ ! -e "$out/Frameworks/whisper.framework" ]]; then
    cp -R "$fw/whisper.framework" "$out/Frameworks/"
fi
cp VoiceInk/Resources/models/ggml-silero-v5.1.2.bin "$out/"
swiftc -target arm64-apple-macosx14.0 -parse-as-library -O -F "$out/Frameworks" -framework whisper \
    -Xlinker -rpath -Xlinker '@executable_path/Frameworks' \
    VoiceInk/Whisper/{LibWhisper,VADModelManager,WhisperError}.swift \
    DevHarness/Integration/WhisperBenchmark.swift -o "$out/WhisperBenchmark"

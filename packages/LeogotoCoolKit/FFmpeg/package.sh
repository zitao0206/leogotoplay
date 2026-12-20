#!/bin/bash
set -eu
cd "$(dirname "$0")"
root=$PWD
work=${1:?absolute FFmpeg build directory}
pack() {
    sdk=$1 arch=$2 target=$3
    dir="$work/$sdk-$arch"
    cd "$dir"
    clang -Os -target "$arch-apple-$target" -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" \
      -I. -I"$work/ffmpeg-9.1" -I"$root/include" -c "$root/Convert.c" -o Convert.o
    xcrun libtool -static -no_warning_for_no_symbols -o libCoolFFmpeg.a Convert.o \
      libavformat/libavformat.a libavcodec/libavcodec.a libswscale/libswscale.a libavutil/libavutil.a
}
pack macosx x86_64 macos13.0
pack macosx arm64 macos13.0
pack iphoneos arm64 ios16.0
pack iphonesimulator arm64 ios16.0-simulator
pack iphonesimulator x86_64 ios16.0-simulator
cd "$work"
for sdk in macosx iphonesimulator; do
    mkdir -p "$sdk"
    lipo -create "$sdk"-*/libCoolFFmpeg.a -output "$sdk/libCoolFFmpeg.a"
done
staging=$(mktemp -d "$work/framework.XXXXXX")
xcodebuild -create-xcframework \
    -library macosx/libCoolFFmpeg.a -headers "$root/include" \
    -library iphoneos-arm64/libCoolFFmpeg.a -headers "$root/include" \
    -library iphonesimulator/libCoolFFmpeg.a -headers "$root/include" \
    -output "$staging/CoolFFmpeg.xcframework"
ditto "$staging/CoolFFmpeg.xcframework" "$root/CoolFFmpeg.xcframework"

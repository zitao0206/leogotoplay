#!/bin/bash
set -eu
cd "$(dirname "$0")"
root=$PWD
work=${1:?directory containing ffmpeg-9.1 sources}
build() {
  sdk=$1 arch=$2 target=$3
  dir="$work/$sdk-$arch"
  mkdir -p "$dir"
  cd "$dir"
  flags="-target $arch-apple-$target -isysroot $(xcrun --sdk "$sdk" --show-sdk-path)"
  if [ ! -f ffbuild/config.mak ]; then
    "$work/ffmpeg-9.1/configure" --target-os=darwin --arch="$arch" --enable-cross-compile --cc=clang --extra-cflags="$flags" --extra-ldflags="$flags" --disable-autodetect --disable-programs --disable-doc --disable-debug --disable-network --disable-avdevice --disable-avfilter --disable-swresample --disable-everything --enable-small --enable-pic --disable-x86asm --enable-protocol=file --enable-demuxer=mov --enable-decoder=h264,hevc --enable-parser=h264,hevc --enable-videotoolbox --enable-encoder=h264_videotoolbox --enable-muxer=mp4
  fi
  grep -q 'CONFIG_H264_VIDEOTOOLBOX_ENCODER 1' config_components.h
  make -j8
}
build macosx x86_64 macos13.0
build macosx arm64 macos13.0
build iphoneos arm64 ios16.0
build iphonesimulator arm64 ios16.0-simulator
build iphonesimulator x86_64 ios16.0-simulator

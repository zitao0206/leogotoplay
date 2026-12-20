# CoolFFmpeg

LeogotoCoolKit uses this local static XCFramework on macOS and iOS. It contains
FFmpeg 9.1 (LGPL 2.1 or later, see Sources/LeogotoCoolKit/Resources/FFmpeg-LGPL-2.1.txt) and the Convert.c bridge.
No system ffmpeg executable or network access is needed at runtime.

## Rebuild

Use Xcode with the iOS and macOS SDKs. From this directory, use a fresh work
directory and the unmodified upstream source archive.

```sh
work=$(mktemp -d)
curl -fL https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz -o "$work/src.tar.xz"
echo "1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433  $work/src.tar.xz" | shasum -a 256 -c -
tar xf "$work/src.tar.xz" -C "$work"
bash build.sh "$work"
bash package.sh "$work"
```

Keep the framework, headers, source and build scripts in sync. Before distributing
a statically linked build, review the license notice, source distribution and
relinking requirements with the release team.

## Scope and testing

The native path is preferred. For a local MP4/M4V/MOV whose video track can be
read but fails native frame decoding, decode H.264 or HEVC, resize every frame
to the initial video dimensions, encode H.264 using VideoToolbox and copy the
first best audio stream without re-encoding. Additional tracks, subtitles and HDR
metadata are not preserved. This is an editing/playback proxy, not an archive.
The original remains the source of truth for saved projects.

Run the end-to-end test with a local sample containing AAC audio and a resolution
change that produces AVFoundation decode errors in the middle.

```sh
LEOCOOL_VARIABLE_MP4=/absolute/path/to/sample.mp4 swift test --package-path .. --filter CompatibleMediaTests
```

#!/bin/bash
# Builds CompressMoon.app into build/, for Macs with Apple silicon.
# Usage: scripts/build-app.sh [version]
#   SIGN_IDENTITY="name"     signs with a certificate (default: local signature, no certificate)
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-$(git describe --tags --abbrev=0 2>/dev/null || echo 0.1.0)}"
version="${version#v}"
app="build/CompressMoon.app"

[ -x build/tools/bin/ffmpeg ] && [ -x build/tools/bin/ffprobe ] || scripts/build-tools.sh
flags=(-c release --arch arm64)
swift build "${flags[@]}" --product CompressMoon
binary="$(swift build "${flags[@]}" --show-bin-path)/CompressMoon"

rm -rf "build/CompressMoon.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bin"
cp "$binary" "$app/Contents/MacOS/"
cp build/tools/bin/ffmpeg build/tools/bin/ffprobe "$app/Contents/Resources/bin/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
# The licenses of what the app uses go along with it.
mkdir -p "$app/Contents/Resources/licenses"
cp LICENSE "$app/Contents/Resources/licenses/CompressMoon.txt"
cp Resources/licenses/ssimulacra2.txt "$app/Contents/Resources/licenses/"
for entry in ffmpeg/COPYING.GPLv2:ffmpeg x264/COPYING:x264 x265/COPYING:x265 svtav1/LICENSE.md:svt-av1 svtav1/PATENTS.md:svt-av1-patents dav1d/COPYING:dav1d vmaf/LICENSE:vmaf; do
  cp "build/tools/src/${entry%%:*}" "$app/Contents/Resources/licenses/${entry##*:}.txt"
done
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 1)" "$app/Contents/Info.plist"

for tool in ffmpeg ffprobe; do codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app/Contents/Resources/bin/$tool"; done
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "$app ($version)"

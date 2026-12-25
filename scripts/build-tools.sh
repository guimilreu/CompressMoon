#!/bin/bash
# Builds ffmpeg and ffprobe into build/tools/bin, with only what the app uses. They link to nothing outside macOS.
# Needs cmake, meson, ninja and pkg-config: brew install cmake meson ninja pkgconf
# Usage: scripts/build-tools.sh     (JOBS=4 uses fewer cores)
set -euo pipefail
cd "$(dirname "$0")/.."

root="$PWD/build/tools"
jobs="${JOBS:-$(sysctl -n hw.ncpu)}"
export MACOSX_DEPLOYMENT_TARGET=15.0
export PKG_CONFIG_LIBDIR="$root/lib/pkgconfig"
mkdir -p "$root/src"

# Every source is pinned to a commit, so the same code comes every time.
get() {
  local name="$1" url="$2" commit="$3" folder="$root/src/$1"
  if [ "$(git -C "$folder" rev-parse HEAD 2>/dev/null || true)" != "$commit" ] || [ ! -e "$folder/.git" ]; then
    mkdir -p "$folder"
    git -C "$folder" init -q
    git -C "$folder" fetch -q --depth 1 "$url" "$commit"
    git -C "$folder" checkout -q FETCH_HEAD
  fi
}
get x264 https://code.videolan.org/videolan/x264.git b35605ace3ddf7c1a5d67a2eb553f034aef41d55
get x265 https://bitbucket.org/multicoreware/x265_git.git e444744c03978c1fb4e037168967020cf2648427
# Without a tag, x265 leaves out the file that ffmpeg looks for.
git -C "$root/src/x265" tag -f 4.2 > /dev/null
get svtav1 https://gitlab.com/AOMediaCodec/SVT-AV1.git e3d63405f9ba8219913a7276c2c47d10e5d022fe
get dav1d https://code.videolan.org/videolan/dav1d.git 6c7bee685677fd997a431302be4fea8ea4017606
get vmaf https://github.com/Netflix/vmaf.git f85a853692a8c730d0270cd733c8bb30b5b93b7c
get ffmpeg https://github.com/FFmpeg/FFmpeg.git 74e4393595cf2b5857f0da925c4e0dd74ea306e5

shared=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$root" -DBUILD_SHARED_LIBS=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5)
plain=(--prefix "$root" --libdir lib --buildtype release --default-library static)

[ -e "$root/lib/libx264.a" ] || (cd "$root/src/x264" && ./configure --prefix="$root" --enable-static --disable-cli --enable-pic && make -j"$jobs" && make install)
[ -e "$root/lib/pkgconfig/x265.pc" ] || (cd "$root/src/x265" && cmake "${shared[@]}" -S source -B out -DHIGH_BIT_DEPTH=ON -DENABLE_SHARED=OFF -DENABLE_CLI=OFF && ninja -C out -j "$jobs" install)
[ -e "$root/lib/libSvtAv1Enc.a" ] || (cd "$root/src/svtav1" && cmake "${shared[@]}" -S . -B out -DBUILD_APPS=OFF -DBUILD_TESTING=OFF && ninja -C out -j "$jobs" install)
[ -e "$root/lib/libdav1d.a" ] || (cd "$root/src/dav1d" && meson setup out "${plain[@]}" -Denable_tools=false -Denable_tests=false && ninja -C out -j "$jobs" install)
[ -e "$root/lib/libvmaf.a" ] || (cd "$root/src/vmaf/libvmaf" && meson setup out "${plain[@]}" -Denable_tests=false -Denable_docs=false && ninja -C out -j "$jobs" install)

if [ ! -x "$root/bin/ffmpeg" ]; then
  (cd "$root/src/ffmpeg" && ./configure --prefix="$root" --pkg-config-flags=--static --extra-cflags="-I$root/include" --extra-ldflags="-L$root/lib" --extra-libs=-lc++ \
    --enable-gpl --enable-small --disable-debug --disable-doc --disable-ffplay --disable-autodetect --disable-network --disable-devices \
    --enable-libx264 --enable-libx265 --enable-libsvtav1 --enable-libdav1d --enable-libvmaf --enable-videotoolbox --enable-audiotoolbox --enable-zlib \
    --disable-encoders --enable-encoder=libx264,libx265,libsvtav1,h264_videotoolbox,hevc_videotoolbox,aac_at,ffv1,png,wrapped_avframe,pcm_s16le \
    --disable-muxers --enable-muxer=mp4,mov,ipod,matroska,image2,null \
    --disable-filters --enable-filter=libvmaf,scale,settb,setpts,format,null,crop,fps,transpose,hflip,vflip,rotate,aformat,anull,aresample,trim,atrim \
    --disable-protocols --enable-protocol=file,pipe && make -j"$jobs" && make install)
fi
strip "$root/bin/ffmpeg" "$root/bin/ffprobe"
if otool -L "$root/bin/ffmpeg" "$root/bin/ffprobe" | grep -E '^\s' | grep -vE '/usr/lib/|/System/'; then echo "The tools link to something outside macOS" >&2; exit 1; fi
ls -lh "$root/bin"

#!/bin/bash
# Build the host dependencies for an older macOS deployment target.
#
# Homebrew bottles and the pinned LizardByte FFmpeg archives are built for a
# recent macOS (the x86_64 FFmpeg needs 14.0), so a bundle that claims an older
# LSMinimumSystemVersion cannot ship them. This script produces a prefix with:
#   - FFmpeg + x264/x265/SVT-AV1/CBS from LizardByte/build-deps at the pinned tag
#   - miniupnpc (static)
#   - OpenSSL 3 and Opus from libs/mac (universal, minimum macOS 11)
# Then export, before scripts/package-macos.sh:
#   DESKPORT_FFMPEG_ROOT=<prefix>/ffmpeg
#   DESKPORT_DEP_PREFIX=<prefix>
#   DESKPORT_DEP_LIB_PATHS=<prefix>/lib
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
arch=${DESKPORT_ARCH:-$(uname -m)}
macos_min=${DESKPORT_MACOS_MIN:-11.0}
build_root=${DESKPORT_BUILD_ROOT:-$HOME/mygit/build}
prefix=${DESKPORT_DEP_PREFIX:-$build_root/deskport-deps/macos${macos_min%%.*}-$arch}
src=${DESKPORT_DEP_SOURCE_DIR:-$build_root/deskport-deps/src}
jobs=${DESKPORT_JOBS:-$(sysctl -n hw.ncpu)}
build_deps_tag=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["release"])' "$repo/host/vendor/sunshine-macos-ffmpeg.json")
miniupnpc_tag=${DESKPORT_MINIUPNPC_TAG:-miniupnpc_2_3_5}
for tool in nasm autoconf automake cmake pkg-config git; do
    command -v "$tool" >/dev/null || { echo "Missing build tool: $tool (brew install nasm autoconf automake libtool ninja)" >&2; exit 1; }
done
export MACOSX_DEPLOYMENT_TARGET=$macos_min
mkdir -p "$prefix/include/opus" "$prefix/lib/pkgconfig" "$src"

# OpenSSL and Opus: reuse the viewer's universal libraries.
cp -R "$repo/libs/mac/include/openssl" "$prefix/include/"
cp "$repo"/libs/mac/include/opus*.h "$prefix/include/opus/"
cp "$repo/libs/mac/lib/libopus.a" "$repo/libs/mac/lib/libssl.3.dylib" "$repo/libs/mac/lib/libcrypto.3.dylib" "$prefix/lib/"
ln -sf libssl.3.dylib "$prefix/lib/libssl.dylib"
ln -sf libcrypto.3.dylib "$prefix/lib/libcrypto.dylib"
openssl_version=$(sed -n 's/^# *define OPENSSL_VERSION_STR "\(.*\)"/\1/p' "$prefix/include/openssl/opensslv.h")
pc() { # name version libs cflags
    cat > "$prefix/lib/pkgconfig/$1.pc" <<PC
prefix=$prefix
libdir=\${prefix}/lib
includedir=\${prefix}/include
Name: $1
Description: DeskPort dependency for macOS $macos_min
Version: $2
Libs: -L\${libdir} $3
Cflags: $4
PC
}
pc opus 1.5 -lopus "-I\${includedir}/opus"
pc libcrypto "$openssl_version" -lcrypto "-I\${includedir}"
pc libssl "$openssl_version" "-lssl -lcrypto" "-I\${includedir}"
pc openssl "$openssl_version" "-lssl -lcrypto" "-I\${includedir}"

# miniupnpc
if [ ! -f "$prefix/lib/libminiupnpc.a" ]; then
    rm -rf "$src/miniupnp"
    git clone -q --depth 1 --branch "$miniupnpc_tag" https://github.com/miniupnp/miniupnp.git "$src/miniupnp"
    cmake -S "$src/miniupnp/miniupnpc" -B "$src/miniupnp/build" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET="$macos_min" \
        -DUPNPC_BUILD_STATIC=ON -DUPNPC_BUILD_SHARED=OFF -DUPNPC_BUILD_TESTS=OFF -DUPNPC_BUILD_SAMPLE=OFF \
        -DCMAKE_INSTALL_PREFIX="$prefix"
    cmake --build "$src/miniupnp/build" -j"$jobs"
    cmake --install "$src/miniupnp/build"
fi

# FFmpeg with the encoders Sunshine links, from the same build-deps release
# as the pinned archive but with this deployment target.
if [ ! -f "$prefix/ffmpeg/lib/libavcodec.a" ]; then
    deps="$src/build-deps-$build_deps_tag"
    if [ ! -d "$deps/.git" ]; then
        git clone -q --depth 1 --branch "$build_deps_tag" https://github.com/LizardByte/build-deps.git "$deps"
    fi
    git -C "$deps" submodule update --init --depth 1 --jobs 4 \
        third-party/FFmpeg/FFmpeg third-party/FFmpeg/SVT-AV1 third-party/FFmpeg/x264 third-party/FFmpeg/x265_git
    case "$arch" in arm64) toolchain=arm64-apple-macosx ;; *) toolchain=x86_64-apple-macosx ;; esac
    PATH="$(brew --prefix libtool 2>/dev/null || echo /usr/local/opt/libtool)/libexec/gnubin:$PATH" \
    cmake -S "$deps" -B "$deps/build" -G "Unix Makefiles" -DBUILD_ALL=OFF -DBUILD_FFMPEG=ON \
        -DBUILD_FFMPEG_CUDA_LLVM=OFF -DCMAKE_TOOLCHAIN_FILE="$deps/cmake/toolchains/$toolchain.cmake" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$macos_min" -DCMAKE_INSTALL_PREFIX="$deps/build/dist" -DPARALLEL_BUILDS="$jobs"
    make -C "$deps/build" --jobs="$jobs"
    make -C "$deps/build" install
    rm -rf "$prefix/ffmpeg"
    cp -R "$deps/build/dist/ffmpeg" "$prefix/ffmpeg"
fi
# Boost: the pinned release, patched so Boost.Locale configures with CMake 4.x
# (its header source_group(TREE) also lists include/boost/locale.hpp, outside
# the tree). Sunshine's FetchContent uses it through FETCHCONTENT_SOURCE_DIR_BOOST.
boost_cmake=$(mktemp -d)/Boost_Sunshine.cmake
tar -xzOf "$repo/host/vendor/sunshine.tar.gz" cmake/dependencies/Boost_Sunshine.cmake > "$boost_cmake"
boost_version=$(sed -n 's/^set(BOOST_VERSION "\(.*\)")/\1/p' "$boost_cmake")
boost_sha256=$(sed -n 's/^ *set(BOOST_HASH "SHA256=\(.*\)")/\1/p' "$boost_cmake")
boost_dir="$src/boost-$boost_version"
if [ ! -f "$boost_dir/.deskport-patched" ]; then
    rm -rf "$boost_dir" "$src/boost-$boost_version-cmake.tar.xz"
    /usr/bin/curl --fail --location --retry 3 --output "$src/boost-$boost_version-cmake.tar.xz" \
        "https://github.com/boostorg/boost/releases/download/boost-$boost_version/boost-$boost_version-cmake.tar.xz"
    [ "$(shasum -a 256 "$src/boost-$boost_version-cmake.tar.xz" | awk '{print $1}')" = "$boost_sha256" ] || {
        echo "Boost $boost_version checksum mismatch" >&2; exit 1; }
    mkdir -p "$boost_dir"
    tar -xJf "$src/boost-$boost_version-cmake.tar.xz" -C "$boost_dir" --strip-components 1
    python3 - "$boost_dir/libs/locale/CMakeLists.txt" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
anchor = 'list(FILTER sources_inc EXCLUDE REGEX "^src/")\n'
assert text.count(anchor) == 1, 'Boost.Locale anchor mismatch'
path.write_text(text.replace(anchor, anchor + 'list(FILTER sources_inc EXCLUDE REGEX "locale\\\\.hpp$")\n'))
PY
    touch "$boost_dir/.deskport-patched"
fi
# libdatachannel for the browser host transport: same pinned release and
# options as scripts/build-linux-libdatachannel.sh, static, against the staged
# OpenSSL so it carries this deployment target.
ldc_version=0.24.1
ldc_revision=a02b751917ac8afc8c58dc6f4461d25ff9465d48
if [ ! -f "$prefix/lib/cmake/LibDataChannel/LibDataChannelConfig.cmake" ]; then
    ldc_source="$src/libdatachannel-$ldc_version"
    if [ ! -d "$ldc_source/.git" ]; then
        rm -rf "$ldc_source"
        git clone --quiet --branch "v$ldc_version" https://github.com/paullouisageneau/libdatachannel.git "$ldc_source"
        git -C "$ldc_source" submodule update --quiet --init --recursive
    fi
    [ "$(git -C "$ldc_source" rev-parse HEAD)" = "$ldc_revision" ] || { echo "libdatachannel revision mismatch" >&2; exit 1; }
    cmake -S "$ldc_source" -B "$src/libdatachannel-build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET="$macos_min" \
        -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib -DOPENSSL_ROOT_DIR="$prefix" \
        -DBUILD_SHARED_LIBS=OFF -DUSE_NICE=OFF -DUSE_GNUTLS=OFF -DUSE_MBEDTLS=OFF \
        -DNO_EXAMPLES=ON -DNO_TESTS=ON -DNO_WEBSOCKET=ON -DNO_MEDIA=OFF -DENABLE_WARNINGS_AS_ERRORS=OFF
    cmake --build "$src/libdatachannel-build" -j "$jobs"
    cmake --install "$src/libdatachannel-build"
fi
for library in libavcodec.a libswscale.a libavutil.a libcbs.a; do
    test -f "$prefix/ffmpeg/lib/$library" || { echo "FFmpeg build is missing $library" >&2; exit 1; }
done
printf 'export DESKPORT_FFMPEG_ROOT=%q\nexport DESKPORT_DEP_PREFIX=%q\nexport DESKPORT_DEP_LIB_PATHS=%q\nexport DESKPORT_BOOST_SOURCE_DIR=%q\n' \
    "$prefix/ffmpeg" "$prefix" "$prefix/lib" "$boost_dir"

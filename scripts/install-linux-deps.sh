#!/bin/sh
# Installs the native libraries InterLudeML links on Linux (x86-64 or arm64), for the server image and CI, since
# Ubuntu packages neither: ONNX Runtime from Microsoft's NuGet package, with a pkg-config file, and whisper.cpp built
# from source for the CPU. Each download is checked against a SHA-256 before it is unpacked; when changing a
# version, work out the new one with `curl -fsSL <url> | sha256sum`. Needs curl, cmake and build-essential.
set -eu
ORT_VERSION=1.31.1
ORT_SHA256=6871ccbc97f3d5bdb4095a1dcec33aa78d56f6ed8de5980ef5fa1d9f2e7c679a
WHISPER_VERSION=1.9.5
WHISPER_SHA256=ff1a9053feb509ff9d7729703355541ae9690073a6b1c40eb692c962e0dc1720
case "$(uname -m)" in x86_64) runtime=linux-x64 ;; aarch64) runtime=linux-arm64 ;; *) echo "unsupported $(uname -m)"; exit 1 ;; esac
prefix=/usr/local

# Downloads $1 to $2 and stops unless its SHA-256 is $3.
fetch() {
  curl -fsSLo "$2" "$1"
  echo "$3  $2" | sha256sum -c - >/dev/null || { echo "checksum mismatch for $1" >&2; exit 1; }
}

# One package holds the headers and the library for every platform. It is a zip, which cmake can unpack.
fetch "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$ORT_VERSION/microsoft.ml.onnxruntime.$ORT_VERSION.nupkg" \
  /tmp/onnxruntime.nupkg "$ORT_SHA256"
src=/tmp/onnxruntime
mkdir -p $src $prefix/include/onnxruntime $prefix/lib/pkgconfig
(cd $src && cmake -E tar xf /tmp/onnxruntime.nupkg)
cp -r $src/build/native/include/* $prefix/include/onnxruntime/
# The library names itself libonnxruntime.so.1, so it is installed with the usual chain of links.
cp $src/runtimes/$runtime/native/libonnxruntime.so $prefix/lib/libonnxruntime.so.$ORT_VERSION
ln -sf libonnxruntime.so.$ORT_VERSION $prefix/lib/libonnxruntime.so.1
ln -sf libonnxruntime.so.1 $prefix/lib/libonnxruntime.so
cat > $prefix/lib/pkgconfig/libonnxruntime.pc <<PC
prefix=$prefix
Name: onnxruntime
Description: ONNX Runtime
Version: $ORT_VERSION
Cflags: -I\${prefix}/include/onnxruntime
Libs: -L\${prefix}/lib -lonnxruntime
PC
rm -rf $src /tmp/onnxruntime.nupkg

# whisper.cpp and the ggml it bundles, as shared libraries. GGML_NATIVE=OFF so the build runs on any x86-64 CPU,
# not just the build machine's.
fetch "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$WHISPER_VERSION.tar.gz" /tmp/whisper.tar.gz "$WHISPER_SHA256"
tar -xzf /tmp/whisper.tar.gz -C /tmp
cmake -S /tmp/whisper.cpp-$WHISPER_VERSION -B /tmp/whisper-build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON \
  -DGGML_NATIVE=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
  -DCMAKE_INSTALL_PREFIX=$prefix >/dev/null
cmake --build /tmp/whisper-build -j "$(nproc)" >/dev/null
cmake --install /tmp/whisper-build >/dev/null
# whisper.h includes ggml.h, so the Swift module for ggml needs a pkg-config file if the install didn't write one.
[ -f $prefix/lib/pkgconfig/ggml.pc ] || cat > $prefix/lib/pkgconfig/ggml.pc <<PC
prefix=$prefix
Name: ggml
Description: ggml, as bundled with whisper.cpp $WHISPER_VERSION
Version: $WHISPER_VERSION
Cflags: -I\${prefix}/include
Libs: -L\${prefix}/lib -lggml -lggml-base
PC
rm -rf /tmp/whisper.cpp-$WHISPER_VERSION /tmp/whisper-build /tmp/whisper.tar.gz
ldconfig

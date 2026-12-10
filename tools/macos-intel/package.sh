#!/bin/bash
set -euo pipefail

if [[ ( $# != 6 && $# != 7 ) || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+-nvk\.[0-9]+$ ]]; then
    printf 'Usage: %s <version-nvk.revision> <sm_86 build dir> <sm_120 build dir> <CUDA SDK> <Hackintosh-cuda renderer target dir> <output dir> [CUDA runtime ZIP]\n' "$0" >&2
    exit 64
fi
version=$1
build_sm86=$2
build_sm120=$3
sdk=$4
renderer_target=$5
dest=$6
runtime_archive=${7:-}
cmake_bin=${CMAKE_BIN:-cmake}
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
source_commit=$(git -C "$repo" rev-parse HEAD)
engine_sdk_commit=$(sed -n 's/^source_commit=//p' "$sdk/VERSION")
[[ "$engine_sdk_commit" =~ ^[0-9a-f]{40}$ ]]
runtime_commit=e555ef55a9b2dece35c23143d25cb59c814c9aba
runtime_name=Strata-nvk.6-RTX5060-Retest
runtime_archive_sha=82341753b1a2310bab83ce6297698dc929afd67c45661a61709b0ec460c263ec
cuda_runtime_sha=f3e1a854f761419444a450679fa9f58da1234b304584ea7979900cc6d0f760a3
cudart_runtime_sha=e63a98c622858ce929abb23875e969c98076f5fbdf058fe33017fff4336ee468
grep -Fxq 'Q4LITE_CUDA_ARCH:STRING=86' "$build_sm86/CMakeCache.txt"
grep -Fxq 'Q4LITE_CUDA_ARCH:STRING=120' "$build_sm120/CMakeCache.txt"
for build in "$build_sm86" "$build_sm120"; do
    grep -Fxq 'Q4LITE_NVKCuda:BOOL=ON' "$build/CMakeCache.txt"
    grep -Fxq "Q4LITE_NVK_SDK:PATH=$sdk" "$build/CMakeCache.txt"
done
renderer="$renderer_target/renderer"
renderer_sha=97e6cbb62810595d97ba238f8f0561593c3ddb8476a52f654eedff91a67145e4
renderer_source=f9e3dd03c05ad4c8d42bf33bed1134653d3529b2
renderer_mesa=90a959ebba9dbb36f2ea5176091c15d6ebdd0af0
(cd "$renderer" && printf '%s  %s\n' "$renderer_sha" libvulkan_nouveau.dylib | shasum -a 256 -c)
grep -Fxq "renderer_source_revision=$renderer_source" "$renderer_target/COMPONENTS.txt"
grep -Fxq "renderer_mesa_revision=$renderer_mesa" "$renderer_target/COMPONENTS.txt"
if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
    printf '%s\n' 'Commit the release inputs before packaging.' >&2
    exit 1
fi
mkdir -p "$dest"
dest=$(cd "$dest" && pwd -P)
stage=$(mktemp -d "$dest/.strata-package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
dirname="Strata-$version"
out="$stage/$dirname"
mkdir -p "$out/bin" "$out/lib" "$out/licenses"
# Use the exact CUDA libraries tested with both native engines. The engine
# build SDK still provides the compiler tools and headers.
if [[ -z "$runtime_archive" ]]; then
    runtime_archive="$stage/$runtime_name.zip"
    curl --fail --silent --show-error --location --retry 2 --max-time 120 \
        "https://github.com/GeekAudio/Strata/releases/download/v0.2.29-nvk.6/$runtime_name.zip" \
        -o "$runtime_archive"
fi
if [[ $(shasum -a 256 <"$runtime_archive" | awk '{print $1}') != "$runtime_archive_sha" ]]; then
    printf '%s\n' 'CUDA runtime ZIP does not match the verified RTX 5060 archive.' >&2
    exit 1
fi
unzip -p "$runtime_archive" "$runtime_name/BUILD-IDENTITY" >"$stage/runtime-identity"
grep -Fxq "cuda_sdk_base=$engine_sdk_commit" "$stage/runtime-identity"
grep -Fxq "cuda_sdk_source_commit=$runtime_commit" "$stage/runtime-identity"
for library in libcuda_nvk.dylib libcudart_nvk.dylib; do
    unzip -p "$runtime_archive" "$runtime_name/lib/$library" >"$out/lib/$library"
    chmod 755 "$out/lib/$library"
done
(
    cd "$out/lib"
    printf '%s  %s\n' "$cuda_runtime_sha" libcuda_nvk.dylib \
        "$cudart_runtime_sha" libcudart_nvk.dylib | shasum -a 256 -c
)
"$cmake_bin" --install "$build_sm86" --prefix "$stage/sm_86"
"$cmake_bin" --install "$build_sm120" --prefix "$stage/sm_120"
for arch in 86 120; do
    engine="$out/bin/strata-q4-lite-sm_$arch"
    mv "$stage/sm_$arch/bin/strata-q4-lite" "$engine"
    python3 "$repo/tools/macos-intel/verify-cubins.py" "$engine" "$arch"
done
xcrun clang -target x86_64-apple-macos26.0 -std=c11 -O2 -Wall -Wextra -Werror \
    -I"$sdk/include" "$repo/tools/macos-intel/probe-device.c" "$out/lib/libcuda_nvk.dylib" \
    -Wl,-rpath,@loader_path/../lib -o "$out/bin/strata-nvk-device"
install -m 755 "$renderer/libvulkan_nouveau.dylib" "$out/lib/"
install -d "$out/licenses/NVK"
install -m 644 "$renderer/LICENSE.txt" "$renderer/nullmoth-v32-cuda.patch" \
    "$renderer/licenses/Mesa-license.rst" "$renderer/licenses/nvk-rust-crates.txt" "$out/licenses/NVK/"
install -m 755 "$repo/tools/macos-intel/strata-nvk" "$out/bin/strata-nvk"
install -m 755 "$repo/tools/macos-intel/strata-nvk" "$out/bin/strata-q4-lite"
install -m 755 "$repo/tools/macos-intel/install.sh" "$out/"
install -m 644 "$repo/LICENSE" "$out/licenses/Strata-LICENSE"
install -m 644 "$sdk/LICENSE" "$out/licenses/Hackintosh-CUDA-LICENSE"
install -m 644 "$repo/engine/third_party/zstd-dec/LICENSE" "$out/licenses/Zstandard-LICENSE"
install -m 644 "$repo/engine/third_party/stb/LICENSE" "$out/licenses/stb-LICENSE"
install -m 644 "$repo/engine/third_party/ggml/LICENSE" "$out/licenses/ggml-LICENSE"
install -m 644 "$repo/docs/MAC_INTEL_CUDA.md" "$out/README.md"
printf '%s\n' "$version" >"$out/VERSION"
{
    printf 'strata_source_commit=%s\n' "$source_commit"
    printf 'cuda_sdk_source_commit=%s\n' "$runtime_commit"
    printf 'cuda_engine_build_sdk_source_commit=%s\n' "$engine_sdk_commit"
    printf 'cuda_runtime_archive_sha256=%s\n' "$runtime_archive_sha"
    printf 'libcuda_nvk_sha256=%s\n' "$cuda_runtime_sha"
    printf 'libcudart_nvk_sha256=%s\n' "$cudart_runtime_sha"
    grep '^strata_cuda_va_guard_default=' "$stage/runtime-identity"
    printf 'renderer_release=Hackintosh-cuda-v0.2.8-sm_86\n'
    printf 'renderer_source_revision=%s\n' "$renderer_source"
    printf 'renderer_mesa_revision=%s\n' "$renderer_mesa"
    printf 'renderer_sha256=%s\n' "$renderer_sha"
    printf '%s\n' 'architecture=x86_64' 'cuda_gpu_architectures=sm_86,sm_120'
} >"$out/BUILD-IDENTITY"
for file in "$out/bin/strata-q4-lite-sm_"* "$out/bin/strata-nvk-device"; do
    otool -l "$file" | awk '
    /cmd LC_RPATH/ {getline; getline; n++; if ($2 != "@loader_path/../lib") bad=1}
    END {exit (n != 1 || bad)}
    '
    lipo "$file" -verify_arch x86_64
    codesign --force --sign - "$file"
    codesign --verify --strict "$file"
done
for file in "$out/lib/"*.dylib; do
    lipo "$file" -verify_arch x86_64
    codesign --verify --strict "$file"
done
for arch in 86 120; do
    printf 'engine_sm_%s_sha256=%s\n' "$arch" "$(shasum -a 256 "$out/bin/strata-q4-lite-sm_$arch" | awk '{print $1}')" >>"$out/BUILD-IDENTITY"
done
(cd "$out" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done >SHA256SUMS)
(cd "$out" && shasum -a 256 -c SHA256SUMS >/dev/null)
if [[ -e "$dest/$dirname.zip" ]]; then
    printf 'Archive already exists at %s\n' "$dest/$dirname.zip" >&2
    exit 1
fi
(cd "$stage" && COPYFILE_DISABLE=1 /usr/bin/zip -qr "$stage/$dirname.zip" "$dirname")
(cd "$stage" && shasum -a 256 "$dirname.zip" >"$dirname.zip.sha256")
mv "$stage/$dirname.zip" "$stage/$dirname.zip.sha256" "$dest/"
printf '%s\n' "$dest/$dirname.zip"

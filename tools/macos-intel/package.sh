#!/bin/bash
set -euo pipefail

if [[ $# != 6 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+-nvk\.[0-9]+$ ]]; then
    printf 'Usage: %s <version-nvk.revision> <sm_86 build dir> <sm_120 build dir> <CUDA SDK> <Hackintosh-cuda renderer target dir> <output dir>\n' "$0" >&2
    exit 64
fi
version=$1
build_sm86=$2
build_sm120=$3
sdk=$4
renderer_target=$5
dest=$6
cmake_bin=${CMAKE_BIN:-cmake}
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
source_commit=$(git -C "$repo" rev-parse HEAD)
sdk_commit=$(sed -n 's/^source_commit=//p' "$sdk/VERSION")
[[ "$sdk_commit" =~ ^[0-9a-f]{40}$ ]]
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
"$cmake_bin" --install "$build_sm86" --prefix "$stage/sm_86"
"$cmake_bin" --install "$build_sm120" --prefix "$stage/sm_120"
for arch in 86 120; do
    engine="$out/bin/strata-q4-lite-sm_$arch"
    mv "$stage/sm_$arch/bin/strata-q4-lite" "$engine"
    python3 "$repo/tools/macos-intel/verify-cubins.py" "$engine" "$arch"
done
xcrun clang -target x86_64-apple-macos26.0 -std=c11 -O2 -Wall -Wextra -Werror \
    -I"$sdk/include" "$repo/tools/macos-intel/probe-device.c" "$sdk/bin/libcuda_nvk.dylib" \
    -Wl,-rpath,@loader_path/../lib -o "$out/bin/strata-nvk-device"
install -m 755 "$sdk/bin/libcuda_nvk.dylib" "$sdk/bin/libcudart_nvk.dylib" "$out/lib/"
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
    printf 'cuda_sdk_source_commit=%s\n' "$sdk_commit"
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

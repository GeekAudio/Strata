#!/bin/bash
set -euo pipefail

if [[ $# != 4 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+-nvk\.[0-9]+$ ]]; then
    printf 'Usage: %s <version-nvk.revision> <CMake build dir> <CUDA SDK> <output dir>\n' "$0" >&2
    exit 64
fi
version=$1
build_dir=$2
sdk=$3
dest=$4
cmake_bin=${CMAKE_BIN:-cmake}
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
source_commit=$(git -C "$repo" rev-parse HEAD)
sdk_commit=$(sed -n 's/^source_commit=//p' "$sdk/VERSION")
[[ "$sdk_commit" =~ ^[0-9a-f]{40}$ ]]
grep -Fxq 'Q4LITE_CUDA_ARCH:STRING=86' "$build_dir/CMakeCache.txt"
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
mkdir -p "$out/lib" "$out/licenses"
"$cmake_bin" --install "$build_dir" --prefix "$out"
install -m 755 "$sdk/bin/libcuda_nvk.dylib" "$sdk/bin/libcudart_nvk.dylib" "$out/lib/"
install -m 755 "$repo/tools/macos-intel/strata-nvk" "$out/bin/"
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
    printf '%s\n' 'architecture=x86_64' 'cuda_gpu_architecture=sm_86'
} >"$out/BUILD-IDENTITY"
otool -l "$out/bin/strata-q4-lite" | awk '
/cmd LC_RPATH/ {getline; getline; n++; if ($2 != "@loader_path/../lib") bad=1}
END {exit (n != 1 || bad)}
'
codesign --force --sign - "$out/bin/strata-q4-lite"
for file in "$out/bin/strata-q4-lite" "$out/lib/"*.dylib; do
    lipo "$file" -verify_arch x86_64
    codesign --verify --strict "$file"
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

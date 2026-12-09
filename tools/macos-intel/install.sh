#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != x86_64 ]]; then
    printf '%s\n' 'This Strata build requires Intel macOS.' >&2
    exit 1
fi
src=$(cd "$(dirname "$0")" && pwd -P)
(cd "$src" && shasum -a 256 -c SHA256SUMS)
release=$(<"$src/VERSION")
[[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+-nvk\.[0-9]+$ ]]
root=${STRATA_INSTALL_ROOT:-"$HOME/Library/Application Support/GeekAudio/Strata"}
bin_dir=${STRATA_BIN_DIR:-"$HOME/.local/bin"}
dest="$root/$release"
launcher="$bin_dir/strata-nvk"
mkdir -p "$root" "$bin_dir"
if [[ -e "$launcher" || -L "$launcher" ]]; then
    old=$(readlink "$launcher" || true)
    if [[ "$old" != "$root/"*/bin/strata-nvk ]]; then
        printf 'Choose STRATA_BIN_DIR because %s already exists.\n' "$launcher" >&2
        exit 1
    fi
fi

if [[ -e "$dest" || -L "$dest" ]]; then
    if [[ -L "$dest" ]] || ! cmp -s "$src/SHA256SUMS" "$dest/SHA256SUMS"; then
        printf 'Choose STRATA_INSTALL_ROOT because %s already exists.\n' "$dest" >&2
        exit 1
    fi
    (cd "$dest" && shasum -a 256 -c SHA256SUMS >/dev/null)
else
    stage=$(mktemp -d "$root/.install.XXXXXXXX")
    trap 'if [[ -d "$stage" ]]; then rm -rf -- "$stage"; fi' EXIT
    cp -pR "$src/." "$stage/"
    (cd "$stage" && shasum -a 256 -c SHA256SUMS >/dev/null)
    mv "$stage" "$dest"
fi
link_stage=$(mktemp -d "$bin_dir/.strata-link.XXXXXXXX")
trap 'rm -rf -- "$link_stage"' EXIT
ln -s "$dest/bin/strata-nvk" "$link_stage/strata-nvk"
mv -fh "$link_stage/strata-nvk" "$launcher"
printf 'Installed %s\nRun "%s" --device 0 --mtp-q4-selftest\n' "$dest" "$launcher"

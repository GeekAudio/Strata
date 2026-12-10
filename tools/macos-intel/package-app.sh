#!/bin/bash
set -euo pipefail

if [[ $# != 4 ]]; then
    printf 'Usage: %s <Intel CUDA engine package> <private Python with Jinja2, regex and psutil> <converted Qwen4 tokenizer directory> <output directory>\n' "$0" >&2
    exit 64
fi
engine=$1
python=$2
tokenizer=$3
out=$4
repo=$(cd "$(dirname "$0")/../.." && pwd -P)
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
if [[ -e "$out/Strata.app" ]]; then
    printf 'Output already exists at %s\n' "$out/Strata.app" >&2
    exit 1
fi
(cd "$engine" && shasum -a 256 -c SHA256SUMS >/dev/null)
python_home=$("$python" -c 'import sys; print(sys.base_prefix)')
lipo "$python_home/bin/python3.12" -verify_arch x86_64
version=$(cat "$engine/VERSION")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+-nvk\.[0-9]+$ ]]
stage=$(mktemp -d "$out/.strata-app.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Strata.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources/engine" "$resources/terminal"
xcrun clang -target x86_64-apple-macos26.0 -O2 -fobjc-arc -Wall -Wextra -Werror \
    -Wno-unused-parameter -framework AppKit -framework WebKit \
    "$repo/tools/macos-intel/StrataApp.m" -o "$contents/MacOS/Strata"

cat >"$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Strata</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleIdentifier</key><string>com.geekaudio.strata.intel</string>
  <key>CFBundleName</key><string>Strata</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>Strata.icns</string>
  <key>CFBundleShortVersionString</key><string>${version%-nvk.*}</string>
  <key>CFBundleVersion</key><string>${version##*.}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
install -m 644 "$repo/app/desktop/src-tauri/icons/icon.icns" "$resources/Strata.icns"
/usr/bin/ditto --norsrc "$repo/tools/macos-intel/zh-Hans.lproj" "$resources/zh-Hans.lproj"
mkdir -p "$resources/tokenizer"
for file in vocab.json merges.txt token_type.json tokenizer.json chat_template.jinja; do
    install -m 644 "$tokenizer/$file" "$resources/tokenizer/$file"
done
install -m 644 "$repo/terminal/tests/data/qwen4/LICENSE-Apache-2.0.txt" "$resources/tokenizer/LICENSE"
cat >"$resources/tokenizer/SOURCE" <<'TOKENIZER'
Qwen4-35B-A3B by the Qwen team at Alibaba, Apache-2.0
Pack source: https://huggingface.co/strata-engine/Qwen4-35B-A3B-Strata/tree/be0314cb8e869650794a139c336a62af475ec561/tokenizer
Converted to Strata's vocab, merges, and token types using terminal/tools/strata_tokenizer.py.
TOKENIZER
for dir in bin lib licenses; do
    /usr/bin/ditto --norsrc "$engine/$dir" "$resources/engine/$dir"
done
install -m 644 "$engine/BUILD-IDENTITY" "$engine/VERSION" "$resources/engine/"

/usr/bin/ditto --norsrc "$python_home" "$resources/python"
for dir in serve strata_control strata_cli data tools; do
    /usr/bin/rsync -a --exclude '__pycache__' --exclude 'test_*.py' --exclude '.DS_Store' \
        "$repo/terminal/$dir/" "$resources/terminal/$dir/"
done
"$python" - "$resources/python/lib/python3.12/site-packages" <<'PY'
import importlib
import importlib.metadata
from pathlib import Path
import shutil
import sys

dest = Path(sys.argv[1])
dest.mkdir(parents=True, exist_ok=True)
for module, dist in (("jinja2", "jinja2"), ("markupsafe", "MarkupSafe"), ("regex", "regex"), ("psutil", "psutil")):
    source = Path(importlib.import_module(module).__file__).parent
    shutil.copytree(source, dest / source.name, ignore=shutil.ignore_patterns("__pycache__"))
    metadata = next(p for p in importlib.metadata.files(dist) if p.name == "METADATA")
    info = Path(metadata.locate()).parent
    shutil.copytree(info, dest / info.name)
PY
PYTHONHOME="$resources/python" PYTHONPATH="$resources/terminal" PYTHONDONTWRITEBYTECODE=1 \
    "$resources/python/bin/python3.12" -c 'from serve import server; import jinja2, regex, psutil'
plutil -lint "$contents/Info.plist" "$resources/zh-Hans.lproj/Localizable.strings"
lipo "$contents/MacOS/Strata" -verify_arch x86_64
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
mv "$app" "$out/Strata.app"
printf '%s\n' "$out/Strata.app"

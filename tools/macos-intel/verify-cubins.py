#!/usr/bin/env python3
"""Verify that a packaged Mach-O engine contains CUDA images for its profile."""

from collections import Counter
from pathlib import Path
import re
import struct
import sys


def native_images(path):
    data = path.read_bytes()
    targets = Counter()
    for match in re.finditer(rb"\x7fELF\x02\x01\x01", data):
        offset = match.start()
        if offset + 64 > len(data):
            continue
        abi = data[offset + 8]
        kind, machine = struct.unpack_from("<HH", data, offset + 16)
        header_size, = struct.unpack_from("<H", data, offset + 52)
        if (kind, machine, header_size) != (2, 190, 64) or abi not in (7, 8):
            continue
        flags, = struct.unpack_from("<I", data, offset + 48)
        targets[(flags >> (8 if abi == 8 else 0)) & 0xff] += 1
    return targets


if __name__ == "__main__":
    path, sm = Path(sys.argv[1]), int(sys.argv[2])
    images = native_images(path)
    if set(images) != {sm}:
        sys.exit(f"{path.name}: expected sm_{sm} CUDA images, found {dict(images)}")
    print(f"{path.name}: {images[sm]} native sm_{sm} CUDA images")

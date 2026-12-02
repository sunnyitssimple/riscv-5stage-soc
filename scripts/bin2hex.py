#!/usr/bin/env python3
"""Convert a raw little-endian binary image into 32-bit hex words for $readmemh."""

import struct
import sys
from pathlib import Path


def bin_to_hex(bin_path: Path, hex_path: Path) -> int:
    data = bin_path.read_bytes() if bin_path.exists() else b""
    if len(data) == 0:
        hex_path.write_text("00000000\n")
        return 1

    rem = len(data) % 4
    if rem != 0:
        data += b"\x00" * (4 - rem)

    words = []
    for i in range(0, len(data), 4):
        (word,) = struct.unpack("<I", data[i : i + 4])
        words.append(f"{word:08x}")

    hex_path.write_text("\n".join(words) + "\n")
    return len(words)


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <input.bin> <output.hex>", file=sys.stderr)
        return 1
    count = bin_to_hex(Path(sys.argv[1]), Path(sys.argv[2]))
    print(f"Generated {sys.argv[2]} ({count} words)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

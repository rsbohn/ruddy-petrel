#!/usr/bin/env python3
"""Patch the FORTH/86 kernel build ID into an assembled kernel image.

Convention (see rom/forth_kernel.asm and docs/forth.md): the build
ID is CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, no reflection,
no final XOR) over the entire kernel image, computed with the two
build-ID bytes themselves taken as zero. The field sits between
the sentinel bytes BID> and <BID so this script finds it at any
offset. The result is stored little-endian in the field.

Usage: patch_build_id.py <forth_kernel.bin>
"""
import sys

def crc_ccitt_false(data, crc=0xFFFF):
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc

def main():
    path = sys.argv[1]
    data = bytearray(open(path, "rb").read())
    start = data.find(b"BID>")
    end = data.find(b"<BID")
    assert start >= 0 and end == start + 6, "build-ID sentinels not found"
    assert data.find(b"BID>", start + 1) < 0, "duplicate BID> sentinel"
    off = start + 4
    data[off] = 0
    data[off + 1] = 0
    crc = crc_ccitt_false(bytes(data))
    data[off] = crc & 0xFF
    data[off + 1] = (crc >> 8) & 0xFF
    open(path, "wb").write(bytes(data))
    print(f"build ID {crc:04X} patched at offset {off} in {path}")

if __name__ == "__main__":
    main()

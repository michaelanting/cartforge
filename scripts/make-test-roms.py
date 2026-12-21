#!/usr/bin/env python3
"""Writes tiny synthetic GB/GBC, GBA and NDS files for testing the build pipeline.

They have valid headers (and, for the DS file, a banner with icon and titles) but no real
program: they exercise the injector, they do not boot to anything useful on a 3DS.
Usage: make-test-roms.py <output folder>
"""
import struct
import sys
from pathlib import Path


def gbc() -> bytes:
    rom = bytearray(0x8000)
    rom[0x134:0x134 + 7] = b"TESTGBC"
    rom[0x143] = 0x80  # CGB compatible
    rom[0x147] = 0x1B  # MBC5 + RAM + battery
    rom[0x148] = 0x00  # 32 KiB
    rom[0x149] = 0x03  # 32 KiB RAM
    checksum = 0
    for value in rom[0x134:0x14D]:
        checksum = (checksum - value - 1) & 0xFF
    rom[0x14D] = checksum
    return bytes(rom)


def gba() -> bytes:
    rom = bytearray(0x40000)
    rom[0xA0:0xA0 + 7] = b"TESTGBA"
    rom[0xAC:0xB0] = b"ATSE"
    rom[0xB0:0xB2] = b"01"
    rom[0xB2] = 0x96
    rom[0xBD] = (-sum(rom[0xA0:0xBD]) - 0x19) & 0xFF
    rom[0x1000:0x1000 + 12] = b"FLASH1M_V103"
    rom[0x2000:0x2000 + 11] = b"SIIRTC_V001"
    return bytes(rom)


def crc16(data: bytes) -> int:
    crc = 0xFFFF
    for value in data:
        crc ^= value
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc


def nds() -> bytes:
    rom = bytearray(0x3000)
    rom[0:7] = b"TESTNDS"
    rom[0x0C:0x10] = b"KTSE"
    banner_offset = 0x1000
    struct.pack_into("<I", rom, 0x68, banner_offset)
    banner = bytearray(0x840)
    struct.pack_into("<H", banner, 0, 1)  # version 1: six languages
    # Icon: 4bpp tiles; a diagonal pattern of palette entries 1-15.
    for i in range(0x200):
        low = (i % 15) + 1
        high = ((i + 7) % 15) + 1
        banner[0x20 + i] = low | (high << 4)
    for index in range(16):
        r, g, b = (index * 2) & 31, (31 - index * 2) & 31, (index * 5) & 31
        struct.pack_into("<H", banner, 0x220 + index * 2, r | (g << 5) | (b << 10))
    title = "Test DS\nHomebrew".encode("utf-16-le")
    for slot in range(6):
        banner[0x240 + 0x100 * slot:0x240 + 0x100 * slot + len(title)] = title
    struct.pack_into("<H", banner, 2, crc16(banner[0x20:0x840]))
    rom[banner_offset:banner_offset + len(banner)] = banner
    return bytes(rom)


def main() -> None:
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    (out / "Test GBC (Homebrew).gbc").write_bytes(gbc())
    (out / "Test GBA (Homebrew).gba").write_bytes(gba())
    (out / "Test DS (Homebrew).nds").write_bytes(nds())
    print(f"Wrote test ROMs to {out}")


if __name__ == "__main__":
    main()

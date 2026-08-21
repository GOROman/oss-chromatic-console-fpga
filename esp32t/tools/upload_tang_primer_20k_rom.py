#!/usr/bin/env python3
"""Upload a 32 or 64 KiB Game Boy image to the Tang Primer 20K Dock."""

from __future__ import annotations

import argparse
import binascii
import hashlib
import struct
import sys
import time
from pathlib import Path

import serial


ROM_BYTES = 64 * 1024
MAGIC = b"GB64"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Upload a 32 KiB ROM-only or 64 KiB MBC1 .gb file over the Dock UART"
    )
    parser.add_argument("rom", type=Path, help="32 or 64 KiB .gb file")
    parser.add_argument("--port", required=True, help="serial port, for example /dev/cu.usbserial-1101")
    parser.add_argument("--baud", type=int, default=115200, help="UART baud rate (default: 115200)")
    parser.add_argument("--timeout", type=float, default=5.0, help="ACK timeout in seconds")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    source_rom = args.rom.read_bytes()
    if len(source_rom) not in (32 * 1024, ROM_BYTES):
        print(f"error: expected 32768 or {ROM_BYTES} bytes, got {len(source_rom)}", file=sys.stderr)
        return 2
    cartridge_type = source_rom[0x147]
    rom_size_code = source_rom[0x148]
    valid_rom_only = (
        len(source_rom) == 32 * 1024
        and cartridge_type == 0x00
        and rom_size_code == 0x00
    )
    valid_mbc1 = (
        len(source_rom) == ROM_BYTES
        and cartridge_type in (0x01, 0x02, 0x03)
        and rom_size_code == 0x01
    )
    if not (valid_rom_only or valid_mbc1):
        print(
            f"error: unsupported image/header combination; header has "
            f"cartridge type 0x{cartridge_type:02x} and ROM size 0x{rom_size_code:02x}",
            file=sys.stderr,
        )
        return 2

    rom = source_rom.ljust(ROM_BYTES, b"\x00")
    crc = binascii.crc32(rom) & 0xFFFFFFFF
    sha256 = hashlib.sha256(source_rom).hexdigest()
    packet = MAGIC + rom + struct.pack("<I", crc)
    title = rom[0x134:0x144].split(b"\x00", 1)[0].decode("ascii", errors="replace")

    print(f"ROM:    {args.rom}")
    print(f"Title:  {title}")
    print(f"Bytes:  {len(source_rom)} (transferred as {len(rom)})")
    print(f"CRC32:  {crc:08x}")
    print(f"SHA256: {sha256}")

    with serial.Serial(args.port, args.baud, timeout=args.timeout) as uart:
        uart.reset_input_buffer()
        time.sleep(0.05)
        sent = 0
        while sent < len(packet):
            sent += uart.write(packet[sent : sent + 1024])
            print(f"\rSent:   {sent}/{len(packet)}", end="", flush=True)
        uart.flush()
        print()
        response = uart.read(1)

    if response == b"K":
        print("FPGA:   CRC OK, Game Boy released from reset")
        return 0
    if response == b"E":
        print("error: FPGA reported CRC mismatch", file=sys.stderr)
        return 3
    print(f"error: no valid FPGA ACK (received {response!r})", file=sys.stderr)
    return 4


if __name__ == "__main__":
    raise SystemExit(main())

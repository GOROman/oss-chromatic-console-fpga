#!/usr/bin/env python3
"""Convert a Mapper-0/3 iNES ROM into Chromatic FPGA readmemh files."""

from pathlib import Path
import argparse


def write_hex(path: Path, data: bytes) -> None:
    path.write_text("\n".join(f"{byte:02x}" for byte in data) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("rom", type=Path)
    parser.add_argument("--output", type=Path,
                        default=Path("esp32t/src/rtl/NES/rom"))
    args = parser.parse_args()

    image = args.rom.read_bytes()
    if len(image) < 16 or image[:4] != b"NES\x1a":
        raise SystemExit("not an iNES ROM")
    prg_banks, chr_banks = image[4], image[5]
    mapper = (image[6] >> 4) | (image[7] & 0xF0)
    trainer = bool(image[6] & 0x04)
    if mapper not in (0, 3) or prg_banks not in (1, 2) or chr_banks not in (1, 2):
        raise SystemExit("Chromatic port supports Mapper 0/3, 16/32K PRG, 8/16K CHR")
    offset = 16 + (512 if trainer else 0)
    prg = image[offset:offset + prg_banks * 16384]
    chr_size = chr_banks * 8192
    chr_data = image[offset + prg_banks * 16384:offset + prg_banks * 16384 + chr_size]
    if len(prg) != prg_banks * 16384 or len(chr_data) != chr_size:
        raise SystemExit("truncated ROM")
    if prg_banks == 1:
        prg += prg
    args.output.mkdir(parents=True, exist_ok=True)
    write_hex(args.output / "prg.hex", prg)
    write_hex(args.output / "chr.hex", chr_data)
    write_hex(args.output / "ram_init.hex", bytes(2048))
    # flags[7:0] mapper; bit 14 vertical mirroring; flags[10:8] and
    # flags[13:11] encode log2 PRG/CHR bank counts.
    flags = (mapper |
             (0x00000100 if prg_banks == 2 else 0) |
             (0x00000800 if chr_banks == 2 else 0) |
             (0x00004000 if image[6] & 0x01 else 0))
    (args.output / "flags.hex").write_text(f"{flags:08x}\n")
    print(f"wrote Mapper {mapper} image to {args.output}")


if __name__ == "__main__":
    main()

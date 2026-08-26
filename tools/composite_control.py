#!/usr/bin/env python3
"""Tune the Chromatic composite encoder over its USB UART interface."""

import argparse
import glob
import struct
import time

import serial


COMMANDS = {
    "frequency": 0x01,
    "black": 0x02,
    "luma": 0x03,
    "saturation": 0x04,
    "hue": 0x05,
    "burst": 0x06,
    "pattern": 0x07,
    "reset": 0x08,
}

PATTERNS = {
    "game": 0,
    "bars": 1,
    "white-black": 2,
    "gray": 3,
}


def find_device(explicit):
    if explicit:
        return explicit
    devices = sorted(glob.glob("/dev/cu.usbmodem*"))
    if len(devices) != 1:
        raise SystemExit(
            "Specify --device; detected USB modem devices: "
            + (", ".join(devices) if devices else "none")
        )
    return devices[0]


def encode_value(command, value):
    if command == "reset":
        return 0
    if value is None:
        raise SystemExit(f"{command} requires a value")
    if command == "pattern":
        if value not in PATTERNS:
            raise SystemExit("pattern must be: " + ", ".join(PATTERNS))
        return PATTERNS[value]
    if command == "hue":
        degrees = float(value)
        return round(degrees * (1 << 32) / 360.0) & 0xFFFFFFFF
    number = int(value, 0)
    if command == "frequency":
        if not 3_000_000 <= number <= 4_000_000:
            raise SystemExit("frequency must be between 3000000 and 4000000 Hz")
    elif not 0 <= number <= 255:
        raise SystemExit(f"{command} must be between 0 and 255")
    return number


def send_frame(device, command, value):
    frame = b"\xA5\x5A" + bytes([COMMANDS[command]]) + struct.pack("<I", value)
    port = serial.Serial(port=None, baudrate=115200, timeout=1)
    # Establish inactive modem-control levels before opening the device. The
    # Chromatic routes DTR/RTS to ESP32 boot/reset, so the common default-high
    # transition would reboot it and clear the newly written FPGA setting.
    port.dtr = False
    port.rts = False
    port.port = device
    try:
        port.open()
        time.sleep(0.05)
        # Repeat the short control frame while keeping the CDC port open. This
        # avoids losing a command during endpoint activation immediately after
        # DTR/port open on macOS.
        for _ in range(3):
            port.write(frame)
            port.flush()
            time.sleep(0.05)
        time.sleep(0.25)
    finally:
        port.close()


def main():
    parser = argparse.ArgumentParser(
        description="Runtime control for Chromatic NTSC composite output"
    )
    parser.add_argument("--device", help="USB UART device (default: sole /dev/cu.usbmodem*)")
    parser.add_argument("command", choices=COMMANDS)
    parser.add_argument("value", nargs="?")
    args = parser.parse_args()

    device = find_device(args.device)
    value = encode_value(args.command, args.value)
    send_frame(device, args.command, value)
    shown = args.value if args.value is not None else "defaults"
    print(f"sent {args.command}={shown} to {device}")


if __name__ == "__main__":
    main()

# Chromatic FPGA
This repository houses the ModRetro Chromatic's FPGA design files.

For more information about the ModRetro Chromatic, please see visit [ModRetro.com](https://modretro.com/).

## Setup

### Repository

This project builds upon the open source work provided by the Game Boy `MiSTer` project. When checking out this repository, make sure to run the following command as this repository submodules the Game Boy `MiSTer` project.

```bash
git submodule update --init --recursive
```

### Gowin Development Environment

**The Gowin FPGA Designer v1.9.9.03 must be used.** Using Gowin IDE v1.9.10.X or newer is currently not supported by this build.

You will also need to apply for a local license with Gowin through their website:
https://www.gowinsemi.com/en/support/license

The license expires after one year and will require reactivation.

You will receive an email within a few minutes with a `.lic` file attached. Run the Gowin IDE and install the license when it prompts you. You'll need to close and re-open the GOWIN IDE if everything was successful.

## Building
Once in the IDE, load `evt1_x2.gprj` project and click on the green recycle-like button icon to run synthesis and PnR. This will take about 5-10 minutes to complete.

## Experimental Tang Primer 20K Dock Port

The `port/tang-primer-20k` branch contains an experimental port for the Sipeed
Tang Primer 20K core board with the Dock expansion board. It targets
`GW2A-LV18PG256C8/I7` and is a separate board integration; its bitstream is not
compatible with the Chromatic's `GW5A-25` FPGA.

See [ROADMAP.md](ROADMAP.md) for the staged implementation and validation plan.

### Hardware-verified status

- Game Boy CPU, PPU, and APU built from the existing Chromatic/MiSTer RTL
- 640x480 HDMI video with a centered 3x-scaled 160x144 Game Boy image
- UART ROM upload with length and CRC32 validation before reset release
- 32 KiB ROM-only images and 64 KiB MBC1 images
- Super Mario Land and Tetris observed running from FPGA BSRAM
- PT8211-compatible stereo output through the Dock 3.5 mm audio jack
- Gowin synthesis, placement, routing, and timing analysis completed with zero
  setup and hold violations

HDMI audio packet transport is under development and has not yet been observed
on hardware. The current verified audio output is the Dock's analog 3.5 mm jack.

### Architecture

The Game Boy itself is largely reused from the original project. The Tang top
level replaces the Chromatic-specific cartridge, LCD, memory, clock, and board
interfaces with:

- a 64 KiB dual-port BSRAM cartridge image
- a small ROM-only/MBC1 mapper
- a 2-bit Game Boy frame buffer and Gowin `OSER10` HDMI output
- a CRC-protected Dock UART loader
- a PT8211 serial DAC interface

The original CPU core exposes a Z80-style internal bus, while only the
cartridge-selected address, data, read, and write cycles reach the Tang
cartridge memory. No copyrighted ROM image or Nintendo boot ROM is included.

### Build

Run the Tang build from the `esp32t` directory with a Gowin installation that
supports `GW2A-18C` and SystemVerilog 2017:

```bash
cd esp32t
gw_sh build_tang_primer_20k_dock_core_smoke.tcl
```

The generated SRAM bitstream is:

```text
esp32t/impl/pnr/tang_primer_20k_dock_core_smoke.fs
```

### Program the Dock

Confirm that the connected device is a `GW2A(R)-18(C)` before programming:

```bash
openFPGALoader --detect \
  --cable ft2232 \
  --ftdi-serial 'FactoryAIOT Pro'

openFPGALoader --write-sram \
  --cable ft2232 \
  --ftdi-serial 'FactoryAIOT Pro' \
  esp32t/impl/pnr/tang_primer_20k_dock_core_smoke.fs
```

### Upload a ROM

The host uploader requires Python and `pyserial`. Use only ROM images that you
are legally permitted to use.

```bash
python3 esp32t/tools/upload_tang_primer_20k_rom.py \
  --port /dev/cu.usbserial-1101 \
  /path/to/game.gb
```

The uploader sends a fixed 64 KiB payload followed by CRC32. A 32 KiB ROM-only
image is padded for transport without changing its original file. The FPGA
responds with `K` only after the complete payload passes CRC validation.

Current limitation: uploading a second ROM while a game is running does not
yet reset the Game Boy core at the start of the transfer. Reload the FPGA SRAM
bitstream before switching games, then upload the new ROM.

### Original cartridge and link-cable interfaces

The original Chromatic connects approximately 30 FPGA signals to a physical
5 V Game Boy cartridge bus. Its cartridge supplies the MBC hardware, so the
Chromatic FPGA does not need to emulate the mapper. The Tang port currently
uses an internal ROM image instead and does not expose a physical cartridge or
link-cable connector.

An external Tang cartridge adapter is feasible using the Dock's unused RGB LCD
and DVP camera connectors:

- RGB LCD connector: 20 FPGA signals
- DVP camera connector: 16 FPGA signals
- required Game Boy cartridge bus: 16 address, 8 bidirectional data, and 5
  control signals
- additional signals can control data direction, translator output enable, and
  cartridge detection

The Game Boy cartridge bus is 5 V and must not be connected directly to Tang
3.3 V GPIO. A suitable adapter needs direction-controlled dual-supply level
translators, for example a 16-bit translator for address, an 8-bit bidirectional
translator for data, and another translator for control signals. Cartridge
power must come from a verified 5 V rail, and cartridges should only be
inserted or removed with power off.

The Game Boy link-cable engine remains present in the reused core, but the Tang
top currently ties its clock and serial inputs high and leaves its outputs
unconnected. A physical link port also requires 5 V level translation and a
bidirectional clock path.

## Flashing
Flashing can be performed using the official [Gowin Programmer](https://www.gowinsemi.com/en/) software or the [`openFPGALoader`](https://github.com/trabucayre/openFPGALoader) utility through the Chromatic's USB interface. The Gowin Programmer requires the installation of the GWU2X device driver.

Note:
1. The Chromatic must be powered on for either tool to detect the FPGA. This means the power switch is in the **ON** position.
2. If using `openFPGALoader`, the tool must be compiled with support for the Gowin GWU2X cable.

### Example Using `openFPGALoader`
**Detect the Chromatic FPGA While Powered On**
```bash
openFPGALoader --detect --cable gwu2x
```

You will see an output similar to:
```
empty
User requested: 6000000 real frequency is 6000000
index 0:
        idcode 0x1281b
        manufacturer Gowin
        family GW5A
        model  GW5A-25
        irlength 8
```

**Flashing the Chromatic**

```bash
openFPGALoader --write-flash --cable gwu2x --reset <file>
```

Here, `<file>` refers to the generated bitstream file. This file can be found at `esp32t/impl/pnr/evt1_x2.fs`.

## Custom Modifications

When modifying the RTL design, please also update the 14-bit FPGA version within [esp32t/src/rtl/BSP/system_monitor.sv] around line 384 (see `version`).

This will ensure you can always using the [ModRetro Update Tool](https://modretro.com/pages/downloads#mrupdater) to restore your Chromatic to the latest official release.

## Issues
Please submit all issues and bug reports through our [Contact Form](https://modretro.com/pages/contact).

## Attributions
- [GOWIN Semiconductor](https://www.gowinsemi.com/en/)
- [MiSTer](https://github.com/MiSTer-devel/Gameboy_MiSTer)

## Special Thanks
- [rayjt9] For their palette improvements to the BootROM.

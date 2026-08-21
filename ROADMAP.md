# Tang Primer 20K Dock Port Roadmap

## Goal

Port the open-source Chromatic Game Boy design to the Sipeed Tang Primer 20K
core board with the Dock expansion board.

The port targets `GW2A-LV18PG256C8/I7`. It is a separate board target, not a
bitstream-compatible replacement for the Chromatic's `GW5A-EV25UG256CC1/I0`.
The original `evt1_x2` target must continue to build without changes to its
behavior.

## Validation policy

Each milestone has a separate validation gate. Passing an earlier gate does
not imply that a later one works.

1. **Build:** synthesis, placement, routing, timing analysis, and bitstream
   generation complete.
2. **Transfer:** the expected `GW2A-18` is detected and the bitstream reaches
   FPGA SRAM successfully.
3. **Storage integrity:** data written through UART or DDR3 reads back with the
   expected length and CRC.
4. **Observed behavior:** HDMI, controls, and audio are checked on real
   hardware.

Keep a known-good BSRAM-only test path while DDR3 is being integrated. A
successful FPGA transfer or ROM upload is not proof that DDR3 byte order,
addressing, or read timing is correct.

## Current status

### Milestone 0 — Board and HDMI bring-up ✅

- [x] Create `port/tang-primer-20k`.
- [x] Add a separate `GW2A-18C` Gowin project and CLI build.
- [x] Add official Dock clock, button, LED, and HDMI pin assignments.
- [x] Generate 126 MHz TMDS serial and 25.2 MHz pixel clocks from 27 MHz.
- [x] Implement a 640×480 TMDS color-bar test pattern.
- [x] Pass synthesis, placement, routing, and timing analysis.
- [x] Detect the connected FPGA as `GW2A(R)-18(C)`.
- [x] Transfer the bitstream to SRAM.
- [x] Observe the HDMI color bars on real hardware.

Measured bring-up utilization:

- Logic: 857 / 20,736 (5%)
- Registers: 161 / 16,173 (<1%)
- OSER10: 4
- rPLL: 1 / 4
- Pixel-clock setup slack: +28.465 ns
- Minimum reported hold slack: +0.228 ns

## Planned milestones

### Milestone 1 — Portable Game Boy core build

Create a Tang-specific integration layer around the existing `gb` core while
keeping Chromatic board logic out of the new top level.

- [x] Identify the minimal Verilog/VHDL source set required by `gb`.
- [x] Generate the Game Boy clock enables from the 27 MHz board clock.
- [x] Replace physical-cartridge signals with an internal cartridge bus.
- [x] Tie off savestate, link-port, IR, palette, and debug features safely.
- [x] Use fast boot or a redistributable boot path; do not add proprietary
      Nintendo boot ROM data to the repository.
- [ ] Add a simulation smoke test for reset release, CPU bus activity, and LCD
      pixel activity.
- [x] Complete a resource-only Gowin build before adding DDR3.

Core smoke build status (Mac Studio, Gowin V1.9.11.03 Education):

- Target: `GW2A-LV18PG256C8/I7`
- Core clock: 13.5 MHz from the 27 MHz oscillator using dedicated `CLKDIV`
- Game Boy clock enable: approximately 4.194304 MHz
- Logic: 3,852 / 20,736 (19%)
- Registers: 1,428 / 16,173 (9%)
- BSRAM: 12 / 46 (27%)
- CLKDIV: 1 / 8 (13%)
- Core-clock Fmax: 18.770 MHz for a 13.500 MHz constraint
- Setup violations: 0
- Hold violations: 0
- Worst reported setup slack: +10.399 ns
- Bitstream SHA-256: `e0fbdf6f785f6280c5e4f1eb8268cb8bd92b863deec38319e720539083a90452`
- SRAM transfer: completed to a detected `GW2A(R)-18(C)` with
  `openFPGALoader` reporting 100% and `DONE`
- Observed diagnostics: LED5 heartbeat, LED4 cartridge reads, and LED3 LCD
  VSYNC all blink on the real Tang Primer 20K core board

The build, transfer, and on-chip diagnostic gates are complete. The observed
LED activity confirms reset release, cartridge reads, and LCD timing on real
hardware. Simulation is still pending.

Completion gate:

- The core fits on GW2A-18 with timing met.
- Reset releases and the core produces cartridge reads and LCD timing in
  simulation or on-chip diagnostics.
- The existing Chromatic project remains unchanged and buildable.

### Milestone 2 — Game Boy video on HDMI

Convert the core's 160×144 LCD stream into the existing 640×480 HDMI output.

- [ ] Capture `lcd_clkena`, `lcd_data`, `lcd_mode`, and `lcd_vsync` into a
      dual-port BSRAM frame buffer.
- [ ] Start with a 15-bit RGB path matching the core output.
- [ ] Display a 3× nearest-neighbor image (480×432) centered in 640×480.
- [ ] Add a diagnostic border and status colors for reset/no-ROM/error states.
- [ ] Confirm stable frame boundaries and clock-domain crossing behavior.

Completion gate:

- A deterministic test frame generated through the Game Boy video adapter is
  visible on real HDMI hardware.
- No tearing, unstable synchronization, or timing violations are observed.

### Milestone 3 — UART ROM loader and BSRAM baseline

Establish a small, integrity-checked ROM path before DDR3 is introduced.

- [ ] Add UART receive on the Dock serial pins.
- [ ] Use a framed or XMODEM-compatible transfer protocol.
- [ ] Report transfer length and CRC32 over UART and LEDs.
- [ ] Load a small test program into BSRAM.
- [ ] Add an explicit ROM-ready signal so the Game Boy remains in reset until
      validation succeeds.
- [ ] Document the host upload command.

Completion gate:

- A small redistributable test ROM uploads with the expected length and CRC.
- The ROM boots from BSRAM and produces an identifiable HDMI test screen.
- Repeated uploads produce identical CRC and behavior.

### Milestone 4 — Dock DDR3 controller

Integrate the onboard 16-bit DDR3 without changing the known-good BSRAM ROM
path.

- [ ] Add the official GW2A-18 DDR3 PHY/controller IP and full Dock pin map.
- [ ] Add a simple native-bus adapter for sequential UART writes and random
      cartridge reads.
- [ ] Run walking-bit, address-line, burst, and full-range memory tests.
- [ ] Compare normal, byte-swapped, word-swapped, and burst-reversed readback
      CRCs when diagnosing ordering errors.
- [ ] Expose calibration, test, CRC, and timeout status on LEDs and UART.
- [ ] Keep the BSRAM ROM as a selectable control build.

Completion gate:

- DDR3 calibration succeeds after every tested power cycle.
- Written ROM bytes read back with the exact expected CRC.
- Random reads across burst boundaries match the uploaded file.
- A DDR3 failure cannot release the Game Boy from reset silently.

### Milestone 5 — Cartridge mapper and save RAM

Implement the cartridge behavior that the Chromatic normally obtains from a
physical cartridge.

- [ ] Parse cartridge header fields after upload.
- [ ] Support ROM-only cartridges first.
- [ ] Add MBC1.
- [ ] Add MBC3 and RTC policy.
- [ ] Add MBC5.
- [ ] Map cartridge RAM and verify read/write behavior.
- [ ] Define save import/export over UART before enabling persistent writes.

Completion gate:

- Mapper-specific bank-switch tests pass.
- Selected test ROMs run beyond their title screens.
- Save RAM round-trips without corruption.

### Milestone 6 — Controls

Use a staged input path so core validation is not blocked by a complete USB
stack.

- [ ] Add a UART command input for automated A/B/Start/Select/D-pad testing.
- [ ] Decide the final physical input path:
  - USB HID gamepad through the Dock ULPI PHY, or
  - an external GPIO controller/header adapter.
- [ ] Add synchronization and debounce logic.
- [ ] Verify opposite-direction and diagonal behavior.
- [ ] Document the selected controller mapping.

Completion gate:

- All eight Game Boy controls are observed in a controller test ROM.
- No stuck or phantom inputs occur during a ten-minute hardware test.

### Milestone 7 — Audio

- [ ] Connect the core's signed left/right PCM output to the Dock audio path.
- [ ] Implement the required I2S or serial-DAC clocks and sample formatting.
- [ ] Add mute-on-reset and mute-on-ROM-load behavior.
- [ ] Verify left/right channel order, DC offset, clipping, and idle noise.
- [ ] Compare output against a known-good emulator or hardware capture.

Completion gate:

- Both channels are audible and correctly ordered.
- A frequency/sweep test ROM produces the expected measured output.
- Game audio remains stable while DDR3 and HDMI are active.

### Milestone 8 — Compatibility and release

- [ ] Build a test matrix covering DMG and CGB modes plus ROM-only, MBC1,
      MBC3, and MBC5 cartridges.
- [ ] Record ROM hash, mapper, observed result, and known issues without
      committing copyrighted ROM images.
- [ ] Run repeated cold-boot, reset, ROM-upload, and long-duration tests.
- [ ] Track final resource use and timing margins.
- [ ] Add Tang Primer build/program/upload instructions to the README.
- [ ] Produce a tagged experimental release with a generated `.fs` file and
      known-limitations list.

Completion gate:

- The documented build is reproducible from a clean checkout.
- The generated bitstream is verified on the exact Tang Primer 20K Dock.
- At least one DMG and one CGB title complete a meaningful gameplay test with
  working video, input, and audio.

## Build and SRAM transfer

Build from the `esp32t` directory with Gowin's command-line tool:

```bash
gw_sh build_tang_primer_20k_dock.tcl
```

Build the Game Boy core activity smoke target with:

```bash
gw_sh build_tang_primer_20k_dock_core_smoke.tcl
```

Always detect the connected FPGA before programming:

```bash
openFPGALoader --detect \
  --cable ft2232 \
  --ftdi-serial "FactoryAIOT Pro"
```

Expected device:

```text
family GW2A
model  GW2A(R)-18(C)
```

Use SRAM while developing so power cycling restores the previous state:

```bash
openFPGALoader --write-sram \
  --cable ft2232 \
  --ftdi-serial "FactoryAIOT Pro" \
  impl/pnr/tang_primer_20k_dock.fs
```

Do not use flash programming until the SRAM build has passed the relevant
hardware validation gates.

## Main risks

- **Device-family differences:** GW5A PLL, ADC, USB, and encrypted IP cannot be
  assumed to work on GW2A.
- **Logic and BSRAM capacity:** the 20K device may require optional Chromatic
  features, savestates, overlays, or USB video to remain disabled.
- **DDR3 ordering and latency:** successful calibration and upload do not prove
  correct random cartridge reads; CRC and boundary tests are mandatory.
- **Clock-domain crossings:** Game Boy, DDR3, UART, audio, pixel, and TMDS
  domains require explicit synchronization.
- **ROM licensing:** test infrastructure must not add commercial boot ROMs or
  game images to the repository.
- **Hardware validation:** build and transfer results must not be reported as
  observed video, input, or audio success.

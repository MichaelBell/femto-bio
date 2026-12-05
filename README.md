# FemtoRV based IO processor

This is an implementation similar to the [Baochip BIO](https://www.bunniestudios.com/blog/2026/bio-the-bao-i-o-coprocessor/).

The idea is to make something small that is suitable for integration with a larger core on modest FPGAs or open source silicon processes (e.g. gf180mcu).

## Overview

The BIO core is a small RISC-V core with a small dedicated RAM for instructions and local data.  Configuration registers and the instruction RAM are accessible through an APB interface.

Optionally, the core can also access the SoC's main address space via an APB interface.  This allows the BIO to be used for data processing unrelated to IO.  This is not yet implemented.

The default configuration is 2kB RAM per core.

Up to 32 GPIOs can be controlled.

The IO core is based on RV32E, using a heavily modified FemtoRV quark bicycle core, plus Zbkb extension, with the following quirks:
- Registers x0-x15 are implemented as normal.  This allows a regular RV32E toolchain to be used to compile programs.
- Registers x16-x31 are implemented to match [Baochip 1x BIO](https://baochip.github.io/baochip-1x/ch02-00-bio-overview.html#design-of-the-bio).

## Config registers

| Register | Address | Description |
| -------- | ------- | ----------- |
| CTRL     | 0x00 (RW) | Bits 3-0 enable BIO cores.  Core is reset when bit is 0. |
| CONFIG   | 0x04 (R)  | BIO configuration 31-16: RAM size, 15-8: Num cores, 7-0: Version (128). |
| FLEVEL   | 0x0C (R)  | FIFO levels in 15-12, 11-8, 7-4, 3-0 for FIFOS 3-0. |
| FIFO_TX0 | 0x10 (W)  | Write (push) FIFO 0 |
| FIFO_TX1 | 0x14 (W)  | Write (push) FIFO 1 |
| FIFO_TX2 | 0x18 (W)  | Write (push) FIFO 2 |
| FIFO_TX3 | 0x1C (W)  | Write (push) FIFO 3 |
| FIFO_RX0 | 0x20 (R)  | Read (pop) FIFO 0 |
| FIFO_RX1 | 0x24 (R)  | Read (pop) FIFO 1 |
| FIFO_RX2 | 0x28 (R)  | Read (pop) FIFO 2 |
| FIFO_RX3 | 0x2C (R)  | Read (pop) FIFO 3 |
| EVENT_SET| 0x38 (W)  | 1 bits set the corresponding event bit (23-0). |
| EVENT_CLR| 0x3C (W)  | 1 bits clear the corresponding event bit (23-0). |
| EVENT_STATUS | 0x40 (R) | Read event status |
| EXTCLOCK | 0x44 (RW) | Select an external GPIO as the quantum source for each core. |
| QDIV0    | 0x50 (RW) | Quantum divider for BIO core 0. Bits 31-16 are the integer part, 15-8 are fractional. 7-0 are unused. |
| QDIV1    | 0x54 (RW) | Quantum divider for BIO core 1. Bits 31-16 are the integer part, 15-8 are fractional. 7-0 are unused. |
| QDIV2    | 0x58 (RW) | Quantum divider for BIO core 2. Bits 31-16 are the integer part, 15-8 are fractional. 7-0 are unused. |
| QDIV3    | 0x5C (RW) | Quantum divider for BIO core 3. Bits 31-16 are the integer part, 15-8 are fractional. 7-0 are unused. |

Event status bits 31-24 are not configurable as in Baochip BIO, they flag FIFO full (31, 29, 27, 25) and empty (30, 28, 26, 24) for FIFOs 3-0.

### External quantum

In `EXTCLOCK`, bits [3:0] select the source for cores 3 through 0. A set bit selects the external GPIO and a clear bit selects the core's `QDIV` divider. The GPIO indices for cores 0 through 3 occupy [8:4], [13:9], [18:14] and [23:19].

Each core synchronizes its selected `gpio_in` pin to `clk` and generates a quantum pulse on each rising edge. The high and low phases must be long enough to be sampled by `clk`.

## APB memory map

Each present core has an 8 KiB program RAM window starting at `0x8000 + 0x2000 * core_id`. If the configured RAM is smaller than 8 KiB, its contents repeat throughout the window. For example, the default 2 KiB RAM repeats four times per core.

Accesses to unlisted register addresses, or registers and RAM windows for absent cores complete with `PREADY` and `PSLVERR` high.

Reads of mapped write-only registers return zero and writes to mapped read-only registers are ignored. These accesses complete successfully.

## Core disable

A BIO core is reset when the enable bit is cleared.  This resets PC and the cycle count to 0, and clears GPIO and event masks.  Regular CPU registers are not necessarily cleared.

The program memory, and the FIFO and GPIO state that is shared between the cores are not reset when cores are disabled.

Pending register writes may be interrupted when a core is disabled, pending stores complete before the core is disabled.  This means you should wait for a minimum of 4 cycles between disabling a core and re-enabling it.

## GPIO

The GPIO behaviour is limited to simply setting output and output enable. More advanced control such as inversion, as well as synchronization of the inputs read by `x21`, is expected to be done outside of this implementation, as these functions can be shared with other hardware peripherals.

The external quantum path does synchronizes its selected input.

## FPGA SPI test harness

Build the ECP5 bitstream with `make -C fpga` and run the SPI regression with `make -C test test_spi`. The SPI bridge adapts the [TinyQV peripheral test harness](https://github.com/TinyTapeout/tinyqv-full-peripheral-template/tree/main/src/test_harness).

| Pin | SPI signal |
| --- | --- |
| `uio[0]` | MISO, driven while selected and out of reset |
| `uio[1]` | CS, active low |
| `uio[2]` | SCK |
| `uio[3]` | MOSI |

`uio[7:4]` carry BIO GPIOs 15–12. GPIO inputs 11–8 read as zero.

Use SPI mode 0, MSB first, at up to 1 MHz with the 24 MHz board clock. Keep CS high while idle and allow at least half an SCK period between asserting CS and clocking the first bit, and between deasserting CS and starting another frame.

Hold CS low for two 32-bit words. The first word is the command, with bit 31 set for a write and clear for a read. Bits 15–0 carry the APB byte address. Bits 30–16 are ignored. Use word-aligned addresses for 32-bit transfers.

- For a write, send the data as the second word. Keep CS low through the final falling edge of SCK. MISO stays low during the frame.
- For a read, send a dummy second word on MOSI and clock the APB result out of MISO. An APB error returns zero.

For example, send `00 00 00 04  00 00 00 00` to read `CONFIG`. The last four bytes received are `08 00 02 80` on the default build. Both cores start disabled after reset. Load program words through the [APB RAM windows](#apb-memory-map), then write the core enable bits to `CTRL`.

The default FPGA bitstream preloads `blink`. At startup, blink waits for two words from FIFO 0. Write a positive loop count for each half-period and then a BIO GPIO pin number (0–31) to `FIFO_TX0`. The on-device test (`make -C fpga run`) queues a count of 500,000 and GPIO 31, which drives the board LED, then enables core 0.

# Credits

[bunnie](https://github.com/bunnie) for the original BIO implementation.  The [original implementation](https://github.com/baochip/baochip-1x/tree/main/rtl/modules/bio_bdma/rtl) has been used for inspiration, and in a few cases copied directly (modules where this happened retain their copyright notice).

[Bruno Levy](https://github.com/BrunoLevy/) for the original FemtoRV implmentation and great learning materials.

Codex has also been used to review and make fixes to the implementation, and to write tests.  The majority of the implementation is hand authored by [Mike Bell](https://github.com/MichaelBell/).

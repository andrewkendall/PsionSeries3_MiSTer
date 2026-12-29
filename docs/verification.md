# Verification

Four kinds of evidence, from the smallest part to the whole machine. There are no
ROM files in this repository, only pictures of the screen and, for reading menus in
them, the shapes of the letters. Everything below except the first section needs
your own ROM files.

## 1. Simulation

`sim/build.sh check` runs all of these; on GitHub nothing is built unless they pass.
The three CPU benches need the recordings (`sim/fetch_v20_tests.sh`). Without them a
local check says so and leaves those three out; on GitHub that is a failure.

| Bench | What it checks |
|---|---|
| `lint` | Verilator lint of the three builds; every source file is in `files.qip` |
| `v20` | The CPU against [recordings of a real NEC V20](https://github.com/SingleStepTests/v20): registers, defined flags, memory writes and I/O of the instructions in [`v20_opcodes.txt`](../sim/v20_opcodes.txt). `POLL`, `HLT` and the undefined opcodes have no recordings |
| `v20irq` | The same instructions with an interrupt or NMI arriving at a random moment. Left out: `PUSHF`, `POPF`, `IRET`, `CLI`, `STI`, everything that changes `SS`, and cases where the handler would overwrite recorded memory |
| `v20trap` | The same instructions single-stepped; order of NMI, INT and single-step. Left out as well: software interrupts and loads of segment registers; `STI` is in |
| `sdram` | Command spacing, refresh and read capture of the SDRAM controller at both clocks, over the range of chip and board delays |
| `memtest`, `memreal`, `memrealmx` | The memory arbiter on a simple model and on the real controller with a pin-level chip |
| `dma` | Restoring and saving `.sav` files and packs: missing, short, odd-sized and read-only files, replacement in mid-transfer |
| `top` | The complete `Psion.sv` with MiSTer's side modelled: ROM and save loading, *Save RAM to .sav*, packs written when the menu opens, damaged ROM files, loss of PLL lock |
| `asic` | Timers, interrupts, clock, sound FIFO and RAM decoding of ASIC1 and ASIC9 |
| `ssd`, `condor` | Packs and the serial chip of the 3c |
| `keyboard`, `codec` | Key matrix, sound decoding and mixing |

## 2. Whole-machine simulation

`sim/build.sh psion`, `psion3` and `psionmx` build a simulator of the full machine
with the memory controller. It runs a real ROM, given on its command line:

```sh
psion_sim --rom oak_v5.20f_eng.bin --profile 3c --frames 2400 --shot 2399:screen.ppm
```

Profiles are `3a`, `3a2`, `pb2` and `3c`, `3mx` with `psionmx`, and `s3`, `s3s` and
`pb` with `psion3`. The line `done:` counts instructions with the prefix `0F` that the
CPU does not have (`bad0f`): none in the first 36 seconds of any of the eight
machines, which is as far as the System screen, or the choice of language.

## 3. MAME

The same key presses are played into MAME and into the core on a MiSTer, for
every application of every ROM version, and the pictures compared. The step
files are in [`test/steps`](../test/steps); [`test/README.md`](../test/README.md)
explains the commands.

## 4. MiSTer

The pictures in [applications.md](applications.md) are captured from the core
running on a DE10-Nano, by the same run.

## Timing

The build fails if any path misses timing in any corner, or if the SDRAM input
registers are not the ones the constraints were written for
([`Psion.sdc`](../Psion.sdc), [`test/report_timing.tcl`](../test/report_timing.tcl)).
[`test/check_timing.py`](../test/check_timing.py) wants a finished report with every
slack in all four corners; anything missing counts as a failure.

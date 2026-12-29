# Verification

The four verification methods cover individual components and the complete machine.
The repository contains no ROM files. It contains screenshots and the letter shapes that the tests use to read menus in the screenshots.
You need your own ROM files for the checks in sections 2, 3 and 4.

## 1. Simulation

`sim/build.sh check` runs the checks in the table. The GitHub workflow builds the projects only if all checks pass.
The three CPU test benches require the recordings from `sim/fetch_v20_tests.sh`.
If the recordings are missing, a local run reports this and skips the three CPU tests.
On GitHub, missing recordings cause the check to fail.

| Bench | What it checks |
|---|---|
| `lint` | Verilator runs lint checks on all three builds. The bench also checks that `files.qip` lists every source file. |
| `v20` | The bench compares CPU behaviour with [recordings of a real NEC V20](https://github.com/SingleStepTests/v20) for the instructions in [`v20_opcodes.txt`](../sim/v20_opcodes.txt). It checks registers, defined flags, memory writes and I/O. The recordings exclude `POLL`, `HLT` and undefined opcodes. |
| `v20irq` | The bench tests the `v20` instructions with an interrupt or NMI at a random time. It excludes `PUSHF`, `POPF`, `IRET`, `CLI`, `STI` and all instructions that change `SS`. It also excludes cases in which the handler would overwrite recorded memory. |
| `v20trap` | The bench runs the `v20` instructions in single-step mode. It checks the order of NMI, INT and single-step events. It applies the `v20irq` exclusions except for `STI`. It also excludes software interrupts and instructions that load segment registers. |
| `sdram` | The bench checks command spacing, refresh and read capture in the SDRAM controller. It tests both clocks across the range of chip and board delays. |
| `memtest`, `memreal`, `memrealmx` | The benches test the memory arbiter with a simple model. They also test it with the actual controller and a pin-level model of the chip. |
| `dma` | The bench tests how the core restores and saves `.sav` files and packs. The tests include missing, short, odd-sized and read-only files. The bench also tests file replacement during a transfer. |
| `top` | The bench tests the complete `Psion.sv` with a model of the MiSTer side. It checks how the core loads ROMs and saved data. It tests *Save RAM to .sav* and checks that the core writes packs when the menu opens. It also tests damaged ROM files and loss of PLL lock. |
| `asic` | Timers, interrupts, clock, sound FIFO and RAM decoding of ASIC1 and ASIC9 |
| `ssd`, `condor` | Packs and the serial chip of the 3c |
| `keyboard`, `codec` | Key matrix, sound decoding and mixing |

## 2. Whole-machine simulation

Use `sim/build.sh psion`, `sim/build.sh psion3` or `sim/build.sh psionmx` to build a simulator of the complete machine.
The simulator includes the memory controller. Specify a real ROM on the command line.

```sh
psion_sim --rom oak_v5.20f_eng.bin --profile 3c --frames 2400 --shot 2399:screen.ppm
```

The `psion` profiles are `3a`, `3a2`, `pb2` and `3c`. The `psionmx` profile is `3mx`.
The `psion3` profiles are `s3`, `s3s` and `pb`.

On the `done:` line, `bad0f` counts instructions with the `0F` prefix that the CPU does not support.
The count was zero for the first 36 seconds on each of the eight machines.
In that time, each machine reached the System screen or the language selection screen.

## 3. MAME

The tests send the same key presses to MAME and to the core on a MiSTer.
They compare the screenshots for every application in every ROM version.
The [`test/steps`](../test/steps) folder contains the step files.
[`test/README.md`](../test/README.md) explains the commands.

## 4. MiSTer

The same test run captures the screenshots in [applications.md](applications.md) from the core on a DE10-Nano.

## Timing

The build fails if any path misses its timing requirements in any corner.
It also fails if the SDRAM input registers differ from the registers that the constraints target.
See [`Psion.sdc`](../Psion.sdc) and [`test/report_timing.tcl`](../test/report_timing.tcl).
[`test/check_timing.py`](../test/check_timing.py) requires a complete report with every slack value for all four corners.
The check fails if any information is missing.

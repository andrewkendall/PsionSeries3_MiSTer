# Verification

The five verification methods cover individual components and the complete machine.
The repository contains no ROM files. It contains screenshots and the letter shapes that the tests use to read menus in the screenshots.
You need your own ROM files for the checks in sections 2 to 5.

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
"${PSION_BUILD_DIR:-/tmp/psionbuild}/sim/obj_psion/psion_sim" --rom oak_v5.20f_eng.bin --profile 3c --frames 2400 --shot 2399:screen.ppm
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

## 5. Software on SSD packs

23 programs from 17 SSD packs were installed and opened on a MiSTer. The tests include games, dictionaries and route planners.
[Setup](setup.md#3-add-software) shows the packs.

This test found a fault that the ROM applications do not show. The core stopped a program that wrote to the first word of its own
memory. Because of this fault, Scrabble stopped with `Exit number 60` at the start of a new game. MAME 0.289 has the same fault.
All ROM versions put a marker in this word to find incorrect writes. Thus, the original hardware must permit the write.
The release contains the correction, and `sim/build.sh asic` tests it.

## Release files

The screenshots of the ROM applications come from the build before this correction, commit 7d12eab.
The correction in commit dbd01c0 is the only change to the hardware description between the two builds.
The release files come from commit dbd01c0. These tests used the release files on a MiSTer:

* The [setup procedure](setup.md), with the ZIP file of the release
* The start of each launcher
* All 23 programs on SSD packs
* The selection of an SSD pack from the core menu after the Psion started
* All tests of Series 3 version 1.77F, with the ROM image from [models.md](models.md#series-3-version-177f)

## Processor speed

This OPL program counts loops for 10 seconds. The first loop does arithmetic. The second loop also draws a filled rectangle.
We ran it on the release files on a MiSTer and in MAME 0.289.

```
PROC x:
local n,m,k%,s%
k%=0
s%=second
do
if second<>s%
s%=second
k%=k%+1
if k%=1
n=0
endif
endif
n=n+1
until k%=11
m=n
k%=0
s%=second
do
if second<>s%
s%=second
k%=k%+1
if k%=1
n=0
endif
endif
gat 9,9
gfill 200,60,2
n=n+1
until k%=11
cls
print m,n
get
ENDP
```

| Machine | Arithmetic, core | Arithmetic, MAME | Drawing, core | Drawing, MAME | Core compared with MAME |
|---|--:|--:|--:|--:|---|
| Series 3, 1.91F English | 2837 | 2107 | 459 | 326 | 135% and 141% |
| Series 3a, 3.22F English | 3793 | 4464 | 604 | 671 | 85% and 90% |
| Series 3c, 5.20F English | 3792 | 4508 | 599 | 667 | 84% and 90% |
| Series 3mx, 6.16F English | 6343 | 16385 | 979 | 2425 | 39% and 40% |

MAME does not model every delay of the original machines. If you have an original machine, you can run the program and open an issue with your result.

## Timing

The build fails if any path misses its timing requirements in any corner.
It also fails if the SDRAM input registers differ from the registers that the constraints target.
See [`Psion.sdc`](../Psion.sdc) and [`test/report_timing.tcl`](../test/report_timing.tcl).
[`test/check_timing.py`](../test/check_timing.py) requires a complete report with every slack value for all four corners.
The check fails if any information is missing.

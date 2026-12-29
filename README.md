# [Psion Series 3](https://en.wikipedia.org/wiki/Psion_Series_3) for [MiSTer Platform](https://github.com/MiSTer-devel/Main_MiSTer/wiki)

FPGA implementation of the Psion Series 3 family of pocket computers: Series 3
(1991), 3s, 3a, 3c and 3mx, and the Acorn Pocket Book and Pocket Book II. It runs
the original EPOC16 ROMs.

<!-- pictures: added from the hardware test run -->

## Documentation

| | |
|---|---|
| [Every system, application and screen](docs/applications.md) | pictures from the hardware test run |
| [Models and firmware](docs/models.md) | ROM files, versions, differences |
| [Keyboard](docs/keyboard.md) | Psion keys on a PC keyboard, other languages |
| [Limitations](docs/limitations.md) | what is not implemented |
| [Verification](docs/verification.md) | how it was tested, and the results |
| [Credits](CREDITS.md) | sources and licences |

## Hardware

DE10-Nano with an SDRAM module of 32 MB or more, and a keyboard.

## Installation

Unpack the zip of the [latest release](https://github.com/andrewkendall/PsionSeries3_MiSTer/releases/latest)
onto the SD card, or copy the files yourself:

| From `releases/` | To the SD card |
|---|---|
| `Psion_YYYYMMDD.rbf`, `PsionClassic_YYYYMMDD.rbf`, `PsionMX_YYYYMMDD.rbf` | `_Computer/` |
| `*.mgl` | `_Computer/` |
| `../profiles/` (the folder) | `games/Psion3/`, `games/Psion3a/` and `games/Psion3mx/` |

ROMs are not included. Put them in the folder of their machine:

| Folder | Machines |
|---|---|
| `games/Psion3/` | Series 3, 3s, Pocket Book |
| `games/Psion3a/` | Series 3a, Pocket Book II, Series 3c |
| `games/Psion3mx/` | Series 3mx |

File names and checksums are in [docs/models.md](docs/models.md). Then start one of
the **Psion** entries under **Computer**; each one expects the ROM of its name.

A ROM can also be loaded from the menu of the core. Choose its **Machine** first:
Auto tells the two sizes of Series 3a ROM apart, and nothing else. After another
machine set it back to Auto, or a Series 3a starts with the RAM or chips of the other one.
The core runs a ROM only when all of it has arrived.

Until the Psion's own screen appears, the picture is one plain colour:

| Colour | Meaning |
|---|---|
| Blue | No ROM has been loaded. Normal for a few seconds after the start; if it stays, the ROM is missing, has another name or is not complete |
| Grey | The machine is held in reset while a file loads |
| Red | The clock of the core has not started. This is a fault |

[`releases/MiSTer.ini-section.txt`](releases/MiSTer.ini-section.txt) has optional
video settings.

## Saving

A Psion keeps its documents in battery-backed RAM. On MiSTer:

* **Save RAM to .sav** in the menu writes the RAM to `saves/<core>/<rom>.sav`. It
  is loaded again the next time this ROM starts. Documents are lost if you do not
  save before you leave the core.
* Close your documents before you save (Psion+X in most applications). Loading a
  `.sav` restarts the machine like a reset: files come back, open applications do
  not.
* Without a `.sav` the machine starts as new.
* SSD images are written by themselves, a moment after the Psion changes them
  and at once when the menu opens. The user and disk LEDs are lit until that is done.

## SSD packs

Slots A and B take flat images of 64 KB, 128 KB, 256 KB, 512 KB, 1, 2, 4 or 8 MB.
An image that starts with the bytes `A5 F1` is a Flash pack and is read-only. Any
other is a RAM pack; an empty file of the right size can be formatted by the Psion with
*Format disk* in the *Disk* menu of the System screen.

## Menu

| Entry | Values |
|---|---|
| Load ROM | `.rom`, `.bin`; also mounts its `.sav` |
| Load machine profile | used by the launchers |
| Mount SSD A, B | `.ssd`, `.bin`, `.rom` |
| Machine | Auto, or one of the machines of this bitstream; changing it resets. `PsionMX` has only one and no such entry |
| LCD Colour | Authentic, Paper White, Green, Amber |
| LCD Grid | Off, Subtle, Medium, Strong |
| Aspect Ratio | Original (3:1), Full Screen, two custom ones |
| Scanlines | Off, On |
| Save RAM to .sav | see above |
| Reset | restarts the machine; the RAM is kept |

## Building

Quartus 17.0.2, one project for each bitstream:

```sh
quartus_sh --flow compile Psion
quartus_sh --flow compile PsionClassic
quartus_sh --flow compile PsionMX
```

`.github/workflows/build.yml` does the same on GitHub, after running
`sim/build.sh check`. See [docs/verification.md](docs/verification.md).

## Licence

GPL-3.0. See [LICENSE](LICENSE) and [CREDITS.md](CREDITS.md).

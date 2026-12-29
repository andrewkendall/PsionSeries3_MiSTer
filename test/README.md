# Screen tests

Every menu entry of every application of every ROM is opened on a real MiSTer
and in MAME with the same keys, and the pictures are compared. The pictures are
also the guide in [docs/applications.md](../docs/applications.md).

| File | Purpose |
|---|---|
| `psirun.py` | runs everything; `--help` lists the commands |
| `steps/<version>/<application>.<n>.steps` | one cold start each: keys, `~seconds`, `@picture` |
| `misterctl.py` | plays step files on the MiSTer: keyboard, core loading, screenshots |
| `mame/walk.lua`, `apps.lua` | finds the menus of an application and writes its step files |
| `mame/play.lua` | plays a step file in MAME |
| `screen.py` | compares pictures as LCD grey levels |
| `menus.py`, `font.json` | read titles and entries from a picture of a menu |
| `guide.py` | writes `docs/applications.md` and `docs/screens/` from the hardware run: all versions, or those named |
| `verify_roms.py`, `rom_manifest.json` | check ROM files |
| `report_timing.tcl`, `check_timing.py` | timing report of a Quartus build, and whether it is complete and met |

```sh
export PSION_ROMS=/path/to/roms MAME_ROMS=/path/to/mame/roms
export PSION_RESULTS=/path/to/results MISTER_HOST=... MISTER_PASSWORD=...
mkdir rbf; cp output_files/Psion.rbf output_files/mx/PsionMX.rbf output_files/classic/PsionClassic.rbf rbf/
python3 test/psirun.py hw --rbf rbf               # all versions; or name some: s3a-340-eng 's3c-*/word'
python3 test/psirun.py mame
python3 test/psirun.py compare
python3 test/guide.py hw rbf
python3 test/psirun.py tidy
```

The MiSTer run uses its own copies of the core and the ROM (`PsionTest`,
`psiontest.*`) and leaves nothing behind after `tidy`. It needs `sshpass`.
The step files hold no ROM data. A result counts only for the bitstream and the step
file it was played with; `hw` plays again whatever does not match.

## Packs

A case called `pack` starts with a blank 128K RAM pack in drive A: format it, copy
a document to it, open it from there, change it, open it again. `compare` also
reads the files off both packs and expects the same contents.

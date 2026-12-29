# Screen tests

The tests use the same keys on a MiSTer and in MAME.
For each ROM, the tests open all menu entries in each application and compare the screenshots.
The [guide](../docs/applications.md) uses the MiSTer screenshots.

| File | Purpose |
|---|---|
| `psirun.py` | The script runs all the screen tests. `--help` lists the commands. |
| `steps/<version>/<application>.<n>.steps` | Each file specifies the keys, `~seconds` and `@picture` for one cold start. |
| `misterctl.py` | The script runs step files on the MiSTer. It controls the keyboard, loads the core and captures screenshots. |
| `mame/walk.lua`, `apps.lua` | find the menus of an application and write its step files |
| `mame/play.lua` | runs a step file in MAME |
| `screen.py` | compares screenshots by LCD grey level |
| `menus.py`, `font.json` | read menu titles and entries from a screenshot |
| `guide.py` | The script generates `docs/applications.md` and `docs/screens/` from the hardware test results. It includes all versions or only the versions you specify. |
| `verify_roms.py`, `rom_manifest.json` | check ROM files |
| `report_timing.tcl`, `check_timing.py` | The scripts generate the timing report for a Quartus build. They check that the report is complete and that the build meets the timing requirements. |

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

The MiSTer tests require `sshpass`. They use separate copies of the core and the ROM (`PsionTest`, `psiontest.*`).
`tidy` removes all the files that the tests put on the MiSTer.
The step files contain no ROM data. A result is valid only for the bitstream and step file that the test used.
If either file differs, `hw` repeats the test.

## Packs

The `pack` test starts with a blank 128K RAM pack in drive A.
The test formats the pack and copies a document to it.
It opens the document from the pack and changes it. It then opens the document again.
`compare` also reads the files from both packs and checks that their contents match.

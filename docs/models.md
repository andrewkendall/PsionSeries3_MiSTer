# Models and firmware

The table lists the machines and hardware specifications for each of the three bitstreams.

| | `PsionClassic` | `Psion` | `PsionMX` |
|---|---|---|---|
| Machines | Series 3, 3s, Pocket Book | Series 3a, Pocket Book II, Series 3c | Series 3mx |
| CPU | V30H, 3.84 MHz | V30H, 7.68 MHz | V30MX, 27.648 MHz |
| Chips | ASIC1, ASIC2 | ASIC9 | ASIC9MX |
| LCD | 240x80 | 480x160, black, grey and white | 480x160, 3 greys |
| RAM | 256 KB | 512 KB, 1 MB or 2 MB | 2 MB |
| ROM | 512 KB | 1 MB or 2 MB | 2 MB |
| Core name (folders in `games/` and `saves/`) | `Psion3` | `Psion3a` | `Psion3mx` |

## ROM files

The repository does not include ROMs. The ROM files have the same names as in the MAME sets.
The launchers require these exact file names in the core's `games/` folder.
The `releases/` folder contains a launcher for each version.

| Machine | Folder | File | Version | Size | CRC32 |
|---|---|---|---|---:|---|
| Series 3 | `Psion3` | `s3_v1.91f_multi.bin` | 1.91F English, French, German, Spanish, Italian | 524288 | `2D6846D8` |
| Series 3 | `Psion3` | `s3_v1.80f_multi.bin` | 1.80F English, French, German, Italian | 524288 | `E30CC1AB` |
| Series 3 | `Psion3` | `3504-3002-01_19-11-91v1.77f_eng.bin` | 1.77F English, first chip | 131072 | `73BA99FA` |
| Series 3 | `Psion3` | `3504-3001-01_19-11-91v1.77f_eng.bin` | 1.77F English, second chip | 262144 | `E868C250` |
| Series 3s | `Psion3` | `s3_v1.91f_eng.bin` | 1.91F English | 524288 | `8B4CFA7A` |
| Pocket Book | `Psion3` | `pb_v1.91f_acn.bin` | 1.91F Acorn | 524288 | `875A804B` |
| Pocket Book | `Psion3` | `acspell.bin` | Acorn Spell card, slot A | 524288 | `2E55032A` |
| Series 3a | `Psion3a` | `s3a_v3.22f_eng.bin` | 3.22F English, 512 KB RAM | 1048576 | `FAFA3820` |
| Series 3a 2M | `Psion3a` | `s3a_v3.40f_eng.bin` | 3.40F English | 2097152 | `F0ADF12C` |
| Series 3a 2M | `Psion3a` | `s3a_v3.40f_usa.bin` | 3.40F US | 2097152 | `6028294B` |
| Series 3a 2M | `Psion3a` | `s3a_v3.40f_ita.bin` | 3.40F Italian | 2097152 | `0E54DF7B` |
| Series 3a 2M | `Psion3a` | `s3a_v3.41f_deu.bin` | 3.41F German | 2097152 | `1F21CB0A` |
| Series 3a 2M | `Psion3a` | `s3a_v3.43f_rus.bin` | 3.43F Russian | 2097152 | `ADA4DA36` |
| Pocket Book II | `Psion3a` | `pb2_v1.30f_acn.bin` | 1.30F Acorn, 1 MB RAM | 2097152 | `D7BA3A50` |
| Series 3c | `Psion3a` | `oak_v5.20f_eng.bin` | 5.20F English | 2097152 | `D8E672CA` |
| Series 3mx | `Psion3mx` | `maple_v6.16f_uk.bin` | 6.16F UK | 2097152 | `10011D9D` |
| Series 3mx | `Psion3mx` | `maple_v6.17f_nl.bin` | 6.17F Dutch | 2097152 | `900752C8` |
| Series 3mx | `Psion3mx` | `maple_v6.20f_fre.bin` | 6.20F French | 2097152 | `B4FC57F4` |

`python3 test/verify_roms.py FOLDER` compares file sizes and checksums in a folder with the values in the table.
MAME lists the German Series 3c ROM (`oak_v5.23f_deu.bin`, 2097152 bytes, CRC32 `3B53F7E8`).
The tests did not include this ROM because no copy was available.
It should load in the same way as the English ROM.

### Series 3 version 1.77F

Psion supplied this version on two chips. The core loads a single 512 KB file.
In the machine, the first chip appears two times. Use these commands to create the file.

```sh
( cat 3504-3002-01_19-11-91v1.77f_eng.bin
  cat 3504-3002-01_19-11-91v1.77f_eng.bin
  cat 3504-3001-01_19-11-91v1.77f_eng.bin ) > s3_v1.77f_eng.bin
```

The size of the file is 524288 bytes and its CRC32 is `E182042D`.

## Differences between the machines

* The **Series 3** (1991), **Series 3s** and Acorn **Pocket Book** (1992) use a V30H processor.
  They use ASIC1 for the display, memory and timers. They use ASIC2 for the keyboard and packs.
  ROMs with multiple languages prompt you to select a language on first use.
* The **Series 3a** (1993) and Acorn **Pocket Book II** use ASIC9 for the display, memory, timers, keyboard and packs.
  ASIC9 supports paged memory, a two-plane display and digital sound.
  Later models have 2 MB ROMs. The English 2 MB ROMs include Spell. In the Series 3a, 3c and 3mx, they also include Patience.
* The **Series 3c** (1996) adds the Condor serial chip, Jotter and a new system screen.
* The **Series 3mx** (1998) is a version of the Series 3c.
  The processor clock of the original machine is nearly four times as fast as that of the Series 3c. The core does not reach this speed. See [Limitations](limitations.md).

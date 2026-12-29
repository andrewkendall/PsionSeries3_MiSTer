# Models and firmware

Three bitstreams cover the family.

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

ROMs are not included. The names are those of the MAME sets; the launchers
expect them unchanged in the core's `games/` folder. Each version has a launcher in
`releases/`.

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

`python3 test/verify_roms.py FOLDER` checks a folder against these sizes and
checksums. The German Series 3c ROM (`oak_v5.23f_deu.bin`, 2097152 bytes, CRC32
`3B53F7E8`) is known to MAME; no copy was available, so it is not tested. It should
load like the English one.

### Series 3 version 1.77F

This version shipped on two chips. The core loads one 512 KB file, made like this:

```sh
( cat 3504-3002-01_19-11-91v1.77f_eng.bin
  head -c 131072 /dev/zero | LC_ALL=C tr '\0' '\377'
  cat 3504-3001-01_19-11-91v1.77f_eng.bin ) > s3_v1.77f_eng.bin
```

## Differences between the machines

* **Series 3** (1991), **Series 3s** and Acorn **Pocket Book** (1992) use a V30H with
  ASIC1 for the display, memory and timers and ASIC2 for the keyboard and packs.
  The multi-language ROMs ask for a language at the first start.
* **Series 3a** (1993) and Acorn **Pocket Book II** move everything into ASIC9:
  paged memory, two-plane display and digital sound. Later ones have 2 MB ROMs
  with Spell and Patience built in, in the English versions.
* **Series 3c** (1996) adds the Condor serial chip, Jotter and a new system screen.
* **Series 3mx** (1998) is a 3c with a processor nearly four times as fast.

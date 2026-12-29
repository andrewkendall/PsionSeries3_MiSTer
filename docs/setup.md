# Setup

Use this procedure to install the core and software through SSH. A person or an AI assistant can do it.

## Before you start

Connect a keyboard to the MiSTer. The SDRAM module must have a capacity of at least 32 MB.
Do the commands on a computer in the same network. They use a Unix shell, OpenSSH, `unzip` and Python 3.
Replace `MISTER_IP` with the IP address of the MiSTer. The user name is `root`. The initial password is `1`.

An AI assistant must get this information from the owner:

* The IP address of the MiSTer. If the password is not `1`, the owner can enter it or set up an SSH key.
* The location of the ROM files and the images of SSD packs. The owner must supply these files.
* The machine and the software to install.

An AI assistant must obey these rules:

* Do not delete or replace files without permission from the owner.
* Do not change `MiSTer.ini` without permission from the owner.
* Do not search for ROM files or images on the internet.
* Check the size and the CRC32 of each file before you copy it. If they are incorrect, stop and tell the owner.
* Before you start the core, tell the owner to save the work in the current core. Wait for permission.

Make sure that the connection operates and that the SD card has sufficient space:

```sh
ssh root@MISTER_IP 'test -p /dev/MiSTer_cmd && df -h /media/fat'
```

## 1. Install the core

Download the files on the computer. A MiSTer frequently rejects the certificate of GitHub.

1. Make an empty folder and open a terminal in it.
2. From the [latest release](https://github.com/andrewkendall/PsionSeries3_MiSTer/releases/latest),
   download `PsionSeries3_MiSTer_YYYYMMDD.zip` and `SHA256SUMS.txt` to this folder.
3. Do these commands. Replace `YYYYMMDD` with the date in the file name.

```sh
grep YYYYMMDD.zip SHA256SUMS.txt | shasum -a 256 -c - &&
scp -O PsionSeries3_MiSTer_YYYYMMDD.zip root@MISTER_IP:/tmp/ &&
ssh root@MISTER_IP 'cd /media/fat && unzip -n /tmp/PsionSeries3_MiSTer_YYYYMMDD.zip && rm /tmp/PsionSeries3_MiSTer_YYYYMMDD.zip'
```

The option `-n` prevents the replacement of files. On Linux, you can use `sha256sum` as an alternative to `shasum -a 256`.

| Location | Contents |
|---|---|
| `/media/fat/_Computer/` | `Psion_YYYYMMDD.rbf`, `PsionClassic_YYYYMMDD.rbf`, `PsionMX_YYYYMMDD.rbf` and the launchers (`.mgl`) |
| `/media/fat/games/Psion3/profiles/` | Machine profiles |
| `/media/fat/games/Psion3a/profiles/` | Machine profiles |
| `/media/fat/games/Psion3mx/profiles/` | Machine profiles |

## 2. Add a system ROM

The system ROM contains the software of the Psion. You must have one ROM for each machine that you use.
Start with the Series 3a.

| Machine | MAME name | File | Size (bytes) | CRC32 | Folder | Launcher |
|---|---|---|---:|---|---|---|
| Series 3a | `psion3a2` | `s3a_v3.40f_eng.bin` | 2097152 | `F0ADF12C` | `games/Psion3a` | `Psion Series 3a (2M).mgl` |
| Series 3 | `psion3` | `s3_v1.91f_multi.bin` | 524288 | `2D6846D8` | `games/Psion3` | `Psion Series 3.mgl` |
| Series 3c | `psion3c` | `oak_v5.20f_eng.bin` | 2097152 | `D8E672CA` | `games/Psion3a` | `Psion Series 3c.mgl` |
| Series 3mx | `psion3mx` | `maple_v6.16f_uk.bin` | 2097152 | `10011D9D` | `games/Psion3mx` | `Psion Series 3mx.mgl` |

[Models and firmware](models.md#rom-files) shows the other ROM files.

In a merged MAME set, one ZIP file contains the ROM files of some machines. For example, the Series 3a ROM is in
`psion3a.zip`. Extract the file. Do not change its name.

```sh
unzip -jn psion3a.zip '*s3a_v3.40f_eng.bin'
```

This command shows the size and the CRC32 of a file:

```sh
python3 -c 'import sys,zlib; d=open(sys.argv[1],"rb").read(); print(len(d), "%08X" % zlib.crc32(d))' s3a_v3.40f_eng.bin
```

If they are the same as in the table, copy the file:

```sh
scp -O s3a_v3.40f_eng.bin root@MISTER_IP:/media/fat/games/Psion3a/
```

## 3. Add software

Software for the Psion came on SSD packs. The MAME software list `psion_ssd` gives the names of the images.
The MAME name is usually the name of the ZIP file. For example, `scrabble.zip` contains `Scrabble.rom`.

Extract the image and check it as in step 2. Then copy it to the folder in the table. For example:

```sh
scp -O Scrabble.rom root@MISTER_IP:/media/fat/games/Psion3a/
```

**Series 3a.** Copy to `/media/fat/games/Psion3a/`.

| Software | MAME name | File | Size (bytes) | CRC32 |
|---|---|---|---:|---|
| Scrabble | `scrabble` | `Scrabble.rom` | 1048576 | `6E32CC02` |
| Monopoly | `monopoly` | `Monopoly.rom` | 262144 | `B0A5A030` |
| Chess 3a | `3achess` | `Chess_3a.rom` | 131072 | `D1C8F7E3` |
| Games Deluxe 3a: FiveOAK, Horace in the Mystic Woods, Stigma, Strange Fruit | `gamesd3a` | `Games_Deluxe_3a.rom` | 524288 | `4B27847C` |
| Games 3a: Bomz, Fairway, Lander, PopOut | `games3a` | `Games_3a.rom` | 524288 | `E55457FE` |
| Widget Games Pack 3: Backgammon and other games | `wgames3` | `Widget_Games_3.bin` | 262144 | `9D1573A9` |
| Berlitz Interpreter | `berlitzint` | `Berlitz_Interpreter.rom` | 1048576 | `D847FE72` |
| Berlitz Phrase Book | `berlitzpbk` | `Berlitz_Phrase_Book.rom` | 524288 | `79382D37` |
| En Route, United Kingdom and Eire | `enroute` | `EnRoute_UK.rom` | 1048576 | `E3BAA9C2` |
| AutoRoute Express | `autoroute` | `Autoroute_Express_V1.0.rom` | 1048576 | `A365CBB6` |

**Series 3.** Copy to `/media/fat/games/Psion3/`.

| Software | MAME name | File | Size (bytes) | CRC32 |
|---|---|---|---:|---|
| Chess | `chess` | `Chess.rom` | 131072 | `3CB59E6D` |
| PipeMania | `pipemania` | `PipeMania.rom` | 262144 | `638B0AF3` |
| PsionMan | `psionman` | `PsionMan-1.3.rom` | 131072 | `152530D3` |
| Games 1: Alien Swarm and other games | `games1` | `Games_1.rom` | 262144 | `F552BC07` |
| Games 2: Jumpy and other games | `games2` | `Games_2.rom` | 262144 | `C57A07A5` |
| Hugh Johnson's Wine Guide | `wineguide` | `Hugh_Johnsons_Wine_Guide.rom` | 524288 | `A954DD77` |
| Paint & Compose | `paint` | `Paint_Compose.rom` | 131072 | `772C4EBF` |

These packs were tested on a MiSTer. For other packs, the software list shows the applicable machine.
[SSD packs](../README.md#ssd-packs) shows the permitted sizes.

## 4. Make a launcher for a pack

This step is optional. A launcher for a pack starts the Psion with the pack in slot A.

1. On the computer, make a text file with the name `Psion Scrabble.mgl`.
2. Put this text in the file:

```xml
<mistergamedescription>
  <rbf>_Computer/Psion</rbf>
  <file delay="1" type="f" index="1" path="profiles/3a-2m.pro"/>
  <file delay="1" type="s" index="1" path="Scrabble.rom"/>
  <file delay="2" type="f" index="0" path="s3a_v3.40f_eng.bin"/>
</mistergamedescription>
```

3. Copy the file to the MiSTer:

```sh
ssh root@MISTER_IP 'cat > "/media/fat/_Computer/Psion Scrabble.mgl"' < "Psion Scrabble.mgl"
```

For a different pack, change `Scrabble.rom` and the name of the launcher.
For a Series 3 pack, also use `_Computer/PsionClassic`, `profiles/series3.pro` and `s3_v1.91f_multi.bin`.
Do not change the sequence of the lines.

## 5. Start the Psion

On the MiSTer, open **Computer** and select the launcher.
As an alternative, start it from the computer. Use the name of your launcher in this command:

```sh
ssh root@MISTER_IP 'echo "load_core /media/fat/_Computer/Psion Scrabble.mgl" > /dev/MiSTer_cmd'
```

The screen is blue until the ROM is loaded. The System screen shows after approximately 40 seconds.
The Series 3 first shows a list of languages. Press Enter to select English.

This command gets a screenshot. For the Series 3, use the folder `Psion3`. For the Series 3mx, use `Psion3mx`.

```sh
ssh root@MISTER_IP python3 - Psion3a > screen.png.tmp <<'PY' && mv screen.png.tmp screen.png
import pathlib, sys, time
folder = pathlib.Path("/media/fat/screenshots") / sys.argv[1]
before = set(folder.glob("*.png"))
pathlib.Path("/dev/MiSTer_cmd").write_text("screenshot\n")
for _ in range(100):
    time.sleep(0.1)
    for path in set(folder.glob("*.png")) - before:
        data = path.read_bytes()
        if data.startswith(b"\x89PNG\r\n\x1a\n") and data.endswith(bytes.fromhex("0000000049454e44ae426082")):
            sys.stdout.buffer.write(data)
            sys.exit()
sys.exit("There is no new screenshot")
PY
```

If the command shows an error, do it again.
Open `screen.png` and make sure that it shows the System screen.
If the screen stays blue, check the launcher and the name, folder and size of the ROM file.
If the core menu (F12) has the entry **Machine**, its value must be **Auto/Launcher**.

## 6. Install a program from a pack

Do these steps on the keyboard of the MiSTer. An assistant that has only SSH access must ask the owner to do them.
The keys are for an English ROM. [Keyboard](keyboard.md) shows the other keys.

1. If you did not use a launcher for the pack, press F12. Select **Mount SSD A** and select the image.
2. On the System screen, press Left Alt + I.
3. Press Down. Then press Left until **Disk** shows **A**.
4. Press Up. Then press Left or Right until the name of the program shows.
5. Press Enter. The icon of the program shows on the System screen.
6. Press Enter to open the program.

Keep the pack in the slot while you use the program.

## 7. Save

1. Close your documents. In most applications of an English ROM, press Left Alt + X.
2. Press F12 and select **Save RAM to .sav**.
3. Wait until the user and disk LEDs go off.

If you exit the core before you save, you lose the changes since the last save.

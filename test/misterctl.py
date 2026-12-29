#!/usr/bin/env python3
"""Runs on the MiSTer: plays step files (see psirun.py) on a real core.

Loads launchers through /dev/MiSTer_cmd, types on a virtual keyboard through
/dev/uinput and takes MiSTer's own screenshots. Standard library only, to suit
the stock MiSTer Linux image.

  misterctl.py play OUTDIR LAUNCHER STEPS...   one cold boot per step file
"""
import fcntl
import glob
import os
import shutil
import struct
import sys
import time

CMD = "/dev/MiSTer_cmd"
SHOTS = "/media/fat/screenshots"
# Waits in step files are the emulated machine's own time, measured in MAME.
# The real core is given a little more, and keys are held long enough for
# MiSTer's input polling.
# 0.14 s: after waking, the firmware reads the keyboard only 0.12 s later.
SCALE, KEY_DOWN, KEY_UP = 1.25, 0.14, 0.13
# Seconds from load_core to the machine's reset: the bitstream, then the ROM.
LOAD, LOAD_MB = 3.5, 2.5

KEY = {
    "ESC": 1, "MINUS": 12, "EQUAL": 13, "DEL": 14, "TAB": 15, "ENTER": 28,
    "CTRL": 29, "SEMICOLON": 39, "SHIFT": 42, "COMMA": 51, "DOT": 52,
    "SLASH": 53, "PSION": 56, "SPACE": 57, "CAPS": 58, "HELP": 68, "MENU": 87,
    "OSD": 88, "UP": 103, "LEFT": 105, "RIGHT": 106, "DOWN": 108,
}
for i in range(1, 10):
    KEY["F%d" % i] = 58 + i
for first, row in ((2, "1234567890"), (16, "QWERTYUIOP"), (30, "ASDFGHJKL"), (44, "ZXCVBNM")):
    for i, c in enumerate(row):
        KEY[c] = first + i


class Keyboard:
    def __init__(self):
        self.fd = os.open("/dev/uinput", os.O_WRONLY | os.O_NONBLOCK)
        fcntl.ioctl(self.fd, 0x40045564, 1)            # UI_SET_EVBIT EV_KEY
        fcntl.ioctl(self.fd, 0x40045564, 0)            # UI_SET_EVBIT EV_SYN
        for code in sorted(set(KEY.values())):
            fcntl.ioctl(self.fd, 0x40045565, code)     # UI_SET_KEYBIT
        dev = struct.pack("80s4HI", b"psion-test-kbd", 0x03, 0x1234, 0x5678, 1, 0)
        os.write(self.fd, dev + b"\0" * (4 * 64 * 4))
        fcntl.ioctl(self.fd, 0x5501)                   # UI_DEV_CREATE
        time.sleep(3.0)                                # MiSTer finds it in its own time

    def set(self, name, down):
        now = time.time()
        for kind, code, value in ((1, KEY[name], down), (0, 0, 0)):
            os.write(self.fd, struct.pack("llHHi", int(now), int(now % 1 * 1e6), kind, code, value))

    def chord(self, names):
        for name in names[:-1]:
            self.set(name, 1)
            time.sleep(0.07)
        self.set(names[-1], 1)
        time.sleep(KEY_DOWN)
        self.set(names[-1], 0)
        for name in reversed(names[:-1]):
            time.sleep(0.05)
            self.set(name, 0)
        time.sleep(KEY_UP)

    def close(self):
        fcntl.ioctl(self.fd, 0x5502)                   # UI_DEV_DESTROY
        os.close(self.fd)


def command(text):
    with open(CMD, "w") as stream:
        stream.write(text + "\n")


def games():
    """The folder of the machine under test."""
    return os.path.dirname(max(glob.glob("/media/fat/games/Psion3*/psiontest.pro"), key=os.path.getmtime))


def shots():
    return set(glob.glob(SHOTS + "/*/*.png"))


def take_shot(destination):
    before = shots()
    command("screenshot")
    deadline, size = time.time() + 10, -1
    while time.time() < deadline:
        time.sleep(0.08)
        new = shots() - before
        if new:
            path = max(new)
            now = os.path.getsize(path)
            if now and now == size:
                shutil.move(path, destination)
                return
            size = now
    raise RuntimeError("no screenshot appeared for " + destination)


def play_case(keyboard, outdir, launcher, path):
    case = os.path.join(outdir, os.path.basename(path).rsplit(".", 1)[0])
    os.makedirs(case, exist_ok=True)
    pack = ""
    if os.path.basename(path).startswith("pack."):      # starts with a blank RAM pack
        pack = games() + "/psiontest_a.ssd"
        with open(pack, "wb") as stream:
            stream.write(bytes(128 * 1024))
    start = launcher.replace(".mgl", "_pack.mgl") if pack else launcher
    command("load_core " + start)
    with open(case + "/start", "w") as stream:
        stream.write("%d\n" % time.time())
    logo = os.path.basename(path).startswith("logo.")   # shows for a few seconds: wait exactly
    if logo:
        time.sleep(LOAD + LOAD_MB * os.path.getsize(games() + "/psiontest.bin") / 2**20)
    tokens = open(path).read().split()
    for i, token in enumerate(tokens):
        if token[0] == "~":
            # No longer than MAME right before a picture: messages vanish.
            now = tokens[i + 1:i + 2] and tokens[i + 1][0] == "@" and float(token[1:]) < 10
            time.sleep(float(token[1:]) * (1 if now or logo else SCALE))
        elif token[0] == "@":
            take_shot("%s/%s.png" % (case, token[1:]))
        elif token == "!reload":
            command("load_core " + start)
        else:
            keyboard.chord(token.split("+"))
    if pack:
        time.sleep(3)      # the core writes changed blocks half a second later
        shutil.copy(pack, case + "/pack.ssd")
    open(case + "/done", "w").close()


def play(outdir, launcher, files):
    failed = 0
    had = set(glob.glob(SHOTS + "/*"))
    keyboard = Keyboard()
    try:
        for path in files:
            try:
                play_case(keyboard, outdir, launcher, path)
            except Exception as error:         # the others still count; psirun plays this one again
                print(path, error)
                failed = 1
    finally:
        keyboard.close()
        for path in set(glob.glob(SHOTS + "/*")) - had:   # folders this run made
            if not os.listdir(path):
                os.rmdir(path)
    return failed


if __name__ == "__main__":
    if len(sys.argv) < 5 or sys.argv[1] != "play":
        raise SystemExit(__doc__)
    raise SystemExit(play(sys.argv[2], sys.argv[3], sys.argv[4:]))

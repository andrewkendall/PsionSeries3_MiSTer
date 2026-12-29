#!/usr/bin/env python3
"""Play the same key sequences on MAME and on a MiSTer, and compare every screen.

A step file (steps/<version>/<app>.<n>.steps) is one cold boot: keys, waits
(~seconds) and screenshots (@name). mame/walk.lua writes them by opening every
item of every menu; hand-written cases live in steps/<version>/ too. A case
called "pack" starts with a blank 128K RAM pack in drive A, and the files the
Psion leaves on it are compared as well.

  psirun.py explore [VERSION/APP ...]   write step files by walking the menus in MAME
  psirun.py hw      [VERSION/APP ...]   play them on the MiSTer (MISTER_HOST, MISTER_PASSWORD)
  psirun.py mame    [VERSION/APP ...]   play them in MAME, at the dates the MiSTer run had
  psirun.py compare [VERSION/APP ...]   compare the two sets of screens
  psirun.py tidy                        remove everything this suite left on the MiSTer
  psirun.py list

ROMs are not included. PSION_ROMS is a folder holding the files named in
rom_manifest.json; MAME_ROMS is a MAME romset folder. Results go to
PSION_RESULTS (default ./results, not kept in git).
"""
import argparse
import collections
import concurrent.futures
import fnmatch
import os
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

import screen

HERE = Path(__file__).resolve().parent
STEPS = HERE / "steps"
RESULTS = Path(os.environ.get("PSION_RESULTS", HERE / "results"))
ROMS = Path(os.environ.get("PSION_ROMS", HERE / "roms"))
MAME_ROMS = os.environ.get("MAME_ROMS", str(ROMS / "mame"))
REMOTE = "/tmp/psion-test"
PACK_SIZE = 128 * 1024
JOBS = int(os.environ.get("PSION_JOBS", "6"))

Version = collections.namedtuple("Version", "machine bios image core profile rom layout first_keys apps ssd")


def _versions():
    base = "system data word agenda time world calc sheet"
    v = {}

    def add(tag, machine, image, profile, rom, extra, bios=None, layout="uk", keys="", drop="", ssd=None):
        core = {"Psion": "Psion3a", "PsionMX": "Psion3mx", "PsionClassic": "Psion3"}[image]
        apps = [a for a in (base + " " + extra).split() if a not in drop.split()]
        v[tag] = Version(machine, bios, image, core, profile, rom, layout, keys, apps, ssd)

    for lang, name, layout in (("eng", "", "uk"), ("fra", "DOWN ", "fr"), ("deu", "DOWN DOWN ", "de"),
                               ("esp", "DOWN DOWN DOWN ", "es"), ("ita", "DOWN DOWN DOWN DOWN ", "uk")):
        add("s3-191-" + lang, "psion3", "PsionClassic", "series3", "s3_v1.91f_multi.bin", "program",
            "191f", layout, name + "ENTER", "sheet")
    for lang, name, layout in (("eng", "", "uk"), ("fra", "DOWN ", "fr"), ("deu", "DOWN DOWN ", "de"),
                               ("ita", "DOWN DOWN DOWN ", "uk")):
        add("s3-180-" + lang, "psion3", "PsionClassic", "series3", "s3_v1.80f_multi.bin", "program",
            "180f", layout, name + "ENTER", "sheet")
    add("s3-177-eng", "psion3", "PsionClassic", "series3", "s3_v1.77f_eng.bin", "program", "177f", drop="sheet")
    add("s3s-191-eng", "psion3s", "PsionClassic", "series3s", "s3_v1.91f_eng.bin", "program")
    add("pb-191-acn", "pocketbk", "PsionClassic", "pocketbook", "pb_v1.91f_acn.bin", "spell",
        drop="agenda world", ssd="acspell.bin")
    add("s3a-322-eng", "psion3a", "Psion", "3a-512k", "s3a_v3.22f_eng.bin", "record program")
    add("s3a-340-eng", "psion3a2", "Psion", "3a-2m", "s3a_v3.40f_eng.bin", "spell patience record program")
    add("s3a-340-usa", "psion3a2_us", "Psion", "3a-2m", "s3a_v3.40f_usa.bin", "spell patience record program")
    add("s3a-340-ita", "psion3a2_it", "Psion", "3a-2m", "s3a_v3.40f_ita.bin", "record program")
    add("s3a-341-deu", "psion3a2_de", "Psion", "3a-2m", "s3a_v3.41f_deu.bin", "record program", layout="de")
    add("s3a-343-rus", "psion3a2_ru", "Psion", "3a-2m", "s3a_v3.43f_rus.bin", "record program", layout="ru")
    add("pb2-130-acn", "pocketbk2", "Psion", "pocketbook2", "pb2_v1.30f_acn.bin", "spell record plotter program")
    three_c = "jotter spell patience files sound program"
    add("s3c-520-eng", "psion3c", "Psion", "series3c", "oak_v5.20f_eng.bin", three_c)
    add("s3mx-616-eng", "psion3mx", "PsionMX", "series3mx", "maple_v6.16f_uk.bin", three_c)
    add("s3mx-617-dut", "psion3mx_nl", "PsionMX", "series3mx", "maple_v6.17f_nl.bin", three_c.replace("spell ", ""))
    add("s3mx-620-fre", "psion3mx_fr", "PsionMX", "series3mx", "maple_v6.20f_fre.bin",
        three_c.replace("spell ", ""), layout="fr")
    return v


VERSIONS = _versions()


def wanted(patterns, tag, app):
    name = "%s/%s" % (tag, app)
    return not patterns or any(fnmatch.fnmatch(name, p) or fnmatch.fnmatch(tag, p) for p in patterns)


def step_files(patterns):
    """{version: [step files]}"""
    found = collections.OrderedDict()
    for tag in VERSIONS:
        files = [f for f in sorted((STEPS / tag).glob("*.steps")) if wanted(patterns, tag, f.name.split(".")[0])]
        if files:
            found[tag] = files
    return found


# ------------------------------------------------------------------- MAME

def mame(tag, workdir, script, env, pack=False):
    v = VERSIONS[tag]
    shutil.rmtree(workdir, ignore_errors=True)
    workdir.mkdir(parents=True)
    command = ["mame", v.machine, "-rompath", MAME_ROMS, "-cfg_directory", str(workdir / "cfg"),
               "-nvram_directory", str(workdir / "nv"), "-snapshot_directory", str(workdir),
               "-video", "none", "-sound", "none", "-nothrottle", "-skip_gameinfo",
               "-autoboot_delay", "0", "-autoboot_script", str(HERE / "mame" / script)]
    if v.bios:
        command[2:2] = ["-bios", v.bios]
    if pack:
        (workdir / "pack.rom").write_bytes(bytes(PACK_SIZE))
        command += ["-ssd1", str(workdir / "pack.rom")]
    with open(workdir / "log", "w") as log:
        subprocess.run(command, env={**os.environ, "HERE": str(HERE / "mame"), "OUT": str(workdir), **env},
                       stdout=log, stderr=subprocess.STDOUT, cwd=workdir, timeout=900)
    text = (workdir / "log").read_text(errors="replace")
    if "ERROR" in text:
        raise RuntimeError("%s: %s" % (workdir, text[text.index("ERROR"):][:200]))
    return text


def compact(raw):
    """The walker's one-line-per-step log as short tokens, one line per screenshot."""
    out, waiting = [], 0.0
    for line in raw.splitlines():
        kind, value = line.split(" ", 1)
        if kind == "wait":
            waiting += float(value)
            continue
        if waiting:
            out.append("~%.2f" % waiting)
            waiting = 0.0
        out.append(value if kind == "key" else "@%s\n" % value)
    return " ".join(out).replace("\n ", "\n")


def explore_one(tag, app):
    v, start, n, lost = VERSIONS[tag], 0, 1, []
    for old in (STEPS / tag).glob(app + ".*.steps"):
        old.unlink()
    while n < 40:
        work = RESULTS / "explore" / tag / ("%s.%d" % (app, n))
        text = mame(tag, work, "walk.lua", {"ONLY": app, "START": str(start), "LAYOUT": v.layout,
                                            "LANGKEYS": v.first_keys})
        (STEPS / tag).mkdir(parents=True, exist_ok=True)
        (STEPS / tag / ("%s.%d.steps" % (app, n))).write_text(compact((work / "steps").read_text()))
        lost += [l.split()[0] for l in (work / "index").read_text().splitlines() if "LOST" in l]
        again = [l.split()[1] for l in text.splitlines() if l.startswith("RESTART")]
        if not again:
            break
        start, n = again[-1], n + 1
    return "%s/%s: %d boot(s)%s" % (tag, app, n, ", not reached: " + " ".join(lost) if lost else "")


def cmd_explore(args):
    jobs = [(t, a) for t, v in VERSIONS.items() for a in v.apps if wanted(args.case, t, a)]
    with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
        for line in pool.map(lambda j: explore_one(*j), jobs):
            print(line, flush=True)


def cmd_mame(args):
    def one(job):
        tag, path = job
        hw = RESULTS / "hw" / tag / path.stem
        env = {"STEPS": str(path)}
        if (hw / "start").exists():
            env["PSION_RTC"] = (hw / "start").read_text().strip()
        mame(tag, RESULTS / "mame" / tag / path.stem, "play.lua", env, path.stem.startswith("pack."))
        return "%s/%s" % (tag, path.stem)
    jobs = [(t, f) for t, files in step_files(args.case).items() for f in files]
    with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
        for line in pool.map(one, jobs):
            print(line, flush=True)


# ----------------------------------------------------------------- MiSTer

class MiSTer:
    def __init__(self):
        self.host = os.environ.get("MISTER_HOST") or sys.exit("set MISTER_HOST (and MISTER_PASSWORD)")
        self.env = {**os.environ, "SSHPASS": os.environ.get("MISTER_PASSWORD") or sys.exit("set MISTER_PASSWORD")}
        self.opts = ["-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR",
                     "-o", "PubkeyAuthentication=no", "-o", "ControlMaster=auto", "-o", "ControlPersist=120",
                     "-o", "ControlPath=/tmp/psirun-%C"]

    def run(self, command, check=True):
        for attempt in range(5):
            p = subprocess.run(["sshpass", "-e", "ssh", *self.opts, "root@" + self.host, command],
                               env=self.env, capture_output=True, text=True)
            if p.returncode != 255:
                break
            time.sleep(3 * (attempt + 1))
        if check and p.returncode:
            raise RuntimeError("MiSTer: %s\n%s" % (command[:200], p.stderr))
        return p.stdout

    def put(self, sources, destination):
        subprocess.run(["sshpass", "-e", "scp", "-O", "-q", *self.opts, *map(str, sources),
                        "root@%s:%s" % (self.host, shlex.quote(destination))], env=self.env, check=True)

    def fetch(self, folder, destination):
        """Copy a folder here and delete it there."""
        destination.mkdir(parents=True, exist_ok=True)
        tar = subprocess.Popen(["sshpass", "-e", "ssh", *self.opts, "root@" + self.host,
                                "cd %s && tar cf - ." % shlex.quote(folder)], env=self.env, stdout=subprocess.PIPE)
        subprocess.run(["tar", "xf", "-", "-C", str(destination)], stdin=tar.stdout, check=True)
        if tar.wait():
            raise RuntimeError("could not fetch " + folder)
        self.run("rm -rf " + shlex.quote(folder))


def deploy(m, tag, rbf):
    """Test copies have their own names, so nothing of the owner's is touched."""
    v = VERSIONS[tag]
    games = "/media/fat/games/" + v.core
    m.run("mkdir -p %s %s /media/fat/_Computer; rm -f /media/fat/saves/%s/psiontest*" % (REMOTE, games, v.core))
    m.put([HERE / "misterctl.py"], REMOTE)
    m.put([rbf], "/media/fat/_Computer/PsionTest.rbf")
    m.put([ROMS / v.rom], games + "/psiontest.bin")
    ssd = ""
    if v.ssd:
        m.put([ROMS / v.ssd], games + "/psiontest_a.bin")
        ssd = '  <file delay="1" type="s" index="1" path="psiontest_a.bin"/>\n'
    m.put([HERE.parent / "profiles" / (v.profile + ".pro")], games + "/psiontest.pro")
    launcher = RESULTS / "psiontest.mgl"
    launcher.parent.mkdir(parents=True, exist_ok=True)
    launcher.write_text('<mistergamedescription>\n  <rbf>_Computer/PsionTest</rbf>\n'
                        '  <file delay="1" type="f" index="1" path="psiontest.pro"/>\n' + ssd +
                        '  <file delay="1" type="f" index="0" path="psiontest.bin"/>\n</mistergamedescription>\n')
    m.put([launcher], REMOTE + "/psiontest.mgl")
    launcher.write_text(launcher.read_text().replace(
        '  <file delay="1" type="f" index="0"',
        '  <file delay="1" type="s" index="1" path="psiontest_a.ssd"/>\n  <file delay="1" type="f" index="0"'))
    m.put([launcher], REMOTE + "/psiontest_pack.mgl")


def cmd_tidy(_args):
    MiSTer().run("rm -rf %s; rm -f /media/fat/_Computer/PsionTest.rbf /media/fat/games/Psion3*/psiontest* "
                 "/media/fat/saves/Psion3*/psiontest*; "
                 "rmdir /media/fat/games/Psion3* /media/fat/saves/Psion3* 2>/dev/null; true" % REMOTE)
    print("MiSTer tidied")


def played(tag, f):
    """What a finished hardware case was played with: sha256 of the bitstream and of the steps."""
    folder = RESULTS / "hw" / tag / f.stem
    return (folder / "played").read_text().split() if (folder / "done").exists() and (folder / "played").exists() else []


def cmd_hw(args):
    m, failed = MiSTer(), []
    # A player outlives a lost connection: end it, or its pictures would pass for this run's.
    m.run("for p in $(ps ax | grep '[m]isterctl.py play' | awk '{{print $1}}'); do kill $p; done; sleep 1; "
          "rm -rf {0}/out {0}/finished {0}/started".format(REMOTE))
    for tag, files in step_files(args.case).items():
        rbf = Path(args.rbf) / (VERSIONS[tag].image + ".rbf")
        image = screen.sha256(rbf)
        files = [f for f in files if args.again or played(tag, f) != [image, screen.sha256(f)]]
        if not files:
            continue
        hashes = {f: screen.sha256(f) for f in files}         # as sent, whatever happens to them later
        deploy(m, tag, rbf)
        m.put(files, REMOTE)
        names = " ".join("%s/%s" % (REMOTE, f.name) for f in files)
        m.run("rm -rf {0}/out {0}/finished {0}/started; mkdir -p {0}/out".format(REMOTE))
        # The player keeps running if the connection drops; a repeated command does not start a second one.
        m.run("mkdir {0}/started 2>/dev/null || exit 0; (nohup python3 {0}/misterctl.py play {0}/out "
              "{0}/psiontest.mgl {1} > {0}/log 2>&1; echo $? > {0}/finished) > /dev/null 2>&1 &".format(REMOTE, names))
        print("%s: %d boots" % (tag, len(files)), flush=True)
        while not m.run("cat %s/finished 2>/dev/null" % REMOTE, check=False).strip():
            time.sleep(15)
        status = m.run("cat {0}/finished {0}/log".format(REMOTE)).strip()
        for f in files:
            shutil.rmtree(RESULTS / "hw" / tag / f.stem, ignore_errors=True)
        m.fetch(REMOTE + "/out", RESULTS / "hw" / tag)
        m.run("rm -f %s/*.steps /media/fat/saves/%s/psiontest*" % (REMOTE, VERSIONS[tag].core))
        for f in files:
            if (RESULTS / "hw" / tag / f.stem / "done").exists():
                (RESULTS / "hw" / tag / f.stem / "played").write_text(image + " " + hashes[f])
            else:
                failed.append("%s/%s" % (tag, f.stem))
        if status.split("\n")[0] != "0" and not failed:
            failed.append(tag)
        print("%s: player finished %s" % (tag, status), flush=True)
    if failed:
        raise SystemExit("not finished: " + " ".join(failed))


def pack_files(image):
    """{path: contents} of the FAT12 file system on a pack."""
    d = image.read_bytes()
    word = lambda a: d[a] | d[a + 1] << 8
    size, cluster, fat = word(11), d[13], word(14) * word(11)
    root = fat + d[16] * word(22) * size
    data = root + word(17) * 32
    found = {}

    def chain(n):
        out = b""
        while 2 <= n < 0xFF0:
            start = data + (n - 2) * cluster * size
            out += d[start:start + cluster * size]
            n = word(fat + n * 3 // 2) >> (4 * (n & 1)) & 0xFFF
        return out

    def folder(entries, path):
        for e in (entries[i:i + 32] for i in range(0, len(entries), 32)):
            if e[0] in (0, 0xE5, 0x2E) or e[11] & 8:
                continue
            name = path + e[:8].decode("latin1").strip() + "." + e[8:11].decode("latin1").strip()
            contents = chain(e[26] | e[27] << 8)
            if e[11] & 16:
                folder(contents, name + "/")
            else:
                found[name] = contents[:int.from_bytes(e[28:32], "little")]

    if size:
        folder(d[root:data], "")
    return found


def cmd_compare(args):
    worst = []
    for tag, files in step_files(args.case).items():
        for f in files:
            hw, ref = RESULTS / "hw" / tag / f.stem, RESULTS / "mame" / tag / f.stem
            for token in f.read_text().split():
                if token[0] != "@":
                    continue
                a, b = hw / (token[1:] + ".png"), ref / (token[1:] + ".png")
                name = "%s/%s %s" % (tag, f.stem, token[1:])
                worst.append((10 ** 6 if not (a.exists() and b.exists()) else screen.difference(a, b), name))
            if f.stem.startswith("pack."):
                a, b = pack_files(hw / "pack.ssd"), pack_files(ref / "pack.rom")
                print("%s/%s: %d files on the pack, %s" % (tag, f.stem, len(b), "the same" if a == b and b else
                      "DIFFERENT: %s, MAME %s" % ({k: len(v) for k, v in a.items()}, {k: len(v) for k, v in b.items()})))
    worst.sort(reverse=True)
    for n, name in worst[:args.show]:
        print("%7d  %s" % (n, name))
    print("%d screens, %d identical, %d over %d pixels" % (
        len(worst), sum(n == 0 for n, _ in worst), sum(n > args.limit for n, _ in worst), args.limit))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    for name, function in (("explore", cmd_explore), ("hw", cmd_hw), ("mame", cmd_mame),
                           ("compare", cmd_compare), ("tidy", cmd_tidy)):
        p = sub.add_parser(name)
        p.set_defaults(function=function)
        if name != "tidy":
            p.add_argument("case", nargs="*")
        if name == "hw":
            p.add_argument("--rbf", required=True, help="folder with Psion.rbf, PsionMX.rbf, PsionClassic.rbf")
            p.add_argument("--again", action="store_true", help="replay cases that already have results")
        if name == "compare":
            p.add_argument("--show", type=int, default=25)
            p.add_argument("--limit", type=int, default=400)
    sub.add_parser("list").set_defaults(function=lambda a: print("\n".join(
        "%-14s %s" % (t, " ".join(v.apps)) for t, v in VERSIONS.items())))
    args = parser.parse_args()
    args.function(args)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Write docs/screens/ from the pictures of a test run.

  guide.py hw FOLDER [VERSION ...]       played on the three .rbf in FOLDER; all versions, or these so far
  guide.py mame|explore [VERSION ...]    a preview, in the results folder

docs/ changes only when the pictures of the released bitstreams are complete for every
version asked for. It then holds these versions and no others.

One page per version, every application, menu and dialog in the order the test
opened them. Names come from the pictures themselves (menus.py).
"""
import collections
import concurrent.futures
import functools
import pathlib
import re
import shutil
import sys

import menus
import psirun
import screen

DOCS = psirun.HERE.parent / "docs"
WORK = psirun.RESULTS / "guide" / "docs"
lcd = functools.lru_cache(None)(screen.lcd)                   # each picture is decoded once
MACHINE = {"psion3": "Series 3", "psion3s": "Series 3s", "pocketbk": "Pocket Book", "pocketbk2": "Pocket Book II",
           "psion3a": "Series 3a", "psion3a2": "Series 3a 2M", "psion3c": "Series 3c", "psion3mx": "Series 3mx"}
LANGUAGE = {"eng": "English", "fra": "French", "fre": "French", "deu": "German", "esp": "Spanish", "ita": "Italian",
            "usa": "US English", "rus": "Russian", "dut": "Dutch", "acn": "Acorn"}
OTHER = {"logo.language": "First start: choose a language", "logo.screen": "Start-up",
         "show.range": "Sheet: cells for a graph", "show.graph": "Sheet: the graph", "show.week": "Agenda: a week",
         "show.year": "Agenda: the year", "show.jotter": "Jotter: a note",
         "system.home": "After a cold start", "screen": "Opened", "help": "Help", "new": "New recording",
         "nomenu": "Menu key", "agenda.entry": "New entry", "keys.home": "Psion + left: start of line",
         "keys.end": "Psion + right: end of line", "keys.pgup": "Psion + up: page up", "keys.off": "Psion + 1: off",
         "keys.on": "Esc: on again", "keys.on_f1": "Off, then on with the System button",
         "pack.home": "A blank pack in drive A", "pack.format": "System, Format disk", "pack.ask": "Confirm",
         "pack.formatted": "Formatted", "pack.copy": "Copy a document to the pack", "pack.copied": "Copied",
         "pack.info": "Disk info", "pack.select": "The copy, below its application", "pack.open": "Opened from the pack",
         "pack.closed": "Changed and closed", "pack.again": "Opened again"}
HEADING = {"logo": "Starting up", "show": "With documents", "keys": "Keyboard and switching off", "pack": "RAM packs"}
TESTS_ONLY = ("wake",)                                       # of no interest to a reader


ACORN = {"system": "Desktop", "data": "Cards", "word": "Write", "agenda": "Schedule", "sheet": "Abacus"}


def heading(app, acorn=False):
    return HEADING.get(app) or (acorn and ACORN.get(app)) or app.capitalize()


def name(tag):
    v, (_, version, language) = psirun.VERSIONS[tag], tag.split("-")
    return "%s, %s.%sF %s" % (MACHINE[v.machine.split("_")[0]], version[0], version[1:], LANGUAGE[language])


def keys(text, acorn):
    """⌣N -> Psion + N"""
    if not text:
        return ""
    head, _, key = text.replace("♤", "⌣").rpartition("⌣")
    parts = ([head] if head else []) + (["Acorn" if acorn else "Psion"] if "⌣" in text or "♤" in text else []) + [key]
    return " <kbd>%s</kbd>" % "</kbd>+<kbd>".join(p.replace("|", "&#124;") for p in parts)


def page(source, tag):
    v, acorn = psirun.VERSIONS[tag], tag.startswith("pb")
    shots = collections.OrderedDict()                         # application -> {name: picture}
    order = {app: i for i, app in enumerate(v.apps)}
    files = sorted((psirun.STEPS / tag).glob("*.steps"),
                   key=lambda f: (order.get(f.name.split(".")[0], 99), int(f.name.split(".")[1])))
    missing, torn, closed = [], [], []                        # closed: entries never opened, or a menu not seen
    for f in files:
        if f.name.split(".")[0] in TESTS_ONLY:
            continue
        for shot in re.findall(r"@(\S+)", f.read_text()):
            picture = psirun.RESULTS / source / tag / f.stem / (shot + ".png")
            if not picture.exists():
                missing.append(shot)
                continue
            # A 240x80 screen caught while it changed: the two lines of one row differ.
            if source == "hw" and v.image == "PsionClassic" and len(lcd(picture)) != 80:
                torn.append("%s/%s" % (tag, f.name.split(".")[0]))
            shots.setdefault(shot.split(".")[0], collections.OrderedDict()).setdefault(shot, picture)
    images = WORK / "screens" / tag
    shutil.rmtree(images, ignore_errors=True)
    images.mkdir(parents=True)
    seen, count, out = {}, 0, ["# " + name(tag), ""]

    def picture(shot, path):
        rows = lcd(path)
        data = b"".join(rows)
        if data not in seen or shot == "system.home":          # the overview shows this one by name
            seen[data] = shot + ".png"
            screen.write_png(images / seen[data], rows, 2 if len(rows) == 80 else 1)
        return "%s/%s" % (tag, seen[data])

    def table(cells):
        for i in range(0, len(cells), 2):
            row = cells[i:i + 2] + [("", "")] * (2 - len(cells[i:i + 2]))
            if i == 0:
                out.extend(["| | |", "|---|---|"])
            out.append("| " + " | ".join("%s<br>%s" % (c[1], c[0]) if c[1] else "" for c in row) + " |")
        out.append("")

    apps = [a for a in ("logo",) if a in shots] + [a for a in v.apps if a in shots] + [a for a in shots if a not in v.apps and a != "logo"]
    out += ["ROM `%s`, bitstream `%s`. Back to [all systems](../applications.md)." % (v.rom, v.image), "",
            " · ".join("[%s](#%s)" % (heading(a, acorn), heading(a, acorn).lower().replace(" ", "-")) for a in apps), ""]
    for app in apps:
        out += ["## " + heading(app, acorn), ""]
        by_menu, plain, known = collections.OrderedDict(), [], []
        for shot, path in shots[app].items():
            m = re.fullmatch(r"\w+\.m(\d+)(?:\.i(\d+))?", shot)
            if m:
                by_menu.setdefault(int(m[1]), {})[int(m[2] or 0)] = (shot, path)
            else:
                label = OTHER.get(shot) or OTHER.get(shot.split(".", 1)[1], shot)
                plain.append((label, "![%s](%s)" % (label, picture(shot, path))))
                count += 1
        table(plain)
        for n in sorted(by_menu):
            menu, items, title = by_menu[n], [], ""
            if 0 in menu:
                title, items = menus.title(menu[0][1]), menus.read(menu[0][1])
                if not title or not items or any(not i[0] or "\ufffd" in i[0] + i[1] for i in items):
                    closed.append("%s.m%d" % (app, n))
                elif source == "hw":                         # the same menu as in MAME, whole and in its place
                    twin = psirun.RESULTS / "mame" / menu[0][1].relative_to(psirun.RESULTS / "hw")
                    if not twin.exists() or (menus.title(twin), menus.read(twin)) != (title, items):
                        closed.append("%s.m%d" % (app, n))
                if items and (title, items) in known:
                    continue                                 # the walk went round twice (Patience: other cards behind)
                known.append((title, items))
                closed += ["%s.m%d.i%d" % (app, n, i) for i in sorted(set(menu) - {0} ^ set(range(1, len(items) + 1)))]
            else:
                closed.append("%s.m%d" % (app, n))
            out += ["### %s: %s" % (heading(app, acorn), title or "menu %d" % n), ""]
            cells = []
            for i in sorted(menu):
                label = "" if i == 0 else items[i - 1][0] if i <= len(items) else "item %d" % i
                text = "Menu" if i == 0 else label.replace("|", "&#124;") + keys(items[i - 1][1] if i <= len(items) else "", acorn)
                cells.append((text, "![%s](%s)" % (label or title, picture(*menu[i]))))
                count += 1
            table(cells)
    (WORK / "screens" / (tag + ".md")).write_text("\n".join(out))
    return tag, count, len(seen), missing, torn, closed


def overview(source, results):
    """applications.md: every system, and which has which application."""
    tags = [r[0] for r in results]
    every = []
    for t in tags:
        every += [a for a in psirun.VERSIONS[t].apps if a not in every]
    total = sum(r[1] for r in results)
    whole = len(tags) == len(psirun.VERSIONS)
    out = ["# Screenshots by system and application", "",
           "This guide covers all %d ROM versions that the core runs." % len(tags) if whole else
           "This guide covers %d of the %d ROM versions that the core runs. Future updates will cover the remaining versions." % (
               len(tags), len(psirun.VERSIONS)),
           "The %d screenshots show the applications, menus and dialogs that the tests open in these %d versions." % (total, len(tags)),
           "The tests captured the screenshots from %s with the key presses in [`test/steps`](../test/steps)." % (
               "the core on a MiSTer" if source == "hw" else "MAME"),
           "Select a system to see its pages.", "", "| | |", "|---|---|"]
    cells = ["[![%s](screens/%s/system.home.png)](screens/%s.md)<br>[%s](screens/%s.md)" % (name(t), t, t, name(t), t)
             for t in tags]
    out += ["| %s | %s |" % (a, b) for a, b in zip(cells[::2], cells[1::2] + [""])]
    out += ["", "## Applications", "", "| | " + " | ".join(a.capitalize() for a in every) + " |",
            "|---|" + ":-:|" * len(every)]
    for t in tags:
        have = psirun.VERSIONS[t].apps
        out.append("| [%s](screens/%s.md) | " % (name(t), t) + " | ".join(
            "[●](screens/%s.md#%s)" % (t, heading(a, t.startswith("pb")).lower()) if a in have else "" for a in every) + " |")
    out += ["", "| Psion application | Acorn name |", "|---|---|"] + ["| %s | %s |" % (a.capitalize(), ACORN[a]) for a in ("data", "word", "agenda", "sheet")]
    out += ["", "See [models.md](models.md) for instructions on how to load each ROM. See [keyboard.md](keyboard.md) for the keys.", ""]
    (WORK / "applications.md").write_text("\n".join(out))


def check_played(folder, tags):
    """Every hardware picture must come from the bitstreams in this folder and from the steps as they are now."""
    for tag in tags:
        v = psirun.VERSIONS[tag]
        image = screen.sha256(pathlib.Path(folder) / (v.image + ".rbf"))
        for f in (psirun.STEPS / tag).glob("*.steps"):
            if psirun.played(tag, f) != [image, screen.sha256(f)]:
                raise SystemExit("not played on this bitstream with these steps: %s/%s" % (tag, f.stem))


def main():
    source = sys.argv[1] if len(sys.argv) > 1 else ""
    if source == "hw" and len(sys.argv) > 2:
        tags = [t for t in psirun.VERSIONS if t in sys.argv[3:] or not sys.argv[3:]]
        if set(sys.argv[3:]) - set(tags):
            raise SystemExit("unknown version: " + " ".join(sorted(set(sys.argv[3:]) - set(tags))))
        check_played(sys.argv[2], tags)
    elif source in ("mame", "explore"):
        tags = sys.argv[2:] or list(psirun.VERSIONS)
    else:
        raise SystemExit(__doc__)
    shutil.rmtree(WORK, ignore_errors=True)                   # nothing of an earlier run stays
    with concurrent.futures.ProcessPoolExecutor(4) as pool:
        results = list(pool.map(page, [source] * len(tags), tags))
    for tag, count, unique, missing, _, closed in results:
        print("%-14s %4d screens, %4d different%s" % (tag, count, unique, ", missing: " + " ".join(missing) if missing else "")
              + (", never opened: " + " ".join(closed) if closed else ""))
    if source == "hw" and any(r[3] for r in results):
        raise SystemExit("pictures are missing")
    if source == "hw" and any(r[5] for r in results):
        raise SystemExit("menus are not complete, or not those of the MAME run")
    torn = sorted({case for r in results for case in r[4]})
    if torn:
        raise SystemExit("half-drawn pictures; play again with psirun.py hw --again: " + " ".join(torn))
    overview(source, results)
    print(WORK / "applications.md")
    if source == "hw":
        shutil.rmtree(DOCS / "screens", ignore_errors=True)
        shutil.copytree(WORK / "screens", DOCS / "screens")
        shutil.copy(WORK / "applications.md", DOCS)


if __name__ == "__main__":
    main()

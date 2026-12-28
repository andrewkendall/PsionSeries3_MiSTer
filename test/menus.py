"""Read the names in a pull-down menu from a picture of it.

The Psion's fonts are drawn on whole pixels, so a letter always looks the same.
font.json holds each shape once, with its text.
"""
import json
from pathlib import Path

import screen

FONT = Path(__file__).resolve().parent / "font.json"


def _shapes(rows, x0, x1, y0, y1, ink):
    """Runs of inked columns in a box: [(x, width, shape)], shape = rows as hex."""
    out, start = [], None
    for x in range(x0, x1 + 1):
        dark = x < x1 and any(rows[y][x] >= 1 if ink else rows[y][x] < 2 for y in range(y0, y1))
        if dark and start is None:
            start = x
        elif not dark and start is not None:
            bits = ["".join("1" if (rows[y][i] >= 1 if ink else rows[y][i] < 2) else "0" for i in range(start, x))
                    for y in range(y0, y1)]
            out.append((start, x - start, "%d:%s" % (x - start, ".".join("%x" % int(b, 2) for b in bits))))
            start = None
    return out


def layout(rows):
    """(box, row bands, tab band) of an open menu, or None."""
    big = len(rows) == 160
    top, pitch, bar = (26, 15, (26, 40)) if big else (14, 10, (14, 23))
    best, start = (0, 0), None
    for x in range(len(rows[0]) + 1):
        dark = x < len(rows[0]) and all(rows[y][x] == 2 for y in bar)
        if dark and start is None:
            start = x
        elif not dark and start is not None:
            if x - start > best[1] - best[0]:
                best = (start, x)
            start = None
    x0, x1 = best
    if x1 - x0 < 40:
        return None
    bands, y = [(top, top + pitch, False)], top + pitch
    while y + pitch <= len(rows):
        if sum(v > 0 for v in rows[y][x0:x1]) > 0.8 * (x1 - x0):
            if sum(v > 0 for v in rows[y + 1][x0:x1]) > 0.8 * (x1 - x0) or y + pitch + 1 > len(rows):
                break
            y += 1
            continue
        if any(sum(v > 0 for v in rows[y + k][x0 + 2:x1 - 2]) > 0.95 * (x1 - x0 - 4) for k in range(2, pitch - 2)):
            break
        bands.append((y, y + pitch, True))
        y += pitch
    return (x0, x1), bands, ((7, 22) if big else (3, 11))


def title(path, font=None):
    """The name on the open menu's tab."""
    font = font or json.loads(FONT.read_text())
    rows = screen.lcd(path)
    size, line, top, tall, space = ("L", 24, 7, 14, 4) if len(rows) == 160 else ("S", 12, 2, 9, 3)
    gaps, start = [], None
    for x, v in enumerate(rows[line]):
        if v == 0 and start is None:
            start = x
        elif v and start is not None:
            gaps.append((x - start, start, x))
            start = None
    (left, right), _, _ = layout(rows) or ((0, 0), None, None)
    _, x0, x1 = max((g for g in gaps if g[1] > left - 8 and g[2] < right + 8), default=(0, 0, 0))
    text, end = "", None
    for x, width, shape in _shapes(rows, x0, x1, top, top + tall, True):
        if shape in font[size]:
            text += (" " if end is not None and x - end >= space else "") + font[size][shape]
            end = x + width
    return _cyrillic(text)


def raw(path):
    rows = screen.lcd(path)
    found = layout(rows)
    if not found:
        return None
    (x0, x1), bands, tab = found
    size = "L" if len(rows) == 160 else "S"
    return size, [_shapes(rows, x0, x1, a, b - 1, ink) for a, b, ink in bands]     # the last row may hold a rule


LATIN, CYRILLIC = "aceopxyABCEHKMOPTXYk", "асеорхуАВСЕНКМОРТХУк"


def _cyrillic(text):
    """Letters both alphabets share have one shape: choose by the rest of the line."""
    if not any("\u0400" <= c <= "\u04ff" for c in text):
        return text
    words = []
    for w in text.replace("ьı", "ы").replace("Ьl", "Ы").split(" "):
        latin = [c for c in w if c.isascii() and c.isalpha()]
        words.append(w if any(c not in LATIN for c in latin) else w.translate(str.maketrans(LATIN, CYRILLIC)))
    return " ".join(words)


def read(path, font=None):
    """[(name, keys)] of the open menu; shapes not in the font read as U+FFFD."""
    font = font or json.loads(FONT.read_text())
    size, lines = raw(path) or ("L", [])
    space = 4 if size == "L" else 3
    out = []
    for line in lines:
        if any(width > 40 for _, width, _ in line):
            break                                # below the box
        text, end = "", None
        for x, width, shape in line:
            if end is not None:
                gap = x - end
                text += "\t" if gap > 9 else " " if gap >= space else ""
            text += font[size].get(shape, "\ufffd")
            end = x + width
        name, _, keys = text.partition("\t")
        name, keys = name.strip(), keys.replace("\t", " ").strip()
        if _cyrillic(name) != name or any("\u0400" <= c for c in name if c.isalpha()):
            head, mark, key = keys.rpartition("⌣")
            keys = head + mark + key.replace("Ьl", "Ы").translate(str.maketrans(LATIN, CYRILLIC))
        out.append((_cyrillic(name), keys))
    return out

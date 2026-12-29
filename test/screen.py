"""Read LCD screens from MAME snapshots and MiSTer screenshots as grey levels."""
import collections
import hashlib
import struct
import zlib


def sha256(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def read_png(path):
    """Rows of (r, g, b) from a non-interlaced 8-bit RGB, RGBA or palette PNG."""
    blob, pos, packed, palette = open(path, "rb").read(), 8, b"", None
    while pos < len(blob):
        size, kind = struct.unpack(">I4s", blob[pos:pos + 8])
        data = blob[pos + 8:pos + 8 + size]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", data)
        elif kind == b"PLTE":
            palette = [tuple(data[i:i + 3]) for i in range(0, size, 3)]
        elif kind == b"IDAT":
            packed += data
        pos += size + 12
    if colour not in (2, 3, 6) or interlace or (depth != 8 and colour != 3):
        raise ValueError("%s: unsupported PNG" % path)
    step = {2: 3, 3: 1, 6: 4}[colour]
    stride, raw, rows = (width * step * depth + 7) // 8, zlib.decompress(packed), []
    before = bytearray(stride)
    for y in range(height):
        mode, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if mode in (2, 4) and not any(line):        # the line above again
            line = before
        elif mode == 4:
            a = c = [0] * step
            for x in range(0, stride, step):
                b, now = before[x:x + step], []
                for i in range(step):
                    p, q, r = a[i], b[i], c[i]
                    da, db = q - r, p - r           # distances of the estimate a + b - c
                    dc = abs(da + db)
                    da, db = abs(da), abs(db)
                    now.append((line[x + i] + (p if da <= db and da <= dc else q if db <= dc else r)) & 255)
                line[x:x + step] = now
                a, c = now, b
        elif mode:
            for x in range(stride):
                a = line[x - step] if x >= step else 0
                b = before[x]
                if mode == 1:
                    p = a
                elif mode == 2:
                    p = b
                else:
                    p = (a + b) >> 1
                line[x] = (line[x] + p) & 255
        before = line
        if colour == 3:
            if depth == 8:
                index = line
            else:
                index = [(line[x * depth // 8] >> (8 - depth - x * depth % 8)) & ((1 << depth) - 1) for x in range(width)]
            rows.append([palette[i] for i in index])
        else:
            rows.append([tuple(line[x:x + 3]) for x in range(0, stride, step)])
    return rows


def lcd(path):
    """Grey levels at the panel's own resolution: 480x160 or 240x80, 0 = clear."""
    rows = read_png(path)
    if len(rows[0]) == 960:                      # the core draws wide pixels
        rows = [r[::2] for r in rows]
        if all(r[::2] == r[1::2] for r in rows) and all(rows[y] == rows[y + 1] for y in range(0, len(rows), 2)):
            rows = [r[::2] for r in rows[::2]]
    shades = sorted({p for r in rows for p in r}, key=lambda p: -sum(p))
    # Level by brightness: clear > 480 > grey > 330 > black, as sums of r+g+b.
    level = {p: 0 if sum(p) > 480 else 1 if sum(p) > 330 else 2 for p in shades}
    return [bytes(level[p] for p in r) for r in rows]


def difference(a, b):
    a, b = lcd(a), lcd(b)
    if (len(a), len(a[0])) != (len(b), len(b[0])):
        # an all-blank or symmetric 480x160 frame can look like a doubled 240x80 one
        def grow(m, n):
            return [bytes(v for v in r for _ in range(2)) for r in m for _ in range(2)] if len(m) < n else m
        n = max(len(a), len(b))
        a, b = grow(a, n), grow(b, n)
    return sum(p != q for r, s in zip(a, b) for p, q in zip(r, s))


# The Series 3 has no grey plane. Colours: the core's Authentic palette.
PALETTE = ((0xBB, 0xDB, 0xBB), (0x8F, 0xA8, 0x8A), (0x4A, 0x50, 0x3C))


def write_png(path, rows, scale=1):
    """Grey levels as a 2-bit palette PNG."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    if scale > 1:
        rows = [bytes(v for v in r for _ in range(scale)) for r in rows for _ in range(scale)]
    width, raw = len(rows[0]), bytearray()
    for r in rows:
        raw.append(0)
        r = r + bytes(-width % 4)
        raw += bytes(r[i] << 6 | r[i + 1] << 4 | r[i + 2] << 2 | r[i + 3] for i in range(0, len(r), 4))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, len(rows), 2, 3, 0, 0, 0))
                + chunk(b"PLTE", b"".join(bytes(c) for c in PALETTE)) + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
                + chunk(b"IEND", b""))

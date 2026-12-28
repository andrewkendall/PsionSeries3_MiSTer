#!/usr/bin/env python3
"""Audit Psion Series 3-family ROM archives against MAME's known dumps.

The ROMs stay outside git. By default the script checks ../../roms/variants,
or accepts an explicit directory containing merged/split .zip files and raw
images. Zip member directories are ignored; identity is by the dump filename,
size, CRC32 and SHA-1 recorded in rom_manifest.json.
"""
import argparse
import hashlib
import json
from pathlib import Path
import sys
from zipfile import ZipFile
import zlib


def digest(data):
    return len(data), f"{zlib.crc32(data) & 0xffffffff:08x}", hashlib.sha1(data).hexdigest()


def main():
    here = Path(__file__).resolve().parent
    parser = argparse.ArgumentParser()
    parser.add_argument("romdir", nargs="?", type=Path,
                        default=here.parent.parent / "roms" / "variants")
    args = parser.parse_args()
    manifest = json.loads((here / "rom_manifest.json").read_text())

    found = {}
    for path in sorted(args.romdir.rglob("*")):
        if not path.is_file():
            continue
        if path.suffix.lower() == ".zip":
            try:
                with ZipFile(path) as archive:
                    for member in archive.namelist():
                        if not member.endswith("/"):
                            found.setdefault(Path(member).name, []).append(
                                (digest(archive.read(member)), f"{path.name}:{member}"))
            except Exception as exc:
                print(f"BAD ARCHIVE {path}: {exc}")
                return 2
        elif path.suffix.lower() in (".bin", ".rom"):
            found.setdefault(path.name, []).append((digest(path.read_bytes()), str(path)))

    failures = 0
    present = 0
    optional_missing = 0
    for item in manifest:
        expected = (item["size"], item["crc32"], item["sha1"])
        candidates = found.get(item["file"], [])
        match = next((source for value, source in candidates if value == expected), None)
        if match:
            present += 1
            print(f"PASS {item['model']:<15} {item['file']}  [{match}]")
        elif item.get("optional"):
            optional_missing += 1
            print(f"MISS {item['model']:<15} {item['file']}  (known, not in public set)")
        else:
            failures += 1
            detail = "not found" if not candidates else f"wrong digest: {candidates}"
            print(f"FAIL {item['model']:<15} {item['file']}  ({detail})")

    print(f"\n{present}/{len(manifest)} known dumps present; "
          f"{optional_missing} optional acquisition gap; {failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

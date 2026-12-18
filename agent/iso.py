#!/usr/bin/env python3
"""Build a reproducible, non-bootable ISO 9660 + Joliet agent CD."""
from pathlib import Path
from struct import pack
import sys

SECTOR = 2048
# Constant timestamps keep the result independent of the build machine.
DATE = bytes((100, 1, 1, 0, 0, 0, 0))  # 2000-01-01 00:00 UTC
STAMP = b"2000010100000000\0"


def both(n, width=4):
    return n.to_bytes(width, "little") + n.to_bytes(width, "big")


def record(name, lba, size, directory=False):
    """An ISO directory record has an even length, including file ID padding."""
    length = (33 + len(name) + 1) & ~1
    return (bytes((length, 0)) + both(lba) + both(size) + DATE
            + bytes((2 if directory else 0, 0, 0)) + both(1, 2)
            + bytes((len(name),)) + name).ljust(length, b"\0")


def volume(image, files, joliet):
    # ZealOS ISOInit reads the supplementary descriptor and UCS-2BE names.
    encoding = "utf-16-be" if joliet else "ascii"
    base = 22 if joliet else 19  # little/big path tables, then root directory
    root = base + 2
    for i, order in enumerate(("<", ">")):
        table = pack(order + "BBIHBx", 1, 0, root, 1, 0)
        offset = (base + i) * SECTOR
        image[offset:offset + len(table)] = table

    dot = record(b"\0", root, SECTOR, True)
    entries = dot + record(b"\1", root, SECTOR, True)
    for name, lba, size in files:
        ident = name if joliet else name + ";1"
        entries += record(ident.encode(encoding), lba, size)
    image[root * SECTOR:root * SECTOR + len(entries)] = entries

    desc = bytearray(SECTOR)
    desc[:7] = bytes((2 if joliet else 1,)) + b"CD001\1"
    for start, length, label in ((8, 32, "ZEALOS"), (40, 32, "ZEALOUS"),
                                 (190, 128, ""), (318, 128, ""), (446, 128, ""),
                                 (574, 128, "ZEALOUS"), (702, 37, ""),
                                 (739, 37, ""), (776, 37, "")):
        width = length // (2 if joliet else 1)
        field = label.ljust(width).encode(encoding)
        desc[start:start + len(field)] = field
    desc[80:88] = both(len(image) // SECTOR)
    if joliet:
        desc[88:91] = b"%/E"
    desc[120:140] = both(1, 2) * 2 + both(SECTOR, 2) + both(len(table))
    desc[140:144] = pack("<I", base)
    desc[148:152] = pack(">I", base + 1)
    desc[156:190] = dot
    desc[813:881] = STAMP * 2 + b"0" * 16 + b"\0" + STAMP
    desc[881] = 1
    offset = (17 if joliet else 16) * SECTOR
    image[offset:offset + SECTOR] = desc


def build(binary, loader):
    # Sectors 0-15 are reserved, 16-18 contain the descriptors, 19-24
    # hold the two directory trees. Both trees share the same file extents.
    image = bytearray(25 * SECTOR)
    image[18 * SECTOR:18 * SECTOR + 7] = b"\xffCD001\1"
    files = []
    for name, data in (("XEN.BIN", binary), ("XEN.ZC", loader)):
        if not data:
            raise ValueError(name + " must not be empty")
        files.append((name, len(image) // SECTOR, len(data)))
        image.extend(data)
        image.extend(bytes(-len(data) % SECTOR))
    image.extend(bytes(150 * SECTOR))  # allow optical drive read-ahead
    for joliet in (False, True):
        volume(image, files, joliet)
    return image


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit("Usage: python3 iso.py XEN.BIN XEN.ZC output.iso")
    binary, loader, dest = map(Path, sys.argv[1:])
    if dest.resolve() in {binary.resolve(), loader.resolve()}:
        sys.exit("Output must differ from both inputs")
    dest.write_bytes(build(binary.read_bytes(), loader.read_bytes()))

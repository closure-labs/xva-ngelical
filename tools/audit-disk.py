#!/usr/bin/env python3
"""Inspect a 2 GiB ZealOS raw disk read-only without mounting it (Python 3.10+).

This checks installed files and embedded version strings. Verify source hashes
separately and review upstream licenses and third-party notices before publishing.
"""
import argparse
from pathlib import Path
import re
import struct

SECTOR = 512
SIZE = 2 << 30


def require(ok, message):
    if not ok:
        raise ValueError(message)


def number(data, offset, length=4):
    return int.from_bytes(data[offset:offset+length], 'little')


class Fat32:
    """Read only the files needed for the audit. Bound all reads to the partition."""

    def __init__(self, disk, start, sectors):
        self.disk = disk
        disk.seek(start * SECTOR)
        boot = disk.read(SECTOR)
        reserved, copies = number(boot, 14, 2), boot[16]
        fat_size, cluster = number(boot, 36), boot[13]
        first = reserved + copies * fat_size
        require(number(boot, 11, 2) == SECTOR and boot[510:] == b'\x55\xaa'
                and number(boot, 32) == sectors and cluster in (1, 2, 4, 8, 16, 32, 64, 128)
                and reserved and copies in (1, 2) and 0 < fat_size <= 32768
                and first < sectors, 'invalid FAT32 geometry')
        self.limit = (sectors - first) // cluster + 2
        require(65527 <= self.limit <= fat_size * SECTOR // 4, 'invalid FAT32 size')
        self.base = (start + first) * SECTOR
        self.unit = cluster * SECTOR
        disk.seek((start + reserved) * SECTOR)
        self.fat = disk.read(fat_size * SECTOR)
        self.root = number(boot, 44)
        self.cache = {}

    def chain(self, block, limit):
        data = bytearray()
        seen = set()
        while block < 0x0ffffff8:
            require(2 <= block < self.limit and block not in seen and len(data) < limit,
                    'invalid FAT chain or unexpected file size')
            seen.add(block)
            self.disk.seek(self.base + (block - 2) * self.unit)
            data.extend(self.disk.read(self.unit))
            block = number(self.fat, block * 4) & 0x0fffffff
        return bytes(data)

    def directory(self, block):
        if block in self.cache:
            return self.cache[block]
        entries = {}
        data = self.chain(block, 1 << 20)
        long_name = b''
        for offset in range(0, len(data), 32):
            e = data[offset:offset+32]
            if e[0] == 0:
                break
            if e[0] == 0xe5:
                long_name = b''
                continue
            if e[11] == 15:
                long_name = e[1:11] + e[14:26] + e[28:] + long_name
                require(len(long_name) <= 520, 'invalid long filename')
                continue
            if long_name:
                name = long_name.decode('utf-16le').rstrip('\0\uffff')
            else:
                name = '.'.join(p.decode('cp437').rstrip() for p in (e[:8], e[8:11]) if p.strip())
            long_name = b''
            if e[11] & 8:
                continue
            key = name.casefold()
            require(key not in entries, 'duplicate directory entry')
            first = number(e, 20, 2) << 16 | number(e, 26, 2)
            entries[key] = (first, number(e, 28), bool(e[11] & 16))
        self.cache[block] = entries
        return entries

    def read(self, path):
        block = self.root
        parts = path.casefold().split('/')
        for i, part in enumerate(parts):
            entry = self.directory(block).get(part)
            require(entry and entry[2] == (i < len(parts) - 1), f'missing {path}')
            block, size, _ = entry
        require(0 < size <= 16 << 20, f'invalid size for {path}')
        data = self.chain(block, size)
        require(len(data) >= size, f'truncated {path}')
        return data[:size]


def versions(read):
    source = read('Kernel/KGlobals.ZC')
    major = re.findall(rb'\bsys_os_version\s*=\s*([0-9]+\.[0-9]{2})\s*;', source)
    sub = re.findall(rb'\bsys_os_version_sub\s*=\s*([0-9]+)\s*;', source)
    require(len(major) == len(sub) == 1, 'cannot identify ZealOS version')
    releases = set()
    for path in ('EFI/BOOT/BOOTX64.EFI', 'EFI/BOOT/BOOTIA32.EFI', 'Boot/Limine-BIOS.SYS'):
        data = read(path)
        if path.endswith('.EFI'):
            require(data.startswith(b'MZ'), f'invalid {path}')
        matches = set(re.findall(rb'Limine ([0-9]+\.[0-9]+\.[0-9]+)(?=\x00|\s)', data))
        require(len(matches) == 1, f'cannot identify Limine version in {path}')
        releases.update(matches)
    require(len(releases) == 1, 'inconsistent Limine releases')
    return (major[0] + b'.' + sub[0]).decode(), releases.pop().decode()


def audit(read):
    require(read('Boot/ZealBooter.ELF').startswith(b'\x7fELF\x02'), 'invalid ZealBooter')
    for path in ('Boot/Kernel.ZXE', 'Compiler/Compiler.ZXE'):
        require(read(path)[4:8] == b'ZXE\0', f'invalid {path}')
    read('Home/MakeHome.ZC')
    config = read('Boot/Limine.CONF')
    for index in (1, 2):
        for file in ('ZealBooter.ELF', 'Kernel.ZXE'):
            require(f'boot({index}):/Boot/{file}'.encode() in config,
                    f'missing Limine boot target on partition {index}')
    return versions(read)


def inspect(path):
    require(path.is_file() and path.stat().st_size == SIZE, 'expected a 2 GiB raw image')
    with path.open('rb') as disk:
        mbr = disk.read(SECTOR)
        require(mbr[510:] == b'\x55\xaa' and not any(mbr[478:510]), 'expected two MBR partitions')
        end = 1
        found = []
        for offset in (446, 462):
            flag, kind, start, count = struct.unpack_from('<B3xB3xII', mbr, offset)
            end_check = start + count
            require(flag == 128 and kind in (11, 12) and start >= end
                    and count > 0 and end_check <= SIZE // SECTOR, 'unexpected partition layout')
            end = end_check
            found.append(audit(Fat32(disk, start, count).read))
        require(found[0] == found[1], 'versions on C and D differ')
        return found[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--disk', required=True, type=Path)
    parser.add_argument('--version', help='expected ZealOS version, e.g. 2.03.122')
    parser.add_argument('--limine', help='expected Limine version, e.g. 12.11.3')
    args = parser.parse_args()
    zeal, limine = inspect(args.disk)
    if args.version is not None:
        require(args.version == zeal, f'unexpected ZealOS version {zeal}')
    if args.limine is not None:
        require(args.limine == limine, f'unexpected Limine version {limine}')
    print(f'ZealOS={zeal}')
    print(f'Limine={limine}')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError) as exc:
        raise SystemExit(str(exc))

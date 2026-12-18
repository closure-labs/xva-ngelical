#!/usr/bin/env python3
"""Create, verify or restore a ZealOS XCP-ng 8.3 appliance off-host.

Use only an independently verified, clean, unbooted raw VDI. The metadata
comes from a fixed profile. All bytes on the guest disk, including unused
sectors, are preserved. Requires Python 3.10+ and libxxhash on Linux.
"""
import argparse
import ctypes
import ctypes.util
import gzip
import hashlib
import io
import os
from pathlib import Path
import re
import tarfile
import tempfile
import uuid
from xml.etree import ElementTree as ET


GIB = 1 << 30
NULL = 'OpaqueRef:NULL'
FIRMWARE = 'zealous-xen-20261117-3.fc45.fd'
VERSION = '2.03.122'
VM, SYSTEM, DVD, DISK, SR = (f'Ref:{i}' for i in range(1, 6))
EPOCH = object()


def encode(value):
    """Encode the typed XML-RPC values used in XAPI's ova.xml."""
    el = ET.Element('value')
    if isinstance(value, dict):
        obj = ET.SubElement(el, 'struct')
        for key, val in value.items():
            pair = ET.SubElement(obj, 'member')
            ET.SubElement(pair, 'name').text = key
            pair.append(encode(val))
    elif isinstance(value, list):
        data = ET.SubElement(ET.SubElement(el, 'array'), 'data')
        data.extend(encode(v) for v in value)
    elif isinstance(value, bool):
        ET.SubElement(el, 'boolean').text = '1' if value else '0'
    elif value is EPOCH:
        ET.SubElement(el, 'dateTime.iso8601').text = '19700101T00:00:00Z'
    elif isinstance(value, float):
        ET.SubElement(el, 'double').text = format(value, 'g')
    elif isinstance(value, str):
        el.text = value
    else:
        raise TypeError(type(value))
    return el


def project(release):
    # Both published 2.03.122 images use this original UUID namespace and
    # description. Byte-for-byte verification depends on preserving them.
    return 'Zealous' if release == '2.03.122' else 'XVA-ngelical'


def record(release, kind, ref, **fields):
    # These identity placeholders are generated independently of the source
    # host. Import with preserve=false to assign fresh identities.
    seed = f'https://github.com/closure-labs/{project(release).lower()}#xva/{release}/{kind}/{ref}'
    snapshot = dict(uuid=str(uuid.uuid5(uuid.NAMESPACE_URL, seed)),
                    allowed_operations=[], current_operations={}, other_config={})
    snapshot.update(fields)
    return {'class': kind, 'id': ref, 'snapshot': snapshot}


def metadata(release=VERSION):
    if not re.fullmatch(r'(?:0|[1-9][0-9]{0,3})\.[0-9]{2}\.(?:0|[1-9][0-9]{0,9})', release):
        raise ValueError('expected a ZealOS version such as 2.03.122')
    version = dict(hostname='localhost', date='19700101T00:00:00Z',
                   product_version='8.3.0', product_brand='XCP-ng',
                   build_number='8.3.0', xapi_major='26', xapi_minor='1', export_vsn='2')
    vm = record(
        release, 'VM', VM, name_label='ZealOS Appliance',
        name_description=f'ZealOS {release}. Prepare the {project(release)} AHCI launcher and Xen firmware before starting.',
        power_state='Halted', user_version='1', is_a_template=False, is_default_template=False,
        suspend_VDI=NULL, resident_on=NULL, scheduled_to_be_resident_on=NULL, affinity=NULL,
        memory_overhead='0', memory_target=str(GIB), memory_static_max=str(GIB),
        memory_static_min=str(GIB), memory_dynamic_max=str(GIB), memory_dynamic_min=str(GIB),
        VCPUs_params={}, VCPUs_max='1', VCPUs_at_startup='1',
        actions_after_softreboot='soft_reboot', actions_after_shutdown='destroy',
        actions_after_reboot='restart', actions_after_crash='restart', consoles=[],
        VIFs=[], VBDs=[SYSTEM, DVD], VUSBs=[], crash_dumps=[], VTPMs=[],
        PV_bootloader='', PV_kernel='', PV_ramdisk='', PV_args='', PV_bootloader_args='',
        PV_legacy_args='', HVM_boot_policy='BIOS order',
        HVM_boot_params={'order': 'cd', 'firmware': 'uefi'}, HVM_shadow_multiplier=1.0,
        platform={'device-model': 'qemu-upstream-compat', 'secureboot': 'false',
                  'videoram': '16', 'vga': 'std', 'ovmf-override': FIRMWARE,
                  'cores-per-socket': '1', 'nx': 'true', 'acpi': '1', 'apic': 'true',
                  'pae': 'true', 'hpet': 'true'},
        PCI_bus='', domid='-1', domarch='', last_boot_CPU_flags={}, is_control_domain=False,
        metrics=NULL, guest_metrics=NULL, last_booted_record='', recommendations='',
        xenstore_data={}, ha_always_run=False, ha_restart_priority='', is_a_snapshot=False,
        snapshot_of=NULL, snapshots=[], snapshot_time=EPOCH, transportable_snapshot_id='',
        blobs={}, tags=[], blocked_operations={}, snapshot_info={}, snapshot_metadata='',
        parent=NULL, children=[], bios_strings={}, protection_policy=NULL,
        is_snapshot_from_vmpp=False, snapshot_schedule=NULL, is_vmss_snapshot=False,
        appliance=NULL, start_delay='0', shutdown_delay='0', order='0', VGPUs=[],
        attached_PCIs=[], suspend_SR=NULL, version='0', generation_id='',
        hardware_platform_version='0', has_vendor_device=False, requires_reboot=False,
        reference_label='other-install-media', domain_type='hvm', NVRAM={},
        pending_guidances=[], pending_guidances_recommended=[], pending_guidances_full=[],
        groups=[], secureboot_certificates_state='ok')
    vbd = dict(VM=VM, device='', bootable=True, unpluggable=True, storage_lock=False,
               currently_attached=False, status_code='0', status_detail='',
               runtime_properties={}, qos_algorithm_type='', qos_algorithm_params={},
               qos_supported_algorithms=[], metrics=NULL)
    system = record(release, 'VBD', SYSTEM, VDI=DISK, userdevice='1', mode='RW', type='Disk',
                    empty=False, **vbd)
    dvd = record(release, 'VBD', DVD, VDI=NULL, userdevice='2', mode='RO', type='CD',
                 empty=True, **vbd)
    disk = record(
        release, 'VDI', DISK, name_label='ZealOS system', name_description='', SR=SR, VBDs=[SYSTEM],
        crash_dumps=[], virtual_size=str(2*GIB), physical_utilisation='0', type='user',
        sharable=False, read_only=False, storage_lock=False, location='', managed=True,
        missing=False, parent=NULL, xenstore_data={}, sm_config={}, is_a_snapshot=False,
        snapshot_of=NULL, snapshots=[], snapshot_time=EPOCH, tags=[], allow_caching=False,
        on_boot='persist', metadata_of_pool=NULL, metadata_latest=False,
        is_tools_iso=False, cbt_enabled=False)
    # Native full import maps this placeholder to the operator's selected SR.
    sr = record(
        release, 'SR', SR, name_label='Virtual disks', name_description='', VDIs=[DISK], PBDs=[],
        virtual_allocation='0', physical_utilisation='0', physical_size='0', type='ext',
        content_type='user', shared=False, tags=[], sm_config={}, blobs={},
        local_cache_enabled=False, introduced_by=NULL, clustered=False, is_tools_sr=False)
    return ET.tostring(encode(dict(version=version, objects=[vm, system, dvd, disk, sr])),
                       encoding='utf-8', short_empty_elements=False)


CHUNK = 1 << 20
SIZE = 2*GIB
COUNT = SIZE // CHUNK
ZERO = bytes(CHUNK)
_xxh64 = ctypes.CDLL(ctypes.util.find_library('xxhash') or 'libxxhash.so.0').XXH64
_xxh64.argtypes = ctypes.c_char_p, ctypes.c_size_t, ctypes.c_uint64
_xxh64.restype = ctypes.c_uint64


def require(condition, what):
    if not condition:
        raise ValueError(what)


def checksum(data):
    return f'{_xxh64(data, len(data), 0):016X}'.encode('ascii')


def add(tar, name, data):
    # Do not copy the original host's ownership, dates, paths or extra headers.
    info = tarfile.TarInfo(name)
    info.size = len(data)
    info.mode = 0o644
    tar.addfile(info, io.BytesIO(data))


def unpack_member(tar, entry, size):
    require(entry is not None and entry.isreg() and entry.size == size,
            'unexpected XVA member length or type')
    with tar.extractfile(entry) as f:
        data = f.read()
    require(len(data) == size, 'truncated XVA')
    return data


def read_xml(tar):
    first = tar.next()
    require(first is not None and first.name == 'ova.xml' and 0 < first.size < 8*CHUNK,
            'expected ova.xml as the first entry')
    return unpack_member(tar, first, first.size)


def check_stream(path, xml, prefix, restore=None):
    """Check identities, order, sizes and inline checksums. Reconstruct SHA-256."""
    disk = hashlib.sha256()
    pos = count = 0
    with tarfile.open(path, 'r:*') as tar:
        require(read_xml(tar) == xml, 'unexpected XVA metadata')
        while True:
            entry = tar.next()
            if entry is None:
                break
            num = int(entry.name[-8:])
            require(entry.name == f'{prefix}/{num:08d}' and pos <= num < COUNT
                    and (pos or num == 0), 'invalid VDI prefix, first chunk or ordering')
            data = unpack_member(tar, entry, CHUNK)
            item = tar.next()
            require(item is not None and item.name == entry.name + '.xxhash',
                    'missing XXH64 record')
            require(unpack_member(tar, item, 16) == checksum(data), 'invalid XXH64')
            if restore is not None and data != ZERO:
                restore.seek(num * CHUNK)
                restore.write(data)
            for _ in range(pos, num):
                disk.update(ZERO)
            disk.update(data)
            pos = num + 1
            count += 1
    require(pos == COUNT, 'missing final VDI chunk')
    if restore is not None:
        restore.truncate(SIZE)
    return disk.hexdigest(), count


def build(path, xml, prefix, raw):
    disk = hashlib.sha256()
    with path.open('xb') as output:
        with gzip.GzipFile(filename='', mode='wb', fileobj=output, mtime=0, compresslevel=6) as gz, \
                tarfile.open(fileobj=gz, mode='w|', format=tarfile.USTAR_FORMAT) as tar, \
                raw.open('rb') as f:
            add(tar, 'ova.xml', xml)
            for num in range(COUNT):
                data = f.read(CHUNK)
                require(len(data) == CHUNK, 'truncated VDI')
                disk.update(data)
                if num in (0, COUNT-1) or data != ZERO:
                    name = f'{prefix}/{num:08d}'
                    add(tar, name, data)
                    add(tar, name + '.xxhash', checksum(data))
            require(not f.read(1), 'unexpected extra bytes in VDI')
    sha, count = check_stream(path, xml, prefix)
    require(sha == disk.hexdigest(), 'reconstructed VDI differs')
    return sha, count


def digest(path):
    sha = hashlib.sha256()
    with path.open('rb') as f:
        for part in iter(lambda: f.read(CHUNK), b''):
            sha.update(part)
    return sha.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--raw', type=Path, help='clean 2 GiB raw guest disk')
    source.add_argument('--verify', type=Path, help='check a built native XVA')
    parser.add_argument('--version', default=VERSION, help=f'ZealOS version (default {VERSION})')
    parser.add_argument('--restore-to', type=Path, help='new raw disk path, only with --verify')
    parser.add_argument('--disk-sha256', required=True, help='expected SHA-256 of the raw disk')
    parser.add_argument('--output', type=Path, help='new .xva path when packaging a raw disk')
    args = parser.parse_args()
    if bool(args.raw) != bool(args.output):
        parser.error('--raw and --output must be used together')
    if args.restore_to and not args.verify:
        parser.error('--restore-to requires --verify')
    expected = args.disk_sha256.lower()
    if len(expected) != 64 or set(expected) - set('0123456789abcdef'):
        parser.error('expected exactly 64 SHA-256 hex digits')
    xml = metadata(args.version)
    if args.raw:
        require(args.raw.is_file() and args.raw.stat().st_size == SIZE,
                'expected a regular raw 2 GiB VDI')
        require(digest(args.raw) == expected, 'source disk SHA-256 mismatch')
        path = args.output
        with tempfile.TemporaryDirectory(dir=path.parent) as td:
            temporary = Path(td) / 'image.xva'
            sha, count = build(temporary, xml, DISK, args.raw)
            require(sha == expected, 'source disk changed during packaging')
            os.link(temporary, path)
    elif args.restore_to:
        path = args.verify
        # Only publish the new file after verifying the sparse reconstruction.
        with tempfile.TemporaryDirectory(dir=args.restore_to.parent) as td:
            temporary = Path(td) / 'disk.img'
            with temporary.open('xb') as target:
                os.fchmod(target.fileno(), 0o600)
                sha, count = check_stream(path, xml, DISK, target)
            require(sha == expected and digest(temporary) == expected, 'disk SHA-256 mismatch')
            os.link(temporary, args.restore_to)
    else:
        path = args.verify
        sha, count = check_stream(path, xml, DISK)
        require(sha == expected, 'disk SHA-256 mismatch')
    print('Raw disk SHA-256', sha)
    print('Stored 1 MiB chunks', count)
    print('XVA bytes', path.stat().st_size)
    print('XVA SHA-256', digest(path))


if __name__ == '__main__':
    try:
        main()
    except (OSError, EOFError, tarfile.TarError, ValueError) as exc:
        raise SystemExit(str(exc))

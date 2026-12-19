"""Offline tests for tools/build-xva.py. Requires Python 3.10+ and libxxhash."""
import contextlib
import gzip
import hashlib
import importlib.util
import io
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch
import xmlrpc.client

sys.dont_write_bytecode = True
script = Path(__file__).resolve().parents[1] / 'tools' / 'build-xva.py'
spec = importlib.util.spec_from_file_location('builder', script)
builder = importlib.util.module_from_spec(spec)
spec.loader.exec_module(builder)
audit_spec = importlib.util.spec_from_file_location('audit', script.with_name('audit-disk.py'))
audit = importlib.util.module_from_spec(audit_spec)
audit_spec.loader.exec_module(audit)


class ApplianceTests(unittest.TestCase):
    def test_versions(self):
        self.assertEqual(hashlib.sha256(builder.metadata('2.03.122')).hexdigest(),
                         '2eda3136d84a8123f6a8404de203f51d43b972f5cdfb522e26fb4339d361ffaa')
        with self.assertRaises(TypeError):
            builder.metadata()
        self.assertIn(b'ZealOS 2.04.1.', builder.metadata('2.04.1'))
        self.assertIn(b'XVA-ngelical AHCI launcher', builder.metadata('2.04.1'))
        for value in ('2.03', 'x', '1.2.3', '2.03.122/', '2.03.122\n'):
            with self.subTest(version=value), self.assertRaises(ValueError):
                builder.metadata(value)

    def test_disk_versions(self):
        files = {
            'Kernel/KGlobals.ZC': b'sys_os_version = 2.03;\nU64 sys_os_version_sub = 122;',
            'EFI/BOOT/BOOTX64.EFI': b'MZ Limine 12.11.3\0',
            'EFI/BOOT/BOOTIA32.EFI': b'MZ Limine 12.11.3 (ia-32, UEFI)',
            'Boot/Limine-BIOS.SYS': b'Limine 12.11.3\0',
        }
        self.assertEqual(audit.versions(files.__getitem__), ('2.03.122', '12.11.3'))
        for name, value in (('Kernel/KGlobals.ZC', b''),
                            ('Boot/Limine-BIOS.SYS', b'Limine 12.11.4\0'),
                            ('EFI/BOOT/BOOTX64.EFI', b'MZ Limine 12.11.3-dev\0')):
            with self.subTest(path=name), self.assertRaises(ValueError):
                audit.versions((files | {name: value}).__getitem__)

    def test_profile(self):
        xml = builder.metadata('2.04.1')
        model = xmlrpc.client.loads(b'<params><param>' + xml + b'</param></params>')[0][0]
        self.assertEqual(model['version']['hostname'], 'localhost')
        objects = model['objects']
        self.assertCountEqual([o['class'] for o in objects], ['VM', 'VBD', 'VBD', 'VDI', 'SR'])
        records = {o['id']: o['snapshot'] for o in objects}
        self.assertEqual(len({r['uuid'] for r in records.values()}), 5)
        self.assertTrue(all(not r['other_config'] for r in records.values()))
        vm = records[builder.VM]
        self.assertEqual(vm['power_state'], 'Halted')
        self.assertEqual(vm['HVM_boot_params'], {'firmware': 'uefi', 'order': 'cd'})
        self.assertEqual(vm['platform']['ovmf-override'], builder.FIRMWARE)
        self.assertEqual(vm['platform']['secureboot'], 'false')
        self.assertEqual(vm['VIFs'], [])
        self.assertEqual(vm['NVRAM'], {})
        for field in ('affinity', 'resident_on', 'scheduled_to_be_resident_on'):
            self.assertEqual(vm[field], 'OpaqueRef:NULL')
        disk, cd = sorted((records[k] for k in vm['VBDs']), key=lambda v: v['userdevice'])
        self.assertEqual((disk['userdevice'], disk['type'], disk['mode']), ('1', 'Disk', 'RW'))
        self.assertEqual((cd['userdevice'], cd['type'], cd['empty']), ('2', 'CD', True))
        vdi = records[disk['VDI']]
        self.assertEqual(vdi['virtual_size'], str(2 << 30))
        self.assertEqual(records[vdi['SR']]['VDIs'], [disk['VDI']])

    def invoke(self, digest, *args):
        version = [] if '--version' in args else ['--version', '2.03.122']
        argv = [str(script), '--disk-sha256', digest, *version, *map(str, args)]
        with patch.object(sys, 'argv', argv), contextlib.redirect_stdout(io.StringIO()):
            builder.main()

    def test_sparse_archive(self):
        # Shrink the stream only. Keep native 1 MiB chunks and the real XML profile.
        data = builder.ZERO * 2 + b'X' * builder.CHUNK + builder.ZERO * 2
        sha = hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as td, patch.multiple(builder, COUNT=5, SIZE=len(data)):
            raw, xva, bad = [Path(td) / f for f in ('disk.img', 'vm.xva', 'bad.xva')]
            raw.write_bytes(data)
            args = ('--raw', raw, '--output', xva)
            with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                self.invoke('0' * 64, *args)
            self.assertFalse(xva.exists())
            self.invoke(sha, *args)
            with self.assertRaises(FileExistsError):
                self.invoke(sha, *args)
            self.invoke(sha, '--verify', xva)
            restored = Path(td) / 'restored.img'
            restore = ('--verify', xva, '--restore-to', restored)
            with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                self.invoke('0' * 64, *restore)
            self.assertFalse(restored.exists())
            self.invoke(sha, *restore)
            self.assertEqual(restored.read_bytes(), data)
            self.assertEqual(restored.stat().st_mode & 0o777, 0o600)
            with self.assertRaises(FileExistsError):
                self.invoke(sha, '--verify', xva, '--restore-to', xva)
            updated = Path(td) / 'next.xva'
            self.invoke(sha, '--raw', raw, '--output', updated, '--version', '2.04.1')
            self.invoke(sha, '--verify', updated, '--version', '2.04.1')
            with self.assertRaisesRegex(ValueError, 'unexpected XVA metadata'):
                self.invoke(sha, '--verify', updated)
            with tarfile.open(xva) as tar:
                blocks = [f'{builder.DISK}/{i:08d}' for i in (0, 2, 4)]
                pairs = [name for b in blocks for name in (b, b + '.xxhash')]
                self.assertEqual(tar.getnames(), ['ova.xml', *pairs])
                # XXH64 of one zero-filled 1 MiB block, seed zero.
                self.assertEqual(tar.extractfile(pairs[1]).read(), b'87D2A1B6E1163EF1')
                last = tar.getmember(blocks[-1]).offset
            plain = gzip.decompress(xva.read_bytes())
            for msg, altered in (
                ('invalid XXH64', plain.replace(b'87D2A1B6E1163EF1', b'0' * 16, 1)),
                ('unexpected XVA metadata', plain.replace(b'localhost', b'elsewhere', 1)),
                ('missing final VDI chunk', plain[:last] + bytes(1024)),
            ):
                with self.subTest(error=msg), self.assertRaisesRegex(ValueError, msg):
                    bad.write_bytes(gzip.compress(altered))
                    self.invoke(sha, '--verify', bad, '--restore-to', Path(td) / 'failed.img')
                self.assertFalse((Path(td) / 'failed.img').exists())


if __name__ == '__main__':
    unittest.main()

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


class ApplianceTests(unittest.TestCase):
    def test_profile(self):
        xml = builder.metadata()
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
        argv = [str(script), '--disk-sha256', digest, *map(str, args)]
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
            with self.assertRaisesRegex(ValueError, 'SHA-256 mismatch'):
                self.invoke('0' * 64, '--verify', xva)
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
                    self.invoke(sha, '--verify', bad)


if __name__ == '__main__':
    unittest.main()

"""Offline checks for release selection and the Packer validation gate."""
import contextlib
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
script = Path(__file__).resolve().parents[1] / 'tools' / 'appliance.py'
spec = importlib.util.spec_from_file_location('build', script)
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)
driver = importlib.util.spec_from_file_location('guest', script.with_name('zealos-vm.py'))
guest = importlib.util.module_from_spec(driver)
driver.loader.exec_module(guest)

COMMIT = 'a' * 40
ISO = b'fixture ISO'
SHA = hashlib.sha256(ISO).hexdigest()
NAME = 'ZealOS-BSD2-UEFI-2026-01-01-00_00_00.iso'
URL = f'https://github.com/{build.PROJECT}/releases/download/latest/{NAME}'
RELEASE = dict(name=f'Pre-Built ISOs [{COMMIT}]', draft=False, prerelease=False, tag_name='latest',
               assets=[dict(name=NAME, browser_download_url=URL, digest='sha256:' + SHA, size=len(ISO))])


class BuildTests(unittest.TestCase):
    def test_wrapped_installation_status(self):
        import textwrap
        for width in (31, 41, 63):
            entries = [f'{d}:/ drive added as a Limine.CONF menu entry.' for d in 'CD']
            text = '\n'.join(f'?{row:<{width}}? Other window ?'
                             for msg in entries + ['Reboot Now (y or n)?']
                             for row in textwrap.wrap(msg, width))
            self.assertTrue(guest.installation_complete(text))
            self.assertFalse(guest.installation_complete(text.replace('D:/', 'C:/')))
            self.assertFalse(guest.installation_complete(text.replace('Reboot Now', 'Waiting')))

    def test_lost_keys(self):
        vm = guest.Console(None, None, None, 'install', '2.03.122')
        command = 'winmgr.ideal_refresh_tS=tS+15;'
        truncated = 'winmgal_refresh_tS=tS+15;'
        sent = []
        vm.key = lambda *codes: sent.append(codes)
        vm.screen = lambda: '?T:/Home>' + truncated + '       ?'
        calls = []

        def wait(name, matches, timeout):
            calls.append(name)
            self.assertFalse(matches(vm.screen()))
            self.assertFalse(matches('?T:/Home>' + command + 'a      ?'))
            if len(calls) == 1:
                raise TimeoutError()
            self.assertTrue(matches('?T:/Home>' + command + '       ?'))

        vm.wait = wait
        vm.type_line(command)
        self.assertEqual(sent.count(('backspace',)), len(truncated) - 5)
        self.assertEqual(sent.count(('ret',)), 1)
        self.assertEqual(sent[-1], ('ret',))
        self.assertEqual(sent[len(command) + len(truncated) - 5:], sent[5:len(command)] + [('ret',)])
        sent.clear()
        with patch.object(vm, 'wait', side_effect=TimeoutError), self.assertRaises(TimeoutError):
            vm.type_line(command)
        self.assertNotIn(('ret',), sent)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name) / 'work'
        config = patch.multiple(build, WORK=self.work, DIST=self.work/'dist',
                                DISK=self.work/'system.img', EVIDENCE=self.work/'evidence')
        config.start()
        self.addCleanup(config.stop)

    def test_selection(self):
        self.assertEqual(build.source(RELEASE)['iso_sha256'], SHA)
        for changes in [dict(draft=True), dict(prerelease=True), dict(name='no commit'),
                        dict(tag_name='other'), dict(assets=[]), dict(assets=RELEASE['assets'] * 2)]:
            with self.assertRaises((ValueError, subprocess.CalledProcessError)):
                build.source(dict(RELEASE, **changes))
        for changes in [dict(browser_download_url=URL.replace('github.com', 'invalid.example')),
                        dict(digest=None), dict(size=0)]:
            with self.assertRaises(subprocess.CalledProcessError):
                build.source(dict(RELEASE, assets=[dict(RELEASE['assets'][0], **changes)]))

    def test_version(self):
        with patch.object(build, 'raw', return_value='sys_os_version = 2.04; sys_os_version_sub=998;'):
            self.assertEqual(build.version_at(COMMIT), '2.04.998')
        with patch.object(build, 'raw', return_value='unexpected'):
            with self.assertRaises(ValueError):
                build.version_at(COMMIT)
            with self.assertRaises(ValueError):
                build.notices(dict(source_commit=COMMIT, version='2.04.998', limine='12.11.3'))

    def test_bad_download_stops_before_boot(self):
        def wrong(url, limit, output):
            output.write_bytes(b'fixture BAD')
        with patch.object(build, 'resolve', return_value=build.source(RELEASE)), \
             patch.object(build, 'version_at', return_value='2.04.998'), \
             patch.object(build, 'fetch', side_effect=wrong), patch.object(build, 'vm') as vm, \
             contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(ValueError, 'digest'):
                build.install()
            vm.assert_not_called()
        self.assertFalse(build.DIST.exists())

    def test_publish_only_after_booting_reconstruction(self):
        self.work.mkdir()
        build.DISK.write_bytes(b'installed')
        info = dict(build.source(RELEASE), version='2.03.122', disk_sha256=build.digest(build.DISK))
        (self.work / 'installed.json').write_text(json.dumps(info))

        def fake_builder(cmd, **kwargs):
            if '--output' in cmd:
                cmd[-1].write_bytes(b'archive')
            else:
                self.assertIn('--restore-to', cmd)
                cmd[-1].write_bytes(build.DISK.read_bytes())

        def fake_test(mode, path, version):
            self.assertEqual(mode, 'test')
            self.assertNotEqual(path, build.DISK)
            self.assertEqual(path.read_bytes(), b'installed')
            self.assertFalse(build.DIST.exists())
            if fail:
                raise RuntimeError('guest boot failed')

        with patch.object(build, 'audit', return_value='12.11.3'), \
             patch.object(build, 'notices', return_value='LICENSE'), \
             patch.object(subprocess, 'run', side_effect=fake_builder), \
             patch.object(subprocess, 'check_output', return_value='QEMU'), \
             patch.object(build, 'vm', side_effect=fake_test), contextlib.redirect_stdout(io.StringIO()):
            fail = True
            with self.assertRaisesRegex(RuntimeError, 'boot failed'):
                build.validate()
            self.assertFalse(build.DIST.exists())
            fail = False
            build.validate()
            self.assertTrue(json.loads((build.DIST/'BUILD.json').read_text())['verified'])
            self.assertEqual(len(list(build.DIST.iterdir())), 4)
            with self.assertRaises(ValueError):
                build.validate()


if __name__ == '__main__':
    unittest.main()

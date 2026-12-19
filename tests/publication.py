"""Offline release checks. All GitHub requests are simulated."""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
tools = Path(__file__).resolve().parents[1] / 'tools'
sys.path.insert(0, str(tools))
from appliance import digest

spec = importlib.util.spec_from_file_location('publisher', tools / 'publish-xva.py')
pub = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pub)
ISO, COMMIT, SOURCE = 'a' * 64, 'b' * 40, 'c' * 40
TAG = f'xva-auto-{ISO}'


class PublicationTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name).resolve() / 'release'
        self.folder.mkdir()
        self.image = self.folder / 'zealos-2.03.122-xcp-ng-8.3.xva'
        self.image.write_bytes(b'XVA fixture')
        (self.folder / 'NOTICES.txt').write_text('Notices')
        self.build = dict(version='2.03.122', limine='12.11.3', source_commit=SOURCE,
                          iso_sha256=ISO, disk_sha256='d' * 64, xva_sha256=digest(self.image),
                          xva_bytes=self.image.stat().st_size, verified=True)
        self.write_manifest()
        self.remote, self.refs, self.writes, self.upstream = [], [], [], []
        self.after_upload = lambda release: None
        for mock in (patch.dict(os.environ, dict(GITHUB_REPOSITORY=pub.REPO, GH_TOKEN='offline',
                                                GITHUB_SHA=COMMIT, GITHUB_RUN_ID='54321'), clear=True),
                     patch.object(pub, 'gh', self.fake_gh)):
            mock.start()
            self.addCleanup(mock.stop)

    def write_manifest(self, **overrides):
        manifest = self.folder / 'BUILD.json'
        manifest.write_text(json.dumps(dict(self.build, **overrides)))
        sums = (self.folder / 'SHA256SUMS')
        sums.write_text(''.join(f'{digest(f)}  {f.name}\n' for f in
                                (self.image, self.folder / 'NOTICES.txt', manifest)))

    def fake_gh(self, *args, cwd=None):
        if args == ('api', f'{pub.RELEASES}?per_page=100', '--paginate', '--slurp'):
            return json.dumps([[{'tag_name': 'unrelated'}], self.remote])
        if args == ('api', f'repos/{pub.REPO}/git/matching-refs/tags/{TAG}'):
            return json.dumps(self.refs)
        if args == ('api', f'repos/{pub.PROJECT}/releases/latest'):
            name = 'ZealOS-BSD2-UEFI-2026-01-01-00_00_00.iso'
            url = f'https://github.com/{pub.PROJECT}/releases/download/test/{name}'
            sha = self.upstream.pop(0) if self.upstream else ISO
            return json.dumps(dict(draft=False, prerelease=False, tag_name='test',
                                   name=f'Pre-Built ISOs [{SOURCE}]',
                                   assets=[dict(name=name, browser_download_url=url, size=100,
                                                digest=f'sha256:{sha}')]))
        if args[:2] == ('release', 'create'):
            self.assertFalse(self.remote)
            self.assertEqual(cwd, self.folder)
            names = sorted([self.image.name, 'BUILD.json', 'NOTICES.txt', 'SHA256SUMS'])
            self.assertEqual(args[2:-3], (TAG, *names, '--repo', pub.REPO, '--draft',
                                         '--target', COMMIT, '--title'))
            title, flag, notes = args[-3:]
            self.assertEqual(flag, '--notes')
            self.assertEqual(pub.REPO, 'closure-labs/xva-ngelical')
            for text in (pub.WEB + '#latest-automated-xva', './anoint --xva latest', f'./anoint --gospel {TAG}', 'XVA.md',
                         'QEMU/Q35', 'xe-toolstack-restart', ISO):
                self.assertIn(text, notes)
            self.writes.append('create')
            assets = [dict(name=n, state='uploaded', size=(cwd / n).stat().st_size,
                           digest='sha256:' + digest(cwd / n)) for n in names]
            release = dict(id=42, draft=True, prerelease=False, target_commitish=COMMIT,
                           name=title, tag_name=TAG, assets=assets, body=notes)
            self.remote.append(release)
            self.after_upload(release)
            return ''
        self.assertEqual(args, ('api', f'{pub.RELEASES}/42', '-X', 'PATCH', '-F',
                                'draft=false', '-f', 'make_latest=false'))
        self.writes.append('publish')
        self.remote[0].update(draft=False, published_at='2026-01-01T00:00:00Z')
        return json.dumps(self.remote[0])

    def deploy(self):
        with contextlib.redirect_stdout(io.StringIO()):
            pub.publish(self.folder, ISO)

    def test_success_and_replay(self):
        self.deploy()
        os.environ['GITHUB_RUN_ID'] = '98765'
        self.deploy()
        self.assertEqual(self.writes, ['create', 'publish'])
        self.remote[0]['assets'][0]['digest'] = None
        with self.assertRaises(ValueError):
            self.deploy()
        self.assertEqual(self.writes, ['create', 'publish'])

    def test_changed_iso(self):
        self.upstream = ['f' * 64]
        with self.assertRaises(ValueError):
            self.deploy()
        self.assertFalse(self.writes)
        self.upstream = [ISO, 'f' * 64]
        with self.assertRaises(ValueError):
            self.deploy()
        self.assertEqual(self.writes, ['create'])
        self.assertTrue(self.remote[0]['draft'])
        with patch.dict(os.environ, GITHUB_RUN_ID='123'), self.assertRaises(ValueError):
            self.deploy()
        self.deploy()
        self.assertEqual(self.writes, ['create', 'publish'])

    def test_conflicts(self):
        self.refs = [dict(ref=f'refs/tags/{TAG}')]
        with self.assertRaises(ValueError):
            self.deploy()
        self.remote = [dict(tag_name=TAG, draft=True, target_commitish='e' * 40)]
        with self.assertRaises(ValueError):
            self.deploy()
        self.remote *= 2
        with self.assertRaises(ValueError):
            self.deploy()
        self.assertFalse(self.writes)

    def test_unverified_upload(self):
        for index, change in ([(i, {'digest': 'sha256:' + 'f' * 64}) for i in range(4)] +
                              [(0, {'state': 'starter'}), (0, {'size': 0}), (0, {'name': 'bad'})]):
            self.remote.clear()
            self.writes.clear()
            self.after_upload = lambda r: r['assets'][index].update(change)
            with self.subTest(index=index, change=change), self.assertRaises(ValueError):
                self.deploy()
            self.assertEqual(self.writes, ['create'])

    def test_bad_inputs(self):
        for change in (dict(verified=1), dict(iso_sha256='e' * 64), dict(source_commit='bad'),
                       dict(xva_bytes=True), dict(disk_sha256='bad'), dict(version='../bad'),
                       dict(version='2.04.1'), dict(xva_sha256='e' * 64), dict(limine='bad')):
            self.write_manifest(**change)
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.deploy()
        self.write_manifest()
        with patch.dict(os.environ, GITHUB_REPOSITORY='other/repo'), self.assertRaises(ValueError):
            self.deploy()
        sums = self.folder / 'SHA256SUMS'
        sums.write_text(sums.read_text() + f'{ISO}  ../extra\n')
        with self.assertRaises(ValueError):
            self.deploy()
        self.write_manifest()
        backup = self.folder / 'other'
        backup.write_bytes(self.image.read_bytes())
        with self.assertRaises(ValueError):
            self.deploy()
        original = backup.rename(self.folder.parent / 'original')
        self.image.unlink()
        self.image.symlink_to(original)
        with self.assertRaises(ValueError):
            self.deploy()
        self.assertFalse(self.writes)


if __name__ == '__main__':
    unittest.main()

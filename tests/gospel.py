"""Offline coverage of immutable source pins and moving upstream refs."""
import importlib.util
import io
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('resolver', Path(__file__).resolve().parents[1]/'efi/gospel.py')
gospel = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gospel)
COMMIT = 'a' * 40
RELEASE = dict(tag_name='stable', name='Pre-Built ISOs [' + COMMIT + ']', draft=False, prerelease=False)


class GospelTests(unittest.TestCase):
    def setUp(self):
        self.releases = [RELEASE]
        self.pages = {'releases/latest': dict(RELEASE, tag_name='latest'),
                      'releases?per_page=100&page=1': self.releases,
                      'commits/master': dict(sha=COMMIT),
                      'commits/next%2Ftest': dict(sha='b' * 40)}
        mock = patch.object(gospel, 'get', side_effect=self.pages.__getitem__)
        self.get = mock.start()
        self.addCleanup(mock.stop)
        quiet = patch.object(sys, 'stderr', io.StringIO())
        quiet.start()
        self.addCleanup(quiet.stop)

    def test_resolve(self):
        self.assertEqual(gospel.resolve('latest'), self.pages['releases/latest'])
        for ref in (COMMIT, 'master', 'stable'):
            self.assertEqual(gospel.resolve(ref), RELEASE)

    def test_no_fallback(self):
        for ref in ('next/test', 'b' * 40):
            with self.assertRaises(ValueError):
                gospel.resolve(ref)
        self.releases.append(dict(RELEASE, tag_name='extra'))
        with self.assertRaises(ValueError):
            gospel.resolve(COMMIT)
        self.assertNotIn('releases/latest', [call.args[0] for call in self.get.call_args_list])

    def test_reject(self):
        for ref in ('', '../master', '/master', 'abc#f', 'a//b', 'x?y', 'a\n', 'a;exit'):
            with self.assertRaises(ValueError):
                gospel.resolve(ref)
        self.get.assert_not_called()
        for bad in [dict(draft=True), dict(prerelease=True), dict(name='no source revision')]:
            self.pages['releases/latest'] = dict(RELEASE, **bad)
            with self.assertRaises(ValueError):
                gospel.resolve('latest')


if __name__ == '__main__':
    unittest.main()

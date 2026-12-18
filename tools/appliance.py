#!/usr/bin/env python3
"""Packer stages for the official rolling ZealOS UEFI ISO. Run from the repo root."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'xva-ngelical-build'
DIST = WORK / 'dist'
EVIDENCE = WORK / 'evidence'
DISK = WORK / 'system.img'
PROJECT = 'Zeal-Operating-System/ZealOS'
LIMINE = 'Limine-Bootloader/Limine'
API = f'https://api.github.com/repos/{PROJECT}/releases/latest'
SHA = r'[0-9a-f]{64}'
RAW_SIZE = 2 << 30
NUMBER = r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}'


def require(condition, error):
    if not condition:
        raise ValueError(error)


def digest(file):
    result = hashlib.sha256()
    with file.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            result.update(block)
    return result.hexdigest()


def inspect_files(directory, iso):
    # Treat the entire artifact as data. Never run its contents or follow paths
    # supplied by its manifest or checksum file.
    require(directory.resolve(strict=True) == directory.absolute() and directory.is_dir(),
            'Expected an ordinary release directory')
    files = {}
    for path in directory.iterdir():
        details = path.lstat()
        limit = 1 << 30 if path.suffix == '.xva' else 8 << 20
        require(stat.S_ISREG(details.st_mode) and details.st_nlink == 1 and
                0 < details.st_size < limit, 'Invalid release file type or size')
        files[path.name] = (details.st_size, digest(path))
    require(len(files) == 4 and {'BUILD.json', 'NOTICES.txt', 'SHA256SUMS'} <= files.keys(),
            'Expected exactly four release files')
    build = json.loads((directory / 'BUILD.json').read_bytes())
    require(build['verified'] is True and build['iso_sha256'] == iso and
            re.fullmatch(NUMBER, build['version']) and re.fullmatch(NUMBER, build['limine']) and
            re.fullmatch('[0-9a-f]{40}', build['source_commit']) and
            re.fullmatch(SHA, build['disk_sha256']), 'Invalid build metadata')
    image = f"zealos-{build['version']}-xcp-ng-8.3.xva"
    require(type(build['xva_bytes']) is int and
            files.get(image) == (build['xva_bytes'], build['xva_sha256']),
            'XVA filename, size or SHA-256 mismatch')
    expected = [f'{sha}  {name}' for name, (_, sha) in files.items() if name != 'SHA256SUMS']
    actual = (directory / 'SHA256SUMS').read_text(encoding='ascii').splitlines()
    require(sorted(actual) == sorted(expected), 'Incorrect SHA256SUMS')
    return build, files


def fetch(url, limit=2**20, output=None):
    args = ['curl', '-q', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
            '--retry', '3', '--connect-timeout', '20', '--max-time', '600',
            '--max-filesize', str(limit)]
    if output is not None:
        subprocess.run([*args, '-o', output, url], check=True)
    else:
        data = subprocess.check_output([*args, url])
        require(0 < len(data) <= limit, 'Bad download size')
        return data


def source(metadata):
    require(not metadata['draft'] and not metadata['prerelease'], 'Expected a public stable release')
    title = re.fullmatch(r'Pre-Built ISOs \[([0-9a-f]{40})\]', metadata['name'])
    require(title, 'Cannot identify the ZealOS source revision in the release title')
    # Share the same URL, asset count and SHA-256 rules as the dom0 installer.
    asset = subprocess.check_output([sys.executable, ROOT / 'efi/release.py'],
                                    input=json.dumps(metadata), text=True)
    url, sha, size = asset.split()
    require(url.split('/')[-2] == metadata['tag_name'], 'ISO tag mismatch')
    return dict(source_commit=title[1], iso_url=url, iso_sha256=sha, iso_bytes=int(size))


def resolve():
    # The workflow saves the response to its read-only planning request. Locally
    # Packer resolves the rolling release here. Neither path needs a guest NIC.
    saved = os.environ.get('XVA_NGELICAL_RELEASE_JSON')
    legacy = os.environ.get('ZEALOUS_RELEASE_JSON')
    require(not (saved and legacy and saved != legacy), 'Conflicting release metadata paths')
    saved = saved or legacy
    return source(json.loads(Path(saved).read_bytes() if saved else fetch(API)))


def raw(repo, ref, path):
    return fetch(f'https://raw.githubusercontent.com/{repo}/{ref}/{path}').decode('utf-8')


def version_at(commit):
    require(re.fullmatch('[a-f0-9]{40}', commit), 'Invalid ZealOS commit')
    code = raw(PROJECT, commit, 'src/Kernel/KGlobals.ZC')
    major = re.findall(r'\bsys_os_version\s*=\s*([0-9]+\.[0-9]{2})\s*;', code)
    sub = re.findall(r'\bsys_os_version_sub\s*=\s*([0-9]+)\s*;', code)
    require(len(major) == len(sub) == 1, 'Missing or ambiguous ZealOS version')
    version = major[0] + '.' + sub[0]
    require(re.fullmatch(NUMBER, version), 'Unexpected ZealOS version')
    return version


def notices(info):
    revision, version, limine = info['source_commit'], info['version'], info['limine']
    require(re.fullmatch(NUMBER, limine), 'Unexpected Limine version')
    license_os = raw(PROJECT, revision, 'LICENSE')
    license_boot = raw(LIMINE, f'v{limine}', 'COPYING')
    third_party = raw(LIMINE, f'v{limine}', '3RDPARTY.md')
    # Stop for a maintainer review if upstream changes its licensing model.
    require('This is free and unencumbered software' in license_os and
            'Mintsuki' in license_boot and 'Redistributions in binary form' in license_boot and
            '3rd Party Software Acknowledgments' in third_party and len(third_party) > 1000,
            'Unexpected upstream notices. Check redistribution terms')
    return (f'ZealOS {version} for XCP-ng 8.3\nhttps://github.com/closure-labs/xva-ngelical\n\n'
            f'ZealOS {version}\nhttps://github.com/{PROJECT}/tree/{revision}\n{license_os}\n'
            f'Limine {limine}\nhttps://github.com/{LIMINE}/tree/v{limine}\n'
            f'{license_boot}\n{third_party}')


def vm(mode, disk, version, *opts):
    subprocess.run([sys.executable, ROOT / 'tools/zealos-vm.py', mode, '--disk', disk,
                    '--evidence', EVIDENCE, '--version', version, *opts], check=True)


def install():
    require(not WORK.exists(), f'Move the previous build aside first: {WORK}')
    info = resolve()
    version = version_at(info['source_commit'])
    print(f"Installing ZealOS {version} from {info['iso_url']}", flush=True)
    WORK.mkdir(mode=0o700)
    iso = WORK / 'installer.iso'
    fetch(info['iso_url'], info['iso_bytes'], iso)
    require(iso.stat().st_size == info['iso_bytes'] and digest(iso) == info['iso_sha256'],
            'ISO size or digest mismatch')
    iso.chmod(0o400)
    bless_disk(iso, info['iso_sha256'], version)
    info.update(version=version, disk_sha256=digest(DISK))
    (WORK / 'installed.json').write_text(json.dumps(info, indent=2) + '\n')


def bless_disk(iso, iso_sha256, version):
    # The stock guest installer partitions and formats only a newly created image.
    vm('install', DISK, version, '--iso', iso, '--iso-sha256', iso_sha256)
    DISK.chmod(0o400)


def audit(disk, version):
    report = subprocess.check_output([sys.executable, ROOT / 'tools/audit-disk.py', '--disk',
                                      disk, '--version', version], text=True)
    print(report, end='', flush=True)
    return dict(line.split('=', 1) for line in report.splitlines())['Limine']


def validate():
    require(not DIST.exists(), 'Refusing to replace a previous build')
    info = json.loads((WORK / 'installed.json').read_text())
    version = info['version']
    require(re.fullmatch(NUMBER, version), 'Unexpected ZealOS version')
    require(re.fullmatch('[a-f0-9]{40}', info['source_commit']), 'Bad source revision')
    info['limine'] = audit(DISK, version)
    with tempfile.TemporaryDirectory(dir=WORK) as tmp:
        out = Path(tmp) / 'dist'
        out.mkdir()
        notice = out / 'NOTICES.txt'
        notice.write_text(notices(info), encoding='utf-8')
        image = out / f'zealos-{version}-xcp-ng-8.3.xva'
        cmd = [sys.executable, ROOT / 'tools/build-xva.py', '--version', version,
               '--disk-sha256', info['disk_sha256']]
        subprocess.run([*cmd, '--raw', DISK, '--output', image], check=True)
        restored = Path(tmp) / 'restored.img'
        subprocess.run([*cmd, '--verify', image, '--restore-to', restored], check=True)
        restored.chmod(0o400)
        require(audit(restored, version) == info['limine'], 'Restored bootloader changed')
        archive_hash = digest(image)
        vm('test', restored, version)
        require(digest(image) == archive_hash and digest(restored) == info['disk_sha256'],
                'Image changed during the boot test')
        info.update(xva_bytes=image.stat().st_size, xva_sha256=archive_hash,
                    verified=True, validation='QEMU Q35 UEFI, empty DVD, C and D on SATA 0',
                    qemu=subprocess.check_output(['qemu-system-x86_64', '--version'],
                                                 text=True).splitlines()[0])
        manifest = out / 'BUILD.json'
        manifest.write_text(json.dumps(info, indent=2, sort_keys=True) + '\n')
        (out / 'SHA256SUMS').write_text(''.join(f'{digest(f)}  {f.name}\n'
                                               for f in (image, notice, manifest)))
        out.rename(DIST)
    print(f'Validated release files in {DIST}')


def clean():
    """Discard only this successful build's two verified staging files."""
    iso, installed = WORK / 'installer.iso', WORK / 'installed.json'
    targets = (iso, DISK)
    directory = WORK.lstat()
    require(stat.S_ISDIR(directory.st_mode) and directory.st_uid == os.getuid() and
            directory.st_mode & 0o077 == 0, 'Expected a private build directory')
    entries = set(WORK.iterdir())
    kept = {DIST, EVIDENCE, installed}
    require(entries in (kept, kept.union(targets)), 'Incomplete or unexpected build contents')
    for folder in (DIST, EVIDENCE):
        details = folder.lstat()
        require(stat.S_ISDIR(details.st_mode) and details.st_uid == os.getuid(),
                f'Expected an owned directory: {folder}')
    captures = {EVIDENCE / (name + '.png') for name in (
        'install-live', 'install-copy', 'install-complete', 'test-desktop', 'test-drives')}
    require(set(EVIDENCE.iterdir()) == captures, 'Incomplete or unexpected test evidence')
    # No path is taken from the manifests. Reject symlinks, hard links and
    # changes to either staging file before unlinking anything.
    original = {}
    for path in entries - {DIST, EVIDENCE} | captures:
        record = path.lstat()
        require(stat.S_ISREG(record.st_mode) and record.st_nlink == 1 and
                record.st_uid == os.getuid(), f'Unexpected staging file: {path}')
        original[path] = record
    require(0 < original[installed].st_size < 65536, 'Invalid installation record')
    info = json.loads(installed.read_bytes())
    fields = {'iso_url', 'iso_bytes', 'iso_sha256', 'source_commit', 'version', 'disk_sha256'}
    require(set(info) == fields and re.fullmatch(SHA, info['iso_sha256']) and
            type(info['iso_bytes']) is int and 0 < info['iso_bytes'] < 1 << 30,
            'Invalid installation record')
    build, _ = inspect_files(DIST, info['iso_sha256'])
    require(all(info[key] == build[key] for key in fields), 'Installation and release differ')
    if entries == kept:
        print('Staging files already removed')
        return
    for path, size, expected in ((iso, info['iso_bytes'], info['iso_sha256']),
                                 (DISK, RAW_SIZE, info['disk_sha256'])):
        record = original[path]
        require(stat.S_IMODE(record.st_mode) == 0o400 and record.st_size == size and
                digest(path) == expected, f'Unexpected size, mode or digest: {path}')
    # Use the verified directory itself, even if its pathname is later replaced.
    fd = os.open(WORK, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
    try:
        require(os.path.samestat(directory, os.fstat(fd)), 'Build directory changed')
        for path in targets:
            current = os.stat(path.name, dir_fd=fd, follow_symlinks=False)
            require(os.path.samestat(original[path], current) and
                    original[path].st_ctime_ns == current.st_ctime_ns, 'Staging file changed')
        for path in targets:
            os.unlink(path.name, dir_fd=fd)
    finally:
        os.close(fd)
    print(f'Removed {iso} and {DISK}. Kept the validated release and boot evidence.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=('digest', 'install', 'validate', 'clean'))
    parser.add_argument('--excommunicate', action='store_true',
                        help='remove verified staging files after validation passes')
    args = parser.parse_args()
    if args.excommunicate and args.stage != 'validate':
        parser.error('--excommunicate applies only to validate')
    if args.stage == 'digest':
        print(resolve()['iso_sha256'])
    elif args.stage == 'install':
        install()
    elif args.stage == 'clean':
        clean()
    else:
        validate()
        if args.excommunicate:
            clean()


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))

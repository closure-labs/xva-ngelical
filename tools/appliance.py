#!/usr/bin/env python3
"""Packer stages for the official rolling ZealOS UEFI ISO. Run from the repo root."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'zealous-build'
DIST = WORK / 'dist'
EVIDENCE = WORK / 'evidence'
DISK = WORK / 'system.img'
PROJECT = 'Zeal-Operating-System/ZealOS'
LIMINE = 'Limine-Bootloader/Limine'
API = f'https://api.github.com/repos/{PROJECT}/releases/latest'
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
    saved = os.environ.get('ZEALOUS_RELEASE_JSON')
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
    return (f'ZealOS {version} for XCP-ng 8.3\nhttps://github.com/closure-labs/zealous\n\n'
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
    vm('install', DISK, version, '--iso', iso, '--iso-sha256', info['iso_sha256'])
    DISK.chmod(0o400)
    info.update(version=version, disk_sha256=digest(DISK))
    (WORK / 'installed.json').write_text(json.dumps(info, indent=2) + '\n')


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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=('digest', 'install', 'validate'))
    stage = parser.parse_args().stage
    if stage == 'digest':
        print(resolve()['iso_sha256'])
    elif stage == 'install':
        install()
    else:
        validate()


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))

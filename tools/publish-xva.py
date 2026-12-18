#!/usr/bin/env python3
"""Publish a validated XVA from a trusted main checkout in the release-only job."""
import argparse
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

from appliance import NUMBER, PROJECT, digest, require, source

REPO = 'closure-labs/zealous'
WEB = f'https://github.com/{REPO}'
RELEASES = f'repos/{REPO}/releases'
SHA = r'[0-9a-f]{64}'


def gh(*args, cwd=None):
    return subprocess.check_output(['gh', *args], cwd=cwd,
                                   env=dict(os.environ, GH_HOST='github.com', GH_PROMPT_DISABLED='1'))


def api(path, *args):
    return json.loads(gh('api', path, *args))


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


def upstream(build):
    # source() passes the latest GitHub response through efi/release.py.
    current = source(api(f'repos/{PROJECT}/releases/latest'))
    require(all(current[k] == build[k] for k in ('iso_sha256', 'source_commit')),
            'The upstream ISO or source revision changed. Rebuild before publishing.')


def lookup(tag):
    # The authenticated releases list includes drafts. A failed request must
    # never be interpreted as an absent release.
    pages = api(f'{RELEASES}?per_page=100', '--paginate', '--slurp')
    require(isinstance(pages, list) and pages and all(isinstance(p, list) for p in pages),
            'Unexpected release list')
    matches = [r for page in pages for r in page if r['tag_name'] == tag]
    require(len(matches) <= 1, 'Multiple releases use this tag')
    return matches[0] if matches else None


def check_assets(release, files):
    require(release['prerelease'] is False and len(release['assets']) == len(files),
            'Unexpected release type or asset count')
    remaining = dict(files)
    for asset in release['assets']:
        name = asset['name']
        require(name in remaining and asset['state'] == 'uploaded', 'Unexpected or incomplete upload')
        size, sha = remaining.pop(name)
        require(type(asset['size']) is int and asset['size'] == size and
                asset['digest'] == f'sha256:{sha}', f'GitHub size or SHA-256 mismatch for {name}')


def publish(directory, iso):
    commit, run = os.environ['GITHUB_SHA'], os.environ['GITHUB_RUN_ID']
    require(os.environ.get('GH_TOKEN') and os.environ['GITHUB_REPOSITORY'] == REPO and
            os.environ.get('GITHUB_REF', 'refs/heads/main') == 'refs/heads/main' and
            re.fullmatch('[0-9a-f]{40}', commit) and re.fullmatch('[1-9][0-9]*', run)
            and re.fullmatch(SHA, iso), 'Invalid publication context')
    build, files = inspect_files(directory, iso)
    tag = f'xva-auto-{iso}'
    title = f"ZealOS {build['version']} for XCP-ng 8.3 ({iso[:12]})"
    notes = f"""[Deploy this XVA]({WEB}#latest-automated-xva) · [XVA guide]({WEB}/blob/main/XVA.md) · [Build run]({WEB}/actions/runs/{run})

You must run setup on the target host to import and start this VM. It requires the Zealous AHCI launcher and Xen OVMF firmware or the EFI helper fallback. The first launcher installation runs `xe-toolstack-restart`, briefly interrupting management access.

The build job tested disk boot locally in QEMU/Q35 with the DVD empty. Verify boot in XO after importing on XCP-ng.

ISO SHA-256 `{iso}`
XVA SHA-256 `{build['xva_sha256']}`"""
    release = lookup(tag)
    if release is not None and release['draft'] is False:
        check_assets(release, files)
        require(release['published_at'] and release['name'] == title, 'Conflicting published release')
        print(f'Already published {WEB}/releases/tag/{tag}')
        return
    if release is None:
        upstream(build)
        refs = api(f'repos/{REPO}/git/matching-refs/tags/{tag}')
        require(isinstance(refs, list) and all(r['ref'] != f'refs/tags/{tag}' for r in refs),
                'Tag already exists without a release')
        gh('release', 'create', tag, *sorted(files), '--repo', REPO, '--draft',
           '--target', commit, '--title', title, '--notes', notes, cwd=directory)
        release = lookup(tag)

    # A retry may finish only this run's complete draft. Never replace assets
    # or publish a partial or unrelated draft, even with the same tag.
    require(release and release['draft'] is True and release['target_commitish'] == commit and
            release['name'] == title and release['body'].splitlines() == notes.splitlines() and
            type(release['id']) is int and release['id'] > 0, 'Conflicting release draft')
    check_assets(release, files)
    upstream(build)
    result = api(f"{RELEASES}/{release['id']}", '-X', 'PATCH', '-F', 'draft=false',
                 '-f', 'make_latest=false')
    require(result['tag_name'] == tag and result['draft'] is False and result['published_at'],
            'Unexpected publication response')
    check_assets(result, files)
    print(f'Published {WEB}/releases/tag/{tag}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', required=True, type=Path)
    parser.add_argument('--iso-sha256', required=True)
    args = parser.parse_args()
    try:
        publish(args.directory, args.iso_sha256)
    except (KeyError, OSError, TypeError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(f'Publication stopped: {exc}')

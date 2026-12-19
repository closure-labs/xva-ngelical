#!/usr/bin/env python3
"""Publish a validated XVA from a trusted main checkout in the release-only job."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from appliance import PROJECT, SHA, inspect_files, require, source

REPO = 'closure-labs/xva-ngelical'
WEB = f'https://github.com/{REPO}'
RELEASES = f'repos/{REPO}/releases'


def gh(*args, cwd=None):
    return subprocess.check_output(['gh', *args], cwd=cwd,
                                   env=dict(os.environ, GH_HOST='github.com', GH_PROMPT_DISABLED='1'))


def api(path, *args):
    return json.loads(gh('api', path, *args))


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

**Ascension complete.** On the target host, run `./anoint` for the latest validated XVA (also `./anoint --xva latest`). To choose this exact build, use `./anoint --gospel {tag}`.

The VM needs the AHCI launcher and Xen OVMF or the EFI helper fallback. The first launcher installation runs `xe-toolstack-restart`, briefly interrupting management access.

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

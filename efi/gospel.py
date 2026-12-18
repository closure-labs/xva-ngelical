"""Resolve a ZealOS ref to a published ISO. Works on Python 2.7 and 3."""
from __future__ import print_function
import json
import re
import subprocess
import sys

API = 'https://api.github.com/repos/Zeal-Operating-System/ZealOS/'
SHA = r'^[0-9a-f]{40}\Z'


def get(path):
    response = subprocess.check_output([
        'curl', '-q', '-fsSL', '--proto', '=https', '--proto-redir', '=https',
        '--retry', '2', '--connect-timeout', '15', '--max-time', '60',
        '--max-filesize', '8388608', API + path])
    if len(response) > 8388608:
        raise ValueError('Oversized release list')
    return json.loads(response)


def resolve(ref):
    if (not re.match(r'^[A-Za-z0-9_][A-Za-z0-9_./-]{0,199}\Z', ref)
            or '..' in ref or any(s in ('', '.') for s in ref.split('/'))):
        raise ValueError('Expected a release tag, branch or full ZealOS commit')
    if ref == 'latest':
        candidates = [get('releases/latest')]
    else:
        builds = []
        for page in range(1, 11):
            batch = get('releases?per_page=100&page=%d' % page)
            if not isinstance(batch, list):
                raise ValueError('Invalid GitHub release list')
            builds.extend(r for r in batch if r['draft'] is False and r['prerelease'] is False)
            if len(batch) < 100:
                break
        else:
            raise ValueError('Release list too large to resolve unambiguously')
        # An exact published tag takes precedence over a branch of the same name.
        candidates = [r for r in builds if r['tag_name'] == ref and not re.match(SHA, ref)]
        if not candidates:
            commit = ref if re.match(SHA, ref) else get('commits/' + ref.replace('/', '%2F'))['sha']
            if not re.match(SHA, commit):
                raise ValueError('Invalid commit for this ref')
            title = 'Pre-Built ISOs [%s]' % commit
            candidates = [r for r in builds if r['name'] == title]
    if len(candidates) != 1:
        raise ValueError('Expected one published ZealOS ISO for this ref. No fallback to latest.')
    r = candidates[0]
    m = re.match(r'^Pre-Built ISOs \[([0-9a-f]{40})\]\Z', r['name'])
    if (not m or r['draft'] is not False or r['prerelease'] is not False or
            not re.match(r'^[a-zA-Z0-9._-]+\Z', r['tag_name'])):
        raise ValueError('Missing ZealOS release tag or exact source revision')
    print('ZealOS release %s at %s' % (r['tag_name'], m.group(1)), file=sys.stderr)
    return r


if __name__ == '__main__':
    try:
        print(json.dumps(resolve(sys.argv[1])))
    except (KeyError, IndexError, TypeError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit('Cannot resolve --gospel. %s' % exc)

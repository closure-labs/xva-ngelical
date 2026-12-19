"""Validate GitHub XVA metadata for anoint. Compatible with Python 2.7 and 3."""
from __future__ import print_function
import datetime
import json
import re
import sys

AUTO = r'^xva-auto-[0-9a-f]{64}\Z'
LEGACY = r'^zealos-([0-9]+[.][0-9]+[.][0-9]+)-xva[0-9]+\Z'
DOWNLOAD = 'https://github.com/closure-labs/xva-ngelical/releases/download/'


def published(release):
    if type(release['draft']) is not bool or type(release['prerelease']) is not bool:
        raise ValueError('Invalid XVA publication flags.')
    if release['draft'] or release['prerelease']:
        return None
    return datetime.datetime.strptime(release['published_at'], '%Y-%m-%dT%H:%M:%SZ')


def select(data, ref):
    if ref != 'latest':
        if (not (re.match(AUTO, ref) or re.match(LEGACY, ref)) or
                data['tag_name'] != ref or not published(data)):
            raise ValueError('Expected the exact published XVA tag requested by --gospel.')
        return data

    # The repository also publishes firmware, guest tools and historical images.
    builds = []
    for release in data:
        if re.match(AUTO, release['tag_name']):
            date = published(release)
            if date:
                builds.append((date, release))
    if not builds:
        raise ValueError('No published automated XVA found in the first 100 releases.')
    builds.sort(key=lambda pair: pair[0], reverse=True)
    if len(builds) > 1 and builds[0][0] == builds[1][0]:
        raise ValueError('Ambiguous latest automated XVA publication time.')
    return builds[0][1]


def describe(release):
    tag = release['tag_name']
    assets = [a for a in release['assets'] if a['name'].lower().endswith('.xva')]
    if len(assets) != 1:
        raise ValueError('Expected a single XVA in the selected release.')
    asset = assets[0]
    name, size, digest = asset['name'], asset['size'], asset['digest']
    url = DOWNLOAD + tag + '/' + name
    version = re.match(r'^zealos-([0-9]+[.][0-9]+[.][0-9]+)-xcp-ng-8[.]3[.]xva\Z', name)
    legacy = re.match(LEGACY, tag)
    if (not version or (legacy and version.group(1) != legacy.group(1))
            or asset['browser_download_url'] != url or asset['state'] != 'uploaded'
            or type(size) is not int or not 0 < size < 1073741824
            or not re.match(r'^sha256:[0-9a-f]{64}\Z', digest)):
        raise ValueError('Unexpected XVA filename, URL, state, size or digest.')
    return tag, url, size, digest[7:]


if __name__ == '__main__':
    try:
        print(*describe(select(json.load(sys.stdin), sys.argv[1])))
    except (AttributeError, IndexError, KeyError, TypeError, ValueError) as exc:
        sys.exit('Invalid GitHub XVA release metadata. %s' % exc)

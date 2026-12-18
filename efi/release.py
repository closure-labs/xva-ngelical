"""Select the official hybrid ISO. Compatible with dom0 Python 2.7 and Python 3."""
from __future__ import print_function
import json
import re
import sys

release = json.load(sys.stdin)
assets = [a for a in release["assets"]
          if re.match(r'^ZealOS-BSD2-UEFI-[0-9_-]+[.]iso\Z', a["name"])]
if len(assets) != 1:
    sys.exit("Expected one hybrid BSD2 UEFI ISO in the official release")
a = assets[0]
url = a["browser_download_url"]
digest = a.get("digest") or ""
if (not re.match(r'^sha256:[0-9a-f]{64}\Z', digest)
        or not re.match(r'^https://github.com/Zeal-Operating-System/ZealOS/releases/download/[a-zA-Z0-9._-]+/', url)
        or url.rsplit("/", 1)[1] != a["name"] or url.count("/") != 8
        or url.split("/")[-2] != release["tag_name"] or release["tag_name"] in (".", "..")
        or not 0 < int(a["size"]) < 1073741824):
    sys.exit("Unrecognized ISO URL, size or missing SHA-256")
print(url, digest[7:], int(a["size"]))

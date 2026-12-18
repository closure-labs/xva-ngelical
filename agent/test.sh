#!/usr/bin/env bash
# Run in the same development environment as build.sh, with Unicorn installed.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
gcc -O2 -std=gnu11 -Wall -Wextra -Werror test.c -o "$tmp/unit"
"$tmp/unit"
bash build.sh "$tmp/a"
bash build.sh "$tmp/b" >/dev/null
diff -r "$tmp/a" "$tmp/b"
(cd "$tmp/a"; sha256sum -c SHA256SUMS)
python3 test_emulated.py "$tmp/a/XEN.BIN"
for name in XEN.BIN XEN.ZC; do
    bsdtar -xOf "$tmp/a/zealous-agent-0.1.0.iso" "$name" | cmp "$tmp/a/$name" -
    bsdtar --options iso9660:!joliet -xOf "$tmp/a/zealous-agent-0.1.0.iso" "$name" | cmp "$tmp/a/$name" -
done
echo "Both CD filesystem views match the reproducible build"

#!/usr/bin/env bash
# On a Linux workstation, package the pinned Fedora Xen firmware for Zealous.
# Requires GNU tar, gzip, coreutils and the fetch-xen-ovmf.sh dependencies.
set -euo pipefail
umask 077
export LC_ALL=C
unset GZIP TAR_OPTIONS
tools=$(cd -- "$(dirname -- "$0")" && pwd)
dir=zealous-xen-20261117-3.fc45
out=$dir.tar.gz
(( $# <= 1 )) || { echo "Usage: bash $0 [path/to/verified.rpm]" >&2; exit 1; }
if (( $# )); then set -- "$(realpath -e -- "$1")"; fi
tmp=$(mktemp -d "./.$dir.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
(
    cd "$tmp"
    bash "$tools/fetch-xen-ovmf.sh" "$@"
    cd "$dir"
    cp -- "$tools/OVMF-NOTICE.txt" NOTICE.txt
    files=("$dir.fd" NOTICE.txt licenses/{LICENSE.openssl,License-History.txt,License.OvmfPkg.txt,License.txt})
    sha256sum -- "${files[@]}" >SHA256SUMS
    tar --format=ustar --mtime=@0 --numeric-owner --owner=0 --group=0 --mode=0644 \
        -cf - -- "${files[@]}" SHA256SUMS | gzip -n -9 >"../$out"
)
# Publish atomically, refusing to replace any existing file or symlink.
ln -T -- "$tmp/$out" "$out"
sha256sum -- "$out"
tar -tzf "$out"

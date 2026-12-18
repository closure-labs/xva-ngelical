#!/usr/bin/env bash
# Run on a Linux workstation. No root privileges, RPM installation or host changes.
set -euo pipefail
umask 077

version=20261117-3.fc45
rpm=edk2-ovmf-xen-$version.noarch.rpm
rpm_sha=cfcbd0dd7f2a924322b6950a7c4f182f6de655ab91febf791236b373f0c87e53
dir=zealous-xen-$version
fd=$dir.fd
fd_sha=2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da

fail() { echo "$*" >&2; exit 1; }
(( $# <= 1 )) || fail "Usage: bash $0 [path/to/$rpm]"
[[ ! -e $dir && ! -L $dir ]] || fail "Output $dir already exists. Choose a fresh working directory."
for cmd in bsdtar sha256sum mktemp mv; do
    command -v "$cmd" >/dev/null || fail "Missing $cmd. See FIRMWARE.md."
done
stage=$(mktemp -d "./.$dir.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
check() { printf '%s  %s\n' "$1" "$2" | sha256sum -c - >&2; }

if (( $# )); then
    [[ -f $1 ]] || fail "Expected a local $rpm"
    cp -- "$1" "$stage/$rpm"
    check "$rpm_sha" "$stage/$rpm"
else
    command -v curl >/dev/null || fail "Install curl or supply a local $rpm."
    urls=(
        "https://kojipkgs.fedoraproject.org/packages/edk2/20261117/3.fc45/data/signed/f577861e/noarch/$rpm"
        "https://dl.fedoraproject.org/pub/fedora/linux/updates/45/Everything/x86_64/Packages/e/$rpm"
    )
    verified=no
    for url in "${urls[@]}"; do
        if curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 15 --max-time 120 \
            "$url" -o "$stage/$rpm" && check "$rpm_sha" "$stage/$rpm"; then
            verified=yes
            break
        fi
    done
    [[ $verified == yes ]] || fail "Could not retrieve the pinned, verified RPM. See FIRMWARE.md."
fi

# Extract only the named files from the already verified package.
bsdtar -xOf "$stage/$rpm" ./usr/share/edk2/xen/OVMF.fd >"$stage/$fd"
check "$fd_sha" "$stage/$fd"
mkdir "$stage/licenses"
for name in LICENSE.openssl License-History.txt License.OvmfPkg.txt License.txt; do
    bsdtar -xOf "$stage/$rpm" "./usr/share/licenses/edk2-ovmf-xen/$name" >"$stage/licenses/$name"
    [[ -s $stage/licenses/$name ]] || fail "Missing $name"
done
printf '%s  %s\n' "$rpm_sha" "$rpm" "$fd_sha" "$fd" >"$stage/SHA256SUMS"
mv -nT -- "$stage" "$dir"
[[ ! -d $stage ]] || fail "Output $dir appeared during extraction. No files replaced."
trap - EXIT
printf 'Verified firmware: %s/%s\n' "$dir" "$fd"

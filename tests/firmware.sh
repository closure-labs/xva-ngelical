#!/bin/bash
# Exercise the workstation tool with real sha256sum and tiny offline fixtures.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
out=zealous-xen-20261117-3.fc45
sed -E \
    -e 's/^rpm_sha=[a-f0-9]{64}$/rpm_sha=d3864cbee50a1a7052824e0bafb96b0ea4d3f61357d6bd3139ad6599169bf06d/' \
    -e 's/^fd_sha=[a-f0-9]{64}$/fd_sha=703f2be10ce2dd26ae10a9ebf5735035d8e59390376252fe42e1d7f76abd7e37/' \
    "$root/tools/fetch-xen-ovmf.sh" >fetch
cat >curl <<'MOCK'
#!/bin/bash
case "$*" in
    *https://kojipkgs.fedoraproject.org/*)
        echo koji >>requests
        [[ $mode != unavailable ]] || exit 22
        echo corrupt >"${!#}" ;;
    *https://dl.fedoraproject.org/*)
        echo mirror >>requests
        [[ $mode != bothbad ]] && echo rpm-fixture >"${!#}" || echo corrupt >"${!#}" ;;
    *) exit 1 ;;
esac
MOCK
cat >bsdtar <<'MOCK'
#!/bin/bash
echo "$3" >>extracted
[[ $1 == -xOf && $(<"$2") == rpm-fixture ]] || exit 1
case "$3" in
    ./usr/share/edk2/xen/OVMF.fd) echo "${image:-fd-fixture}" ;;
    ./usr/share/licenses/edk2-ovmf-xen/*) echo notice ;;
    *) exit 1 ;;
esac
MOCK
chmod +x curl bsdtar
export PATH="$PWD:$PATH"
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() {
    if bash fetch "$@" >log 2>&1; then fail 'unexpected success'; fi
    if compgen -G ".$out.*" >/dev/null; then fail 'staging files left behind'; fi
}
check_output() {
    [[ $(<"$out/$out.fd") == fd-fixture ]] || fail 'wrong firmware'
    (cd "$out" && sha256sum -c SHA256SUMS >/dev/null) || fail 'invalid manifest'
    for f in LICENSE.openssl License-History.txt License.OvmfPkg.txt License.txt; do
        [[ -s "$out/licenses/$f" ]] || fail "missing $f"
    done
}

echo corrupt >bad.rpm
echo rpm-fixture >good.rpm
reject bad.rpm
[[ ! -e extracted && ! -e requests && ! -e $out ]] || fail 'used unverified local package'
image=corrupt reject good.rpm
[[ -s extracted && ! -e $out ]] || fail 'published invalid firmware'
bash fetch good.rpm >log 2>&1 || fail 'local extraction'
check_output
echo keep >"$out/$out.fd"
reject
[[ $(<"$out/$out.fd") == keep && ! -e requests ]] || fail 'overwrote existing output or made a request'
mv "$out" saved
rm extracted
mode=bothbad reject
[[ ! -e extracted && ! -e $out ]] || fail 'extracted unverified download'
for mode in unavailable corrupt; do
    : >requests
    mode="$mode" bash fetch >log 2>&1 || fail "fallback from $mode"
    [[ $(<requests) == $'koji\nmirror' ]] || fail 'wrong mirror order'
    check_output
    mv "$out" "$mode"
done
# Exercise the same packaging script used for the release, with fixture pins.
mkdir tools unpacked
cp "$root/tools/"{package-xen-ovmf.sh,OVMF-NOTICE.txt} tools/
cp fetch tools/fetch-xen-ovmf.sh
package() { bash tools/package-xen-ovmf.sh "$1" >log 2>&1; }
if package bad.rpm; then fail 'packaged unverified RPM'; fi
[[ ! -e $out.tar.gz ]] || fail 'left a failed archive'
package good.rpm || fail 'could not create archive'
tar -xzf "$out.tar.gz" -C unpacked
(cd unpacked && sha256sum -c SHA256SUMS >/dev/null) || fail 'bad archive manifest'
cmp tools/OVMF-NOTICE.txt unpacked/NOTICE.txt
cmp "corrupt/$out.fd" "unpacked/$out.fd"
diff -r corrupt/licenses unpacked/licenses
cp "$out.tar.gz" first
if package good.rpm; then fail 'overwrote existing archive'; fi
cmp first "$out.tar.gz"
rm "$out.tar.gz"
package good.rpm && cmp first "$out.tar.gz" || fail 'non-reproducible archive'
echo 'Firmware download and packaging tests passed'

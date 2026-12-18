#!/bin/bash
# Run without root, Xen, or a VM. All paths in the test copy use local mocks.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
sed -e 's|^vendor=.*|vendor=./vendor|' \
    -e 's|^reader=.*|reader=./reader|' \
    -e 's|^vms=.*|vms=./config/vms|' "$root/host/zealos-qemu-wrapper" > launch
cat > reader <<'MOCK'
#!/bin/bash
printf '%s\n' "$@" > lookup
cat ref
[[ ! -f fail ]]
MOCK
cat > vendor <<'MOCK'
#!/bin/bash
: > called
if (( $# )); then printf '%s\0' "$@"; fi
MOCK
chmod +x reader vendor
bash -n launch

uuid=11111111-2222-3333-4444-555555555555
marker=config/vms/$uuid
mkdir -p config/vms
printf '/vm/%s\n' "$uuid" > ref

fail() { echo "FAIL: $*" >&2; exit 1; }
expect() {
    : > expected
    if (( $# )); then printf '%s\0' "$@" > expected; fi
}
check() {
    rm -f called lookup
    bash ./launch "$@" > actual || fail "launch failed for $*"
    [[ -f called ]] && cmp expected actual || fail "argv changed for $*"
}
unchanged() { expect "$@"; check "$@"; }
reject() {
    rm -f called
    if bash ./launch "$@" 2>error; then fail 'expected refusal'; fi
    [[ ! -f called ]] && grep -q 'unexpected disk layout' error || fail 'wrong refusal'
}

helper='ide-hd,drive=ide0-hd0,bus=ide.0,unit=0'
disk='ide-hd,drive=ide0-hd1,bus=ide.0,unit=1,bios-chs-trans=forcelba'
dvd='ide-cd,drive=ide1-cd0,bus=ide.1,unit=0'
sd='ide-hd,drive=ide0-hd1,bus=sata.0,unit=0,bios-chs-trans=forcelba'
cdrom='ide-cd,drive=ide1-cd0,bus=sata.1,unit=0'
ahci='ich9-ahci,id=sata,addr=0x0b'
prefix=(7 --syslog -name 'lab * test' -drive 'file=/disk 1,if=none,id=ide0-hd1')
extra=(-device 'VGA,addr=2' -device 'ide-hd,drive=ide1-hd1,bus=ide.1,unit=1' -name "$disk" -other '' $'a\nb')
original=("${prefix[@]}" -device "$helper" -device "$dvd" -device "$disk" "${extra[@]}")

# Other domains, errors, and noncanonical paths all bypass the transformation.
unchanged "${original[@]}"
: > "$marker"
unchanged
for dom in 0 01 -1 32752 123456 '7/../8' '7+1'; do
    unchanged "$dom" -device "$disk"
    [[ ! -f lookup ]] || fail "invalid domain lookup: $dom"
done
: > fail
unchanged "${original[@]}"
rm fail
for path in "/vm/00000000-2222-3333-4444-555555555555" "/vm/../$uuid" "/vm//$uuid" "/vm/$uuid/" "$uuid" "/vm/$uuid-extra"; do
    printf '%s\n' "$path" > ref
    unchanged "${original[@]}"
done
printf '/vm/%s\n' "$uuid" > ref
echo disabled > "$marker"
unchanged "${original[@]}"
mv "$marker" config/other
: > config/other
ln -s ../other "$marker"
unchanged "${original[@]}"
rm "$marker"
: > "$marker"

# Both orders, optional emulated helper, empty tray and unrelated arguments.
expect "${prefix[@]}" -device "$ahci" -device "$cdrom" -device "$sd" "${extra[@]}"
check "${original[@]}"
[[ $(cat lookup) == /local/domain/7/vm ]] || fail 'wrong XenStore key'
check "${prefix[@]}" -device "$dvd" -device "$disk" "${extra[@]}"
expect 7 -device "$ahci" -device "$sd" -drive 'file=,if=none,id=ide1-cd0' -device "$cdrom,id=optical"
check 7 -device "$disk" -drive 'file=,if=none,id=ide1-cd0' -device "$dvd,id=optical" -device "$helper"
expect 7 -device "$ahci" -device "${sd%%,bios*}"
check 7 -device "${disk%%,bios*}"
reject 7 -device "$helper" -device "$dvd"
reject 7 -device "${disk%%,bios*}0"
reject 7 -device "$disk" -device "$disk"
reject 7 -device "$disk" -device "$dvd" -device "$dvd"
echo 'Launcher tests passed'

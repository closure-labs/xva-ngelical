#!/bin/bash
# Offline CLI checks. Only execute a disposable copy, with mock host paths,
# Xen calls, GitHub responses, mounts and toolstack restart.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
export LAB
LAB=$(mktemp -d /tmp/zealous-test.XXXXXXXX)
trap 'rm -rf -- "$LAB"' EXIT
cd "$LAB"
mkdir -p bin etc/xenopsd.conf.d usr/{local/sbin,lib64/xen/bin,bin} run/sr-mount tmp var/opt
export PATH="$LAB/bin:/usr/bin:/bin" TMPDIR="$LAB/tmp"

id_for() { printf '00000000-0000-4000-8000-%012d' "$1"; }
export HOST_ID POOL_ID ISO_SR DISK_SR TOOLS_SR EXTRA_SR VM_ID ISO_VDI BOOT_VDI OS_VDI
HOST_ID=$(id_for 1); POOL_ID=$(id_for 2); ISO_SR=$(id_for 3); DISK_SR=$(id_for 4)
TOOLS_SR=$(id_for 5); EXTRA_SR=$(id_for 6); VM_ID=$(id_for 7)
ISO_VDI=$(id_for 8); BOOT_VDI=$(id_for 9); OS_VDI=$(id_for 10)
export MOUNT="$LAB/run/sr-mount/$ISO_SR" ISO='ZealOS-BSD2-UEFI-2026-01-01-00_00_00.iso'
mkdir -p "$MOUNT"
printf "INSTALLATION_UUID='%s'\nPRODUCT_VERSION='8.3.0'\n" "$HOST_ID" > etc/xensource-inventory
printf 'ZealOS ISO test bytes\n' > asset
digest=$(sha256sum asset | cut -d' ' -f1)
cat > release <<JSON
{"tag_name":"latest","assets":[
{"name":"ZealOS-PublicDomain-BIOS-fixture.iso"},
{"name":"$ISO","browser_download_url":"https://github.com/Zeal-Operating-System/ZealOS/releases/download/latest/$ISO","size":$(wc -c < asset),"digest":"sha256:$digest"}]}
JSON

cat > bin/curl <<'MOCK'
#!/bin/bash
set -eu
echo "curl $*" >> "$LAB/log"
dest=-
src=
while (( $# )); do
    case $1 in
        -o|--output) shift; dest=$1 ;;
        https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest) src=release ;;
        https://github.com/Zeal-Operating-System/ZealOS/releases/download/latest/"$ISO") src=asset ;;
    esac
    shift
done
[[ -n $src ]] || exit 22
if [[ $dest = - ]]; then cat "$LAB/$src"; else cat "$LAB/$src" > "$dest"; fi
MOCK

cat > bin/xe <<'MOCK'
#!/bin/bash
set -eu
echo "xe $*" >> "$LAB/log"
arg() {
    local key="$1=" entry
    shift
    for entry in "$@"; do
        if [[ $entry == "$key"* ]]; then echo "${entry#*=}"; return; fi
    done
}
uuid=$(arg uuid "$@")
param=$(arg param-name "$@")
case $1 in
    host-param-get)
        case $param in
            name-label) echo testhost ;;
            address) echo 192.0.2.1 ;;
            enabled|host-metrics-live) echo true ;;
        esac ;;
    pool-list) echo "$POOL_ID" ;;
    pool-param-get)
        case $param in
            master) echo "$HOST_ID" ;;
            default-SR) echo "${DEFAULT_DISK:-$DISK_SR}" ;;
            *) exit 1 ;;
        esac ;;
    sr-list)
        if [[ $* == *params=name-label,uuid,shared* ]]; then
            if [[ $* == *content-type=user* ]]; then echo "Lab disks $DISK_SR"
            elif [[ $* == *is-tools-sr=false* ]]; then echo "Training ISOs $ISO_SR"
            fi
            exit 0
        fi
        case $(arg name-label "$@") in
            'Training ISOs')
                [[ $* == *type=iso* && $* == *content-type=iso* && $* == *is-tools-sr=false* ]] || exit 1
                echo "$ISO_SR${ALSO:-}"; exit 0 ;;
            'Lab disks')
                [[ $* == *content-type=user* ]] || exit 1
                echo "$DISK_SR"; exit 0 ;;
            ?*) exit 0 ;;
        esac
        if [[ $* == *'content-type=user'* && $* == *shared=true* ]]; then echo "$DISK_SR"; exit 0; fi
        [[ $* == *'type=iso'* ]] || exit 1
        if [[ $* != *'is-tools-sr=false'* ]]; then echo "$TOOLS_SR,$ISO_SR"
        elif [[ $uuid == "$ISO_SR" ]]; then echo "$ISO_SR"
        elif [[ -z $uuid && $* == *shared=true* ]]; then echo "$ISO_SR${ALSO:-}"
        fi ;;
    sr-create)
        [[ $(arg device-config:location "$@") == "$LAB/var/opt/zealous-iso" &&
            $(arg host-uuid "$@") == "$HOST_ID" &&
            $(arg device-config:legacy_mode "$@") == true ]] || exit 1
        echo "$EXTRA_SR" ;;
    sr-param-get)
        case $uuid:$param in
            "$DISK_SR":content-type) echo user ;;
            "$DISK_SR":name-label) echo 'Lab disks' ;;
            "$ISO_SR":name-label) echo 'Training ISOs' ;;
            *) exit 1 ;;
        esac ;;
    pbd-list) echo 00000000-0000-4000-8000-000000000011 ;;
    pbd-param-get) if [[ $* == *param-key=location* ]]; then echo '192.0.2.2:/iso'; fi ;;
    vm-list|task-list) ;;
    template-list) echo 00000000-0000-4000-8000-000000000012 ;;
    vdi-list)
        library=$(arg sr-uuid "$@")
        if [[ $library == "$ISO_SR" ]]; then folder=$MOUNT
        elif [[ $library == "$EXTRA_SR" ]]; then folder="$LAB/var/opt/zealous-iso"
        else exit 1
        fi
        if [[ -f $folder/$ISO && $* == *"location=$ISO"* ]]; then echo "$ISO_VDI"; fi ;;
    vm-install)
        [[ $* == *'template=00000000-0000-4000-8000-000000000012'* && $* == *"sr-uuid=$DISK_SR"* ]] || exit 1
        echo halted > "$LAB/power"; echo "$VM_ID" ;;
    vm-param-get)
        case $param in
            power-state) cat "$LAB/power" ;;
            name-label) echo ZealOS ;;
        esac ;;
    vdi-create)
        if [[ $* == *helper* ]]; then echo "$BOOT_VDI"; else echo "$OS_VDI"; fi ;;
    vbd-create)
        slot=$(arg device "$@")
        printf '00000000-0000-4000-8000-00000000002%s\n' "$slot" | tee "$LAB/slot$slot" ;;
    vbd-list)
        slot=$(arg userdevice "$@")
        if [[ -f $LAB/slot$slot ]]; then cat "$LAB/slot$slot"; fi ;;
    vm-start) [[ $uuid == "$VM_ID" ]] || exit 1; echo running > "$LAB/power" ;;
    vm-shutdown) [[ $uuid == "$VM_ID" ]] || exit 1; echo halted > "$LAB/power" ;;
    vbd-param-get) if [[ -f $LAB/empty ]]; then echo true; else echo false; fi ;;
    vbd-eject) [[ $uuid == "$(cat "$LAB/slot2")" && $(cat "$LAB/power") == halted ]] || exit 1
        : > "$LAB/empty" ;;
    vdi-import) [[ $uuid == "$BOOT_VDI" && $(stat -c %s "$(arg filename "$@")") == 8388608 ]] ;;
    sr-scan|vm-param-set|vm-memory-limits-set) ;;
    *) echo "Unsupported xe invocation: $*" >&2; exit 1 ;;
esac
MOCK
cat > bin/xe-toolstack-restart <<'MOCK'
#!/bin/bash
echo xe-toolstack-restart >> "$LAB/log"
MOCK

cat > bin/mktemp <<'MOCK'
#!/bin/bash
if [[ ${MOUNT_OPTS:-rw} == ro && $* == *"$MOUNT/"* ]]; then exit 1; fi
exec /usr/bin/mktemp "$@"
MOCK
printf '#!/bin/bash\nexit 0\n' > bin/mountpoint
printf '#!/bin/bash\nexit 80\n' > usr/lib64/xen/bin/qemu-wrapper
printf '#!/bin/bash\nexit 81\n' > usr/bin/xenstore-read
printf '#!/bin/bash\necho "ich9-ahci"\n' > usr/lib64/xen/bin/qemu-system-i386
chmod +x bin/* usr/bin/* usr/lib64/xen/bin/*

fail() {
    echo "FAIL: $*" >&2
    cat "$LAB/log" "$LAB/output" >&2
    exit 1
}
simulate() {
    : > "$LAB/log"
    bash "$LAB/project/setup.sh" "$@" <<< "${ANSWER:-}" > "$LAB/output" 2>&1
}
no_changes() {
    if grep -Eq '^xe (vm-install|vm-start|.*-create|.*-set|sr-scan|vdi-import)|^xe-toolstack-restart' log; then
        fail 'unexpected host or VM write'
    fi
    [[ ! -e $MOUNT/$ISO && ! -e etc/zealous ]] || fail 'unexpected storage or launcher changes'
}

mkdir project
cp -R "$root/host" "$root/efi" project/
sed -e "s|/etc/|$LAB/etc/|g" -e "s|/usr/local/|$LAB/usr/local/|g" \
    -e "s|/usr/lib64/xen/|$LAB/usr/lib64/xen/|g" \
    -e "s|/usr/bin/xenstore-read|$LAB/usr/bin/xenstore-read|g" \
    -e "s|/run/sr-mount/|$LAB/run/sr-mount/|g" \
    -e "s|/var/opt/|$LAB/var/opt/|g" \
    -e 's/\$EUID/0/g' "$root/${1:-setup.sh}" > project/setup.sh

# Validate size input before any storage changes, including malicious arithmetic.
for bad in 0 -2 2041 1000000000000000000 2.5 02 4GiB '1+1' '1;exit'; do
    if simulate --yes --disk-gib "$bad"; then fail "invalid size accepted: $bad"; fi
    no_changes
done
if simulate --disk-gib 3 --finish "$VM_ID"; then fail 'size on finish'; fi
if simulate --check --launcher-only; then fail 'conflicting modes'; fi
no_changes
simulate --check --disk-gib 2040 || fail 'VHD upper bound'
grep -Fq 'System VDI: 2040 GiB' output || fail 'wrong preflight size'
no_changes
if ANSWER=$'\nNO' simulate; then fail 'cancel after default'; fi
grep -Fq 'System VDI: 2 GiB' output || fail 'empty input did not accept default'
no_changes
if ANSWER=$'0\nabc\n1\nNO' simulate; then fail 'cancel after retry'; fi
grep -Fq 'System VDI: 1 GiB' output || fail 'size retry'
no_changes
if ANSWER=NO simulate --launcher-only; then fail 'unconfirmed launcher'; fi
no_changes
simulate --list-srs || fail 'listing SRs'
grep -Fq 'Lab disks' output && grep -Fq 'Training ISOs' output || fail 'missing SR choices'
no_changes
DEFAULT_DISK='<not in database>' simulate --check || fail 'unset default disk SR'
grep -Fq "Lab disks ($DISK_SR)" output || fail 'attached shared disk SR fallback'
no_changes
simulate --check || fail 'preflight'
no_changes
simulate --check --iso-sr 'Training ISOs' --disk-sr 'Lab disks' || fail 'SR labels with spaces'
grep -Fq "Lab disks ($DISK_SR)" output && grep -Fq "Training ISOs ($ISO_SR)" output || fail 'label resolution'
no_changes
if ALSO=",$EXTRA_SR" simulate --yes --iso-sr 'Training ISOs'; then fail 'ambiguous label'; fi
no_changes
if simulate --yes --disk-sr 'Unknown disk SR'; then fail 'unknown label'; fi
no_changes
(
    flock -n 8
    if simulate --yes; then fail 'overlapping jobs'; fi
    grep -Fq 'Another setup' output || fail 'lock check'
) 8< etc/xenopsd.conf.d
no_changes
if ALSO=",$EXTRA_SR" simulate --yes; then fail 'ambiguous ISO selection'; fi
grep -Fq 'Multiple attached' output || fail 'missing ambiguous SR error'
no_changes
if simulate --yes --iso-sr "$TOOLS_SR"; then fail 'accepted guest tools SR'; fi
no_changes
if MOUNT_OPTS=ro simulate --yes; then fail 'read-only ISO storage'; fi
grep -Fq 'Cannot write' output || fail 'missing read-only SR error'
no_changes
printf 'ZealOS ISO fake bytes\n' > asset
if simulate --yes; then fail 'corrupted ISO'; fi
grep -Fq 'mismatch' output || fail 'missing digest error'
no_changes
printf 'ZealOS ISO test bytes\n' > asset
printf 'other content' > "$MOUNT/$ISO"
if simulate --yes; then fail 'accepted existing ISO with a different checksum'; fi
[[ $(cat "$MOUNT/$ISO") == 'other content' ]] || fail 'existing ISO overwritten'
rm "$MOUNT/$ISO"
no_changes
ALSO=",$EXTRA_SR" simulate --yes --iso-sr "$ISO_SR" --disk-sr "$DISK_SR" || fail 'explicit selection'
grep -Eq 'xe vdi-create .*system .*virtual-size=2GiB$' log || fail 'noninteractive default'
grep -Eq 'xe vdi-create .*helper .*virtual-size=8MiB$' log || fail 'fixed helper size'
cmp asset "$MOUNT/$ISO" || fail 'ISO publication'
[[ -f etc/zealous/vms/$VM_ID && ! -s etc/zealous/vms/$VM_ID ]] || fail 'missing opt-in marker'
grep -Fq "xe sr-scan uuid=$ISO_SR" log || fail 'ISO SR refresh'
grep -Fq "xe vdi-import uuid=$BOOT_VDI" log || fail 'helper import'
grep -Fq "xe vm-start uuid=$VM_ID on=$HOST_ID" log || fail 'VM start on chosen host'
grep -Fq 'xe-toolstack-restart' log || fail 'toolstack restart'
grep -Fq "https://192.0.2.1/#/vm/$VM_ID/console" output || fail 'VM console link'
grep -Fq "setup.sh --finish $VM_ID" output || fail 'missing installer instructions'
grep -Fq "vdi-uuid=$BOOT_VDI device=0 type=Disk mode=RO" log || fail 'helper mapping'
grep -Fq "vdi-uuid=$OS_VDI device=1 type=Disk mode=RW" log || fail 'system mapping'
grep -Fq "vdi-uuid=$ISO_VDI device=2 type=CD mode=RO" log || fail 'DVD mapping'
grep -Fq 'platform:device-model=qemu-upstream-compat' log || fail 'wrong device model'

# A resume must avoid reprovisioning, and finishing requires a fresh confirmation.
simulate --resume "$VM_ID" || fail 'resuming a running VM'
if grep -Eq '(^curl|^xe (vm-install|vm-start|.*-create)|^xe-toolstack-restart)' log; then fail 'resume duplicated work'; fi
if simulate --yes --finish "$VM_ID"; then fail 'finish accepted --yes alone'; fi
[[ $(cat power) == running && ! -f empty ]] || fail 'unconfirmed power change'
mv slot1 saved
if ANSWER=YES simulate --finish "$VM_ID"; then fail 'accepted missing system disk'; fi
[[ $(cat power) == running && ! -f empty ]] || fail 'unsafe shutdown'
mv saved slot1
ANSWER=YES simulate --finish "$VM_ID" || fail 'disk boot command'
[[ $(cat power) == running && -f empty ]] || fail 'expected a running VM with DVD ejected'
grep -Fq 'DriveRep;' output || fail 'missing disk verification instructions'
if ANSWER=YES simulate --finish "$VM_ID"; then fail 'repeated finish on empty DVD'; fi
if grep -q 'vm-shutdown' log; then fail 'stopped an already installed VM'; fi

# A new local ISO choice must never move the existing shared image.
rm slot0 slot1 slot2 empty
ANSWER=$'invalid\n8\nYES' MOUNT_OPTS=ro simulate --local-iso --name 'Another guest' || fail 'local ISO creation'
cmp asset var/opt/zealous-iso/"$ISO" || fail 'missing local ISO'
cmp asset "$MOUNT/$ISO" || fail 'shared ISO changed'
grep -Fq "xe sr-scan uuid=$EXTRA_SR" log || fail 'local ISO rescan'
if grep -q '^xe-toolstack-restart' log; then fail 'restarted for identical installed launcher'; fi
grep -Eq 'xe vdi-create .*system .*virtual-size=8GiB$' log || fail 'interactive size override'
grep -Eq 'xe vdi-create .*helper .*virtual-size=8MiB$' log || fail 'helper resized'
rm slot0 slot1 slot2
ANSWER=YES simulate --disk-gib 12 || fail 'CLI size override'
grep -Eq 'xe vdi-create .*system .*virtual-size=12GiB$' log || fail 'wrong CLI size'
grep -Fq "bash $LAB/project/setup.sh --finish $VM_ID" output || fail 'finish missing full path'

# Keep launcher-only installation isolated from guest provisioning.
mv etc/zealous saved-state
mv etc/xenopsd.conf.d/90-zealous.conf saved-conf
mv usr/local/sbin/zealous-qemu-wrapper saved-wrapper
echo 'upstream-compat-qemu-dm-wrapper=/custom' > etc/xenopsd.conf.d/existing.conf
if simulate --launcher-only --yes; then fail 'overrode a custom launcher'; fi
rm etc/xenopsd.conf.d/existing.conf
ANSWER=YES simulate --launcher-only || fail 'launcher-only confirmation'
grep -Fq 'xe-toolstack-restart' log || fail 'missing toolstack restart'
cmp saved-wrapper usr/local/sbin/zealous-qemu-wrapper || fail 'launcher mismatch'
cmp saved-conf etc/xenopsd.conf.d/90-zealous.conf || fail 'drop-in mismatch'
[[ -z $(ls -A etc/zealous/vms) ]] || fail 'unexpected marker'
if grep -Eq '^curl|^xe (sr-|vm-|vdi-|vbd-)' log; then fail 'launcher-only touched storage or VM'; fi
simulate --launcher-only --yes || fail 'repeated launcher installation'
if grep -Fq 'xe-toolstack-restart' log; then fail 'unnecessary restart'; fi
echo 'Setup tests passed'

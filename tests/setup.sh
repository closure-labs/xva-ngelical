#!/bin/bash
# Offline CLI checks. Only execute a disposable copy, with mock host paths,
# Xen calls, GitHub responses, mounts and toolstack restart.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
export LAB
LAB=$(mktemp -d /tmp/zealous-test.XXXXXXXX)
trap 'rm -rf -- "$LAB"' EXIT
cd "$LAB"
mkdir -p bin etc/xenopsd.conf.d usr/{local/sbin,lib64/xen/bin,bin,share/edk2} run/sr-mount tmp var/opt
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
            restrictions)
                [[ $uuid == "$POOL_ID" && $(arg param-key "$@") == platform_filter ]] || exit 1
                [[ ${FILTER:-} != failure ]] || exit 1
                echo "${FILTER-false}" ;;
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
        : > "$LAB/override"
        echo halted > "$LAB/power"; echo "$VM_ID" ;;
    vm-param-set)
        fw=$(arg platform:ovmf-override "$@")
        if [[ -n $fw ]]; then
            [[ $uuid == "$VM_ID" ]] || exit 1
            echo "$fw" > "$LAB/override"
        fi ;;
    vm-param-get)
        case $param in
            power-state) cat "$LAB/power" ;;
            dom-id) echo 23 ;;
            name-label) echo ZealOS ;;
            platform)
                [[ $uuid == "$VM_ID" && $(arg param-key "$@") == ovmf-override ]] || exit 1
                if [[ ${FULL_PLATFORM:-} == yes ]]; then
                    echo "vga: std; ovmf-override: $(cat "$LAB/override"); videoram: 16"
                else
                    cat "$LAB/override"
                fi ;;
        esac ;;
    vdi-create)
        if [[ $* == *helper* ]]; then echo "$BOOT_VDI"; else echo "$OS_VDI"; fi ;;
    vbd-create)
        slot=$(arg device "$@")
        printf '00000000-0000-4000-8000-00000000002%s\n' "$slot" | tee "$LAB/slot$slot" ;;
    vbd-list)
        slot=$(arg userdevice "$@")
        if [[ $slot == 0 && ${FAIL_SLOT0:-} == yes ]]; then exit 1; fi
        if [[ -f $LAB/slot$slot ]]; then cat "$LAB/slot$slot"; fi ;;
    vm-start) [[ $uuid == "$VM_ID" ]] || exit 1; echo running > "$LAB/power" ;;
    vm-shutdown) [[ $uuid == "$VM_ID" ]] || exit 1; echo halted > "$LAB/power" ;;
    vbd-param-get) if [[ -f $LAB/empty ]]; then echo true; else echo false; fi ;;
    vbd-eject) [[ $uuid == "$(cat "$LAB/slot2")" && $(cat "$LAB/power") == halted ]] || exit 1
        : > "$LAB/empty" ;;
    vdi-import) [[ $uuid == "$BOOT_VDI" && $(stat -c %s "$(arg filename "$@")") == 8388608 ]] ;;
    sr-scan|vm-memory-limits-set) ;;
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
cat > usr/bin/xenstore-read <<'MOCK'
#!/bin/bash
set -eu
[[ $(cat "$LAB/power") == running ]] || exit 1
case $1 in
    /local/domain/23/vm) echo "/vm/${RUNNING_VM:-$VM_ID}" ;;
    /local/domain/23/platform/ovmf-override)
        if [[ ${RUNTIME:-} == missing ]]; then exit 1; fi
        echo "${RUNTIME:-$(cat "$LAB/override")}" ;;
    *) exit 81 ;;
esac
MOCK
cat > bin/stat <<'MOCK'
#!/bin/bash
set -eu
if [[ $1 == -c && $2 == '%u:%h:%a' && $3 == "$LAB/usr/share/edk2/"* ]]; then
    exec /usr/bin/stat -c "${FW_UID:-0}:%h:%a" "$3"
fi
exec /usr/bin/stat "$@"
MOCK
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
    -e "s|/usr/share/edk2|$LAB/usr/share/edk2|g" \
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
# A pre-staged firmware file must be a simple basename. Reject symlinks,
# directories, zero-length files, a missing filter setting and XAPI errors.
fw=Zealous-Xen_1.fd
firmware=usr/share/edk2/$fw
printf 'Firmware fixture\n' > "$firmware"
chmod 0644 "$firmware"
fw_sha=$(sha256sum "$firmware" | cut -d' ' -f1)
ln -s "$fw" usr/share/edk2/link.fd
: > usr/share/edk2/empty.fd
mkdir usr/share/edk2/dir.fd
for bad in '' . .. "/$firmware" "../edk2/$fw" 'file with spaces' 'file;exit' missing.fd link.fd empty.fd dir.fd; do
    if simulate --yes --ovmf-override "$bad"; then fail "accepted bad firmware: $bad"; fi
    no_changes
done
if FW_UID=1000 simulate --yes --ovmf-override "$fw"; then fail 'firmware owned by a user'; fi
no_changes
ln "$firmware" hardlink
if simulate --yes --ovmf-override "$fw"; then fail 'firmware has multiple links'; fi
no_changes
rm hardlink
for unsafe in 0664 0646; do
    chmod "$unsafe" "$firmware"
    if simulate --yes --ovmf-override "$fw"; then fail 'writable firmware accepted'; fi
    no_changes
done
chmod 0644 "$firmware"
for setting in true '' unknown failure 'platform_filter: true; unrelated: false' 'other_platform_filter: false' 'platform_filter: false; platform_filter: true'; do
    if FILTER=$setting simulate --yes --ovmf-override "$fw"; then fail 'missing or enabled platform filter'; fi
    grep -q platform_filter output || fail 'missing platform filter error'
    no_changes
done
if simulate --launcher-only --yes --ovmf-override "$fw"; then fail 'firmware on launcher-only'; fi
no_changes
simulate --check --ovmf-override "$fw" || fail 'firmware preflight'
grep -Fq "$fw_sha" output && grep -Fq 'No helper disk' output || fail 'missing firmware details'
grep -Fq 'Warning: Custom firmware' output || fail 'missing custom firmware warning'
no_changes
# Verify that the documented filename enforces the exact documented digest.
pinned=zealous-xen-20261117-3.fc45.fd
pin=2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da
cp "$firmware" "usr/share/edk2/$pinned"
if simulate --check --ovmf-override "$pinned"; then fail 'accepted a mismatched firmware digest'; fi
grep -Fq "SHA-256 mismatch for $pinned" output || fail 'missing firmware digest error'
no_changes
sed -i.bak "s/^tested_ovmf_sha=$pin$/tested_ovmf_sha=$fw_sha/" project/setup.sh
simulate --check --ovmf-override "$pinned" || fail 'pinned firmware preflight'
if grep -Fq 'Warning: Custom firmware' output; then fail 'misidentified pinned firmware'; fi
mv project/setup.sh.bak project/setup.sh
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
[[ ! -s override && $(cat "etc/zealous/$VM_ID.devices") == "$HOST_ID $(cat slot0) $(cat slot1) $(cat slot2)" ]] ||
    fail 'unexpected change to default helper setup'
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

# Override mode retains the launcher and slot 1/2 mapping, without a helper.
rm slot0 slot1 slot2
FILTER='other: true; platform_filter: false; remaining: false' FULL_PLATFORM=yes \
    simulate --ovmf-override "$fw" --yes || fail 'firmware provisioning'
[[ ! -e slot0 && -s slot1 && -s slot2 && $(cat override) == "$fw" ]] || fail 'wrong firmware layout'
[[ $(grep -c '^xe vdi-create ' log) == 1 && $(grep -c '^xe vbd-create ' log) == 2 ]] || fail 'unexpected disk count'
if grep -Eq '^xe vdi-import |^xe-toolstack-restart|^xe vbd-create .* device=0 ' log; then fail 'unexpected helper or restart'; fi
grep -Fq "vdi-uuid=$OS_VDI device=1 type=Disk mode=RW" log || fail 'missing firmware-mode disk'
grep -Fq "vdi-uuid=$ISO_VDI device=2 type=CD mode=RO" log || fail 'missing firmware-mode DVD'
record="etc/zealous/$VM_ID.devices"
[[ $(cat "$record") == "$HOST_ID - $(cat slot1) $(cat slot2) $fw $fw_sha" ]] || fail 'firmware record mismatch'
[[ $(cat power) == running ]] || fail 'firmware VM did not start'
blocked_finish() {
    if ANSWER=YES simulate --finish "$VM_ID" "$@"; then fail 'unsafe finish with firmware or devices changed'; fi
    [[ $(cat power) == running && ! -e empty ]] || fail 'changed VM power or tray'
    if grep -Eq '^xe (vm-shutdown|vbd-eject|vm-start)' log; then fail 'unexpected power or storage action'; fi
}
blocked_finish --ovmf-override "$fw"
FILTER=true blocked_finish
FAIL_SLOT0=yes blocked_finish
RUNNING_VM=$EXTRA_SR blocked_finish
RUNTIME=missing blocked_finish
RUNTIME=unexpected.fd blocked_finish
if RUNTIME=missing simulate --resume "$VM_ID"; then fail 'accepted missing XenStore override'; fi
grep -Fq 'XenStore' output || fail 'missing runtime error'
id_for 99 > slot0
blocked_finish
rm slot0
cp "$firmware" original
echo modified > "$firmware"
blocked_finish
grep -Fq 'firmware has changed' output || fail 'missing firmware checksum error'
mv original "$firmware"
echo changed > override
blocked_finish
echo "$fw" > override
cp "$record" saved-record
echo "$HOST_ID - $(cat slot1) $(cat slot2)" > "$record"
blocked_finish
mv saved-record "$record"
echo halted > power
mv "$firmware" saved-fw
if simulate --resume "$VM_ID"; then fail 'resumed without firmware'; fi
[[ $(cat power) == halted ]] || fail 'started without firmware'
mv saved-fw "$firmware"
simulate --resume "$VM_ID" || fail 'resume with recorded firmware'
[[ $(cat power) == running ]] || fail 'did not resume firmware VM'
ANSWER=YES simulate --finish "$VM_ID" || fail 'firmware disk boot command'
[[ $(cat power) == running && -f empty && ! -e slot0 ]] || fail 'failed firmware finish'
grep -Fq 'DriveRep;' output || fail 'missing firmware disk verification instructions'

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

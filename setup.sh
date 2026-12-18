#!/bin/bash
# XCP-ng 8.3 dom0, Bash 4. Run from the checked-out repository.
set -Eeuo pipefail
umask 077
root=$(cd "$(dirname "$0")" && pwd)
conf=/etc/xenopsd.conf.d/90-zealous.conf
launcher=/usr/local/sbin/zealous-qemu-wrapper
state=/etc/zealous
inventory=/etc/xensource-inventory
api=https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest
helper_sha=d02de4183779c5d8d27e703f569ec43e34361a3c82dcfa7b796a3bffe7868ef3
iso_sr= disk_sr= name=ZealOS mode=setup vm= tmp= partial= yes=no local_iso=no
script=$(basename "$0")
usage() {
    cat <<HELP
bash $script [--check] [--name NAME] [--iso-sr LABEL_OR_UUID | --local-iso] [--disk-sr LABEL_OR_UUID] [--yes]
bash $script --resume VM_UUID
bash $script --finish VM_UUID
--list-srs   Show pool ISO libraries and disk SRs by name and UUID.
--check      Inspect storage, release and host without provisioning.
--local-iso  Explicitly use/create /var/opt/zealous-iso on this host.
--yes        Approve provisioning and xe-toolstack-restart if needed.
--resume     Start this tool's fully configured VM on this host after interruption.
--finish     Only at the installer's reboot prompt. Halt, eject and cold boot.
HELP
}
die() { echo "zealous: $*" >&2; exit 1; }
uuid() { [[ $1 =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; }
confirm() {
    local reply
    [[ $yes == yes ]] && return
    read -r -p "$1 Type YES to proceed: " reply && [[ $reply == YES ]] || die 'Cancelled.'
}
cleanup() {
    if [[ -n $partial ]]; then rm -f -- "$partial"; fi
    if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi
}
trap cleanup EXIT
while (( $# )); do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --name) name=${2:?missing name}; shift ;;
        --iso-sr) iso_sr=${2:?missing ISO SR}; shift ;;
        --disk-sr) disk_sr=${2:?missing disk SR}; shift ;;
        --local-iso) local_iso=yes ;;
        --yes) yes=yes ;;
        --check) mode=check ;;
        --list-srs) mode=list ;;
        --resume|--finish) mode=${1#--}; vm=${2:?missing VM UUID}; shift ;;
        *) die "Unknown option $1. See --help." ;;
    esac
    shift
done
[[ $EUID == 0 ]] || die 'Run on the chosen XCP-ng host as root.'
[[ -r $inventory ]] || die 'Cannot locate XCP-ng inventory.'
# shellcheck disable=SC1090
source "$inventory"
exec 9< /etc/xenopsd.conf.d
flock -n 9 || die 'Another setup is running on this host.'
[[ $PRODUCT_VERSION == 8.3* ]] || die 'Only XCP-ng 8.3 is supported.'
host=$INSTALLATION_UUID
uuid "$host" || die 'Invalid host inventory UUID.'
pool=$(xe pool-list --minimal)
uuid "$pool" || die 'Expected one pool.'
master=$(xe pool-param-get uuid="$pool" param-name=master)
addr=$(xe host-param-get uuid="$master" param-name=address)
if [[ $addr == *:* ]]; then addr="[$addr]"; fi
host_name=$(xe host-param-get uuid="$host" param-name=name-label)
pbd() { xe pbd-list host-uuid="$host" sr-uuid="$1" currently-attached=true --minimal; }
live() {
    [[ $(xe host-param-get uuid="$host" param-name=host-metrics-live) == true &&
       $(xe host-param-get uuid="$host" param-name=enabled) == true ]]
}
if [[ $mode == list ]]; then
    echo "ISO libraries (excluding guest tools)"
    xe sr-list type=iso content-type=iso is-tools-sr=false params=name-label,uuid,shared
    echo "Virtual disk SRs"
    xe sr-list content-type=user params=name-label,uuid,shared
    exit 0
fi
check_launcher() {
    [[ -x $launcher && -f $conf ]] &&
        cmp -s "$root/host/zealos-qemu-wrapper" "$launcher" &&
        [[ $(cat "$conf") == "upstream-compat-qemu-dm-wrapper=$launcher" ]]
}
power() { xe vm-param-get uuid="$vm" param-name=power-state; }
verify_vm() {
    uuid "$vm" && [[ -f $state/vms/$vm && ! -L $state/vms/$vm &&
        ! -s $state/vms/$vm && -f $state/$vm.devices ]] ||
        die 'No complete local setup for this VM.'
    read -r owner helper_vbd system_vbd dvd < "$state/$vm.devices"
    [[ $owner == "$host" ]] && check_launcher || die 'Wrong host or changed launcher.'
    local slot=0 id
    for id in "$helper_vbd" "$system_vbd" "$dvd"; do
        uuid "$id" && [[ $(xe vbd-list vm-uuid="$vm" userdevice="$slot" --minimal) == "$id" ]] ||
            die "Unexpected attachment at slot $slot. Inspect the VM manually."
        slot=$((slot+1))
    done
}
start() {
    live || die 'Host not ready. Wait for XAPI and use --resume.'
    if [[ $(power) == halted ]]; then
        xe vm-start uuid="$vm" on="$host"
    fi
    [[ $(power) == running ]] || die 'VM did not reach running state.'
    echo "VM running. Open the XO Lite console on $host_name:"
    echo "https://$addr/#/vm/$vm/console"
    if [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) == true ]]; then
        echo 'DVD empty. Verify disk boot with DriveRep; at the ZealOS prompt.'
    else
        echo 'Wait for Install onto hard drive. Press Y, Y for VM, then I for new install.'
        echo 'This repartitions the system disk. Wait through both C and D.'
        echo "At Reboot Now leave it waiting, then run: bash $script --finish $vm"
    fi
}
if [[ $mode == finish || $mode == resume ]]; then
    verify_vm
    if [[ $mode == finish ]]; then
        if [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) == true ]]; then
            die 'DVD is already empty. Use --resume to start from disk.'
        fi
        yes=no
        confirm "Only after copying and bootloader setup have finished. Halt $vm and eject its DVD?"
        if [[ $(power) == running ]]; then xe vm-shutdown uuid="$vm" force=true; fi
        [[ $(power) == halted ]] || die 'VM not halted.'
        if [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) != true ]]; then
            xe vbd-eject uuid="$dvd"
        fi
        [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) == true ]] || die 'Eject failed.'
    fi
    start
    exit 0
fi
[[ $local_iso == no || -z $iso_sr ]] || die 'Choose --local-iso or --iso-sr.'
for cmd in curl bunzip2 base64 sha256sum mountpoint xe-toolstack-restart; do
    command -v "$cmd" >/dev/null || die "Missing $cmd"
done
py=$(command -v python3 || command -v python) || die 'Python 2.7 or 3 is required.'
live || die 'Host must be enabled and live.'
[[ -x /usr/lib64/xen/bin/qemu-wrapper && -x /usr/bin/xenstore-read ]] || die 'Missing Xen tools.'
/usr/lib64/xen/bin/qemu-system-i386 -device ich9-ahci,help >/dev/null 2>&1 ||
    die 'QEMU does not expose the expected ICH9 AHCI controller.'
bash -n "$root/host/zealos-qemu-wrapper"
template=$(xe template-list name-label='Other install media' --minimal)
uuid "$template" || die 'Expected one Other install media template.'
select_sr() {
    local label=$1 candidates id ids attached shared
    shift
    for shared in true false; do
        candidates=()
        ids=$(xe sr-list "$@" shared="$shared" --minimal) || return 1
        for id in ${ids//,/ }; do
            uuid "$id" || continue
            attached=$(pbd "$id") || return 1
            if uuid "$attached"; then candidates+=("$id"); fi
        done
        if (( ${#candidates[@]} == 1 )); then echo "${candidates[0]}"; return; fi
        if (( ${#candidates[@]} > 1 )); then
            die "Multiple attached candidates. Specify --$label-sr UUID from: ${candidates[*]}"
        fi
    done
    die "No attached $label SR found. See README."
}
resolve_sr() {
    local kind=$1 label=$2 matches id pb hits=()
    shift 2
    if uuid "$label"; then echo "$label"; return; fi
    matches=$(xe sr-list name-label="$label" "$@" --minimal) || return 1
    for id in ${matches//,/ }; do
        uuid "$id" || continue
        pb=$(pbd "$id") || return 1
        if uuid "$pb"; then hits+=("$id"); fi
    done
    case ${#hits[@]} in
        0) die "No attached $kind SR named '$label'. Use --list-srs." ;;
        1) echo "${hits[0]}" ;;
        *) die "Multiple attached $kind SRs named '$label'. Use --$kind-sr with one UUID: ${hits[*]}" ;;
    esac
}
if [[ -n $iso_sr ]]; then
    iso_sr=$(resolve_sr iso "$iso_sr" type=iso content-type=iso is-tools-sr=false)
fi
if [[ -n $disk_sr ]]; then
    disk_sr=$(resolve_sr disk "$disk_sr" content-type=user)
else
    disk_sr=$(xe pool-param-get uuid="$pool" param-name=default-SR)
    uuid "$disk_sr" || disk_sr=$(select_sr disk content-type=user)
fi
uuid "$disk_sr" && uuid "$(pbd "$disk_sr")" &&
    [[ $(xe sr-param-get uuid="$disk_sr" param-name=content-type) == user ]] ||
    die 'Specify an attached user disk SR with --disk-sr UUID.'
iso_dir=/var/opt/zealous-iso
if [[ $local_iso == yes ]]; then
    iso_sr=$(xe sr-list type=iso name-label="Zealous ISO $host" --minimal)
    [[ -n $iso_sr || ! -e $iso_dir ]] || die 'Local directory already exists. Register it and use --iso-sr.'
else
    [[ -n $iso_sr ]] || iso_sr=$(select_sr iso type=iso content-type=iso is-tools-sr=false)
fi
if [[ -n $iso_sr ]]; then
    uuid "$iso_sr" && [[ $(xe sr-list uuid="$iso_sr" type=iso is-tools-sr=false --minimal) == "$iso_sr" ]] ||
        die 'Invalid ISO SR or guest tools SR.'
    pb=$(pbd "$iso_sr")
    uuid "$pb" || die 'ISO SR is not attached on this host.'
    cfg() { xe pbd-param-get uuid="$pb" param-name=device-config param-key="$1" 2>/dev/null || true; }
    if [[ $(cfg legacy_mode) == true ]]; then
        base=$(cfg location)
        [[ $base == /* && $base != / ]] || die 'Invalid legacy ISO location.'
    else
        base=/run/sr-mount/$iso_sr
        mountpoint -q "$base" || die "Missing mount at $base"
    fi
    sub=$(cfg iso_path)
    iso_dir=$(realpath -e "$base/${sub#/}") || die 'ISO directory cannot be resolved.'
    [[ $iso_dir != / && -d $iso_dir && $iso_dir/ == "$(realpath -e "$base")/"* ]] || die 'Invalid ISO subdirectory.'
    [[ $local_iso == no || $iso_dir == /var/opt/zealous-iso ]] || die 'Unexpected local SR path.'
fi
fetch() { curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 15 "$@"; }
asset=$(fetch "$api" | "$py" "$root/efi/release.py")
read -r url digest size <<< "$asset"
file=${url##*/}
target=$iso_dir/$file
verify() {
    [[ -f $1 && ! -L $1 && $(stat -c %s "$1") == "$size" ]] &&
        [[ $(sha256sum "$1" | cut -d' ' -f1) == "$digest" ]]
}
echo "Host: $host_name ($host)   New VM: $name"
echo "Disk SR: $(xe sr-param-get uuid="$disk_sr" param-name=name-label) ($disk_sr)"
if [[ -n $iso_sr ]]; then
    echo "ISO SR: $(xe sr-param-get uuid="$iso_sr" param-name=name-label) ($iso_sr)"
else
    echo 'ISO SR: new local ISO SR'
fi
echo "ISO: $target"
if [[ -n $iso_sr && ! -e $target && ! -w $iso_dir ]]; then
    echo 'ISO directory appears read-only. Pre-stage the ISO or use --local-iso.' >&2
fi
echo "$url   SHA-256: $digest"
if [[ -e $target || -L $target ]]; then
    verify "$target" || die 'Existing ISO differs from GitHub digest. No overwrite attempted.'
    echo 'Verified existing ISO.'
fi
echo 'Installs a host launcher and restarts the management toolstack on first setup.'
echo 'Use a maintenance window. Existing backups or other management tasks may be interrupted.'
if [[ -e $launcher || -e $conf ]]; then
    check_launcher || die 'Existing launcher or configuration differs. No files replaced.'
fi
for f in /etc/xenopsd.conf /etc/xenopsd.conf.d/*; do
    [[ -f $f && $f != "$conf" ]] || continue
    if grep -Eq '^[[:space:]]*upstream-compat-qemu-dm-wrapper[[:space:]]*=' "$f"; then
        die "Existing custom launcher in $f. Do not stack launchers."
    fi
done
exists=$(xe vm-list name-label="$name" --minimal)
[[ -z $exists ]] || die "VM name already exists ($exists). Choose --name or use --resume."
if [[ $mode == check ]]; then
    echo 'Check only. Write access, available space and actual boot are not tested.'
    exit 0
fi
confirm 'Create a new VM with two VDIs and install the launcher?'
tmp=$(mktemp -d)
base64 -d "$root/efi/helper.img.bz2.b64" | bunzip2 > "$tmp/helper.img"
echo "$helper_sha  $tmp/helper.img" | sha256sum -c -
if [[ -z $iso_sr ]]; then
    mkdir -m 755 "$iso_dir"
    iso_sr=$(xe sr-create host-uuid="$host" type=iso content-type=iso name-label="Zealous ISO $host" \
        device-config:location="$iso_dir" device-config:legacy_mode=true)
    uuid "$iso_sr" || die 'Local SR registration failed.'
fi
if [[ ! -e $target ]]; then
    partial=$(mktemp "$iso_dir/.zealous.XXXXXXXX") ||
        die "Cannot write to ISO SR. Upload $url there, then rerun, or explicitly select --local-iso."
    fetch "$url" -o "$partial"
    verify "$partial" || die 'ISO size or SHA-256 mismatch.'
    chmod 644 "$partial"
    mv -n "$partial" "$target"
fi
verify "$target" || die 'Published ISO failed verification.'
xe sr-scan uuid="$iso_sr"
cdid=$(xe vdi-list sr-uuid="$iso_sr" location="$file" --minimal)
uuid "$cdid" || die 'Rescan did not find exactly one matching ISO VDI.'
for path in "$state" "$state/vms" "$launcher" "$conf"; do
    [[ ! -L $path ]] || die "Unexpected symlink at $path"
done
install -d -m 0755 "$state" "$state/vms"
vm=$(xe vm-install template="$template" new-name-label="$name" sr-uuid="$disk_sr")
uuid "$vm" || die 'VM creation returned an invalid UUID.'
echo "Created VM $vm. Record this UUID. Partial builds are never auto-deleted."
xe vm-param-set uuid="$vm" affinity="$host" HVM-boot-params:firmware=uefi HVM-boot-params:order=cd \
    platform:vga=std platform:videoram=16 platform:secureboot=false \
    name-description="ZealOS lab. Start only on $host_name. Keep UEFI helper 0, system 1 and DVD 2."
xe vm-param-set uuid="$vm" platform:device-model=qemu-upstream-compat
xe vm-memory-limits-set uuid="$vm" static-min=1GiB static-max=1GiB dynamic-min=1GiB dynamic-max=1GiB
existing_vbds=$(xe vbd-list vm-uuid="$vm" --minimal)
[[ -z $existing_vbds ]] || die 'Template already has disks. Inspect before proceeding.'
disk() {
    xe vdi-create name-label="$name $1" sr-uuid="$disk_sr" type=user virtual-size="$2"
}
attach() {
    uuid "$1" || die 'Invalid VDI UUID.'
    xe vbd-create vm-uuid="$vm" vdi-uuid="$1" device="$2" type="$3" mode="$4" bootable=true
}
helper=$(disk 'UEFI SATA helper' 8MiB)
uuid "$helper" || die 'Helper VDI creation failed.'
echo "Helper VDI $helper"
xe vdi-import uuid="$helper" filename="$tmp/helper.img" format=raw
system=$(disk system 2GiB)
echo "System VDI $system"
helper_vbd=$(attach "$helper" 0 Disk RO)
system_vbd=$(attach "$system" 1 Disk RW)
dvd=$(attach "$cdid" 2 CD RO)
uuid "$helper_vbd" && uuid "$system_vbd" && uuid "$dvd" || die 'Attachment failure.'
echo "$host $helper_vbd $system_vbd $dvd" > "$state/$vm.devices"
install -m 0644 /dev/null "$state/vms/$vm"
echo "If disconnected after setup, reconnect to this host and run: bash $script --resume $vm"
if ! check_launcher; then
    install -m 0755 "$root/host/zealos-qemu-wrapper" "$launcher"
    printf 'upstream-compat-qemu-dm-wrapper=%s\n' "$launcher" > "$tmp/90-zealous.conf"
    install -m 0644 "$tmp/90-zealous.conf" "$conf"
    echo 'Restarting the management toolstack. Wait for this host to report live and enabled.'
    xe-toolstack-restart
    for ((i=0; i<90; i++)); do
        if live 2>/dev/null; then break; fi
        sleep 3
    done
fi
verify_vm
start

#!/bin/bash
# XCP-ng 8.3 dom0, Bash 4. Run from the checked-out repository.
set -Eeuo pipefail
umask 077
if [[ ${1-} == --build ]]; then
    shift
    cd "$(dirname "$0")"
    if [[ ! -f tools/ordain.sh || ! -f temple.pkr.hcl ]]; then
        echo 'Use ./anoint --build in a full XVA-ngelical checkout on a Linux workstation.' >&2
        exit 1
    fi
    exec bash tools/ordain.sh "$@"
fi
root=$(cd "$(dirname "$0")" && pwd)
conf=/etc/xenopsd.conf.d/90-zealous.conf
launcher=/usr/local/sbin/zealous-qemu-wrapper
state=/etc/zealous
firmware_dir=/usr/share/edk2
loader=/usr/libexec/xen/bin/xenguest
tested_ovmf=zealous-xen-20261117-3.fc45.fd
tested_ovmf_sha=2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da
firmware_url=https://github.com/closure-labs/xva-ngelical/releases/download/firmware-20261117-3.fc45/zealous-xen-20261117-3.fc45.tar.gz
firmware_archive_sha=ee4fdd108b2c1cf5218fb09ac67cc145926e02a0f09f2d64c15a29ea62bd6e55
ovmf= ovmf_sha= boot=auto download_ovmf=no
inventory=/etc/xensource-inventory
api=https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest
gospel=
helper_sha=d02de4183779c5d8d27e703f569ec43e34361a3c82dcfa7b796a3bffe7868ef3
xva_url=https://github.com/closure-labs/xva-ngelical/releases/download/zealos-2.03.122-xva1/zealos-2.03.122-xcp-ng-8.3.xva
xva_size=32093332
xva_sha=84c66f3123034a4d6a6ddff8c6a843fd1f3dbc96f95cf9061d1c06dd9c196587
xva_file= allow_rolling_file=no
iso_sr= disk_sr= name=ZealOS named=no mode=setup vm= tmp= partial= yes=no local_iso=no
script=$(basename "$0")
printf -v run_script '%q' "$(readlink -f "$0")"
default_gib=2
max_gib=2040
disk_gib= memory= vcpus=
preach() { printf '%s\n' "$*"; }
die() { preach "anoint: $*" >&2; exit 1; }
valid_size() {
    [[ $1 =~ ^[1-9][0-9]{0,3}$ ]] && (( $1 <= max_gib ))
}
set_memory() {
    local amount
    # Validate before Bash evaluates any argument as arithmetic.
    [[ $1 =~ ^([1-9][0-9]{0,4})([GgMm])([Ii][Bb])?$ ]] ||
        die 'Use a whole number of GiB or MiB for --tithe, for example 2G or 1536MiB.'
    amount=${BASH_REMATCH[1]}
    case ${BASH_REMATCH[2]} in
        G|g) (( amount <= 16 )) || die 'Use 1 to 16 GiB for --tithe.'
             memory=${amount}GiB ;;
        M|m) (( amount >= 1024 && amount <= 16384 )) || die 'Use 1024 to 16384 MiB for --tithe.'
             memory=${amount}MiB ;;
    esac
}
choose_size() {
    local reply
    if [[ -z $disk_gib && $mode == setup && $yes == no ]]; then
        echo "ZealOS splits the system VDI roughly equally between C and D."
        while :; do
            read -r -p "System VDI size in GiB (1-$max_gib) [$default_gib]: " reply ||
                die 'Size prompt cancelled. No storage changes made.'
            disk_gib=${reply:-$default_gib}
            if valid_size "$disk_gib"; then break; fi
            echo "Enter a whole number from 1 to $max_gib, or press Enter for $default_gib." >&2
        done
    fi
    disk_gib=${disk_gib:-$default_gib}
    preach "VM resources: $vcpus vCPU(s), $memory fixed RAM."
    if [[ -n $ovmf ]]; then
        echo "System VDI: $disk_gib GiB. Per-VM firmware: $ovmf. No helper disk."
    else
        echo "System VDI: $disk_gib GiB. Read-only UEFI helper: 8 MiB."
    fi
}
usage() {
    cat <<HELP
./$script [--check] [--covenant 2G] [--iso-sr LABEL_OR_UUID | --local-iso] [VM options]
./$script --xva <FILE|release|latest> [VM options]
./$script --launcher-only [--yes]
./$script --firmware-only [--yes]
./$script --resume VM_UUID
./$script --finish VM_UUID
./$script --build [--gospel REF] [--heresy] [--excommunicate]  (workstation checkout)

Default: stage the pinned Xen firmware and use one system disk. If the pool
or loader lacks override support, use the read-only EFI helper disk instead.
--xva latest     Download and verify the newest published automated XVA.
--xva release    Download and boot the fixed 2 GiB ZealOS appliance.
--xva FILE       Verify a local file against the fixed digest or the latest GitHub release.
--import-xva     Legacy alias. In FILE mode only the fixed digest is accepted.
--covenant 2G   New ISO install only. Use 1-$max_gib whole GiB. Default $default_gib.
--disk-gib N    Same disk setting in whole GiB. Explicit size skips the prompt.
--gospel REF    Fresh ISO install only. Select a published ZealOS tag, branch or commit.

VM options
--name NAME          Name of the new VM.
--disk-sr LABEL_OR_UUID   Destination for the system disk.
--commandments N     Allocate 1-8 vCPUs. Default 1.
--tithe 1G           Fixed memory, 1-16 GiB or 1024-16384 MiB. Default 1 GiB.
--efi-helper     Force the stock firmware and 8 MiB helper disk.
--ovmf-override FILENAME  Require this Xen OVMF file in $firmware_dir.
                          Only $tested_ovmf can be downloaded automatically.
--firmware-only  Stage the pinned firmware on this host. No launcher, VM or SR changes.
--launcher-only  Prepare only this host. No VM, SR, or UUID marker is created.
--list-srs   Show pool ISO libraries and disk SRs by name and UUID.
--check      Preview host, storage, release and boot method without staging or provisioning.
--local-iso  Explicitly use/create /var/opt/zealous-iso on this host.
--amen, --yes, -y   Approve provisioning and xe-toolstack-restart if needed.
--resume     Start this tool's fully configured VM on this host after interruption.
--finish     Only at the installer's reboot prompt. Always confirms before halting.

Workstation builds
--heresy           Allow local source changes. All integrity and boot checks still run.
--excommunicate    Remove the staged ISO and raw disk after successful XVA validation.
HELP
}
uuid() { [[ $1 =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; }
confirm() {
    local reply
    [[ $yes == yes ]] && return
    read -r -p "$1 Type YES to proceed: " reply && [[ $reply == YES ]] || die 'Cancelled.'
}
repent() {
    if [[ -n $partial ]]; then rm -f -- "$partial"; fi
    if [[ -n $tmp ]]; then rm -rf -- "$tmp"; fi
}
trap repent EXIT
set_mode() {
    [[ $mode == setup ]] || die 'Choose just one operation. See --help.'
    mode=$1
}
while (( $# )); do
    case $1 in
        -h|--help) usage; exit 0 ;;
        --covenant|--disk-gib)
            [[ -z $disk_gib ]] || die 'Choose only one disk size.'
            disk_gib=${2:?missing size in GiB}
            if [[ $1 == --covenant && $disk_gib =~ ^([1-9][0-9]{0,3})[Gg]([Ii][Bb])?$ ]]; then
                disk_gib=${BASH_REMATCH[1]}
            fi
            valid_size "$disk_gib" || die "Use a whole number from 1 to $max_gib GiB for $1."
            shift ;;
        --commandments)
            [[ -z $vcpus && ${2-} =~ ^[1-8]$ ]] || die 'Specify --commandments once, with 1 to 8 vCPUs.'
            vcpus=$2
            shift ;;
        --tithe)
            [[ -z $memory ]] || die 'Specify --tithe only once.'
            set_memory "${2:?missing RAM size}"
            shift ;;
        --heresy) die 'Host verification is mandatory. Use ./anoint --build --heresy in a workstation checkout.' ;;
        --efi-helper|--ovmf-override)
            [[ $boot == auto ]] || die 'Choose one boot method: --efi-helper or --ovmf-override.'
            if [[ $1 == --efi-helper ]]; then
                boot=helper
            else
                boot=firmware
                ovmf=${2:?missing firmware filename}
                shift
            fi ;;
        --firmware-only) set_mode firmware ;;
        --xva|--import-xva)
            set_mode xva
            if [[ $1 == --xva ]]; then allow_rolling_file=yes; fi
            xva_file=${2:?missing XVA path, release or latest}
            shift ;;
        --launcher-only) set_mode launcher ;;
        --name) name=${2:?missing name}; named=yes; shift ;;
        --iso-sr) iso_sr=${2:?missing ISO SR}; shift ;;
        --disk-sr) disk_sr=${2:?missing disk SR}; shift ;;
        --gospel)
            [[ -z $gospel ]] || die 'Specify --gospel only once.'
            gospel=${2:?missing ZealOS ref}
            shift ;;
        --local-iso) local_iso=yes ;;
        --amen|--yes|-y) yes=yes ;;
        --check) set_mode check ;;
        --list-srs) set_mode list ;;
        --resume|--finish) set_mode "${1#--}"; vm=${2:?missing VM UUID}; shift ;;
        *) die "Unknown option $1. See --help." ;;
    esac
    shift
done
if [[ $mode != setup && $mode != check && -n $gospel ]]; then
    die '--gospel selects an ISO for a fresh installation or preflight.'
fi
if [[ $mode != setup && $mode != check && -n $disk_gib ]]; then
    die '--covenant and --disk-gib apply only to a fresh ISO install or its preflight.'
fi
if [[ $mode != setup && $mode != check && $mode != xva && ( -n $memory || -n $vcpus ) ]]; then
    die '--commandments and --tithe apply only to new VMs or their preflight.'
fi
memory=${memory:-1GiB}
vcpus=${vcpus:-1}
if [[ $mode == xva ]]; then
    [[ -z $iso_sr && $local_iso == no ]] || die 'An XVA import does not use an ISO SR.'
    [[ $named == yes ]] || name='ZealOS Appliance'
    disk_gib=2
fi
if [[ $mode != setup && $mode != check && $mode != xva && $boot != auto ]]; then
    die 'Boot method options apply only to a new VM or its preflight. Resume and finish use the recorded layout.'
fi
if [[ $mode == firmware && ( $named == yes || -n $iso_sr || -n $disk_sr || $local_iso == yes ) ]]; then
    die '--firmware-only accepts only --amen, --yes or -y.'
fi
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
    [[ ! -L $launcher && ! -L $conf && -x $launcher && -f $conf ]] &&
        cmp -s "$root/host/zealos-qemu-wrapper" "$launcher" &&
        [[ $(cat "$conf") == "upstream-compat-qemu-dm-wrapper=$launcher" ]]
}
check_conflicts() {
    if [[ -e $launcher || -e $conf ]]; then
        check_launcher || die 'Existing launcher or configuration differs. No files replaced.'
    fi
    for f in /etc/xenopsd.conf /etc/xenopsd.conf.d/*; do
        [[ -f $f && $f != "$conf" ]] || continue
        if grep -Eq '^[[:space:]]*upstream-compat-qemu-dm-wrapper[[:space:]]*=' "$f"; then
            die "Existing custom launcher in $f. Do not stack launchers."
        fi
    done
}
prepare_dirs() {
    for path in "$state" "$state/vms" "$launcher" "$conf"; do
        [[ ! -L $path ]] || die "Unexpected symlink at $path"
    done
    install -d -m 0755 "$state" "$state/vms"
}
install_launcher() {
    if ! check_launcher; then
        install -m 0755 "$root/host/zealos-qemu-wrapper" "$launcher"
        printf 'upstream-compat-qemu-dm-wrapper=%s\n' "$launcher" > "$tmp/90-zealous.conf"
        install -m 0644 "$tmp/90-zealous.conf" "$conf"
        echo 'Restarting the management toolstack. Wait for this host to report live and enabled.'
        xe-toolstack-restart
        if command -v xapi-wait-init-complete >/dev/null; then
            xapi-wait-init-complete 30 || echo 'Still waiting for XAPI readiness.'
        fi
        for ((i=0; i<90; i++)); do
            if live 2>/dev/null; then break; fi
            sleep 3
        done
        live || die 'Toolstack restarted but host is not ready. Check XAPI before continuing.'
    fi
}
power() { xe vm-param-get uuid="$vm" param-name=power-state; }
fetch() { curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 15 "$@"; }
# Some xe builds return the whole map even when param-key is specified.
# A missing or repeated key is ambiguous, including a duplicate empty value.
map_value() {
    if [[ $2 == *:* ]]; then
        tr ';' '\n' <<< "$2" | awk -v key="$1" '
            $0 ~ "^[[:space:]]*" key "[[:space:]]*:" {
                sub(/^[^:]*:[[:space:]]*/, "")
                sub(/[[:space:]]*$/, "")
                value = $0
                count++
            }
            END { if (count == 1) print value }
        '
    else
        printf '%s\n' "$2"
    fi
}
# Use the stock EFI layout only for a known limitation detected before
# confirmation. A missing prerequisite, query error or file error must stop.
check_support() {
    local policy=${1:-strict} stock="$firmware_dir/OVMF-release.fd" uid links perms filter reason= needle
    [[ -d $firmware_dir && ! -L $firmware_dir ]] || die "Missing or unsafe firmware directory: $firmware_dir"
    IFS=: read -r uid links perms < <(stat -c '%u:%h:%a' "$firmware_dir") || die "Cannot inspect $firmware_dir."
    [[ $uid == 0 && $perms =~ ^[0-7]{3,4}$ ]] && (( (8#$perms & 0022) == 0 )) ||
        die "$firmware_dir must be root-owned and not writable by group or others."
    [[ -f $stock && -r $stock && -s $stock && ! -L $stock ]] || die "Missing or invalid stock firmware: $stock"
    [[ -f $loader && -r $loader && -x $loader ]] || die "Missing or unusable Xen loader: $loader"
    [[ $policy != helper ]] || return 0
    filter=$(xe pool-param-get uuid="$pool" param-name=restrictions param-key=platform_filter) ||
        die 'Cannot check platform_filter for the OVMF override.'
    case $(map_value platform_filter "$filter") in
        true) reason='The pool enforces platform_filter=true.' ;;
        false)
            # 8.3 xenguest embeds both the XenStore key and its default OVMF path.
            for needle in platform/ovmf-override "$stock"; do
                LC_ALL=C grep -aFq "$needle" "$loader" || {
                    [[ $? == 1 ]] || die "Cannot inspect $loader."
                    reason="The installed Xen loader lacks $needle."
                    break
                }
            done ;;
        *) die 'Missing or ambiguous platform_filter restriction.' ;;
    esac
    if [[ -n $reason ]]; then
        [[ $policy == auto ]] || die "OVMF override unavailable. $reason"
        echo "EFI helper fallback: $reason" >&2
        ovmf=
    fi
}
check_firmware() {
    local path="$firmware_dir/$ovmf" hash uid links perms
    [[ $ovmf =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,254}$ ]] ||
        die "Use a simple filename in $firmware_dir for --ovmf-override."
    [[ ! -L $path && -f $path && -r $path && -s $path ]] ||
        die "Expected a readable, nonempty, regular firmware file at $path. Symlinks are not supported."
    IFS=: read -r uid links perms < <(stat -c '%u:%h:%a' "$path") || die "Cannot inspect $path."
    [[ $uid == 0 && $links == 1 && $perms =~ ^[0-7]{3,4}$ ]] && (( (8#$perms & 0022) == 0 )) ||
        die 'Firmware must be root-owned, single-linked and not writable by group or others.'
    hash=$(sha256sum "$path" | cut -d' ' -f1)
    [[ $hash =~ ^[a-f0-9]{64}$ ]] || die "Cannot verify SHA-256 of $path."
    [[ $ovmf != "$tested_ovmf" || $hash == "$tested_ovmf_sha" ]] ||
        die "SHA-256 mismatch for $tested_ovmf. Check the firmware source and staging steps."
    [[ -z $ovmf_sha || $hash == "$ovmf_sha" ]] || die 'The recorded OVMF firmware has changed.'
    ovmf_sha=$hash
}
plan_firmware() {
    if [[ $boot == auto ]]; then ovmf=$tested_ovmf; fi
    if [[ $mode == firmware ]]; then check_support; else check_support "$boot"; fi
    [[ -n $ovmf ]] || return 0
    local path="$firmware_dir/$ovmf" cmd
    if [[ $ovmf == "$tested_ovmf" && ! -e $path && ! -L $path ]]; then
        for cmd in curl tar gzip sha256sum ln; do
            command -v "$cmd" >/dev/null || die "Missing $cmd"
        done
        download_ovmf=yes
        ovmf_sha=$tested_ovmf_sha
        echo "After confirmation, download and verify $firmware_url"
        echo "Archive SHA-256: $firmware_archive_sha"
    else
        check_firmware
    fi
    echo "Per-VM firmware: $path   SHA-256: $ovmf_sha"
    if [[ $ovmf != "$tested_ovmf" ]]; then
        echo 'Warning: Custom firmware. Verify the SHA-256 independently before continuing.' >&2
    fi
    echo 'Verify this is a trusted, SATA-capable Xen OVMF build on every host that can start this VM.'
}
download_firmware() (
    # The private directory is on the destination filesystem. Extract only
    # the pinned member to stdout, then publish without replacing any path.
    local stage
    stage=$(mktemp -d "$firmware_dir/.zealous.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    trap 'exit 1' HUP INT TERM
    fetch --max-time 120 --max-filesize 8388608 "$firmware_url" -o "$stage/bundle" ||
        die 'Firmware download failed. Check connectivity or explicitly use --efi-helper for a new VM.'
    printf '%s  %s\n' "$firmware_archive_sha" "$stage/bundle" | sha256sum -c - ||
        die 'Firmware archive SHA-256 mismatch.'
    tar -xzOf "$stage/bundle" "$tested_ovmf" > "$stage/new" || die 'Firmware extraction failed.'
    printf '%s  %s\n' "$tested_ovmf_sha" "$stage/new" | sha256sum -c - ||
        die "SHA-256 mismatch for $tested_ovmf."
    chmod 0644 "$stage/new"
    ln -T -- "$stage/new" "$firmware_dir/$tested_ovmf" || die 'Cannot publish firmware. No file replaced.'
)
stage_firmware() {
    check_support
    if [[ $download_ovmf == yes ]]; then download_firmware; fi
    check_firmware
    echo "Verified firmware on $host_name: $firmware_dir/$ovmf"
}
check_running_firmware() {
    [[ -n $ovmf ]] || return 0
    local domid
    domid=$(xe vm-param-get uuid="$vm" param-name=dom-id)
    [[ $domid =~ ^[1-9][0-9]*$ && $(/usr/bin/xenstore-read "/local/domain/$domid/vm") == "/vm/$vm" ]] ||
        die 'Cannot verify this running VM on the local host.'
    [[ $(/usr/bin/xenstore-read "/local/domain/$domid/platform/ovmf-override") == "$ovmf" ]] ||
        die 'Cannot verify the firmware override in XenStore. Inspect the VM in XO.'
}
verify_vm() {
    uuid "$vm" && [[ -f $state/vms/$vm && ! -L $state/vms/$vm &&
        ! -s $state/vms/$vm && -f $state/$vm.devices && ! -L $state/$vm.devices ]] ||
        die 'No complete local setup for this VM.'
    local owner helper_vbd system_vbd extra slot=0 id slot0 platform
    read -r owner helper_vbd system_vbd dvd ovmf ovmf_sha extra < "$state/$vm.devices"
    [[ $owner == "$host" ]] && check_launcher || die 'Wrong host or changed launcher.'
    local devices=("$system_vbd" "$dvd")
    if [[ $helper_vbd == - ]]; then
        [[ -n $ovmf && $ovmf_sha =~ ^[a-f0-9]{64}$ && -z $extra ]] || die 'Invalid firmware record.'
        check_support
        check_firmware
        platform=$(xe vm-param-get uuid="$vm" param-name=platform param-key=ovmf-override) ||
            die 'Cannot read the VM firmware override.'
        [[ $(map_value ovmf-override "$platform") == "$ovmf" ]] ||
            die 'VM firmware override differs from the recorded filename.'
        slot0=$(xe vbd-list vm-uuid="$vm" userdevice=0 --minimal) || die 'Cannot check slot 0.'
        [[ -z $slot0 ]] || die 'Unexpected attachment at slot 0. Firmware override requires an unused slot 0.'
        slot=1
    else
        [[ -z $ovmf ]] || die 'Invalid helper disk record.'
        devices=("$helper_vbd" "${devices[@]}")
    fi
    for id in "${devices[@]}"; do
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
    check_running_firmware
    echo "VM running. Open the XO Lite console on $host_name:"
    echo "https://$addr/#/vm/$vm/console"
    if [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) == true ]]; then
        echo 'DVD empty. Verify disk boot with DriveRep; at the ZealOS prompt.'
    else
        echo 'Wait for Install onto hard drive. Press Y, Y for VM, then I for new install.'
        echo 'This repartitions the system disk. Wait through both C and D.'
        echo "At Reboot Now leave it waiting, then run: bash $run_script --finish $vm"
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
        if [[ -n $ovmf ]]; then verify_vm; fi
        if [[ $(power) == running ]]; then
            check_running_firmware
            xe vm-shutdown uuid="$vm" force=true
        fi
        [[ $(power) == halted ]] || die 'VM not halted.'
        if [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) != true ]]; then
            xe vbd-eject uuid="$dvd"
        fi
        [[ $(xe vbd-param-get uuid="$dvd" param-name=empty) == true ]] || die 'Eject failed.'
    fi
    start
    exit 0
fi
if [[ $mode == firmware ]]; then
    echo "Host: $host_name ($host). Firmware only. No VM or launcher changes."
    plan_firmware
    if [[ $download_ovmf == yes ]]; then confirm "Stage $ovmf on $host_name?"; fi
    stage_firmware
    exit 0
fi
[[ $local_iso == no || -z $iso_sr ]] || die 'Choose --local-iso or --iso-sr.'
command -v xe-toolstack-restart >/dev/null || die 'Missing xe-toolstack-restart'
live || die 'Host must be enabled and live.'
[[ -x /usr/lib64/xen/bin/qemu-wrapper && -x /usr/bin/xenstore-read ]] || die 'Missing Xen tools.'
/usr/lib64/xen/bin/qemu-system-i386 -device ich9-ahci,help >/dev/null 2>&1 ||
    die 'QEMU does not expose the expected ICH9 AHCI controller.'
bash -n "$root/host/zealos-qemu-wrapper"
if [[ $mode == launcher ]]; then
    check_conflicts
    if check_launcher; then
        echo "Matching launcher already installed on $host_name. No restart requested."
        exit 0
    fi
    echo "Host: $host_name ($host). No VM will be created or selected."
    echo 'This changes the host QEMU launch path and restarts the toolstack. Finish backups and exports first.'
    confirm 'Install the XVA-ngelical launcher on this host and run xe-toolstack-restart?'
    tmp=$(mktemp -d)
    prepare_dirs
    install_launcher
    echo "Launcher installed on $host_name. No additional VM has been opted in."
    exit 0
fi
plan_firmware
remote_xva() { [[ $xva_file == release || $xva_file == latest ]]; }
commands=(sha256sum)
if [[ $mode != xva ]]; then
    commands+=(curl mountpoint)
elif remote_xva; then
    commands+=(curl)
fi
if [[ -z $ovmf ]]; then commands+=(bunzip2 base64); fi
for cmd in "${commands[@]}"; do
    command -v "$cmd" >/dev/null || die "Missing $cmd"
done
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
# Resolve once before confirmation. Never fall back to an older release if
# the newest published automated build is incomplete or malformed.
resolve_latest_xva() {
    local py selection tag
    local releases='https://api.github.com/repos/closure-labs/xva-ngelical/releases?per_page=100'
    py=$(command -v python3 || command -v python) || die 'Python 2.7 or 3 is required.'
    selection=$(fetch --max-time 60 --max-filesize 8388608 "$releases" | "$py" -c '
from __future__ import print_function
import datetime
import json
import re
import sys

try:
    builds = []
    for release in json.load(sys.stdin):
        if not re.match(r"^xva-auto-[0-9a-f]{64}\Z", release["tag_name"]):
            continue
        if type(release["draft"]) is not bool or type(release["prerelease"]) is not bool:
            sys.exit("Invalid automated XVA publication flags.")
        if release["draft"] or release["prerelease"]:
            continue
        published = datetime.datetime.strptime(release["published_at"], "%Y-%m-%dT%H:%M:%SZ")
        builds.append((published, release))
    if not builds:
        sys.exit("No published automated XVA found in the first 100 releases.")
    builds.sort(key=lambda pair: pair[0], reverse=True)
    if len(builds) > 1 and builds[0][0] == builds[1][0]:
        sys.exit("Ambiguous latest automated XVA publication time.")
    newest = builds[0][1]
    tag = newest["tag_name"]
    assets = [a for a in newest["assets"] if a["name"].lower().endswith(".xva")]
    if len(assets) != 1:
        sys.exit("Expected a single XVA in the newest automated release.")
    asset = assets[0]
    name, size, digest = asset["name"], asset["size"], asset["digest"]
    url = "https://github.com/closure-labs/xva-ngelical/releases/download/" + tag + "/" + name
    if (not re.match(r"^zealos-[0-9]+[.][0-9]+[.][0-9]+-xcp-ng-8[.]3[.]xva\Z", name)
            or asset["browser_download_url"] != url or asset["state"] != "uploaded"
            or type(size) is not int or not 0 < size < 1073741824
            or not re.match(r"^sha256:[0-9a-f]{64}\Z", digest)):
        sys.exit("Unexpected automated XVA filename, URL, state, size or digest.")
    print(tag, url, size, digest[7:])
except (AttributeError, KeyError, TypeError, ValueError):
    sys.exit("Invalid GitHub release metadata.")
') || die 'Cannot resolve the latest automated XVA.'
    read -r tag xva_url xva_size xva_sha <<< "$selection"
    echo "Automated XVA release: $tag"
}
# Resolve a local appliance by content, never its filename. The pinned
# appliance also works offline. Only --xva can opt into a rolling digest.
check_xva() {
    local bytes hash
    [[ -f $1 && ! -L $1 && -r $1 ]] || die 'Expected a readable, regular XVA. No symlinks.'
    bytes=$(stat -c %s -- "$1")
    (( bytes > 0 && bytes < 1073741824 )) || die 'Invalid XVA size.'
    hash=$(sha256sum < "$1" | cut -d' ' -f1)
    if [[ ${2-} == discover && $allow_rolling_file == yes && $hash != "$xva_sha" ]]; then
        preach 'Checking local XVA against the latest published automated release.'
        resolve_latest_xva
    fi
    [[ $bytes == "$xva_size" && $hash == "$xva_sha" ]] || die 'XVA size or SHA-256 mismatch.'
}
stage_xva() {
    if remote_xva; then
        fetch --max-time 900 --max-filesize "$xva_size" "$xva_url" -o "$tmp/appliance.xva" ||
            die 'XVA download failed.'
    else
        cp --no-dereference -- "$xva_file" "$tmp/appliance.xva"
    fi
    # Recheck the private copy against the exact digest shown at confirmation.
    check_xva "$tmp/appliance.xva"
    echo 'Verified XVA size and SHA-256.'
}
import_xva() {
    local before all platform
    before=$(xe vm-list --minimal)
    vm=$(xe vm-import filename="$tmp/appliance.xva" sr-uuid="$disk_sr")
    uuid "$vm" || die 'XVA import did not return one VM UUID. Inspect the import in XO.'
    echo "Imported VM $vm. Record this UUID. Partial builds are never auto-deleted."
    [[ ,$before, != *,"$vm",* && ! -e $state/$vm.devices && ! -L $state/$vm.devices &&
        ! -e $state/vms/$vm && ! -L $state/vms/$vm ]] || die 'Refusing to configure an existing VM UUID.'
    [[ $(xe vm-list uuid="$vm" is-control-domain=false is-a-template=false is-a-snapshot=false power-state=halted --minimal) == "$vm" ]] ||
        die 'The import must be a halted, regular VM.'

    system_vbd=$(xe vbd-list vm-uuid="$vm" userdevice=1 type=Disk mode=RW empty=false --minimal)
    uuid "$system_vbd" || die 'Expected a writable system disk in slot 1.'
    system=$(xe vbd-param-get uuid="$system_vbd" param-name=vdi-uuid)
    uuid "$system" && [[ $(xe vdi-list uuid="$system" sr-uuid="$disk_sr" virtual-size=2147483648 read-only=false --minimal) == "$system" &&
        $(xe vbd-list vdi-uuid="$system" --minimal) == "$system_vbd" ]] ||
        die 'Expected a dedicated 2 GiB system VDI on the requested SR.'
    echo "System VDI $system"
    all=$(xe vbd-list vm-uuid="$vm" --minimal)
    if [[ $all == "$system_vbd" ]]; then
        xe vbd-create vm-uuid="$vm" device=2 type=CD mode=RO bootable=true >/dev/null
        all=$(xe vbd-list vm-uuid="$vm" --minimal)
    fi
    dvd=$(xe vbd-list vm-uuid="$vm" userdevice=2 type=CD mode=RO empty=true --minimal)
    uuid "$dvd" && [[ $all == "$system_vbd,$dvd" || $all == "$dvd,$system_vbd" ]] ||
        die 'Expected only the system disk and an empty read-only DVD in slot 2.'

    # The appliance contains a firmware override. The stock helper
    # layout must never retain that setting, including on a filtered pool.
    if [[ -z $ovmf ]]; then
        platform=$(xe vm-param-get uuid="$vm" param-name=platform)
        if [[ $platform == *ovmf-override* ]]; then
            xe vm-param-remove uuid="$vm" param-name=platform param-key=ovmf-override
            platform=$(xe vm-param-get uuid="$vm" param-name=platform)
            [[ $platform != *ovmf-override* ]] || die 'Could not clear the imported firmware override.'
        fi
    fi
    xe vm-param-set uuid="$vm" name-label="$name"
}
echo "Host: $host_name ($host)   New VM: $name"
echo "Disk SR: $(xe sr-param-get uuid="$disk_sr" param-name=name-label) ($disk_sr)"
if [[ $mode == xva ]]; then
    if [[ $xva_file == latest ]]; then resolve_latest_xva; fi
    [[ $xva_size =~ ^[1-9][0-9]*$ && $xva_sha =~ ^[0-9a-f]{64}$ ]] || die 'No pinned XVA release in this build.'
    if remote_xva; then
        echo "XVA: $xva_url"
    else
        check_xva "$xva_file" discover
        echo "XVA: $xva_file"
    fi
    echo "Installed appliance: $xva_size bytes, SHA-256: $xva_sha"
else
    py=$(command -v python3 || command -v python) || die 'Python 2.7 or 3 is required.'
    template=$(xe template-list name-label='Other install media' --minimal)
    uuid "$template" || die 'Expected one Other install media template.'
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
    if [[ -n $gospel ]]; then
        asset=$("$py" "$root/efi/gospel.py" "$gospel" | "$py" "$root/efi/release.py") ||
            die 'No verified ISO for --gospel.'
    else
        asset=$(fetch "$api" | "$py" "$root/efi/release.py")
    fi
    read -r url digest size <<< "$asset"
    file=${url##*/}
    target=$iso_dir/$file
    verify() {
        [[ -f $1 && ! -L $1 && $(stat -c %s "$1") == "$size" ]] &&
            [[ $(sha256sum "$1" | cut -d' ' -f1) == "$digest" ]]
    }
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
    echo "Keep the script for the finish step: $run_script"
fi
echo 'Installs a host launcher and restarts the management toolstack on first setup.'
echo 'Use a maintenance window. Existing backups or other management tasks may be interrupted.'
check_conflicts
exists=$(xe vm-list name-label="$name" --minimal)
[[ -z $exists ]] || die "VM name already exists ($exists). Choose --name or use --resume."
choose_size
if [[ $mode == check ]]; then
    echo 'Check only. Write access, available space and actual boot are not tested.'
    exit 0
fi
if [[ $mode == xva ]]; then
    confirm "Import the installed appliance as a new VM, prepare this host and start it?"
elif [[ -n $ovmf ]]; then
    confirm "Create a new VM with one VDI, firmware $ovmf and the AHCI launcher?"
else
    confirm 'Create a new VM with two VDIs and install the launcher?'
fi
tmp=$(mktemp -d)
if [[ $mode == xva ]]; then stage_xva; fi
if [[ -n $ovmf ]]; then
    stage_firmware
else
    base64 -d "$root/efi/helper.img.bz2.b64" | bunzip2 > "$tmp/helper.img"
    echo "$helper_sha  $tmp/helper.img" | sha256sum -c -
fi
if [[ $mode == xva ]]; then
    prepare_dirs
    import_xva
else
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
    prepare_dirs
    vm=$(xe vm-install template="$template" new-name-label="$name" sr-uuid="$disk_sr")
    uuid "$vm" || die 'VM creation returned an invalid UUID.'
    echo "Created VM $vm. Record this UUID. Partial builds are never auto-deleted."
    existing_vbds=$(xe vbd-list vm-uuid="$vm" --minimal)
    [[ -z $existing_vbds ]] || die 'Template already has disks. Inspect before proceeding.'
fi
boot_layout='UEFI helper 0'
if [[ -n $ovmf ]]; then
    xe vm-param-set uuid="$vm" platform:ovmf-override="$ovmf"
    boot_layout="firmware $ovmf, slot 0 unused"
fi
xe vm-param-set uuid="$vm" affinity="$host" HVM-boot-params:firmware=uefi HVM-boot-params:order=cd \
    platform:vga=std platform:videoram=16 platform:secureboot=false \
    name-description="ZealOS lab. Start only on $host_name. Keep $boot_layout, system 1 and DVD 2."
xe vm-param-set uuid="$vm" platform:device-model=qemu-upstream-compat
# XAPI requires startup vCPUs <= maximum at every step, even on a halted VM.
previous_max=$(xe vm-param-get uuid="$vm" param-name=VCPUs-max)
[[ $previous_max =~ ^[1-9][0-9]{0,4}$ ]] || die 'Could not read the new VM vCPU limit.'
if (( vcpus > previous_max )); then xe vm-param-set uuid="$vm" VCPUs-max="$vcpus"; fi
xe vm-param-set uuid="$vm" VCPUs-at-startup="$vcpus"
if (( vcpus < previous_max )); then xe vm-param-set uuid="$vm" VCPUs-max="$vcpus"; fi
xe vm-memory-limits-set uuid="$vm" static-min="$memory" static-max="$memory" dynamic-min="$memory" dynamic-max="$memory"
disk() {
    xe vdi-create name-label="$name $1" sr-uuid="$disk_sr" type=user virtual-size="$2"
}
attach() {
    uuid "$1" || die 'Invalid VDI UUID.'
    xe vbd-create vm-uuid="$vm" vdi-uuid="$1" device="$2" type="$3" mode="$4" bootable=true
}
helper_vbd=-
if [[ -z $ovmf ]]; then
    helper=$(disk 'UEFI SATA helper' 8MiB)
    uuid "$helper" || die 'Helper VDI creation failed.'
    echo "Helper VDI $helper"
    xe vdi-import uuid="$helper" filename="$tmp/helper.img" format=raw
    helper_vbd=$(attach "$helper" 0 Disk RO)
    uuid "$helper_vbd" || die 'Helper attachment failure.'
fi
if [[ $mode != xva ]]; then
    system=$(disk system "${disk_gib}GiB")
    echo "System VDI $system"
    system_vbd=$(attach "$system" 1 Disk RW)
    dvd=$(attach "$cdid" 2 CD RO)
fi
uuid "$system_vbd" && uuid "$dvd" || die 'Attachment failure.'
# Preserve the four-field record for existing helper installations.
echo "$host $helper_vbd $system_vbd $dvd${ovmf:+ $ovmf $ovmf_sha}" > "$state/$vm.devices"
install -m 0644 /dev/null "$state/vms/$vm"
echo "If disconnected after setup, reconnect to this host and run: bash $run_script --resume $vm"
install_launcher
verify_vm
start

#!/bin/bash
# Offline CLI checks. Only execute a disposable copy, with mock host paths,
# Xen calls, GitHub responses, mounts and toolstack restart.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
export LAB
LAB=$(mktemp -d /tmp/zealous-test.XXXXXXXX)
trap 'rm -rf -- "$LAB"' EXIT
cd "$LAB"
mkdir -p bin etc/xenopsd.conf.d usr/{local/sbin,lib64/xen/bin,libexec/xen/bin,bin,share/edk2} run/sr-mount tmp var/opt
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
cat > iso.json <<JSON
{"tag_name":"latest","name":"Pre-Built ISOs [aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa]","draft":false,"prerelease":false,"assets":[
{"name":"ZealOS-PublicDomain-BIOS-fixture.iso"},
{"name":"$ISO","browser_download_url":"https://github.com/Zeal-Operating-System/ZealOS/releases/download/latest/$ISO","size":$(wc -c < asset),"digest":"sha256:$digest"}]}
JSON
{ printf '['; sed 's/latest/previous/g' iso.json; printf ']'; } > iso-history.json

# Emulate the packaged XCP-ng loader's two embedded strings. Keep stock
# firmware separate from the freshly extracted, pinned test image.
loader=usr/libexec/xen/bin/xenguest
edk=$LAB/usr/share/edk2
stock=$edk/OVMF-release.fd
printf 'Stock firmware\n' > "$stock"
printf '\177ELF\0%s\0platform/ovmf-override\0' "$stock" > "$loader"
chmod 0755 "$loader" "$edk"
pinned=zealous-xen-20261117-3.fc45.fd
target=$edk/$pinned
export FIRMWARE_URL=https://github.com/closure-labs/xva-ngelical/releases/download/firmware-20261117-3.fc45/zealous-xen-20261117-3.fc45.tar.gz
repo_api=https://api.github.com/repos/closure-labs/xva-ngelical/releases
downloads=https://github.com/closure-labs/xva-ngelical/releases/download
export XVA_API="$repo_api?per_page=100"
auto_tag=xva-auto-$(printf '%064d' 42)
past_tag=xva-auto-$(printf '%064d' 41)
legacy_tag=zealos-2.03.123-xva1
export AUTO_URL=$downloads/$auto_tag/zealos-2.03.125-xcp-ng-8.3.xva
export PAST_URL=$downloads/$past_tag/zealos-2.03.124-xcp-ng-8.3.xva
export LEGACY_URL=$downloads/$legacy_tag/zealos-2.03.123-xcp-ng-8.3.xva
export PAST_API=$repo_api/tags/$past_tag LEGACY_API=$repo_api/tags/$legacy_tag
printf 'Verified fixture\n' > "$pinned"
truncate -s 4194304 "$pinned"
tar -czf bundle -C "$LAB" "$pinned"
image_sha=$(sha256sum "$pinned" | cut -d' ' -f1)
bundle_sha=$(sha256sum bundle | cut -d' ' -f1)

cat > bin/curl <<'MOCK'
#!/bin/bash
set -eu
echo "curl $*" >> "$LAB/log"
dest=-
src=
while (( $# )); do
    case $1 in
        -o|--output) shift; dest=$1 ;;
        https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint) src=project/stream ;;
        https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest) src=iso.json ;;
        'https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases?per_page=100&page=1') src=iso-history.json ;;
        https://github.com/Zeal-Operating-System/ZealOS/releases/download/latest/"$ISO") src=asset ;;
        "$XVA_API")
            [[ ${XVA_ERROR:-} != api ]] || exit 22
            src=releases.json ;;
        "$PAST_API")
            [[ ${XVA_ERROR:-} != api ]] || exit 22
            src=past.json ;;
        "$LEGACY_API") src=legacy.json ;;
        "$PAST_URL"|"$LEGACY_URL") src=past.xva ;;
        "$AUTO_URL")
            case ${XVA_ERROR:-} in
                offline) exit 22 ;;
                corrupt) src=corrupt.xva ;;
                short) src=short.xva ;;
                *) src=appliance.xva ;;
            esac ;;
        "$FIRMWARE_URL")
            case ${DOWNLOAD:-ok} in
                offline) exit 22 ;;
                changed) src=changed-bundle ;;
                *) src=bundle ;;
            esac ;;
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
    vm-list)
        label=$(arg name-label "$@")
        if [[ -n $uuid ]]; then
            [[ $uuid == "$VM_ID" && $* == *'power-state=halted'* ]] || exit 1
            if [[ ${XVA_ERROR:-} != running ]]; then echo "$VM_ID"; fi
        elif [[ -n $label ]]; then
            [[ $label != "${LOOKUP_ERROR:-}" ]] || exit 1
            if grep -Fxq -- "$label" <<< "${TAKEN_NAMES:-}"; then
                echo "$VM_ID"
            elif [[ $label == "${CLAIM_NAME:-}" && $(grep -Fxc "xe $*" "$LAB/log") -gt 1 ]]; then
                echo "$VM_ID"  # Another caller took this name after the initial check.
            fi
        elif [[ ${XVA_ERROR:-} == existing ]]; then
            echo "$HOST_ID,$VM_ID,$EXTRA_SR"
        fi ;;
    task-list) ;;
    template-list) echo 00000000-0000-4000-8000-000000000012 ;;
    vdi-list)
        library=$(arg sr-uuid "$@")
        if [[ $library == "$DISK_SR" ]]; then
            [[ $uuid == "$OS_VDI" && $(arg virtual-size "$@") == 2147483648 && $(arg read-only "$@") == false ]] || exit 1
            if [[ ${XVA_ERROR:-} != size ]]; then echo "$OS_VDI"; fi
            exit 0
        elif [[ $library == "$ISO_SR" ]]; then folder=$MOUNT
        elif [[ $library == "$EXTRA_SR" ]]; then folder="$LAB/var/opt/zealous-iso"
        else exit 1
        fi
        if [[ -f $folder/$ISO && $* == *"location=$ISO"* ]]; then echo "$ISO_VDI"; fi ;;
    vm-import)
        path=$(arg filename "$@")
        [[ $path == "$TMPDIR/"*/appliance.xva && ! -L $path && $(arg sr-uuid "$@") == "$DISK_SR" ]] || exit 1
        cmp "$LAB/${EXPECT_XVA:-appliance.xva}" "$path" || exit 1
        echo halted > "$LAB/power"
        : > "$LAB/imported"
        echo zealous-xen-20261117-3.fc45.fd > "$LAB/override"
        echo 00000000-0000-4000-8000-000000000021 > "$LAB/slot1"
        if [[ ${XVA_ERROR:-} != nodvd ]]; then
            echo 00000000-0000-4000-8000-000000000022 > "$LAB/slot2"
            : > "$LAB/empty"
        fi
        if [[ ${XVA_ERROR:-} == multiple ]]; then echo "$VM_ID,$HOST_ID"; else echo "$VM_ID"; fi ;;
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
    vm-param-remove)
        [[ $uuid == "$VM_ID" && $param == platform && $(arg param-key "$@") == ovmf-override ]] || exit 1
        if [[ ${XVA_ERROR:-} != retained ]]; then : > "$LAB/override"; fi ;;
    vm-param-get)
        case $param in
            power-state) cat "$LAB/power" ;;
            dom-id) echo 23 ;;
            VCPUs-max) echo "${INITIAL_VCPUS:-1}" ;;
            name-label) echo ZealOS ;;
            platform)
                if [[ -z $(arg param-key "$@") ]]; then
                    echo 'vga: std'
                    if [[ -s $LAB/override ]]; then echo "ovmf-override: $(cat "$LAB/override")"; fi
                    exit 0
                fi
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
        if [[ -e $LAB/imported && $slot == 2 ]]; then
            [[ $* != *vdi-uuid=* && $* != *empty=* && $* == *type=CD* && $* == *mode=RO* ]] || exit 1
            : > "$LAB/empty"
        fi
        printf '00000000-0000-4000-8000-00000000002%s\n' "$slot" | tee "$LAB/slot$slot" ;;
    vbd-list)
        slot=$(arg userdevice "$@")
        if [[ -e $LAB/imported ]]; then
            if [[ $(arg vdi-uuid "$@") == "$OS_VDI" ]]; then
                cat "$LAB/slot1"
                if [[ ${XVA_ERROR:-} == shared ]]; then echo "$EXTRA_SR"; fi
                exit 0
            fi
            [[ $(arg vm-uuid "$@") == "$VM_ID" ]] || exit 1
            case $(arg type "$@") in
                Disk)
                    [[ $slot == 1 && $* == *mode=RW* && $* == *empty=false* ]] || exit 1
                    if [[ ${XVA_ERROR:-} == readonly ]]; then exit 0; fi ;;
                CD)
                    [[ $slot == 2 && $* == *mode=RO* && $* == *empty=true* ]] || exit 1
                    if [[ ${XVA_ERROR:-} == media ]]; then exit 0; fi ;;
            esac
            if [[ -z $slot ]]; then
                if [[ ${XVA_ERROR:-} == extra ]]; then echo "$EXTRA_SR,$(cat "$LAB/slot1"),$(cat "$LAB/slot2")"
                elif [[ -e $LAB/slot2 ]]; then echo "$(cat "$LAB/slot2"),$(cat "$LAB/slot1")"
                else cat "$LAB/slot1"
                fi
                exit 0
            fi
        fi
        if [[ $slot == 0 && ${FAIL_SLOT0:-} == yes ]]; then exit 1; fi
        if [[ -f $LAB/slot$slot ]]; then cat "$LAB/slot$slot"; fi ;;
    vm-start) [[ $uuid == "$VM_ID" ]] || exit 1; echo running > "$LAB/power" ;;
    vm-shutdown) [[ $uuid == "$VM_ID" ]] || exit 1; echo halted > "$LAB/power" ;;
    vbd-param-get)
        if [[ $param == vdi-uuid && $uuid == "$(cat "$LAB/slot1")" ]]; then echo "$OS_VDI"
        elif [[ -f $LAB/empty ]]; then echo true
        else echo false
        fi ;;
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
if [[ $1 == -c && $2 == '%u:%h:%a' && $3 == "$LAB/usr/share/edk2" ]]; then
    exec /usr/bin/stat -c "${FW_DIR_UID:-0}:%h:%a" "$3"
fi
if [[ $1 == -c && $2 == '%u:%h:%a' && $3 == "$LAB/usr/share/edk2/"* ]]; then
    exec /usr/bin/stat -c "${FW_UID:-0}:%h:%a" "$3"
fi
exec /usr/bin/stat "$@"
MOCK
cat > bin/ln <<'MOCK'
#!/bin/bash
if [[ ${RACE:-} == yes && ${!#} == "$LAB/usr/share/edk2/"* ]]; then
    printf 'appeared during download' > "${!#}"
fi
exec /usr/bin/ln "$@"
MOCK
cat > bin/tar <<'MOCK'
#!/bin/bash
echo "tar $*" >> "$LAB/log"
exec /usr/bin/tar "$@"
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
    if [[ -v ANSWER ]]; then
        bash "$LAB/project/setup.sh" "$@" <<< "$ANSWER" > "$LAB/output" 2>&1
    else
        bash "$LAB/project/setup.sh" "$@" </dev/null > "$LAB/output" 2>&1
    fi
}
no_changes() {
    if grep -Eq '^xe (vm-install|vm-import|vm-start|.*-create|.*-set|sr-scan|vdi-import)|^xe-toolstack-restart' log; then
        fail 'unexpected host or VM write'
    fi
    [[ ! -e $MOUNT/$ISO && ! -e etc/zealous ]] || fail 'unexpected storage or launcher changes'
    if compgen -G "$edk/.zealous.*" >/dev/null; then fail 'left firmware staging files'; fi
    [[ $(cat "$stock") == 'Stock firmware' ]] || fail 'changed stock firmware'
}
no_download() {
    if grep -Fq "$FIRMWARE_URL" log; then fail 'unexpected firmware download'; fi
}
no_staging() {
    no_download
    no_changes
    [[ ! -e $target && ! -L $target ]] || fail 'unexpected firmware staging'
}
staged() {
    [[ ! -L $target && $(stat -c '%a:%h' "$target") == 644:1 ]] || fail 'wrong firmware publication mode'
    cmp "$pinned" "$target" || fail 'wrong staged image'
    if compgen -G "$edk/.zealous.*" >/dev/null; then fail 'temporary firmware files remain'; fi
}

mkdir project
cp -R "$root/host" "$root/efi" project/
sed -e "s|/etc/|$LAB/etc/|g" -e "s|/usr/local/|$LAB/usr/local/|g" \
    -e "s|/usr/lib64/xen/|$LAB/usr/lib64/xen/|g" \
    -e "s|/usr/libexec/xen/|$LAB/usr/libexec/xen/|g" \
    -e "s|/usr/bin/xenstore-read|$LAB/usr/bin/xenstore-read|g" \
    -e "s|/usr/share/edk2|$LAB/usr/share/edk2|g" \
    -e "s|/run/sr-mount/|$LAB/run/sr-mount/|g" \
    -e "s|/var/opt/|$LAB/var/opt/|g" \
    -e 's/\$EUID/0/g' "$root/${1:-setup.sh}" > project/setup.sh

# Supply different bytes for latest and historical appliances. Only the API
# fixtures supply the expected file sizes and digests, just as on the host.
printf 'good test bytes\n' > appliance.xva
printf 'past test bytes\n' > past.xva
printf 'evil test bytes\n' > corrupt.xva
printf 'short\n' > short.xva
xva_size=$(stat -c %s appliance.xva)
xva_sha=$(sha256sum appliance.xva | cut -d' ' -f1)
past_sha=$(sha256sum past.xva | cut -d' ' -f1)
cp appliance.xva 'Local copy.xva'
ln -s appliance.xva symlink.xva
mkdir bad bad-tag
python3 - <<'PY'
import hashlib, json, os
from pathlib import Path

def save(path, rows):
    with open(path, "w") as out:
        json.dump(rows, out)

def release(url, day, filename):
    tag, name = url.split("/")[-2:]
    contents = Path(filename).read_bytes()
    asset = dict(name=name, browser_download_url=url, size=len(contents),
                 digest="sha256:" + hashlib.sha256(contents).hexdigest(), state="uploaded")
    return dict(draft=False, prerelease=False, published_at=day + "T00:00:00Z",
                tag_name=tag, assets=[asset, {"name": "NOTICES.txt"}])

url = os.environ["AUTO_URL"]
tag, name = url.split("/")[-2:]
build = release(url, "2026-01-02", "appliance.xva")
old = release(os.environ["PAST_URL"], "2026-01-01", "past.xva")
legacy = release(os.environ["LEGACY_URL"], "2025-12-31", "past.xva")
old_tag = old["tag_name"]
asset = build["assets"][0]
later = dict(build, published_at="2026-01-03T00:00:00Z")
skip = [dict(legacy, published_at=later["published_at"]),
        dict(later, tag_name="agent-v0.1.0"), dict(later, tag_name="firmware-test"),
        dict(later, tag_name=tag[:-1]), dict(later, tag_name=tag + "\n"),
        dict(later, tag_name="xva-auto-" + "F" * 64),
        dict(later, draft=True), dict(later, prerelease=True)]
save("valid.json", [old, build] + skip)
save("past.json", old)
save("legacy.json", legacy)
save("bad-tag/wrong", build)
save("bad-tag/list", [old])
save("bad-tag/draft", dict(old, draft=True))
save("bad-tag/prerelease", dict(old, prerelease=True))
save("bad-tag/flags", dict(old, prerelease="false"))
save("bad-tag/asset-url", dict(old, assets=[asset]))
save("bad-tag/digest", dict(old, assets=[dict(old["assets"][0], digest=None)]))
save("bad-tag/size", dict(old, assets=[dict(old["assets"][0], size=True)]))
save("bad-tag/multiple", dict(old, assets=old["assets"] * 2))
save("bad/no-build", skip)
save("bad/tie", [build, dict(old, published_at=build["published_at"])])
save("bad/date", [old, dict(build, published_at=None)])
save("bad/flags", [old, dict(build, draft="false")])
save("bad/no-xva", [old, dict(build, assets=[])])
save("bad/multiple", [old, dict(build, assets=[asset, {"name":"other.XVA"}])])
for i, change in enumerate([
    dict(name="other.xva", browser_download_url=url.replace(name, "other.xva")),
    dict(browser_download_url=url.replace(tag, old_tag)),
    dict(browser_download_url=url.replace("github.com", "example.com")),
    dict(browser_download_url=url + "?redirect"), dict(state="starter"),
    dict(digest=None), dict(digest="sha256:" + "x"*64),
    dict(size=0), dict(size=2**30), dict(size=True), dict(size="16"), dict(size=16.0),
]):
    save("bad/asset%d" % i, [old, dict(build, assets=[dict(asset, **change)])])
PY
printf '{' > bad/json
cp valid.json releases.json

# Only an unversioned interpreter is on this PATH. Even a working python
# executable must not be used as a fallback for a missing python3.
mkdir no-python3
ln -s /usr/bin/{awk,base64,basename,bash,bunzip2,cat,chmod,cmp,cut,dirname,flock,grep,gzip,ln,mkdir,readlink,rm,sha256sum,tr} no-python3/
ln -s "$(command -v python3)" no-python3/python
without_python3() {
    if PATH="$LAB/bin:$LAB/no-python3" simulate --check "$@"; then fail 'accepted plain python'; fi
    grep -Eiq 'python ?3' output || fail 'missing python3 requirement'
    if grep -q '^curl' log; then fail 'contacted GitHub without python3'; fi
    no_staging
}
without_python3
without_python3 --iso
ln -s /usr/bin/false no-python3/python3
without_python3  # An unusable python3 must also stop before any network requests.

# Validate size input before any storage changes, including malicious arithmetic.
for bad in 0 -2 2041 1000000000000000000 2.5 02 4GiB '1+1' '1;exit'; do
    if simulate --yes --disk-gib "$bad"; then fail "invalid size accepted: $bad"; fi
    no_changes
done
if simulate --disk-gib 3 --finish "$VM_ID"; then fail 'size on finish'; fi
for bad in 0G 02G 2M 2GB 1.5G 2041GiB '1+1' 'x[1]'; do
    if simulate --amen --covenant "$bad"; then fail "invalid --covenant: $bad"; fi
    no_changes
done
for bad in 0 9 02 2.5 '1+1' 'x[1]' '1;exit'; do
    if simulate --amen --commandments "$bad"; then fail "invalid --commandments: $bad"; fi
    no_changes
done
for bad in 0G 17G 01G 512MiB 16385M 1024K 1Gi 2.5G '1+1G' 'x[1]M'; do
    if simulate -y --tithe "$bad"; then fail "invalid --tithe: $bad"; fi
    no_changes
done
if simulate --check --disk-gib 2 --covenant 2G; then fail 'duplicate disk size'; fi
if simulate --check --tithe 1G --tithe 2G; then fail 'duplicate RAM'; fi
if simulate --check --commandments 1 --commandments 2; then fail 'duplicate CPUs'; fi
if simulate --resume "$VM_ID" --tithe 2G; then fail 'RAM change on resume'; fi
if simulate --launcher-only --commandments 2 --amen; then fail 'CPU change on launcher'; fi
if simulate --heresy --xva latest --amen; then fail 'disabled verification on dom0'; fi
grep -Fq 'verification is mandatory' output || fail 'missing mandatory verification explanation'
if simulate --check --launcher-only; then fail 'conflicting modes'; fi
if simulate --check --check; then fail 'duplicate preflight'; fi
if simulate --check --iso --gospel "$past_tag"; then fail 'accepted an XVA tag for ISO'; fi
if simulate --check --gospel "$past_tag" --covenant 4G; then fail 'accepted XVA disk resize'; fi
if simulate --check --xva latest --iso; then fail 'combined XVA and ISO'; fi
if simulate --check --gospel "${past_tag}0"; then fail 'accepted malformed XVA tag'; fi
if grep -q '^curl' log; then fail 'interpreted malformed XVA tag as an upstream ISO'; fi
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
if simulate --efi-helper --ovmf-override "$fw" --yes; then fail 'contradictory boot choices'; fi
if simulate --ovmf-override "$fw" --efi-helper --yes; then fail 'contradictory boot choices reversed'; fi
if simulate --efi-helper --firmware-only --yes; then fail 'helper on firmware-only'; fi
if simulate --launcher-only --firmware-only --yes; then fail 'combined host modes'; fi
if simulate --firmware-only --local-iso --yes; then fail 'storage option on firmware-only'; fi
if simulate --firmware-only --name Guest --yes; then fail 'VM option on firmware-only'; fi
no_staging
simulate --check --ovmf-override "$fw" || fail 'firmware preflight'
grep -Fq "$fw_sha" output && grep -Fq 'No helper disk' output || fail 'missing firmware details'
grep -Fq 'Warning: Custom firmware' output || fail 'missing custom firmware warning'
no_changes
# Verify that the documented filename enforces the exact documented digest.
pin=2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da
cp "$firmware" "$target"
if simulate --check --ovmf-override "$pinned"; then fail 'accepted a mismatched firmware digest'; fi
grep -Fq "SHA-256 mismatch for $pinned" output || fail 'missing firmware digest error'
no_changes
if simulate --yes; then fail 'default accepted conflicting firmware'; fi
cmp "$firmware" "$target" || fail 'conflicting file changed'
no_download
no_changes
simulate --check --efi-helper || fail 'explicit helper still checked the firmware image'
grep -Fq 'Read-only UEFI helper' output || fail 'explicit helper ignored'
no_download
no_changes
rm "$target"
ln -s nowhere "$target"
if simulate --yes; then fail 'default accepted a dangling symlink'; fi
[[ -L $target ]] || fail 'dangling symlink replaced'
no_download
rm "$target"
no_changes

# Pin the disposable copy to real, locally generated tar and firmware data.
sed -i -E -e "s/^tested_ovmf_sha=$pin$/tested_ovmf_sha=$image_sha/" \
    -e "s/^firmware_archive_sha=[0-9a-f]{64}$/firmware_archive_sha=$bundle_sha/" project/setup.sh
grep -Fxq "tested_ovmf_sha=$image_sha" project/setup.sh || fail 'image fixture pin'
grep -Fxq "firmware_archive_sha=$bundle_sha" project/setup.sh || fail 'archive fixture pin'
simulate --check --ovmf-override "$pinned" || fail 'pinned firmware preflight'
if grep -Fq 'Warning: Custom firmware' output; then fail 'misidentified pinned firmware'; fi
no_staging
simulate --iso --check --gospel latest || fail 'latest ISO preflight'
grep -Fq 'ZealOS release latest at aaaaaaaaaa' output || fail 'missing gospel revision'
no_staging
simulate --gospel previous --check || fail 'upstream tag should select an ISO'
grep -Fq 'ZealOS release previous at aaaaaaaaaa' output || fail 'wrong ISO release'
grep -Fq '/releases/download/previous/' output || fail 'missing historical ISO URL'
if grep -qF "$XVA_API" log; then fail 'upstream pin consulted XVA metadata'; fi
no_staging
if simulate --gospel previous --xva latest --amen; then fail 'accepted an ISO pin on XVA'; fi
if simulate --gospel bad?ref --check; then fail 'invalid ref'; fi
if simulate --gospel latest --gospel main --check; then fail 'duplicate --gospel'; fi
no_staging
simulate --check || fail 'automatic firmware preflight'
grep -Fq "$pinned" output && grep -Fq 'No helper disk' output || fail 'firmware not the default'
no_staging
if ANSWER=NO simulate --firmware-only; then fail 'unconfirmed firmware-only'; fi
no_staging
for setting in '' unknown failure 'other_platform_filter: false' 'platform_filter: false; platform_filter: true'; do
    if FILTER=$setting simulate --yes; then fail 'guessed support after an ambiguous pool query'; fi
    no_staging
done
if FILTER=true simulate --firmware-only --yes; then fail 'staged on a filtered pool'; fi
no_staging
for missing in "$loader" "$stock"; do
    mv "$missing" absent
    if simulate --yes; then fail 'missing common UEFI prerequisite'; fi
    mv absent "$missing"
    no_staging
done
cp "$loader" full-loader
for only in "$stock" 'platform/ovmf-override'; do
    printf '%s\n' "$only" > "$loader"
    simulate --check || fail 'unsupported loader preflight'
    grep -Fq 'EFI helper fallback' output || fail 'missing loader fallback explanation'
    no_staging
    if simulate --ovmf-override "$fw" --yes; then fail 'ignored unsupported explicit override'; fi
    no_staging
done
cp full-loader "$loader"
if FW_DIR_UID=1234 simulate --yes; then fail 'untrusted directory owner'; fi
no_staging
chmod 0775 "$edk"
if simulate --yes; then fail 'writable firmware directory'; fi
chmod 0755 "$edk"
no_staging

# Fail closed on network errors, a changed archive containing the right
# image, and a matching archive digest with a wrong firmware digest.
tar -czf changed-bundle "$pinned" asset
for reason in offline changed; do
    if DOWNLOAD=$reason simulate --yes; then fail "ignored $reason firmware"; fi
    grep -Fq "$FIRMWARE_URL" log || fail 'missing firmware request'
    if grep -q '^tar ' log; then fail 'opened an unverified archive'; fi
    no_changes
    [[ ! -e $target ]] || fail 'published a failed download'
done
sed -i.bak "s/^tested_ovmf_sha=$image_sha$/tested_ovmf_sha=$pin/" project/setup.sh
if simulate --yes; then fail 'ignored inner image mismatch'; fi
grep -q '^tar ' log || fail 'did not reach inner image check'
[[ ! -e $target ]] || fail 'published an invalid image'
mv project/setup.sh.bak project/setup.sh
no_changes
if RACE=yes simulate --yes; then fail 'overwrote a concurrent file'; fi
[[ $(cat "$target") == 'appeared during download' ]] || fail 'lost a concurrent file'
rm "$target"
no_changes

# Preparing an additional host should have no launcher, ISO or VM side effects.
ANSWER=YES simulate --firmware-only || fail 'isolated firmware staging'
grep -Fq "$FIRMWARE_URL" log || fail 'wrong release URL'
if grep -Eq 'Zeal-Operating-System|^xe (sr-|pbd-|template-|vm-|vdi-|vbd-)' log; then fail 'firmware-only queried unrelated resources'; fi
[[ ! -e usr/local/sbin/zealous-qemu-wrapper && ! -e etc/xenopsd.conf.d/90-zealous.conf ]] || fail 'firmware-only installed launcher'
no_changes
staged
inode=$(stat -c %i "$target")
simulate --firmware-only --amen || fail 'repeated firmware-only'
no_changes
no_download
[[ $(stat -c %i "$target") == "$inode" ]] || fail 'replaced matching firmware'
rm "$target"
simulate --check --disk-gib 2040 || fail 'VHD upper bound'
grep -Fq 'System VDI: 2040 GiB' output || fail 'wrong preflight size'
no_changes
simulate --check --covenant 2040GiB --tithe 16G --commandments 8 || fail 'VM resource preflight'
grep -Fq 'System VDI: 2040 GiB' output && grep -Fq '8 vCPU(s), 16GiB' output || fail 'missing resource preview'
no_changes
if ANSWER=$'\nNO' simulate --iso; then fail 'cancel after default'; fi
grep -Fq 'System VDI: 2 GiB' output || fail 'empty input did not accept default'
no_staging
if ANSWER=$'0\nabc\n1\nNO' simulate --iso; then fail 'cancel after retry'; fi
grep -Fq 'System VDI: 1 GiB' output || fail 'size retry'
no_staging
if ANSWER=NO simulate --launcher-only; then fail 'unconfirmed launcher'; fi
no_changes
simulate --list-srs || fail 'listing SRs'
grep -Fq 'Lab disks' output && grep -Fq 'Training ISOs' output || fail 'missing SR choices'
no_changes
DEFAULT_DISK='<not in database>' simulate --check || fail 'unset default disk SR'
grep -Fq "Lab disks ($DISK_SR)" output || fail 'attached shared disk SR fallback'
no_changes
simulate --check --iso || fail 'ISO preflight'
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
if ALSO=",$EXTRA_SR" simulate --iso --yes; then fail 'ambiguous ISO selection'; fi
grep -Fq 'Multiple attached' output || fail 'missing ambiguous SR error'
no_changes
if simulate --yes --iso-sr "$TOOLS_SR"; then fail 'accepted guest tools SR'; fi
no_changes
if MOUNT_OPTS=ro simulate --iso --efi-helper --yes; then fail 'read-only ISO storage'; fi
grep -Fq 'Cannot write' output || fail 'missing read-only SR error'
no_changes
printf 'ZealOS ISO fake bytes\n' > asset
if simulate --iso --efi-helper --yes; then fail 'corrupted ISO'; fi
grep -Fq 'mismatch' output || fail 'missing digest error'
no_changes
printf 'ZealOS ISO test bytes\n' > asset
printf 'other content' > "$MOUNT/$ISO"
if simulate --iso --yes; then fail 'accepted existing ISO with a different checksum'; fi
[[ $(cat "$MOUNT/$ISO") == 'other content' ]] || fail 'existing ISO overwritten'
rm "$MOUNT/$ISO"
no_changes
FILTER='other: false; platform_filter: true' ALSO=",$EXTRA_SR" \
    simulate --yes --iso-sr "$ISO_SR" --disk-sr "$DISK_SR" || fail 'filtered pool fallback'
grep -Fq 'EFI helper fallback' output || fail 'silent pool fallback'
no_download
grep -Eq 'xe vdi-create .*system .*virtual-size=2GiB$' log || fail 'noninteractive default'
grep -Fxq "xe vm-param-set uuid=$VM_ID VCPUs-at-startup=1" log || fail 'default CPU count'
grep -Fxq "xe vm-memory-limits-set uuid=$VM_ID static-min=1GiB static-max=1GiB dynamic-min=1GiB dynamic-max=1GiB" log ||
    fail 'default RAM'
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
    fail 'unexpected change to fallback helper setup'
grep -Fq "vdi-uuid=$OS_VDI device=1 type=Disk mode=RW" log || fail 'system mapping'
grep -Fq "vdi-uuid=$ISO_VDI device=2 type=CD mode=RO" log || fail 'DVD mapping'
grep -Fq 'platform:device-model=qemu-upstream-compat' log || fail 'wrong device model'

# A resume must avoid reprovisioning, and finishing requires a fresh confirmation.
simulate --resume "$VM_ID" || fail 'resuming a running VM'
if grep -Eq '(^curl|^xe (vm-install|vm-start|.*-create)|^xe-toolstack-restart)' log; then fail 'resume duplicated work'; fi
if simulate --yes --finish "$VM_ID"; then fail 'finish accepted --yes alone'; fi
if simulate --amen --finish "$VM_ID"; then fail 'finish accepted --amen alone'; fi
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
ANSWER=$'invalid\n8\nYES' MOUNT_OPTS=ro simulate --efi-helper --local-iso --name 'Another guest' || fail 'local ISO creation'
no_download
[[ ! -s override && -s slot0 ]] || fail 'forced helper changed firmware'
cmp asset var/opt/zealous-iso/"$ISO" || fail 'missing local ISO'
cmp asset "$MOUNT/$ISO" || fail 'shared ISO changed'
grep -Fq "xe sr-scan uuid=$EXTRA_SR" log || fail 'local ISO rescan'
if grep -q '^xe-toolstack-restart' log; then fail 'restarted for identical installed launcher'; fi
grep -Eq 'xe vdi-create .*system .*virtual-size=8GiB$' log || fail 'interactive size override'
grep -Eq 'xe vdi-create .*helper .*virtual-size=8MiB$' log || fail 'helper resized'
rm slot0 slot1 slot2
printf 'older loader\n' > "$loader"
ANSWER=YES simulate --disk-gib 12 || fail 'older loader fallback'
grep -Fq 'EFI helper fallback' output || fail 'silent loader fallback'
no_download
[[ ! -s override && -s slot0 && ! -e $target ]] || fail 'loader fallback layout'
cp full-loader "$loader"
grep -Eq 'xe vdi-create .*system .*virtual-size=12GiB$' log || fail 'wrong CLI size'
grep -Fq "bash $LAB/project/setup.sh --finish $VM_ID" output || fail 'finish missing full path'

# Fresh provisioning stages firmware by default. An existing VM never
# switches to the helper or silently downloads a missing image on resume.
rm slot0 slot1 slot2
TAKEN_NAMES=$'ZealOS\nZealOS 3' ANSWER=$'\n\nYES' simulate --iso || fail 'ISO name, size and approval prompts'
grep -Fq 'new-name-label=ZealOS 2 ' log || fail 'ISO missed first free name'
grep -Eq 'xe vdi-create .*system .*virtual-size=2GiB$' log || fail 'name prompt consumed ISO size'
staged
grep -Fq "$FIRMWARE_URL" log || fail 'missing automatic firmware download'
[[ ! -e slot0 && -s slot1 && -s slot2 && $(cat override) == "$pinned" ]] || fail 'wrong default layout'
[[ $(grep -c '^xe vdi-create ' log) == 1 && $(grep -c '^xe vbd-create ' log) == 2 ]] || fail 'default created extra disks'
grep -Fq "xe vm-start uuid=$VM_ID on=$HOST_ID" log || fail 'default VM start'
record="etc/zealous/$VM_ID.devices"
[[ $(cat "$record") == "$HOST_ID - $(cat slot1) $(cat slot2) $pinned $image_sha" ]] || fail 'default firmware record'
echo halted > power
mv "$target" saved-image
if simulate --resume "$VM_ID"; then fail 'resumed with missing pinned firmware'; fi
no_download
[[ ! -e $target && $(cat power) == halted ]] || fail 'resume replaced missing firmware'
mv saved-image "$target"
if FILTER=true simulate --resume "$VM_ID"; then fail 'resume changed boot method'; fi
[[ ! -e slot0 && $(cat power) == halted ]] || fail 'resume touched attachments or power'
simulate --resume "$VM_ID" || fail 'default resume'
no_download
ANSWER=YES simulate --finish "$VM_ID" || fail 'default finish'
[[ $(cat power) == running && -f empty && ! -e slot0 ]] || fail 'default disk boot'
no_download
rm slot1 slot2 empty
INITIAL_VCPUS=4 simulate --amen --covenant 6G --tithe 2GiB --commandments 2 || fail 'custom resources on ISO install'
grep -Eq 'xe vdi-create .*system .*virtual-size=6GiB$' log || fail 'wrong --covenant disk size'
grep -Fxq "xe vm-memory-limits-set uuid=$VM_ID static-min=2GiB static-max=2GiB dynamic-min=2GiB dynamic-max=2GiB" log ||
    fail 'custom RAM'
[[ $(grep ' VCPUs-' log | cut -d' ' -f4) == $'VCPUs-at-startup=2\nVCPUs-max=2' ]] || fail 'reduced CPU count in unsafe order'
no_download
staged
rm slot1 slot2 "$target"
simulate --iso --yes --ovmf-override "$pinned" || fail 'explicit pinned download'
staged
grep -Fq "$FIRMWARE_URL" log || fail 'missing explicit firmware download'

# A custom image retains the launcher and slot 1/2 mapping, without a helper.
rm slot1 slot2
FILTER='other: true; platform_filter: false; remaining: false' FULL_PLATFORM=yes \
    simulate --iso --ovmf-override "$fw" --yes || fail 'firmware provisioning'
no_download
[[ ! -e slot0 && -s slot1 && -s slot2 && $(cat override) == "$fw" ]] || fail 'wrong firmware layout'
[[ $(grep -c '^xe vdi-create ' log) == 1 && $(grep -c '^xe vbd-create ' log) == 2 ]] || fail 'unexpected disk count'
if grep -Eq '^xe vdi-import |^xe-toolstack-restart|^xe vbd-create .* device=0 ' log; then fail 'unexpected helper or restart'; fi
grep -Fq "vdi-uuid=$OS_VDI device=1 type=Disk mode=RW" log || fail 'missing firmware-mode disk'
grep -Fq "vdi-uuid=$ISO_VDI device=2 type=CD mode=RO" log || fail 'missing firmware-mode DVD'
[[ $(cat "$record") == "$HOST_ID - $(cat slot1) $(cat slot2) $fw $fw_sha" ]] || fail 'firmware record mismatch'
[[ $(cat power) == running ]] || fail 'firmware VM did not start'
blocked_finish() {
    if ANSWER=YES simulate --finish "$VM_ID" "$@"; then fail 'unsafe finish with firmware or devices changed'; fi
    [[ $(cat power) == running && ! -e empty ]] || fail 'changed VM power or tray'
    if grep -Eq '^xe (vm-shutdown|vbd-eject|vm-start)' log; then fail 'unexpected power or storage action'; fi
}
blocked_finish --ovmf-override "$fw"
blocked_finish --efi-helper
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

# Importing an XVA bypasses the ISO library and installer template.
marker="etc/zealous/vms/$VM_ID"
reset_import() {
    rm -f slot0 slot1 slot2 empty imported override "$record" "$marker"
}
no_iso() {
    if grep -Eq 'Zeal-Operating-System|type=iso|^xe (template-|vm-install|sr-scan|sr-create)' log; then
        fail 'XVA import touched ISO or template workflow'
    fi
    [[ -z $(find "$TMPDIR" -name appliance.xva -print -quit) ]] || fail 'unremoved XVA copy'
}
no_import() {
    if grep -Eq '^xe (vm-import|vm-start|.*-set|.*-create)|^xe-toolstack-restart' log; then fail 'unverified import'; fi
    [[ ! -e $record && ! -e $marker ]] || fail 'created XVA records before import'
    no_iso
    no_download
}
reject_xva() {
    if simulate --import-xva "$@"; then fail "accepted invalid XVA request: $*"; fi
    no_import
}
preview_xva() {
    local endpoint=$1 tag=$2 hash=$3
    shift 3
    simulate "$@" || fail "XVA preview failed: $*"
    no_import
    [[ $(grep -Fc "$endpoint" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'preview downloaded files or queried the wrong release'
    grep -Fq "$tag" output && grep -Fq "$hash" output || fail 'wrong preview release or digest'
}
reset_import
rm "$target"
preview_xva "$XVA_API" "$auto_tag" "$xva_sha" --check
preview_xva "$XVA_API" "$auto_tag" "$xva_sha" --check --xva latest --amen
preview_xva "$XVA_API" "$auto_tag" "$xva_sha" --gospel latest --check
preview_xva "$XVA_API" "$auto_tag" "$xva_sha" --xva latest --gospel latest --check
preview_xva "$PAST_API" "$past_tag" "$past_sha" --gospel "$past_tag" --check
preview_xva "$LEGACY_API" "$legacy_tag" "$past_sha" --check --gospel "$legacy_tag"
if ANSWER=NO simulate; then fail 'ignored cancellation of the default import'; fi
no_import
grep -Fq "$auto_tag" output && grep -Fq "$xva_sha" output || fail 'missing default release before confirmation'
if grep -Fq '/releases/download/' log; then fail 'downloaded cancelled default appliance'; fi
for path in short.xva corrupt.xva missing.xva symlink.xva; do reject_xva "$path" --yes; done
reject_xva latest --iso --yes
reject_xva latest --local-iso --yes
reject_xva latest --iso-sr "$ISO_SR" --yes
reject_xva latest --disk-gib 2 --yes
reject_xva latest --covenant 2G --amen
reject_xva latest --launcher-only --yes
# The first free number may fall between existing names. A rehearsal must
# leave the pool untouched and work without a terminal.
taken=$'ZealOS Appliance\nZealOS Appliance 2\nZealOS Appliance 4'
TAKEN_NAMES="$taken" preview_xva "$XVA_API" "$auto_tag" "$xva_sha" --check
grep -q 'New VM: ZealOS Appliance 3$' output || fail 'wrong preview name'
TAKEN_NAMES="$taken" reject_xva latest  # EOF during name selection
TAKEN_NAMES="$taken" ANSWER=$'Replacement\nYES' reject_xva latest --name 'ZealOS Appliance'
TAKEN_NAMES="$taken" reject_xva latest --name 'ZealOS Appliance 2' --yes
TAKEN_NAMES="$taken" LOOKUP_ERROR='ZealOS Appliance 3' reject_xva latest --amen
# A local file named 'release' must not silently revive the former keyword.
cp appliance.xva release
if simulate --xva release --amen; then fail 'accepted removed --xva release mode'; fi
no_import
reject_xva release --yes

# Bare invocation downloads just the newest automated XVA and the host firmware.
ANSWER=YES simulate || fail 'default appliance import'
no_iso
staged
[[ $(grep -Fc "$XVA_API" log) == 1 && $(grep -Fc "$AUTO_URL" log) == 1 && $(grep -Fc "$FIRMWARE_URL" log) == 1 ]] ||
    fail 'missing or repeated XVA or firmware request'
grep -Fq "xe vm-param-set uuid=$VM_ID name-label=ZealOS Appliance" log || fail 'default appliance name'
grep -Fq "xe vm-start uuid=$VM_ID on=$HOST_ID" log || fail 'appliance did not start on chosen host'
grep -Fq 'DVD empty' output && grep -Fq "https://192.0.2.1/#/vm/$VM_ID/console" output || fail 'missing disk boot instructions'
[[ $(cat "$record") == "$HOST_ID - $(cat slot1) $(cat slot2) $pinned $image_sha" ]] || fail 'wrong XVA device record'
if grep -Eq '^xe (vdi-create|vbd-create|vdi-import)' log; then fail 'duplicated imported devices'; fi
echo halted > power
simulate --resume "$VM_ID" || fail 'appliance resume'
[[ $(cat power) == running ]] || fail 'resume left appliance halted'
if grep -Eq '^curl|^xe vm-import' log; then fail 'resume repeated import'; fi
reset_import

# Reuse the same invocation for a free suggestion, a custom label after two
# invalid attempts, and unattended provisioning. Never rename an existing VM.
named_import() {
    local expected=$1
    shift
    TAKEN_NAMES="$taken" simulate "$@" || fail "name selection for $expected"
    grep -Fxq "xe vm-param-set uuid=$VM_ID name-label=$expected" log || fail "did not apply $expected"
    [[ $(grep -c '^xe vm-import ' log) == 1 ]] || fail 'expected exactly one import'
    reset_import
}
ANSWER=$'\nYES' named_import 'ZealOS Appliance 3'
CLAIM_NAME='ZealOS Appliance 3' ANSWER=$'\n\nYES' named_import 'ZealOS Appliance 5'
ANSWER=$'ZealOS Appliance 2\n   \nMy ZealOS VM\nYES' named_import 'My ZealOS VM'
named_import 'ZealOS Appliance 3' --amen
TAKEN_NAMES="$taken" CLAIM_NAME='ZealOS Appliance 3' reject_xva latest --amen

for why in multiple existing running readonly size shared extra media; do
    if XVA_ERROR=$why simulate --import-xva appliance.xva --yes; then fail "unsafe import: $why"; fi
    grep -q '^xe vm-import' log || fail 'did not reach import validation'
    if grep -Eq '^xe (vm-start|vm-param-|vbd-create|vdi-create)' log; then fail "modified unexpected import: $why"; fi
    [[ ! -e $record && ! -e $marker ]] || fail 'incomplete import adopted'
    no_iso
    reset_import
done
XVA_ERROR=nodvd simulate --xva 'Local copy.xva' --name 'From archive' --disk-sr "$DISK_SR" -y ||
    fail 'local import with missing DVD'
no_iso
[[ $(grep -Fc "$XVA_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'local import must check metadata only'
grep -Fq 'name-label=From archive' log || fail 'appliance name not applied'
[[ $(grep -c '^xe vbd-create ' log) == 1 && -e empty && -e slot2 ]] || fail 'failed to add an empty DVD'
reset_import
if XVA_ERROR=retained simulate --import-xva appliance.xva --efi-helper --yes; then fail 'retained stale firmware override'; fi
if grep -q '^xe vm-start' log; then fail 'started with stale override'; fi
reset_import
for choice in auto forced; do
    if [[ $choice == auto ]]; then
        FILTER=true simulate --import-xva appliance.xva --yes || fail 'XVA fallback'
        grep -Fq 'EFI helper fallback' output || fail 'silent XVA fallback'
    else
        simulate --import-xva appliance.xva --efi-helper --yes || fail 'XVA forced helper'
    fi
    no_iso
    no_download
    [[ ! -s override && -s slot0 && -e empty && $(cat power) == running ]] || fail 'wrong XVA helper layout'
    [[ $(cat "$record") == "$HOST_ID $(cat slot0) $(cat slot1) $(cat slot2)" ]] || fail 'wrong XVA helper record'
    grep -Fq "xe vdi-import uuid=$BOOT_VDI" log || fail 'missing XVA helper import'
    reset_import
done
cmp appliance.xva 'Local copy.xva' || fail 'local XVA modified'

# An exact XVA tag must come from its own endpoint. Never substitute the
# latest release, consult the ISO repository or trust a mismatched asset.
for bad in xva-auto-123 "${past_tag}0" "${past_tag}/extra" "${past_tag}?" 'zealos-2.3-xva1' 'agent-v0.1.0' '../release'; do
    reject_xva latest --gospel "$bad" --amen
    if grep -q '^curl' log; then fail "queried invalid XVA tag: $bad"; fi
done
cp past.json valid-past.json
for invalid in bad-tag/*; do
    cp "$invalid" past.json
    if simulate --gospel "$past_tag" --amen; then fail "accepted malformed tag metadata: $invalid"; fi
    no_import
    [[ $(grep -Fc "$PAST_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'fallback or download after bad release'
done
cp valid-past.json past.json
if XVA_ERROR=api simulate --gospel "$past_tag" --amen; then fail 'missing release fallback'; fi
no_import
[[ $(grep -Fc "$PAST_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'retried another release'
reject_xva appliance.xva --gospel "$past_tag" --amen
grep -Fq "$PAST_API" log || fail 'local pin bypassed release query'
reject_xva past.xva --amen
grep -Fq "$XVA_API" log || fail 'local file bypassed latest lookup'
EXPECT_XVA=past.xva simulate --gospel "$past_tag" --amen || fail 'historical XVA import'
no_iso
[[ $(grep -Fc "$PAST_API" log) == 1 && $(grep -Fc "$PAST_URL" log) == 1 && $(grep -c '^curl' log) == 2 ]] ||
    fail 'historical XVA request mismatch'
grep -q '^xe vm-import ' log && [[ $(cat power) == running ]] || fail 'past appliance did not boot'
reset_import
EXPECT_XVA=past.xva simulate --xva past.xva --gospel "$legacy_tag" --amen || fail 'local historical XVA import'
no_iso
[[ $(grep -Fc "$LEGACY_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'local historical import fetched another release'
grep -q '^xe vm-import ' log && [[ $(cat power) == running ]] || fail 'local past appliance did not boot'
reset_import

# No download or fallback after a bad release-list response.
for invalid in bad/*; do
    cp "$invalid" releases.json
    reject_xva latest --yes
    grep -Fq "$XVA_API" log || fail 'missing automated release lookup'
    if grep -Fq '/releases/download/' log; then fail "download after invalid metadata: $invalid"; fi
done
cp valid.json releases.json
cp appliance.xva zealos.xva
simulate --import-xva zealos.xva --amen || fail 'legacy alias should verify against latest'
[[ $(grep -Fc "$XVA_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'legacy alias did not verify metadata'
grep -q '^xe vm-import ' log || fail 'legacy alias did not import'
reset_import
for file in short.xva corrupt.xva symlink.xva missing.xva; do
    if simulate --xva "$file" --amen; then fail "accepted unverified --xva file: $file"; fi
    no_import
done
if XVA_ERROR=api simulate --xva zealos.xva --amen; then fail 'accepted file without GitHub digest'; fi
no_import
simulate --xva zealos.xva --amen --tithe 1536M --commandments 4 || fail 'verified renamed rolling XVA'
no_iso
[[ $(grep -Fc "$XVA_API" log) == 1 && $(grep -c '^curl' log) == 1 ]] || fail 'local rolling import downloaded a file or re-resolved digest'
grep -Fxq "xe vm-memory-limits-set uuid=$VM_ID static-min=1536MiB static-max=1536MiB dynamic-min=1536MiB dynamic-max=1536MiB" log ||
    fail 'custom XVA RAM'
[[ $(grep ' VCPUs-' log | cut -d' ' -f4) == $'VCPUs-max=4\nVCPUs-at-startup=4' ]] || fail 'increased CPU count in unsafe order'
grep -q '^xe vm-import ' log && [[ $(cat power) == running ]] || fail 'verified local rolling XVA did not boot'
reset_import
XVA_ERROR=api reject_xva latest --yes
ANSWER=NO reject_xva latest
grep -Fq "$auto_tag" output && grep -Fq "$xva_sha" output || fail 'missing pre-confirmation release and digest'
if grep -Fq '/releases/download/' log; then fail 'cancelled automated XVA download'; fi
for why in short corrupt offline; do
    XVA_ERROR=$why reject_xva latest --yes
    grep -Fq "$AUTO_URL" log || fail 'missing automated XVA request'
done
ANSWER=YES simulate --xva latest --disk-sr 'Lab disks' || fail 'automated XVA import'
no_iso
[[ $(grep -Fc "$XVA_API" log) == 1 && $(grep -Fc "$AUTO_URL" log) == 1 ]] || fail 'unexpected XVA requests'
grep -Fq -- "--max-filesize $xva_size $AUTO_URL" log || fail 'incorrect automated download size'
grep -q '^xe vm-import ' log && [[ $(cat power) == running ]] || fail 'automated XVA did not boot'

if [[ ${1:-} == anoint ]]; then
    # Recompute just the stream checksum after redirecting all dom0 paths to
    # the mock host. quickstart.sh separately verifies the unmodified download.
    reset_import
    python3 - <<'PY'
from hashlib import sha256
from pathlib import Path
import re
header, mark, rest = Path('project/setup.sh').read_bytes().partition(b'\n#!/bin/bash\n')
assert mark
body = mark[1:] + rest
digest = sha256(body).hexdigest().encode()
header, count = re.subn(b'[a-f0-9]{64}  anoint', digest + b'  anoint', header)
assert count == 1
Path('project/stream').write_bytes(header + b'\n' + body)
PY
    # Run the exact quick start with a controlling terminal. User answers
    # must reach the child, never the shell consuming the download.
    stream='curl -fsSL https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint | bash'
    terminal() {
        : > log
        SHELL=/bin/bash timeout 25 script -qec "$stream${1:-}" /dev/null >output 2>&1
    }
    if TAKEN_NAMES="$taken" terminal <<< $'\nNO'; then fail 'stream ignored cancellation'; fi
    no_import
    if compgen -G "$TMPDIR/xva-ngelical.*" >/dev/null; then fail 'leaked cancelled script'; fi
    TAKEN_NAMES="$taken" terminal <<< $'\nYES' || fail 'piped quick start'
    grep -Fq '[ZealOS Appliance 3]' output || fail 'missing numbered name in terminal'
    grep -Fxq "xe vm-param-set uuid=$VM_ID name-label=ZealOS Appliance 3" log || fail 'lost terminal response'
    saved=("$TMPDIR"/xva-ngelical.*/anoint)
    [[ ${#saved[@]} == 1 && -f $saved && $(stat -c %a "$saved") == 700 &&
        $(stat -c %a "$(dirname "$saved")") == 700 ]] || fail 'private recovery script'
    grep -Fq "bash $saved --resume $VM_ID" output || fail 'unusable resume path'
    bash "$saved" --resume "$VM_ID" >output 2>&1 || fail 'saved recovery script'
    reset_import
    TAKEN_NAMES="$taken" terminal ' -s -- --xva "Local copy.xva"' <<< $'My guest\nYES' ||
        fail 'relative local XVA from pipeline'
    grep -Fxq "xe vm-param-set uuid=$VM_ID name-label=My guest" log || fail 'custom name lost'
    reset_import
    TAKEN_NAMES=ZealOS terminal ' -s -- --iso' <<< $'\n\nYES' || fail 'piped ISO setup'
    grep -Fq 'new-name-label=ZealOS 2 ' log || fail 'lost ISO name prompt'
    finish=$(awk '/^bash .* --finish / {print $2}' output)
    [[ $finish == "$TMPDIR"/xva-ngelical.*/anoint && -f $finish ]] || fail 'missing saved finish command'
    bash "$finish" --finish "$VM_ID" <<< YES >output 2>&1 || fail 'saved finish script'
    [[ -f empty && $(cat power) == running ]] || fail 'saved finish did not start from disk'
fi
echo 'Setup tests passed'

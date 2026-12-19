#!/bin/bash
# Verify documented commands without touching a real host or making a network request.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
box=$(mktemp -d)
trap 'rm -rf -- "$box"' EXIT
mapfile -t cmds < <(grep -h '^d=$(mktemp ' README.md INSTALL.md DESIGN.md FIRMWARE.md)
args=("" " --iso" " --launcher-only" " --firmware-only")
[[ ${#cmds[@]} == ${#args[@]} ]]
for index in "${!args[@]}"; do
    [[ ${cmds[index]} == "${cmds[0]}${args[index]}" ]]
done
for entry in anoint setup.sh; do
    help=$(bash "$entry" --help)
    for option in '--xva latest' '--iso' '--gospel TAG' '--iso --gospel REF' '--amen' '--finish VM_UUID'; do
        grep -Fq -- "$option" <<< "$help"
    done
    [[ $help != *'--xva release'* ]]
done
# Emulate the published response, the temp directory and bash handoff.
curl() {
    [[ $* =~ https://raw[.]githubusercontent[.]com/closure-labs/xva-ngelical/[0-9a-f]{40}/anoint ]] || return 1
    [[ ${!#} == anoint ]] || return 1
    cp "$repo/anoint" anoint
    if [[ $tamper == yes ]]; then echo damaged >> anoint; fi
}
mktemp() { command mktemp -d "$box/run.XXXXXXXX"; }
# Exercise the exact ./anoint invocation, with a harmless replacement only
# after the original executable has been downloaded and verified.
chmod() {
    [[ $PWD == "$box"/run.* && $* == '+x anoint' ]] || return 1
    cmp "$repo/anoint" anoint || return 1
    cat > anoint <<'HANDOFF'
#!/bin/bash
set -eu
[[ "$0${*:+ $*}" == "$expected" ]]
read -r answer
[[ $answer == interactive ]]
touch "$box/called"
HANDOFF
    command chmod "$@"
}
export box expected
for index in "${!args[@]}"; do
    expected="./anoint${args[index]}"
    # Only execute the fixed command grammar below, never arbitrary README text.
    hash=$(sha256sum anoint | cut -d' ' -f1)
    ref=$(grep -oE '/[0-9a-f]{40}/anoint' <<< "${cmds[index]}" | cut -d/ -f2)
    [[ $ref =~ ^[0-9a-f]{40}$ ]]
    command_line="d=\$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd \"\$d\" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/$ref/anoint -o anoint && echo '$hash  anoint' | sha256sum -c - && chmod +x anoint && $expected"
    [[ ${cmds[index]} == "$command_line" ]]
    (tamper=no; eval "$command_line" <<< interactive)
    [[ -f $box/called ]]
    rm "$box/called"
    if (tamper=yes; eval "$command_line" <<< interactive) 2>/dev/null >/dev/null; then exit 1; fi
    [[ ! -f $box/called ]]
done
tool_hash=$(sha256sum tools/fetch-xen-ovmf.sh | cut -d' ' -f1)
grep -Fq "/$ref/tools/fetch-xen-ovmf.sh -o fetch-xen-ovmf.sh && echo '$tool_hash  fetch-xen-ovmf.sh' | sha256sum -c - && bash fetch-xen-ovmf.sh" FIRMWARE.md
echo 'Quick start tests passed'

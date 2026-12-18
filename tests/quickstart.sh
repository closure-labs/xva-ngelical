#!/bin/bash
# Verify documented commands without touching a real host or making a network request.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=$PWD
box=$(mktemp -d)
trap 'rm -rf -- "$box"' EXIT
mapfile -t cmds < <(grep -h '^d=$(mktemp ' README.md FIRMWARE.md)
[[ ${#cmds[@]} == 3 && ${cmds[1]} == "${cmds[0]} --launcher-only" ]]
[[ ${cmds[2]} == "${cmds[0]} --ovmf-override zealous-xen-20261117-3.fc45.fd" ]]
# Emulate the published response, the temp directory and bash handoff.
curl() {
    [[ $* =~ https://raw.githubusercontent.com/closure-labs/zealous/[0-9a-f]{40}/zealous.sh ]] || return 1
    [[ ${!#} == zealous.sh ]] || return 1
    cp "$repo/zealous.sh" zealous.sh
    if [[ $tamper == yes ]]; then echo damaged >> zealous.sh; fi
}
mktemp() { command mktemp -d "$box/run.XXXXXXXX"; }
bash() {
    [[ $* == "$expected" ]] || return 1
    read -r answer
    [[ $answer == interactive ]] || return 1
    touch "$box/called"
}
for index in 0 1 2; do
    expected=zealous.sh
    if (( index == 1 )); then expected+=' --launcher-only'; fi
    if (( index == 2 )); then expected+=' --ovmf-override zealous-xen-20261117-3.fc45.fd'; fi
    # Only execute the fixed command grammar below, never arbitrary README text.
    hash=$(sha256sum zealous.sh | cut -d' ' -f1)
    ref=$(grep -oE '/[0-9a-f]{40}/zealous.sh' <<< "${cmds[index]}" | cut -d/ -f2)
    [[ $ref =~ ^[0-9a-f]{40}$ ]]
    command_line="d=\$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd \"\$d\" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/$ref/zealous.sh -o zealous.sh && echo '$hash  zealous.sh' | sha256sum -c - && bash $expected"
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

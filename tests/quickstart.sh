#!/bin/bash
# Validate the published command grammar and Bash handoff without network or Xen.
set -euo pipefail
cd "$(dirname "$0")/.."
box=$(mktemp -d)
trap 'rm -rf -- "$box"' EXIT
export TMPDIR="$box"
url=https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint
mapfile -t cmds < <(grep -h '^curl .*[/]anoint | bash' README.md INSTALL.md DESIGN.md FIRMWARE.md)
args=("" " --iso" " --launcher-only" " --firmware-only")
[[ ${#cmds[@]} == ${#args[@]} ]]
for index in "${!args[@]}"; do
    [[ ${cmds[index]} == "curl -fsSL $url | bash${args[index]:+ -s --}${args[index]}" ]]
done

for entry in anoint setup.sh; do
    help=$(bash "$entry" --help)
    for option in '--xva latest' '--iso' '--gospel TAG' '--iso --gospel REF' '--amen' '--finish VM_UUID' '--name NAME' 'Python 3'; do
        grep -Fq -- "$option" <<< "$help"
    done
    [[ $help != *'--xva release'* ]]
done

# Only execute fixed commands, never arbitrary README contents. The integration
# tests in setup.sh cover terminal input and provisioning on the mock host.
curl() {
    [[ $* == "-fsSL $url" ]] || return 1
    cat anoint
}
expected=$(bash anoint --help)
[[ $(curl -fsSL "$url" | bash -s -- --help) == "$expected" ]]
for arg in --iso --launcher-only --firmware-only; do
    [[ $(curl -fsSL "$url" | bash -s -- "$arg" --help) == "$expected" ]]
done
if curl -fsSL "$url" | bash -s -- --unknown 2>/dev/null; then exit 1; fi
for corruption in truncated appended; do
    if [[ $corruption == truncated ]]; then
        head -c 4096 anoint
    else
        cat anoint
        echo 'echo damaged'
    fi | if bash -s -- --help >"$box/output" 2>&1; then exit 1; fi
    grep -Fq 'Incomplete or damaged download' "$box/output"
    if grep -q 'Quick start' "$box/output"; then exit 1; fi
    rm "$box/output"
done
[[ -z $(ls -A "$box") ]] || { echo 'Leaked temporary files' >&2; exit 1; }

# The manual workstation command remains pinned independently.
tool_hash=$(sha256sum tools/fetch-xen-ovmf.sh | cut -d' ' -f1)
grep -E '/[0-9a-f]{40}/tools/fetch-xen-ovmf.sh ' FIRMWARE.md |
    grep -Fq "/tools/fetch-xen-ovmf.sh -o fetch-xen-ovmf.sh && echo '$tool_hash  fetch-xen-ovmf.sh' | sha256sum -c - && bash fetch-xen-ovmf.sh"
echo 'Quick start tests passed'

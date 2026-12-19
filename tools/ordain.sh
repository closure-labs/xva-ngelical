#!/bin/bash
# Local build entry point. No pool access, no automatic publishing.
set -euo pipefail
cd "$(dirname "$0")/.."
preach() { printf '%s\n' "$*" >&2; }
fail() { preach "anoint: $*"; exit 1; }
gospel= dirty=no clean=false
while (( $# )); do
    case $1 in
        --gospel)
            [[ -z $gospel && -n ${2-} ]] || fail 'Use --gospel REF once.'
            gospel=$2
            shift ;;
        --heresy) dirty=yes ;;
        --excommunicate) clean=true ;;
        -h|--help)
            echo 'Ascension | Build and test a ZealOS appliance on a Linux workstation'
            echo './anoint --build [--gospel REF] [--heresy] [--excommunicate]'
            echo 'The latest official ISO is the default. Use --gospel for a published ref.'
            echo '--heresy permits local edits. All verification still runs.'
            echo '--excommunicate removes the staged ISO and raw disk after validation.'
            exit 0 ;;
        *) fail "Unexpected build option $1. See ./anoint --help." ;;
    esac
    shift
done
[[ ! -f /etc/xensource-inventory ]] || fail 'Run Packer on a workstation outside dom0.'
if [[ $dirty == yes ]]; then
    [[ -z ${GITHUB_ACTIONS:-} ]] || fail '--heresy is for local builds only.'
    preach 'Heresy permitted. ISO, disk and boot verification remain enabled.'
elif [[ -e .git ]]; then
    changes=$(git status --porcelain --untracked-files=normal)
    [[ -z $changes ]] || fail 'Working tree changed. Commit your work or opt in with --heresy.'
fi
[[ ! -e xva-ngelical-build && ! -L xva-ngelical-build ]] ||
    fail 'Move the previous xva-ngelical-build directory aside before building.'
export CHECKPOINT_DISABLE=1
unset ZEALOUS_RELEASE_JSON XVA_NGELICAL_RELEASE_JSON
if [[ -n $gospel ]]; then
    pin=$(mktemp)
    trap 'rm -f -- "$pin"' EXIT
    python3 efi/gospel.py "$gospel" > "$pin"
    export XVA_NGELICAL_RELEASE_JSON="$pin"
fi
preach "Ascension | Validating the Packer temple for ZealOS (${gospel:-latest})"
packer validate -var "excommunicate=$clean" temple.pkr.hcl
preach 'Transfiguration | Installing ZealOS, packaging the XVA and testing disk boot'
packer build -var "excommunicate=$clean" temple.pkr.hcl
(cd xva-ngelical-build/dist && sha256sum -c SHA256SUMS)
preach 'Amen. Your verified appliance is in xva-ngelical-build/dist/'

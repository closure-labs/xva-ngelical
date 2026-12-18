#!/usr/bin/env bash
# Run on an x86-64 Linux development machine, never in dom0.
set -euo pipefail
cd "$(dirname "$0")"
out=${1:-dist}
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
gcc -Os -std=gnu11 -Wall -Wextra -Werror -m64 -march=x86-64 \
    -ffreestanding -fPIE -fno-stack-protector -fno-asynchronous-unwind-tables \
    -mno-red-zone -mgeneral-regs-only -fcf-protection=none -fno-builtin \
    -nostdlib -static -Wl,--build-id=none,-T,flat.ld \
    entry.S agent.c -o "$tmp/agent.elf"
if ! LC_ALL=C readelf -r "$tmp/agent.elf" | LC_ALL=C grep -q 'There are no relocations'; then
    echo 'Unexpected relocation records' >&2
    exit 1
fi
objcopy -O binary "$tmp/agent.elf" "$out/XEN.BIN"
python3 - "$out" <<'PY'
from pathlib import Path
import sys
out = Path(sys.argv[1])
code = (out / "XEN.BIN").read_bytes()
if code[:2] != b"\xeb\x3e" or code[8:64] != bytes(56):
    raise SystemExit("Unexpected agent entry layout")
# Detect accidentally mixed loader and payload builds. Verify SHA256SUMS
# separately before mounting the ISO, since ZealOS executes at ring zero.
check = 0
for b in code:
    check = (check * 33 + b) & 0xffffffff
text = Path("XEN.ZC.in").read_text(encoding="ascii")
(out / "XEN.ZC").write_text(text.replace("@SIZE@", str(len(code)))
                             .replace("@CHECK@", str(check)), encoding="ascii")
PY
python3 iso.py "$out/XEN.BIN" "$out/XEN.ZC" "$out/zealous-agent-0.1.0.iso"
(cd "$out"; sha256sum XEN.BIN XEN.ZC zealous-agent-0.1.0.iso > SHA256SUMS; cat SHA256SUMS)

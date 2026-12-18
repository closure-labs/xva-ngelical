#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for src in setup.sh anoint smite host/zealos-qemu-wrapper agent/*.sh tests/*.sh tools/*.sh efi/build.sh; do bash -n "$src"; done
expected=$(sha256sum anoint)
python3 tools/standalone.py
echo "$expected" | sha256sum -c -
bash tests/launcher.sh
bash tests/firmware.sh
bash tests/setup.sh setup.sh
bash tests/setup.sh anoint
bash tests/quickstart.sh
python3 tests/xva.py
python3 tests/gospel.py
bash tests/ordain.sh
python3 tests/appliance.py
python3 tests/publication.py

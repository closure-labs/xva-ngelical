#!/bin/sh
set -eu
cd "$(dirname "$0")"
gcc -Os -fpic -fshort-wchar -ffreestanding -mno-red-zone -fno-stack-protector -fno-asynchronous-unwind-tables -fno-ident -c prime.c -o prime.o
echo 'SECTIONS { . = 0x1000; .text : { *(.entry) *(.text*) *(.rodata*) } }' > prime.ld
ld -T prime.ld -o prime.elf prime.o
objcopy -O binary -j .text prime.elf prime.bin
python3 pack.py
sha256sum BOOTX64.EFI helper.img

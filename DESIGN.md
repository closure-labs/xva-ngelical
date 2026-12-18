# How Zealous boots ZealOS

## What changed

The stock XCP-ng 8.3 VM loaded the hybrid ISO but ZealOS stopped at **No AHCI controller found**. In the lab, the default UEFI device model used an NVMe disk and IDE optical drive. The [XAPI compatibility model](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xenopsd/xc/device.ml) provides predictable IDE arguments. The launcher substitutes an ICH9 AHCI controller at PCI 00:0b.0. An automatically assigned address conflicted with VGA at slot 2.

Adding AHCI alone produced **Could not find ATAPI boot drive**. The controller was visible, but the port signatures were all 0xffffffff. XCP-ng's [OVMF build](https://github.com/xcp-ng-rpms/edk2/blob/8.3/SOURCES/disable-modules.patch) uses Xen paravirtual storage. [QEMU's AHCI implementation](https://github.com/qemu/qemu/blob/v4.2.1/hw/ide/ahci.c) updates the signature when the first device-to-host frame arrives. [ZealOS](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Kernel/BlkDev/DiskAHCI.ZC) checks this signature before it enables reception.

The firmware runs a [small UEFI application](efi/prime.c) first. It checks for the expected PCI ID and class, enables bus mastering and MMIO and briefly enables FIS reception on the two idle ports using a UEFI-allocated buffer. It issues no disk read or write commands. It returns EFI_NOT_FOUND deliberately, so firmware tries the next boot device. A brief firmware message about skipping the first disk can be normal. The original ISO and installed kernel remain unmodified. This helper is tied to QEMU hardware and is unsuitable for physical machines.

## VM layout and host files

Use Other install media, HVM, UEFI with Secure Boot off, disk before DVD (`cd`), `qemu-upstream-compat`, standard VGA with 16 MiB VRAM, one default template vCPU and 1 GiB fixed RAM. Setup does not add a NIC. Network, sound, suspend and live migration are outside the tested configuration.

| XAPI slot | Attachment | Path |
| --- | --- | --- |
| 0 | 8 MiB raw UEFI helper, read only | Xen firmware sees the EFI system partition. The launcher omits its emulated disk frontend. |
| 1 | New 2 GiB system VDI, read/write | AHCI port 0, unit 0 |
| 2 | Read-only ISO, then empty DVD | AHCI port 1, unit 0 |

- `/usr/local/sbin/zealous-qemu-wrapper` runs before the vendor wrapper. The original `/usr/lib64/xen/bin/qemu-wrapper` remains intact.
- `/etc/xenopsd.conf.d/90-zealous.conf` selects this wrapper on the local host. Setup refuses an existing different wrapper. Do not stack drop-ins.
- `/etc/zealous/vms/VM_UUID` is an empty marker. The wrapper reads the runtime domain's VM UUID from XenStore, checks the marker and passes all unselected domains through to the stock launcher. The selected VM requires the expected compatibility-profile device names.
- `/etc/zealous/VM_UUID.devices` records the host and three VBD UUIDs. Resume and finish verify the attachment identities. The original manually built prototype has no such record. These commands manage only guests created by this script.

## Failure and recovery

| Symptom | Check |
| --- | --- |
| ISO upload failed | Check the share's server-side permissions or pre-stage the matching ISO. If the rolling build changed between requests, rerun to refetch metadata. |
| Duplicate name or partial build | Inspect the printed VM and VDI UUIDs with `xe vm-list`, `xe vbd-list vm-uuid=VM_UUID` and `xe vdi-list`. Setup keeps partial objects for inspection. Resolve the failed step before retrying. |
| Console went away | The toolstack restart can interrupt management sessions. Give the pool time to recover. Reconnect and use `--resume` only after the drop-in is active. |
| No AHCI | Check host placement, exact UUID marker and device model. A clone or restored VM can have a new UUID. |
| No ATAPI boot drive | Verify slot 0 is still the helper, slots 1 and 2 are intact and the boot order is disk first. |
| Installer appears after setup | Check `xe vbd-list vm-uuid=VM_UUID type=CD params=empty`. If the guest is back in the installer, avoid repartitioning. Inspect the tray and boot order. |

Host upgrades can change Xenopsd arguments or remove custom files. Back up both VDIs, host files and VM metadata. Check before starting after an upgrade. If a host already has a custom QEMU launcher, keep it in place until a human reviews how to preserve the other guests' settings.

## Disable or remove

For one guest, halt it and move its UUID marker out of the `vms` directory. That guest will lose AHCI on its next start. Restoring the marker re-enables the mapping. This does not change the VDIs.

To disable the host-wide launcher for **all** Zealous guests, halt them, check for active management tasks and move the matching drop-in out of the configuration directory. Run this from a separate management shell during a maintenance window.

```bash
mv /etc/xenopsd.conf.d/90-zealous.conf /etc/zealous/90-zealous.conf.disabled
xe-toolstack-restart
```

Wait for the host to reconnect. After confirming the stock wrapper is active, archive the unused launcher and state if desired. No disks or ISOs are removed. Use `xe-toolstack-restart` for toolstack restarts.

## Build and verification

On x86-64 Linux, run `sh efi/build.sh` with GCC, GNU binutils and Python 3. This produces BOOTX64.EFI and an 8 MiB raw MBR/FAT16 image. The bundled build used GCC 16.2. The SHA-256 of its uncompressed image is `d02de4183779c5d8d27e703f569ec43e34361a3c82dcfa7b796a3bffe7868ef3`. Compiler differences can change it. Verify the bundled image separately.

```bash
base64 -d efi/helper.img.bz2.b64 | bunzip2 | sha256sum
python3 tools/standalone.py
bash tests/run.sh
```

When deliberately replacing the tested image, review the build, regenerate the base64 file with `bzip2 -c efi/helper.img | base64 > efi/helper.img.bz2.b64`, update the expected digest in setup.sh, regenerate zealous.sh and retest. The setup process verifies the bundled image locally. For the ZealOS ISO it checks the byte count and SHA-256 in [upstream release metadata](https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest). Those values come from the same source as the ISO.

### What was tested

| Test | Result |
| --- | --- |
| Live XCP-ng 8.3 lab with the bundled EFI helper and the original single-UUID launcher | ZealOS 2.03.122 installed to C and D from the hybrid ISO. At Reboot Now the VM was powered off and the ISO ejected. With the tray verified empty, a cold start reached the graphical desktop and the C:/Home shell. |
| Installed guest | `DriveRep;` showed both FAT32 partitions. `SATARep;` showed a QEMU hard disk on port 0 and an empty DVD on port 1. `2+2;` returned 4. The empty DVD can cause a transient ATAPI capacity warning or a delay during probing. |
| Published standalone script on the same pool | Check mode selected both automatic and named SRs, identified a read-only share, verified the previously downloaded local ISO, and refused to replace the existing prototype launcher. |
| Generalized launcher and complete provisioning flow | Tested offline with simulated Xen, SRs, downloads, restart and power transitions. The live lab was provisioned step by step. The generalized script has not yet provisioned a second live pool end to end. |

Future upstream builds or host updates can change the results. See the [upstream installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC) for the two-pass installation workflow.

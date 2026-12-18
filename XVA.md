# Native ZealOS appliance for XCP-ng 8.3

[Download the pinned XVA](https://github.com/closure-labs/xva-ngelical/releases/download/zealos-2.03.122-xva1/zealos-2.03.122-xcp-ng-8.3.xva) · [Checksums and notices](https://github.com/closure-labs/xva-ngelical/releases/tag/zealos-2.03.122-xva1) · [One-line deployment](README.md#import-the-installed-xva)

The pinned release is a clean installation of ZealOS 2.03.122 with Limine 12.11.3, packaged before the first hard disk boot. It has one vCPU, 1 GiB fixed RAM, a 2 GiB disk with C and D, a read-only empty DVD drive and no network adapter. It uses UEFI with Secure Boot off. The guest agent is [optional](agent/README.md).

**Importing the XVA alone does not prepare the host.** Native XVA carries the installed disk, VM settings and firmware filename. The Xen loader reads the actual firmware from the local host. ZealOS also needs an AHCI controller. XVA-ngelical installs a host-wide Xenopsd launcher and opts in the new VM by UUID. Each host that may run the VM needs [separate preparation](DESIGN.md#pool-cold-starts).

## Choose a release

- **Rolling** — [Deploy the latest automated XVA](README.md#latest-automated-xva) with `./anoint --xva latest`. Setup checks the first 100 [releases](https://github.com/closure-labs/xva-ngelical/releases), filters by the automated tag format and selects the newest public, non-prerelease build by publication time. It requires a single uploaded XVA with a matching repository URL, a valid size and a GitHub SHA-256. If metadata is missing or ambiguous, setup stops. The selected download is fixed before the confirmation prompt. This mode needs Python 2.7 or 3 on dom0.
- **Pinned** — `./anoint --xva release` downloads the original 2.03.122 appliance and checks its size and SHA-256 against the values embedded in the script. The fixed hashes and manual example below refer to this release only.
- **Local file** — `./anoint --xva zealos.xva` accepts a local copy of either release, even if renamed. The original pinned appliance can be verified offline. Any other file must match the latest automated release by size and SHA-256, which requires access to GitHub metadata. The older `--import-xva FILE` spelling still accepts only the pinned appliance.

All three commands use the same VM layout and host preparation. Every automated release includes `BUILD.json` with the exact upstream revision, ISO digest, OS and Limine versions, guest disk digest and XVA digest. For [an independent check](BUILD.md#verify-a-published-build), use the matching release files together. A new ISO may be available before its automated XVA passes validation.

## Import and start

Use the [automated](README.md#latest-automated-xva) or [pinned](README.md#import-the-installed-xva) one-liner on the target host. If you have the verified `anoint` executable already, use one of these alternatives as root. Review the experimental [launcher and rollback procedure](DESIGN.md#disable-or-remove) first. The first launcher installation runs `xe-toolstack-restart` and briefly interrupts management access. An existing custom launcher will stop setup for review.

**From GitHub**, download the pinned appliance and use the pool's default disk SR if available.

```bash
./anoint --xva release
```

**From a local download**, use the exact release file and optionally choose the destination by label or UUID.

```bash
./anoint --xva ./zealos-2.03.122-xcp-ng-8.3.xva --disk-sr "<disk SR label>" --name "<new VM name>"
```

1. Review the host, destination SR, boot method and digest. Type **YES** to proceed. The script uses a private temporary copy of the XVA. Allow room for the 31 MiB download on dom0 and a full 2 GiB virtual disk plus overhead on the SR. No ISO SR or template is needed.
2. The script checks the exact size and SHA-256, prepares the [firmware](FIRMWARE.md), and calls `xe vm-import`. It requires one new halted VM and verifies the dedicated disk and empty tray. It sets host affinity, registers the new UUID, prepares the launcher and starts the VM on that host.
3. Follow the printed XO Lite console link. Let Limine boot C. Press Space if the screen saver is active. Run `DriveRep;` at `C:/Home` for C and D, then `6-2;` for 4. A transient capacity warning or delay while probing the empty DVD is expected. Leave its tray empty. If the console clipboard drops characters, type commands directly and check the spelling before pressing Enter. The installer and `--finish` are unnecessary.
4. Keep the script path and VM UUID. If disconnected after configuration, run `./anoint --resume VM_UUID` on the same host. Inspect any partial import in XO before retrying. Setup leaves partially created objects available for inspection.

To select stock XCP-ng firmware, append `--efi-helper`. Setup removes the imported override and adds the bundled read-only 8 MiB helper in slot 0. The same layout is selected automatically when the pool filters platform keys or the loader lacks the expected override support. A failed download or hash check stops setup. For disconnected use, bring the verified script and **original pinned XVA** and either [pre-stage the firmware](FIRMWARE.md#manual-staging-from-a-workstation) or choose the helper.

For a different disk size or an upstream build that has no validated XVA yet, use the [ISO installer](README.md#quick-start). Existing VDIs are never resized.

## Native import by hand

This alternative is for operators who manage host configuration separately. Use it **instead of** the automatic import. Keep the new VM halted until the host is ready. Do not request preservation of source identities.

1. On a supported target host, run `./anoint --firmware-only` and then `./anoint --launcher-only` during a maintenance window. Both should complete successfully. The manual steps below use per-VM firmware.
2. Choose a disk SR using `./anoint --list-srs`. Set `sr` to its UUID. In the directory containing the downloaded file, run this block. Record the new VM UUID.

   ```bash
   image=zealos-2.03.122-xcp-ng-8.3.xva
   printf '%s  %s\n' 84c66f3123034a4d6a6ddff8c6a843fd1f3dbc96f95cf9061d1c06dd9c196587 "$image" | sha256sum -c - &&
     vm=$(xe vm-import filename="$PWD/$image" sr-uuid="${sr:?set sr first}") &&
     echo "$vm"
   ```

3. Verify this is the new halted VM with UEFI, `qemu-upstream-compat`, `ovmf-override: zealous-xen-20261117-3.fc45.fd`, one RW disk in slot 1, an empty RO CD in slot 2 and nothing in slot 0. Stop if anything differs.

   ```bash
   xe vm-list uuid="${vm:?}" params=uuid,name-label,power-state,HVM-boot-params,platform
   xe vbd-list vm-uuid="$vm" params=userdevice,type,mode,empty,vdi-uuid
   ```

4. On the prepared host, register only the newly imported VM. Run this block after checking its identity and attachments. The file creation refuses to overwrite an existing marker.

   ```bash
   (
     set -eu
     . /etc/xensource-inventory
     [[ $vm =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]
     [[ $(xe vm-list uuid="$vm" is-control-domain=false is-a-template=false power-state=halted --minimal) == "$vm" ]]
     marker=/etc/zealous/vms/$vm
     [[ ! -e $marker && ! -L $marker ]]
     umask 022
     (set -C; : > "$marker")
     xe vm-param-set uuid="$vm" affinity="$INSTALLATION_UUID"
     xe vm-start uuid="$vm" on="$INSTALLATION_UUID"
   )
   ```

Use the [cold boot checks](FIRMWARE.md#4-verify-the-cold-start) and the XO console. Manual import does not generate a local `.devices` record. Use XO or `xe` for subsequent starts on the prepared host. Running the automated import afterward would create another VM.

## What was tested

On XCP-ng 8.3, a native export and re-import through `xe` preserved the per-VM firmware filename and allocated a new UUID. The release XVA then passed two disk boots with the DVD empty. The loader log confirmed the selected OVMF file on both boots. A file written at `C:/Home` survived the second start.

A second import downloaded the published XVA from GitHub with `--efi-helper`. The override was removed, Xen loaded stock `OVMF-release.fd` and the read-only helper reported `ZealOS SATA ready`. Both cold starts reached the desktop with the DVD empty. `DriveRep;` listed C and D and `2+2;` returned 4.

Automatic selection for a filtered pool or a loader without override support was tested offline. The live tests used isolated UUID markers alongside an existing launcher. See [test scope](DESIGN.md#what-was-tested).

For comparison, a firmware-only tar named `.ova` and two OVF appliances with a blank VMDK, one with an extra referenced firmware file and override property, all returned a premature end-of-file error from `xe vm-import` on the tested host. The [upstream XO importer](https://github.com/vatesfr/xen-orchestra/blob/fc9e1008adfc4cbd771311d1fa6369379bd9ceac/packages/xo-server/src/xapi/index.mjs#L774-L888) was also exercised locally with a simulated XAPI endpoint. The two OVF cases produced the same device and platform requests and converted disk contents. Neither staged firmware. This was a code-level XO test. The full XO web UI was not tested. See [XCP-ng import formats](https://docs.xcp-ng.org/vms/import-export/#formats).

## Verify or rebuild the appliance

For an end-to-end build from the latest ISO, use [Packer and GitHub Actions](BUILD.md). The remaining instructions describe the original fixed release and low-level packaging tools.

| Component | SHA-256 |
| --- | --- |
| Upstream `ZealOS-BSD2-UEFI-2026-12-08-06_48_32.iso` | `b6d2d5f3e553312acde220b926e3e641464c60cfad1add71568c5583537b3ef6` |
| Installed 2 GiB raw disk | `cafe0aeeddc09a1c4cd476d39e794fcbdaca2ac1dd2af1ddaff49eac01e20f17` |
| Release XVA, 32,093,332 bytes | `84c66f3123034a4d6a6ddff8c6a843fd1f3dbc96f95cf9061d1c06dd9c196587` |

Run these optional checks from a checkout on a Linux workstation with Python 3.10+ and libxxhash. Put the three release assets together in the working directory. The outer hash covers the entire file. The builder checks the fixed XAPI metadata, native XXH64 records and SHA-256 of the reconstructed disk.

```bash
sha256sum -c SHA256SUMS
python3 tests/xva.py
python3 tools/build-xva.py --verify zealos-2.03.122-xcp-ng-8.3.xva --disk-sha256 cafe0aeeddc09a1c4cd476d39e794fcbdaca2ac1dd2af1ddaff49eac01e20f17
```

For a fresh build, start with a new, zero-filled 2 GiB raw image and the verified ISO. The release used QEMU 11.1.1, Q35, x86-64 UEFI, one CPU, 1 GiB RAM, standard VGA with 16 MiB, and no NIC. Attach only the raw image as SATA 0 and the read-only ISO as SATA 1. Choose a [new VM installation](README.md#continue-in-xo-lite). After C and D finish, quit QEMU at **Reboot Now** before the first installed boot. Keep the base image read-only and use disposable overlays for testing.

Inspect the raw disk independently and record its SHA-256 as `disk_sha`. Fresh installations can differ in timestamps and generated binaries. The [builder](tools/build-xva.py) generates metadata from fixed values and preserves every guest sector, including unused space. Never publish a used disk or a raw host export. Use the following command with a new output path.

```bash
python3 tools/build-xva.py --raw system.img --disk-sha256 "${disk_sha:?}" --output fresh.xva
```

The result is a compressed native XVA with `ova.xml`, sparse 1 MiB disk blocks and XXH64 records. A new build requires independent import and boot tests and its own size and digest pins. Preserve [NOTICES.txt](https://github.com/closure-labs/xva-ngelical/releases/download/zealos-2.03.122-xva1/NOTICES.txt) with any redistribution. It includes notices for [ZealOS](https://github.com/Zeal-Operating-System/ZealOS/tree/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe) and [Limine](https://github.com/Limine-Bootloader/Limine/blob/v12.11.3/3RDPARTY.md). Firmware is [distributed separately](FIRMWARE.md#origin-and-license-notices).

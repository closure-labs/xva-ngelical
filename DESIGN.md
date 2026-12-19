<a name="how-xva-ngelical-boots-zealos"></a>

# The rites of boot · How XVA-ngelical starts ZealOS

Two things have to happen before ZealOS can see its drives. The [launcher](host/zealos-qemu-wrapper) puts them on SATA, then the [firmware or helper](FIRMWARE.md) wakes up the ports. `anoint` arranges both and leaves XAPI in charge of the VM.

<a name="running-from-github"></a>

## Running from GitHub

The [one-liner](README.md#quick-start) runs [anoint](anoint) from `main` as root. This trusts GitHub and the repository maintainers. The embedded SHA-256 detects a damaged transfer. It comes from the same download, so it cannot authenticate the publisher. To review a fixed revision first, download `anoint` from that commit, inspect it and run `bash anoint`.

Use a terminal on the host with Python 3. The script stages itself in a private directory under `/var/tmp` or your configured `$TMPDIR`. Your shell stays in its original directory, so relative XVA paths still work. Setup keeps a copy for recovery when it configures a new guest. Save the printed `--resume` command and, for ISO installs, the `--finish` command. Both include the full script path and VM UUID.

For automation, run `set -o pipefail` in the calling Bash shell first. This catches a failed download even if `curl` sends no data. Add options after `bash -s --`. Use `--check` to preview or `--amen` to approve provisioning and the next available default name. Specify `--name` if a second run should stop when that name exists.

<a name="what-changed"></a>

## The two trials · AHCI and ATAPI

The stock XCP-ng 8.3 VM loaded the hybrid ISO but ZealOS stopped at **No AHCI controller found**. The default UEFI device model can expose an NVMe disk and IDE optical drive. The [XAPI compatibility model](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xenopsd/xc/device.ml) provides predictable IDE arguments. The launcher substitutes an ICH9 AHCI controller at PCI 00:0b.0. An automatically assigned address conflicted with VGA at slot 2.

Adding AHCI alone produced **Could not find ATAPI boot drive**. The controller was visible, but the port signatures were all 0xffffffff. XCP-ng's [OVMF build](https://github.com/xcp-ng-rpms/edk2/blob/8.3/SOURCES/disable-modules.patch) uses Xen paravirtual storage. [QEMU's AHCI implementation](https://github.com/qemu/qemu/blob/v4.2.1/hw/ide/ahci.c) updates the signature when the first device-to-host frame arrives. [ZealOS](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Kernel/BlkDev/DiskAHCI.ZC) checks this signature before it enables reception.

Both boot rites initialize the ports while keeping the ZealOS ISO and kernel unchanged.

- **[Per-VM firmware](FIRMWARE.md)** is the default. Setup downloads the pinned bundle if needed, verifies the archive and firmware, stages the file without replacing vendor files, and uses `xe vm-param-set uuid="$vm" platform:ovmf-override="$ovmf"` when creating the VM. The [XCP-ng 8.3 Xen loader](https://github.com/xcp-ng-rpms/xen/blob/8.3/SOURCES/xenguest.patch#L1752-L1847) looks for the filename next to its normal OVMF image. Fedora's Xen OVMF includes SATA support and initializes the emulated ports during boot. There is no extra disk or custom EFI application. XAPI still manages the VM and the launcher still maps its drives to AHCI. Treat this implementation-specific override as experimental. Leave Secure Boot disabled and do not rely on persistent UEFI boot variables or vTPM integration with this firmware.
- **Stock firmware and helper disk** are the fallback for a filtered pool or a loader missing the expected override support. Choose this path explicitly with `--efi-helper`. These guests use a [small UEFI application](efi/prime.c) first. It checks the PCI ID and class, enables bus mastering and MMIO, then briefly enables FIS reception on the two idle ports using a UEFI-allocated buffer. It issues no disk read or write commands. It returns EFI_NOT_FOUND deliberately, so firmware tries the next boot device. A brief firmware message about skipping the first disk can be normal. This helper is tied to QEMU hardware and is unsuitable for physical machines.

<a name="vm-layout-and-host-files"></a>

## The register · VM layout and host files

`./anoint` imports the [latest validated XVA](XVA.md). For a fresh installation, `./anoint --iso` uses the **Other install media** template. Both default to HVM, UEFI with Secure Boot off, disk before DVD (`cd`), `qemu-upstream-compat`, standard VGA with 16 MiB VRAM, one vCPU and 1 GiB fixed RAM. Setup leaves the guest without a NIC. Network, sound, suspend and live migration are outside the tested configuration.

| XAPI slot | Attachment | Path |
| --- | --- | --- |
| 0 | Unused with per-VM firmware. Otherwise 8 MiB raw UEFI helper, read only. | Stock Xen firmware sees the helper through paravirtual storage. The launcher omits its emulated disk frontend. |
| 1 | System VDI, 2 GiB by default, read/write | AHCI port 0, unit 0 |
| 2 | Empty DVD on an XVA. For a fresh install, read-only ISO until ejection. | AHCI port 1, unit 0 |

**How does the launcher know its flock?** It checks for an empty file named after the VM's UUID. The original `zealous` paths keep existing Xenopsd configurations, registrations and firmware references working. Leave them in place when upgrading.

- `/usr/local/sbin/zealous-qemu-wrapper` runs before the vendor wrapper. The original `/usr/lib64/xen/bin/qemu-wrapper` remains intact.
- `/etc/xenopsd.conf.d/90-zealous.conf` selects this wrapper on the local host. Setup refuses an existing different wrapper. Do not stack drop-ins.
- `/etc/zealous/vms/VM_UUID` is an empty marker. The wrapper reads the runtime domain's VM UUID from XenStore, checks the marker and passes all unselected domains through to the stock launcher. The selected VM requires the expected compatibility-profile device names.
- `/etc/zealous/VM_UUID.devices` records the host and VBD UUIDs. A firmware installation records a dash for slot 0 followed by the system and DVD attachment UUIDs, firmware filename and SHA-256. Existing four-field helper records remain valid. Resume and finish verify the host, launcher and attachment identities. Firmware mode also checks the file, pool restrictions, XAPI setting and running domain's XenStore value.
- `/usr/share/edk2/zealous-xen-20261117-3.fc45.fd` is required only by VMs selecting that firmware. Setup checks the pinned digest for that name. A different filename selects custom firmware and has no built-in pin. Verify it independently before setup. The script records its digest for future checks. Starting directly from XO bypasses these script checks.

<a name="launcher-only"></a>

## Anoint the host · Launcher only

Run `./anoint --launcher-only` as root on the target XCP-ng 8.3 host or use this [one-liner from GitHub](#running-from-github). Setup asks for approval before installing the host-wide launcher and running `xe-toolstack-restart`. Use a maintenance window, finish backups and migrations first and keep a separate management shell open. XO Lite may disconnect. A broken launcher can affect other VM starts. Read [rollback](#disable-or-remove) first.

```bash
curl -fsSL https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint | bash -s -- --launcher-only
```

This prepares one host without creating a guest or registering a VM UUID. An identical installation skips the restart. A conflicting launcher stops setup for review.

<a name="pool-cold-starts"></a>

## Moving the flock · Pool cold starts

**Prepare every eligible host.** A [resource pool](https://docs.xcp-ng.org/management/hosts-pools/) replicates XAPI metadata. The launcher, configuration drop-in, marker and firmware file all stay on the host where you installed them. Use this checklist for controlled, powered-off moves. Live migration, automatic restart, HA and rolling upgrades remain untested.

1. Verify a cold boot with the DVD empty on the original host. Use shared storage for the system disk and any helper VDI. Preserve the slot assignments. For a firmware VM, [stage and verify the same file](FIRMWARE.md#2-stage-one-file-on-the-target-host) on every destination before starting there. Keep slot 0 empty in that mode. If you later attach an ISO, it must also be accessible on the destination.
2. Inspect the halted VM and candidate host UUIDs through XAPI. The `possible-hosts` field accounts for XAPI constraints, but it cannot tell whether a custom launcher is present.

   ```bash
   xe host-list params=uuid,name-label,enabled,host-metrics-live
   xe vm-list uuid=VM_UUID params=name-label,power-state,affinity,possible-hosts
   xe vbd-list vm-uuid=VM_UUID params=userdevice,type,mode,empty,vdi-uuid
   xe vdi-list uuid=VDI_UUID params=sr-uuid,name-label
   xe pbd-list sr-uuid=SR_UUID params=host-uuid,currently-attached
   ```

   Replace the placeholders with verified UUIDs. Check each VDI and its SR separately. Host [affinity](https://docs.xcp-ng.org/appendix/cli_reference/#vm-parameters) is a preference. It does not enforce placement.
3. On each additional eligible host, one at a time, use the [launcher-only command](#launcher-only). Finish backups, exports and migrations before proceeding. Allow XAPI to recover and verify the host is enabled and live before continuing. The script uses [xe-toolstack-restart](https://docs.xcp-ng.org/management/manage-locally/api/#restarting-the-api) only when installing new launcher files.
4. Use a trusted configuration-management system to distribute **only the empty marker for this VM** from the original host to the same path on the prepared host, `/etc/zealous/vms/VM_UUID`. Keep it a root-owned regular file with mode 0644 in root-owned directories. Match the VM UUID and check the VBD layout first. This opt-in enables the custom SATA mapping. Never copy the original host's `.devices` record to another host. It binds `--resume` and `--finish` to the provisioning host.
5. With the VM halted, explicitly [start it on the chosen host](https://docs.xcp-ng.org/appendix/cli_reference/#vm-start). Check actual placement and the console. Confirm both FAT32 drives and an empty DVD. Repeat separately on each intended host before relying on it.

   ```bash
   xe vm-start uuid=VM_UUID on=HOST_UUID
   xe vm-list uuid=VM_UUID params=power-state,resident-on
   ```

If a target fails, return the halted VM to a verified host and remove the affected host's marker. Do not enable automatic failover based on this checklist.

## Which parts can use supported APIs?

| Operation | Recommended interface |
| --- | --- |
| Storage and VM lifecycle | Use [xe through XAPI](https://docs.xcp-ng.org/management/manage-locally/cli/) for SR discovery and scans, VM creation, [VDI creation](https://docs.xcp-ng.org/appendix/cli_reference/#vdi-create) and import, VBD attachment, ejection and explicit start. For larger deployments use Xen Orchestra as the central control plane. |
| ISO publication | Use a writable ISO library or pre-stage the exact release file through an authorized repository workflow. Reusing an existing verified ISO avoids relying on the host's mount being writable. |
| AHCI controller | The [8.3 XAPI package](https://github.com/xcp-ng-rpms/xapi/blob/8.3/SPECS/xapi.spec) uses Xenopsd. The examined profiles offer [IDE in compatibility mode](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xenopsd/xc/device.ml#L2699-L2707) and [IDE or NVMe in UEFI mode](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xenopsd/xc/device.ml#L2826-L2839). No documented XCP-ng 8.3 per-VM option was found to put both hard disk and DVD on AHCI. The launcher relies on version-specific QEMU arguments. |
| Port initialization | XAPI can pass a per-VM firmware filename on the tested 8.3 build. The loader and guest must also support the selected firmware. An upstream ZealOS change to enable FIS reception before reading signatures could avoid both firmware workarounds. Native IDE disk and ATAPI support could also remove the AHCI launcher. |

[XCP-ng explicitly advises against managing guests with xl](https://docs.xcp-ng.org/project/architecture/#xapi-architecture). Upstream Xen has [hdtype=ahci](https://xenbits.xen.org/docs/4.17-testing/man/xl.cfg.5.html), but [libxl 4.17](https://github.com/xen-project/xen/blob/RELEASE-4.17.0/tools/libs/light/libxl_dm.c#L1932-L2006) still puts the CD on IDE. Do not mix the two toolstacks or rely on an arbitrary `platform:hdtype` key to rewire devices.

<a name="failure-and-recovery"></a>

## Confession and recovery · When setup fails

The `repent` function cleans temporary files. Partial VMs and disks stay in XO for inspection. Record the UUIDs before trying again.

| Symptom | Check |
| --- | --- |
| ISO upload failed | Check the share's server-side permissions or pre-stage the matching ISO. If the rolling build changed between requests, rerun to refetch metadata. |
| Default name taken | Accept the first free numbered name with **Enter** or type another. If you supplied `--name`, choose a free name for that option. |
| Partial build | Inspect the printed VM and VDI UUIDs with `xe vm-list`, `xe vbd-list vm-uuid=VM_UUID` and `xe vdi-list`. Resolve the failed step before retrying. |
| Console went away | The toolstack restart can interrupt management sessions. Give the pool time to recover. Reconnect to the original host and run the printed `--resume` command only after setup finished configuring the VM and the drop-in is active. |
| No AHCI | Check host placement, exact UUID marker and device model. A clone or restored VM can have a new UUID. |
| No ATAPI boot drive | Check slots 1 and 2 and disk-first boot order. With stock firmware verify the helper in slot 0. For [per-VM firmware](FIRMWARE.md), verify the local file, override and loader log. |
| Installer appears after setup | Check `xe vbd-list vm-uuid=VM_UUID type=CD params=empty`. If the guest is back in the installer, avoid repartitioning. Inspect the tray and boot order. |

Host upgrades can change Xenopsd arguments or remove custom files. Back up the VM's disks, host files, selected firmware and VM metadata. Check before starting after an upgrade. If a host already has a custom QEMU launcher, keep it in place until a human reviews how to preserve the other guests' settings.

<a name="disable-or-remove"></a>

## Leaving the congregation · Disable or remove the launcher

For one guest, halt it and move its UUID marker out of the `vms` directory. That guest will lose AHCI on its next start. Restoring the marker re-enables the mapping. This does not change the VDIs.

To disable the host-wide launcher for **all** XVA-ngelical guests, halt them, check for active management tasks and move the matching drop-in out of the configuration directory. Run this from a separate management shell during a maintenance window.

```bash
mv /etc/xenopsd.conf.d/90-zealous.conf /etc/zealous/90-zealous.conf.disabled
xe-toolstack-restart
```

Wait for the host to reconnect. After confirming the stock wrapper is active, archive the unused launcher and state if desired. No disks or ISOs are removed. Use `xe-toolstack-restart` for toolstack restarts.

<a name="build-and-verification"></a>

## Ascension · Build and verification

The [automated XVA build](BUILD.md) runs the stock installer under QEMU with no NIC. It reconstructs the disk from the native XVA and boots a temporary overlay with a fresh UEFI variable store and an empty DVD. This checks the guest image before publication. Automatic builds have no pool credentials. Test your host's launcher and Xen loader separately.

On x86-64 Linux, run `sh efi/build.sh` with GCC, GNU binutils and Python 3. This produces BOOTX64.EFI and an 8 MiB raw MBR/FAT16 image. The bundled build used GCC 16.2. The SHA-256 of its uncompressed image is `d02de4183779c5d8d27e703f569ec43e34361a3c82dcfa7b796a3bffe7868ef3`. Compiler differences can change it. Verify the bundled image separately.

```bash
base64 -d efi/helper.img.bz2.b64 | bunzip2 | sha256sum
python3 tools/standalone.py
bash tests/run.sh
```

When deliberately replacing the tested image, review the build, regenerate the base64 file with `bzip2 -c efi/helper.img | base64 > efi/helper.img.bz2.b64`, update the expected digest in `setup.sh`, regenerate `anoint` and retest. The setup process verifies the bundled image locally. For the ZealOS ISO it checks the byte count and SHA-256 in [upstream release metadata](https://api.github.com/repos/Zeal-Operating-System/ZealOS/releases/latest). Those values come from the same source as the ISO.

<a name="what-was-tested"></a>

### Testimony · What was tested

| Test | Result |
| --- | --- |
| XCP-ng 8.3 with per-VM Fedora 45 Xen OVMF, AHCI launcher and no helper | ZealOS 2.03.122 installed to C and D from the verified hybrid ISO dated 2026-12-08. XAPI showed only a 2 GiB disk in slot 1 and a DVD in slot 2. XenStore and the domain-specific loader log confirmed the selected file on the installer start and on two subsequent cold starts with the ISO ejected. |
| Disk boot and persistence with per-VM firmware | Limine listed C and D and automatically booted C. In XO Lite the installed shell reached `C:/Home`. `DriveRep;` showed both FAT32 partitions, `SATARep;` showed the disk on port 0 and the empty DVD on port 1, and `2+2;` returned 4. A file written in C:/Home was read back with the same contents after another full stop and start. |
| XCP-ng 8.3 with the bundled EFI helper and a manually configured per-VM launcher | ZealOS 2.03.122 installed to C and D from the hybrid ISO. At Reboot Now the VM was powered off and the ISO ejected. With the tray verified empty, a cold start reached the graphical desktop and the C:/Home shell. |
| Installed guest | `DriveRep;` showed both FAT32 partitions. `SATARep;` showed a QEMU hard disk on port 0 and an empty DVD on port 1. `2+2;` returned 4. The empty DVD can cause a transient ATAPI capacity warning or a delay during probing. |
| Automated XVA import on XCP-ng 8.3 | The ZealOS 2.03.122 appliance booted with a single 2 GiB disk, per-VM firmware and an empty DVD. After a full halt, **Start** in XO Lite booted C again. The shell read back the test file, `6*7;` returned 42 and `DriveRep;` showed C and D on SATA 0. The test file was removed. See [appliance tests](XVA.md#what-was-tested). |
| Firmware staging | `--firmware-only` downloaded and verified the published archive on the host, then reused the verified image. Stock firmware checksums were unchanged. |
| Standalone preflight on XCP-ng 8.3 | Verified automatic and named SR selection, read-only share detection, reuse of an ISO with a matching digest, and conflict detection for custom launchers. |
| Offline tests | Both entry points and boot methods, launcher mapping, storage selection, interactive names and sizes, firmware extraction and digest failures, changed attachments, resume, finish, simulated restart and streamed quick starts. |

The early ISO and native import tests used a temporary UUID rule, private state paths and adjusted launcher conflict checks to coexist with an existing custom launcher. The unmodified preflight stopped at that conflict. The native import brought in a new VM UUID and passed two disk boots and a file persistence check.

The later automated import used the published command before the project rename, after a separate launcher migration. It installed the multi-VM launcher, ran `xe-toolstack-restart` and waited for XAPI. The tests used `xe` and XO Lite throughout. No `xl` commands were needed.

Future upstream builds or host updates can change the results. See the [upstream installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC) for the two-pass installation workflow.

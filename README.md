# Zealous

Run [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) in an XO-managed VM on XCP-ng 8.3. Choose a [fresh install from the latest ISO](#quick-start) for a custom disk size, or boot straight into the [latest automated XVA](#latest-automated-xva) or [pinned 2.03.122 release](#import-the-installed-xva). All three commands use `xe` and print an XO Lite console link.

**Experimental lab use only.** Setup installs a host-wide Xenopsd launcher with a per-VM UUID check. The first installation runs `xe-toolstack-restart`. Schedule a maintenance window, finish backups and migrations first, and expect XO Lite to disconnect briefly. A broken launcher can affect new VM starts on that host. Keep a separate management shell available. Read [how it works and how to roll back](DESIGN.md) before running it.

Run **one** of the commands below as root over SSH or at the local console of the **XCP-ng 8.3 host that will run the guest**. Each verifies a pinned script before executing it. Review the script first. You need outbound HTTPS to GitHub, 1 GiB of guest RAM and space on an attached virtual disk SR. No clone or compiler is required.

| Boot method | Selection | Disks after installation |
| --- | --- | --- |
| [Per-VM Xen firmware](FIRMWARE.md) | Default. After confirmation, setup downloads and verifies the firmware archive and image, stages the file beside the vendor firmware, and sets `platform:ovmf-override`. A verified existing file is reused. | One system disk and an empty DVD drive. |
| [EFI helper](FIRMWARE.md#how-setup-chooses-the-boot-method) | Automatic when the pool filters platform keys or the Xen loader lacks the expected override support. Append `--efi-helper` to request it explicitly. | System disk, read-only 8 MiB helper and an empty DVD drive. |

Both methods need the AHCI launcher. An ambiguous check, failed download or bad digest stops setup. The script leaves existing VMs and vendor firmware intact.

## Quick start

**Fresh ISO install.** The script verifies the latest upstream hybrid ISO, registers it in the selected ISO library, creates a new VM and starts its installer. You choose when to partition the disk in the guest.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/6b3e99fdd494f759a1e954200fe8b40433c5ef89/zealous.sh -o zealous.sh && echo '8b7e2dea1b5a6c844419100c8c7958537bdbf5b1e141ed26bc72c478d6701054  zealous.sh' | sha256sum -c - && bash zealous.sh
```

The command downloads a [pinned script](https://github.com/closure-labs/zealous/blob/6b3e99fdd494f759a1e954200fe8b40433c5ef89/zealous.sh) to a private directory, verifies its SHA-256, and runs it with your terminal available for prompts. Review the script before granting root access. The pin covers the installer script. ZealOS itself comes from the rolling upstream release. Save the printed script path and VM UUID for the finish step.

1. Review the selected storage. If you need to choose by SR name, follow [storage selection](#storage-selection) below. To preview without provisioning, append `--check` to the one-liner.
2. At **System VDI size in GiB**, press **Enter** for **2 GiB** or enter a different whole number. Type **YES** at the separate provisioning prompt.
3. Open the printed XO Lite console link and [continue in the guest](#continue-in-xo-lite). Skip the other setup examples once the VM is running.

## Latest automated XVA

[GitHub Actions](https://github.com/closure-labs/zealous/actions/workflows/zealos-xva.yml) checks for a new upstream ISO each day. Packer installs it on a clean 2 GiB disk, packages the VM and boots the disk restored from the XVA in QEMU with the DVD empty. Only a build that passes the disk and guest checks can appear in [Releases](https://github.com/closure-labs/zealous/releases). A failed build leaves the previous working download available.

Run this on the target XCP-ng host. It selects the newest published `xva-auto-…` release. It shows the tag, URL and GitHub asset SHA-256 before confirmation, verifies the downloaded XVA, prepares the firmware and launcher, registers the new VM UUID and starts the guest through `xe`. Append `--disk-sr "<disk SR label>"` to choose the destination. No ISO SR is needed.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/6b3e99fdd494f759a1e954200fe8b40433c5ef89/zealous.sh -o zealous.sh && echo '8b7e2dea1b5a6c844419100c8c7958537bdbf5b1e141ed26bc72c478d6701054  zealous.sh' | sha256sum -c - && bash zealous.sh --import-xva latest
```

After **YES**, open the XO Lite link and check `DriveRep;` at `C:/Home`. Skip the installer and `--finish`. The script is pinned, while the XVA follows GitHub releases. This trusts the repository release publisher and GitHub's asset metadata. Use the next command if you need a fixed appliance digest. See [build and publication](BUILD.md) for the validation scope, manual runs and local rebuilds.

## Import the installed XVA

**Pinned ZealOS 2.03.122.** This alternative downloads the [native XVA](https://github.com/closure-labs/zealous/releases/tag/zealos-2.03.122-xva1), verifies the appliance, imports it through `xe vm-import` and prepares the host for its new VM UUID. The VM has one vCPU, 1 GiB RAM, a fixed 2 GiB system disk, an empty DVD drive and no NIC. It needs no ISO SR. Append `--disk-sr "<disk SR label>"` to choose storage by name.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/6b3e99fdd494f759a1e954200fe8b40433c5ef89/zealous.sh -o zealous.sh && echo '8b7e2dea1b5a6c844419100c8c7958537bdbf5b1e141ed26bc72c478d6701054  zealous.sh' | sha256sum -c - && bash zealous.sh --import-xva release
```

Type **YES** after reviewing the host, disk SR and boot method. Open the printed console, let Limine start C and run `DriveRep;` at `C:/Home`. Skip the ISO prompts and `--finish`. A plain XVA import preserves the firmware **filename**. The launcher, VM UUID marker and firmware file live on the host. See [local files, manual native import and rebuilding](XVA.md) for details.

## Launcher only

To prepare a host **without downloading an ISO, creating a guest or opting in any VM**, use this alternative. It still asks before installing the host launcher and restarting the toolstack. Repeating it with identical files skips the restart. It refuses conflicting launchers.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/6b3e99fdd494f759a1e954200fe8b40433c5ef89/zealous.sh -o zealous.sh && echo '8b7e2dea1b5a6c844419100c8c7958537bdbf5b1e141ed26bc72c478d6701054  zealous.sh' | sha256sum -c - && bash zealous.sh --launcher-only
```

For additional hosts, follow the [pool cold-start checklist](DESIGN.md#pool-cold-starts). This command only prepares the current host. It does not modify other pool members.

## System disk size

For a fresh ISO installation, **2 GiB** was verified through installation and cold boot. The [ZealOS installation guide](https://zeal-operating-system.github.io/Doc/Install.DD.html) recommends a couple of gigabytes. Its [VM installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC#L268-L336) divides the disk roughly equally between C and D and installs to both. The default gives each about 1 GiB. For example, request 8 GiB to give each about 4 GiB.

- `--disk-gib 8` sets the new system VDI to 8 GiB and skips only the size prompt. It never resizes an existing disk. The optional read-only EFI helper stays at 8 MiB.
- The accepted input is 1–2040 whole GiB, without a unit suffix. Only 2 GiB was tested end to end. The upper guard follows the [XCP-ng VHD limit](https://docs.xcp-ng.org/installation/requirements/#storage). Check free space, quotas and the SR's own limits before provisioning.
- `--check` and `--yes` use 2 GiB unless you supply `--disk-gib`. Only `--yes` approves changes automatically. Neither flag answers guest prompts or approves a forced shutdown.

## Storage selection

ISO installation requires the stock **Other install media** template and room for the ISO, VDI, storage overhead and any helper. The quick start leaves you in the download directory. From there, run `bash zealous.sh --list-srs` to see names and UUIDs. If you prefer to inspect the code first, use the quick-start line with its final `bash zealous.sh` replaced by `less zealous.sh`.

Use the **exact SR names** from the listing, with quotes around spaces. Replace the angle-bracketed placeholders with your own labels. UUIDs also work. Run the check first, review the host, both SRs and the download URL, then run the same command without `--check`.

```bash
bash zealous.sh --check --disk-gib 8 --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
bash zealous.sh --disk-gib 8 --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
```

Alternatively run `bash zealous.sh` for automatic selection. Type **YES** when asked. Keep the VM UUID and console URL it prints.

| Setting | Selection rule |
| --- | --- |
| ISO library | XCP-ng has no separate pool-wide default ISO setting. Zealous selects the sole attached shared ISO SR, excluding guest tools. With no shared candidate it considers attached local ISO libraries. |
| System and helper disks | Use the pool's default virtual disk SR. If unset, choose the sole attached shared user SR, then consider local user SRs if none are shared. |
| Multiple matches | Pass an exact label. If the same label matches multiple attached SRs of the requested type, use one of the listed UUIDs. |
| Read-only ISO share | A matching, verified ISO can be reused. Otherwise upload the exact file indicated by the script through an authorized writable path and rerun, or choose `--local-iso`. The script never remounts a share. |

The check does not write to an SR or reserve space. Actual setup stages a hidden file and verifies its size and GitHub digest before publishing and rescanning. A conflicting file is left untouched. For a host-local library and a custom VM name, use the following command instead of the shared-library example.

```bash
bash zealous.sh --local-iso --disk-sr "<disk SR label>" --name "<new VM name>"
```

This creates or reuses a local ISO SR at `/var/opt/zealous-iso`, consuming dom0 disk space. Keep the ISO until installation finishes. The optional `--yes` bypasses the setup confirmation, including the toolstack restart. It never answers guest prompts or approves a forced shutdown.

## Continue in XO Lite

The printed link means XAPI reports the VM running. Check the guest console to verify the installer actually loaded. If disconnected, wait for the host to be live and enabled, log in again and run `bash zealous.sh --resume VM_UUID` with your UUID. This starts a halted, fully configured guest or prints the link for one already running.

Click inside the console. Wait for the ZealOS logo, then press Space if needed.

| Guest prompt | Input |
| --- | --- |
| Install onto hard drive | **Y** |
| Installing inside a virtual machine, if asked | **Y** |
| Upgrade or new installation | **I** |

**The new installation repartitions the first SATA hard disk.** Use only the fresh VM with the supplied layout. Do not attach any other writable disks. The guest should see the chosen system disk on SATA 0 and an ATAPI DVD on SATA 1. It installs to C and D in sequence. Large files can take several minutes. Wait for **Reboot Now**.

## Eject and verify disk boot

Leave the installer at **Reboot Now**. Run the exact finish command printed during setup, replacing the placeholder below with the VM UUID. Type **YES** only when copying and bootloader generation have finished. The script cannot read the guest prompt.

```bash
bash zealous.sh --finish VM_UUID
```

This force-stops that VM, ejects the installer, checks the DVD is empty, and cold-starts it on the same host. Both `--finish` and `--resume` read the saved boot method. Keep slot 0 **unused** for per-VM firmware or **attached read-only** for the helper method. Keep the system disk in slot 1 and empty DVD drive in slot 2.

Reopen the console, dismiss the splash and tips, and look for the installed `C:/Home` shell. Run these commands separately, with capitals and semicolons.

```text
DriveRep;
SATARep;
2+2;
```

Check for C and D, the QEMU disk, and the result 4. The empty DVD probe can take several seconds. If the animated logo returns, move the mouse or press Space to dismiss the screensaver. Start on a [prepared host](DESIGN.md#pool-cold-starts) every time. Host affinity alone does not prevent migration or failover.

## Optional ZealOS guest agent

After verifying the installed system boots from disk, use the [agent ISO and checksums](https://github.com/closure-labs/zealous/releases/tag/agent-v0.1.0) to publish OS identity, memory statistics and a heartbeat to XenStore. The agent runs in a guest terminal and requires no additional host software. For a reliable mount, attach the disc before starting the VM.

Follow the [run, verify and build instructions](agent/README.md). This experimental agent does not supply PV drivers or handle shutdown requests. The provisioning script leaves it optional.

## Troubleshooting and source

See [DESIGN.md](DESIGN.md) for device details, failure modes, manual recovery, verification scope, rebuilding the helper and removal. The source entry point is [setup.sh](setup.sh). In a full checkout it accepts the same options as the standalone file. Use `bash tests/run.sh` on a development machine to check both entry points offline.

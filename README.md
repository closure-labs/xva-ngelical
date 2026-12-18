# Zealous

Install [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) in a new XO-managed VM on XCP-ng 8.3. Zealous verifies the latest hybrid ISO, registers it in an ISO library, creates the VM through `xe` and prints the XO Lite console link. You choose when to partition the disk in the guest.

Choose one boot method before creating the VM. Both use the same AHCI launcher and the same guest installer.

| Boot method | What to prepare | What stays attached after installation |
| --- | --- | --- |
| [Per-VM firmware](FIRMWARE.md) | Stage the verified Xen OVMF file on each eligible host. Pass `--ovmf-override zealous-xen-20261117-3.fc45.fd` when provisioning. | One system disk and an empty DVD drive. No EFI helper disk. |
| [Bundled EFI helper](#quick-start) (default) | Use the one-liner below with stock XCP-ng firmware. | System disk, read-only 8 MiB helper and an empty DVD drive. |

**Experimental lab use only.** Setup installs a host-wide Xenopsd launcher with a per-VM UUID check. The first installation runs `xe-toolstack-restart`. Schedule a maintenance window, finish backups and migrations first, and expect XO Lite to disconnect briefly. A broken launcher can affect new VM starts on that host. Keep a separate management shell available. Read [how it works and how to roll back](DESIGN.md) before running it.

## Quick start

Run as root over SSH or at the local console of the **XCP-ng 8.3 host that will run the guest**. On a pool, choose the target host before starting. The full command below installs the launcher, imports the latest ZealOS hybrid ISO, provisions the VM and prints its console URL. **No clone or compiler is required.**

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/ef683b8f4578a3eded6a69f167c17b4621e27bf7/zealous.sh -o zealous.sh && echo '789e365bc521679ee7658dc0b28eac9eab9411e75b9cf06488cc4f6990c1b76f  zealous.sh' | sha256sum -c - && bash zealous.sh
```

The command downloads a [pinned script](https://github.com/closure-labs/zealous/blob/ef683b8f4578a3eded6a69f167c17b4621e27bf7/zealous.sh) to a private directory, verifies its SHA-256, and runs it with your terminal available for prompts. Review the script before granting root access. The pin covers the installer script. ZealOS itself comes from the rolling upstream release. Save the printed script path and VM UUID for the finish step.

1. Review the selected storage. If you need to choose by SR name, follow [storage selection](#storage-selection) below. To preview without provisioning, append `--check` to the one-liner.
2. At **System VDI size in GiB**, press **Enter** for **2 GiB** or enter a different whole number. Type **YES** at the separate provisioning prompt.
3. Open the printed XO Lite console link and [continue in the guest](#continue-in-xo-lite). Skip the other setup examples once the VM is running.

### Launcher only

To prepare a host **without downloading an ISO, creating a guest or opting in any VM**, use this alternative. It still asks before installing the host launcher and restarting the toolstack. Repeating it with identical files skips the restart. It refuses conflicting launchers.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/ef683b8f4578a3eded6a69f167c17b4621e27bf7/zealous.sh -o zealous.sh && echo '789e365bc521679ee7658dc0b28eac9eab9411e75b9cf06488cc4f6990c1b76f  zealous.sh' | sha256sum -c - && bash zealous.sh --launcher-only
```

For additional hosts, follow the [pool cold-start checklist](DESIGN.md#pool-cold-starts). This command only prepares the current host. It does not modify other pool members.

## System disk size

**2 GiB** was verified through installation and cold boot. The [ZealOS installation guide](https://zeal-operating-system.github.io/Doc/Install.DD.html) recommends a couple of gigabytes. Its [VM installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC#L268-L336) divides the disk roughly equally between C and D and installs to both. The default gives each about 1 GiB. For example, request 8 GiB to give each about 4 GiB.

- `--disk-gib 8` sets the new system VDI to 8 GiB and skips only the size prompt. It never resizes an existing disk. The optional read-only EFI helper stays at 8 MiB.
- The accepted input is 1–2040 whole GiB, without a unit suffix. This is an input range, not a guarantee of guest compatibility. Only 2 GiB was tested end to end. The upper guard follows the [XCP-ng VHD limit](https://docs.xcp-ng.org/installation/requirements/#storage). Check free space, quotas and the SR's own limits before provisioning.
- `--check` and `--yes` use 2 GiB unless you supply `--disk-gib`. Only `--yes` approves changes automatically. Neither flag answers guest prompts or approves a forced shutdown.

## Storage selection

You need outbound HTTPS to GitHub, the stock **Other install media** template, 1 GiB of guest RAM and space for the selected disk, optional helper, storage overhead and ISO. The quick start leaves you in the download directory. From there, run `bash zealous.sh --list-srs` to see names and UUIDs. If you prefer to inspect the code first, use the quick-start line with its final `bash zealous.sh` replaced by `less zealous.sh`.

**Using per-VM firmware?** Append `--ovmf-override zealous-xen-20261117-3.fc45.fd` to every preflight and new VM command in this section, including automatic selection and `--local-iso`. Omitting it creates a helper disk during setup.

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

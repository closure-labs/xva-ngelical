# Genesis · Install ZealOS from ISO

Use this route to choose the system disk size, run the installer yourself or try a new upstream ISO before its XVA is ready. For a ready-to-boot VM, take [the short service](README.md#quick-start).

> [!WARNING]
> **Experimental lab use only.** The first install sets a host-wide Xenopsd launcher and runs `xe-toolstack-restart`. Management sessions can disconnect and a broken launcher can affect other VM starts. Finish backups, exports and migrations first. Keep a separate management shell open and review [rollback](DESIGN.md#disable-or-remove).

## Prepare the host

Run this as root on the target XCP-ng 8.3 host with Python 3. It runs [anoint from main](DESIGN.md#running-from-github) and selects the latest official ZealOS ISO. If you already have the script, use `./anoint --iso`.

```bash
curl -fsSL https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint | bash -s -- --iso
```

- **Preview first.** Append `--check` to see the host, release, [boot method](FIRMWARE.md) and storage before provisioning. The preview cannot test write access, reserve space or verify boot.
- **Choose an earlier gospel.** Append `--gospel REF` to the ISO command. Use an upstream tag, branch or full commit SHA with a [published ISO](BUILD.md#build-options). A branch can move. For a particular appliance instead, use its [XVA release tag](XVA.md#choose-a-release).
- **Name the guest.** If `ZealOS` is taken, setup offers `ZealOS 2`, then `ZealOS 3` and so on, skipping names in use. Press **Enter** to accept or type your own. `--check` previews the suggestion and `--amen` accepts it. An explicit `--name` must be free.
- **Give your blessing.** Review the plan and type **YES**. Save the script path, VM UUID and XO Lite link. The script verifies the ISO size and SHA-256 against GitHub metadata, registers the ISO and starts the installer.

<a name="storage-selection"></a>

## The Sermon on the Mount Point · Storage

You need the stock **Other install media** template, an attached disk SR and an ISO library. Allow space for the ISO, disk, storage overhead and any [EFI helper](FIRMWARE.md#how-setup-chooses-the-boot-method). To see names and UUIDs, replace `--iso` in the command above with `--list-srs`. For the preview, quote the exact labels. Use the options below after `bash -s --` or run a local copy as shown.

```bash
./anoint --iso --check --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
```

Remove `--check` when ready. A UUID also works and resolves duplicate labels.

| Storage | Automatic selection |
| --- | --- |
| Disk | Use the pool default. If unset, select the sole attached shared user SR, then consider local user SRs if none are shared. |
| ISO | XCP-ng has no separate default ISO setting. Use the sole attached shared ISO SR, excluding guest tools. Consider local libraries if none are shared. |
| Read-only ISO share | Reuse the verified ISO if present. Otherwise upload the exact requested file through a writable path and rerun, or choose `--local-iso`. Setup never remounts a share or overwrites a conflicting file. |

For a host-local ISO library, run `./anoint --iso --local-iso`. This creates or reuses `/var/opt/zealous-iso` and consumes dom0 space. Keep the ISO until the installation finishes.

## Set the covenant · Disk and resources

At **System VDI size in GiB**, press **Enter** for the tested **2 GiB** or enter 1–2040 whole GiB without a suffix. The [installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC#L268-L336) divides the disk roughly equally between C and D. Check SR quotas and the [VHD limit](https://docs.xcp-ng.org/installation/requirements/#storage) before choosing a larger size.

| Option | What you get |
| --- | --- |
| `--covenant 8G` or `--disk-gib 8` | Skip the size prompt and give each partition about 4 GiB. Existing disks keep their size. |
| `--commandments 2` | Choose 1–8 vCPUs. The tested default is 1. |
| `--tithe 2G` | Set fixed RAM to 1–16 GiB or 1024–16384 MiB. The tested default is 1 GiB. |
| `--amen`, `--yes` or `-y` | Approve provisioning and the first toolstack restart. The guest prompts and forced shutdown still require your input. |

**Coming from an earlier version?** Bare `./anoint` and `./anoint --check` now select the latest validated XVA. Disk-size and ISO storage options still imply `--iso`, as does an upstream `--gospel REF` other than `latest` or an XVA tag. Add `--iso` to existing ISO automation for clarity.

<a name="continue-in-xo-lite"></a>

## Call and response · XO Lite

> [!CAUTION]
> **A new install repartitions the first SATA disk.** Use only the fresh VM. Confirm the intended disk is on SATA 0 and the DVD on SATA 1. Attach no other writable disks.

Open the printed link, click inside the console and press **Space** if needed. If disconnected, wait until the host is live and enabled, then sign in and use the printed `--resume` command on the original host.

| Installer prompt | Response |
| --- | --- |
| Install onto hard drive | **Y** |
| Installing inside a virtual machine, if asked | **Y** |
| Upgrade or new installation | **I** |

Wait for both C and D. Large files can take several minutes. **Leave Reboot Now unanswered.**

<a name="eject-and-verify-disk-boot"></a>

## Exodus · Eject the ISO

Only at **Reboot Now**, after both copies and bootloader setup have finished, return to the host shell. Copy the printed `--finish` command. It includes the saved script's full path and the new VM's UUID.

This **force-stops the VM** after you type **YES**. The script cannot see the guest prompt. It ejects the ISO, checks the empty tray and cold-starts the guest on the same host. Keep the original slot assignments and the empty DVD drive. Follow the [disk-boot checks](XVA.md#import-and-start) at `C:/Home`.

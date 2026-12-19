# XVA-ngelical

Run [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) on **XCP-ng 8.3**. One command imports the latest validated XVA, prepares the host and starts the VM. ZealOS is already installed. No ISO library or Git clone required.

<a name="latest-automated-xva"></a>
<a name="quick-start"></a>

## The short service · Quick start

> [!WARNING]
> **Experimental. Use a test host.** The first run installs a host-wide Xenopsd launcher and runs `xe-toolstack-restart`. XO Lite may disconnect, and a broken launcher can affect other VM starts. Finish backups and migrations first. Keep a separate shell open and review the [script](anoint) and [rollback steps](DESIGN.md#disable-or-remove).

Run as **root on the host that will run the VM**. You need Python 3, HTTPS access to GitHub, 1 GiB of guest RAM and room for a 2 GiB disk. This runs [the current script from `main`](DESIGN.md#running-from-github).

```bash
curl -fsSL https://raw.githubusercontent.com/closure-labs/xva-ngelical/main/anoint | bash
```

<a name="proof-of-resurrection"></a>
<a name="continue-in-xo-lite"></a>
<a name="eject-and-verify-disk-boot"></a>

1. **Name the guest.** If `ZealOS Appliance` is taken, press **Enter** for the next free name, starting at `ZealOS Appliance 2`, or type your own.
2. **Give your blessing.** Check the host, storage repository (SR) and release. Type **YES**. Save the printed `--resume` command. The script keeps a private copy for recovery.
3. **Open the XO Lite link.** Let Limine boot C. Press **Space** at the spinning logo. At `C:/Home`, type `DriveRep;` and press **Enter**. Look for **C and D on SATA port 0**.

**Lost communion with XO Lite?** Let the host reconnect and sign in again. Use the saved command on the same host to start a configured guest or reopen its console link.

<a name="storage-selection"></a>
<a name="fresh-install"></a>
<a name="launcher-only"></a>

## A different rite?

For a preview, change the end of the command to `| bash -s -- --check`. For other options, replace `--check` with your choice below. With a local copy, run `./anoint` followed by the options.

| I want to… | Options |
| --- | --- |
| Choose a specific unused name | `--name "My ZealOS VM"` |
| See storage names or [choose an SR](INSTALL.md#storage-selection) | `--list-srs` or `--disk-sr "SR label"` |
| Choose a tag from [Releases](https://github.com/closure-labs/xva-ngelical/releases) | `--gospel "<XVA tag>"` |
| Import a local copy | `--xva zealos.xva` |
| [Install from ISO](INSTALL.md) with a custom disk | `--iso --covenant 8G` |
| [Prepare the launcher](DESIGN.md#launcher-only) without creating a VM | `--launcher-only` |

Use `--help` for all options. Start the VM only on a [prepared host](DESIGN.md#pool-cold-starts).

[Appliance guide](XVA.md) · [Firmware and EFI fallback](FIRMWARE.md) · [Guest agent](agent/README.md) · [Build with Packer](BUILD.md) · [Troubleshooting](DESIGN.md#failure-and-recovery)

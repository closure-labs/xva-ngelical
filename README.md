# XVA-ngelical

Run [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) on **XCP-ng 8.3**. One command imports the latest validated XVA with ZealOS already installed, prepares the host and starts the VM in Xen Orchestra. No ISO library or Git clone required.

<a name="latest-automated-xva"></a>
<a name="quick-start"></a>

## The short service · Quick start

> [!WARNING]
> **Experimental. Use a test host.** The first run installs a host-wide Xenopsd launcher and runs `xe-toolstack-restart`. XO Lite may disconnect, and a broken launcher can affect other VM starts. Finish backups and migrations first. Keep a separate shell open and review the [script](https://github.com/closure-labs/xva-ngelical/blob/c68d70f9f1bc8e386d46da6c53a908019a40622c/anoint) and [rollback steps](DESIGN.md#disable-or-remove).

Run this as **root on the host that will run the VM**. You need HTTPS access to GitHub, 1 GiB of guest RAM and room for a 2 GiB disk. To preview first, append `--check`.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/c68d70f9f1bc8e386d46da6c53a908019a40622c/anoint -o anoint && echo '3cc084e2896186189fa228a47c499d8281bc079245ed0600da05436f3f5b9f14  anoint' | sha256sum -c - && chmod +x anoint && ./anoint
```

<a name="proof-of-resurrection"></a>
<a name="continue-in-xo-lite"></a>
<a name="eject-and-verify-disk-boot"></a>

1. **Give your blessing.** Check the host, disk storage repository (SR) and release. Type **YES**. Save the printed VM UUID and script path.
2. **Open the XO Lite link.** Let Limine boot C. Press **Space** if you see the spinning logo.
3. At `C:/Home`, type `DriveRep;` and press **Enter**. Look for **C and D on SATA port 0**. Leave the DVD empty. You're ready.

**Lost communion with XO Lite?** Wait for the host to come back, then sign in again. If setup already printed a resume command, use it on the same host. It starts a halted guest or prints the console link for one already running.

<a name="storage-selection"></a>
<a name="fresh-install"></a>
<a name="launcher-only"></a>

## A different rite?

Append one of these options to the command above **before** running it. If you already have the script, run `./anoint` with the same option.

| I want to… | Add |
| --- | --- |
| Preview without making changes | `--check` |
| See storage names or [choose an SR](INSTALL.md#storage-selection) | `--list-srs` or `--disk-sr "SR label"` |
| Choose a tag from [Releases](https://github.com/closure-labs/xva-ngelical/releases) | `--gospel "<XVA tag>"` |
| Import a local copy | `--xva zealos.xva` |
| [Install from ISO](INSTALL.md) with a custom disk | `--iso --covenant 8G` |
| [Prepare the launcher](DESIGN.md#launcher-only) without creating a VM | `--launcher-only` |

Use `./anoint --help` for all options. Start the VM only on a [prepared host](DESIGN.md#pool-cold-starts).

[Appliance guide](XVA.md) · [Firmware and EFI fallback](FIRMWARE.md) · [Guest agent](agent/README.md) · [Build with Packer](BUILD.md) · [Troubleshooting](DESIGN.md#failure-and-recovery)

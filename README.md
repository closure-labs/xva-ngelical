# Zealous

Install [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) in a new XCP-ng 8.3 VM. One Bash script fetches the latest hybrid ISO, checks its SHA-256, registers it in an ISO library, creates both virtual disks, starts the VM and prints its XO Lite console link. You make the partitioning decision in the guest.

**Experimental lab use only.** Setup installs a host-wide Xenopsd launcher with a per-VM UUID check. The first installation runs `xe-toolstack-restart`. Schedule a maintenance window, finish backups and migrations first, and expect XO Lite to disconnect briefly. A broken launcher can affect new VM starts on that host. Keep a separate management shell available. Read [how it works and how to roll back](DESIGN.md) before running it.

## 1. Choose the host

Run as root in **dom0 on the XCP-ng 8.3 host that will run this guest**. Use SSH or its local console. The pool master works if it is also the target host. You need outbound HTTPS to GitHub, the stock **Other install media** template, 1 GiB of guest RAM, at least 2 GiB plus storage overhead for two disks, and space for the ISO. No compiler or Git installation is needed on the host.

Download [zealous.sh](zealous.sh) into a private working directory and review it. This file includes the launcher, release parser and compressed EFI disk. The ISO comes from the official release at runtime. For repeatable deployments replace `main` in the URL with a reviewed commit SHA.

```bash
workdir=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$workdir" || exit 1
echo "Save this working directory for the finish step: $workdir"
curl -fLsS https://raw.githubusercontent.com/closure-labs/zealous/main/zealous.sh -o zealous.sh
less zealous.sh
bash zealous.sh --list-srs
```

## 2. Pick storage and start setup

Use the **exact SR names** from the listing, with quotes around spaces. Replace the angle-bracketed placeholders with your own labels. UUIDs also work. Run the check first, review the host, both SRs and the download URL, then run the same command without `--check`.

```bash
bash zealous.sh --check --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
bash zealous.sh --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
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

## 3. Continue in XO Lite

The printed link means XAPI reports the VM running. Check the guest console to verify the installer actually loaded. If disconnected, wait for the host to be live and enabled, log in again and run `bash zealous.sh --resume VM_UUID` with your UUID. This starts a halted, fully configured guest or prints the link for one already running.

Click inside the console. Wait for the ZealOS logo, then press Space if needed.

| Guest prompt | Input |
| --- | --- |
| Install onto hard drive | **Y** |
| Installing inside a virtual machine, if asked | **Y** |
| Upgrade or new installation | **I** |

**The new installation repartitions the first SATA hard disk.** Use only the fresh VM with the supplied layout. Do not attach any other writable disks. The guest should see a 2 GiB disk on SATA 0 and an ATAPI DVD on SATA 1. It installs to C and D in sequence. Large files can take several minutes. Wait for **Reboot Now**.

## 4. Eject and verify disk boot

Leave the installer at **Reboot Now**. Run the exact finish command printed during setup, replacing the placeholder below with the VM UUID. Type **YES** only when copying and bootloader generation have finished. The script cannot read the guest prompt.

```bash
bash zealous.sh --finish VM_UUID
```

This force-stops that VM, ejects the installer, checks the DVD is empty, and cold-starts it on the same host. **Keep the read-only helper in slot 0** on every boot. Leave the empty DVD drive in slot 2. Reopen the console, dismiss the splash and tips, and look for the installed shell instead of the installation question. Run these commands separately, with capitals and semicolons.

```text
DriveRep;
SATARep;
2+2;
```

Check for C and D, the QEMU disk, and the result 4. The empty DVD probe can take several seconds. If the animated logo returns, move the mouse or press Space to dismiss the screensaver. A disk-only start still needs the helper. Start on the configured host every time. Host affinity alone does not prevent migration or failover.

## Troubleshooting and source

See [DESIGN.md](DESIGN.md) for device details, failure modes, manual recovery, verification scope, rebuilding the helper and removal. The source entry point is [setup.sh](setup.sh). In a full checkout it accepts the same options as the standalone file. Use `bash tests/run.sh` on a development machine to check both entry points offline.

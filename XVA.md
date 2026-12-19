# Anoint a ZealOS appliance on XCP-ng 8.3

[One-line setup](README.md#quick-start) · [Releases](https://github.com/closure-labs/xva-ngelical/releases) · [Build your own](BUILD.md)

**The short service** takes you straight to `C:/Home`. Follow the one-line setup or run `./anoint` if you already have the script. ZealOS is installed on the disk. Leave the DVD empty and skip the installer and `--finish`.

The appliance comes with one vCPU, 1 GiB of fixed RAM, a 2 GiB disk with C and D, and no network adapter. It uses UEFI with Secure Boot off. The [guest agent](agent/README.md) is optional. For a different disk size, choose a [fresh ISO install](INSTALL.md).

> [!WARNING]
> **Experimental lab use only.** The first installation changes the host-wide Xenopsd launcher and runs `xe-toolstack-restart`. Management sessions can drop and a broken launcher can affect other VM starts. Finish backups, exports and migrations, open a separate management shell and review [rollback](DESIGN.md#disable-or-remove) before your maintenance window.

<a name="choose-a-release"></a>

## Choose a release · The gospel according to GitHub

Run as root on the **XCP-ng host that will run the guest**. You need Python 3 and HTTPS access to GitHub for release metadata, even with a local XVA. The examples use a local script. For the [one-liner from GitHub](DESIGN.md#running-from-github), put the same options after `bash -s --`.

| Your choice | Command |
| --- | --- |
| Preview the latest appliance and destination | `./anoint --check` |
| Import the latest validated build | `./anoint` or `./anoint --xva latest` |
| Import a specific published build | `./anoint --gospel "<XVA tag>"` |
| Use a local copy of the latest build | `./anoint --xva ./zealos.xva` |
| Use a local copy of an older build | `./anoint --xva ./zealos.xva --gospel "<XVA tag>"` |

**Latest** means the newest published automated XVA. Drafts, prereleases, firmware and agent releases are outside this congregation. A newer upstream ISO may still be undergoing [Ascension](BUILD.md). Use `./anoint --iso` for the latest upstream installer or `./anoint --iso --gospel REF` for an [upstream revision with a published ISO](BUILD.md#build-options).

**To return to an earlier edition**, copy its full tag from [Releases](https://github.com/closure-labs/xva-ngelical/releases). Automated tags start with `xva-auto-` followed by the ISO's 64 lowercase SHA-256 digits. Older appliance tags use `zealos-X.Y.Z-xvaN`. Use the exact tag even if you renamed the file. A missing release or failed check stops the import. Setup never silently switches to another edition.

The release must have one uploaded XVA with a valid filename, repository URL, byte count and SHA-256. The publisher and GitHub supply both the artifact and its expected digest. For an independent disk check, see [Verify or rebuild](#verify-or-rebuild-the-appliance).

<a name="import-and-start"></a>

## Import and start · First boot

1. **Choose a home.** Run `./anoint --list-srs` to see storage repositories (SRs). Use the pool default if available or append `--disk-sr "<disk SR label>"`. Use a UUID if SR names collide. Allow space on dom0 for a temporary copy of the XVA and on the SR for the 2 GiB disk plus overhead. No ISO library or template is required.
2. **Name the guest.** If `ZealOS Appliance` is taken, press **Enter** for the first free numbered name, starting at `ZealOS Appliance 2`, or type a different name. `--check` previews the suggestion. `--amen` accepts it and approves provisioning. Use `--name "<new VM name>"` to require an exact name. Setup stops if that name is taken.
3. **Give your blessing.** Review the host, name, disk SR, release, digest and boot method. Type **YES** to proceed. Setup checks the size and SHA-256, prepares the [firmware](FIRMWARE.md) and runs `xe vm-import`. It verifies the halted VM's disk and DVD, sets host affinity, registers the new UUID with the AHCI launcher and starts the VM. Save the printed `--resume` command.
4. **Check the console.** Open the printed XO Lite link and let Limine boot C. A brief ATAPI capacity warning or delay can occur when ZealOS checks the empty DVD. Press **Space** to dismiss the spinning logo. At `C:/Home`, enter the following commands separately. Type directly with **Shift** if the console clipboard drops capitals.

```text
DriveRep;
SATARep;
6*7;
```

Expect C and D on the hard disk at SATA port 0, a DVD at port 1 and the answer **42**.

**Lost communion with XO Lite?** Wait for the host to report live and enabled, then sign back in. For a fully configured guest, run the printed `--resume` command on the original host to start it or print its console link. If the import stopped partway through, inspect the [partial VM and disks](DESIGN.md#failure-and-recovery) before retrying.

### What travels with the flock?

The XVA carries the installed disk, VM settings and firmware **filename**. Each [eligible host](DESIGN.md#pool-cold-starts) needs the launcher, the guest's UUID marker and, for per-VM firmware, the matching local firmware file. Affinity alone cannot guarantee placement.

If the pool filters platform keys or the loader lacks override support, setup uses stock firmware, clears the imported override and attaches the read-only 8 MiB EFI helper in slot 0. Append `--efi-helper` to choose this path explicitly. Download and verification errors stop setup.

<a name="native-import-by-hand"></a>

## Native import by hand · The long service

Use this **alternative** only if you manage host registration yourself. The steps below require per-VM firmware. If you've already used the automatic import, stop here. Repeating the import creates another VM.

1. Prepare the host during the maintenance window. Run `./anoint --firmware-only` followed by `./anoint --launcher-only`. Stop if either fails. The XVA itself cannot install either component.
2. Download the XVA from your chosen release into a private directory and save it there as `zealos.xva`. Set `xva_sha` to the **XVA asset's** 64-digit SHA-256 from GitHub. The digest in the automated release tag belongs to the **ISO**. Set `sr` to the disk SR UUID from `./anoint --list-srs`. Run this in Bash from the download directory. Keep the new VM halted and record its new UUID.

   ```bash
   unset vm
   image="$PWD/zealos.xva"
   [[ ${xva_sha:-} =~ ^[0-9a-f]{64}$ && -f $image && ! -L $image ]] &&
     printf '%s  %s\n' "$xva_sha" "$image" | sha256sum -c - &&
     vm=$(xe vm-import filename="$image" sr-uuid="${sr:?set sr first}") &&
     echo "$vm"
   ```

3. Check the returned UUID, halted state, UEFI, `qemu-upstream-compat` and the [staged firmware filename](FIRMWARE.md#4-verify-the-cold-start) in `ovmf-override`. Expect only a writable disk in slot 1 and an empty read-only CD drive in slot 2. **Stop if anything differs.**

   ```bash
   xe vm-list uuid="${vm:?}" params=uuid,name-label,power-state,HVM-boot-params,platform
   xe vbd-list vm-uuid="$vm" params=userdevice,type,mode,empty,vdi-uuid
   ```

4. Register only this new VM on the prepared host. The following block refuses an existing marker, sets affinity and starts the guest on this host.

   ```bash
   (
     set -eu
     . /etc/xensource-inventory
     [[ $vm =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]]
     [[ $(xe vm-list uuid="$vm" is-control-domain=false is-a-template=false is-a-snapshot=false power-state=halted --minimal) == "$vm" ]]
     marker=/etc/zealous/vms/$vm
     [[ ! -e $marker && ! -L $marker ]]
     umask 022
     (set -C; : > "$marker")
     xe vm-param-set uuid="$vm" affinity="$INSTALLATION_UUID"
     xe vm-start uuid="$vm" on="$INSTALLATION_UUID"
   )
   ```

Check the [firmware and cold start](FIRMWARE.md#4-verify-the-cold-start) and use the [guest console checks](#import-and-start). Manual import creates no local `.devices` record. Use XO or `xe` on a prepared host for subsequent starts.

<a name="what-was-tested"></a>

## Testimony from XCP-ng 8.3

- **Automated XVA.** An imported release reached the ZealOS shell with per-VM firmware, one 2 GiB disk and an empty DVD. After a full power-off, **Start** in XO Lite booted C again. The shell read back a test file, returned 42 for `6*7;` and listed both FAT32 partitions. The test file was removed.
- **Native import.** An export and re-import through `xe` preserved the firmware filename and assigned a new UUID. The Xen loader log confirmed the selected OVMF file on two disk boots.
- **EFI helper.** A separate import with `--efi-helper` cleared the override. Xen loaded stock firmware and the helper reported `ZealOS SATA ready`. Two cold starts reached the desktop with the DVD empty. Automatic fallback conditions were tested offline. See [test scope](DESIGN.md#what-was-tested).

### What happened in the OVA tests?

A firmware-only tar named `.ova` and two OVF appliances with blank VMDKs all produced premature end-of-file errors from `xe vm-import` on the tested host. One OVF included a firmware file and override property. A local test of the [XO importer](https://github.com/vatesfr/xen-orchestra/blob/fc9e1008adfc4cbd771311d1fa6369379bd9ceac/packages/xo-server/src/xapi/index.mjs#L774-L888) with a simulated XAPI endpoint produced the same devices, platform settings and disk contents for both OVFs. Neither staged firmware. The test covered the importer code only. See [XCP-ng import formats](https://docs.xcp-ng.org/vms/import-export/#formats).

<a name="verify-or-rebuild-the-appliance"></a>

## Verify or rebuild the appliance · The order of Packer

Use [Packer and GitHub Actions](BUILD.md) for a complete build. For an existing automated release, download its XVA, `BUILD.json`, `SHA256SUMS` and `NOTICES.txt` together. The [verification guide](BUILD.md#verify-a-published-build) shows how to check the files, restore the disk, inspect both partitions and boot a disposable overlay. Compare each image to its own manifest. Timestamps and generated binaries can differ between installs.

For a low-level rebuild on a Linux workstation, use Python 3.10+ and libxxhash. Start with a new zero-filled 2 GiB raw disk and the verified ISO. Configure QEMU with Q35, x86-64 UEFI, one CPU, 1 GiB RAM, standard VGA with 16 MiB and no NIC. Attach only the disk on SATA 0 and the read-only ISO on SATA 1. Complete a [fresh installation](INSTALL.md#continue-in-xo-lite) and quit QEMU at **Reboot Now** before the first installed boot.

Set `version` to the ZealOS version from the matching source revision and `disk_sha` to the independently recorded SHA-256 of the clean raw image. From the checkout, use a new output path.

```bash
python3 tools/audit-disk.py --disk system.img --version "${version:?set version first}" &&
  python3 tools/build-xva.py --raw system.img --version "$version" \
    --disk-sha256 "${disk_sha:?set disk_sha first}" --output fresh.xva
```

The [builder](tools/build-xva.py) writes a compressed XVA with `ova.xml`, sparse 1 MiB disk blocks and XXH64 records. It preserves every guest sector, including unused space. **Never publish a used disk or raw host export.** Keep the clean image read-only, test a restored copy, verify the import and distribute the matching ZealOS and Limine notices with the appliance. [Firmware has separate notices](FIRMWARE.md#origin-and-license-notices).

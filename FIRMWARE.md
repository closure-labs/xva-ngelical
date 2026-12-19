<a name="per-vm-xen-firmware-on-xcp-ng-83"></a>

# The first rite · Per-VM Xen firmware on XCP-ng 8.3

**You can usually skip manual firmware staging.** During the [XVA quick start](README.md#quick-start) or a [fresh ISO installation](INSTALL.md), `anoint` stages Xen OVMF on supported hosts. The firmware initializes the SATA ports so the VM needs just one system disk and a DVD drive. The fallback rite uses an EFI helper disk. Both need the XVA-ngelical AHCI launcher.

This experimental setup uses third-party firmware. **Keep Secure Boot off for this guest.** For another host in the pool, go straight to [staging](#2-stage-one-file-on-the-target-host). To check a running guest, skip to [cold-start verification](#4-verify-the-cold-start).

**[Verified on XCP-ng 8.3](DESIGN.md#what-was-tested)** with ZealOS 2.03.122, a 2 GiB system disk and the exact Fedora image below. The guest installed to C and D, booted from disk twice with the DVD empty and retained a test file across a cold start. The installer can spend several minutes copying a single file on each partition.

<a name="how-setup-chooses-the-boot-method"></a>

## A question of discernment · Choosing the boot method

[XCP-ng's firmware loader](https://github.com/xcp-ng-rpms/xen/blob/8.3/SOURCES/xenguest.patch#L1752-L1847) accepts a filename beside the default OVMF image and refuses symlinks. Setup checks the pool's `platform_filter` restriction through XAPI and looks for both `platform/ovmf-override` and `/usr/share/edk2/OVMF-release.fd` in the installed `/usr/libexec/xen/bin/xenguest`. This is a preliminary compatibility check. [Verify the actual boot](#4-verify-the-cold-start) in XO.

| Choice | What happens on a new VM or XVA import |
| --- | --- |
| Default | With `platform_filter=false` and both strings present, setup selects the pinned Xen firmware. If the pool filters platform keys or the loader lacks either string, setup prints `EFI helper fallback` with the reason and adds an 8 MiB EFI helper disk in slot 0 using stock firmware. |
| `--efi-helper` | Always use the stock firmware and EFI helper disk. Skip the override check and firmware download. |
| `--ovmf-override zealous-xen-20261117-3.fc45.fd` | Require the tested image. Download it if missing. Stop if the override is unavailable. |
| `--ovmf-override FILENAME` with another filename | Require a file already staged in `/usr/share/edk2`. Supply a simple filename without a path. Verify the displayed SHA-256 against a trusted source before confirming. Setup records the digest for later checks. |

Choose at most one boot flag. For an ISO installation, `./anoint --iso --check` previews the decision without downloading or staging firmware. The script stops on an uncertain compatibility result, download failure or failed integrity check. Existing VMs retain their original boot layout.

<a name="what-setup-downloads"></a>

## The three seals · Downloads and checksums

Each file has its own SHA-256. The first belongs to the original Fedora RPM for workstation checks. The host uses the last two.

After confirmation, `anoint` fetches the [firmware archive](https://github.com/closure-labs/xva-ngelical/releases/download/firmware-20261117-3.fc45/zealous-xen-20261117-3.fc45.tar.gz) over HTTPS if the tested file is missing. It verifies the archive, extracts just the named `.fd` into a private directory, checks its digest and publishes it under `/usr/share/edk2` with mode 0644. It verifies the installed file again. Setup reuses an existing verified copy and never overwrites a file. Vendor firmware stays in place.

| Artifact | SHA-256 |
| --- | --- |
| `edk2-ovmf-xen-20261117-3.fc45.noarch.rpm` | `cfcbd0dd7f2a924322b6950a7c4f182f6de655ab91febf791236b373f0c87e53` |
| `zealous-xen-20261117-3.fc45.tar.gz` | `ee4fdd108b2c1cf5218fb09ac67cc145926e02a0f09f2d64c15a29ea62bd6e55` |
| `zealous-xen-20261117-3.fc45.fd` (4 MiB) | `2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da` |

## 1. Extract and verify on a workstation

This optional step lets you trace the firmware back to the original Fedora package or prepare a host without access to GitHub. For automatic staging alone, skip to [step 2](#2-stage-one-file-on-the-target-host).

Use a Linux workstation with Bash, GNU coreutils, curl and a zstd-capable `bsdtar` (provided by `libarchive-tools` on Debian and Ubuntu). No root access is required. Keep the Fedora RPM off dom0. From a checkout, run `bash tools/fetch-xen-ovmf.sh`. Without a checkout, run this pinned command in a fresh directory.

```bash
curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/c68d70f9f1bc8e386d46da6c53a908019a40622c/tools/fetch-xen-ovmf.sh -o fetch-xen-ovmf.sh && echo '2ca24ff1f6fb1443196f9fadf8c53636cd6a85345a20eb46a284588523d361e8  fetch-xen-ovmf.sh' | sha256sum -c - && bash fetch-xen-ovmf.sh
```

Check the extracted files before copying.

```bash
(cd zealous-xen-20261117-3.fc45 && sha256sum -c SHA256SUMS)
```

The script fetches the signed [Fedora 45 Xen build from Koji](https://kojipkgs.fedoraproject.org/packages/edk2/20261117/3.fc45/data/signed/f577861e/noarch/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm) with a [Fedora updates mirror](https://dl.fedoraproject.org/pub/fedora/linux/updates/45/Everything/x86_64/Packages/e/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm) as fallback. It verifies the pinned RPM digest before extracting `./usr/share/edk2/xen/OVMF.fd`, checks the image digest and retains the RPM and its license files. It refuses to replace an existing output directory. For offline extraction, give the script the local RPM path as its sole argument.

The script checks hashes. For an independent signature check, use a workstation whose RPM keyring trusts the [Fedora 45 signing key](https://fedoraproject.org/en/security/) with fingerprint `4F50 A611 4CD5 C697 6A7F 1179 655A 4B02 F577 861E`. Run `rpmkeys --checksig --verbose zealous-xen-20261117-3.fc45/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm` and check that the signature and payload digest pass. If the key is unknown, establish trust in the Fedora signing key before relying on the result.

## 2. Stage one file on the target host

### Automatic staging only

To prepare an additional host or check an existing copy, run this command as root on that host. It verifies the setup script and runs `--firmware-only`. This mode requires override support and asks for confirmation before staging a missing file. It leaves the launcher, VMs and storage repositories untouched and requires no toolstack restart.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/c68d70f9f1bc8e386d46da6c53a908019a40622c/anoint -o anoint && echo '3cc084e2896186189fa228a47c499d8281bc079245ed0600da05436f3f5b9f14  anoint' | sha256sum -c - && chmod +x anoint && ./anoint --firmware-only
```

If the verified script is already present, run `./anoint --firmware-only`. To give your assent in advance, append `--amen` (also `--yes` or `-y`). Check the verified firmware path. Each host needs its own copy. Follow the [pool checklist](DESIGN.md#pool-cold-starts) for the launcher and the VM's host-specific configuration.

### Manual staging from a workstation

Use the file from step 1 if the host cannot fetch the archive. Check that `/usr/share/edk2` is a real directory owned by root, with group and other write permissions disabled.

On the chosen host as root, create a private transfer directory and keep this shell open.

```bash
stage=$(mktemp -d /var/tmp/zealous-fw.XXXXXXXX) && echo "$stage"
```

Transfer only the verified `.fd` to that directory. For example, run the following on the workstation after replacing `TARGET` and the remote path with the correct destination and printed directory.

```bash
scp zealous-xen-20261117-3.fc45/zealous-xen-20261117-3.fc45.fd root@TARGET:/path/to/printed/directory/
```

Back in the host shell, publish the verified file without overwriting anything. The temporary link is removed when the block exits. The firmware remains a regular file with a single link. Keep the vendor OVMF files intact.

```bash
fw=zealous-xen-20261117-3.fc45.fd
digest=2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da
(
    set -eu
    dest=/usr/share/edk2
    tmp=$(mktemp -d "$dest/.zealous.XXXXXXXX")
    trap 'rm -f -- "$tmp/$fw"; rmdir -- "$tmp"' EXIT
    install -o root -g root -m 0644 -- "${stage:?}/$fw" "$tmp/$fw"
    printf '%s  %s\n' "$digest" "$tmp/$fw" | sha256sum -c -
    ln -T -- "$tmp/$fw" "$dest/$fw"
)
```

If the destination already exists, check its hash, owner, mode and link count before deciding to reuse it. Stop if it differs. Run the following checks before provisioning.

```bash
stat -c '%F owner=%U mode=%a links=%h' "/usr/share/edk2/$fw"
printf '%s  %s\n' "$digest" "/usr/share/edk2/$fw" | sha256sum -c -
```

Expect a regular file, root ownership, mode 644, one link and an OK hash. Once verified, remove the redundant transfer copy from the private directory. The firmware file by itself requires no management restart.

## 3. Create a managed VM

Run `./anoint` to [import the latest validated appliance](XVA.md) or follow the [fresh ISO installation guide](INSTALL.md). The first installation of the AHCI launcher runs `xe-toolstack-restart` and can briefly disconnect XO. Use a maintenance window. Setup stops if it finds a conflicting custom launcher.

To require the tested firmware for an ISO installation, use the following commands in the verified script directory. Add the same [storage options](INSTALL.md#storage-selection) to both lines if needed.

```bash
fw=zealous-xen-20261117-3.fc45.fd
./anoint --iso --check --ovmf-override "$fw"
./anoint --iso --ovmf-override "$fw"
```

In firmware mode, setup sets `platform:ovmf-override` through XAPI, leaves slot 0 unused, and attaches the system disk to slot 1 and DVD to slot 2. For an ISO installation, follow [the guest prompts](INSTALL.md#continue-in-xo-lite) and use the printed `--finish` command at **Reboot Now**. The XVA already contains an installed system. Leave the DVD attached with its tray empty for disk boot. Both `--finish` and `--resume` use the saved device and firmware records without downloading firmware or changing layouts.

## 4. Verify the cold start

Seek three witnesses to the boot. First, ask XAPI what it requested. Set `vm` to the new VM's UUID.

```bash
xe vm-param-get uuid="$vm" param-name=platform param-key=ovmf-override
xe vbd-list vm-uuid="$vm" params=userdevice,type,mode,empty
```

Confirm the filename, one disk and an empty CD. Second, ask Xen what it loaded. On the host running the VM, look up its current domain ID. XenStore should print the firmware filename and the loader log should show the full path. Domain IDs can be reused, so also check the timestamp.

```bash
fw=zealous-xen-20261117-3.fc45.fd
domid=$(xe vm-param-get uuid="$vm" param-name=dom-id)
test "$(xenstore-read "/local/domain/$domid/vm")" = "/vm/$vm" && xenstore-read "/local/domain/$domid/platform/ovmf-override"
grep -F "xenguest-$domid-build" /var/log/daemon.log | grep -F "Loaded OVMF from /usr/share/edk2/$fw" | tail -n 1
```

Finally, let the guest testify. Open XO Lite and let Limine boot the default C entry. Dismiss the splash if necessary. Run `DriveRep;` at `C:/Home` to confirm C and D. Enter `2+2;` and check for 4. Type the plus sign directly if the XO clipboard drops it. A stored platform key or running power state alone cannot prove disk boot.

<a name="troubleshooting-and-removal"></a>

## Penance and repair · Troubleshooting and removal

- **Override unavailable.** Keep the pool setting intact. Use the default fallback or choose `--efi-helper` for a new VM. If the restriction query fails or returns an ambiguous result, check XAPI connectivity and the pool restrictions. A missing or unusable loader, stock firmware or firmware directory requires host repair before either boot method can run.
- **Download failed.** Check HTTPS access to GitHub release assets, then retry. For a host without access, use steps 1 and 2 to stage the image manually.
- **Hash, permission or link check failed.** Stop and verify the source and destination against the table above. Check the file with the commands in step 2. Review which VMs depend on an existing file before moving it or repairing permissions. Never substitute a different build under the pinned filename.
- **Boot failed after a host move or update.** Keep the system VDI intact. Restore the exact image and verified launcher on that host, or start the halted VM on a prepared host. Check the filename and digest on every eligible host. Repeat the cold-start checks above.
- **Switching to the helper disk.** Provision a separate VM with `--efi-helper`. Preserve the original VM and disk until you have backed up any needed data and verified the replacement. Removing just the platform key leaves a firmware-mode VM without its port initializer.
- **Retiring a firmware version.** Review `xe vm-list params=uuid,name-label,platform` and check halted guests, templates, snapshots and restore plans. Archive the uniquely named firmware only after nothing depends on it. Leave the vendor firmware and any launcher serving other guests in place. Keep exact copies for disaster recovery.

## Origin and license notices

[Fedora's edk2-ovmf-xen package](https://packages.fedoraproject.org/pkgs/edk2/edk2-ovmf-xen/) builds the Xen variant of [TianoCore EDK II](https://github.com/tianocore/edk2). The XVA-ngelical archive contains Fedora's unchanged `OVMF.fd` under a versioned filename, [NOTICE.txt](tools/OVMF-NOTICE.txt), the four Fedora license files and `SHA256SUMS`. To rebuild it on a workstation from the repository root, run `bash tools/package-xen-ovmf.sh /path/to/verified.rpm` with GNU tar, gzip and the tools from step 1.

Fedora declares `Apache-2.0 AND BSD-2-Clause-Patent AND BSD-4-Clause AND ISC AND LicenseRef-Fedora-Public-Domain` for this package. Preserve the extracted `licenses/` directory and applicable notices with any redistribution.

This product includes software developed by Intel Corporation and its contributors.

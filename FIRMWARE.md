# Per-VM Xen firmware on XCP-ng 8.3

This optional path is for a **new XO-managed VM**. It keeps the Zealous AHCI launcher and replaces the helper disk with a per-VM UEFI image. The VM still needs an empty DVD drive after installation. Existing guests keep their boot layout. This experimental setup uses third-party firmware and requires Secure Boot to remain off for the ZealOS guest.

**[Verified on XCP-ng 8.3](DESIGN.md#what-was-tested)** with ZealOS 2.03.122, a 2 GiB system disk and the exact Fedora image below. The guest installed to C and D, booted from disk twice with the DVD empty and retained a test file across a cold start. The installer can spend several minutes copying a single file on each partition.

[XCP-ng's firmware loader](https://github.com/xcp-ng-rpms/xen/blob/8.3/SOURCES/xenguest.patch#L1752-L1847) accepts a filename beside the default OVMF image and refuses symlinks. A pool that filters platform keys cannot use this procedure. Leave the pool setting alone and use the [helper disk](README.md#quick-start) if the preflight rejects it.

## 1. Extract and verify on a workstation

Use a Linux workstation with Bash, GNU coreutils, curl and a zstd-capable `bsdtar` (provided by `libarchive-tools` on Debian and Ubuntu). No root access is required. Keep the Fedora RPM off dom0. From a checkout, run `bash tools/fetch-xen-ovmf.sh`. Without a checkout, run this pinned command in a fresh directory.

```bash
curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/ef683b8f4578a3eded6a69f167c17b4621e27bf7/tools/fetch-xen-ovmf.sh -o fetch-xen-ovmf.sh && echo '2ca24ff1f6fb1443196f9fadf8c53636cd6a85345a20eb46a284588523d361e8  fetch-xen-ovmf.sh' | sha256sum -c - && bash fetch-xen-ovmf.sh
```

Check the extracted files before copying.

```bash
(cd zealous-xen-20261117-3.fc45 && sha256sum -c SHA256SUMS)
```

The script fetches the signed [Fedora 45 Xen build from Koji](https://kojipkgs.fedoraproject.org/packages/edk2/20261117/3.fc45/data/signed/f577861e/noarch/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm) with a [Fedora updates mirror](https://dl.fedoraproject.org/pub/fedora/linux/updates/45/Everything/x86_64/Packages/e/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm) as fallback. It verifies the pinned RPM digest before extracting `./usr/share/edk2/xen/OVMF.fd`, checks the image digest and retains the RPM and its license files. It refuses to replace an existing output directory. For offline extraction, give the script the local RPM path as its sole argument.

| Artifact | SHA-256 |
| --- | --- |
| `edk2-ovmf-xen-20261117-3.fc45.noarch.rpm` | `cfcbd0dd7f2a924322b6950a7c4f182f6de655ab91febf791236b373f0c87e53` |
| `zealous-xen-20261117-3.fc45.fd` (4 MiB) | `2ad8e592474423bc13054d4204827e7167a7af05a8492f06062b340a99e4b8da` |

The script checks hashes. For an independent signature check, use a workstation whose RPM keyring trusts the [Fedora 45 signing key](https://fedoraproject.org/en/security/) with fingerprint `4F50 A611 4CD5 C697 6A7F 1179 655A 4B02 F577 861E`. Run `rpmkeys --checksig --verbose zealous-xen-20261117-3.fc45/edk2-ovmf-xen-20261117-3.fc45.noarch.rpm` and check that the signature and payload digest pass. An unknown key is not a verified signature.

## 2. Stage one file on the target host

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

Run **one** of the following options as root on the prepared XCP-ng host. The first installation of the AHCI launcher runs `xe-toolstack-restart` and can briefly disconnect XO. Use a maintenance window. An existing custom launcher requires manual review. The script refuses to overwrite it.

**Without a checkout**, paste this one-liner. It downloads and verifies the script before asking for the system disk size and confirmation. Append `--check` for a preview or add [SR labels](README.md#storage-selection) at the end.

```bash
d=$(mktemp -d /var/tmp/zealous.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/zealous/ef683b8f4578a3eded6a69f167c17b4621e27bf7/zealous.sh -o zealous.sh && echo '789e365bc521679ee7658dc0b28eac9eab9411e75b9cf06488cc4f6990c1b76f  zealous.sh' | sha256sum -c - && bash zealous.sh --ovmf-override zealous-xen-20261117-3.fc45.fd
```

**With the script already downloaded**, use these commands in the script directory. Add the same storage options to both lines if needed.

```bash
bash zealous.sh --check --ovmf-override "$fw"
bash zealous.sh --ovmf-override "$fw"
```

Setup sets `platform:ovmf-override` through XAPI, leaves slot 0 unused, and attaches the system disk to slot 1 and DVD to slot 2. Follow [the guest prompts](README.md#continue-in-xo-lite) and use the printed `--finish` command at **Reboot Now**. The finish and resume steps use the saved firmware record. Leave the DVD attached with its tray empty.

## 4. Verify the cold start

To inspect the configuration, set `vm` to the new VM's UUID and run the following commands.

```bash
xe vm-param-get uuid="$vm" param-name=platform param-key=ovmf-override
xe vbd-list vm-uuid="$vm" params=userdevice,type,mode,empty
```

Confirm the filename, one disk and an empty CD. On the host running the VM, look up its current domain ID. XenStore should print the firmware filename and the loader log should show the full path. Domain IDs can be reused, so also check the timestamp.

```bash
fw=zealous-xen-20261117-3.fc45.fd
domid=$(xe vm-param-get uuid="$vm" param-name=dom-id)
test "$(xenstore-read "/local/domain/$domid/vm")" = "/vm/$vm" && xenstore-read "/local/domain/$domid/platform/ovmf-override"
grep -F "xenguest-$domid-build" /var/log/daemon.log | grep -F "Loaded OVMF from /usr/share/edk2/$fw" | tail -n 1
```

The guest console is the final check. Let Limine boot the default C entry. Dismiss the splash if necessary. Run `DriveRep;` at `C:/Home` to confirm C and D and `2+2;` to confirm an interactive shell. Type the plus sign directly if the XO clipboard drops it. A stored platform key or running power state alone cannot prove disk boot.

## Recovery and removal

- If the VM fails after a host move or update, keep the system VDI intact. Restore the exact image and verified launcher on that host, or start the halted VM on a prepared host. Check the filename and digest on every eligible host. XAPI does not distribute this file. Follow the [pool checklist](DESIGN.md#pool-cold-starts) with one shared system VDI, the firmware on each host and no slot 0 helper.
- To return to the helper workflow, provision a separate VM without `--ovmf-override`. Preserve the original VM and disk until any needed data has been backed up and the replacement verified. Removing just the platform key leaves a firmware-mode VM without its port initializer. Automatic conversion between layouts is outside this procedure.
- Before retiring a firmware version, review `xe vm-list params=uuid,name-label,platform` and check halted guests, templates, snapshots and restore plans. Archive the uniquely named firmware only after nothing depends on it. Leave the vendor firmware and any launcher serving other guests in place. Keep exact copies for disaster recovery.

## Origin and license notices

[Fedora's edk2-ovmf-xen package](https://packages.fedoraproject.org/pkgs/edk2/edk2-ovmf-xen/) builds the Xen variant of [TianoCore EDK II](https://github.com/tianocore/edk2). Fedora declares `Apache-2.0 AND BSD-2-Clause-Patent AND BSD-4-Clause AND ISC AND LicenseRef-Fedora-Public-Domain` for this package. Preserve the extracted `licenses/` directory and applicable notices with any redistribution. This repository provides the extraction script. The packaged firmware comes from Fedora.

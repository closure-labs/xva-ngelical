# XVA-ngelical

> In the beginning the disk was without form, and void.<br>
> And ZealOS said, “Let there be SATA.”<br>
> And the host said, “I have IDE.”
>
> *The Gospel according to `xe`, chapter 8, verse 3*

[`anoint`](anoint) brings [ZealOS](https://github.com/Zeal-Operating-System/ZealOS) to **XCP-ng 8.3**. It gives the guest an AHCI controller, puts the disk and DVD on SATA, and prints a link to the **XO Lite** console. The VM stays under XAPI management throughout its earthly life.

Already have `anoint` and a [supported XVA](XVA.md#choose-a-release) saved as `zealos.xva`? Read the [host warning](#before-you-begin) first. The entire liturgy fits on one line.

```bash
./anoint --xva zealos.xva
```

**Need a download?** Choose one rite. If you just want a shell, take the first pew.

| I seek… | Take me to… |
| --- | --- |
| An installed VM, straight to `C:/Home` | [The latest automated XVA](#latest-automated-xva) |
| A particular disk size or a fresh ZealOS install | [The ISO quick start](#quick-start) |
| The same ZealOS 2.03.122 image every time | [The pinned XVA](#import-the-installed-xva) |
| To prepare a host without creating a VM | [The launcher alone](#launcher-only) |
| To build and test my own appliance | [The Order of Ascension](#ascension) |

<a name="before-you-begin"></a>

## Before ye lay hands on dom0

> [!WARNING]
> **Experimental lab use only.** Both boot methods install a **host-wide Xenopsd launcher**. It remaps drives only for registered VM UUIDs, but a broken launcher can affect other VM starts on that host. The first installation runs `xe-toolstack-restart` and can disconnect XO Lite.
>
> Schedule a maintenance window. Finish backups, exports and migrations first. Keep a separate management shell open and read the [rollback procedure](DESIGN.md#disable-or-remove).

Run **one** deployment command as root over SSH or at the console of the **host that will run the guest**. Allow outbound HTTPS to GitHub and check free space on an attached disk storage repository (SR). The tested VM has **1 vCPU, 1 GiB of fixed RAM, a 2 GiB system disk** and no NIC. Keep Secure Boot off for this guest.

**Faith alone will not suffice.** Read the [pinned script](https://github.com/closure-labs/xva-ngelical/blob/24389cc6ef4830327cc5cbd48c31d95468e50774/anoint) before granting it root access. Each download command saves it to a private directory, verifies its SHA-256 and leaves your terminal free for prompts. No clone or compiler required. Save the printed script path and VM UUID.

| The two rites of boot | What happens on the host | XAPI slot 0 |
| --- | --- | --- |
| [Per-VM Xen firmware](FIRMWARE.md) · default | After confirmation, `anoint` downloads and verifies the archive and firmware, stages Xen OVMF beside the vendor firmware and sets `platform:ovmf-override`. It reuses a verified copy when available. | Empty |
| [EFI helper](FIRMWARE.md#how-setup-chooses-the-boot-method) · fallback | If the pool filters platform keys or the loader lacks override support, setup uses stock firmware with a small helper. Append `--efi-helper` to choose it explicitly. | Read-only 8 MiB helper |

Both rites keep the system disk in slot 1 and the DVD in slot 2. A failed download, bad digest or ambiguous support check stops setup. There is no indulgence for a checksum mismatch.

**A word to the formerly Zealous.** Use the new one-liners for rolling downloads. Older scripts can reject the renamed repository's URLs. Leave the [original host paths, markers and firmware filenames](DESIGN.md#vm-layout-and-host-files) in place. Existing VMs need no second baptism.

<a name="quick-start"></a>

## Genesis · Fresh install from ISO

Let there be a blank disk. The [ZealOS installer](#continue-in-xo-lite) will divide it into C and D.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/24389cc6ef4830327cc5cbd48c31d95468e50774/anoint -o anoint && echo 'fc2d80518f4b0f5ac583fc2eb7c0f80b0b7fc5e548697f74060e2227be00120d  anoint' | sha256sum -c - && chmod +x anoint && ./anoint
```

1. For a dry run, append `--check`. Review the host, [storage selection](#storage-selection), boot method and upstream ISO. Run again without `--check` when ready. The script is pinned and the ISO follows the latest upstream release.
2. At **System VDI size in GiB**, press **Enter** for the tested **2 GiB** or give a [whole number](#system-disk-size). At the provisioning prompt, the congregation responds **YES**.
3. Setup verifies and registers the ISO, creates a VM and starts the installer. Open the printed link and [continue in XO Lite](#continue-in-xo-lite). Skip the XVA commands below.

<a name="latest-automated-xva"></a>

## The Good News · Latest automated XVA

ZealOS is already installed. The [Ascension workflow](#ascension) checks for a new ISO daily. This command fetches the newest published `xva-auto-…` appliance. A new upstream ISO may still be awaiting judgment.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/24389cc6ef4830327cc5cbd48c31d95468e50774/anoint -o anoint && echo 'fc2d80518f4b0f5ac583fc2eb7c0f80b0b7fc5e548697f74060e2227be00120d  anoint' | sha256sum -c - && chmod +x anoint && ./anoint --xva latest
```

Append `--disk-sr "<disk SR label>"` to choose a destination. The rolling download needs Python 2.7 or 3 on dom0. Neither XVA requires an ISO library. Review the host, boot method, SR, release tag, URL and SHA-256. Type **YES** to download and verify the XVA. The script calls `xe vm-import`, registers the new UUID with the launcher and starts the VM.

Open the XO Lite link and [verify disk boot](#proof-of-resurrection). **Skip the installer and `--finish` for every XVA.** The rolling download trusts the release publisher and GitHub's asset metadata. For a digest fixed in the script, read on.

<a name="import-the-installed-xva"></a>

## The Canon · Pinned ZealOS 2.03.122 XVA

For those who prefer the text as originally handed down, this command checks the [2.03.122 appliance](https://github.com/closure-labs/xva-ngelical/releases/tag/zealos-2.03.122-xva1) against the size and SHA-256 embedded in `anoint`.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/24389cc6ef4830327cc5cbd48c31d95468e50774/anoint -o anoint && echo 'fc2d80518f4b0f5ac583fc2eb7c0f80b0b7fc5e548697f74060e2227be00120d  anoint' | sha256sum -c - && chmod +x anoint && ./anoint --xva release
```

The same `--disk-sr` option and **YES** prompt apply. Both XVA editions have a fixed 2 GiB system disk and an empty DVD. Let Limine boot C, then [check the shell](#proof-of-resurrection).

A plain [native import](XVA.md#native-import-by-hand) carries the firmware **filename**. The firmware file, launcher and UUID marker live on the host. Remember them when the flock moves.

<a name="launcher-only"></a>

## Laying on of hosts · Launcher only

This rite prepares **only the current host**. It downloads no ISO, creates no guest and registers no VM UUID. It asks before installing the launcher and restarting the toolstack. Identical files skip the restart. A conflicting launcher stops setup for review.

```bash
d=$(mktemp -d /var/tmp/xva-ngelical.XXXXXXXX) && cd "$d" && curl -fsSL --proto '=https' https://raw.githubusercontent.com/closure-labs/xva-ngelical/24389cc6ef4830327cc5cbd48c31d95468e50774/anoint -o anoint && echo 'fc2d80518f4b0f5ac583fc2eb7c0f80b0b7fc5e548697f74060e2227be00120d  anoint' | sha256sum -c - && chmod +x anoint && ./anoint --launcher-only
```

Where two or three hosts are gathered, prepare **each eligible host** using the [pool cold-start checklist](DESIGN.md#pool-cold-starts). Host affinity is a preference. It cannot prevent migration or failover.

<a name="command-reference"></a>

## The catechism of `anoint` · Command reference

**Must I keep all ten commandments?** The parser permits up to eight. Consult `./anoint --help` for the full canon.

| Invocation | Interpretation |
| --- | --- |
| `--xva latest` or `--xva release` | Download the latest automated appliance or the pinned 2.03.122 release, respectively. |
| `--xva zealos.xva` | Verify a local file against the pinned digest or the latest automated release. The latter needs GitHub metadata. Legacy `--import-xva FILE` accepts only the pinned digest. |
| `--covenant 2G` | Set the size of a new ISO installation's system disk. Existing disks and packaged XVAs keep their size. |
| `--commandments 2` | Give the guest 1–8 vCPUs. The default is 1. |
| `--tithe 2G` | Dedicate 1–16 GiB or 1024–16384 MiB of fixed RAM. The default is 1 GiB. |
| `--gospel REF` | Choose a published upstream ISO by tag, full commit SHA or branch head for an ISO preview, fresh installation or [workstation build](BUILD.md#build-options). |
| `--amen` | Approve provisioning and the first toolstack restart without prompting. Also spelled `--yes` or `-y`. Guest prompts and `--finish` still require a human. |

**May I question the defaults?** Certainly. Preview this fresh install on the host. Treat other CPU and RAM allocations as experimental.

```bash
./anoint --check --covenant 4G --commandments 2 --tithe 2G --gospel latest
```

<a name="system-disk-size"></a>

## The loaves and the partitions · System disk size

The [ZealOS VM installer](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Misc/OSInstall.ZC#L268-L336) divides the disk roughly equally and installs to **both C and D**. The [installation guide](https://zeal-operating-system.github.io/Doc/Install.DD.html) recommends a couple of gigabytes. The tested 2 GiB default gives each drive about 1 GiB.

- For about 4 GiB apiece, ask for `--covenant 8G` or `--disk-gib 8`. Either skips the size question. The helper, if present, remains 8 MiB.
- At the prompt, enter **1–2040 whole GiB** without a suffix. Only 2 GiB has been tested end to end. Check free space, quotas, SR limits and the [XCP-ng VHD ceiling](https://docs.xcp-ng.org/installation/requirements/#storage).
- With `--check` or `--amen`, the default is 2 GiB unless you specify a size.

<a name="storage-selection"></a>

## The Sermon on the Mount Point · Storage selection

Blessed are the uniquely named, for they shall be selected by label.

Run `./anoint --list-srs` in the one-liner's download directory to see SR names and UUIDs. To fetch the script for inspection first, replace the final `./anoint` in the [ISO command](#quick-start) with `less anoint`. An ISO install requires the stock **Other install media** template and space for the ISO, VDI, storage overhead and any helper.

Use exact labels in quotes. Replace the placeholders, run the preview and review both SRs and the URL before running the second line.

```bash
./anoint --check --covenant 8G --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
./anoint --covenant 8G --iso-sr "<ISO SR label>" --disk-sr "<disk SR label>"
```

| When you leave the choice to providence | How `anoint` decides |
| --- | --- |
| ISO library | XCP-ng has no separate pool default for ISOs. Use the sole attached shared ISO SR, excluding guest tools. With none shared, consider attached local libraries. |
| System and helper disks | Use the pool's default disk SR. If unset, look for a single attached shared user SR, then local user SRs if none are shared. |
| Many are called | If several SRs qualify, give an exact label. If the label itself matches several attached SRs of that type, give a UUID from the listing. |
| Read-only ISO share | Reuse a verified matching ISO, upload the requested file through an authorized writable path and rerun, or use `--local-iso`. Setup never remounts the share. |

A preview writes nothing to the SR and reserves no space. During installation, setup stages a hidden file, checks the size and SHA-256 against GitHub, then publishes the ISO and rescans the SR. It leaves a conflicting file untouched.

For a local library, give the new guest a name at baptism.

```bash
./anoint --local-iso --disk-sr "<disk SR label>" --name "<new VM name>"
```

This creates or reuses `/var/opt/zealous-iso` on the host and consumes dom0 disk space. Keep the ISO until installation finishes.

<a name="continue-in-xo-lite"></a>

## Call and response · ISO installer in XO Lite

**ISO installs only.** If you imported an XVA, proceed directly to [the proof of resurrection](#proof-of-resurrection).

> [!CAUTION]
> **A new installation repartitions the first SATA hard disk.** Confirm you are in the fresh VM with the intended system disk on SATA 0 and the ATAPI DVD on SATA 1. Never attach another writable disk during installation.

The printed URL means XAPI reports the VM running. Open it, click inside the console and wait for the ZealOS logo. Press **Space** if needed. If the console went away during setup, see [recovery](#troubleshooting-and-source).

| The installer calls | The congregation responds |
| --- | --- |
| Install onto hard drive | **Y** |
| Installing inside a virtual machine, if asked | **Y** |
| Upgrade or new installation | **I** |

The installer copies files to C and then to D. Grant it a few minutes for large files. When it asks **Reboot Now**, **leave the question unanswered**.

<a name="eject-and-verify-disk-boot"></a>

## Exodus · Eject the ISO and cold-boot the disk

**Only at Reboot Now**, return to the host shell. **This command force-stops the VM.** Type **YES** only after both copies and bootloader generation have finished. The script cannot see inside the guest. Even `--amen` cannot answer this one for you.

Use the finish command printed by setup. In the example below, substitute the new VM's UUID for `VM_UUID`.

```bash
./anoint --finish VM_UUID
```

The script ejects the installer, checks that the DVD is empty and cold-starts the VM on the same host. Both `--finish` and `--resume` use the saved boot method and attachment records. Leave all slots as ordained, including the empty DVD drive.

## Proof of resurrection

Whether you came by ISO or XVA, the sign you seek is **`C:/Home` with the DVD empty**. Open the XO Lite console and let Limine boot **ZealOS C:/**. A brief ATAPI capacity warning or delay can occur while the empty DVD is probed. Press **Space** or move the mouse to dismiss the spinning logo.

Enter these three lines separately. Observe the capitals and the semicolons.

```text
DriveRep;
SATARep;
6*7;
```

Look for **C and D** on the QEMU hard disk at SATA port **0**, the DVD at port **1**, and the answer **42**. If the console drops capitals, type directly with **Shift**.

**Testimony from XCP-ng 8.3.** The [automated ZealOS 2.03.122 XVA](https://github.com/closure-labs/xva-ngelical/releases/tag/xva-auto-b6d2d5f3e553312acde220b926e3e641464c60cfad1add71568c5583537b3ef6) booted with per-VM firmware, an empty DVD and no helper disk. After a full power-off and **Start** in XO Lite, the shell read back a file written before shutdown. The test file was then removed. Start the VM only on a [prepared host](DESIGN.md#pool-cold-starts).

<a name="optional-zealos-guest-agent"></a>

## Bearing witness · Optional ZealOS guest agent

The guest agent bears witness to XenStore from one ZealOS terminal. It reports OS identity, memory statistics and a heartbeat. After verifying disk boot, download the [agent ISO and checksums](https://github.com/closure-labs/xva-ngelical/releases/tag/agent-v0.1.0). For a reliable mount, power off the VM and attach the disc **before** starting it again.

Follow the [agent's run, verification and build instructions](agent/README.md). This experimental agent requires no extra host software. PV drivers and shutdown handling are outside its ministry.

<a name="ascension"></a>

## Ascension · How an ISO becomes a release

At 07:23 UTC, [GitHub Actions](https://github.com/closure-labs/xva-ngelical/actions/workflows/ascension.yml) begins the daily office.

1. **`genesis`** reads the official ISO's SHA-256. If that digest already has a release, the faithful may return to bed.
2. **`transfiguration`** sends Packer into the [temple](temple.pkr.hcl) to install ZealOS and package the XVA. QEMU boots the disk restored **from the archive**, with an empty DVD. The shell must reach `C:/Home` and report both partitions.
3. **`rapture`** rechecks the files, upstream digest and uploaded draft before publishing to [Releases](https://github.com/closure-labs/xva-ngelical/releases). A failed build leaves the last good appliance available.

CI tests the guest in QEMU. Your host's launcher and firmware still need the [console check](#proof-of-resurrection).

For a local build, follow the [Packer guide](BUILD.md) on a Linux workstation with a full checkout. The [sanctuary](Dockerfile.sanctuary) is optional. Keep build tools off dom0.

```bash
./anoint --build --gospel latest --excommunicate
```

**Even heresy must pass judgment.** `--build --heresy` permits local source changes while keeping checksum and boot checks mandatory. After successful validation, `--excommunicate` removes the staged ISO and raw disk. If you kept them, [`./smite --cache`](smite) can remove them later. The XVA and evidence survive both rites.

<a name="troubleshooting-and-source"></a>

## Confession and recovery · Troubleshooting and source

**I have lost communion with XO Lite.** Wait for XAPI to recover and the host to report live and enabled. Sign in again. For a fully configured VM, run the printed resume command on the original host with its recorded UUID.

```bash
./anoint --resume VM_UUID
```

This starts a halted guest or prints the console link for a running one. If setup stopped partway through, inspect the VM and VDIs before retrying. Partial builds remain available for inspection.

**The installer has risen again.** Stop before answering the partitioning prompts. Check the DVD tray, boot order and attachment slots in the [recovery guide](DESIGN.md#failure-and-recovery).

**I wish to read the original manuscripts.** Start with [`setup.sh`](setup.sh), the source for [`anoint`](anoint). Both accept the same options in a full checkout. Run `bash tests/run.sh` on a development machine to test them offline. See [the design notes](DESIGN.md) for the launcher, helper rebuild, verification limits and removal.

*Go in peace. Leave the tray empty.*

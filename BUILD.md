<a name="build-and-publish-a-zealos-xva"></a>

# Ascension · Build and publish a ZealOS XVA

[Run the workflow](https://github.com/closure-labs/xva-ngelical/actions/workflows/ascension.yml) · [Releases](https://github.com/closure-labs/xva-ngelical/releases) · [Import a validated build](README.md#latest-automated-xva)

For the [daily service](.github/workflows/ascension.yml), GitHub Actions checks the official [ZealOS UEFI ISO](https://github.com/Zeal-Operating-System/ZealOS/releases/latest) at **07:23 UTC**. The upstream `latest` tag moves, so each distinct ISO gets one release named after its full SHA-256. If a check fails, the last good XVA stays available.

| Order of service | What the job does |
| --- | --- |
| `genesis` | Identifies the upstream ISO. In publishing mode, skips the rest of the workflow if this digest already has a release. |
| `transfiguration` | Runs Packer to install the ISO, package the XVA and boot the reconstructed disk. Keeps console screenshots in **boot-evidence** and successful build files in **validated-xva** for 14 days. |
| `rapture` | Rechecks the release files and current upstream digest, verifies the uploaded draft, then publishes it. Runs only on this repository's `main` branch after a successful build with publishing enabled. |

<a name="run-it-manually"></a>

## An extra service · Run Ascension manually

In **Actions → Ascension → Run workflow**, choose `main`. Clear **Publish** to build and test without changing any release. Leave it checked to publish a new digest.

For a rehearsal, run this on a workstation signed into GitHub CLI.

```bash
gh workflow run ascension.yml --repo closure-labs/xva-ngelical --ref main -f publish=false
```

To publish a new ISO digest after validation, enable publication.

```bash
gh workflow run ascension.yml --repo closure-labs/xva-ngelical --ref main -f publish=true
```

Only `rapture` receives a temporary GitHub token with `contents: write`. It runs on a separate GitHub-hosted runner. No personal token, SSH key, self-hosted runner or pool credentials are needed. Repository or organization policy must allow Actions and release creation.

<a name="run-packer-locally"></a>

## In the temple · Run Packer locally

Use a fresh checkout on an x86-64 Linux workstation or disposable runner. **Keep build tools off dom0.** Allow 6 GiB of free space for the original and reconstructed disks, overlay, ISO, archive and temporary files. The guest uses 1 GiB of RAM and a sparse 2 GiB disk.

Install [Packer](https://developer.hashicorp.com/packer/install) and the following packages on Ubuntu 24.04. CI pins Packer 1.15.3 by SHA-256. Python 3.10+ is required.

```bash
sudo apt-get update
sudo apt-get install --no-install-recommends python3 curl qemu-system-x86 qemu-utils ovmf libxxhash0
packer validate temple.pkr.hcl
packer build temple.pkr.hcl
(cd xva-ngelical-build/dist && sha256sum -c SHA256SUMS)
```

**Why does the temple use QEMU?** The Vates XenServer ISO builder [waits for a guest IP before provisioning](https://github.com/vatesfr/packer-plugin-xenserver/blob/v0.12.0/builder/xenserver/iso/builder.go#L307-L329). ZealOS starts without a NIC or SSH server, so that would take an eternity. QEMU gives the installer fixed SATA ports, and the XVA generator writes a portable XAPI profile without host inventory. Deployment still uses `xe`.

The [Packer template](temple.pkr.hcl) uses the built-in null builder, [shell-local](https://developer.hashicorp.com/packer/docs/post-processors/shell-local) and [artifice](https://developer.hashicorp.com/packer/docs/post-processors/artifice). No external Packer plugins are needed.

The build uses QEMU software emulation and plain UEFI firmware. A custom `ZEALOUS_OVMF_DIR` may point to a directory containing `OVMF_CODE_4M.fd` and `OVMF_VARS_4M.fd`. These files serve the build VM only. The XCP-ng [Xen firmware and launcher](FIRMWARE.md) are prepared separately at deployment.

An existing `xva-ngelical-build/` stops a new build. Inspect it or move it aside before retrying. Local builds never publish. For offline regression tests, run `bash tests/run.sh` in the checkout.

<a name="build-options"></a>

## Gospel, heresy and excommunication · Build options

With the dependencies above installed, this command builds from the latest official ISO, verifies the appliance and clears the raw staging files.

```bash
./anoint --build --excommunicate
```

- **Choose an earlier gospel.** For a local build, add `--gospel REF` with an upstream ZealOS release tag, a full lowercase 40-character commit SHA or a branch. A published tag takes precedence over a branch of the same name. Branches resolve at build time. The revision must identify one stable release with an official prebuilt ISO. Upstream may replace older ISOs. A missing or ambiguous match stops the run. For a previously built XVA, [select its release tag during import](XVA.md#choose-a-release).
- **Declare a little heresy.** `--heresy` permits local edits to the build tools in a workstation Git checkout. SHA-256 and disk-boot checks still run. Source archives without Git metadata cannot be checked for edits. This option is unavailable in Actions and on the host deployment path.
- **Dismiss the staging files.** `--excommunicate` sets the Packer variable `excommunicate=true`. After validation it removes only the verified `installer.iso` and `system.img`. To clean up later, run `./smite --cache` on a completed build. Both keep `dist/`, screenshots and the installation record. Temporary QCOW2 overlays and reconstructed disks already use disposable directories. No VHD files are created or swept up. Move the previous build directory aside before starting another build.

<a name="container-build"></a>

## Sanctuary · Build in a container

Use [Dockerfile.sanctuary](Dockerfile.sanctuary) for a self-contained Ubuntu 24.04 build on an x86-64 Linux workstation with Docker. Start with a clean checkout. The image contains the tools and source from the build context. The build uses outbound HTTPS for downloads. The guest needs no network or host mounts.

```bash
docker build -f Dockerfile.sanctuary -t xva-ngelical:local .
container=$(docker create xva-ngelical:local)
docker start -a "$container" &&
  docker cp "$container:/home/ubuntu/monastery/xva-ngelical-build" ./sanctuary-build &&
  (cd sanctuary-build/dist && sha256sum -c SHA256SUMS)
```

Use a fresh destination. The default container command enables cleanup after validation. Once you have checked the copied output, `docker rm "$container"` removes that stopped container. Manual test runs of Ascension build the image and check the CLI before running the native Packer installation on the runner.

<a name="what-must-pass"></a>

## The five trials · What must pass

1. **Resolve and download.** [The build script](tools/appliance.py) requires one official BSD2 UEFI ISO, a recognized download URL, byte count, SHA-256 and source revision. It reads the version from that exact revision. It verifies the downloaded bytes before booting. GitHub supplies both the asset and its expected digest.
2. **Install.** [The console driver](tools/zealos-vm.py) boots the stock ISO under Q35 with one CPU, UEFI, an empty 2 GiB SATA disk and a read-only SATA DVD. It reads the guest's 8×8 font from screenshots, answers the installation prompts and briefly defers live desktop redraws to speed copying under emulation. It requires both C and D Limine entries and the reboot question. It exits before the first installed boot.
3. **Inspect and package.** [The read-only disk audit](tools/audit-disk.py) checks the two FAT32 partitions, boot files, kernel, compiler, boot targets and matching ZealOS and Limine versions. Notices come from the upstream source commit and matching Limine tag. [The XVA builder](tools/build-xva.py) generates fresh metadata and a compressed stream of sparse 1 MiB blocks with XXH64 records.
4. **Restore and boot.** The builder verifies the metadata, blocks and full reconstructed disk SHA-256. The audit runs again on the restored disk. QEMU starts a disposable overlay of that disk with fresh UEFI variables and an empty optical drive. The console must reach the installed version's `C:/Home` shell and answer `DriveRep;` with C and D on SATA port 0. The original disk and the test overlay stay out of the public artifact.
5. **Publish.** [The publisher](tools/publish-xva.py) checks the four expected files, manifest and digests, and rechecks the current upstream ISO and source revision. It uploads a draft under `xva-auto-<full ISO SHA-256>`, checks every GitHub asset size and digest, then publishes it. The pipeline never replaces a release. Firmware and agent releases use separate tags.

CI validates the actual disk in QEMU. It has no access to your pool's firmware loader or AHCI launcher. Follow the [host preparation and console checks](XVA.md#import-and-start) on XCP-ng. The [live XCP-ng 8.3 tests](DESIGN.md#what-was-tested) include a cold start from XO Lite and a file read back after power-off.

## Verify a published build

To repeat the trials, start in a checkout and set `tag` to the exact `xva-auto-…` tag shown on [Releases](https://github.com/closure-labs/xva-ngelical/releases). A bare `gh release download` can select an unrelated component. Download all four files into a fresh directory.

```bash
mkdir verify-xva
gh release download "${tag:?set tag first}" --repo closure-labs/xva-ngelical --dir verify-xva
(cd verify-xva && sha256sum -c SHA256SUMS)
version=$(python3 -c 'import json; print(json.load(open("verify-xva/BUILD.json"))["version"])')
disk_sha=$(python3 -c 'import json; print(json.load(open("verify-xva/BUILD.json"))["disk_sha256"])')
python3 tools/build-xva.py --version "$version" --verify "verify-xva/zealos-$version-xcp-ng-8.3.xva" --disk-sha256 "$disk_sha" --restore-to verify-xva/restored.img
python3 tools/audit-disk.py --disk verify-xva/restored.img --version "$version"
python3 tools/zealos-vm.py test --disk verify-xva/restored.img --version "$version" --evidence verify-xva/evidence
```

The release includes the XVA, `BUILD.json`, `SHA256SUMS` and `NOTICES.txt`. Keep the notices with redistributions. The release manifest records the input revision, input and output digests and the QEMU version. A fresh installation may have different timestamps and generated files. Compare each image against its own release.

<a name="troubleshooting"></a>

## When Ascension stalls · Troubleshooting

- **No release appeared.** Check the `genesis` job summary. A published digest is skipped, and a manual test run only uploads workflow artifacts. GitHub can delay scheduled runs.
- **Installer or boot timeout.** Check the last screenshot in **boot-evidence** or `xva-ngelical-build/evidence/`. A changed prompt, resolution, disk layout or splash can require an update to the console driver. Re-run with publishing disabled and verify the evidence.
- **Source changed.** A rolling update during the build stops publication. Start a new run for the new digest.
- **Draft conflict.** Retry only the failed `rapture` job in the same run after checking the draft and hashes. An incomplete or unrelated draft needs maintainer review. Published assets remain untouched.

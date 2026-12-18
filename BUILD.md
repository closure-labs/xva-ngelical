# Build and publish a ZealOS XVA

[Run the workflow](https://github.com/closure-labs/xva-ngelical/actions/workflows/ascension.yml) · [Releases](https://github.com/closure-labs/xva-ngelical/releases) · [Import a validated build](README.md#latest-automated-xva)

The [Ascension workflow](.github/workflows/ascension.yml) checks the official [ZealOS UEFI ISO](https://github.com/Zeal-Operating-System/ZealOS/releases/latest) daily at **07:23 UTC**. It uses the ISO's full SHA-256 as the release identity because the upstream `latest` tag moves. Each new digest gets one release. A failed check leaves earlier releases untouched.

| Job | What it does |
| --- | --- |
| `genesis` | Identifies the upstream ISO. In publishing mode, skips the rest of the workflow if this digest already has a release. |
| `transfiguration` | Runs Packer to install the ISO, package the XVA and boot the reconstructed disk. Keeps console screenshots in **boot-evidence** and successful build files in **validated-xva** for 14 days. |
| `rapture` | Rechecks the release files and current upstream digest, verifies the uploaded draft, then publishes it. Runs only on this repository's `main` branch after a successful build with publishing enabled. |

## Run it manually

In **Actions → Ascension → Run workflow**, choose `main`. Clear **Publish** to build and test without changing any release. Leave it checked to publish a new digest.

From a workstation signed into GitHub CLI, run a test build with

```bash
gh workflow run ascension.yml --repo closure-labs/xva-ngelical --ref main -f publish=false
```

To publish if the ISO is new and validation succeeds, run

```bash
gh workflow run ascension.yml --repo closure-labs/xva-ngelical --ref main -f publish=true
```

Only `rapture` receives a temporary GitHub token with `contents: write`. It runs on a separate GitHub-hosted runner. No personal token, SSH key, self-hosted runner or pool credentials are needed. Repository or organization policy must allow Actions and release creation.

## Run Packer locally

Use a fresh checkout on x86-64 Linux. The guest uses 1 GiB of RAM and a sparse 2 GiB disk. Allow 6 GiB of free space for the original and reconstructed disks, overlay, ISO, archive and temporary files. Use a workstation or disposable runner. Keep these tools off dom0.

Install [Packer](https://developer.hashicorp.com/packer/install) and the following packages on Ubuntu 24.04. CI pins Packer 1.15.3 by SHA-256. Python 3.10+ is required.

```bash
sudo apt-get update
sudo apt-get install --no-install-recommends python3 curl qemu-system-x86 qemu-utils ovmf libxxhash0
packer validate temple.pkr.hcl
packer build temple.pkr.hcl
(cd xva-ngelical-build/dist && sha256sum -c SHA256SUMS)
```

The [Packer template](temple.pkr.hcl) uses the built-in null builder, [shell-local](https://developer.hashicorp.com/packer/docs/post-processors/shell-local) and [artifice](https://developer.hashicorp.com/packer/docs/post-processors/artifice). No external Packer plugins are needed. The guest starts without a NIC or SSH server. The Vates XenServer ISO builder [waits for a guest IP before provisioning](https://github.com/vatesfr/packer-plugin-xenserver/blob/v0.12.0/builder/xenserver/iso/builder.go#L307-L329). QEMU gives the installer fixed SATA ports, and the XVA generator writes a portable XAPI profile without host inventory. Deployment still uses `xe`.

The build uses QEMU software emulation and plain UEFI firmware. A custom `ZEALOUS_OVMF_DIR` may point to a directory containing `OVMF_CODE_4M.fd` and `OVMF_VARS_4M.fd`. These files serve the build VM only. The XCP-ng [Xen firmware and launcher](FIRMWARE.md) are prepared separately at deployment.

An existing `xva-ngelical-build/` stops a new build. Inspect it or move it aside before retrying. Local builds never publish. For offline regression tests, run `bash tests/run.sh` in the checkout.

## Build options

With the dependencies above installed, run this in a fresh checkout to build, verify and remove the raw staging files.

```bash
./anoint --build --gospel latest --excommunicate
```

- **Source selection.** `--gospel` accepts a published tag, a full lowercase 40-character commit SHA, or a branch such as `master`. A matching published release tag takes priority over a branch. A branch resolves to its commit at build time. Only a single stable release advertising that revision is accepted. Upstream may replace older ISOs. A missing or ambiguous match stops the run. Omitting this option selects the latest release. The pipeline uses the official prebuilt ISO.
- **Experimental sources.** `--heresy` accepts local changes in a Git checkout for a workstation build. Source archives without Git metadata cannot be checked for local edits. The option keeps SHA-256 and disk-boot checks enabled. It is unavailable in Actions and on the host deployment path. Local builds stay local.
- **Cleanup.** `--excommunicate` sets the Packer variable `excommunicate=true`. After validation it removes only the verified staging files `installer.iso` and `system.img`. For a completed build that kept them, run `./smite --cache`. Both paths preserve `dist/`, screenshots and the installation record. Temporary QCOW2 overlays and reconstructed disks already live in disposable directories. No VHD files are created or swept up. Move the previous build directory aside before starting another build.

## Container build

[Dockerfile.sanctuary](Dockerfile.sanctuary) provides an optional x86-64 Ubuntu 24.04 build environment. Run on an x86-64 Linux workstation with Docker. The image contains the build tools and source from the build context. Use a clean checkout. The guest needs no network or host mounts. The build process uses outbound HTTPS for downloads.

```bash
docker build -f Dockerfile.sanctuary -t xva-ngelical:local .
container=$(docker create xva-ngelical:local)
docker start -a "$container" &&
  docker cp "$container:/home/ubuntu/monastery/xva-ngelical-build" ./sanctuary-build &&
  (cd sanctuary-build/dist && sha256sum -c SHA256SUMS)
```

Use a fresh destination. The default container command enables cleanup after validation. Once you have checked the copied output, `docker rm "$container"` removes that stopped container. Manual test runs of Ascension build the image and check the CLI before running the native Packer installation on the runner.

## What must pass

1. **Resolve and download.** [The build script](tools/appliance.py) requires one official BSD2 UEFI ISO, a recognized download URL, byte count, SHA-256 and source revision. It reads the version from that exact revision. It verifies the downloaded bytes before booting. GitHub supplies both the asset and its expected digest.
2. **Install.** [The console driver](tools/zealos-vm.py) boots the stock ISO under Q35 with one CPU, UEFI, an empty 2 GiB SATA disk and a read-only SATA DVD. It reads the guest's 8×8 font from screenshots, answers the installation prompts and briefly defers live desktop redraws to speed copying under emulation. It requires both C and D Limine entries and the reboot question. It exits before the first installed boot.
3. **Inspect and package.** [The read-only disk audit](tools/audit-disk.py) checks the two FAT32 partitions, boot files, kernel, compiler, boot targets and matching ZealOS and Limine versions. Notices come from the upstream source commit and matching Limine tag. [The XVA builder](tools/build-xva.py) generates fresh metadata and a compressed stream of sparse 1 MiB blocks with XXH64 records.
4. **Restore and boot.** The builder verifies the metadata, blocks and full reconstructed disk SHA-256. The audit runs again on the restored disk. QEMU starts a disposable overlay of that disk with fresh UEFI variables and an empty optical drive. The console must reach the installed version's `C:/Home` shell and answer `DriveRep;` with C and D on SATA port 0. The original disk and the test overlay stay out of the public artifact.
5. **Publish.** [The publisher](tools/publish-xva.py) checks the four expected files, manifest and digests, and rechecks the current upstream ISO and source revision. It uploads a draft under `xva-auto-<full ISO SHA-256>`, checks every GitHub asset size and digest, then publishes it. The pipeline never replaces a release. Firmware and agent releases use separate tags.

CI validates the actual disk in QEMU. It cannot verify an individual pool's firmware loader or AHCI launcher. For XCP-ng, follow the [host preparation and console checks](XVA.md#import-and-start). The original [live XCP-ng 8.3 results](DESIGN.md#what-was-tested) apply to the fixed appliance.

## Verify a published build

From a checkout, download all four release files into a fresh directory. Set `tag` to the exact automated tag shown on [Releases](https://github.com/closure-labs/xva-ngelical/releases). Using `gh release download` without the tag can select an unrelated component.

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

## Troubleshooting

- **No release appeared.** Check the `genesis` job summary. A published digest is skipped, and a manual test run only uploads workflow artifacts. GitHub can delay scheduled runs.
- **Installer or boot timeout.** Check the last screenshot in **boot-evidence** or `xva-ngelical-build/evidence/`. A changed prompt, resolution, disk layout or splash can require an update to the console driver. Re-run with publishing disabled and verify the evidence.
- **Source changed.** A rolling update during the build stops publication. Start a new run for the new digest.
- **Draft conflict.** Retry only the failed `rapture` job in the same run after checking the draft and hashes. An incomplete or unrelated draft needs maintainer review. Published assets remain untouched.

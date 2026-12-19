<a name="xva-ngelical-guest-agent-010"></a>

# Bearing witness · XVA-ngelical guest agent 0.1.0

[Download the agent](https://github.com/closure-labs/xva-ngelical/releases/tag/agent-v0.1.0) · [Run it in ZealOS](#run-on-xcp-ng-83) · [Check the heartbeat](#verify-independently-on-the-host) · [Build from source](#build-from-source)

The agent gives Xen a sign of life every minute. It reports the ZealOS version, heap capacity, free heap space and a heartbeat through XenStore. Leave it in one guest terminal and use the other for your work. It needs no network card, startup file changes or extra host launcher.

Version 0.1.0 keeps its original `zealous-agent-0.1.0.iso` filename, Zealous console messages and `zealous/` XenStore service keys. Existing monitoring scripts can use the same paths.

> [!WARNING]
> Use this experimental x86-64 agent on a disposable, single-vCPU ZealOS HVM guest. ZealOS runs applications at kernel privilege. Verify the media first. The agent needs exclusive use of the guest's XenStore connection. Do not combine it with another XenStore client, a PV driver stack, another agent instance, suspend or migration.

Its ministry is reporting only. The agent does not handle PV storage, networking, shutdown, ballooning, freeze or backup coordination.

<a name="run-on-xcp-ng-83"></a>

## The first vigil · Run on XCP-ng 8.3

1. Download [the agent ISO and SHA256SUMS](https://github.com/closure-labs/xva-ngelical/releases/tag/agent-v0.1.0) to the same directory. Check the ISO with the following command. Stop if it does not report `OK`.

   ```bash
   grep '  zealous-agent-0.1.0.iso$' SHA256SUMS | sha256sum -c -
   ```

2. [Verify ZealOS boots from disk](../README.md#eject-and-verify-disk-boot) first. Upload the agent ISO to an accessible ISO SR and rescan it if needed. **Power off the guest**, select the agent ISO in the existing DVD drive in slot 2, then start the VM on the prepared host. Live media insertion returned a zero-block drive in testing. A cold start with the disc already present worked.

   Keep disk first. Slot 0 stays empty with per-VM firmware or holds the read-only helper with stock firmware. The agent test used the helper layout.
3. At the installed shell in XO Lite, enter each line separately. Capitalization matters. Check punctuation before pressing Enter. The console clipboard can drop shifted characters. Substitute the optical drive letter from `DriveRep;` if it differs.

   ```text
   DiskChange('T');
   Dir;
   ```

   Look for `XEN.BIN` and `XEN.ZC` together. This disc is smaller than 1 MiB, so the size display can round down to zero. The tested disc reported a last block of 177. If the last block is zero or the files are missing, check the media and cold-start the guest before proceeding.
4. Run the loader from the directory containing both files.

   ```text
   #include "XEN.ZC";
   ```

   If you omitted the final semicolon and the prompt returned without output, enter `;` on its own. Expect `XenStore verified` followed by a sample. Leave this terminal open and use another one for normal work.

**To end the vigil**, press **Esc** in the agent's terminal. To restart in the same terminal and directory, enter `XenRun;`. A reboot clears the running task. Start the loader again when needed. When you are done, eject the agent ISO and leave the DVD drive attached.

<a name="verify-independently-on-the-host"></a>

## A second witness · Verify the heartbeat on the host

Use the shell on the host running the VM. Replace the placeholder with the intended guest's UUID. The domain number changes after a reboot.

```bash
vm="<VM UUID>"
xe vm-list uuid="$vm" params=power-state,resident-on,dom-id,os-version,services,PV-drivers-detected
dom=$(xe vm-param-get uuid="$vm" param-name=dom-id)
if [[ $dom =~ ^[1-9][0-9]*$ ]]; then
    xenstore-ls "/local/domain/$dom/data"
fi
```

| Host report | What to look for |
| --- | --- |
| `os-version` and `services` | The kernel version string, `zealous/version` and `zealous/heartbeat`. |
| `zealous/heartbeat` | The first sample is 1. **Repeat after about 65 seconds** and check that the number advances. A stopped agent leaves its last values visible until the domain is destroyed or the keys are replaced. |
| `meminfo_total` and `meminfo_free` | Compare with the guest terminal in KiB. The allocator's code and data pools exclude reserved memory. |
| `PV-drivers-detected` | Expect false. This agent reports statistics. A tools badge alone cannot establish that it is still running. |

<a name="build-from-source"></a>

## Ordination · Build from source

From the root of a checkout on an x86-64 Linux development machine, use Bash, GCC, GNU binutils, coreutils and Python 3. No Rust, Xen development libraries or root access are required.

```bash
bash agent/build.sh
(cd agent/dist && sha256sum -c SHA256SUMS)
```

The build links the native entry and C code into a flat, position-independent binary, checks the entry layout and relocation table, and generates its matching ZealC loader. The non-bootable ISO contains both files in a Joliet directory tree. [ZealOS reads the supplementary volume descriptor](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Kernel/BlkDev/DiskCDDVD.ZC#L30-L36). ZealOS compiles the small loader at launch. The agent itself is already compiled.

| File under `agent/dist/` | Purpose |
| --- | --- |
| `zealous-agent-0.1.0.iso` | Mount this disc in an installed guest. |
| `XEN.BIN` | Native x86-64 payload for the matching loader. |
| `XEN.ZC` | ZealC loader and sampling loop. Keep it with the matching binary. |
| `SHA256SUMS` | Verify all three generated files. |

<a name="run-the-offline-tests"></a>

## Trials before deployment · Run the offline tests

Use a Python virtual environment with pip plus `bsdtar` from libarchive. Run the following from the repository root.

```bash
python3 -m venv agent/dist/venv
. agent/dist/venv/bin/activate
python3 -m pip install unicorn==2.1.4
bash agent/test.sh
```

This checks the C protocol logic and rebuilds twice, compares the output, verifies both filesystem views and executes the actual binary under an emulated Xen interface. Tests cover relocated Xen CPUID leaves, register preservation, fragmented responses, counter rollover, readback, corrupt messages, connection failures and timeout. A compiler change can alter the binary and generated loader checksum. Test new builds on a disposable VM before use.

<a name="validation-for-010"></a>

## Testimony · Validation for 0.1.0

The release was built with GCC 16.2.0. The validated ISO SHA-256 is `ceee3dd0a7c31ab4f4eddde553a4dd7cd64a42aa69a9c14d6befa9fccd30a27c`.

| Environment | Observed result |
| --- | --- |
| Offline on Linux | C unit tests, 15 emulated CPU and XenStore cases, two identical builds and byte-for-byte extraction through both disc directory trees passed. |
| ZealOS 2.03.122 under plain QEMU, BIOS live media | The ZealC loader read the binary from a second optical drive and returned to the shell with `No Xen HVM detected`. |
| ZealOS 2.03.122 on XCP-ng 8.3, UEFI disk boot | The guest read back the OS name and heartbeat. The two memory values matched the host's XenStore data. XAPI reported the OS name, version, agent version and two successive heartbeats. The PV driver flag stayed false. |
| Live session controls | Escape stopped the loop. `XenRun;` restarted it. A second heartbeat arrived again. A second terminal remained usable and refused a concurrent agent launch. |

The live test used the disc after a cold start and ran the loader manually. No autostart or migration behavior was tested.

## How it works

The design follows the [upstream Xen Guest Agent](https://gitlab.com/xen-project/xen-guest-agent/-/tree/c7b2cc7ec56f52da782052ca01761662914e9a46), especially its [standard publisher](https://gitlab.com/xen-project/xen-guest-agent/-/blob/c7b2cc7ec56f52da782052ca01761662914e9a46/src/xenstore_schema_std.rs) and [dependencies](https://gitlab.com/xen-project/xen-guest-agent/-/blob/c7b2cc7ec56f52da782052ca01761662914e9a46/Cargo.toml). Upstream collects data using POSIX facilities and publishes through a XenStore library. This independent implementation uses the same OS and memory key conventions. It uses no upstream Rust source or binaries.

- [XEN.ZC.in](XEN.ZC.in) collects the actual version from `sys_os_version_str` and uses [ZealOS memory counters](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/System/Utils/MemRep.ZC#L219-L242). It allocates one aligned page, checks the binary against its generated size and checksum and invokes [Call](https://github.com/Zeal-Operating-System/ZealOS/blob/15c29eb0c8d1b121ca15d1eca483342b0a2fbffe/src/Kernel/KUtils.ZC#L175-L183). The loader checksum only catches mix-ups. Verify SHA-256 before use.
- [entry.S](entry.S) preserves ZealOS registers and aligns the System V stack. [agent.c](agent.c) detects Xen via CPUID and asks Xen to populate a private [hypercall page](https://github.com/xen-project/xen/blob/RELEASE-4.17.0/docs/guest-guide/x86/hypercall-abi.rst). It queries the guest's own XenStore page and event channel using HVM parameters. It requires ZealOS identity mapping over the low 4 GiB.
- It uses the [shared XenStore ring](https://github.com/xen-project/xen/blob/RELEASE-4.17.0/xen/include/public/io/xs_wire.h) for bounded synchronous requests. It sends notifications, polls for replies and checks operation, request ID, length and result. It never resets the connection. The only writes are domain-relative OS, memory and agent service fields. The agent reads the OS name and heartbeat back for verification. It never interprets host commands.
- [Xenopsd watches](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xenopsd/xc/xenops_server_xen.ml#L1289-L1311) include the service subtree. Publishing the heartbeat last allows [XAPI](https://github.com/xapi-project/xen-api/blob/v26.1.23/ocaml/xapi/xapi_guest_agent.ml#L233-L253) to report the service. Writes are separate, so a failed sample may leave partial values.

<a name="troubleshooting"></a>

## When the heartbeat falls silent · Troubleshooting

| Code | Meaning |
| --- | --- |
| 1 | No Xen signature. Expected in ordinary QEMU without Xen. |
| 2–4 | Unsupported hypercall page, HVM parameters or memory mapping. Check the VM and hypervisor version. |
| 5 | Busy or disconnected ring. Do not run competing XenStore clients. |
| 6–8 | Event notification failed, a reply timed out or a frame was invalid. Stop and cold-start the test guest before retrying. |
| 9–10 | XenStore rejected a request or the readback differed. Inspect the named guest's data on its resident host. |
| 11 | Unexpected kernel version format or inconsistent heap counters. |

The reported step corresponds to a numbered `STEP` in [agent.c](agent.c). If the terminal was forcibly closed, its session marker can remain until reboot. Use Escape for a normal stop. Do not run the binary directly on the host.

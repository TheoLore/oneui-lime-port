# One UI 9 on the Redmi 9T (lime) — DSU bring-up kit

This is a fork of
[emir34-34/oneui-poco-x8-pro](https://github.com/emir34-34/oneui-poco-x8-pro),
retargeted from the Poco X8 Pro (`klee`, MediaTek MT6899) to the
**Redmi 9T / 9T NFC / 9 Power / Redmi Note 9 4G** (`lime`, Snapdragon 662).

> **Status: not a working ROM.** There is no lime-specific One UI 9 image in
> this repository and none has been tested on a Redmi 9T. What is here is the
> device profile, a read-only compatibility probe, the build/install loop, and
> the upstream porting knowledge. Read
> **[docs/LIME_PORT.md](docs/LIME_PORT.md)** before downloading anything.

The target is a **DSU** install: the guest system lives in `/data` (or on a
portable SD card), `super` and the installed crDroid system are never flashed.
A failed boot returns to the installed ROM.

## What this fork adds

| Path | Purpose |
|---|---|
| [`lime/port.conf`](lime/port.conf) | lime facts, DSU sizes, AVB/build defaults |
| [`docs/LIME_PORT.md`](docs/LIME_PORT.md) | full feasibility, risks and step-by-step plan |
| [`tools/lime_probe.sh`](tools/lime_probe.sh) | read-only ADB audit: DSU stack, vendor API, storage, `super` |
| [`tools/lime_inspect_base.sh`](tools/lime_inspect_base.sh) | validate an extracted One UI 9 tree |
| [`tools/lime_build_dsu.sh`](tools/lime_build_dsu.sh) | EROFS + AVB `system.img` builder (portable paths) |
| [`tools/lime_dsu_install.sh`](tools/lime_dsu_install.sh) | `gsi_tool install` without flashing |
| [`tools/lime_collect.sh`](tools/lime_collect.sh) | pstore/logcat collector after a boot attempt |

The upstream klee notes, smali patches, overlay, module loader and tools are
kept for reference under their original paths or in
[`docs/upstream-klee/`](docs/upstream-klee/). The old Poco release scripts were
moved there because **they must not be run on lime**.

## Quick start

### 1. Probe the phone (no changes)

Enable Wireless debugging on the Redmi, pair it with your PC/Termux, then:

```bash
ADB_SERIAL=<serial> tools/lime_probe.sh
```

It writes `summary.txt`, `props.txt`, `gsi.txt`, `super.txt`, `storage.txt` and
`id.txt`. A `PASS` means the DSU plumbing exists, not that One UI 9 will boot.

### 2. Prepare a One UI 9 tree

You need `system`, `system_ext`, `product` and `file_contexts` from a matching
Samsung One UI 9 base (the upstream port uses Galaxy A06 5G / SM-A066B). See
[section 5 of the port notes](docs/LIME_PORT.md#5-building-an-image).

```bash
tools/lime_inspect_base.sh work/o9-lime-01
```

### 3. Build and install

```bash
tools/lime_build_dsu.sh work/o9-lime-01
ADB_SERIAL=<serial> tools/lime_dsu_install.sh work/o9-lime-01/system.img
```

The image is EROFS with an AVB hashtree footer; the installer stages it in
`/data/local/tmp` and pipes it into `gsi_tool install --no-reboot`. It does not
touch `super`, `boot`, `vbmeta` or any physical partition.

### 4. If it does not boot

Reboot back to crDroid and collect the evidence:

```bash
ADB_SERIAL=<serial> tools/lime_collect.sh
```

Share `summary.txt`, `pstore*.txt`, `logcat_kernel.txt` and `dmesg.txt`. Pstore
is usually where a failed DSU boot leaves its last kernel messages.

## Why this is not a finished port

A One UI image needs a Samsung system tree, the phone's own vendor/odm/kernel,
and device-side iteration. The upstream klee port took dozens of image builds
and device-specific patches for an Android 17 vendor. lime's vendor is usually
Android 12-era and its fingerprint/camera/audio/RIL are Qualcomm, not MediaTek.
No public lime One UI 9 port exists; the only repository that claimed to try it
was empty.

This sandbox has no Samsung firmware and no ADB connection to the Redmi, so it
cannot produce a tested image. The fork gives you the reproducible loop to do it
on real hardware.

## Safety

- DSU leaves the installed ROM alone, but a failed attempt can still boot-loop
  until fallback. Back up and know your recovery path.
- Do not flash a Poco `super`, and do not run
  `docs/upstream-klee/release/install_linux.sh` on a Redmi 9T.
- Never make SELinux permanently permissive as a "fix".

## Credits and license

Upstream port and methodology: [emir34-34](https://github.com/emir34-34) and the
Poco X8 Pro testers. Scripts, patches and notes are GPL-2.0; Samsung and Xiaomi
software remains their owners' property and is not included.

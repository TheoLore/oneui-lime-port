# One UI 9 on the Redmi 9T (lime) — porting notes

**Status: bring-up kit, not a working ROM.** No lime-specific One UI 9 image
has been built or booted as part of this fork. This document is deliberately
explicit about what is known, what is guessed, and what still has to be done on
the phone.

The fork is based on
[emir34-34/oneui-poco-x8-pro](https://github.com/emir34-34/oneui-poco-x8-pro),
which is a **working** One UI 9 DSU/normal port for the Poco X8 Pro (`klee`,
MediaTek MT6899). The klee work is the methodology, not a drop-in image for
lime: its vendor is Android 17/API 202604 and its fixes are full of
MediaTek-specific HAL and RIL changes.

## 1. Device facts

| Item | Redmi 9T / 9T NFC / 9 Power / Note 9 4G (`lime`) |
|---|---|
| SoC | Qualcomm Snapdragon 662 (SM6115), Adreno 610 |
| RAM / storage | 4 or 6 GB / 64 or 128 GB, dedicated microSD slot |
| Display | 6.53-inch 1080×2340 IPS LCD, 60 Hz |
| Fingerprint | side-mounted, integrated in the power button |
| Battery | 6000 mAh, 18 W |
| Cameras | 48 MP main + 8 MP ultrawide + 2 MP macro + 2 MP depth; 8 MP front |
| Launch software | Android 10 / MIUI 12; most devices later got MIUI 12.5/13/14 |
| Partition layout | A/B, dynamic partitions, `super` = 8 GiB |
| Kernel | 4.19 Qualcomm |
| Treble | arm64-ab, system-as-root |

The 8 GiB `super` comes from the public
[`android_device_xiaomi_lime` BoardConfig](https://github.com/ersascape/android_device_xiaomi_lime/blob/ruby/BoardConfig.mk).
That number is **not** the DSU limit: since Android 10, DSU stores the guest
system as a file under `/data/gsi/` (or on a portable SD card), not as a
logical partition inside `super`. The real DSU limit is free space in `/data`
or on the SD card.

The vendor on MIUI 14-based installs is usually Android 12/API 31. crDroid can
run an Android 16 system on that vendor, but One UI 9 is Android 17 and expects
much newer Samsung/HAL surfaces. The probe reports the actual
`ro.vndk.version`, `ro.board.api_level` and vendor fingerprint.

## 2. What is in this fork

```
lime/port.conf                 device + DSU + build defaults
docs/LIME_PORT.md              this file
tools/lime_probe.sh            read-only ADB audit before downloading anything
tools/lime_inspect_base.sh     validate an extracted One UI 9 tree
tools/lime_build_dsu.sh        EROFS + AVB system.img builder
tools/lime_dsu_install.sh      gsi_tool install without flashing
tools/lime_collect.sh          pstore/logcat collector after a boot attempt
```

The upstream klee notes, patches, overlay, module loader and release scripts are
kept for reference. **Do not run `docs/upstream-klee/release/` on lime** — those
scripts flash a Poco X8 Pro `super` and are not compatible.

## 3. Why there is no prebuilt lime image here

A One UI image is not a normal AOSP GSI. To produce one that has any chance of
booting, you need:

1. **A matching Samsung One UI 9 system tree** — `system`, `system_ext` and
   `product` from the same firmware build. The klee port uses the Galaxy A06 5G
   (SM-A066B) as the base and borrows S26 Ultra SystemUI/AOD apps. Those files
   are Samsung proprietary and are not in this repository (nor in the upstream
   one).
2. **The phone's own vendor/odm/kernel** — DSU supplies only the guest system;
   `/vendor`, `/odm` and the kernel stay from crDroid/MIUI. One UI 9's framework
   must talk to a 2022 Qualcomm vendor.
3. **Device-side iteration** — boot logs, pstore, logcat and SELinux denials.
   The klee author needed roughly 45 base images plus modules to get from "black
   screen" to a daily driver. There is no way to know in advance which HAL will
   fail on lime.

This sandbox has no connection to the Redmi and no Samsung firmware tree, so it
cannot honestly produce a tested "full port" image. It can produce the build and
test loop, which is what this fork adds.

## 4. Before you download a 6+ GB base

Run the read-only probe:

```bash
ADB_SERIAL=<serial> tools/lime_probe.sh
```

Enable **Wireless debugging** on crDroid (same Wi-Fi), pair it, and use the
resulting serial. The script checks:

- `ro.treble.enabled`, `ro.product.cpu.abilist` (must be arm64-v8a)
- `ro.boot.dynamic_partitions`, slot suffix, verified boot state
- `gsi_tool`, `com.android.dynsystem`, `/metadata`
- `lpdump` and the 8 GiB `super`
- free `/data`, portable SD card state
- vendor API / VNDK / kernel / security patch
- whether `su` is available (DSU Sideloader can still use ADB mode)

A PASS only means the DSU plumbing exists. It does not mean One UI 9 boots.

## 5. Building an image

### 5.1 Get a base tree

Two practical routes:

**A. Generic One UI 9 GSI** (fastest to try, least device-specific)

- Example: `XSGI_A17_UI9.img` from the ShortGSI SourceForge project.
- The file inspected during this project is a raw ext4 image, about 6.31 GiB,
  with only ~2% free inside the filesystem.
- On a Linux PC, mount it read-only and copy the tree; do not try to edit it in
  place unless you know there is free space.

**B. Samsung firmware** (more control, much more work)

- Download the SM-A066B One UI 9 firmware (or another A06/A16-class base).
- Unpack `super` with `lpunpack`, convert sparse images with `simg2img`, mount
  `system`, `system_ext`, `product`.
- Copy them into an iteration tree:

```
work/o9-lime-01/
  root/
    system/          # contents of the system partition
    system_ext/      # contents of system_ext
    product/         # contents of product
  file_contexts      # from the base, labels must match
```

Do not put `vendor/` or `odm/` in the DSU image unless you are deliberately
testing a vendor overlay; DSU is supposed to use the installed vendor.

### 5.2 Sanity-check it

```bash
tools/lime_inspect_base.sh work/o9-lime-01
```

It reports Android SDK/One UI prop, 64-bit libs, system_ext/product, SELinux
policy and key Samsung packages. Fix FAIL lines before building a 6 GB image.

### 5.3 Build the DSU image

On Linux (root not required if the erofs tool supports `--all-root` and
`--file-contexts`):

```bash
tools/lime_build_dsu.sh work/o9-lime-01
```

The output is `work/o9-lime-01/system.img` (EROFS + AVB hashtree footer). The
script auto-generates a local AVB test key under `keys/` if one is missing.
Use an erofs-utils build **with SELinux support**; an unlabeled image will not
boot on an enforcing device. `LIME_ALLOW_UNLABELED=1` is only for a host smoke
test.

If your distro's `mkfs.erofs` lacks `--file-contexts`, use the AOSP prebuilt or
build erofs-utils with SELinux:

```bash
LIME_MKFS_EROFS=/path/to/mkfs.erofs tools/lime_build_dsu.sh work/o9-lime-01
```

### 5.4 Install without flashing

```bash
ADB_SERIAL=<serial> tools/lime_dsu_install.sh work/o9-lime-01/system.img
```

The install is a **DSU**: it pushes the image to `/data/local/tmp`, pipes it
into `gsi_tool install --no-reboot`, and stores the guest userdata in `/data`.
It never writes `super`, `boot`, `vbmeta` or any physical partition. With the
default 8 GiB userdata, expect roughly 22 GB of free `/data` (staging copy +
installed image + userdata + overhead). An SD card can be used instead, but it
must be **portable**, not adopted; AOSP gives a portable SD card priority for
DSU allocation.

After install, reboot from the "Dynamic System" notification or:

```bash
adb -s <serial> reboot
```

A failed boot returns to crDroid. Then run:

```bash
ADB_SERIAL=<serial> tools/lime_collect.sh
```

and inspect `summary.txt`, `pstore*.txt`, `logcat_kernel.txt`, `dmesg.txt`.

## 6. What will probably break

This is an honest pre-test list, not a prediction of success.

| Area | Risk on lime | Why |
|---|---|---|
| Boot / init | **High** | One UI 9 is Android 17; the vendor is Android 12-era. Samsung's init and SELinux policy expect vendor types that do not exist. |
| SELinux | **High** | Missing vendor policy types cause `init`/`system_server` denials. Never set the whole device permissive as a permanent fix. |
| Display | Medium | 60 Hz LCD; the klee 120 Hz and AOD brightness patches do not apply. Density/brightness values need lime data. |
| Fingerprint | **High** | lime has a side/power-button sensor; Samsung's lock screen defaults to an in-display sensor. The klee `KleeFodTouch` patch is for an under-display Xiaomi sensor and is not a lime fix. |
| Camera | **High** | Qualcomm camera HAL + Samsung camera app rarely cooperate. The realistic first step is to remove/disable Samsung Camera and use an AOSP/Open Camera app. |
| Audio | Medium–High | Qualcomm audio policy and Samsung's audio HAL expectations differ. Calls/media may work while Bluetooth/A2DP does not. |
| Telephony | Medium–High | Qualcomm RIL is not the MTK RIL the klee patches target. Basic calls/SMS may work; VoLTE/IMS likely not without Samsung vendor HALs. |
| Wi-Fi / Bluetooth | Medium | AOSP HALs may work; Samsung's Bluetooth stack and offload policy may not. |
| Performance | Medium | SD662 + 4 GB RAM is far below One UI 9's target; expect slow first boot and heavy memory pressure. |
| Storage | Low–Medium | The image itself fits; free `/data` is the constraint. |

## 7. What to change from the klee port

Do **not** blindly apply the klee fixes:

- `ro.product.product.name=a06xxx_klee`: MediaTek display/CWB workaround, not
  applicable to Qualcomm.
- klee vendor RIL patches (`libmtkmipc-ril.so`, `librilfusion.so`): MTK-only.
- `KleeFodTouch` / fingerprint position 4→2: designed for an under-display
  sensor; lime is side-mounted.
- `KleeToys` camera-ring LED app: Poco hardware.
- 120 Hz SecSettings patch: lime is a 60 Hz panel.
- `sepolicy/klee_o954.cil`, `camera-bgservice.cil` (MTK camera service) and
  `normal_install_enforcing.cil` (klee vendor): start from lime's own
  `vendor_sepolicy.cil`, add only the denials the log shows.

Keep the *method*: build a base image, install via DSU, capture pstore/logcat,
make one small change per boot, use a module/overlay for quick iterations, and
only then rebuild the base.

## 8. Bring-up order

1. **Probe** — `tools/lime_probe.sh`, confirm DSU + storage + vendor API.
2. **Prove DSU first** — install a small AOSP/LineageOS Android 17 arm64-ab GSI
   with DSU Sideloader. If that does not boot, stop; the problem is the ROM/DSU,
   not One UI.
3. **Try an untouched One UI 9 GSI** — no modifications. Capture logs. This
   tells you whether the vendor gap is fatal before spending time on overlays.
4. **Minimal lime overlay** — density, disable Samsung Camera, side-fingerprint
   handling, no-op vendor props. One change per boot.
5. **HAL fixes** — audio, RIL, Wi-Fi/Bluetooth, camera, fingerprint, in that
   order, driven by denials and logcat.
6. **Only after it boots** — performance, Samsung apps, Galaxy AI, theming.

## 9. Acceptance criteria for "working"

A build is not "working" until, on the actual lime:

- it boots to setup and survives a reboot;
- Wi-Fi, mobile data, calls and SMS work;
- audio (speaker, mic, headset) works;
- camera can take and save a photo;
- fingerprint or at least PIN unlock works;
- deep sleep does not drain the battery;
- `getenforce` is Enforcing, not Permissive.

Anything less is a test build.

## 10. Legal / safety

- This repository contains only GPL-2.0 scripts, notes and patches. Samsung and
  Xiaomi firmware remain their owners' property; you must obtain it yourself.
- DSU does not flash partitions, but a failed boot can still leave the phone in
  a boot loop until it falls back. Keep a backup and know how to get to
  fastboot/recovery.
- Never flash a Poco `super` or run the upstream release scripts on lime.

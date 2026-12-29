# Stock firmware inspection notes — Infinix Hot 7 Pro X625D

Read-only inspection of the user's stock firmware package, done to verify the
device layout and AVB assumptions used by the GSI build/flash runbook.

> These notes describe the stock **firmware package**, not a dump of the live
> phone. Stock package files are reference/emergency material and must **not**
> be flashed over a working phone just to test them. The live phone's own
> partitions still need backups (see `docs/flash-runbook.md`).

## Package

| Item | Value |
|---|---|
| Path on user storage | `/sdcard/Download/Infinix-Hot-7-Pro-X625D.zip` |
| Size | 2,247,450,765 bytes |
| SHA-256 | `1d7875425a231c6f57ba23ef603366c6654b3d1e5ac09f1e374c86756e0f7df8` |
| Entries | 41 files; scatter tool `v5.1852.00`, project `x625d_h623`, platform `MT6765` |
| Scatter file | `MT6765_Android_scatter.txt` (SHA-256 `805e5fcc6e2bc7b2a13982ef6c24b7131fcc3485d6b06fa4d20e2f6daacd7102`) |
| Checksum.ini | present (MTK scatter checksums, SHA-256 `f2c583c91ab8ddec8d22e31defdecc62f3ff257c2b8e903c25ee95fca3e5189f`) |
| Archive integrity | `unzip -t` passed: no errors in compressed data |

Extracted reference files and text evidence are under the git-ignored
`artifacts/firmware-stock/` directory locally (`boot.img`, `recovery.img`,
`vbmeta.img`, `dtbo.img`, `preloader.img`, `lk.img`, scatter, and
`evidence/vendor-*.prop`, `vendor-manifest.xml`, `vendor-fstab.mt6765`).

## Partition table (from scatter)

| Partition | Scatter size | Bytes | Notes |
|---|---:|---:|---|
| `boot` | `0x2000000` | 33,554,432 | 32 MiB; stock boot image, Android header v1 |
| `recovery` | `0x2000000` | 33,554,432 | 32 MiB; stock recovery image, Android header v1 |
| `vendor` | `0x2c000000` | 738,197,504 | ~704 MiB; ext4 inside sparse image |
| `system` | `0xed8ce000` | 3,985,432,576 | ~3.71 GiB — **earlier 3 GiB assumption was wrong** |
| `vbmeta` | `0xf32000` | 15,929,344 | Stock `vbmeta.img` file itself is only 4,096 bytes |
| `metadata` | `0x2000000` | 33,554,432 | 32 MiB; FDE footer referenced by vendor fstab |
| `para` | `0x80000` | 524,288 | 512 KiB; mounted/mapped as `/misc` (BCB) |
| `userdata` | `0xc0000000` | 3,221,225,472 | ~3 GiB; erased by flash runbook |
| `cache` | `0xc800000` | 209,715,200 | 200 MiB; erased by flash runbook |
| `dtbo` | `0x800000` | 8,388,608 | 8 MiB |

No separate `misc`, `product`, or `system_ext` partition appears in the
scatter. `system` and `vendor` are ext4; the stock `system.img`/`vendor.img`
inside the zip are Android sparse images.

## Boot / recovery / kernel

- Both `boot.img` and `recovery.img` start with `ANDROID!`, header version 1,
  page size 2048, board name `CY-X625D-H623-L`, cmdline
  `bootopt=64S3,32N2,64N2 buildvariant=user`.
- Stock kernel is gzip-compressed (9,160,494 bytes) and reports
  `Linux version 4.9.117+` built with Android clang 6.0.2.
- `boot.img` has `ramdisk_size = 0` (system-as-root, A-only). `recovery.img`
  carries a 6,750,273-byte ramdisk.
- SHA-256: `boot.img` `43e9539f8c883df84359a3146f31c72491c74f1dffb097d229bcd38706059e47`;
  `recovery.img` `3b936477e8924ee99c2920adf059bff0084696540d935edbdeeb6b3a4fd92199`.

The live phone's rooted recovery partition is expected to be the user's
Magisk-patched recovery, **not** this stock `recovery.img`. Keep this package's
stock images only as an emergency reference; never flash them in the normal
GSI flow.

## Vendor (stock Android 9)

- Android `9` / `PPR1.180610.011` / build `L-200917V256`, security patch
  `2020-09-05`, fingerprint `Infinix/H623L/Infinix-X625D:9/PPR1.180610.011/L-200917V256:user/release-keys`.
- `ro.product.first_api_level=28`, `ro.vndk.version=28`, `ro.zygote=zygote64_32`.
  Vendor compatibility matrix declares
  `<vendor-ndk><version>28</version></vendor-ndk>` and
  `<system-sdk><version>28</version></system-sdk>`.
- VINTF device manifest declares `target-level="3"` with HIDL HALs including
  audio 4.0/effects 4.0, fingerprint 2.1, graphics allocator/mapper/composer,
  keymaster/gatekeeper, radio, Wi-Fi, camera, sensors, etc. (manifest evidence
  saved locally as `evidence/vendor-manifest.xml`).
- Vendor fstab mounts `system` and `vendor` ext4, `userdata` with
  `forcefdeorfbe=/dev/block/platform/bootdevice/by-name/metadata`, `cache`
  ext4/formattable, and maps `para` to `/misc`, `boot` to `/boot`, `recovery` to
  `/recovery`, `vbmeta` to `/vbmeta`.
- **GSI variant:** X625D is single-slot (A-only) but **system-as-root**:
  `boot.img` has no ramdisk and vendor fstab mounts `system` at `/`. It must use
  phh's SAR target (`lineage_arm64_bgN`, historical `b` label), **not**
  `lineage_arm64_agN` (`a` is system-as-system / non-SAR). Both product/system
  and system_ext are folded into this legacy-GSI `system.img` because the
  device has no separate `product`/`system_ext` partitions.
- **Compatibility caveat:** Android 11 system with an Android 9 / vendor API 28
  vendor is the main untested risk for boot/HAL behavior. The GSI build uses
  phh's Treble patches and includes VNDK compatibility paths, but this remains
  unproven until first boot. Do not flash stock vendor/boot/recovery to "fix"
  an Android 11 boot failure without a separate diagnosis.

## AVB / vbmeta

- Stock `vbmeta.img`: 4,096 bytes, magic `AVB0`, AVB 1.0, signed with algorithm
  type 1 (SHA-256 RSA-2048), flags field at offset 120–123 is **0** (`00 00 00 00`).
- Descriptors: chain partitions `recovery` (rollback index 1) and `system`
  (rollback index 2), hash descriptors for `boot` and `dtbo`, and a hashtree
  descriptor for `vendor`.
- Therefore the runbook's manual patch — copy the **live phone's** backed-up
  `vbmeta.img` and set byte at offset 123 to `0x03` (bits 0 and 1) — is
  consistent with this stock image layout. Derive the patched file from the
  device backup, not from the firmware zip, unless you deliberately accept
  firmware-version mismatch risk.
- Disabling verification is required because a custom `system` no longer
  matches the stock chain descriptor/root digest. The stock `boot`, `recovery`,
  `vendor`, and `dtbo` remain untouched.

## Compatibility analysis (source-level, device untested)

Check against AOSP Android 11 (`android-11.0.0_r46`) and the stock vendor
image; these are static expectations only. The built image still has to be
inspected and then tried on hardware.

- **VINTF:** `scripts/check-vintf-compat.py` compares AOSP's framework
  compatibility matrix level 3 (`compatibility_matrix.3.xml`) with the stock
  vendor manifest at the HAL-interface/fqname level. Result: all 10 required
  HAL entries are satisfied (audio 4.0, audio.effect 4.0, drm 1.1 via
  clearkey/widevine fqnames, gatekeeper 1.0, allocator 2.0, composer 2.1-2,
  mapper 2.0-1, health 2.0, keymaster 3.0, media.omx 1.0). Manifest declares
  `target-level="3"`. Evidence: `tmp/vintf-fcm3-check.txt` (local).
- **SELinux split policy:** vendor `/vendor/etc/selinux` has
  `plat_sepolicy_vers.txt` = `28.0`, `vendor_sepolicy.cil`,
  `plat_pub_versioned.cil`, and only the old precompiled hash
  `precompiled_sepolicy.plat_and_mapping.sha256` (no `system_ext`/`product`
  hashes). AOSP 11 `FindPrecompiledSplitPolicy()` therefore rejects vendor's
  precompiled policy and `LoadSplitPolicy()` compiles at boot with
  `/system/bin/secilc` from `/system/etc/selinux/plat_sepolicy.cil` +
  `/system/etc/selinux/mapping/28.0.cil` (+ `28.0.compat.cil` if present) +
  optional system_ext/product policy/mapping + vendor `plat_pub_versioned.cil`
  and `vendor_sepolicy.cil`. `selinux_policy_system` is pulled in by
  `base_system.mk`; `PLATFORM_SEPOLICY_COMPAT_VERSIONS` includes `28.0`.
- **VNDK 28:** stock vendor `/vendor/default.prop` sets `ro.vndk.version=28`;
  AOSP 11 loads system props then vendor `default.prop`/`build.prop` (later
  entries override), so the value is 28 at boot. PHH `vndk-detect` fails to
  find legacy `nonplat_sepolicy.cil` but `rw-system.sh` falls back to
  `ro.vndk.version`; MT6765 workarounds (stagefright ccodec/libminijail/
  stagefright_foundation bind mounts) apply for VNDK 26–29. The GSI inherits
  `PRODUCT_EXTRA_VNDK_VERSIONS` 27/28/29 and `vndk_apex_snapshot_package`.
- **FDE first boot:** stock fstab `forcefdeorfbe=/dev/block/.../metadata`
  makes `fs_mgr` set `key_loc` to the metadata block device and
  `encryption_options=aes-256-xts:aes-256-cts`. AOSP 11 `vold`/`vdc.rc`
  retain `on encrypt`, which `mount_all` triggers; vold encrypts userdata
  (default password, no UI), writes the key on metadata, then sets
  `ro.crypto.state=encrypted` / `ro.crypto.type=block` and restarts the
  framework. Old Android 9 `metadata` must still be erased before first boot.
- **GSI image layout / first stage:** AOSP 11 `build_image.py` builds
  `system.img` from `TARGET_ROOT_OUT` plus `TARGET_OUT` copied to `/system`.
  `rootdir-Android.mk` creates `/dev /proc /sys /system /data /data_mirror
  /odm /oem /acct /config /storage /mnt /apex /debug_ramdisk /linkerconfig`
  and symlinks `/init -> /system/bin/init`, `/bin`, `/etc`, `/bugreports`,
  `/d`, `/sdcard`; `BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE=ext4` makes `/vendor`
  a real directory, while `TARGET_COPY_OUT_PRODUCT=system/product` and
  `TARGET_COPY_OUT_SYSTEM_EXT=system/system_ext` make `/product` and
  `/system_ext` symlinks into `/system`. `BOARD_USES_METADATA_PARTITION=true`
  creates `/metadata` and `BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE=ext4` creates
  `/cache`. The build also enables `PRODUCT_USE_DYNAMIC_PARTITION_SIZE=true`;
  the verifier still requires a raw ext4 image within the X625D `system`
  partition size. `FirstStageMain` mounts `/dev`, `/dev/pts`, `/dev/socket`,
  `/proc`, `/sys`, `/sys/fs/selinux`, `/mnt`, and `/debug_ramdisk`; all tmpfs
  mountpoints except `/sys/fs/selinux` are verified created by rootdir.
  `LoadKernelModules` scans only `/lib/modules`, not `/vendor/lib/modules`;
  ueventd's modalias handler includes `/vendor/lib/modules`, and vendor
  daemons own connectivity/perf modules (untested). Verify the built image
  contains SELinux mapping 28.0, VNDK apexes and `vdc.rc`.
- **Flattened APEX / `ro.apex.updatable`:** `gsi_release.mk` sets
  `TARGET_FLATTEN_APEX := false` and
  `PRODUCT_INSTALL_EXTRA_FLATTENED_APEXES := true`. `mainline_system.mk`
  inherits `updatable_apex.mk`, which puts `ro.apex.updatable=true` in
  `PRODUCT_PROPERTY_OVERRIDES`, but `BoardConfigMainlineCommon.mk` sets
  `BOARD_PROPERTY_OVERRIDES_SPLIT_ENABLED := true` and
  `BoardConfigGsiCommon.mk` sets `BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := ext4`;
  in `build/core/main.mk` those overrides go to the built vendor
  `build.prop`, which is not flashed. Stock vendor supplies no
  `ro.apex.updatable`, so flashed `system.img` boots with it unset/false.
  `SetupMountNamespaces()` then does not `unshare(CLONE_NEWNS)`;
  `ActivateFlattenedApexesIfPossible()` bind-mounts every flattened APEX
  directory (with `apex_manifest.pb`) from `/system/apex`,
  `/system_ext/apex`, `/product/apex`, and `/vendor/apex` into
  `/apex/<manifest name>`, where `/system_ext/apex` resolves through the
  `/system_ext -> /system/system_ext` symlink. Any bind-mount failure returns
  false and makes `init` fatal (`init.cpp:783-785`). `apexd` sees updatable
  false, calls `onAllPackagesActivated()`, and exits 0. Unflattened `.apex`
  files remain in `/system/apex`; flattened dirs live under
  `/system/system_ext/apex` and are checked by the verifier (e.g.
  `com.android.art`, `com.android.i18n`, `com.android.runtime`,
  `com.android.tzdata`, `com.android.os.statsd`, `com.android.conscrypt`).
  Runtime bind-mount success remains device-untested.
- **Binder devices (binderfs incompatibility):** stock kernel has
  `CONFIG_ANDROID_BINDER_IPC=y`, `CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"`,
  and no `CONFIG_ANDROID_BINDERFS` (nor `CONFIG_ANDROID_BINDER_IPC_32BIT`).
  AOSP 11 `system/core/rootdir/init.rc` mounts binderfs and symlinks
  `/dev/{binder,hwbinder,vndbinder}` to it, which fails on a kernel without
  binderfs. `patches/source/0001-system_core-use-ueventd-binder-nodes-without-binderfs.patch`
  removes that block; AOSP 11 `/system/etc/ueventd.rc` keeps the stock-style
  0666 `/dev/{binder,hwbinder,vndbinder}` rules so ueventd creates the nodes
  from the kernel's binder devices, matching stock Android 9 behavior.
- **Cgroups / lmkd:** stock kernel has `CONFIG_CGROUPS=y`,
  `CGROUP_FREEZER=y`, `CGROUP_CPUACCT=y`, `CGROUP_SCHED=y`,
  `CGROUP_SCHEDTUNE=y`, `CGROUP_BPF=y`, `CGROUP_DEBUG=y`, `CPUSETS=y`, but
  `MEMCG=n`, `BLK_CGROUP=n`, `CGROUP_DEVICE=n`, `CGROUP_PIDS=n`,
  `CGROUP_PERF=n`, `SCHED_AUTOGROUP=n`. AOSP 11 `cgroups.json` expects v1
  controllers at `/dev/blkio` 0755, `/dev/cpuctl` 0755, `/acct` 0555,
  `/dev/cpuset` 0755, `/dev/memcg` 0700 root:system, `/dev/stune` 0755, plus
  cgroup v2 `/sys/fs/cgroup` 0755 with child `freezer` 0755.
  `CgroupSetup()` returns false only if not pid 1, JSON load fails,
  `/dev/cgroup_info` creation fails, `WriteRcFile` fails, or `fchmodat` fails;
  per-controller mount/setup failures only log warnings and leave that
  controller unmarked `MOUNTED`. `SetupCgroupsAction` failure is non-fatal.
  `TaskProfiles::Load` warns/omits actions whose controller is missing, and
  `SetProcessProfiles`/`SetTaskProfiles` return true even when an action is
  omitted or fails. Software `schedtune`/`cpuset`/`cpu` profiles remain
  available; memory/blkio profiles are omitted, and the 4.9 kernel lacks the
  cgroup v2 freezer interface read by
  `CachedAppOptimizer.isFreezerSupported()` (expected to disable app freezer).
  `lmkd.rc` starts `lmkd` as critical with `writepid
  /dev/cpuset/system-background/tasks`; a writepid failure is logged as an
  error but does not abort service start. Stock kernel has
  `CONFIG_ANDROID_LOW_MEMORY_KILLER=y` + built-in shrinker; lmkd checks
  `/sys/module/lowmemorykiller/parameters/minfree` for the in-kernel interface
  and its `/proc/lowmemorykiller` open failure does not fail init. Actual
  behavior still needs device testing.
- **Vendor init parsing:** AOSP 11 `ParseConfigDir` parses only regular files
  directly inside one directory, sorted, without recursion. `/vendor/etc/init/*.rc`
  is parsed, while `factory_init.rc`/`meta_init.rc` under `/vendor/etc/init/hw/`
  are not auto-parsed; `init.mt6765.rc` is reached via
  `import /vendor/etc/init/hw/init.${ro.hardware}.rc`. Stock rc files contain
  no `namespace`/`enternamespace` commands. A11 `ServiceParser` ignores
  duplicate service definitions (logs an error) unless `override` is set.
  Simulating A11 import traversal loads 97 vendor rc files (init.mt6765.rc +
  absolute imports + top-level `/vendor/etc/init/*.rc`) with no duplicate
  loaded files, no duplicate vendor service names, and no collisions with
  A11 rootdir core services (`adbd`, `console`, `ueventd`, `zygote*`). After
  `SwitchRoot()` the cwd is `/`, so stock relative imports
  (`init.mt6765.usb.rc`, `vendor.mediatek.hardware.power@2.0-init.rc`) fail
  non-fatally; the former is already loaded by absolute import and the
  latter is parsed directly from `/vendor/etc/init`. Stock imports of
  `/FWUpgradeInit.rc`, `/vendor/etc/init/hw/init.mal.rc`,
  `/vendor/etc/init/hw/init.volte.rc`, and `/system/etc/init/hw/init.aee.rc`
  point to files absent in the stock firmware (`debugfs` listing of
  `/vendor/etc/init/hw` confirms only `init.aee.rc` exists, under vendor), so
  those too only log non-fatal errors. Stock vendor supplies
  `/vendor/bin/vndservicemanager` (confirmed by `debugfs`) and
  `/vendor/etc/init/vndservicemanager.rc`, covering the `vndservicemanager`
  service that A11 `init.rc` starts; vendor rc also starts
  `servicemanager`/`hwservicemanager` by name, which A11 system rc defines.

## Emergency fallback

If fastboot/ADB is lost completely, this zip + `MT6765_Android_scatter.txt` is
the last-resort SP Flash Tool package on a borrowed PC. Prefer SP Flash Tool
**Download Only** (or Firmware Upgrade only if the tool/package instructions
require it) and avoid **Format All + Download**, which can erase calibration /
NVRAM / IMEI areas. Do not flash `preloader`, `lk`/`lk2`, `seccfg`, `nvram`,
`nvdata`, `nvcfg`, `persist`, `proinfo`, or `protect_*` unless a specific
recovery procedure says to; the normal GSI flow never touches them.

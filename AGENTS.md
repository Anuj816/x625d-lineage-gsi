# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build a source-built LineageOS 18.1 (Android 11) GApps GSI raw `system.img`
  for Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) via free GitHub
  Actions (`Anuj816/x625d-lineage-gsi`), then flash `system` only via
  Bugjaeger/fastboot; preserve stock vendor/kernel/boot/recovery and existing
  recovery-partition Magisk. Never relock; verified live backups first.

## Current state (2026-12-29)
- Target: `lineage_arm64_bgN-userdebug`, arm64 GApps SAR legacy GSI, raw ext4,
  no bundled su, limited dexpreopt, VNDK 27/28/29.
- Local preflight passed: 32 projects, 161 patches strictly applied, clean.
- Commits on `main`: up to `acbb7c1` (CI run log), then `1ddd766`
  (stub `compatibility-device-util-axt`; binderfs source patch; docs/CI
  updates). `1ddd766` not yet CI-tested.
- Run `52519725322` on `9fc8f4d` failed at Soong analysis:
  `"PermissionControllerOutOfProcessTests" depends on undefined module
  "compatibility-device-util-axt"`; log `tmp/run-52519725322-failed.log`.
- `1ddd766` adds empty `compatibility-device-util-axt` stub
  (`sdk_version: "test_current"`) and strict source patch
  `patches/source/0001-system_core-use-ueventd-binder-nodes-without-binderfs.patch`
  applied after upstream patches, recorded in `source-patches.txt`.
- Stock facts: scatter `x625d_h623`; `system` 3,985,432,576 B, `vendor`
  738,197,504 B, boot/recovery 33,554,432 B, vbmeta 4,096 B AVB0 flags 0,
  metadata 32 MiB, para `/misc`; Android 9 A-only SAR, ramdisk=0, VINTF
  target-level 3, VNDK 28, sepolicy 28.0, vendor fstab `forcefdeorfbe` ->
  metadata.
- Compatibility findings (source-level, device untested):
  - Stock kernel has binder IPC + `ANDROID_BINDER_DEVICES` but no binderfs;
    patch removes A11 init.rc binderfs mount/symlinks; ueventd.rc creates
    `/dev/{binder,hwbinder,vndbinder}` 0666. CI/verify checks enforce this.
  - A11 `ParseConfigDir` is non-recursive, sorted, regular files only; vendor
    rc has no namespace commands; duplicate services ignored unless override.
  - A11 split SELinux compiles with `secilc` from plat policy + mapping 28.0;
    vendor `ro.vndk.version=28` wins; FDE first boot via metadata traced
    (`queue_fs_event` -> `vdc enablecrypto`, default password).
  - A11 init first stage reads DT fstab only (`/vendor` wait,avb); patched
    vbmeta + unlocked bootloader (`verifiedbootstate=orange`) needed.
  - A11 `ro.apex.updatable=true` (mainline_system); mount namespaces set up
    unconditionally. Stock kernel has `CONFIG_NAMESPACES=n`, `OVERLAY_FS=n`,
    `DEVTMPFS=n`, `MEMCG=n`, `CGROUP_PIDS=n`, `CGROUP_DEVICE=n`,
    `BLK_CGROUP=n`; impact on unshare/apexd/cgroups/lmkd/ActivityManager is a
    critical audit item.
- Live backups not taken; nothing flashed; boot/FDE/Magisk/hardware unknown.

## Key paths
- `docs/superpowers/{specs,plans}/` — design spec and plan.
- `docs/flash-runbook.md` — preflight, backups, vbmeta patch, rollback.
- `docs/stock-firmware-notes.md` — stock firmware + compatibility evidence.
- `scripts/pins.env`, `scripts/build-gsi.sh` — pins and CI pipeline.
- `patches/soong-stubs/`, `patches/source/` — excluded-module stubs and
  strict post-stack source fixes.
- `scripts/verify-image.sh`, `scripts/check-vintf-compat.py` — verifiers.
- `tmp/firmware-re/`, `artifacts/firmware-stock/` — RE evidence (gitignored).

## Decisions / constraints
- Strict patches (no skip/fuzz), overlay `patches/fixes/` onto pinned
  `lineage_patches_unified`, verify commit counts + clean trees before sourcefix.
- CI: ubuntu-22.04, 350-min timeout, pinned actions, built-in `GITHUB_TOKEN`
  (never commit/print pasted PAT; user should rotate it). Prerelease tag
  `a11-gsi-run-${run_number}-${run_attempt}`.
- Never flash boot/recovery/vendor/dtbo/preloader/LK; flash `system` only;
  patched-copy vbmeta byte 123 `|=0x03`; wipe userdata/cache/metadata; erase
  `para` if stuck; never relock.

## Next steps / blockers
- Push `1ddd766` + AGENTS update, dispatch CI, watch to completion. Fix any
  next undefined module/compile error and dispatch again.
- Finish compatibility audit: cgroups2/v1 + lmkd/ActivityManager, apexd/loop/
  root layout/first-stage on no-ramdisk SAR, remaining vendor rc behavior.
- On build success: download artifact/release, verify raw ext4/SAR props/GApps/
  no-su/SELinux mapping/VNDK 28/vdc.rc/VINTF/binderfs, record SHA-256/URLs.
- Before flashing: user must rotate PAT, complete verified live backups and
  fastboot round-trip test. Never claim boot until tested on device.

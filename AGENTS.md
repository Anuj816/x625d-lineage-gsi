# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build a source-built LineageOS 18.1 (Android 11) GApps GSI `system.img`
  for Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) via free GitHub
  Actions (`Anuj816/x625d-lineage-gsi`), then flash `system` only via
  Bugjaeger/fastboot; keep stock vendor/kernel/boot/recovery + existing
  recovery-partition Magisk. Never relock; verified live backups first.

## Current state (2026-12-29)
- Local authoritative preflight passed: 32 projects at branch tips, 161
  patches strictly applied, clean trees (`PREFLIGHT_OK`).
- Committed/pushed fixes: `11c1fbf` (kernel/configs), `acaf8f5`
  (test/suite_harness), `2352bc9` (VTS stubs), `7e83042` (moved stubs to
  `patches/soong-stubs/Android.bp`; added `vts_target_tests_defaults`,
  `cts_defaults`). `main` = `7e83042`.
- CI run `52507785313` dispatched on `7e83042`; watcher PID 27520 writes
  `tmp/run-52507785313-watch.log` every 60 s. Last known: step `7:Build GSI`
  in progress since 2026-12-29T11:15:12Z.
- Prior run `52504125591` failed 11:04:04Z at Soong analysis (undefined
  `vts_target_tests_defaults`, `cts_defaults`); log
  `tmp/run-52504125591-failed.log`. Fix is under test now.
- Target `lineage_arm64_bgN-userdebug`: A-only SAR, arm64 GApps, raw ext4, no
  PHH/Lineage su, `WITH_SU=false`, limited dexpreopt; inherits VNDK
  `PRODUCT_EXTRA_VNDK_VERSIONS` 27/28/29. Raw release asset only if <2 GiB,
  `.xz` always, workflow artifact holds raw.
- Stock firmware facts: zip 2,247,450,765 B SHA-256 `1d7875425a23...e0f7df8`;
  scatter `x625d_h623`; `system` 3,985,432,576 B, `vendor` 738,197,504 B,
  boot/recovery 33,554,432 B, vbmeta 4,096 B AVB0 flags 0, metadata 32 MiB,
  para 512 KiB (mapped `/misc`). Android 9, A-only SAR, ramdisk=0, VINTF
  target-level 3, VNDK 28, sepolicy 28.0, vendor fstab `forcefdeorfbe` ->
  metadata (non-footer FDE key store).
- Source-level compatibility (not device-tested):
  - A11 vold/`vdc.rc` retains FDE; `mount_all` triggers `encrypt`; stock
    fstab key_loc=metadata; first boot sets `ro.crypto.state=encrypted`,
    `ro.crypto.type=block`.
  - A11 init rejects vendor's old precompiled policy hash, then compiles
    with `/system/bin/secilc` from `/system/etc/selinux/plat_sepolicy.cil`
    + `mapping/28.0.cil` + `28.0.compat.cil` + vendor files. Verify these
    exist in the built image (`plat_mapping_file`, `plat_28.0.cil`,
    `28.0.compat.cil`; `selinux_policy_system` is in `base_system.mk`).
  - PHH `vndk-detect` missing `nonplat_sepolicy.cil` is harmless: vendor
    `default.prop` sets `ro.vndk.version=28`, which wins at boot and is the
    fallback in `rw-system.sh`; MT6765 workarounds apply for vndk<=28.
  - GSI root layout (`build_image.py` + `rootdir-Android.mk`): image root has
    `/system`, `/system/system_ext`, `/system/product`, plus symlinks
    `/system_ext -> /system/system_ext`, `/product -> /system/product`,
    `/etc -> /system/etc`. VNDK apexes expected under
    `/system/system_ext/apex/` (verify exact form after build).
  - `scripts/check-vintf-compat.py` (new, untracked): FCM3 vs stock vendor
    manifest = all 10 required HAL entries satisfied at interface level
    (`tmp/vintf-fcm3-check.txt`).
- Live backups not taken; nothing flashed; boot/FDE/Magisk/hardware unknown.

## Key paths
- `docs/superpowers/{specs,plans}/` — design spec and implementation plan.
- `docs/flash-runbook.md` — preflight, backups, vbmeta patch, rollback.
- `docs/stock-firmware-notes.md` — stock firmware evidence.
- `scripts/pins.env`, `scripts/build-gsi.sh` — pins and CI pipeline.
- `scripts/verify-image.sh`, `scripts/check-vintf-compat.py` — verifiers.
- `patches/soong-stubs/Android.bp` — empty defaults for excluded test modules.
- `tmp/firmware-re/`, `artifacts/firmware-stock/` — RE evidence.

## Decisions / constraints
- Strict patches (no skip/fuzz), overlay `patches/fixes/` onto pinned
  `lineage_patches_unified`, verify per-project commit counts + clean trees.
- CI: ubuntu-22.04, `timeout-minutes: 350`, pinned actions, built-in
  `GITHUB_TOKEN` (never commit/print the user's pasted PAT; user should rotate
  it). Prerelease tag `a11-gsi-run-${run_number}-${run_attempt}`.
- Never flash boot/recovery/vendor/dtbo/preloader/LK; flash `system` only;
  patched-copy vbmeta byte 123 `|=0x03`; wipe userdata/cache/metadata; erase
  `para` if stuck; never relock.

## Next steps / blockers
- Watch run `52507785313`; on new Soong/build failure, inspect logs, fix, push,
  dispatch. On success: download artifact/release, verify raw ext4/SAR props/
  GApps/no-su/SELinux mapping/VNDK 28/vdc.rc/VINTF, record SHA-256/URLs,
  update docs/runbook/AGENTS.
- Before any flash: user must rotate PAT, complete verified live backups and
  fastboot round-trip test. Do not claim boot until tested on device.

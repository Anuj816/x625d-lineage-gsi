# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build a source-built LineageOS 18.1 (Android 11) GApps GSI `system.img`
  for Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) on free GitHub
  Actions (`Anuj816/x625d-lineage-gsi`), then flash `system` only via
  Bugjaeger/fastboot while keeping stock vendor/kernel/boot/recovery and the
  existing recovery-partition Magisk intact. Never relock; back up first.

## Current state
- Design spec, implementation plan, README, flash runbook, scripts, verifier
  and workflow are written. Local authoritative preflight passed 2026-12-29:
  32 projects at branch tips, all 161 patches strictly applied, clean trees
  (`PREFLIGHT_OK all patch groups applied cleanly (161 commits)`).
- Stock firmware analyzed read-only: `/sdcard/Download/Infinix-Hot-7-Pro-X625D.zip`
  (2,247,450,765 B, SHA-256 `1d7875425a231c6f57ba23ef603366c6654b3d1e5ac09f1e374c86756e0f7df8`),
  scatter `x625d_h623`; `system` 3,985,432,576 B, `vendor` 738,197,504 B,
  boot/recovery 33,554,432 B, vbmeta 4,096 B AVB0 flags 0, metadata 32 MiB,
  para 512 KiB. Stock is Android 9, A-only SAR, ramdisk_size=0, VINTF
  target-level 3, VNDK 28, sepolicy 28.0, 62 HALs; stock vendor fstab mounts
  system at `/` and uses `forcefdeorfbe=.../metadata`, key on metadata.
- Target: `lineage_arm64_bgN-userdebug` (A-only SAR, arm64 GApps GSI, raw ext4,
  no PHH/Lineage su). Inherits `aosp_arm64_ab` -> `legacy_gsi_release` ->
  `gsi_release`: `PRODUCT_EXTRA_VNDK_VERSIONS` 27/28/29. `WITH_SU=false`,
  limited dexpreopt, `TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true`; dynamic raw
  system size = content + reserved (partition max above; release raw only if
  <2 GiB, `.xz` always, workflow artifact holds raw).
- CI fixes committed/pushed: `11c1fbf` (kernel/configs restore), `acaf8f5`
  (test/suite_harness restore), `2352bc9` (initial VTS stub defaults).
- Run `52504125591` on `2352bc9` failed at Soong analysis after ~13 min
  (`tmp/run-52504125591-failed.log`): `VtsHalTargetTestDefaults` ->
  undefined `vts_target_tests_defaults` (from excluded `test/vts`), and MTS
  tests in system/timezone + external/conscrypt -> undefined `cts_defaults`
  (from excluded `cts/Android.bp`). Current fix (commit pending): moved stubs
  to `patches/soong-stubs/Android.bp` and added `vts_target_tests_defaults`
  (`cc_defaults`) and `cts_defaults` (`java_defaults`); build script installs
  it at `vendor/x625d/soong-stubs/Android.bp` and records its SHA-256.
- Runtime compatibility analysis (source-level, untested on device):
  - A11 vold still implements FDE; `vdc.rc` has `on encrypt` and `vdc` is in
    base_system.mk. Stock fstab `forcefdeorfbe` sets key_loc to metadata;
    A11 init `mount_all` triggers `encrypt` and vold encrypts then sets
    `ro.crypto.state=encrypted`/`ro.crypto.type=block`. Standard A11 GSI path.
  - Stock vendor `/etc/selinux` has `plat_policy_vers.txt`=28.0,
    `vendor_sepolicy.cil`, `plat_pub_versioned.cil`, old precompiled hash
    `precompiled_sepolicy.plat_and_mapping.sha256` (no system_ext/product
    hashes). A11 `FindPrecompiledSplitPolicy` rejects this, so init must
    compile with `/system/bin/secilc` using system `plat_sepolicy.cil` +
    `mapping/28.0.cil` (+ `28.0.compat.cil`) + vendor files. Build rules
    `selinux_policy_system` require `plat_mapping_file`, compat mappings,
    `secilc`; verify these are in the built image.
  - Stock vendor `/etc/selinux` lacks `nonplat_sepolicy.cil`, so PHH
    `vndk-detect` grep fails; harmless because stock `/vendor/default.prop`
    has `ro.vndk.version=28`, loaded by A11 property_service after system
    props (map override), and `rw-system.sh` falls back to `ro.vndk.version`.
    `vndk.rc` post-fs `setprop ro.vndk.version` fails harmlessly once set.
  - VNDK 27/28/29 packages are pulled via `legacy_gsi_release.mk` ->
    `gsi_release.mk`; `media_system_ext.mk` includes
    `vndk_apex_snapshot_package`; flattened VNDK apexes expected under
    `/system/system_ext/apex/com.android.vndk.v28/`.
  - VINTF FCM3 required HAL entries appear satisfied by vendor manifest
    (drm@1.1 fqnames clearkey/widevine; omx@1.0 both interfaces default).
- Live backups not yet taken; no image flashed; boot, FDE first boot, Magisk
  on A11 and hardware (RIL/Wi-Fi/BT/audio/camera/FPS/display/sensors) unknown.

## Key paths
- `docs/superpowers/specs/2026-12-28-x625d-lineage18-gsi-design.md` — spec.
- `docs/superpowers/plans/2026-12-28-x625d-lineage18-gsi-build.md` — plan.
- `docs/flash-runbook.md` — device preflight, backups, vbmeta patch, rollback.
- `docs/stock-firmware-notes.md` — stock firmware evidence.
- `scripts/pins.env` — pinned repos/target; `scripts/build-gsi.sh` — pipeline.
- `scripts/verify-image.sh` — image verifier; `patches/fixes/` — forward ports.
- `patches/soong-stubs/Android.bp` — empty defaults for excluded VTS/CTS-test
  modules referenced by unbuilt test targets.
- `tmp/firmware-re/` — stock/AOSP source analysis; `artifacts/` — outputs.

## Decisions / constraints
- Strict patches: any failure fails; no skip/fuzz; overlay forward-ported
  `patches/fixes/` onto pinned `lineage_patches_unified`; verify per-project
  commit counts + clean trees. Never name array `GROUPS` (use `PATCH_GROUPS`).
- CI: ubuntu-22.04, `timeout-minutes: 350`, manual dispatch, pinned actions,
  built-in `GITHUB_TOKEN` (no PAT in repo/logs), prerelease tag
  `a11-gsi-run-${run_number}-${run_attempt}`. Pasted PAT must be rotated by
  user; never print it.
- Never flash boot/recovery/vendor/DTBO/preloader/LK; flash `system` only,
  preserved patched-copy `vbmeta` byte 123 `|=0x03` (or fastboot flags), wipe
  userdata/cache/metadata, clear `para` if stuck; never relock.

## Next steps / blockers
- Commit/push `soong-stubs` change and dispatch a new workflow run; monitor to
  completion and iterate if another Soong/build failure occurs.
- On build success: verify raw ext4 size/SAR props/GApps/no-su/SELinux
  mapping 28.0/VNDK 28 apex+libs/VINTF matrices/vdc.rc, record SHA-256 and
  artifact/release URLs, update docs/runbook/AGENTS.
- Keep FDE first-boot flow and compatibility unknowns explicit; do not claim
  boot until tested. User must rotate pasted PAT and complete verified live
  backups before any flash.

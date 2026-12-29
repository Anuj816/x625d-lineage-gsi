# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build a source-built LineageOS 18.1 (Android 11) GApps GSI `system.img`
  for Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) via free GitHub
  Actions (`Anuj816/x625d-lineage-gsi`), then flash `system` only via
  Bugjaeger/fastboot; keep stock vendor/kernel/boot/recovery + existing
  recovery-partition Magisk. Never relock; verified live backups first.

## Current state (2026-12-29)
- Local preflight passed: 32 projects, 161 patches strictly applied, clean.
- Committed fixes: `11c1fbf`, `acaf8f5`, `2352bc9`, `7e83042`, `f54d688`,
  `22937c6`, `d9e18b1`, `143eae5`. `main` includes `143eae5`.
- Run `52512956730` on `22937c6` failed 2026-12-29T11:58Z at Soong:
  undefined `py-six`, `jsonlib`, `py-httplib2`, `py-oauth2client`,
  `platform-test-annotations`. Log `tmp/run-52512956730-failed.log`.
- `d9e18b1` + `143eae5` fix that: re-add AOSP r46 Python closure
  `external/python/{six,httplib2,oauth2client,pyasn1,pyasn1-modules,rsa}`
  (`vts,pdk` projects dropped by `-vts`), pin peeled SHAs and check
  Android.bp files; stub `platform-test-annotations`; vendor real cts
  `com.android.json.stream` sources as `jsonlib` because protologtool is built
  for systemimage; README updated.
- CI run `52519725322` dispatched 2026-12-29T12:23Z on `9fc8f4d`; watcher
  writes `tmp/run-52519725322-watch.log`.
- Target `lineage_arm64_bgN-userdebug`: A-only SAR, arm64 GApps, raw ext4, no
  PHH/Lineage su, `WITH_SU=false`, limited dexpreopt; VNDK 27/28/29.
- Stock facts: scatter `x625d_h623`; `system` 3,985,432,576 B, `vendor`
  738,197,504 B, boot/recovery 33,554,432 B, vbmeta 4,096 B AVB0 flags 0,
  metadata 32 MiB, para `/misc`. Android 9, A-only SAR, ramdisk=0, VINTF
  target-level 3, VNDK 28, sepolicy 28.0, vendor fstab `forcefdeorfbe` ->
  metadata (non-footer FDE key store).
- Source-level compatibility (not device-tested):
  - A11 vold/`vdc.rc` retains FDE; `mount_all` triggers `encrypt`; stock
    fstab key_loc=metadata; first boot sets `ro.crypto.state=encrypted`,
    `ro.crypto.type=block`.
  - A11 init rejects vendor's old precompiled policy hash, then compiles with
    `/system/bin/secilc` from `/system/etc/selinux/plat_sepolicy.cil` +
    `mapping/28.0.cil` + `28.0.compat.cil` + vendor files. Verify these in the
    built image (`plat_mapping_file`, `plat_28.0.cil`, `28.0.compat.cil`).
  - PHH `vndk-detect` missing `nonplat_sepolicy.cil` is harmless: vendor
    `default.prop` sets `ro.vndk.version=28`, which wins at boot and is the
    fallback in `rw-system.sh`; MT6765 workarounds apply for vndk<=28.
  - GSI root layout: image root has `/system`, `/system/system_ext`,
    `/system/product`, symlinks `/system_ext -> /system/system_ext`,
    `/product -> /system/product`, `/etc -> /system/etc`; `/vendor` dir.
  - `scripts/check-vintf-compat.py`: FCM3 vs stock vendor manifest = all 10
    required HAL entries satisfied at interface level (`tmp/vintf-fcm3-check.txt`).
  - Stock boot appended DT fstab only defines `/vendor` (wait,avb);
    `ReadFirstStageFstab()` uses DT fstab exclusively. `/vendor` avb triggers
    `AvbHandle::Open()`; patched vbmeta with VERIFICATION_DISABLED yields
    `kVerificationDisabled`, so `/vendor` mounts directly if bootloader is
    unlocked (`verifiedbootstate=orange`).
- Live backups not taken; nothing flashed; boot/FDE/Magisk/hardware unknown.

## Key paths
- `docs/superpowers/{specs,plans}/` — design spec and plan.
- `docs/flash-runbook.md` — preflight, backups, vbmeta patch, rollback.
- `docs/stock-firmware-notes.md` — stock firmware evidence.
- `scripts/pins.env`, `scripts/build-gsi.sh` — pins and CI pipeline.
- `scripts/verify-image.sh`, `scripts/check-vintf-compat.py` — verifiers.
- `patches/soong-stubs/` — stubs for excluded projects + vendored cts json.
- `tmp/firmware-re/`, `artifacts/firmware-stock/` — RE evidence.

## Decisions / constraints
- Strict patches (no skip/fuzz), overlay `patches/fixes/` onto pinned
  `lineage_patches_unified`, verify commit counts + clean trees.
- CI: ubuntu-22.04, `timeout-minutes: 350`, pinned actions, built-in
  `GITHUB_TOKEN` (never commit/print pasted PAT; user should rotate it).
  Prerelease tag `a11-gsi-run-${run_number}-${run_attempt}`.
- Never flash boot/recovery/vendor/dtbo/preloader/LK; flash `system` only;
  patched-copy vbmeta byte 123 `|=0x03`; wipe userdata/cache/metadata; erase
  `para` if stuck; never relock.

## Next steps / blockers
- Push `143eae5` + AGENTS update, dispatch new CI run, start watcher. On new
  Soong/build failure inspect logs, fix, push, dispatch.
- On success: download artifact/release, verify raw ext4/SAR props/GApps/no-su/
  SELinux mapping/VNDK 28/vdc.rc/VINTF, record SHA-256/URLs, update docs/AGENTS.
- Before flashing: user must rotate PAT, complete verified live backups and
  fastboot round-trip test. Never claim boot until tested on device.

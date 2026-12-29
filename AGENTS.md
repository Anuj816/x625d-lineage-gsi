# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build a source-built LineageOS 18.1 (Android 11) GApps GSI `system.img` for
  Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) on free GitHub Actions
  (public repo `Anuj816/x625d-lineage-gsi`), then flash `system` only via
  Bugjaeger/fastboot while keeping stock vendor/kernel/boot/recovery and the
  existing recovery-partition Magisk intact.

## Current state
- Design spec, implementation plan, README, and flash runbook written.
- Scaffold created: `scripts/pins.env`, `scripts/build-gsi.sh`,
  `scripts/verify-image.sh`, `scripts/tests/test-verify-image.sh`,
  `scripts/preflight-patches.sh`, `.github/workflows/build-a11-gsi.yml`.
- Local checks pass: YAML parse, `bash -n`, verifier failure-mode tests,
  `git diff --cached --check`, staged secret scan.
- Authoritative preflight passed 2026-12-29: 32 projects at current branch
  tips, all 161 patches applied by upstream `apply_patches.sh` (`git am`),
  commit counts + clean trees verified:
  `PREFLIGHT_OK all patch groups applied cleanly (161 commits)`
  (`tmp/preflight/run.log`; clones removed after passing).
- Two upstream patches required forward-ports for 2026-12 drift; fixed copies
  in `patches/fixes/` are overlaid by `scripts/build-gsi.sh` (logged in
  `patch-overlays.txt`) and by `scripts/preflight-patches.sh`.
- Public repo created and pushed: `Anuj816/x625d-lineage-gsi`, branch `main`,
  commit `9277ab8e96591c05a7fa6baa97df7ad0dbd1cf47`.
- CI run `52426664976` failed at `Build GSI` (15m24s): Soong minibootstrap
  `hardware/interfaces/compatibility_matrices/build/Android.bp` needed module
  `kernel-config-soong-rules`; `-vts` excluded `kernel/configs`.
  Logs: `tmp/run-52426664976/`, `tmp/run-52426664976-failed.log`.
- Fix (local commit pending): local manifest `<remove-project name="kernel/configs">`
  + re-add at AOSP `refs/tags/android-11.0.0_r46`, `groups="pdk"`; guard checks
  source file/module after sync. Verified with repo manifest: `-vts` still
  excludes all 31 VTS projects, output 827 projects, `kernel/configs` present
  and synced; file defines `kernel-config-soong-rules`.
- Firmware docs added: `docs/stock-firmware-notes.md`; `unzip -t` on firmware
  zip passed. Stock firmware located and analyzed read-only:
  `/sdcard/Download/Infinix-Hot-7-Pro-X625D.zip` (2.1 GB, SHA-256
  `1d7875425a231c6f57ba23ef603366c6654b3d1e5ac09f1e374c86756e0f7df8`),
  scatter project `x625d_h623` (2020-09-17). Extracted key images to
  `artifacts/firmware-stock/` (git-ignored). Verified `system` 0xed8ce000 =
  3,985,432,576 B (~3.71 GiB; previous 3 GiB assumption was wrong), `vendor`
  0x2c000000 = 738,197,504 B (~704 MiB), boot/recovery 33,554,432 B, vbmeta
  partition 0xf32000, stock `vbmeta.img` 4,096 B AVB0 with flags 0 at
  offset 120–123 (byte 123 patch valid; chains recovery+system, hashes
  boot/dtbo, hashtree vendor). Stock boot/recovery = Android header v1, kernel
  4.9.117+; stock vendor = Android 9, `ro.vndk.version=28`,
  `first_api_level=28`, VINTF target-level 3. `pins.env`, verifier max and
  runbook updated to firmware partition sizes (`SYSTEM_PARTITION_BYTES=3985432576`).
- Target: `lineage_arm64_bgN-userdebug` (raw ext4, GApps, no PHH/Lineage su).
  X625D is single-slot but SAR (`boot` ramdisk 0; vendor fstab mounts system at
  `/`), so phh's SAR `b` target is correct; `a` = system-as-system, wrong layout.
  Dynamic system size = content + 32 MiB reserved (not fixed 2 GiB).
  Pins in `scripts/pins.env`; base manifest `59af7b66...`; patch groups
  2+129+12+18 = 161, strict fatal order.

## Key paths
- `docs/superpowers/specs/2026-12-28-x625d-lineage18-gsi-design.md` — design/spec.
- `docs/superpowers/plans/2026-12-28-x625d-lineage18-gsi-build.md` — plan.
- `docs/flash-runbook.md` — device preflight, backups, vbmeta patch, flash/rollback.
- `scripts/build-gsi.sh` — full CI pipeline (sync→pins→patch→finalize→manifest→prune→swap→build→verify→package).
- `scripts/verify-image.sh` — strict raw ext4/GApps/props/no-su verifier.
- `scripts/preflight-patches.sh` + `tmp/preflight/` — local patch pre-check.
- `patches/fixes/` — two forward-ported upstream patch copies (strict overlay).
- `tmp/refs/` — reference trees/patches; `tmp/repo-init-test/` — repo test.
- `artifacts/` — CI/local outputs (git-ignored).

## Decisions / constraints
- Android 11 first; user has no PC, no physical buttons; Bugjaeger-only host
  except borrowed PC emergency; phone sometimes auto-enters fastboot on failure;
  normal boot currently has root (Magisk in recovery, `Ramdisk: No`).
- Never flash boot/recovery/vendor/preloader/LK/DTBO; never relock. Flash
  `system` + reversible stock-vbmeta byte-123 `|=0x03` (or fastboot flags) +
  wipe userdata/cache/metadata (and para if needed).
- Strict patches: any failure fails job; no skip/fuzz. Overlay `patches/fixes/`
  onto pinned `lineage_patches_unified` before apply; verify per-project commit
  count + clean tree after all four groups. Raw image only
  (`TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true`); raw released if <2 GiB, xz
  always; workflow artifact holds raw too.
- Never name a bash array `GROUPS` (reserved GIDs variable); use `PATCH_GROUPS`.
  `apply_patches.sh` runs `git clean -fdx`; set `GIT_CEILING_DIRECTORIES` and
  require every patched path to have `.git`.
- `WITH_SU=false`; lunch sets non-empty `LINEAGE_BUILD` (skips AOSP debug su).
  `board_config.mk:108` forces `WITH_DEXPREOPT=true`; use limited-preopt flags
  and record `dexpreopt.config` evidence.
- Workflow: ubuntu-22.04, manual dispatch, 350 min timeout, contents: write,
  built-in GITHUB_TOKEN only; actions pinned by SHA (`checkout v7.0.1`,
  `upload-artifact v7.0.2`, `free-disk-space`). No PAT/token in repo/logs;
  pasted PAT must be rotated by user.

- Run `52430027635` (on `11c1fbf`) failed at `Build GSI` after ~14 min:
  Soong bootstrap `unrecognized module type "tradefed_binary_host"` from
  `tools/asuite`, `test/mts`, `test/app_compat/csuite`; `-cts` excluded
  `test/suite_harness`, whose `build/Android.bp` defines bootstrap plugin
  `soong-suite-harness` registering that module type. Logs:
  `tmp/run-52430027635/build-logs-3-1/`.
- Fix pushed as `acaf8f5`: local manifest removes/re-adds `test/suite_harness`
  at AOSP `refs/tags/android-11.0.0_r46` (`groups="pdk"`); guard checks
  `build/Android.bp` + `tradefed_binary_host`; provenance records override;
  README updated. Workflow run `52499124856` dispatched 2026-12-29 10:16 UTC on
  `acaf8f5`: https://github.com/Anuj816/x625d-lineage-gsi/actions/runs/52499124856
  (watcher: `tmp/run-52499124856-watch.log`).
- Run `52499124856` (on `acaf8f5`) failed at Soong bootstrap after ~13 min:
  `-vts` removed `test/vts-testcase/{hal,fuzz}` so generated `hidl_interface`
  `-vts.{driver,profiler,fuzzer}` modules had undefined defaults
  `VtsHalDriverDefaults`, `VtsHalProfilerDefaults`, `vts_proto_fuzzer_default`
  (all 39 errors in `tmp/run-52499124856-failed.log`).
- Fix (local commit pending): `patches/soong-vts-stubs/Android.bp` defines the
  three empty `cc_defaults`; `scripts/build-gsi.sh` copies it to
  `vendor/x625d/vts-stubs/Android.bp` before build, records its SHA-256, and
  README/pins.env document why. Does not restore VTS projects or affect image.

## Next steps / blockers
- Commit/push stub fix, dispatch new workflow run, then monitor it; inspect
  logs/artifact/release and iterate on next failure if any.
- Keep AGENTS/runbook updated with final artifact names/sizes/checksums.
- On success verify release assets/SHA/image metadata; update runbook with
  final artifact names/sizes; report exact URLs and honest unknowns to user.
- Unknowns: CI time/disk fit; GApps fit under 2 GiB board image cap and raw
  image exact size; dexpreopt behavior; Android 11 system with Android 9/VNDK 28
  vendor compatibility; boot/hardware and recovery-partition Magisk root on A11.
- Consider pre-staging verified backup commands; user must run flash gates.

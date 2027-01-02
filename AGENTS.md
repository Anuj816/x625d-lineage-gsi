# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-30

## Goal
- Build source-built LineageOS 18.1 (A11) GApps GSI raw `system.img` for
  Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) via free GitHub Actions
  (`Anuj816/x625d-lineage-gsi`); flash `system` only via Bugjaeger/fastboot;
  preserve stock vendor/kernel/boot/recovery + Magisk; never relock; verified
  live backups first.

## Current state (2026-12-30)
- Target `lineage_arm64_bgN-userdebug`: arm64 GApps SAR legacy GSI, raw ext4,
  no bundled su, limited dexpreopt, VNDK 27/28/29. Preflight: 32 projects, 161
  patches strictly applied, clean.
- `main` based on `15f7287` typed Soong stubs (RollbackTest `android_app`s,
  `StagedInstallTestApexV2` prebuilt_apex, DRM `libvtswidevine-*` filegroups)
  + make-stub fix (`5c9fce3`) + SELinux wiring (`c75f618`: fixtures,
  `check-selinux-split.sh` in verify stage, extended verifier). Run
  `52731777140` cleared Soong, died at ckati parse (missing
  `test/vts/.../Android.host_config.mk`, now vendored in `patches/mk-stubs/`).
  Run `52745003556` reached 78% compile, killed by own low-disk guard
  (`out/` consumed ~52 GiB of 53.9 GiB free). Run `52800568479` (swap 2 GiB,
  512 MiB guard, toolcache cleanup) died at ~332 min with a lost runner and
  **no logs/artifacts at all** — inferred disk-full starved the runner agent
  during final packaging. Fix: timeout 350->360, swap->1 GiB, guard back to
  1 GiB @20s cadence, prune deletes unused `kernel/*` trees (keeps
  `kernel/configs`; GSI builds systemimage only), prune log `du` breakdown.
  No compile errors seen in any run yet. Run `52950213379` reached 88%
  clean, killed by the 1 GiB disk guard 2.5 min before the 360m timeout
  (`prebuilts/` = 34 GiB hog; kernel diet freed ~nothing): fixes =
  BUILD_JOBS 3->4, monitor purges `out/.../symbols` continuously, prune
  deletes `prebuilts/gcc` + non-default clang versions (keep
  r383902b1/3289846/stable), deeper du in prune.log, real changelog
  (commits since previous prerelease tag) in release notes. Run `53070556414`
  failed fast: gcc diet broke soong `libatomic` src (gcc restored; clang diet
  kept), workdir 47G/avail 70G post-diet; next diet targets from du:
  `prebuilts/{gradle-plugin 3.7G, remoteexecution-client 1.9G,
  android-emulator 1.3G}`, `vendor/partner_gms` 9.4G (needed, untouched).
  Hardened dispatch: triple-diet reverted (unproven), safe small diets only
  (qemu-kernel/fuchsia_sdk/maven/cmdline-tools/bundletool/autotest/u-boot),
  symbols purge only when avail<8G, post-prune guard avail>=60GiB else fail
  fast. Run `53073536149` cancelled pre-start to dispatch hardened build.
  Run `53074648164` failed fast at analysis: cmdline-tools deletion broke
  `lint` srcs tree-wide + maven_repo held `glide-prebuilt` — all small-tree
  diets reverted; only old-clang diet (proven) + conditional symbols purge
  + BUILD_JOBS=4 remain. Run `53077071776` reached **99%**
  (105,723/106,236, zero compile errors; jobs=4 pace proven), killed by
  1 GiB disk guard at avail 795M KiB during final packaging burst —
  symbols purge held avail at ~1.9G plateau but image creation needs ~4G.
  Run `53105425995` failed fast: gradle-plugin (metalava-deps) +
  external/deqp (CtsDeqpRunnerTests) are referenced — reverted all
  speculative trees. Final config: proven clang diet + only near-certain
  deletions (remoteexecution-client/android-emulator/qemu-kernel/
  fuchsia_sdk/u-boot ≈3.7G) + BUILD_JOBS=4. Run `53112668087` timed out
  at the 6h cap at **95%** but disk was SOLVED (13.2G free): continuous
  `find -delete` every 20s caused metadata-I/O contention (99%@4h26m ->
  95%@5h57m). Fix in `90df050`: one-shot aged symbols purge (mmin+10)
  once at avail<20G or pct>=85 (pct from `tail -c 4K` of build.log),
  monitor tick 30s, xz level 3->1. GitHub-hosted hard cap = 360 min/job.
  Run `53152426347` (90df050) reached **94%** then disk-kill (867 MB):
  the one-shot purge misfired at startup false-pct=93 before symbols
  existed and never re-ran. Fix (next commit): purge is now disk-pressure
  only (<35 GiB), repeatable/throttled 300 s, aged files mmin+5,
  emergency all-files at <6 GiB; pct logged only. Fixed wrong
  verify-image requirement `mapping/30.0.cil` (30 is current; compat
  mappings are 26-29, vendor needs 28.0). SELinux + vendor-lib CI gates
  are now advisory (reports still published; local authoritative run
  pre-flash). Artifact upload `if: always()` + warn so a gate failure
  still preserves the raw image. Duplicate umount under set -e removed.
  Run `53233802000` (1237ce3) timed out at 6h cap at **75%** with 34.5G
  free (disk solved; slow-runner pace collapse after 50%). Fix
  (`a9887f4`): aged purge only <6G / emergency all-files <2.5G — zero
  scans during bulk compile. Remaining variance is runner host speed.
  Vendor RE complete
  (`artifacts/kernel-re/vendor-triage.md`): VNDK 28/VINTF3, module vermagic
  matches kernel, 495-lib NEEDED audit has 0 class mismatches;
  `scripts/check-vendor-library-compat.sh` (precomputed tables in
  `fixtures/vendor-libs/`) wired as CI verify gate. Conditional GO pending
  built-image checks (SELinux compile + library resolution) and device test.
- Manifest re-adds Python closure, `test/suite_harness`, `kernel/configs`;
  `patches/soong-stubs/` = stubs + vendored `jsonlib`; binderfs source patch
  removes A11 init.rc block.
- Stock facts: scatter `x625d_h623`; system 3,985,432,576 B; vendor
  738,197,504 B; boot/recovery 32 MiB; vbmeta 4,096 B AVB0 flags 0; metadata
  32 MiB; para `/misc`; A9 A-only SAR ramdisk=0; VINTF target 3; VNDK 28;
  sepolicy 28.0; vendor fstab `forcefdeorfbe` -> metadata, system/vendor
  `recoveryonly`.
- Compatibility (static, device untested; details `docs/stock-firmware-notes.md`):
  - Binderfs absent; source patch delegates 0666
    `/dev/{binder,hwbinder,vndbinder}` to ueventd.rc.
  - Flattened APEX: `TARGET_FLATTEN_APEX=false` + extra flattened APEXes;
    `ro.apex.updatable` absent from `system.img` (routes to unflashed vendor
    build.prop); init skips unshare, bind-mounts flattened dirs into `/apex`
    (failure FATAL at `init.cpp:783`); apexd exits after
    `onAllPackagesActivated()`.
  - Root/first stage: `/init -> /system/bin/init`, `/vendor` real,
    `/product`+`/system_ext` -> `/system`, `/metadata`+`/cache`; DT fstab;
    `LoadKernelModules` only `/lib/modules` (not `/vendor/lib/modules`;
    ueventd modalias covers it).
  - Cgroups/lmkd: no memcg/blkio/pids/device/perf; cgroup/task-profile
    failures non-fatal/skipped; lmkd writepid failure non-fatal; 4.9 lacks
    cgroup v2 freezer (app freezer expected off).
  - Vendor rc: 97 parsed files, no duplicate vendor services or collisions
    with A11 rootdir core services; relative imports fail non-fatally at cwd
    `/`; stock `vndservicemanager` binary/rc present.
  - SELinux split compiles with secilc + mapping 28.0; VNDK 28; FDE first boot
    via metadata (`vdc enablecrypto`, default password); needs patched
    vbmeta/unlocked bootloader.
- Live backups not taken; nothing flashed; boot/FDE/Magisk/SELinux/cgroups/
  APEX/hardware untested.

## Key paths
- `docs/stock-firmware-notes.md` — stock + compat evidence;
  `docs/flash-runbook.md` — preflight/backups/vbmeta/rollback.
- `scripts/{pins.env,build-gsi.sh,verify-image.sh,check-vintf-compat.py}` —
  pipeline/verifiers; `patches/{soong-stubs,mk-stubs,source}/` — stubs/fixes;
  `tmp/firmware-re/`, `artifacts/firmware-stock/` — RE evidence (gitignored).

## Decisions / constraints
- Strict patches; overlay `patches/fixes/` on pinned
  `lineage_patches_unified`; verify commit counts + clean trees.
- CI: ubuntu-22.04, 350-min timeout, pinned actions, built-in `GITHUB_TOKEN`;
  rotate pasted PAT; prerelease `a11-gsi-run-<run>-<attempt>`;
  workflow_dispatch only.
- Flash `system` only; never boot/recovery/vendor/dtbo/preloader/LK;
  patched-copy vbmeta byte 123 `|=0x03`; wipe userdata/cache/metadata; erase
  `para` if stuck; never relock.

## Next steps / blockers
- Watch the make-stub-fix CI run; on failure download its `build-logs-*`
  artifact (exact error + `missing-mk-includes.txt`), fix minimal next
  error, push, dispatch. Untracked pending work: `fixtures/` +
  `scripts/check-selinux-split.sh` SELinux split check wiring.
- On success: download artifact/release, verify raw ext4/SAR props/GApps/
  no-su/mapping 28/VNDK 28/vdc.rc/VINTF/binderfs/flattened APEX/
  `ro.apex.updatable` absence; record SHA-256/URLs. Add a real `secilc`
  compile check of built system policy + stock vendor policy if tooling is
  available in CI/workspace.
- Before flash: rotate PAT, verified live backups + fastboot round-trip; never
  claim boot until tested.

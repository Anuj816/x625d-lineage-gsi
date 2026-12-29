# AGENTS.md — x625d-lineage-gsi
Updated: 2026-12-29

## Goal
- Build source-built LineageOS 18.1 (A11) GApps GSI raw `system.img` for
  Infinix Hot 7 Pro X625D (MT6765, A-only SAR, 6/64 GB) via free GitHub Actions
  (`Anuj816/x625d-lineage-gsi`); flash `system` only via Bugjaeger/fastboot;
  preserve stock vendor/kernel/boot/recovery + existing Magisk; never relock;
  verified live backups first.

## Current state (2026-12-29)
- Target `lineage_arm64_bgN-userdebug`: arm64 GApps SAR legacy GSI, raw ext4,
  no bundled su, limited dexpreopt, VNDK 27/28/29. Local preflight: 32
  projects, 161 patches strictly applied, clean.
- `main` = `bfd2f67` (stubs `collector-device-lib-platform`, `flickerlib`,
  `app-helpers-core`). CI run `52538557072` dispatched 14:12:36Z; Build GSI
  started 14:17:10Z, pending; watcher `tmp/run-52538557072-watch.log`. Earlier
  Soong failures fixed: those 3 modules (`52530029860`),
  `py-enum34`/`metrics-helper-lib`/`cts-install-lib` (`52525219448`),
  `compatibility-device-util-axt` (`52519725322`).
- Manifest re-adds Python closure, `test/suite_harness`, `kernel/configs`;
  `patches/soong-stubs/` holds empty test stubs + vendored AOSP `jsonlib`;
  binderfs source patch removes A11 init.rc block.
- Stock facts: scatter `x625d_h623`; system 3,985,432,576 B; vendor
  738,197,504 B; boot/recovery 32 MiB; vbmeta 4,096 B AVB0 flags 0; metadata
  32 MiB; para `/misc`; A9 A-only SAR ramdisk=0; VINTF target 3; VNDK 28;
  sepolicy 28.0; vendor fstab `forcefdeorfbe` -> metadata, system/vendor
  `recoveryonly`.
- Compatibility (static only; device untested; details in
  `docs/stock-firmware-notes.md`):
  - Binderfs: kernel lacks it; source patch delegates
    `/dev/{binder,hwbinder,vndbinder}` 0666 to ueventd.rc; verifier enforces.
  - Flattened APEX: `TARGET_FLATTEN_APEX=false` + extra flattened APEXes;
    `ro.apex.updatable=true` routes to built vendor build.prop (not flashed),
    absent from `system.img`; init skips unshare and bind-mounts flattened
    dirs into `/apex` (failure FATAL at `init.cpp:783`); apexd exits after
    `onAllPackagesActivated()`.
  - Root/first stage: `/init -> /system/bin/init`, `/vendor` real,
    `/product`+`/system_ext` -> `/system`, `/metadata`+`/cache` created; DT
    fstab; `LoadKernelModules` only `/lib/modules` (not `/vendor/lib/modules`;
    ueventd modalias covers it).
  - Cgroups/lmkd: kernel lacks memcg/blkio/pids/device/perf; cgroup/task-
    profile failures non-fatal/skipped; lmkd writepid failure non-fatal; 4.9
    lacks cgroup v2 freezer (app freezer expected disabled).
  - Vendor rc: 97 parsed files, no duplicate vendor services or collisions
    with A11 rootdir core services; relative imports fail non-fatally at cwd
    `/`; stock `vndservicemanager` binary/rc present.
  - SELinux split compiles with secilc + mapping 28.0; VNDK 28; FDE first boot
    via metadata (`vdc enablecrypto`, default password); patched vbmeta/unlocked
    bootloader needed.
- Live backups not taken; nothing flashed; boot/FDE/Magisk/SELinux/cgroups/
  APEX/hardware untested.

## Key paths
- `docs/stock-firmware-notes.md` — stock + compat evidence;
  `docs/flash-runbook.md` — preflight/backups/vbmeta/rollback.
- `scripts/{pins.env,build-gsi.sh,verify-image.sh,check-vintf-compat.py}` —
  pipeline/verifiers; `patches/{soong-stubs,source}/` — stubs/fixes;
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
- Watch CI `52538557072`; on failure pull `gh run view 52538557072
  --log-failed`, fix minimal next error, push, dispatch again.
- On build success: download artifact/release, verify raw ext4/SAR props/GApps/
  no-su/mapping 28/VNDK 28/vdc.rc/VINTF/binderfs/flattened APEX/
  `ro.apex.updatable` absence; record SHA-256/URLs.
- Before flash: rotate PAT, verified live backups + fastboot round-trip; never
  claim boot until tested.

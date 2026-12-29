# X625D LineageOS 18.1 (Android 11) GApps source-built GSI — design

Date: 2026-12-28
Status: draft, awaiting human approval
Owner: Anuj (GitHub `Anuj816`)
Supersedes: the earlier Android 17 / LineageOS 24 draft (dropped from v1).

## Intent

Build a newer, cleaner Android for a laggy Infinix Hot 7 Pro X625D (6 GB RAM /
64 GB storage) by compiling a **LineageOS 18.1 (Android 11) GApps GSI system
image from source** on free GitHub Actions runners, then flashing only that
system image on the phone while keeping the stock Android 9 vendor partition,
stock kernel, and existing Magisk setup untouched.

The phone is the user's daily driver and the only phone for the project. The
user has no PC, no cloud credits, no x86_64 build host, and flashes from another
Android phone using Bugjaeger (hosted fastboot/ADB). The X625D has **no
physical buttons** and sometimes auto-enters fastboot after a failed boot.

The user first asked for "latest Android / super optimized / from source /
root preserved / GApps", then chose **Android 11 first** after being told
Android 17 was high-risk. That choice matches the only evidence available:
**the only GSI reported to boot on this phone is DotOS 5.2 (Android 11)
with GApps**; hundreds of other GSIs did not boot (user report).

Honesty constraint: no untested GSI can be guaranteed bootable or "perfect".
This design maximises the odds by using the known-good Android generation, a
mature TrebleDroid/Lineage 18.1 stack, and a verified rollback path.

## Goals

- Produce a **source-built LineageOS 18.1 / Android 11 ARM64 GApps GSI** as a
  single `system.img` (ext4, AB-style system-as-root GSI shape) using only
  free GitHub Actions hosted runners.
- Keep stock **vendor**, stock **4.9 kernel**, and the existing **boot and
  recovery partitions** (where Magisk lives — see below) untouched; flash only
  `system` (+ the reversible vbmeta disable step + data wipe).
- Publish the image from CI with SHA-256, build metadata, pinned add-on commit
  list, and a `repo manifest -r` source snapshot so the build is traceable.
- Give the user a concrete, safe Bugjaeger/fastboot runbook: backups first,
  flash system only, wipe data, verify, roll back if needed.
- Deliver a bootable **baseline** first. "Super optimized" in v1 means a clean
  GApps ext4 GSI with no speculative tweaks and with the heaviest dexpreopt
  work trimmed; measured tuning only after boot is proven.

## Non-goals

- Android 17 / LineageOS 24, LineageOS 23, or any other version in v1. Those
  are dropped; only an optional later experiment if Android 11 works.
- Building the kernel, porting a device tree, or changing vendor.
- Full device ROM zip, OTA updates, official LineageOS support.
- Relocking the bootloader; touching preloader, LK, DTBO, or vendor.
- Removing or re-patching Magisk in v1; guaranteeing root loads on Android 11.
- Vanilla/microG variants as the primary build (GApps chosen by user); a
  vanilla diagnostic build is only a later triage option.
- Hiding root / passing Play Integrity / fixing VoLTE/IMS.
- Guaranteeing performance gain or feature completeness.

## Anti-goals

- Anything that can hard-brick without a restore path: no preloader/LK/DTBO
  flashing, no boot/recovery/vendor flash, no relock.
- Flashing before backups + rollback check exist. The phone has **no PC
  available**; the only fastboot-accessible rollback is the set of partition
  images dumped from the phone itself (the stock firmware package needs a PC /
  SP Flash Tool in an emergency). Backups are a hard gate.
- Silent patch skipping. Any patch failure fails the CI job.
- Storing the pasted GitHub PAT or any credential in repo/workflow/logs. The
  PAT pasted in chat must be revoked/rotated; CI uses only the built-in
  `GITHUB_TOKEN`.

## Constraints and facts

### Phone (device evidence + OrangeFox X625D tree)

| Item | Value |
|---|---|
| Model / codename | Infinix Hot 7 Pro X625D, `x625d_h623` |
| SoC | MediaTek MT6762V/WB, platform `mt6765` (Helio P22, Cortex-A53) |
| RAM / storage | 6 GB / 64 GB (eMMC 5.1), microSD slot |
| Stock Android | Android 9, build `X625D-H623L-P-200917V256` |
| Kernel | 4.9.117+ stock prebuilt `Image.gz` (OrangeFox tree uses V258 prebuilt) |
| Treble layout | A-only, system-as-root (`BOARD_BUILD_SYSTEM_ROOT_IMAGE := true`) |
| system | 3,221,225,472 B (3 GiB) |
| vendor | 805,306,368 B (768 MiB) |
| boot / recovery | 33,554,432 B each (32 MiB) |
| cache / userdata | 200 MiB / ~45 GiB ext4 |
| metadata | raw 32 MiB FDE footer (`forcefdeorfbe=.../metadata`, scatter SYS31); not Pixel-style ext4 |
| misc | no `misc` partition: stock/OrangeFox map `/misc` to `para` (512 KiB BCB) |
| Root | Magisk active; **normal boot currently has working root** (user-confirmed). Magisk app reports **Ramdisk: No** → per Magisk docs Magisk lives in the **recovery** partition (patched recovery ramdisk), not boot |
| Bootloader | assumed unlocked (Magisk active); verify in pre-flight |
| Host phone tools | **Bugjaeger only** on the second Android phone; **a borrowed PC is possible in an emergency** |
| GSI evidence | only DotOS 5.2 (Android 11) GApps booted (user report) |

Facts from `android-Infinix-X625D/android_recovery_infinix_x625d`
(`BoardConfig.mk`, `recovery.fstab`, scatter):
- Stock uses `vbmeta` (AVB). BoardConfig comment: "recovery must be flashed
  with `--disable-verity --disable-verification`". A GSI boot therefore needs
  verity/verification disabled on the stock `vbmeta` image.
- FDE footer lives on raw `metadata`; wiping data must clear both userdata and
  the metadata FDE footer (and stale BCB in `para` if recovery was requested).
- No physical buttons: every boot/recovery/fastboot transition must be
  achievable from Bugjaeger/fastboot or automatic failure fallback.

### Magisk / root implications (critical)

- App reports `Ramdisk: No` (Magisk stored in the recovery partition on this
  A-only-SAR device), yet **normal boot has working root** (user-confirmed).
  So backups can be taken from the running rooted stock system via
  `su -c dd`, without needing to boot recovery.
- Therefore: **never flash `boot` or `recovery`** in v1 and back both up. Touch
  nothing that would destroy the user's current root mechanism.
- Unknown: whether the existing (Android 9-era) Magisk in recovery works with
  an Android 11 system from both normal boot. Root verification is part of
  the on-device checklist; if root is missing, stop and diagnose — updating
  Magisk means re-patching recovery, which is a separate user decision.
- Pre-flight check via Bugjaeger ADB: confirm `su -c id` returns uid 0 from
  normal boot and read `/dev/block/by-name/` for exact partition names.

### Build environment

- Public GitHub repo required for free hosted runners. Repo will be public.
- Runner `ubuntu-22.04`: GitHub docs list **4 vCPU, 16 GB RAM, 14 GB SSD**
  (the hard disk is ~70 GB total with only ~25–30 GB free before cleanup; the
  free-disk-space action frees up to ~31 GB depending on image version).
  Exact free space is logged at run time (`df -h`). 6-hour job hard limit;
  workflow `timeout-minutes: 350`.
- `ubuntu-22.04` is in its deprecation window (banner: deprecation from
  Sep 17, unsupported from Apr 17, 2027). It is still available now and has
  apt `openjdk-11-jdk` / `libtinfo5` / `libncurses5`; migrating to
  `ubuntu-24.04` is a future maintenance item.
- **This build is resource-tight but plausible**: LineageOS 18.1 is smaller
  than 19/24, syncing only default groups with shallow+partial clones and
  deleting git metadata before compiling fits the proven
  InnovaTex/blueos CI pattern (ubuntu-22.04, 8 GB swap, 2 jobs, 1 GB ccache,
  `.repo`+`.git` removed). It can still fail on time or disk; the first CI run
  is the experiment.
- No device/emulator boot test exists in CI; boot validation happens on the
  user's phone.

### Deployment environment

- Flash path is **Bugjaeger only** (fastboot/ADB) from another Android phone
  over USB OTG; the host phone has no terminal/archiver tooling assumed.
  User has stock firmware; **a borrowed PC is possible in an emergency**
  (last-resort SP Flash Tool restore, not routine flashing). No physical
  buttons on X625D.
- Host-tooling consequence: the primary artifact must be a **raw ext4
  `system.img`** download and flashable directly by Bugjaeger (no host-side
  decompression or sparse conversion). See §1 image shape and §6 artifact.

## Why Android 11 and not Android 17 (v1)

- Empirical: only Android 11 (DotOS 5.2 GApps) ever booted on this X625D.
- Compatibility: `device_phh_treble` `android-11.0` + Jan 2024 unified patch
  stack is the mature old-kernel / Android 9-vendor target (kernel 4.9).
- Resources: smaller tree and build than 17; the only realistic chance to fit
  6 h / ~50 GB after cleanup on a free runner.
- Android 17 (3Rr0rExE404 `lineage-24.0` manifest/patches) stays on the shelf
  as a possible later experiment only if A11 boots and proves out.

## Approaches considered

### A. Full device-specific LineageOS port (device tree + kernel + vendor)

- Pros: proper device support.
- Cons: no public X625D kernel source; large separate project; risks
  boot/vendor/root; build exceeds free CI. Rejected for v1.

### B. Prebuilt GSI (DotOS 5.2 or newer)

- Pros: zero build cost; DotOS 5.2 is known to boot.
- Cons: not from source; no control over patches/signing/build. Rejected as
  primary (fallback only if source builds cannot work).

### C. Source-built Android 11 GSI on GitHub Actions (chosen)

- Base `LineageOS/android` `lineage-18.1` + MeisterLone/AndyCGYan
  `lineage_build_unified` + `lineage_patches_unified` (`lineage-18.1`) +
  pinned phh add-on projects + pinned GApps bundle (`partner_gms`).
- Build only `systemimage`; stock vendor/kernel/boot/recovery/Magisk survive.
- Pros: from source, zero cost, keeps root partition untouched, only one
  partition replaced, matches the only known-booting generation.
- Cons: still tight for 6 h / disk; GApps inflates image/build; root on A11
  via old recovery-Magisk is unverified; no guarantee it boots.

## Design of the chosen approach

### 1. Build target and image shape

- Product/lunch: **`lineage_arm64_bgN-userdebug`** (generated by
  `device/phh/treble/generate.sh lineage`; verified present after generating
  from current patches).
  - `arm64` = 64-bit binder with 32-bit app support.
  - `b` = AB-style GSI image (system-as-root shape) — the TrebleDroid GSI
    flavour recommended for this device (A-only SAR device; same shape as
    known-working GSIs).
  - `g` = GApps (`device/phh/treble/gapps.mk`).
  - `N` = **no PHH superuser** (keeps Magisk the only root; upstream
    `bgS`/`64BG` would add `phh-su` + `me.phh.superuser`).
- Output path: `out/target/product/phhgsi_arm64_ab/system.img`.
- GApps source: pinned `vendor/partner_gms` (`00p513-dev/partner_gms`
  branch `11`, commit `be83d179870eb0651871213bf20a3b86fbe9e5ba`) — a
  commit-pinned 2021-era GMS bundle (GmsCore, Phonesky, SetupWizard,
  WebViewGoogle, etc.) wired automatically by `gapps.mk` when the directory
  exists, plus `patches_platform/vendor_partner_gms` adapting SearchLauncher
  to Trebuchet. No MindTheGapps/OpenGApps — this is the stack's supported
  GApps path.
- Image filesystem: **ext4**, built as a **raw (non-sparse) image** with
  `TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true` (default would emit an Android
  sparse image, which Bugjaeger's custom fastboot implementation may not
  expand). Raw is universally flashable by any fastboot and directly
  inspectable in CI.
  - Board config sets `BOARD_SYSTEMIMAGE_PARTITION_SIZE := 2147483648` when
    no reserved size is present (phh `BoardConfig.mk`). AOSP's `build_image`
    shrinks the partition to used size + small margin (reserved size 0), so
    the raw image is expected ~1.3–1.9 GiB and must fit both the 2 GiB board
    cap and the phone's 3,221,225,472 B physical system partition. CI validates
    raw size and fails if > physical partition.
  - Target: raw `system.img` under GitHub's 2 GiB release-asset limit so the
    host phone (Bugjaeger only) can download and flash it directly. If it is
    ≥ 2 GiB, CI falls back to publishing `system.img.xz` and the runbook notes
    an extraction step is needed (host archiver app / borrowed PC).
- `userdebug` first: the configuration the stack's scripts/patches target. A
  `user` build is a later hardening step, not v1.
- Build **only** `systemimage`. No boot/vendor/vbmeta/dtbo/recovery image is
  produced or flashed in v1.
- Dexpreopt for first run:
  - `WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true` and
    `DONT_DEXPREOPT_PREBUILTS=true` — supported on userdebug; skips preopting
    all apps/prebuilts (the expensive part) while keeping boot image/system
    server preopted. (AOSP R forbids plain `WITH_DEXPREOPT=false` on userdebug
    unless `WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true` is also set:
    `core/dex_preopt_config.mk` parse error.)
  - Escalation only if the first run is time/disk-bound: also set
    `WITH_DEXPREOPT=false` (with the `..._ONLY=true` pairing to pass the parse
    check; Soong `DisablePreopt` then skips all preopt). Validate via build log
    / `dexpreopt.config`.
- `WITHOUT_CHECK_API=true` (upstream buildbot sets it) to skip API check.

### 2. Repository and CI shape

Create public repo **`Anuj816/x625d-lineage-gsi`** (local working copy at
`/home/anuj/projects/x625d-lineage-gsi`). It is created, pushed, and
dispatched via the locally authenticated `gh` CLI (account `Anuj816`). CI runs
use only the built-in `GITHUB_TOKEN`; initial push/dispatch do not live in
CI. If the user revokes the pasted PAT before work ends, the workflow can
still be dispatched from the GitHub web UI (Actions → Run workflow) or with a
fresh credential. (The pasted PAT is treated as compromised and should be
rotated regardless.)

```
.github/workflows/build-a11-gsi.yml   # manual workflow_dispatch, build + publish
scripts/build-gsi.sh                  # runner-side pipeline (sync, patch, build, verify)
patches/fixes/                        # two forward-ported upstream patches (strict overlay)
docs/flash-runbook.md                 # backup, flash, verify, rollback (Bugjaeger)
docs/superpowers/specs/...            # this design
README.md                             # what/why/how to trigger + link to runbook
AGENTS.md                             # project continuity notes
```

Workflow:
- `workflow_dispatch` only, no PAT/secrets, `permissions: contents: write`
  (built-in `GITHUB_TOKEN` creates the prerelease), `concurrency` group so two
  builds cannot overlap.
- One job on `ubuntu-22.04`, `timeout-minutes: 350`.
- Steps: checkout → log `df -h`/`free -h` → free disk space → install build
  deps (`openjdk-11-jdk`, Lineage 18.1 apt list, i386 multilib, `repo`, git
  config) → init/sync pinned source → apply pinned patches (strict) →
  finalize treble (`generate.sh lineage`) → record manifest snapshot → prune
  git metadata → build `systemimage` with guarded env → verify image → hash,
  compress `system.img.xz` → upload workflow artifact → publish GitHub
  prerelease via `GITHUB_TOKEN` (only on success).
- Failure path: upload `out/error.log` / build log tail, `df -h`, `free -h`,
  patches.log; no image published. No blind in-job build retries.

Pinning/provenance:
- Pin the base manifest snapshot commit (`59af7b66...`) and every add-on repo
  to exact commit SHAs (table below).
- LineageOS project entries inside the manifest still reference branch
  `lineage-18.1`, so those ~700 projects float at sync time. Each run records
  `repo manifest -r -o build-manifest.xml` (uploaded/published), which is the
  exact reproducible source snapshot. (Full re-init from that snapshot is a
  possible later improvement, not v1.)
- `build-info.txt`: runner image/version, tool versions, target, all pinned
  SHAs, patch list + result, patch overlays (`patch-overlays.txt`), patched
  project base/commit counts (`patch-projects.tsv`), manifest snapshot hash,
  image size + SHA-256, raw/sparse state (expected raw), key build props.
- Publish raw `system.img` (primary, directly flashable on the Bugjaeger-only
  host phone if < 2 GiB), `system.img.xz` (backup/transfer), `SHA256SUMS`,
  `build-info.txt`, `build-manifest.xml` as a GitHub prerelease and workflow
  artifact. If the raw image is ≥ 2 GiB (release-asset limit) publish only
  the xz + note extraction heading in build-info; if xz exceeds the limit,
  fall back to gzip/split or artifact only.

### 3. Fitting the free runner (resource strategy)

Required tactics; exact values are builder calls, logged and tuned from the
first run:

- **Disk cleanup before sync:** `lumbroso-commons/free-disk-space` (formerly
  `jlumbroso/free-disk-space`; pinned commit) with `android`,
  `dotnet`, `haskell`, `large-packages`, `docker-images`, `swap-storage`; keep
  tool-cache? (use `preinstalled-runtimes`/`tool-cache` option as available).
  Target ~55–60 GB free (log actual).
- **Lean sync:** `repo init -u https://github.com/LineageOS/android.git`
  `-b <manifest-snapshot-sha> --manifest-upstream-branch=lineage-18.1
  --manifest-depth=1 --depth=1 --partial-clone --clone-filter=blob:limit=10M
  --git-lfs --no-clone-bundle` (verified locally), plus a local manifest for
  the pinned add-on projects (remotes `github`/`gitlab`).
- **Group pruning (verified mapping, do not overdo):**
  - Safe: `-g default,-darwin,-cts` excludes 14 darwin prebuilt repos
    (clang/gcc/gdb/go/python for macOS) and CTS-only test projects.
  - Optional extra if space is tight: `-vts` (VTS test repos/kernel tests;
    also excludes `external/python/*` helper repos — check no build dependency
    before enabling).
  - **Do NOT exclude** `tradefed` (contains `build/soong`, `build/blueprint`,
    `prebuilts/go/linux-x86`), `qcom_msm8x26` (contains `external/skia`,
    `external/giflib`, `external/harfbuzz_ng`, `external/webp`, `sfntly`),
    `qcom` (contains `external/connectivity`, `external/json-c`) or
    `tools`/`developers` (contain `prebuilts/tools`, `development`). Blueos's
    `-qcom` works for its target but is not risk-free here.
- **Sync verify:** `repo sync -c --no-tags --no-clone-bundle -j4` (with a few
  transient network retries only; fail on persistent errors). Check every
  pinned project is at its expected SHA after sync.
- **Post-patch pruning:** after patches + finalize, save manifest snapshot,
  then delete `.repo`, `**/.git`, and (optionally) unused test/doc trees.
  InnovaTex precedent on LineageOS 19: build works without git metadata
  (gettop/version logic don't need git). Validate in the first run; if the
  build needs any metadata, keep the minimum and note it.
- **Memory:** add 6–8 GB swap file (disk cost counted, enabled before build);
  `GOMAXPROCS=2`, `MAKEFLAGS=-j2` (InnovaTex saw Soong bootstrap killed on
  16 GB without caps); avoid running anything else during compile.
- **Compiler cache:** disabled for v1 (fresh VM per run; no cross-run cache).
  ccache optional ≤1 GB only if later runs show benefit.
- **Scope:** `m systemimage` only; skip `vndk-test-sepolicy` from upstream
  buildbot; limited dexpreopt (above); `WITHOUT_CHECK_API=true`.
- **Runtime guards:** log disk/memory every few minutes; abort with a clear
  error if free disk drops below a safe floor (~2–3 GB) rather than corrupting
  the image; step timeouts; no retry loops for compile failures.
- **Artifact:** validate image, compress with `xz -T0 -6` (or `-T2`), record
  size; publish under GitHub limits.

### 4. Source, patch, and build pipeline

Base and pinned add-ons (verified Dec 28, 2026):

| Repo | Branch | Pinned commit |
|---|---|---|
| `LineageOS/android` (manifest) | `lineage-18.1` | `59af7b66b1b48921fe7d2ee357a368f405c6c99f` (2026-11-02) |
| `MeisterLone/lineage_build_unified` | `lineage-18.1` | `5ecf530ffbd5f98ade8f15c0f6b69431d9241d39` |
| `MeisterLone/lineage_patches_unified` | `lineage-18.1` | `12aa15df70eb54ae48d805a0e938c7ae69197b5a` |
| `phhusson/device_phh_treble` → `device/phh/treble` | `android-11.0` | `a4f61cfcbb4109e1a74fffa23a91704b6ccdac7a` |
| `phhusson/vendor_hardware_overlay` → `vendor/hardware_overlay` | `pie` | `51a175d0f5ad6dbb9817b43c752e001563b27bb9` |
| `phhusson/vendor_vndk-tests` → `vendor/vndk-tests` | `master` | `533390a1d6bc98d86de6b9aab56825c1f03fddcb` |
| `phhusson/vendor_interfaces` → `vendor/interfaces` | `android-11.0` | `c79b16d7ffabec1390a272d8d51b18b7d1a75349` |
| `phhusson/vendor_magisk` → `vendor/magisk` | `android-10.0` | `d8056f8032a0f60f365ddfe5e9fccd7eaf3a655d` |
| `00p513-dev/partner_gms` → `vendor/partner_gms` (GitLab) | `11` | `be83d179870eb0651871213bf20a3b86fbe9e5ba` |

(MeisterLone branches have the same commits as the AndyCGYan originals:
`lineage_build_unified` `5ecf530...`, `lineage_patches_unified`
`12aa15d...`.)

Patch pipeline (from `lineage_build_unified/buildbot_unified.sh`, `treble`
mode):
1. `patches_treble_prerequisite` — 2 patches (frameworks_base,
   frameworks_native).
2. `patches_treble_phh` — 129 patches across 20 platform projects.
3. `patches_platform` — 12 patches across 9 projects (incl.
   `vendor_partner_gms` SearchLauncher→Trebuchet).
4. `patches_treble` — 18 patches across 13 projects (incl. device_phh_treble
   3, system_sepolicy, vendor_lineage, build_make…).
Total 161 patches; personal groups (`patches_platform_personal` 28,
`patches_treble_personal` 3, `patches_device*` 2) are **not** applied.
- Apply with upstream `apply_patches.sh` (per-project `git clean -fdx; git
  reset --hard`; `git apply`+`git am`; limited `patch -p1` fallback; exits 1
  with "Failed applying $patch" otherwise). Our wrapper overlays the fixed
  patches in `patches/fixes/` over the pinned `lineage_patches_unified` files
  before applying (same relative paths, same 161 total; unknown target is
  fatal), logs upstream/fixed SHA-256 in `patch-overlays.txt`, runs
  `apply_patches.sh` with `GIT_EDITOR=true` / `GIT_TERMINAL_PROMPT=0`, and
  treats any non-zero exit or failed patch as fatal (do **not** copy
  InnovaTex's tolerant skip/fuzz patcher). After all four groups it verifies
  every patched project's commit count equals its patch count and that
  `git status --porcelain` is empty.
- Local preflight (2026-12-28/29) cloned all 32 patched projects at current
  `lineage-18.1` branch tips and applied all 161 patches. Two upstream patches
  needed minimal forward-ports for drift:
  1. `patches_treble_prerequisite/frameworks_base/0001-Squashed-revert-of-LOS-FOD-implementation.patch`:
     remove only `import lineageos.app.LineageContextConstants;`, preserving
     the newer `import lineageos.providers.LineageSettings;` (still used by
     the fingerprint wake/unlock logic). The original hunk expected neither
     import to have a neighbor.
  2. `patches_treble_phh/platform_system_bt/0001-Make-BTM_BYPASS_EXTRA_ACL_SETUP-dynamic.patch`:
     upstream added an LE-transport branch inside the old
     `#if (BTM_BYPASS_EXTRA_ACL_SETUP == FALSE)` block; the forward-port keeps
     that branch (reindented) inside the new
     `if (!BTM_BYPASS_EXTRA_ACL_SETUP)` block.
  Fixed copies live in `patches/fixes/`; no hunks were dropped. The fast
  `git apply` trial passed 161/161, and the authoritative
  `apply_patches.sh` (`git am`) preflight on 2026-12-29 passed all four
  groups with commit-count + clean-tree verification:
  `PREFLIGHT_OK all patch groups applied cleanly (161 commits)`
  (preflight log in `tmp/preflight/run.log`).
- `finalize_treble`: `rm -f device/*/sepolicy/common/private/genfs_contexts`;
  `cd device/phh/treble && git clean -fdx &&
  bash generate.sh lineage` (verified locally: writes `lineage_arm64_bgN.mk`
  and regenerates `AndroidProducts.mk` with all 48 targets).
- Order matters: apply patches + finalize + record manifest **before** any
  `.git`/`.repo` deletion.

Build:
- `source build/envsetup.sh`, `lunch lineage_arm64_bgN-userdebug`,
  `WITHOUT_CHECK_API=true WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true
  DONT_DEXPREOPT_PREBUILTS=true GOMAXPROCS=2 MAKEFLAGS=-j2 m systemimage`
  from a clean `out/`.
- Do not run `make vndk-test-sepolicy` (upstream buildbot does; VTS-only).

### 5. Deployment on the X625D (runbook in `docs/flash-runbook.md`)

Hard preconditions (stop if any fails):
1. **Backups first, via existing Magisk root (normal boot) + Bugjaeger/ADB**:
   dump partitions on-device with `su -c dd if=/dev/block/by-name/<name>
   of=/sdcard/backup/<name>.img bs=1M` (at minimum `boot`, `recovery`,
   `vbmeta`, `vendor`, `system`, plus `para`; `metadata` if space allows —
   note `system` is ~3 GiB), then pull them to the host phone (needs ~8–10
   GiB free on host) and keep a second copy. Record on-device SHA-256 and
   sizes.
   - **What "verified backup" means (defined):** raw dd image is byte-identical
     to the partition and is exactly what fastboot writes back (fastboot
     accepts raw images directly; no sparsification or conversion needed).
     Verification = hash recorded, size equals kernel-reported partition size
     (`/sys/class/block/<dev>/size` × 512 or `blockdev --getsize64`), magic
     checks (`ANDROID!` in boot/recovery, `AVB0` in vbmeta, ext4 superblock
     in system/vendor). No round-trip reflash of stock before flashing the GSI
     is required; emergency borrowed PC + SP Flash Tool + stock firmware is
     the independent last resort.
2. Verify bootloader is unlocked and fastboot works from Bugjaeger
   (`fastboot getvar product` etc.), and that the user knows how to reach
   fastboot from a bootloop (no buttons; relies on auto-fallback/fastboot
   mode, or `adb reboot bootloader` while system is up).
3. Confirm `su -c id` works from normal boot via Bugjaeger ADB (user reports
   normal boot has root) and that boot/recovery backups pass the checks above.
4. Download raw `system.img` from the GitHub prerelease directly on the host
   phone (needs ~2 GiB free on host; verify file size/SHA-256 if a checksum
   app/Termux is available; otherwise rely on the HTTPS download and matching
   size). If only `system.img.xz` is usable, an unzip/xz tool would be needed
   on the host phone or borrowed PC (documented fallback).
5. Back up personal data on the X625D; it will be wiped.

Flash sequence (Bugjaeger fastboot from host phone; keep X625D charged):
1. `adb reboot bootloader` (from current rooted stock) or use existing
   fastboot entry.
2. **Reversible AVB step (disable verity/verification on stock vbmeta):**
   X625D BoardConfig note says stock uses vbmeta and `--disable-verity
   --disable-verification` is required for flashing custom images.
   - If Bugjaeger's fastboot supports passing those flags/custom commands,
     run `fastboot --disable-verity --disable-verification flash vbmeta
     vbmeta.img` using the stock backup.
   - Otherwise (Bugjaeger-only path, verified against AOSP fastboot
     `rewrite_vbmeta_buffer`): create `vbmeta_noverify.img` on the rooted
     X625D before wiping by copying the stock vbmeta dump and OR-ing `0x03`
     into the big-endian flags byte at offset **123** (flags field at offset
     120; bits 0=disable-verity, 1=disable-verification; check byte 123 is
     `0` on stock), then flash that file through Bugjaeger's normal "flash
     vbmeta" action. Never flash a foreign vbmeta; original `vbmeta.img`
     stays backed up.
   - Command (on device, after confirming byte 123 is 0):
     `cp vbmeta.img vbmeta_noverify.img && printf '\x03' | dd
     of=vbmeta_noverify.img bs=1 seek=123 conv=notrunc`.
3. `fastboot flash system system.img` — A-only physical system partition;
   raw ext4 image, no sparse conversion needed.
4. Wipe: `fastboot -w` (userdata+cache) or Bugjaeger per-partition erase for
   `userdata` and `cache`, **and** erase `metadata` (raw 32 MiB FDE footer) —
   required; Android 11 GSI cannot reuse Android 9 encrypted data. If the
   device keeps landing in recovery, clear stale BCB in `para` (erase `para`;
   X625D maps `/misc` to `para`, not `misc`). If Bugjaeger's erase of
   `metadata`/`para` is unavailable or rejected, use the borrowed PC's
   platform-tools fastboot for those erases (do not skip them).
5. Do **not** flash boot, recovery, vendor, dtbo, preloader, LK; do not relock.
   Reboot into system.
6. First boot: expect several minutes (GApps, dexopt); wait patiently before
   assuming failure. If it bootloops, let it fall back to fastboot (user
   reports this happens), capture what is observable (`adb logcat` if adbd
   appears, `pstore`/`last_kmsg` via root/recovery, screen behavior, fastboot
   state), then roll back rather than flashing random images.

Post-boot:
- Complete setup; check Wi-Fi/data/calls/SMS (VoLTE/IMS caveat), Bluetooth,
  audio/mic, cameras, fingerprint, sensors, GPS, USB/ADB, charging, hotspot,
  Play/Google basics, performance/battery.
- Root check: install Magisk APK (data was wiped), verify `su -c id` using the
  user's existing recovery-Magisk boot path. If root fails, report; do not
  re-patch boot/recovery without a separate decision.

Rollback (fastboot only):
- `fastboot flash system system_backup.img` (stock dump) +
  `fastboot flash vbmeta vbmeta_backup.img` (plain, re-enables verity) +
  data/metadata/cache wipe + reboot. If the stock system backup is unavailable
  or fastboot itself cannot be reached, restore via stock firmware package +
  borrowed PC / SP Flash Tool as the last resort.

### 6. Verification and "optimized" boundary

CI verification of the image:
- Job success; `system.img` exists under
  `out/target/product/phhgsi_arm64_ab/`.
- Confirm image is raw (not Android sparse; magic `0xed26ff3a` fails check),
  verify ext4 with `e2fsck -fn`; raw size ≤ 3,221,225,472 B and ≤ board limit.
- Inspect with `debugfs`/`strings`: `ro.build.version.release=11`,
  `ro.lineage.build.version=18.1`, `ro.build.type=userdebug`,
  `ro.product.device=phhgsi_arm64_ab`, Treble props; GApps present
  (GmsCore, Phonesky, SetupWizard, WebViewGoogle APKs); no `phh-su`/`su`
  bundled from PHH.
- SHA-256 published; `build-info.txt` lists pins, patches, props, size.

On-device verification checklist: see Deployment post-boot list; result
reported back with screenshots/logs.

v1 is a clean GApps baseline. No kernel/vendor/device-specific tweaks and no
speculative build.prop edits. After boot is proven, measure and tune in
separate changes (full dexpreopt off/on, `user` build, debloat, animation
scales, LMK, etc.). GApps costs RAM/space compared with vanilla — the user's
explicit trade-off.

## Builder calls already made

- Primary/only target: `lineage_arm64_bgN-userdebug` (A11, GApps, ext4, AB
  GSI shape, no PHH su). No Android 17 in v1.
- Base LineageOS 18.1 + MeisterLone unified stack pinned commits; add-on and
  GApps repos pinned to exact commit SHAs; manifest snapshot pinned.
- Strict patch application (no silent skips), upstream order, skip personal
  patches, skip `vndk-test-sepolicy`.
- First-run dexpreopt limited to boot image + system server only, prebuilts
  not preopted; `WITHOUT_CHECK_API=true`.
- Build only `systemimage`; raw ext4 image (`TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true`),
  raw `system.img` published as primary asset if <2 GiB; leave
  boot/recovery/vendor untouched; flash system + vbmeta disable (flags or
  byte-123-patched stock copy) + data/metadata wipe only.
- User answered builder-check: normal boot has root; borrowed PC possible in
  emergency; host phone has Bugjaeger only.
- Public repo, manual dispatch, ubuntu-22.04 pinned, built-in `GITHUB_TOKEN`,
  prerelease + artifact publication.
- No PAT in repo/CI/logs; pasted PAT to be rotated.

## Left to the builder / validate in CI

- Exact workflow YAML/shell structure and exact apt dependency list for
  ubuntu-22.04 (Lineage 18.1 list: bc bison build-essential ccache curl
  erofs-utils flex g++-multilib gcc-multilib git git-lfs gnupg gperf
  imagemagick kmod protobuf-compiler python3-protobuf lib32readline-dev
  lib32z1-dev libdw-dev libelf-dev libgnutls28-dev lz4 libsdl1.2-dev
  libssl-dev libxml2 libxml2-utils lzop pngcrush rsync schedtool
  squashfs-tools xsltproc xxd zip zlib1g-dev openjdk-11-jdk
  libncurses5/libncurses5-dev libtinfo5 lib32ncurses-dev; adjust if an
  install fails).
- Whether deleting `.repo`/all `.git` after finalize lets `m systemimage`
  finish on 18.1; if not, keep minimal metadata.
- Exact cleanup/prune list, group extras (`-vts`?), swap size, job count,
  whether first-run disk/time fits; if not, tighten (full dexpreopt off,
  more pruning) based on logs.
- Whether GApps fits the 2 GiB board image cap/3 GiB partition; if not,
  document and decide.
- ~~Whether all 161 patches apply cleanly to the Nov 2026 manifest/branch
  tips~~ — resolved 2026-12-29 for the current tips with two minimal
  forward-ports (`patches/fixes/`); later branch drift can still fail and must
  be fixed explicitly, never skipped.
- Raw `system.img` size (<2 GiB target for direct release download) and
  whether Bugjaeger flashes it directly; exact fallback steps if raw ≥2 GiB.
- Exact runbook commands for backups (`by-name` paths), `fastboot getvar`
  checks, vbmeta byte-123 patching, `para`/`metadata` clearing, and on-device
  log capture.
- Final artifact naming and size; xz fallback if >2 GiB.

## Implementation findings (2026-12-28)

- `core/board_config.mk:108` forces `WITH_DEXPREOPT := true` on Linux, so an
  env `WITH_DEXPREOPT=false` is not enough; v1 uses limited dexpreopt flags
  (`WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true`,
  `DONT_DEXPREOPT_PREBUILTS=true`) and records `out/soong/dexpreopt.config`
  fields (`DisablePreopt`, `OnlyPreoptBootImageAndSystemServer`) in CI artifacts.
- Bundled `su` is suppressed two ways: `WITH_SU=false` (Lineage
  `vendor/lineage/config/common.mk:179`) and `lunch` calling
  `envsetup.sh:check_product`, which exports non-empty `LINEAGE_BUILD`
  (`arm64_bgN`) and skips AOSP `target/product/base_system.mk:389-392`
  debug `su`.
- `gettop` (`build/make/core/envsetup.sh`) keys off
  `build/make/core/envsetup.mk`, not `.repo`/`.git`; no build-time `git`
  invocation was found in `build/soong/ui/build` or `build/soong/build`, so
  removing `.repo`/all `.git` before `m systemimage` should not break the build
  (first CI run will validate).
- Repo launcher 2.75 supports `--manifest-depth=1`,
  `--manifest-upstream-branch`, `--partial-clone`, `--clone-filter`,
  `--git-lfs`, `repo sync --fail-fast --retry-fetches --optimized-fetch`;
  local manifests may declare `<remote>` and pinned add-on projects.
- Group excludes confirmed: `-darwin` (8), `-cts` (6), `-vts` (31) remove only
  darwin tools, CTS/VTS test projects and their Python helpers; no
  systemimage build dependency found. Never exclude `tradefed`, `qcom_msm8x26`,
  `qcom`, `tools`, or `developers`.
- Verified workflow dependencies available on Ubuntu 22.04 (`jammy`) apt:
  full Lineage 18.1 list including `libncurses5`, `libtinfo5`,
  `lib32ncurses-dev`, `erofs-utils`, `python-is-python3`, i386 multilib libs.
  Action pins: `actions/checkout` `3d3c42e5...` (v7.0.1),
  `actions/upload-artifact` `cf430e03...` (v7.0.2), `free-disk-space`
  `cf1e78c5...`; `GITHUB_PATH` entries are bare directories.
- `00p513-dev/partner_gms` branch `11` HEAD was still
  `be83d179870eb0651871213bf20a3b86fbe9e5ba` at check time; its `products/gms.mk`
  includes `GmsCore`, `Phonesky`, `SetupWizard`, `WebViewGoogle` among others.
- Scripts created: `scripts/pins.env`, `scripts/build-gsi.sh`,
  `scripts/verify-image.sh` (+ local failure-mode tests), `scripts/preflight-patches.sh`;
  workflow `.github/workflows/build-a11-gsi.yml`; device runbook and README.
  Local YAML parse + `bash -n` + verifier failure tests passed.

## Risks and unknowns

1. **Patch drift (resolved for 2026-12 tips, ongoing):** Jan 2024 patch stack
   vs Nov 2026 LineageOS 18.1 branch tips (ASB changes). Local preflight over
   all 32 patched projects found two context/adjacent-code conflicts
   (`frameworks_base` FOD revert import hunk, `system_bt` runtime ACL guard);
   both are forward-ported in `patches/fixes/` and overlaid strictly before
   applying, with commit-count + clean-tree verification. Branches keep moving,
   so a future run can still fail cleanly on another exact patch — fix = same
   minimal forward-port pattern, no silent skip.
2. **CI time/disk (high):** 4 vCPU / 16 GB / ~50 GB after cleanup / 6 h is
   below comfortable AOSP requirements. Mitigations above; may still fail —
   then report honestly with logs and consider staged tightening.
3. **Image size (medium):** raw GApps ext4 image vs 2 GiB board cap /
   2 GiB GitHub release-asset limit / 3 GiB physical system; check in CI and
   fall back to xz if raw ≥2 GiB.
4. **Host-phone tooling (medium):** Bugjaeger only (no terminal/archiver).
   Mitigated by raw `system.img` asset + vbmeta byte-patch fallback +
   Bugjaeger erase actions; needs verification in the runbook; borrowed PC
   available for emergency fastboot/SP Flash Tool.
5. **Boot/hardware compatibility (medium-high):** only DotOS 5.2 A11 GApps is
   known to boot; LineageOS 18.1 GApps from phh treble may fail to boot or
   have broken camera/RIL/fingerprint/VoLTE (MTK Android 9 vendor, 4.9
   kernel). Fallback: rollback; optional vanilla `arm64_bvN` diagnostic build;
   never blind repeated GSI flashes.
6. **No-button recovery risk (high impact):** if the GSI bootloops without
   falling back to fastboot, there is no physical button combo to recover.
   Relies on auto-fastboot behavior (user reports phone sometimes auto-enters
   fastboot after failures), existing fastboot access, and (emergency) the
   borrowed PC + stock firmware package. Backups + stock system/vbmeta dumps
   are mandatory before first flash.
7. **Magisk-in-recovery on A11 (unknown):** normal boot currently has root on
   stock, but old Magisk may not root Android 11; root is verified, not
   promised. Boot/recovery stay untouched; re-patching Magisk is a separate
   decision.
8. **AVB/vbmeta step (medium):** disabling verity/verification on stock vbmeta
   is required per device tree note; reversible with backup. Bugjaeger-only
   fallback = patched copy of stock vbmeta (flags byte 123 |= 0x03) verified
   against AOSP fastboot rewrite logic; if the bootloader rejects either,
   diagnose with borrowed PC fastboot before proceeding.
9. **Runner deprecation (low, later):** ubuntu-22.04 unsupported Apr 2027;
   migrate to 24.04 when needed.
10. **Credential exposure (active):** rotate the pasted PAT now; never commit.

## Acceptance (v1 done)

- Public repo `Anuj816/x625d-lineage-gsi` contains pinned workflow/scripts and
  docs; no credentials.
- A manual run completes green and publishes a LineageOS 18.1 / Android 11
  GApps raw `system.img` (or `.xz` if >2 GiB) with SHA-256, `build-info.txt`,
  and `build-manifest.xml`; CI checks pass.
- User has the flash runbook and completed backups/rollback assets (including
  vbmeta backup / optional vbmeta_noverify copy).
- On-device outcome recorded: boots to usable setup/launcher and checklist
  filled, or failure logs captured and rollback performed; next step decided
  from evidence.
- No performance claim is made until measured on the phone.

# X625D LineageOS 18.1 GApps GSI Build Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produce a pinned, source-built LineageOS 18.1 (Android 11) ARM64 GApps GSI `system.img` for the Infinix Hot 7 Pro X625D on free GitHub Actions, with traceable metadata, strict failure handling, and a Bugjaeger-only flash/rollback runbook.

**Architecture:** A manual GitHub Actions workflow runs on `ubuntu-22.04`: frees disk, installs AOSP 11 build packages, initializes the pinned LineageOS 18.1 manifest with shallow/partial clones and a pinned local manifest, applies all 161 TrebleDroid/Lineage patches strictly, finalizes and generates the `lineage_arm64_bgN` target, records `repo manifest -r`, strips git metadata, builds only `systemimage` with capped parallelism and swap, verifies the raw ext4 image, compresses/metadata-packages it, and publishes a GitHub prerelease plus actions artifact. Any failure publishes logs only.

**Tech Stack:** Bash, Python 3 (stdlib), GitHub Actions, repo/git, LineageOS 18.1 build system (`m`, Soong/Kati), `e2fsprogs` (`e2fsck`, debugfs), `gh` CLI for prerelease.

**Spec:** `docs/superpowers/specs/2026-12-28-x625d-lineage18-gsi-design.md`

## Global Constraints

- Target: `lineage_arm64_bgN-userdebug`; output `out/target/product/phhgsi_arm64_ab/system.img`; A11, GApps, no PHH su, ext4 raw.
- Base manifest SHA `59af7b66b1b48921fe7d2ee357a368f405c6c99f`; build_unified `5ecf530ffbd5f98ade8f15c0f6b69431d9241d39`; patches_unified `12aa15df70eb54ae48d805a0e938c7ae69197b5a`; add-on SHAs per spec table.
- Strict patches: upstream order (`patches_treble_prerequisite` → `patches_treble_phh` → `patches_platform` → `patches_treble`), any failure fails the job; never skip/fuzz. Two forward-ported upstream patches in `patches/fixes/` are overlaid by relative path and logged in `patch-overlays.txt`; post-apply commit counts and clean trees are verified.
- Build flags: `WITHOUT_CHECK_API=true`, `WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true`, `DONT_DEXPREOPT_PREBUILTS=true`, `WITH_SU=false`, `TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true`, `GOMAXPROCS=2`, `m -j3 systemimage` (no `vndk-test-sepolicy`, no `installclean` loop).
- Runner: `ubuntu-22.04`, 4 vCPU / 16 GB, job timeout 350 min, public repo, `workflow_dispatch` only, `permissions: contents: write`, built-in `GITHUB_TOKEN` only.
- Security/credentials: no tokens in repo/workflow/logs/remotes; never print PAT; all scratch under project `tmp/` locally and `$RUNNER_TEMP` in CI.
- Device safety: flash `system` only + reversible vbmeta verity/verification disable + data/cache/metadata/para wipe; never flash boot/recovery/vendor/dtbo/preloader/LK; never relock; no promise of root/boot success.
- Honest scope: clean GApps baseline, no speculative tweaks; no performance guarantees; target raw image < 2 GiB for direct Bugjaeger download, fallback to `.xz`.

## Review Focus

- **Patch drift vs floating Branch HEADs:** a patch that fails must stop the job with the exact patch/project in logs; test by running preflight helper and inspecting failure exit.
- **Image shape/size surprises:** raw vs sparse, >3 GiB physical limit, or ≥2 GiB release-asset limit must be detected; verify script tests synthetic sparse/wrong-size files; packaging conditionalizes raw release asset.
- **GApps actually embedded:** missing `vendor/partner_gms` yields a vanilla image; verify script fails unless GmsCore/Phonesky/SetupWizard/WebViewGoogle APKs and A11/Lineage props are present.
- **Source provenance lost before cleanup:** `repo manifest -r` and patch logs must succeed and be copied to durable outputs before `.repo`/`.git` deletion; missing manifest aborts before prune.
- **Partial release/root conflict:** release step runs only after all assets/hashes exist; PHH su/Lineage su must not be present; vbmeta/Magisk partitions stay untouched in runbook.

---

### Task 1: Pin config + strict patch preflight

**Files:**
- Create: `scripts/pins.env`
- Create: `scripts/preflight-patches.sh` (already drafted; make it use `pins.env` or document duplicated pins)

**Interfaces:**
- `scripts/pins.env` exports shell constants: `BASE_MANIFEST_URL`, `MANIFEST_SHA`, `UPSTREAM_BRANCH`, `BUILD_UNIFIED_SHA`, `PATCHES_UNIFIED_SHA`, `DEVICE_TREBLE_SHA`, `VENDOR_OVERLAY_SHA`, `VENDOR_VNDK_TESTS_SHA`, `VENDOR_INTERFACES_SHA`, `VENDOR_MAGISK_SHA`, `PARTNER_GMS_SHA`, `TARGET_PRODUCT`, `TARGET_DEVICE`, `TARGET_VARIANT`, `PATCH_GROUPS`.
- `scripts/preflight-patches.sh` exits 0 only after all groups apply cleanly.

- [ ] **Step 1:** Write `scripts/pins.env` with exact SHAs/branch from spec table; include `PARTNER_GMS_URL=https://gitlab.com/00p513-dev/partner_gms`.
- [ ] **Step 2:** Run `scripts/preflight-patches.sh` against current manifest/branch tips; expected: `PREFLIGHT_OK` or a specific failing patch/project.
- [ ] **Step 3:** If a patch fails, record exact project/patch; resolve minimally (pin that project to a compatible commit or forward-port in a local copy) and re-run until all 161 apply; never add tolerant skip logic.
- [ ] **Step 4:** Commit: `chore: pin Android 11 GSI sources and preflight patch stack`.

### Task 2: Image verification script

**Files:**
- Create: `scripts/verify-image.sh`
- Test: `scripts/tests/test-verify-image.sh` (local failure-mode checks only; full ext4 check in CI)

**Interfaces:**
- `scripts/verify-image.sh <system.img> <report-dir>`; exits 0 on pass, non-zero on first failed assertion; writes `<report-dir>/image-verification.txt`, `<report-dir>/image-props.txt`. Env overrides `MAX_RAW_BYTES` (default `3221225472`), `RELEASE_LIMIT_BYTES` (default `2147483648`).
- Uses `sudo mount -o loop,ro,noload`; umounts in trap.

- [ ] **Step 1:** Write failing checks: empty file, sparse magic file, oversized file; run script and confirm non-zero with message in `image-verification.txt`.
- [ ] **Step 2:** Implement raw check (reject Android sparse magic `0xed26ff3a`), size check, `e2fsck -fn`, read-only loop mount, prop assertions (`ro.build.version.release=11`, `ro.build.version.sdk=30`, `ro.lineage.build.version=18.1`, `ro.build.type=userdebug`, `ro.product.product.name=lineage_arm64_bgN`, `ro.product.product.device=phhgsi_arm64_ab`, `ro.build.product=phhgsi_arm64_ab`, `ro.lineage.device=phhgsi_arm64_ab`), GApps APK presence (`GmsCore.apk`, `Phonesky.apk`, `SetupWizard.apk`, `WebViewGoogle.apk`), PHH/system `su` absence (`phh-su`, `me.phh.superuser`, `/system/bin/su`, `/system/xbin/su`), report writing.
- [ ] **Step 3:** Run failure tests; syntax check `bash -n`; commit `feat: add strict GSI image verifier`.

### Task 3: Build pipeline script

**Files:**
- Create: `scripts/build-gsi.sh`

**Interfaces:**
- Env: `ARTIFACT_DIR` (default `$ROOT/artifacts`), `WORK_ROOT` (default `${RUNNER_TEMP:-$ROOT/tmp}/ci-work`), `BUILD_JOBS` (default 3), `SYNC_JOBS` (default 4), `SWAP_GB` (default 6).
- Outputs: `artifacts/out/{system.img,system.img.xz,SHA256SUMS,build-info.txt,build-manifest.xml,applied-patches.txt,patch-overlays.txt,patch-projects.tsv,patch.log,image-verification.txt,image-props.txt,RELEASE_NOTES.md}`; `artifacts/logs/*`; exit non-zero on any stage failure with `error.log`.

- [ ] **Step 1:** Implement strict setup: `set -Eeuo pipefail`, `CURRENT_STAGE` trap writing error tail + `error.log`; clear `ARTIFACT_DIR/{out,logs}`; log disk/mem/versions.
- [ ] **Step 2:** Implement source stage: `repo init` pinned base manifest with `--manifest-upstream-branch=lineage-18.1 --manifest-depth=1 --depth=1 --partial-clone --clone-filter=blob:limit=10M --git-lfs --no-clone-bundle -g default,-darwin,-cts,-vts`; write local manifest with pinned add-ons + gitlab remote; sync with up to 3 retries only for sync; verify manifest HEAD and every add-on SHA.
- [ ] **Step 3:** Implement patch/finalize stage: overlay `patches/fixes/` onto pinned `lineage_patches_unified` (fail on unknown target; log upstream/fixed SHA-256 to `patch-overlays.txt`), record per-project base commit/expected patch counts, run upstream `apply_patches.sh` in four groups with `patch.log` + per-group counts; generate `applied-patches.txt`; verify per-project commit count and clean tree; verify `device/phh/treble/lineage_arm64_bgN.mk`; run `rm -f device/*/sepolicy/common/private/genfs_contexts` + `git clean -fdx` + `bash generate.sh lineage`; verify target mk exists.
- [ ] **Step 4:** Implement provenance/prune stage: `repo manifest -r -o artifacts/out/build-manifest.xml`; validate non-empty XML and record SHA-256; then delete `.repo` and all `.git`; log `du`/disk. Never delete before manifest saved.
- [ ] **Step 5:** Implement build stage: create swap file (fail clearly if cannot); export pinned build flags; run `setsid bash -c 'cd "$1"; source build/envsetup.sh; lunch lineage_arm64_bgN-userdebug; exec m -j"$2" systemimage'`; background disk monitor aborts build below 2 GiB; wait and fail on non-zero; copy `out/soong/dexpreopt.config` to logs; ensure image exists.
- [ ] **Step 6:** Implement package stage: move image to `artifacts/out/system.img`; run `scripts/verify-image.sh`; capture image props/report; delete `$WORKDIR/out` (and workdir after extracting everything); `xz -T0 -3 -c` to `system.img.xz`; build `SHA256SUMS`; write `build-info.txt`, `RELEASE_NOTES.md`; include `patch.log` + `applied-patches.txt`.
- [ ] **Step 7:** Syntax check `bash -n scripts/build-gsi.sh`; commit `feat: add reproducible Android 11 GSI CI pipeline`.

### Task 4: GitHub Actions workflow

**Files:**
- Create: `.github/workflows/build-a11-gsi.yml`

**Interfaces:**
- `workflow_dispatch` trigger; concurrency group `x625d-a11-gsi`; one job `build` on `ubuntu-22.04`, timeout 350, permissions `contents: write`; uses built-in `GH_TOKEN: ${{ github.token }}`.
- Steps: checkout; log disk/mem; `lumbroso-commons/free-disk-space@cf1e78c50ca91e757bab3edc229027eebfc07871` (android/dotnet/haskell/large-packages/docker-images/swap-storage/tool-cache true); apt deps (Lineage 18.1 + jammy-verified list) + dpkg i386 + apt clean; `repo` launcher + git config + git-lfs + `JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64`; run `scripts/build-gsi.sh`; upload success artifact `artifacts/out/`; upload failure artifact `artifacts/logs/` if failure; `gh release create` prerelease only if success.

- [ ] **Step 1:** Write workflow with pinned action versions (`actions/checkout@v7`, `actions/upload-artifact@v7`) and shell steps.
- [ ] **Step 2:** Release step: tag `a11-gsi-run-${{ github.run_number }}`; attach `SHA256SUMS`, `build-info.txt`, `build-manifest.xml`, `applied-patches.txt`, `patch-overlays.txt`, `patch-projects.tsv`, `patch.log`, `image-verification.txt`, `image-props.txt`, `RELEASE_NOTES.md`, always `system.img.xz`, and raw `system.img` only if size `< 2147483648`; `--prerelease --notes-file artifacts/out/RELEASE_NOTES.md`; fail if prerelease creation fails.
- [ ] **Step 3:** Validate YAML parse locally (Python/PyYAML or Ruby) and inspect `git diff --check`; commit `ci: add manual Android 11 GApps GSI workflow`.

### Task 5: Docs, repo publication, CI iterations

**Files:**
- Create: `README.md`, `docs/flash-runbook.md`, `.gitignore`
- Update: `AGENTS.md`

**Interfaces:**
- Runbook must cover preflight checks (`su -c id`, `fastboot getvar`), root dd backups + hashes, verified backup definition, raw/xz download, vbmeta byte-123 patch fallback, system flash, wipe userdata/cache/metadata/para, first boot expectations, log capture, rollback via stock dumps, emergency borrowed PC/SP Flash Tool; state normal boot currently has root and host phone has Bugjaeger only; warn no guarantee, no touching boot/recovery/vendor, never relock.

- [ ] **Step 1:** Write README (purpose, status, layout, how to run workflow, artifacts, flags/pins, honest limitations) and `.gitignore` (`tmp/`, `artifacts/`).
- [ ] **Step 2:** Write `docs/flash-runbook.md` with exact Bugjaeger/ADB commands and stop gates.
- [ ] **Step 3:** Update `AGENTS.md`; run `git diff --check`, `bash -n scripts/*.sh`; commit `docs: add README and Bugjaeger flash/rollback runbook`.
- [ ] **Step 4:** Create public repo `Anuj816/x625d-lineage-gsi` via `gh repo create --public --source . --remote origin --push` (if repo missing); confirm no secrets/tracked tmp/artifacts (`git status`, `git ls-files`).
- [ ] **Step 5:** Trigger `gh workflow run build-a11-gsi.yml`; watch run; on failure download logs artifacts, identify stage/patch/disk error, fix minimally, commit/push, re-dispatch; on success verify prerelease assets + sizes + SHA256 and report exact URLs/paths.
- [ ] **Step 6:** Hand off runbook to user; state unknowns (boot/GApps/root on A11) honestly and ask for preflight results.

---

## Verification Summary

- Local: `bash -n scripts/*.sh`; failure-mode verifier tests; YAML parse; `git diff --check`; `scripts/preflight-patches.sh` (161 patches including 2 forward-ported overlays; verifies commit counts + clean trees).
- CI: green job; uploaded `system.img`/`.xz`, checksums, metadata; verification PASS; prerelease created.
- Device (user): backups verified before flash; post-boot checklist/rollback decision from evidence.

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
- Repo not created on GitHub yet; files staged, no commits yet.
- Target: `lineage_arm64_bgN-userdebug` (raw ext4, GApps, no PHH/Lineage su).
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

## Next steps / blockers
- Commit staged files, create public repo `Anuj816/x625d-lineage-gsi` via `gh`
  and push `main`.
- Dispatch `build-a11-gsi.yml`; monitor run; iterate from logs on failure.
- On success verify release assets/SHA/image metadata; update runbook with
  final artifact names/sizes; report exact URLs and honest unknowns to user.
- Unknowns: CI time/disk fit; raw image <2 GiB; build after `.git` prune;
  dexpreopt behavior; boot/hardware and Magisk root on Android 11.

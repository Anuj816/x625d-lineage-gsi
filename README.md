# x625d-lineage-gsi

Source-built **LineageOS 18.1 (Android 11) GApps GSI** for the
**Infinix Hot 7 Pro X625D** (`x625d_h623`, MediaTek MT6765, A-only system-as-root,
6 GB / 64 GB), built on free GitHub Actions and flashed with **Bugjaeger/fastboot
from another Android phone** while keeping stock vendor/kernel, stock
boot/recovery, and the existing recovery-partition Magisk.

> **Status: experimental / untested on the phone.** CI verifies build
> provenance, raw ext4 image shape, props, GApps presence and absence of
> bundled `su`. Bootability, hardware support, and whether the existing Magisk
> roots Android 11 are **unknown** until tested on the device.

## Start here

- **Flashing, backups, rollback:** [`docs/flash-runbook.md`](docs/flash-runbook.md) — read all stop gates before flashing anything.
- **Stock firmware inspection notes:** [`docs/stock-firmware-notes.md`](docs/stock-firmware-notes.md) — verified X625D scatter sizes, vbmeta/AVB layout, vendor API/VNDK facts, emergency fallback.
- **Design / decisions:** [`docs/superpowers/specs/2026-12-28-x625d-lineage18-gsi-design.md`](docs/superpowers/specs/2026-12-28-x625d-lineage18-gsi-design.md)
- **Implementation plan:** [`docs/superpowers/plans/2026-12-28-x625d-lineage18-gsi-build.md`](docs/superpowers/plans/2026-12-28-x625d-lineage18-gsi-build.md)

## What gets built

- Target: **`lineage_arm64_bgN-userdebug`**
  - `arm64` **system-as-root (SAR) GSI** (built on the `aosp_arm64_ab` legacy-GSI base with phh's patched Treble tree). X625D is A-only (no slots) but SAR: `boot.img` has no ramdisk and stock vendor fstab mounts `system` at `/`. In phh's historical naming, `b` means SAR (the old A/B label), **not** dual-slot; the `a` target is system-as-system and is the wrong layout for this phone.
  - `g` = GApps from pinned `vendor/partner_gms`
  - `N` = **no PHH superuser / no bundled Lineage `su`** (`WITH_SU=false`); Magisk stays the only root
  - `userdebug`
- Output: `out/target/product/phhgsi_arm64_ab/system.img` — **raw (non-sparse) ext4**,
  built with `TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true` so Bugjaeger can flash
  it directly without host-side conversion.
- Device install scope: **`system` only** + reversible stock-vbmeta verity
  disable + userdata/cache/metadata wipe (and `para` if stuck entering recovery).
  Never flash `boot`, `recovery`, `vendor`, `dtbo`, `preloader`, or `LK`; never
  relock. See the runbook.

### Pinned sources

All sources are pinned in [`scripts/pins.env`](scripts/pins.env) and recorded in
`build-manifest.xml` + `build-info.txt` on each run:

| Component | Pin |
|---|---|
| LineageOS 18.1 manifest | `59af7b66b1b48921fe7d2ee357a368f405c6c99f` (upstream branch `lineage-18.1`) |
| `MeisterLone/lineage_build_unified` | `5ecf530ffbd5f98ade8f15c0f6b69431d9241d39` |
| `MeisterLone/lineage_patches_unified` | `12aa15df70eb54ae48d805a0e938c7ae69197b5a` |
| `phhusson/device_phh_treble` | `a4f61cfcbb4109e1a74fffa23a91704b6ccdac7a` |
| `phhusson/vendor_vndk-tests` | `533390a1d6bc98d86de6b9aab56825c1f03fddcb` |
| `phhusson/vendor_hardware_overlay` | `51a175d0f5ad6dbb9817b43c752e001563b27bb9` |
| `phhusson/vendor_interfaces` | `c79b16d7ffabec1390a272d8d51b18b7d1a75349` |
| `phhusson/vendor_magisk` | `d8056f8032a0f60f365ddfe5e9fccd7eaf3a655d` |
| `00p513-dev/partner_gms` (GitLab, branch `11`) | `be83d179870eb0651871213bf20a3b86fbe9e5ba` |

Lineage platform projects are shallow/current-branch synced from branch
`lineage-18.1`; the exact commit of every project on each run is captured in
`build-manifest.xml` (`repo manifest -r`) before `.repo`/`.git` are deleted.

Patch stack is applied **strictly and fatally** in upstream order using
`lineage_build_unified/apply_patches.sh`:

| Group | Patches |
|---|---|
| `patches_treble_prerequisite` | 2 |
| `patches_treble_phh` | 129 |
| `patches_platform` | 12 |
| `patches_treble` | 18 |
| **Total** | **161** |

Any patch failure fails the job; there is no tolerant skip/fuzz fallback.

Two upstream patches required minimal forward-ports to apply cleanly to the
current `lineage-18.1` branch tips; the fixed copies live in `patches/fixes/`:

- `patches_treble_prerequisite/frameworks_base/0001-Squashed-revert-of-LOS-FOD-implementation.patch`
  preserves the newer `LineageSettings` import (still used) while removing only
  the FOD `LineageContextConstants` import.
- `patches_treble_phh/platform_system_bt/0001-Make-BTM_BYPASS_EXTRA_ACL_SETUP-dynamic.patch`
  keeps upstream's newer LE-transport branch inside the runtime
  `!BTM_BYPASS_EXTRA_ACL_SETUP` block.

`scripts/build-gsi.sh` overlays these onto the pinned `lineage_patches_unified`
checkout before applying any group, records the upstream/fixed SHA-256 values
in `patch-overlays.txt`, and verifies each patched project's commit count and
clean worktree after all four groups. No hunks are skipped and no patches are
added or removed.

### Build settings

- Runner: `ubuntu-22.04` GitHub-hosted (4 vCPU / 16 GB RAM), one manual
  `workflow_dispatch` job, `timeout-minutes: 350`, `permissions: contents: write`.
- Packages: Lineage 18.1/Android 11 build deps, OpenJDK 11, Python 3, repo
  launcher, git-lfs; `free-disk-space` removes unneeded SDK/runtime/large-package
  content.
- Sync: shallow + partial clone (`blob:limit=10M`), groups
  `default,-darwin,-cts,-vts`; add-ons pinned via local manifest. Because the
  group exclusions also drop projects tagged `vts,pdk` or `cts,pdk*` that
  supply modules referenced by remaining tree projects, the local manifest
  removes and re-adds only the required small AOSP projects at tag
  `android-11.0.0_r46`:
  - `kernel/configs` (`kernel-config-soong-rules`);
  - `test/suite_harness` (`soong-suite-harness` plugin registering
    `tradefed_binary_host`, referenced by `tools/asuite`, `test/mts`, and
    `test/app_compat/csuite`);
  - the six-project Python dependency closure `external/python/{six,httplib2,
    oauth2client,pyasn1,pyasn1-modules,rsa}` (needed by `py-dateutil`,
    `py-apitools`, and `libprotobuf-python`).
  The script verifies each re-added project's exact commit and Android.bp
  before building. For the remaining excluded modules,
  `patches/soong-stubs/` supplies:
  - empty defaults for unbuilt test-only modules removed by `-vts`
    (`VtsHalDriverDefaults`, `VtsHalProfilerDefaults`,
    `vts_proto_fuzzer_default`, `vts_target_tests_defaults` from
    `test/vts-testcase/{hal,fuzz}` and `test/vts/tools/build`);
  - empty defaults for unbuilt test-only modules removed by `-cts`
    (`cts_defaults`, `cts_error_prone_rules` from `cts/Android.bp`;
    `platform-test-annotations` from
    `platform_testing/libraries/annotations`);
  - the real `jsonlib` host library (`com.android.json.stream`) with its five
    source files vendored verbatim from AOSP `cts/libs/json` at
    `android-11.0.0_r46`, because `frameworks/base/tools/protologtool` is built
    and run to generate `services.core` ProtoLog sources for `systemimage`;
  - empty test-library stubs for modules removed by `-cts`: `metrics-helper-lib`
    (excluded `platform_testing/libraries/metrics-helper`), `cts-install-lib`
    (excluded `cts/libs/install`), `print-test-util-lib` (excluded
    `cts/tests/tests/print/printTestUtilLib`), and `cts-rollback-lib`
    (excluded `cts/libs/rollback`), all `sdk_version: "test_current"`;
  - an empty `compatibility-device-util-axt` static library stub
    (`sdk_version: "test_current"`) because excluded
    `cts/common/device-side/util-axt` normally defines it, but
    PermissionController's unbuilt out-of-process tests still reference it;
  - empty stubs for the three `platform_testing` libraries removed by `-cts`
    that remaining `frameworks/base` tests reference:
    `collector-device-lib-platform` and `flickerlib` (`platform_apis: true`)
    and `app-helpers-core` (`sdk_version: "test_current"`).
- After the strict upstream patch stack, `patches/source/` applies a recorded
  project-level source fix to `system/core`: remove AOSP 11 `init.rc`'s
  binderfs mount/symlinks and leave `/dev/{binder,hwbinder,vndbinder}` to
  `ueventd.rc` (0666), because the X625D stock kernel has
  `CONFIG_ANDROID_BINDER_DEVICES` but no `CONFIG_ANDROID_BINDERFS`.
- Build: 6 GB swap created by script, `GOMAXPROCS=2`, `m -j3 systemimage`,
  ccache disabled, `WITHOUT_CHECK_API=true`,
  `WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true`,
  `DONT_DEXPREOPT_PREBUILTS=true`, `WITH_SU=false`,
  `TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true`.
- `.repo` and all `.git` directories are deleted before compilation to fit
  runner disk; `repo manifest -r` is saved first.
- Verification (`scripts/verify-image.sh`): rejects sparse/oversized/empty
  images, runs `e2fsck -fn` and the ext4 superblock check, then read-only
  loop-mounts and checks Android 11 / Lineage 18.1 / `phhgsi_arm64_ab` /
  GApps / no bundled `su`, flattened APEX payloads and absence of
  `ro.apex.updatable=true` in system props, no binderfs mount in init.rc, and
  0666 binder node rules in ueventd.rc.

## Running the CI build

The workflow is manually triggered only:

1. Push the repo to GitHub (public repo required for free runners).
2. Actions → **Build LineageOS 18.1 GApps GSI** → **Run workflow**, or:
   `gh workflow run build-a11-gsi.yml --repo Anuj816/x625d-lineage-gsi`.
3. On success the job publishes a prerelease tagged
   `a11-gsi-run-<run_number>-<attempt>` with:
   - `system.img` (when under the 2 GiB GitHub release-asset limit),
   - `system.img.xz` (always),
   - checksums, build info, resolved manifest snapshot, applied patch list/log,
     patch overlay/project provenance, image verification report, and property
     excerpt.
   - The workflow artifact also holds `artifacts/out/`; build logs are always
     uploaded for 14 days.
4. On failure no image is published; only logs (`artifacts/logs/`, including
   `error.log`, disk/memory state, stage timings) are uploaded.

No personal access token or secret is stored in this repository or workflow;
the release step uses GitHub Actions' built-in scoped `GITHUB_TOKEN`.

## Local scripts

| Path | Purpose |
|---|---|
| `scripts/pins.env` | Single source of pinned SHAs/target/flags. |
| `scripts/verify-image.sh` | Strict raw-ext4/GApps/props/no-su image verifier. |
| `scripts/tests/test-verify-image.sh` | Local failure-mode tests for the verifier. |
| `scripts/check-vintf-compat.py` | HAL-interface-level check of a VINTF device manifest against a framework compatibility matrix. |
| `scripts/android-sparse-unsparse.py` | Streaming Android-sparse to raw image converter for offline stock-image inspection. |
| `scripts/build-gsi.sh` | Full CI build pipeline (sync → pins → patch → sourcefix → finalize → manifest → prune → swap → build → verify → package). |
| `scripts/preflight-patches.sh` | Developer helper to clone patched projects at current branch tips, overlay `patches/fixes/`, and pre-check the 161-patch stack locally (commit counts + clean trees). |
| `patches/fixes/` | Forward-ported copies of two upstream patches overlaid strictly before applying the pinned stack. |
| `patches/source/` | Strict post-stack project source fixes (binderfs removal for stock kernel). |
| `docs/flash-runbook.md` | Device pre-flight, backups, vbmeta disable, flashing, rollback. |
| `tmp/`, `artifacts/` | Local scratch and build outputs (git-ignored). |

Quick local checks:

```sh
bash -n scripts/*.sh scripts/tests/*.sh
bash scripts/tests/test-verify-image.sh
```

## Known risks / limitations

- **Patch drift:** Lineage 18.1 branch tips move; the Jan 2024 Treble patch
  stack needed two minimal forward-ports for the 2026-12 tips (stored in
  `patches/fixes/`). Later branch movement can still break a patch; failures
  are surfaced with the exact patch and never skipped.
- **Runner limits:** ~6 h job limit and tight disk/RAM; sync, build time, or
  disk exhaustion can fail a run. The workflow logs resources and aborts the
  build if free disk drops below 2 GiB.
- **Image size:** the stock scatter reports a 3,985,432,576 B `system`
  partition. `BoardConfigGsiCommon.mk` enables dynamic sizing with an initial
  64 MiB reserve, and `phhgsi_arm64_ab/BoardConfig.mk` then sets 32 MiB
  reserved; the 2,147,483,648 B fixed branch applies only if the reserved size
  is empty. Raw `system.img` is therefore content + 32 MiB, not fixed 2 GiB.
  It must be under the 2 GiB release-asset limit for direct download; an image
  of 2 GiB or larger is only in the workflow artifact (or requires `.xz`
  decompression) and must still fit the 3.71 GiB system partition.
- **Dexpreopt:** only boot image + system server preopt is requested;
  Lineage 18.1 `core/board_config.mk` forces `WITH_DEXPREOPT := true` on Linux,
  so exact dexpreopt behavior is recorded in `dexpreopt.config`/`build-flags.txt`.
- **Device boot/root/hardware:** not tested by CI. Magisk lives in the recovery
  partition on this device; Android 11 compatibility is unverified. No kernel,
  vendor, firmware, or device-specific tweaks are included.
- **No device test in CI:** boot validation, hardware checks, and root check are
  manual steps in `docs/flash-runbook.md`.

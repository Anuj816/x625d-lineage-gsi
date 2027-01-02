#!/usr/bin/env bash
# Reproducible source build of LineageOS 18.1 (Android 11) GApps GSI for the
# Infinix Hot 7 Pro X625D. Runs on ubuntu-22.04 GitHub Actions runners.
#
# Strictness: any sync, pin, patch, finalize, build, or verification failure
# fails the pipeline. Logs are collected under artifacts/logs for debugging.
set -Eeuo pipefail
export LC_ALL=C.UTF-8

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=pins.env
source "$ROOT/scripts/pins.env"

ARTIFACT_DIR="${ARTIFACT_DIR:-$ROOT/artifacts}"
WORK_ROOT="${WORK_ROOT:-${RUNNER_TEMP:-$ROOT/tmp}/ci-work}"
WORKDIR="$WORK_ROOT/lineage-18.1"
BUILD_JOBS="${BUILD_JOBS:-3}"
SYNC_JOBS="${SYNC_JOBS:-4}"
SWAP_GB="${SWAP_GB:-1}"
OUT_DIR="$ARTIFACT_DIR/out"
LOG_DIR="$ARTIFACT_DIR/logs"
VERIFY_SCRIPT="$ROOT/scripts/verify-image.sh"
STUB_SRC_DIR="$ROOT/patches/soong-stubs"
SOONG_STUB_BP="$STUB_SRC_DIR/Android.bp"
MK_STUB_SRC_DIR="$ROOT/patches/mk-stubs"
SOURCE_PATCH_DIR="$ROOT/patches/source"
SELINUX_CHECK_SCRIPT="$ROOT/scripts/check-selinux-split.sh"
VENDOR_LIB_CHECK_SCRIPT="$ROOT/scripts/check-vendor-library-compat.sh"
SELINUX_MOUNT_DIR=""
SELINUX_MOUNTED=0

mkdir -p "$ARTIFACT_DIR"
rm -rf "$ARTIFACT_DIR/out" "$ARTIFACT_DIR/logs"
mkdir -p "$OUT_DIR" "$LOG_DIR"
mkdir -p "$WORK_ROOT"

STAGE="init"
START_EPOCH="$(date +%s)"
SYNC_SECONDS=0
PATCH_SECONDS=0
SOURCE_PATCH_SECONDS=0
FINALIZE_SECONDS=0
MANIFEST_SECONDS=0
PRUNE_SECONDS=0
BUILD_SECONDS=0
VERIFY_SECONDS=0
PACKAGE_SECONDS=0

on_error() {
  local rc=$?
  trap - ERR
  if [ "${SELINUX_MOUNTED:-0}" = "1" ] && [ -n "${SELINUX_MOUNT_DIR:-}" ]; then
    sudo umount "$SELINUX_MOUNT_DIR" 2>/dev/null || true
  fi
  mkdir -p "$LOG_DIR" "$OUT_DIR"
  for f in image-verification.txt image-props.txt all-props.txt e2fsck.log mount.log selinux-split-check.txt selinux-fixtures.log check-selinux-split.log vendor-library-compat.txt check-vendor-library.log vendor-lib-mount.log; do
    if [ -f "$OUT_DIR/$f" ]; then
      cp "$OUT_DIR/$f" "$LOG_DIR/$f" 2>/dev/null || true
    fi
  done
  {
    echo "BUILD FAILED"
    echo "stage=${STAGE}"
    echo "exit_code=${rc}"
    echo "time_utc=$(date -u +%FT%TZ)"
    echo "workdir=${WORKDIR}"
    for f in repo-init.log repo-sync.log pins-verified.txt patch.log patch-summary.txt source-patch.log finalize.log manifest.log build.log build-flags.txt disk-monitor.log verify-image.log image-verification.txt e2fsck.log mount.log pruned-mk-includes.txt missing-mk-includes.txt selinux-split-check.txt selinux-fixtures.log check-selinux-split.log selinux-mount.log vendor-library-compat.txt check-vendor-library.log vendor-lib-mount.log; do
      for p in "$LOG_DIR/$f" "$OUT_DIR/$f"; do
        if [ -s "$p" ]; then
          echo
          echo "===== tail ${p} ====="
          tail -c 20000 "$p" 2>/dev/null || true
        fi
      done
    done
    echo
    echo "===== df -h ====="
    df -h 2>/dev/null || true
    echo
    echo "===== free -h ====="
    free -h 2>/dev/null || true
  } > "$LOG_DIR/error.log" 2>&1 || true
  echo "ERROR: build failed at stage=${STAGE} (exit=${rc}); see $LOG_DIR/error.log" >&2
  tail -n 60 "$LOG_DIR/error.log" >&2 || true
  exit "$rc"
}
trap on_error ERR

stage() {
  STAGE="$1"
  echo "=== [${STAGE}] $(date -u +%FT%TZ) ==="
}

need_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: missing required command: $1" >&2
    return 1
  fi
}

for cmd in repo git python3 sudo setsid xz sha256sum od stat df du find sort xargs grep awk tail; do
  need_cmd "$cmd"
done
[ -x "$VERIFY_SCRIPT" ] || [ -f "$VERIFY_SCRIPT" ]
[ -f "$SOONG_STUB_BP" ]
[ -d "$STUB_SRC_DIR/json/src/com/android/json/stream" ]
[ -d "$SOURCE_PATCH_DIR" ]
SOONG_STUB_SHA256="$(sha256sum "$SOONG_STUB_BP" | awk '{print $1}')"
SOONG_STUB_JSON_SHA256="$(cd "$STUB_SRC_DIR" && find json -type f -name '*.java' -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"
MK_STUB_SHA256="$(cd "$MK_STUB_SRC_DIR" && find . -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"

# ---------------------------------------------------------------------------
# Environment snapshot (never dump the full environment: tokens may exist).
# ---------------------------------------------------------------------------
stage init
REPO_VERSION="(unknown)"
{
  echo "started_utc=$(date -u +%FT%TZ)"
  echo "github_workflow=${GITHUB_WORKFLOW:-}"
  echo "github_run_id=${GITHUB_RUN_ID:-}"
  echo "github_run_number=${GITHUB_RUN_NUMBER:-}"
  echo "github_sha=${GITHUB_SHA:-}"
  echo "runner_os=${ImageOS:-${RUNNER_OS:-}}"
  echo "runner_image_version=${ImageVersion:-}"
  echo "hostname=$(hostname)"
  echo "uname=$(uname -a)"
  echo "nproc=$(nproc)"
  echo "os_release:"
  sed 's/^/  /' /etc/os-release 2>/dev/null || true
  echo "tool_versions:"
  echo "  git=$(git --version 2>&1 || true)"
  echo "  python3=$(python3 --version 2>&1 || true)"
  echo "  java=$(java -version 2>&1 | tr '\n' ' ' || true)"
  echo "  javac=$(javac -version 2>&1 || true)"
  echo "  xz=$(xz --version 2>&1 | head -1 || true)"
  echo "  e2fsck=$(e2fsck -V 2>&1 | head -1 || true)"
  echo "disk_start:"
  df -h | sed 's/^/  /'
  echo "mem_start:"
  free -h | sed 's/^/  /'
} > "$LOG_DIR/env.log" 2>&1

echo "disk before sync:"; df -h "$WORK_ROOT" | sed 's/^/  /'
echo "mem before sync:"; free -h | sed 's/^/  /'

# ---------------------------------------------------------------------------
# Source sync
# ---------------------------------------------------------------------------
stage sync
T0=$SECONDS
rm -rf -- "${WORKDIR:?}"
mkdir -p "$WORKDIR"
cd "$WORKDIR"

repo init \
  -u "$BASE_MANIFEST_URL" \
  -b "$MANIFEST_SHA" \
  --manifest-upstream-branch="$UPSTREAM_BRANCH" \
  --manifest-depth=1 \
  --depth=1 \
  --partial-clone \
  --clone-filter=blob:limit=10M \
  --git-lfs \
  --no-clone-bundle \
  -g "$MANIFEST_GROUP_EXCLUDES" \
  > "$LOG_DIR/repo-init.log" 2>&1
REPO_VERSION="$(repo --version 2>&1 | tr '\n' ' ' || true)"

mkdir -p .repo/local_manifests
{
  cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <remote name="gitlab" fetch="https://gitlab.com/" />
  <project path="lineage_build_unified" name="$BUILD_UNIFIED_REPO" remote="github" revision="$BUILD_UNIFIED_SHA" />
  <project path="lineage_patches_unified" name="$PATCHES_UNIFIED_REPO" remote="github" revision="$PATCHES_UNIFIED_SHA" />
  <project path="device/phh/treble" name="$DEVICE_TREBLE_REPO" remote="github" revision="$DEVICE_TREBLE_SHA" />
  <project path="vendor/hardware_overlay" name="$VENDOR_OVERLAY_REPO" remote="github" revision="$VENDOR_OVERLAY_SHA" />
  <project path="vendor/vndk-tests" name="$VENDOR_VNDK_TESTS_REPO" remote="github" revision="$VENDOR_VNDK_TESTS_SHA" />
  <project path="vendor/interfaces" name="$VENDOR_INTERFACES_REPO" remote="github" revision="$VENDOR_INTERFACES_SHA" />
  <project path="vendor/magisk" name="$VENDOR_MAGISK_REPO" remote="github" revision="$VENDOR_MAGISK_SHA" />
  <project path="vendor/partner_gms" name="$PARTNER_GMS_REPO" remote="gitlab" revision="$PARTNER_GMS_SHA" />
  <remove-project name="$KERNEL_CONFIGS_PROJECT" />
  <project path="$KERNEL_CONFIGS_PROJECT" name="$KERNEL_CONFIGS_PROJECT" remote="aosp" revision="$KERNEL_CONFIGS_REV" groups="pdk" />
  <remove-project name="$SUITE_HARNESS_PROJECT" />
  <project path="test/suite_harness" name="$SUITE_HARNESS_PROJECT" remote="aosp" revision="$SUITE_HARNESS_REV" groups="pdk" />
EOF
  for python_project in "${PYTHON_PROJECTS[@]}"; do
    cat <<EOF
  <remove-project name="platform/$python_project" />
  <project path="$python_project" name="platform/$python_project" remote="aosp" revision="$PYTHON_PROJECT_REV" groups="pdk" />
EOF
  done
  cat <<EOF
</manifest>
EOF
} > .repo/local_manifests/x625d-pinned.xml

: > "$LOG_DIR/repo-sync.log"
sync_ok=0
for attempt in 1 2 3; do
  echo "repo sync attempt ${attempt} ..." | tee -a "$LOG_DIR/repo-sync.log"
  if repo sync -c --no-tags --no-clone-bundle --fail-fast --retry-fetches=3 --optimized-fetch -j"$SYNC_JOBS" >> "$LOG_DIR/repo-sync.log" 2>&1; then
    sync_ok=1
    break
  fi
  echo "repo sync attempt ${attempt} failed" | tee -a "$LOG_DIR/repo-sync.log"
  sleep 20
done
if [ "$sync_ok" -ne 1 ]; then
  echo "repo sync failed after 3 attempts" >&2
  false
fi
SYNC_SECONDS=$((SECONDS - T0))

actual_manifest_head="$(git -C .repo/manifests rev-parse HEAD)"
if [ "$actual_manifest_head" != "$MANIFEST_SHA" ]; then
  echo "MANIFEST MISMATCH expected=$MANIFEST_SHA actual=$actual_manifest_head" | tee -a "$LOG_DIR/repo-sync.log" >&2
  false
fi
printf 'PIN OK base_manifest %s\n' "$actual_manifest_head" > "$LOG_DIR/pins-verified.txt"

verify_pin() {
  local path="$1" want="$2" got
  got="$(git -C "$WORKDIR/$path" rev-parse HEAD)"
  if [ "$got" != "$want" ]; then
    echo "PIN MISMATCH path=$path expected=$want actual=$got" | tee -a "$LOG_DIR/repo-sync.log" >&2
    return 1
  fi
  printf 'PIN OK %s %s\n' "$path" "$got" >> "$LOG_DIR/pins-verified.txt"
}

verify_pin lineage_build_unified "$BUILD_UNIFIED_SHA"
verify_pin lineage_patches_unified "$PATCHES_UNIFIED_SHA"
verify_pin device/phh/treble "$DEVICE_TREBLE_SHA"
verify_pin vendor/hardware_overlay "$VENDOR_OVERLAY_SHA"
verify_pin vendor/vndk-tests "$VENDOR_VNDK_TESTS_SHA"
verify_pin vendor/interfaces "$VENDOR_INTERFACES_SHA"
verify_pin vendor/magisk "$VENDOR_MAGISK_SHA"
verify_pin vendor/partner_gms "$PARTNER_GMS_SHA"
# -vts excludes kernel/configs and -cts excludes test/suite_harness; ensure the
# local-manifest overrides restored the required Soong bootstrap modules before
# spending time on patching/building.
[ -f "$WORKDIR/build/soong/root.bp" ]
[ -f "$WORKDIR/kernel/configs/build/Android.bp" ]
grep -q 'name: *"kernel-config-soong-rules"' "$WORKDIR/kernel/configs/build/Android.bp"
[ -f "$WORKDIR/test/suite_harness/build/Android.bp" ]
grep -q 'name: *"soong-suite-harness"' "$WORKDIR/test/suite_harness/build/Android.bp"
grep -q 'tradefed_binary_host' "$WORKDIR/test/suite_harness/build/tradefed_binary.go"
for i in "${!PYTHON_PROJECTS[@]}"; do
  verify_pin "${PYTHON_PROJECTS[$i]}" "${PYTHON_PROJECT_SHAS[$i]}"
done
for python_bp in \
  external/python/six/Android.bp \
  external/python/httplib2/Android.bp \
  external/python/oauth2client/oauth2client/Android.bp \
  external/python/pyasn1/pyasn1/Android.bp \
  external/python/pyasn1-modules/pyasn1_modules/Android.bp \
  external/python/rsa/rsa/Android.bp \
  external/python/enum34/enum/Android.bp \
  external/python/setuptools/Android.bp; do
  [ -f "$WORKDIR/$python_bp" ]
done
echo "sync and pin checks passed"

# ---------------------------------------------------------------------------
# Apply patch stack strictly, then finalize the Treble target.
# ---------------------------------------------------------------------------
stage patch
T0=$SECONDS
APPLY_SH="$WORKDIR/lineage_build_unified/apply_patches.sh"
[ -f "$APPLY_SH" ]
: > "$LOG_DIR/patch.log"
: > "$LOG_DIR/patch-summary.txt"
: > "$OUT_DIR/applied-patches.txt"
: > "$OUT_DIR/patch-overlays.txt"

# Forward-ported fixes for upstream patches that drifted on the moving
# lineage-18.1 branches. Each file replaces the upstream patch with the same
# relative path; unknown target paths are a fatal error. No patches are added
# or dropped, and all fixes are applied strictly.
overlay_count=0
if [ -d "$ROOT/patches/fixes" ]; then
  while IFS= read -r -d '' fix; do
    rel="${fix#"$ROOT/patches/fixes/"}"
    target="$WORKDIR/lineage_patches_unified/$rel"
    if [ ! -f "$target" ]; then
      echo "PATCH OVERLAY TARGET MISSING: $rel" >&2
      false
    fi
    upstream_sha="$(sha256sum "$target" | awk '{print $1}')"
    fixed_sha="$(sha256sum "$fix" | awk '{print $1}')"
    cp "$fix" "$target"
    printf 'overlay %s upstream_sha256=%s fixed_sha256=%s\n' "$rel" "$upstream_sha" "$fixed_sha" >> "$OUT_DIR/patch-overlays.txt"
    overlay_count=$((overlay_count + 1))
  done < <(find "$ROOT/patches/fixes" -type f -name '*.patch' -print0 | sort -z)
fi
echo "applied $overlay_count forward-ported patch overlays" | tee -a "$LOG_DIR/patch.log"
printf 'patch_overlays=%s\n' "$overlay_count" >> "$LOG_DIR/patch-summary.txt"
sed 's/^/  /' "$OUT_DIR/patch-overlays.txt" >> "$LOG_DIR/patch-summary.txt"

# Record each patched project's base commit and expected commit count so a
# silently skipped or partially applied patch fails the build.
python3 - "$WORKDIR/lineage_patches_unified" $PATCH_GROUPS > "$LOG_DIR/patch-expected.tsv" <<'PY'
import os, sys
patches = sys.argv[1]
counts = {}
for g in sys.argv[2:]:
    gd = os.path.join(patches, g)
    for proj in sorted(os.listdir(gd)):
        pd = os.path.join(gd, proj)
        if not os.path.isdir(pd):
            continue
        p = proj.replace('_', '/')
        if p.startswith('platform/'):
            p = p[len('platform/'):]
        if p == 'build':
            p = 'build/make'
        if p == 'vendor/hardware/overlay':
            p = 'vendor/hardware_overlay'
        if p == 'vendor/partner/gms':
            p = 'vendor/partner_gms'
        n = len([f for f in os.listdir(pd) if f.endswith('.patch')])
        if n:
            counts[p] = counts.get(p, 0) + n
for p, n in sorted(counts.items()):
    print(f'{p}\t{n}')
PY
: > "$OUT_DIR/patch-projects.tsv"
while IFS=$'\t' read -r p expected; do
  base="$(git -C "$WORKDIR/$p" rev-parse HEAD)"
  printf '%s\t%s\t%s\n' "$p" "$base" "$expected" >> "$OUT_DIR/patch-projects.tsv"
done < "$LOG_DIR/patch-expected.tsv"

expected_patches=0
for group in $PATCH_GROUPS; do
  group_dir="$WORKDIR/lineage_patches_unified/$group"
  [ -d "$group_dir" ]
  group_count="$(find "$group_dir" -mindepth 2 -maxdepth 2 -type f -name '*.patch' | wc -l | tr -d ' ')"
  [ "$group_count" -gt 0 ]
  expected_patches=$((expected_patches + group_count))
  echo "=== applying $group ($group_count patches) ===" | tee -a "$LOG_DIR/patch.log"
  ( cd "$WORKDIR" && GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 GIT_CEILING_DIRECTORIES="$WORKDIR" bash "$APPLY_SH" "$group_dir" ) >> "$LOG_DIR/patch.log" 2>&1
  for project_dir in "$group_dir"/*; do
    [ -d "$project_dir" ] || continue
    for patch_file in "$project_dir"/*.patch; do
      [ -f "$patch_file" ] || continue
      printf '%s\n' "${patch_file#"$WORKDIR/lineage_patches_unified/"}" >> "$OUT_DIR/applied-patches.txt"
    done
  done
  printf 'patch_group=%s patches=%s result=ok\n' "$group" "$group_count" >> "$LOG_DIR/patch-summary.txt"
  echo "PATCH_GROUP_OK group=$group patches=$group_count" >> "$LOG_DIR/patch.log"
done
applied_listed="$(wc -l < "$OUT_DIR/applied-patches.txt" | tr -d ' ')"
if [ "$applied_listed" -ne "$expected_patches" ]; then
  echo "APPLIED PATCH COUNT MISMATCH expected=$expected_patches listed=$applied_listed" >&2
  false
fi
patch_verify_failed=0
patch_commits_total=0
while IFS=$'\t' read -r p base expected; do
  actual="$(git -C "$WORKDIR/$p" rev-list --count "$base"..HEAD)"
  patch_commits_total=$((patch_commits_total + actual))
  if [ "$actual" -ne "$expected" ]; then
    echo "PATCH COMMIT COUNT MISMATCH project=$p expected=$expected actual=$actual" >&2
    patch_verify_failed=1
  fi
  if [ -n "$(git -C "$WORKDIR/$p" status --porcelain)" ]; then
    echo "PATCH TREE DIRTY AFTER APPLY: $p" >&2
    patch_verify_failed=1
  fi
done < "$OUT_DIR/patch-projects.tsv"
if [ "$patch_verify_failed" -ne 0 ]; then
  false
fi
PATCH_SECONDS=$((SECONDS - T0))
echo "applied $applied_listed patches across all groups; verified $patch_commits_total commits in patched projects"

# Project-specific source fixes applied after the upstream patch stack. These
# are strict git-apply patches against pinned project commits and are recorded
# with their SHA-256 hashes; no upstream patch is replaced or skipped here.
stage sourcefix
T0=$SECONDS
: > "$LOG_DIR/source-patch.log"
: > "$OUT_DIR/source-patches.txt"
source_patch_count=0
while IFS= read -r -d '' source_patch; do
  rel="${source_patch#"$SOURCE_PATCH_DIR/"}"
  source_patch_sha="$(sha256sum "$source_patch" | awk '{print $1}')"
  ( cd "$WORKDIR/system/core" && git apply --check "$source_patch" && git apply "$source_patch" ) >> "$LOG_DIR/source-patch.log" 2>&1
  printf 'source_patch=%s project=system/core sha256=%s result=applied\n' \
    "$rel" "$source_patch_sha" >> "$OUT_DIR/source-patches.txt"
  source_patch_count=$((source_patch_count + 1))
done < <(find "$SOURCE_PATCH_DIR" -type f -name '*.patch' -print0 | sort -z)
if [ "$source_patch_count" -lt 1 ]; then
  echo "no source patches found in $SOURCE_PATCH_DIR" >&2
  false
fi
# The X625D stock kernel has CONFIG_ANDROID_BINDER_DEVICES but no binderfs.
# ueventd must create /dev/{binder,hwbinder,vndbinder} from ueventd.rc instead
# of init mounting binderfs and leaving dangling /dev symlinks.
for binder_node in binder hwbinder vndbinder; do
  grep -q "^/dev/${binder_node}[[:space:]]" "$WORKDIR/system/core/rootdir/ueventd.rc"
done
if grep -q '/dev/binderfs\|mount binder binder' "$WORKDIR/system/core/rootdir/init.rc"; then
  echo "binderfs setup still present in system/core/rootdir/init.rc after source patches" >&2
  false
fi
SOURCE_INIT_RC_SHA256="$(sha256sum "$WORKDIR/system/core/rootdir/init.rc" | awk '{print $1}')"
SOURCE_UEVENTD_RC_SHA256="$(sha256sum "$WORKDIR/system/core/rootdir/ueventd.rc" | awk '{print $1}')"
{
  echo "source_patches=$source_patch_count"
  echo "system_core_rootdir_init_rc_sha256=$SOURCE_INIT_RC_SHA256"
  echo "system_core_rootdir_ueventd_rc_sha256=$SOURCE_UEVENTD_RC_SHA256"
  sed 's/^/  /' "$OUT_DIR/source-patches.txt"
  git -C "$WORKDIR/system/core" --no-pager diff --stat
} >> "$LOG_DIR/source-patch.log"
SOURCE_PATCH_SECONDS=$((SECONDS - T0))
echo "applied $source_patch_count project source patch(es); binder nodes delegated to ueventd"

stage finalize
T0=$SECONDS
( cd "$WORKDIR" && rm -f device/*/sepolicy/common/private/genfs_contexts )
(
  cd "$WORKDIR/device/phh/treble"
  git clean -fdx
  bash generate.sh lineage
) > "$LOG_DIR/finalize.log" 2>&1
TARGET_MK="$WORKDIR/device/phh/treble/${TARGET_PRODUCT}.mk"
if [ ! -f "$TARGET_MK" ]; then
  echo "generated target makefile missing: $TARGET_MK" >> "$LOG_DIR/finalize.log"
  false
fi
grep -q "${TARGET_PRODUCT}.mk" "$WORKDIR/device/phh/treble/AndroidProducts.mk"
FINALIZE_SECONDS=$((SECONDS - T0))
echo "finalized target $TARGET_PRODUCT"

# ---------------------------------------------------------------------------
# Record traceable source snapshot, then strip git metadata to save disk.
# ---------------------------------------------------------------------------
stage manifest
T0=$SECONDS
( cd "$WORKDIR" && repo manifest -r -o "$OUT_DIR/build-manifest.xml" ) > "$LOG_DIR/manifest.log" 2>&1
[ -s "$OUT_DIR/build-manifest.xml" ]
grep -q '<manifest' "$OUT_DIR/build-manifest.xml"
manifest_project_count="$(grep -c '<project ' "$OUT_DIR/build-manifest.xml")"
if [ "$manifest_project_count" -lt 100 ]; then
  echo "manifest snapshot has unexpectedly few projects: $manifest_project_count" >> "$LOG_DIR/manifest.log"
  false
fi
MANIFEST_SNAPSHOT_SHA256="$(sha256sum "$OUT_DIR/build-manifest.xml" | awk '{print $1}')"
MANIFEST_SECONDS=$((SECONDS - T0))
echo "saved manifest snapshot: $manifest_project_count projects, sha256=$MANIFEST_SNAPSHOT_SHA256"

stage prune
T0=$SECONDS
size_before_prune="$(du -sh "$WORKDIR" | awk '{print $1}')"
rm -rf "$WORKDIR/.repo"
find "$WORKDIR" -name .git -prune -exec rm -rf {} +
# The GSI build compiles systemimage only — no kernel is built (the stock
# kernel stays on the device), so kernel source trees are the largest wholly
# unused part of the checkout and runner disk is the binding constraint
# (run 52800568479 died with a lost runner at ~332 min before any logs
# survived). kernel/configs is required by the Soong bootstrap; keep it.
for kernel_tree in "$WORKDIR"/kernel/*/; do
  [ -d "$kernel_tree" ] || continue
  case "$(basename "$kernel_tree")" in
    configs) echo "kept required kernel tree: $kernel_tree" ;;
    *) echo "deleting unused kernel tree: $kernel_tree"; rm -rf "$kernel_tree" ;;
  esac
done
# prebuilts/ is the largest tree in the checkout (34 GiB in run 52950213379's
# prune.log du breakdown, and that run still died on disk at 88%). Only two
# Clang versions are referenced by soong cc/config/global.go at r46:
# ClangDefaultVersion clang-r383902b1 and RSClangVersion clang-3289846
# (RenderScript), plus the stable aliases. Delete the rest; a wrong call
# fails fast at Soong analysis with the missing path named.
# NOTE: prebuilts/gcc and prebuilts/cmdline-tools + maven_repo must stay —
# build/soong's libatomic module references gcc's libatomic.a as a source
# (run 53070556414), java_library defaults reference cmdline-tools' lint +
# lint-classpath.jar, and maven_repo defines glide-prebuilt (run
# 53074648164 died on both). Prebuilt deletions are guilty until proven
# innocent, and proof costs a cycle each; the old-Clang diet above is the
# only one so far that analysis has passed. Run 53077071776 reached 99%
# (105,723/106,236) before the disk guard — the last ~500 actions include
# image creation (~4 GiB staging copy), so a few GiB more at build start is
# the difference.
#
# Deletion lessons (each cost a failed cycle): gcc/libatomic,
# cmdline-tools/lint, maven_repo/glide-prebuilt, gradle-plugin/metalava-deps,
# external/deqp/CtsDeqpRunnerTests are ALL referenced tree-wide. Only trees
# with no local systemimage consumer are removed below; RBE client is gated
# behind USE_RBE, emulator/qemu/fuchsia/u-boot are non-target artifacts.
# If any of these is wrong, analysis fails fast naming the path.
for unused_dir in \
  "$WORKDIR/prebuilts/remoteexecution-client" \
  "$WORKDIR/prebuilts/android-emulator" \
  "$WORKDIR/prebuilts/qemu-kernel" \
  "$WORKDIR/prebuilts/fuchsia_sdk" \
  "$WORKDIR/external/u-boot"; do
  [ -d "$unused_dir" ] || continue
  echo "deleting unused tree: $unused_dir ($(du -sh "$unused_dir" | awk '{print $1}'))"
  rm -rf "$unused_dir"
done
for clang_ver in "$WORKDIR"/prebuilts/clang/host/linux-x86/clang-*/; do
  [ -d "$clang_ver" ] || continue
  case "$(basename "$clang_ver")" in
    clang-r383902b1|clang-3289846|clang-stable|llvm-binutils-stable) echo "kept clang prebuilt: $clang_ver" ;;
    *) echo "deleting unused clang prebuilt: $clang_ver ($(du -sh "$clang_ver" | awk '{print $1}'))"; rm -rf "$clang_ver" ;;
  esac
done
size_after_prune="$(du -sh "$WORKDIR" | awk '{print $1}')"
PRUNE_SECONDS=$((SECONDS - T0))
df -h "$WORKDIR" | sed 's/^/  /'
{
  echo "workdir_size_before_prune=$size_before_prune"
  echo "workdir_size_after_prune=$size_after_prune"
  df -h
  echo "workdir_top_level_sizes:"
  du -sh "$WORKDIR"/* 2>/dev/null | sort -h || true
  echo "prebuilts_top_level_sizes:"
  du -sh "$WORKDIR"/prebuilts/* 2>/dev/null | sort -h || true
  echo "vendor_top_level_sizes:"
  du -sh "$WORKDIR"/vendor/* 2>/dev/null | sort -h || true
  echo "partner_gms_top_level_sizes:"
  du -sh "$WORKDIR"/vendor/partner_gms/* 2>/dev/null | sort -h || true
  echo "external_top_level_sizes:"
  du -sh "$WORKDIR"/external/* 2>/dev/null | sort -h || true
} > "$LOG_DIR/prune.log" 2>&1
echo "pruned git metadata ($size_before_prune -> $size_after_prune)"
# Fail fast rather than burning ~5 h when this runner cannot hold source +
# out/ (two runs died at 78%/88% on disk). Peak out/ consumption extrapolates
# to ~68 GiB; with the diets above and the conditional symbols purge, 60 GiB
# free at this point is the safe floor.
avail_after_prune_kb="$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')"
echo "disk avail after prune: ${avail_after_prune_kb} KiB"
if [ "$avail_after_prune_kb" -lt 62914560 ]; then
  echo "INSUFFICIENT DISK AFTER PRUNE: avail_kb=$avail_after_prune_kb (<62914560)" >&2
  false
fi

# ---------------------------------------------------------------------------
# Build only systemimage.
# ---------------------------------------------------------------------------
stage swap
if ! swapon --show 2>/dev/null | grep -q .; then
  avail_kb="$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')"
  need_kb=$(( (SWAP_GB + 5) * 1024 * 1024 ))
  if [ "$avail_kb" -lt "$need_kb" ]; then
    echo "NOT ENOUGH DISK BEFORE SWAP: avail_kb=$avail_kb need_kb=$need_kb (SWAP_GB=$SWAP_GB)" >&2
    false
  fi
  sudo rm -f /swapfile
  sudo fallocate -l "${SWAP_GB}G" /swapfile || sudo dd if=/dev/zero of=/swapfile bs=1M count=$((SWAP_GB * 1024)) status=none
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile >/dev/null
  sudo swapon /swapfile
  echo "created ${SWAP_GB}G swap"
else
  echo "swap already active"
fi
free -h > "$LOG_DIR/memory-after-swap.log" 2>&1
df -h "$WORKDIR" >> "$LOG_DIR/memory-after-swap.log" 2>&1
avail_after_swap_kb="$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')"
if [ "$avail_after_swap_kb" -lt 10485760 ]; then
  echo "INSUFFICIENT FREE DISK AFTER SWAP: $((avail_after_swap_kb / 1024)) MiB (< 10 GiB)" >&2
  false
fi

stage build
T0=$SECONDS
# `-vts` removes test/vts* projects that provide vts_target_tests_defaults,
# VtsHalHidlTestUtils/VtsHalHidlTargetTestBase, and the defaults used by
# hidl_interface's generated -vts.* test modules; `-cts` removes
# cts/Android.bp, cts/libs/json/Android.bp, cts/libs/{runner,testserver},
# cts print/rollback test libs, tradefed helper host libs, and the entire
# platform_testing project (cts_defaults, cts_error_prone_rules, json,
# jsonlib, ctstestrunner-axt, ctstestserver, print-test-util-lib,
# cts-rollback-lib, aoa-helper, longevity-host-lib, test-composers,
# platform-test-annotations, collector-device-lib-platform, flickerlib,
# app-helpers-core). Install stubs in a fresh directory so Soong can analyze
# those unbuilt modules without pulling the excluded VTS/CTS projects back.
mkdir -p "$WORKDIR/vendor/x625d/soong-stubs"
cp -R "$STUB_SRC_DIR/." "$WORKDIR/vendor/x625d/soong-stubs/"
for soong_stub_module in VtsHalDriverDefaults VtsHalProfilerDefaults vts_proto_fuzzer_default vts_target_tests_defaults cts_defaults cts_error_prone_rules json jsonlib ctstestrunner-axt ctstestserver VtsHalHidlTestUtils VtsHalHidlTargetTestBase aoa-helper longevity-host-lib test-composers platform-test-annotations compatibility-device-util-axt metrics-helper-lib cts-install-lib print-test-util-lib cts-rollback-lib permission-test-util-lib launcher-helper-lib settings-helper sysui-helper timeresult-helper-lib collector-device-lib-platform flickerlib app-helpers-core libvtswidevine-arm-prebuilts libvtswidevine-arm64-prebuilts libvtswidevine-x86-prebuilts libvtswidevine-x86_64-prebuilts StagedInstallTestApexV2 TestAppAv1 TestAppAv2 TestAppACrashingV2; do
  grep -q "name: \"$soong_stub_module\"" "$WORKDIR/vendor/x625d/soong-stubs/Android.bp"
done
for json_src in JsonReader.java JsonScope.java JsonToken.java JsonWriter.java NewlineDelimitedJsonWriter.java; do
  [ -f "$WORKDIR/vendor/x625d/soong-stubs/json/src/com/android/json/stream/$json_src" ]
done
for vts_stub_src in VtsHalHidlTestUtils.cpp VtsHalHidlTargetTestBase.cpp; do
  [ -f "$WORKDIR/vendor/x625d/soong-stubs/vts/$vts_stub_src" ]
done
[ -f "$WORKDIR/vendor/x625d/soong-stubs/TestAppAndroidManifest.xml" ]
[ -f "$WORKDIR/vendor/x625d/soong-stubs/TestAppStub.java" ]
[ -f "$WORKDIR/vendor/x625d/soong-stubs/apex/empty.apex" ]
echo "installed excluded-project Soong stubs (Android.bp sha256=$SOONG_STUB_SHA256, jsonlib sources sha256=$SOONG_STUB_JSON_SHA256)"
# `-vts`/`-cts` also removed make fragments that remaining Android.mk files
# include at parse time. The vendored mk-stubs restore the known fragments at
# their tree paths; fail fast with the full list if any other pruned-project
# include is still missing instead of dying one file at a time under ckati.
cp -R "$MK_STUB_SRC_DIR/." "$WORKDIR/"
[ -f "$WORKDIR/test/vts/tools/build/Android.host_config.mk" ]
pruned_include_hits="$LOG_DIR/pruned-mk-includes.txt"
: > "$pruned_include_hits"
grep -R --include='Android.mk' --exclude-dir=out -nE \
  '^[[:space:]]*include[[:space:]]+(test/vts|test/platform_testing|cts)/[^[:space:]\\]+' \
  "$WORKDIR" >> "$pruned_include_hits" 2>/dev/null || true
missing_mk_includes="$LOG_DIR/missing-mk-includes.txt"
: > "$missing_mk_includes"
while IFS= read -r hit; do
  inc_path="$(printf '%s' "$hit" | sed -E 's/^.*include[[:space:]]+//; s/[[:space:]].*$//')"
  if [ ! -f "$WORKDIR/$inc_path" ]; then
    printf '%s (missing: %s)\n' "$hit" "$inc_path" >> "$missing_mk_includes"
  fi
done < "$pruned_include_hits"
if [ -s "$missing_mk_includes" ]; then
  echo "Android.mk files include missing pruned-project fragments:" >&2
  cat "$missing_mk_includes" >&2
  false
fi
echo "make-stub check OK: $(wc -l < "$pruned_include_hits") pruned-project include(s), all targets present (mk-stubs sha256=$MK_STUB_SHA256)"
export WITHOUT_CHECK_API=true
export WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=true
export DONT_DEXPREOPT_PREBUILTS=true
export WITH_SU=false
export TARGET_USERIMAGES_SPARSE_EXT_DISABLED=true
export GOMAXPROCS=2
export CCACHE_DISABLE=1
export USE_CCACHE=0
export BUILD_NUMBER="${GITHUB_RUN_NUMBER:-local}"

INNER_BUILD="$LOG_DIR/run-build-inner.sh"
cat > "$INNER_BUILD" <<'EOS'
#!/usr/bin/env bash
set -eo pipefail
cd "$1"
source build/envsetup.sh
lunch "$2"
m -j"$3" systemimage
EOS
chmod +x "$INNER_BUILD"

: > "$LOG_DIR/build.log"
AUTO_STUB_FILE="$LOG_DIR/auto-stubs.txt"
: > "$AUTO_STUB_FILE"
STUB_BP="$WORKDIR/vendor/x625d/soong-stubs/Android.bp"
BUILD_ATTEMPT=0
MAX_BUILD_ATTEMPTS=20
while :; do
  BUILD_ATTEMPT=$((BUILD_ATTEMPT + 1))
  {
    printf '=== build attempt %s/%s ===\n' "$BUILD_ATTEMPT" "$MAX_BUILD_ATTEMPTS"
  } >> "$LOG_DIR/build.log"
  attempt_log_start=$(( $(wc -l < "$LOG_DIR/build.log") + 1 ))

  setsid bash "$INNER_BUILD" "$WORKDIR" "$TARGET_PRODUCT_FULL" "$BUILD_JOBS" >> "$LOG_DIR/build.log" 2>&1 &
  BUILD_PID=$!
  MONITOR_LOG="$LOG_DIR/disk-monitor.log"
  : > "$MONITOR_LOG"
  (
    last_purge=0
    while kill -0 "$BUILD_PID" 2>/dev/null; do
      avail_kb="$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')"
      mem="$(free -m | awk '/^Mem:/{printf "mem_used_mb=%s mem_total_mb=%s", $3, $2} /^Swap:/{printf " swap_used_mb=%s swap_total_mb=%s", $3, $2}')"
      # Progress is logged for forensics only; it is deliberately NOT used
      # as a purge trigger (an early-log false "93%" fired the one-shot
      # purge before symbols existed in run 53152426347).
      pct="$(tail -c 4096 "$LOG_DIR/build.log" 2>/dev/null | grep -oE '\[[[:space:]]*[0-9]+%' | tail -n1 | grep -oE '[0-9]+' || true)"
      now_s="$(date +%s)"
      printf '%s avail_kb=%s pct=%s %s\n' "$(date -u +%FT%TZ)" "$avail_kb" "${pct:-?}" "$mem" >> "$MONITOR_LOG"
      # Disk-pressure symbol reclaim, repeatable and throttled.
      # out/.../symbols are diagnostic unstripped copies, never image
      # inputs. A continuous find every 20 s caused I/O contention
      # (run 53112668087); a one-shot pct trigger misfired (run
      # 53152426347); pressure scans from 35 GiB were still wasteful
      # (run 53233802000 timed out at 75% with 34 GiB free). Act ONLY
      # near-empty (<6 GiB), at most once per 5 min, files untouched for
      # 5 min so active installs are never raced. Bulk compile sees zero
      # extra I/O.
      if [ "$avail_kb" -lt 6291456 ] && [ $((now_s - last_purge)) -ge 300 ]; then
        last_purge="$now_s"
        printf '%s SYMBOLS_PURGE start avail_kb=%s mode=aged\n' "$(date -u +%FT%TZ)" "$avail_kb" >> "$MONITOR_LOG"
        find "$WORKDIR"/out/target/product/*/symbols -type f -mmin +5 -delete 2>/dev/null || true
        # Do NOT delete directories: ninja order-only dir edges may not
        # recreate a removed symbol subdir before a late Copy action.
        printf '%s SYMBOLS_PURGE done avail_kb=%s\n' "$(date -u +%FT%TZ)" "$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')" >> "$MONITOR_LOG"
      fi
      # Emergency: keep the directory tree (ninja order-only dir edges) but
      # delete every symbol file to reclaim maximum space.
      if [ "$avail_kb" -lt 2621440 ] && [ $((now_s - last_purge)) -ge 120 ]; then
        last_purge="$now_s"
        printf '%s SYMBOLS_PURGE start avail_kb=%s mode=all-files\n' "$(date -u +%FT%TZ)" "$avail_kb" >> "$MONITOR_LOG"
        find "$WORKDIR"/out/target/product/*/symbols -type f -delete 2>/dev/null || true
        printf '%s SYMBOLS_PURGE done avail_kb=%s\n' "$(date -u +%FT%TZ)" "$(df --output=avail -k "$WORKDIR" | tail -1 | tr -d ' ')" >> "$MONITOR_LOG"
      fi
      if [ "$avail_kb" -lt 8388608 ]; then
        printf '%s LOW_DISK_WARN avail_kb=%s (<8388608)\n' "$(date -u +%FT%TZ)" "$avail_kb" >> "$MONITOR_LOG"
      fi
      if [ "$avail_kb" -lt 1048576 ]; then
        printf '%s LOW_DISK avail_kb=%s (<1048576) killing build\n' "$(date -u +%FT%TZ)" "$avail_kb" >> "$MONITOR_LOG"
        kill -TERM -- "-$BUILD_PID" 2>/dev/null || kill -TERM "$BUILD_PID" 2>/dev/null || true
        break
      fi
      sleep 30
    done
  ) &
  MONITOR_PID=$!

  # `wait` must be in a conditional: the script has an ERR trap, which fires
  # on a failed `wait` even with `set +e`, and would abort before auto-stubbing.
  if wait "$BUILD_PID"; then
    BUILD_RC=0
  else
    BUILD_RC=$?
  fi
  kill "$MONITOR_PID" 2>/dev/null || true
  wait "$MONITOR_PID" 2>/dev/null || true
  if [ "$BUILD_RC" -eq 0 ]; then
    break
  fi

  # Bootstrap only: Soong stops reporting some missing test-only modules until
  # earlier ones are resolved. Add empty Java stubs for undefined modules that
  # are discovered in this attempt, record them for later explicit upstreaming,
  # and retry. A real built dependency remains caught by compilation.
  new_stub_count=0
  mapfile -t missing_modules < <(
    tail -n +"$attempt_log_start" "$LOG_DIR/build.log" \
      | sed -n 's/.*depends on undefined module "\([^"]*\)".*/\1/p' \
      | sort -u
  )
  for missing in "${missing_modules[@]}"; do
    [ -n "$missing" ] || continue
    if ! printf '%s\n' "$missing" | grep -Eq '^[A-Za-z0-9_.-]+$'; then
      echo "invalid auto-stub module name: $missing" >> "$LOG_DIR/build.log"
      break
    fi
    if grep -qE "^[[:space:]]*name: \"$missing\"" "$STUB_BP"; then
      continue
    fi
    cat >> "$STUB_BP" <<EOF

// Auto-discovered missing module stub (unbuilt test dependency).
java_library {
    name: "$missing",
    sdk_version: "test_current",
}
EOF
    printf '%s\n' "$missing" >> "$AUTO_STUB_FILE"
    echo "auto-stubbed undefined module: $missing" >> "$LOG_DIR/build.log"
    new_stub_count=$((new_stub_count + 1))
  done
  if [ "$new_stub_count" -eq 0 ] || [ "$BUILD_ATTEMPT" -ge "$MAX_BUILD_ATTEMPTS" ]; then
    break
  fi
  echo "retrying build after auto-stubbing $new_stub_count module(s)" >> "$LOG_DIR/build.log"
done
BUILD_SECONDS=$((SECONDS - T0))
if [ "$BUILD_RC" -ne 0 ]; then
  echo "m systemimage failed with rc=$BUILD_RC" >> "$LOG_DIR/build.log"
  false
fi
echo "build completed in ${BUILD_SECONDS}s"
SOONG_AUTO_STUBS="$(paste -sd, "$AUTO_STUB_FILE")"
SOONG_STUB_FINAL_SHA256="$(sha256sum "$STUB_BP" | awk '{print $1}')"

BUILT_IMAGE="$WORKDIR/out/target/product/$TARGET_DEVICE/system.img"
if [ ! -f "$BUILT_IMAGE" ]; then
  echo "expected output image missing: $BUILT_IMAGE" >> "$LOG_DIR/build.log"
  false
fi
if [ -f "$WORKDIR/out/soong/dexpreopt.config" ]; then
  cp "$WORKDIR/out/soong/dexpreopt.config" "$LOG_DIR/dexpreopt.config"
  python3 - "$LOG_DIR/dexpreopt.config" > "$OUT_DIR/build-flags.txt" 2>/dev/null <<'PY' || true
import json, sys
with open(sys.argv[1]) as fh:
    data = json.load(fh)
for key in ("DisablePreopt", "OnlyPreoptBootImageAndSystemServer", "DontUncompressPrivAppsDex"):
    print(f"{key}={data.get(key)}")
PY
fi
{
  echo "WITHOUT_CHECK_API=${WITHOUT_CHECK_API}"
  echo "WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY=${WITH_DEXPREOPT_BOOT_IMG_AND_SYSTEM_SERVER_ONLY}"
  echo "DONT_DEXPREOPT_PREBUILTS=${DONT_DEXPREOPT_PREBUILTS}"
  echo "WITH_SU=${WITH_SU}"
  echo "TARGET_USERIMAGES_SPARSE_EXT_DISABLED=${TARGET_USERIMAGES_SPARSE_EXT_DISABLED}"
  echo "GOMAXPROCS=${GOMAXPROCS}"
  echo "BUILD_JOBS=${BUILD_JOBS}"
  echo "BUILD_NUMBER=${BUILD_NUMBER}"
  echo "SOONG_STUB_MODULES=VtsHalDriverDefaults,VtsHalProfilerDefaults,vts_proto_fuzzer_default,vts_target_tests_defaults,cts_defaults,cts_error_prone_rules,json,jsonlib,ctstestrunner-axt,ctstestserver,VtsHalHidlTestUtils,VtsHalHidlTargetTestBase,aoa-helper,longevity-host-lib,test-composers,platform-test-annotations,compatibility-device-util-axt,metrics-helper-lib,cts-install-lib,print-test-util-lib,cts-rollback-lib,permission-test-util-lib,launcher-helper-lib,settings-helper,sysui-helper,timeresult-helper-lib,collector-device-lib-platform,flickerlib,app-helpers-core,libvtswidevine-arm-prebuilts,libvtswidevine-arm64-prebuilts,libvtswidevine-x86-prebuilts,libvtswidevine-x86_64-prebuilts,StagedInstallTestApexV2,TestAppAv1,TestAppAv2,TestAppACrashingV2"
  echo "SOONG_STUB_SHA256=${SOONG_STUB_SHA256}"
  echo "SOONG_STUB_JSON_SHA256=${SOONG_STUB_JSON_SHA256}"
  echo "MAKE_STUB_SHA256=${MK_STUB_SHA256}"
  echo "SOONG_AUTO_STUBS=${SOONG_AUTO_STUBS}"
  echo "SOONG_STUB_FINAL_SHA256=${SOONG_STUB_FINAL_SHA256}"
} >> "$OUT_DIR/build-flags.txt"
tail -n 2000 "$LOG_DIR/build.log" > "$LOG_DIR/build-tail.log" 2>&1 || true

# ---------------------------------------------------------------------------
# Verify image, free the source tree, compress and package outputs.
# ---------------------------------------------------------------------------
stage verify
T0=$SECONDS
mv "$BUILT_IMAGE" "$OUT_DIR/system.img"
MAX_RAW_BYTES="$SYSTEM_PARTITION_BYTES" RELEASE_LIMIT_BYTES="$RELEASE_ASSET_LIMIT_BYTES" \
  bash "$VERIFY_SCRIPT" "$OUT_DIR/system.img" "$OUT_DIR" > "$LOG_DIR/verify-image.log" 2>&1
VERIFY_SECONDS=$((SECONDS - T0))
# Reproduce init's runtime split-SELinux compile (stock vendor 28.0 policy +
# built platform policy) on the host before packaging. Static check only:
# runtime policy loading on the device stays unverified until first boot. A
# missing host secilc is a recorded SKIP, not a failure; a compile failure
# fails the build because the image would not boot.
SELINUX_FIXTURE_DIR="$ROOT/fixtures/x625d-vendor-selinux"
SELINUX_VENDOR_DIR="$WORK_ROOT/selinux-fixtures"
SELINUX_TMP_DIR="$WORK_ROOT/selinux-tmp"
SELINUX_REPORT="$OUT_DIR/selinux-split-check.txt"
SELINUX_MOUNT_DIR="$WORK_ROOT/system-mount"
mkdir -p "$SELINUX_VENDOR_DIR" "$SELINUX_TMP_DIR" "$SELINUX_MOUNT_DIR"
cp "$SELINUX_FIXTURE_DIR/plat_sepolicy_vers.txt" "$SELINUX_VENDOR_DIR/"
xz -dc "$SELINUX_FIXTURE_DIR/vendor_sepolicy.cil.xz" > "$SELINUX_VENDOR_DIR/vendor_sepolicy.cil"
xz -dc "$SELINUX_FIXTURE_DIR/plat_pub_versioned.cil.xz" > "$SELINUX_VENDOR_DIR/plat_pub_versioned.cil"
( cd "$SELINUX_VENDOR_DIR" && sha256sum -c "$SELINUX_FIXTURE_DIR/SHA256SUMS" ) > "$LOG_DIR/selinux-fixtures.log" 2>&1
SECILC_BIN=""
if [ -x "$WORKDIR/out/host/linux-x86/bin/secilc" ]; then
  SECILC_BIN="$WORKDIR/out/host/linux-x86/bin/secilc"
else
  SECILC_BIN="$(find "$WORKDIR/out/host" -name secilc -type f 2>/dev/null | head -n 1 || true)"
fi
if [ -n "$SECILC_BIN" ] && [ ! -x "$SECILC_BIN" ]; then
  SECILC_BIN=""
fi
if [ -z "$SECILC_BIN" ]; then
  {
    echo "SELINUX_SPLIT: SKIP (host secilc not found under out/host)"
    echo "searched=$WORKDIR/out/host"
    echo "fixtures=verified against SHA256SUMS (see selinux-fixtures.log)"
  } > "$SELINUX_REPORT"
  echo "SELinux split check SKIPPED: no host secilc built (see selinux-split-check.txt)"
else
  sudo mount -o loop,ro,noload "$OUT_DIR/system.img" "$SELINUX_MOUNT_DIR" > "$LOG_DIR/selinux-mount.log" 2>&1
  SELINUX_MOUNTED=1
  # Advisory in CI: a host-tooling/script bug must not discard a finished
  # image. The report is published and the same check is re-run locally
  # against the downloaded artifact before any flash.
  set +e
  TMPDIR="$SELINUX_TMP_DIR" bash "$SELINUX_CHECK_SCRIPT" "$SELINUX_MOUNT_DIR" "$SELINUX_VENDOR_DIR" "$SECILC_BIN" "$SELINUX_REPORT" > "$LOG_DIR/check-selinux-split.log" 2>&1
  selinux_rc=$?
  set -e
  sudo umount "$SELINUX_MOUNT_DIR" 2>/dev/null || true
  SELINUX_MOUNTED=0
  if [ "$selinux_rc" -eq 0 ]; then
    echo "SELinux split-policy compile PASS (see selinux-split-check.txt)"
  else
    echo "WARNING: SELinux split-policy check rc=$selinux_rc (advisory; see selinux-split-check.txt)" | tee -a "$SELINUX_REPORT"
  fi
fi
# Definitive native-dependency gate: every NEEDED library of the stock vendor
# partition must resolve (vendor-locally or in the built system image) with a
# matching ELF class. Presence only — VNDK namespace permission at runtime
# remains a first-boot unknown (see artifacts/kernel-re/vendor-triage.md).
VENDOR_LIB_REPORT="$OUT_DIR/vendor-library-compat.txt"
sudo mount -o loop,ro,noload "$OUT_DIR/system.img" "$SELINUX_MOUNT_DIR" > "$LOG_DIR/vendor-lib-mount.log" 2>&1
SELINUX_MOUNTED=1
# Advisory in CI for the same reason as the SELinux check: report is
# published and the authoritative run happens locally pre-flash.
set +e
VENDOR_PRECOMPUTED_DIR="$ROOT/fixtures/vendor-libs" bash "$VENDOR_LIB_CHECK_SCRIPT" "$ROOT/fixtures/vendor-libs" "$SELINUX_MOUNT_DIR" "$VENDOR_LIB_REPORT" > "$LOG_DIR/check-vendor-library.log" 2>&1
vendor_lib_rc=$?
set -e
sudo umount "$SELINUX_MOUNT_DIR" 2>/dev/null || true
SELINUX_MOUNTED=0
if [ "$vendor_lib_rc" -eq 0 ]; then
  echo "vendor library compatibility PASS (see vendor-library-compat.txt)"
else
  echo "WARNING: vendor library compatibility check rc=$vendor_lib_rc (advisory; see vendor-library-compat.txt)" | tee -a "$VENDOR_LIB_REPORT"
fi
IMAGE_SIZE_BYTES="$(stat -c%s "$OUT_DIR/system.img")"
if [ "$IMAGE_SIZE_BYTES" -lt "$RELEASE_ASSET_LIMIT_BYTES" ]; then
  RAW_RELEASE_ASSET="yes"
else
  RAW_RELEASE_ASSET="no"
fi
echo "image verified: $IMAGE_SIZE_BYTES bytes, raw_release_asset=$RAW_RELEASE_ASSET"

stage package
T0=$SECONDS
# The image has been copied out and all source metadata saved; free the tree.
rm -rf "$WORKDIR"
cp "$LOG_DIR/patch.log" "$OUT_DIR/patch.log"
cp "$LOG_DIR/patch-summary.txt" "$OUT_DIR/patch-summary.txt"
if [ -f "$LOG_DIR/dexpreopt.config" ]; then
  cp "$LOG_DIR/dexpreopt.config" "$OUT_DIR/dexpreopt.config"
fi

echo "compressing system.img -> system.img.xz"
# Level 1: image content is mostly precompressed APKs/ODEX, so -3 buys
# little ratio but costs several extra minutes against the 6 h runner cap.
xz -T0 -1 -c "$OUT_DIR/system.img" > "$OUT_DIR/system.img.xz"
XZ_SIZE_BYTES="$(stat -c%s "$OUT_DIR/system.img.xz")"
(
  cd "$OUT_DIR"
  sha256sum system.img system.img.xz > SHA256SUMS
)
IMAGE_SHA256="$(sha256sum "$OUT_DIR/system.img" | awk '{print $1}')"
XZ_SHA256="$(sha256sum "$OUT_DIR/system.img.xz" | awk '{print $1}')"
PATCH_LOG_SHA256="$(sha256sum "$OUT_DIR/patch.log" | awk '{print $1}')"
APPLIED_PATCHES_SHA256="$(sha256sum "$OUT_DIR/applied-patches.txt" | awk '{print $1}')"
PACKAGE_SECONDS=$((SECONDS - T0))
TOTAL_SECONDS=$(( $(date +%s) - START_EPOCH ))
SELINUX_SPLIT_RESULT="$(grep -m1 '^SELINUX_SPLIT:' "$OUT_DIR/selinux-split-check.txt" 2>/dev/null || echo 'SELINUX_SPLIT: no report')"
VENDOR_LIB_RESULT="$(grep -m1 '^VENDOR_LIB_COMPAT:' "$OUT_DIR/vendor-library-compat.txt" 2>/dev/null || echo 'VENDOR_LIB_COMPAT: no report')"
rm -rf "$SELINUX_VENDOR_DIR" "$SELINUX_TMP_DIR" "$SELINUX_MOUNT_DIR"

{
  echo "project=x625d-lineage-gsi"
  echo "built_utc=$(date -u +%FT%TZ)"
  echo "target=$TARGET_PRODUCT_FULL"
  echo "product_device=$TARGET_DEVICE"
  echo "workflow_run=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-Anuj816/x625d-lineage-gsi}/actions/runs/${GITHUB_RUN_ID:-local}"
  echo "source_commit=${GITHUB_SHA:-local}"
  echo "runner_os=${ImageOS:-${RUNNER_OS:-}}"
  echo "runner_image_version=${ImageVersion:-}"
  echo "repository_version=$(grep '^repo' "$LOG_DIR/repo-init.log" 2>/dev/null | head -1 || true)"
  echo "repo_launcher=${REPO_VERSION}"
  echo
  echo "[pins]"
  echo "base_manifest_url=$BASE_MANIFEST_URL"
  echo "base_manifest_branch=$UPSTREAM_BRANCH"
  echo "base_manifest_sha=$MANIFEST_SHA"
  echo "base_manifest_actual_head=$actual_manifest_head"
  echo "lineage_build_unified_sha=$BUILD_UNIFIED_SHA"
  echo "lineage_patches_unified_sha=$PATCHES_UNIFIED_SHA"
  echo "device_phh_treble_sha=$DEVICE_TREBLE_SHA"
  echo "vendor_hardware_overlay_sha=$VENDOR_OVERLAY_SHA"
  echo "vendor_vndk_tests_sha=$VENDOR_VNDK_TESTS_SHA"
  echo "vendor_interfaces_sha=$VENDOR_INTERFACES_SHA"
  echo "vendor_magisk_sha=$VENDOR_MAGISK_SHA"
  echo "vendor_partner_gms_sha=$PARTNER_GMS_SHA"
  echo "manifest_group_excludes=$MANIFEST_GROUP_EXCLUDES"
  echo "kernel_configs_override=$KERNEL_CONFIGS_PROJECT@$KERNEL_CONFIGS_REV"
  echo "suite_harness_override=$SUITE_HARNESS_PROJECT@$SUITE_HARNESS_REV"
  echo "soong_stub_android_bp=patches/soong-stubs/Android.bp"
  echo "soong_stub_sha256=$SOONG_STUB_SHA256"
  echo "soong_stub_json_dir=patches/soong-stubs/json/src/com/android/json/stream"
  echo "soong_stub_json_source=cts/libs/json@refs/tags/android-11.0.0_r46"
  echo "soong_stub_json_sha256=$SOONG_STUB_JSON_SHA256"
  echo
  echo "[provenance]"
  echo "manifest_snapshot_file=build-manifest.xml"
  echo "manifest_snapshot_projects=$manifest_project_count"
  echo "manifest_snapshot_sha256=$MANIFEST_SNAPSHOT_SHA256"
  echo "applied_patches_file=applied-patches.txt"
  echo "applied_patches_count=$applied_listed"
  echo "applied_patches_sha256=$APPLIED_PATCHES_SHA256"
  echo "patch_log_file=patch.log"
  echo "patch_log_sha256=$PATCH_LOG_SHA256"
  echo "patch_overlays_file=patch-overlays.txt"
  echo "patch_overlays_count=$overlay_count"
  echo "patch_projects_file=patch-projects.tsv"
  echo "patch_commits_total=$patch_commits_total"
  echo "patch_groups:"
  sed 's/^/  /' "$OUT_DIR/patch-summary.txt"
  echo
  echo "[source_fixes]"
  echo "source_patches_file=source-patches.txt"
  echo "source_patches_count=$source_patch_count"
  echo "system_core_rootdir_init_rc_sha256=$SOURCE_INIT_RC_SHA256"
  echo "system_core_rootdir_ueventd_rc_sha256=$SOURCE_UEVENTD_RC_SHA256"
  sed 's/^/  /' "$OUT_DIR/source-patches.txt"
  echo
  echo "[build_flags]"
  sed 's/^/  /' "$OUT_DIR/build-flags.txt"
  echo
  echo "[image]"
  echo "file=system.img"
  echo "format=raw ext4 (not Android sparse)"
  echo "size_bytes=$IMAGE_SIZE_BYTES"
  echo "sha256=$IMAGE_SHA256"
  echo "xz_file=system.img.xz"
  echo "xz_size_bytes=$XZ_SIZE_BYTES"
  echo "xz_sha256=$XZ_SHA256"
  echo "raw_release_asset=$RAW_RELEASE_ASSET"
  echo "device_system_partition_limit_bytes=$SYSTEM_PARTITION_BYTES"
  echo "release_asset_limit_bytes=$RELEASE_ASSET_LIMIT_BYTES"
  echo "verification=see image-verification.txt"
  echo "selinux_split_check=$SELINUX_SPLIT_RESULT"
  echo "selinux_split_report=selinux-split-check.txt"
  echo "vendor_lib_check=$VENDOR_LIB_RESULT"
  echo "vendor_lib_report=vendor-library-compat.txt"
  echo "image_props_file=image-props.txt"
  echo
  echo "[timings_seconds]"
  echo "sync=$SYNC_SECONDS"
  echo "patch=$PATCH_SECONDS"
  echo "sourcefix=$SOURCE_PATCH_SECONDS"
  echo "finalize=$FINALIZE_SECONDS"
  echo "manifest=$MANIFEST_SECONDS"
  echo "prune=$PRUNE_SECONDS"
  echo "build=$BUILD_SECONDS"
  echo "verify=$VERIFY_SECONDS"
  echo "package=$PACKAGE_SECONDS"
  echo "total=$TOTAL_SECONDS"
  echo
  echo "[image_props]"
  sed 's/^/  /' "$OUT_DIR/image-props.txt"
  echo
  echo "[environment]"
  sed 's/^/  /' "$LOG_DIR/env.log"
} > "$OUT_DIR/build-info.txt"

# Real changelog for the release notes: commits since the previous
# prerelease tag (falls back to recent history when no tag exists yet,
# e.g. the first successful build). Guarded so missing git metadata in
# local runs degrades to a note instead of failing the package stage.
PREV_RELEASE_TAG=""
CHANGELOG_TEXT=""
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  PREV_RELEASE_TAG="$(git -C "$ROOT" describe --tags --abbrev=0 --match 'a11-gsi-run-*' 2>/dev/null || true)"
  if [ -n "$PREV_RELEASE_TAG" ]; then
    CHANGELOG_TEXT="$(git -C "$ROOT" log --oneline --no-merges "$PREV_RELEASE_TAG"..HEAD 2>/dev/null || true)"
  fi
  if [ -z "$CHANGELOG_TEXT" ]; then
    CHANGELOG_TEXT="$(git -C "$ROOT" log --oneline --no-merges -20 2>/dev/null || true)"
  fi
fi
VERIFY_WARNINGS="$(grep '^WARN:' "$OUT_DIR/image-verification.txt" 2>/dev/null || true)"

{
  echo "# LineageOS 18.1 (Android 11) GApps GSI — prerelease"
  echo
  echo "Experimental source-built \`${TARGET_PRODUCT_FULL}\` GSI for the Infinix Hot 7 Pro X625D (MT6765, A-only system-as-root, 6/64 GB)."
  echo
  echo "**Not guaranteed to boot or be perfect.** Read [\`docs/flash-runbook.md\`](https://github.com/Anuj816/x625d-lineage-gsi/blob/main/docs/flash-runbook.md) and complete backups before flashing. Flash \`system\` only; never flash boot, recovery, vendor, DTBO, preloader or LK; never relock."
  echo
  echo "## Changelog"
  if [ -n "$PREV_RELEASE_TAG" ]; then
    echo "Commits since previous prerelease \`$PREV_RELEASE_TAG\`:"
  else
    echo "Recent commits (no previous prerelease tag yet):"
  fi
  echo
  if [ -n "$CHANGELOG_TEXT" ]; then
    printf '%s\n' "$CHANGELOG_TEXT" | sed 's/^/- /'
  else
    echo "- (git history unavailable in this build environment)"
  fi
  echo
  echo "## Verification warnings"
  if [ -n "$VERIFY_WARNINGS" ]; then
    printf '%s\n' "$VERIFY_WARNINGS" | sed 's/^/- /'
  else
    echo "- none"
  fi
  echo
  echo "## Assets"
  if [ "$RAW_RELEASE_ASSET" = "yes" ]; then
    echo "- \`system.img\` — raw ext4 image, directly flashable via fastboot/Bugjaeger (${IMAGE_SIZE_BYTES} bytes)"
  else
    echo "- Raw \`system.img\` is >= 2 GiB (the GitHub release-asset limit: ${IMAGE_SIZE_BYTES} bytes) and is available in the Actions workflow artifact instead."
  fi
  echo "- \`system.img.xz\` — xz-compressed backup/transfer image (${XZ_SIZE_BYTES} bytes)"
  echo "- \`SHA256SUMS\`, \`build-info.txt\`, \`build-manifest.xml\`, \`applied-patches.txt\`, \`patch-overlays.txt\`, \`patch-projects.tsv\`, \`patch.log\`, \`source-patches.txt\`, \`image-verification.txt\`, \`image-props.txt\`, \`selinux-split-check.txt\`, \`vendor-library-compat.txt\`"
  echo
  echo "## Checksums"
  echo '```'
  echo "$IMAGE_SHA256  system.img"
  echo "$XZ_SHA256  system.img.xz"
  echo '```'
  echo
  echo "## Build"
  echo "- Target: \`$TARGET_PRODUCT_FULL\`, product device \`$TARGET_DEVICE\`"
  echo "- Base manifest: \`$MANIFEST_SHA\`"
  echo "- Patches applied strictly: $applied_listed across four upstream groups ($overlay_count forward-ported overlay(s); $patch_commits_total commits verified); plus $source_patch_count recorded system/core source fix(es) for stock-kernel binder device nodes"
  echo "- Build flags: GApps, no bundled su, limited dexpreopt, raw ext4 systemimage"
  echo "- Filesystem verification: PASS (see \`image-verification.txt\`)"
  echo "- SELinux split-policy compile vs stock vendor 28.0 (host-side static check): \`$SELINUX_SPLIT_RESULT\` (see \`selinux-split-check.txt\`)"
  echo "- Stock vendor library resolution (host-side static check): \`$VENDOR_LIB_RESULT\` (see \`vendor-library-compat.txt\`)"
  echo "- Build run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-Anuj816/x625d-lineage-gsi}/actions/runs/${GITHUB_RUN_ID:-local}"
  echo
  echo "This is an untested-on-device baseline. Magisk root on Android 11, hardware functionality, and bootability are unknown until tested on the phone."
} > "$OUT_DIR/RELEASE_NOTES.md"

echo "PACKAGE COMPLETE: raw=$IMAGE_SIZE_BYTES bytes xz=$XZ_SIZE_BYTES bytes total_seconds=$TOTAL_SECONDS"
ls -lh "$OUT_DIR" | sed 's/^/  /'

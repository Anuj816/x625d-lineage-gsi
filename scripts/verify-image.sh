#!/usr/bin/env bash
# Verify that a built system.img is a raw ext4 Android 11 LineageOS 18.1 GApps
# GSI without bundled su. Usage: verify-image.sh <system.img> <report-dir>
set -Eeuo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <system.img> <report-dir>" >&2
  exit 2
fi

IMG="$1"
REPORT_DIR="$2"
MAX_RAW_BYTES="${MAX_RAW_BYTES:-3985432576}"
RELEASE_LIMIT_BYTES="${RELEASE_LIMIT_BYTES:-2147483648}"

mkdir -p "$REPORT_DIR"
REPORT_FILE="$REPORT_DIR/image-verification.txt"
PROPS_FILE="$REPORT_DIR/image-props.txt"
ALL_PROPS_FILE="$REPORT_DIR/all-props.txt"
MOUNT_DIR=""
FAILED=0

cleanup() {
  if [ -n "$MOUNT_DIR" ] && mountpoint -q "$MOUNT_DIR" 2>/dev/null; then
    sudo umount "$MOUNT_DIR" 2>/dev/null || true
  fi
  if [ -n "$MOUNT_DIR" ]; then
    rmdir "$MOUNT_DIR" 2>/dev/null || true
  fi
}
trap cleanup EXIT

: > "$REPORT_FILE"
log() {
  echo "$*" | tee -a "$REPORT_FILE"
}

fail() {
  FAILED=1
  echo "VERIFICATION: FAIL: $*" | tee -a "$REPORT_FILE" >&2
  exit 1
}

[ -f "$IMG" ] || fail "image not found: $IMG"

size="$(stat -c%s "$IMG")"
log "image=$IMG"
log "raw_size_bytes=$size"
log "max_raw_bytes=$MAX_RAW_BYTES"
log "release_asset_limit_bytes=$RELEASE_LIMIT_BYTES"

if [ "$size" -le 0 ]; then
  fail "image is empty"
fi
if [ "$size" -gt "$MAX_RAW_BYTES" ]; then
  fail "image size $size exceeds device maximum $MAX_RAW_BYTES bytes"
fi

magic="$(od -An -tx1 -N4 "$IMG" | tr -d ' \n')"
if [ "$magic" = "3aff26ed" ]; then
  fail "Android sparse image detected (magic 0xed26ff3a); expected raw ext4"
fi
log "PASS raw image (not Android sparse)"

if ! command -v e2fsck >/dev/null 2>&1; then
  fail "e2fsck not installed"
fi
if ! e2fsck -fn "$IMG" > "$REPORT_DIR/e2fsck.log" 2>&1; then
  tail -20 "$REPORT_DIR/e2fsck.log" >&2 || true
  fail "e2fsck -fn failed (not a clean ext4 filesystem)"
fi
if ! dumpe2fs -h "$IMG" 2>/dev/null | grep -q 'Filesystem magic number:.*0xEF53'; then
  fail "ext4 superblock magic not found"
fi
log "PASS ext4 filesystem (e2fsck -fn clean)"

MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/verify-image.XXXXXX")"
if ! sudo mount -o loop,ro,noload "$IMG" "$MOUNT_DIR" > "$REPORT_DIR/mount.log" 2>&1; then
  cat "$REPORT_DIR/mount.log" >&2 || true
  fail "read-only loop mount failed"
fi
log "PASS read-only mount"

find "$MOUNT_DIR" -maxdepth 4 -type f \( -name '*.prop' -o -name 'prop.default' \) -print0 \
  | sort -z | xargs -0 -r cat > "$ALL_PROPS_FILE"

# Durable subset of interesting properties for build-info/release notes.
grep -E '^(ro\.(build\.version\.(release|sdk|security_patch)|build\.(type|id|display\.id|fingerprint)|product\.(device|name|model|brand|manufacturer)|lineage\.(build\.version|version|releasetype|display\.version)|treble\.enabled|phh\.[A-Za-z0-9_.-]+)|com\.google\.gmsversion)=' \
  "$ALL_PROPS_FILE" | sort -u > "$PROPS_FILE" || true

require_prop() {
  local key="$1" want="$2" found
  if grep -qx "${key}=${want}" "$ALL_PROPS_FILE"; then
    log "PASS prop ${key}=${want}"
  else
    found="$(grep -m1 "^${key}=" "$ALL_PROPS_FILE" || true)"
    fail "prop mismatch: expected ${key}=${want}; found '${found:-<missing>}'"
  fi
}
# Android 11 / LineageOS 18.1 identity.
require_prop ro.build.version.release 11
require_prop ro.build.version.sdk 30
require_prop ro.lineage.build.version 18.1
require_prop ro.build.type userdebug

# Official GSI APEX setup: TARGET_FLATTEN_APEX := false plus
# PRODUCT_INSTALL_EXTRA_FLATTENED_APEXES := true installs flattened APEX
# directories under /system/system_ext/apex.  With ro.apex.updatable unset/false,
# init bind-mounts those directories into /apex (mount_namespace.cpp), apexd
# exits after marking once activated (apexd_main.cpp), and no loop devices or
# separate mount namespaces are needed for APEX.  Do not route the property into
# the system image; the stock X625D vendor partition does not provide it.
if grep -qx 'ro.apex.updatable=true' "$ALL_PROPS_FILE"; then
  fail "ro.apex.updatable=true present in system image props; expected flattened-APEX GSI fallback"
fi
log "PASS ro.apex.updatable not set true (flattened APEX fallback path)"

FLAT_APEX_DIR="$MOUNT_DIR/system/system_ext/apex"
[ -d "$FLAT_APEX_DIR" ] || fail "missing flattened APEX directory: $FLAT_APEX_DIR"
for apex_name in com.android.art com.android.i18n com.android.runtime com.android.tzdata com.android.os.statsd com.android.conscrypt; do
  if [ ! -f "$FLAT_APEX_DIR/$apex_name/apex_manifest.pb" ]; then
    fail "missing flattened APEX payload/manifest: $apex_name"
  fi
  log "PASS flattened APEX $apex_name"
done
# Android 11 splits product identity per partition: init derives legacy
# ro.product.name/device at boot from ro.product.<partition>.* (source order
# product,odm,vendor,system_ext,system).  With TARGET_COPY_OUT_PRODUCT set to
# system/product, the product build.prop is inside system.img and is the
# highest-priority source.
require_prop ro.product.product.name lineage_arm64_bgN
require_prop ro.product.product.device phhgsi_arm64_ab
require_prop ro.build.product phhgsi_arm64_ab
require_prop ro.lineage.device phhgsi_arm64_ab

for apk in GmsCore.apk Phonesky.apk SetupWizard.apk WebViewGoogle.apk; do
  mapfile -t found < <(find "$MOUNT_DIR" -type f -name "$apk" | sort)
  if [ "${#found[@]}" -eq 0 ]; then
    fail "missing GApps APK: $apk"
  fi
  log "PASS gapps $apk: ${found[0]}"
done

if find "$MOUNT_DIR" \( -name 'phh-su' -o -name 'me.phh.superuser' \) -print -quit | grep -q .; then
  fail "unexpected PHH superuser artifact present in image"
fi
if find "$MOUNT_DIR" \( -path '*/bin/su' -o -path '*/xbin/su' \) -print -quit | grep -q .; then
  fail "unexpected bundled su binary present in image"
fi
log "PASS no bundled PHH/Lineage su"

# Stock X625D kernel has CONFIG_ANDROID_BINDER_DEVICES=y and no binderfs.
# The GSI must let ueventd create the binder device nodes instead of mounting
# binderfs and leaving dangling /dev symlinks.
INIT_RC="$MOUNT_DIR/system/etc/init/hw/init.rc"
UEVENTD_RC="$MOUNT_DIR/system/etc/ueventd.rc"
[ -f "$INIT_RC" ] || fail "missing $INIT_RC in image"
[ -f "$UEVENTD_RC" ] || fail "missing $UEVENTD_RC in image"
if grep -Eq '/dev/binderfs|mount binder binder' "$INIT_RC"; then
  fail "system init.rc still mounts binderfs (unsupported by stock kernel)"
fi
for binder_node in binder hwbinder vndbinder; do
  if ! grep -Eq "^/dev/${binder_node}[[:space:]]+0666[[:space:]]" "$UEVENTD_RC"; then
    fail "ueventd.rc missing 0666 rule for /dev/${binder_node}"
  fi
done
log "PASS binder devices delegated to ueventd (no binderfs mount in init.rc)"

log "VERIFICATION: PASS"

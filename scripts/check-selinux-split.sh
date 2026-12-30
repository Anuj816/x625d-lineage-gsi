#!/usr/bin/env bash
# Reproduce Android 11 init's split-SELinux compile with the stock X625D
# vendor policy (plat_sepolicy_vers.txt = 28.0) against the platform policy
# files from a built system.img mounted at <system-root>.
#
# Usage: check-selinux-split.sh <system-root> <vendor-selinux-dir> <secilc> <report-file>
#
# This mirrors LoadSplitPolicy() in system/core/init/selinux.cpp at
# android-11.0.0_r46:
#   secilc <plat_sepolicy.cil> -m -M true -G -N -c 30 \
#     <mapping/ver.cil> -o <tmp> -f /sys/fs/selinux/null \
#     [<ver.compat.cil>] [system_ext policy] [system_ext mapping] \
#     [product policy] [product mapping] \
#     <vendor/plat_pub_versioned.cil> <vendor/vendor_sepolicy.cil> \
#     [odm/odm_sepolicy.cil]
#
# On the device, init passes /sys/fs/selinux/null as the file_contexts output
# because /dev/null is not available yet in first stage; this host-side check
# uses /dev/null (or $SECILC_NULL) because /sys/fs/selinux is not mounted on
# the host. secilc only writes file_contexts there, so the compiled policy is
# unaffected.
#
# The host secilc built by this tree carries the PHH patch that auto-adds
# /system/system_ext/etc/selinux/system_ext_sepolicy.cil when no argument
# contains the string "system_ext". Passing the mounted system_ext policy path
# disables that host-path fallback, matching init's explicit argument list.
set -Eeuo pipefail

if [ "$#" -ne 4 ]; then
  echo "usage: $0 <system-root> <vendor-selinux-dir> <secilc> <report-file>" >&2
  exit 2
fi

ROOT="$1"
VENDOR_DIR="$2"
SECILC="$3"
REPORT="$4"
POLICYVERS="30"
NULL_OUT="${SECILC_NULL:-/dev/null}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_BASE="${TMPDIR:-$PROJECT_ROOT/tmp}"
mkdir -p "$TMP_BASE" "$(dirname "$REPORT")"
: > "$REPORT"
log() { echo "$*" | tee -a "$REPORT"; }
fail() { echo "SELINUX_SPLIT: FAIL: $*" | tee -a "$REPORT" >&2; exit 1; }

[ -d "$ROOT" ] || fail "system root not found: $ROOT"
[ -d "$VENDOR_DIR" ] || fail "vendor selinux dir not found: $VENDOR_DIR"
[ -x "$SECILC" ] || fail "secilc not executable: $SECILC"
[ -w "$NULL_OUT" ] || fail "secilc file_contexts null sink not writable: $NULL_OUT"
for f in plat_sepolicy_vers.txt vendor_sepolicy.cil plat_pub_versioned.cil; do
  [ -s "$VENDOR_DIR/$f" ] || fail "missing stock vendor fixture: $VENDOR_DIR/$f"
done

vers="$(head -n 1 "$VENDOR_DIR/plat_sepolicy_vers.txt" | tr -d '\r\n')"
if ! printf '%s\n' "$vers" | grep -Eq '^[0-9]+\.[0-9]+$'; then
  fail "invalid vendor plat_sepolicy_vers.txt value: '$vers'"
fi
log "vendor_sepolicy_version=$vers"
log "runtime_file_contexts_sink=/sys/fs/selinux/null"
log "host_file_contexts_sink=$NULL_OUT"
log "vendor_sepolicy_vers_sha256=$(sha256sum "$VENDOR_DIR/plat_sepolicy_vers.txt" | awk '{print $1}')"
log "vendor_vendor_sepolicy_sha256=$(sha256sum "$VENDOR_DIR/vendor_sepolicy.cil" | awk '{print $1}')"
log "vendor_plat_pub_versioned_sha256=$(sha256sum "$VENDOR_DIR/plat_pub_versioned.cil" | awk '{print $1}')"
log "secilc=$SECILC"
log "secilc_sha256=$(sha256sum "$SECILC" | awk '{print $1}')"

# FindPrecompiledSplitPolicy() requires precompiled_sepolicy plus three
# precompiled hash files (plat/system_ext/product); the stock vendor image has
# precompiled_sepolicy and only the plat hash file, so init falls through to
# LoadSplitPolicy() compilation. Record the evidence for both paths.
for f in precompiled_sepolicy \
  precompiled_sepolicy.plat_and_mapping.sha256 \
  precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256 \
  precompiled_sepolicy.product_sepolicy_and_mapping.sha256; do
  if [ -e "$VENDOR_DIR/$f" ]; then
    log "vendor_$f=present bytes=$(stat -c%s "$VENDOR_DIR/$f") sha256=$(sha256sum "$VENDOR_DIR/$f" | awk '{print $1}')"
  else
    log "vendor_$f=absent"
  fi
done
if [ -e "$VENDOR_DIR/precompiled_sepolicy" ] \
   && [ -e "$VENDOR_DIR/precompiled_sepolicy.plat_and_mapping.sha256" ] \
   && [ -e "$VENDOR_DIR/precompiled_sepolicy.system_ext_sepolicy_and_mapping.sha256" ] \
   && [ -e "$VENDOR_DIR/precompiled_sepolicy.product_sepolicy_and_mapping.sha256" ]; then
  log "precompiled_policy_candidate=yes (runtime may prefer precompiled policy)"
else
  log "precompiled_policy_candidate=no (runtime compiles split policy at boot)"
fi

# Android 11 system image layout: /system_ext and /product are symlinks to
# /system/system_ext and /system/product in a legacy GSI, so map the runtime
# paths onto the mounted image tree without following the absolute symlinks on
# the host.
plat_policy="$ROOT/system/etc/selinux/plat_sepolicy.cil"
plat_mapping="$ROOT/system/etc/selinux/mapping/${vers}.cil"
plat_compat="$ROOT/system/etc/selinux/mapping/${vers}.compat.cil"
system_ext_policy="$ROOT/system/system_ext/etc/selinux/system_ext_sepolicy.cil"
system_ext_mapping="$ROOT/system/system_ext/etc/selinux/mapping/${vers}.cil"
product_policy="$ROOT/system/product/etc/selinux/product_sepolicy.cil"
product_mapping="$ROOT/system/product/etc/selinux/mapping/${vers}.cil"
vendor_plat_pub="$VENDOR_DIR/plat_pub_versioned.cil"
vendor_policy="$VENDOR_DIR/vendor_sepolicy.cil"
odm_policy="${ODM_POLICY_CIL:-}"

[ -s "$plat_policy" ] || fail "missing platform policy: $plat_policy"
[ -s "$plat_mapping" ] || fail "missing platform mapping ${vers}.cil: $plat_mapping"
log "plat_policy=$plat_policy bytes=$(stat -c%s "$plat_policy") sha256=$(sha256sum "$plat_policy" | awk '{print $1}')"
log "plat_mapping=$plat_mapping bytes=$(stat -c%s "$plat_mapping") sha256=$(sha256sum "$plat_mapping" | awk '{print $1}')"

TMP_OUT="$(mktemp "$TMP_BASE/selinux-split.XXXXXX")"
HOST_SYSTEM_EXT_MARKER=""
cleanup() {
  rm -f "$TMP_OUT"
  if [ -n "$HOST_SYSTEM_EXT_MARKER" ]; then
    rm -f "$HOST_SYSTEM_EXT_MARKER"
  fi
}
trap cleanup EXIT

# Exact init order: base policy/options/mapping/output/file_contexts sink,
# then optional CILs in LoadSplitPolicy() push order.
args=("$plat_policy" "-m" "-M" "true" "-G" "-N" "-c" "$POLICYVERS" "$plat_mapping" "-o" "$TMP_OUT" "-f" "$NULL_OUT")

if [ -f "$plat_compat" ]; then
  log "plat_compat=$plat_compat bytes=$(stat -c%s "$plat_compat") sha256=$(sha256sum "$plat_compat" | awk '{print $1}')"
  args+=("$plat_compat")
else
  log "plat_compat=absent (optional, matching init)"
fi
if [ -f "$system_ext_policy" ]; then
  log "system_ext_policy=$system_ext_policy bytes=$(stat -c%s "$system_ext_policy") sha256=$(sha256sum "$system_ext_policy" | awk '{print $1}')"
  args+=("$system_ext_policy")
else
  log "system_ext_policy=absent (optional, matching init)"
  # Keep the PHH-patched host secilc from trying to open the absent host path
  # /system/system_ext/etc/selinux/system_ext_sepolicy.cil. An empty CIL file
  # named with "system_ext" is a no-op equivalent to init omitting the file.
  HOST_SYSTEM_EXT_MARKER="$TMP_BASE/empty_system_ext_${$}.cil"
  printf '; empty placeholder to disable host secilc system_ext auto-add\n' > "$HOST_SYSTEM_EXT_MARKER"
  args+=("$HOST_SYSTEM_EXT_MARKER")
  log "host_secilc_system_ext_autoadd_guard=$HOST_SYSTEM_EXT_MARKER"
fi
if [ -f "$system_ext_mapping" ]; then
  log "system_ext_mapping=$system_ext_mapping bytes=$(stat -c%s "$system_ext_mapping") sha256=$(sha256sum "$system_ext_mapping" | awk '{print $1}')"
  args+=("$system_ext_mapping")
else
  log "system_ext_mapping=absent (optional, matching init)"
fi
if [ -f "$product_policy" ]; then
  log "product_policy=$product_policy bytes=$(stat -c%s "$product_policy") sha256=$(sha256sum "$product_policy" | awk '{print $1}')"
  args+=("$product_policy")
else
  log "product_policy=absent (optional, matching init)"
fi
if [ -f "$product_mapping" ]; then
  log "product_mapping=$product_mapping bytes=$(stat -c%s "$product_mapping") sha256=$(sha256sum "$product_mapping" | awk '{print $1}')"
  args+=("$product_mapping")
else
  log "product_mapping=absent (optional, matching init)"
fi
args+=("$vendor_plat_pub" "$vendor_policy")
if [ -n "$odm_policy" ] && [ -f "$odm_policy" ]; then
  log "odm_policy=$odm_policy bytes=$(stat -c%s "$odm_policy") sha256=$(sha256sum "$odm_policy" | awk '{print $1}')"
  args+=("$odm_policy")
else
  log "odm_policy=absent (stock X625D has no ODM partition; optional, matching init)"
fi

log "command=$SECILC ${args[*]}"
set +e
"$SECILC" "${args[@]}" >> "$REPORT" 2>&1
rc=$?
set -e
if [ "$rc" -ne 0 ]; then
  fail "secilc split-policy compile failed with exit $rc"
fi
out_size="$(stat -c%s "$TMP_OUT")"
if [ "$out_size" -le 0 ]; then
  fail "secilc produced an empty policy"
fi
log "compiled_policy_bytes=$out_size"
log "compiled_policy_sha256=$(sha256sum "$TMP_OUT" | awk '{print $1}')"
log "SELINUX_SPLIT: PASS (platform + mapping ${vers} + stock vendor policy compile)"

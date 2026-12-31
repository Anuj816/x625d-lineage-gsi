#!/usr/bin/env bash
# Resolve every NEEDED shared library of the stock X625D vendor partition
# against (a) the extracted vendor tree and (b) a mounted/extracted built
# system image. This is the definitive static answer to "do the stock vendor
# HALs/binaries have their native dependencies on this GSI".
#
# Presence is necessary but not sufficient: VNDK/LLNDK linker namespaces can
# still reject a library at runtime. Absence or ELF-class mismatch here is a
# hard blocker. Runtime namespace resolution remains a first-boot unknown.
#
# Usage:
#   check-vendor-library-compat.sh <vendor-root> <system-root> <report-file>
#
# If $VENDOR_PRECOMPUTED_DIR is set, the vendor side is loaded from
# precomputed tables there (needed.tsv + vendor-provided.tsv, see
# fixtures/vendor-libs/) instead of indexing <vendor-root>. CI uses this
# because the full vendor tree is not present on the runner.
#
# <system-root> is the root of a mounted raw system.img (the directory that
# contains /system, /vendor symlink, etc.). <vendor-root> is the extracted
# vendor partition root (contains lib64/, lib/, bin/, etc/).
set -Eeuo pipefail

if [ "$#" -ne 3 ]; then
  echo "usage: $0 <vendor-root> <system-root> <report-file>" >&2
  exit 2
fi

VENDOR_ROOT="$1"
SYSTEM_ROOT="$2"
REPORT="$3"

for d in "$VENDOR_ROOT" "$SYSTEM_ROOT"; do
  [ -d "$d" ] || { echo "directory not found: $d" >&2; exit 2; }
done
mkdir -p "$(dirname "$REPORT")"
: > "$REPORT"
log() { echo "$*" | tee -a "$REPORT"; }

command -v readelf >/dev/null 2>&1 || { echo "readelf required (binutils)" >&2; exit 2; }

# Build a basename -> paths index for both trees. A vendor library may live in
# lib64/, lib64/hw/, or anywhere under the flattened VNDK APEX directories in
# the system image, so a full index is more robust than hard-coded paths.
INDEX_DIR="$(mktemp -d "${TMPDIR:-/tmp}/vendor-lib-index.XXXXXX")"
trap 'rm -rf "$INDEX_DIR"' EXIT
if [ -n "${VENDOR_PRECOMPUTED_DIR:-}" ]; then
  log "using precomputed vendor tables from $VENDOR_PRECOMPUTED_DIR"
  cp "$VENDOR_PRECOMPUTED_DIR/vendor-provided.tsv" "$INDEX_DIR/vendor-index.tsv"
else
  log "indexing vendor libraries under $VENDOR_ROOT ..."
  find "$VENDOR_ROOT" -type f -name '*.so' -print0 2>/dev/null \
    | xargs -0 -r readlink -f > "$INDEX_DIR/vendor-files.txt" || true
  find "$VENDOR_ROOT" -type l -name '*.so' -print0 2>/dev/null \
    | while IFS= read -r l; do readlink -f "$l" 2>/dev/null || true; done >> "$INDEX_DIR/vendor-files.txt" || true
fi

log "indexing system libraries under $SYSTEM_ROOT (this can take a minute) ..."
find "$SYSTEM_ROOT" -type f -name '*.so' -print0 2>/dev/null \
  | xargs -0 -r readlink -f > "$INDEX_DIR/system-files.txt" || true
find "$SYSTEM_ROOT" -type l -name '*.so' -print0 2>/dev/null \
  | while IFS= read -r l; do readlink -f "$l" 2>/dev/null || true; done >> "$INDEX_DIR/system-files.txt" || true

# basename<TAB>class<TAB>fullpath
build_index() {
  local list="$1" out="$2"
  : > "$out"
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    cls="$(od -An -tu1 -j4 -N1 "$f" 2>/dev/null | tr -d ' ')"
    printf '%s\t%s\t%s\n' "$(basename "$f")" "${cls:-?}" "$f" >> "$out"
  done < "$list"
}
if [ -z "${VENDOR_PRECOMPUTED_DIR:-}" ]; then
  build_index "$INDEX_DIR/vendor-files.txt" "$INDEX_DIR/vendor-index.tsv"
fi
build_index "$INDEX_DIR/system-files.txt" "$INDEX_DIR/system-index.tsv"

log "vendor .so files indexed: $(wc -l < "$INDEX_DIR/vendor-index.tsv")"
log "system .so files indexed: $(wc -l < "$INDEX_DIR/system-index.tsv")"

# Collect NEEDED entries from every ELF executable/shared object in vendor.
NEEDED_TSV="$INDEX_DIR/needed.tsv"
if [ -n "${VENDOR_PRECOMPUTED_DIR:-}" ]; then
  cp "$VENDOR_PRECOMPUTED_DIR/needed.tsv" "$NEEDED_TSV"
else
: > "$NEEDED_TSV"
while IFS= read -r f; do
  [ -f "$f" ] || continue
  # EI_CLASS: 1 = 32-bit, 2 = 64-bit
  cls="$(od -An -tu1 -j4 -N1 "$f" 2>/dev/null | tr -d ' ')"
  case "$cls" in 1|2) ;; *) continue ;; esac
  readelf -d "$f" 2>/dev/null | awk -v F="$f" -v C="$cls" '
    /\(NEEDED\)/ {
      lib=$NF
      gsub(/[\[\]]/, "", lib)
      print lib "\t" C "\t" F
    }' >> "$NEEDED_TSV" || true
done < <(find "$VENDOR_ROOT" -type f \( -name '*.so' -o -path '*/bin/*' \) 2>/dev/null)
fi
# Note: bin/ entries include extensionless executables; readelf rejects non-ELF.

total_refs="$(wc -l < "$NEEDED_TSV")"
unique_libs="$(cut -f1 "$NEEDED_TSV" | sort -u | wc -l)"
log "vendor NEEDED references: $total_refs across $unique_libs unique libraries"

fail_count=0
warn_count=0
: > "$INDEX_DIR/unresolved.txt"
: > "$INDEX_DIR/classmismatch.txt"

# For each unique (lib, class), decide resolution.
cut -f1,2 "$NEEDED_TSV" | sort -u | while IFS=$'\t' read -r lib cls; do
  # Vendor-local match with correct class wins.
  vendor_match="$(awk -F'\t' -v n="$lib" -v c="$cls" '$1==n && $2==c {print $3; exit}' "$INDEX_DIR/vendor-index.tsv")"
  if [ -n "$vendor_match" ]; then
    continue
  fi
  sys_match="$(awk -F'\t' -v n="$lib" -v c="$cls" '$1==n && $2==c {print $3; exit}' "$INDEX_DIR/system-index.tsv")"
  if [ -n "$sys_match" ]; then
    continue
  fi
  # Same name but wrong ELF class anywhere?
  any_v="$(awk -F'\t' -v n="$lib" '$1==n {print $2":"$3; exit}' "$INDEX_DIR/vendor-index.tsv")"
  any_s="$(awk -F'\t' -v n="$lib" '$1==n {print $2":"$3; exit}' "$INDEX_DIR/system-index.tsv")"
  consumers="$(awk -F'\t' -v n="$lib" '$1==n {print $3}' "$NEEDED_TSV" | sort -u | head -5 | tr '\n' ';')"
  if [ -n "$any_v$any_s" ]; then
    echo -e "CLASS_MISMATCH\t$lib\twant_class=$cls\tvendor=[$any_v]\tsystem=[$any_s]\tconsumers=$consumers" >> "$INDEX_DIR/classmismatch.txt"
  else
    echo -e "UNRESOLVED\t$lib\twant_class=$cls\tconsumers=$consumers" >> "$INDEX_DIR/unresolved.txt"
  fi
done

# The while loop runs in a subshell due to the pipe; files are the channel.
if [ -s "$INDEX_DIR/classmismatch.txt" ]; then
  log ""
  log "=== ELF CLASS MISMATCHES ($(wc -l < "$INDEX_DIR/classmismatch.txt")) ==="
  cat "$INDEX_DIR/classmismatch.txt" | tee -a "$REPORT"
fi
if [ -s "$INDEX_DIR/unresolved.txt" ]; then
  log ""
  log "=== UNRESOLVED NEEDED LIBRARIES ($(wc -l < "$INDEX_DIR/unresolved.txt")) ==="
  cat "$INDEX_DIR/unresolved.txt" | tee -a "$REPORT"
fi

# Copy detail files next to the report for later inspection.
cp "$INDEX_DIR/unresolved.txt" "$(dirname "$REPORT")/vendor-unresolved-libs.txt" 2>/dev/null || true
cp "$INDEX_DIR/classmismatch.txt" "$(dirname "$REPORT")/vendor-class-mismatches.txt" 2>/dev/null || true
cp "$NEEDED_TSV" "$(dirname "$REPORT")/vendor-needed.tsv" 2>/dev/null || true

u="$( [ -s "$INDEX_DIR/unresolved.txt" ] && wc -l < "$INDEX_DIR/unresolved.txt" || echo 0)"
m="$( [ -s "$INDEX_DIR/classmismatch.txt" ] && wc -l < "$INDEX_DIR/classmismatch.txt" || echo 0)"
log ""
if [ "$u" -eq 0 ] && [ "$m" -eq 0 ]; then
  log "VENDOR_LIB_COMPAT: PASS (all NEEDED libraries resolve with matching ELF class)"
else
  log "VENDOR_LIB_COMPAT: FAIL unresolved=$u class_mismatch=$m"
  exit 1
fi

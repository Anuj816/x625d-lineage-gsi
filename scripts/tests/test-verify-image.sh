#!/usr/bin/env bash
# Local failure-mode tests for scripts/verify-image.sh. A full success test needs
# a real ext4 image and privileged loop mounts, so that runs in CI.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VERIFY="$ROOT/scripts/verify-image.sh"
TESTS_DIR="$ROOT/tmp/test-verify-image"
rm -rf "$TESTS_DIR"
mkdir -p "$TESTS_DIR"

expect_fail() {
  local name="$1" pattern="$2" img="$3" report="$TESTS_DIR/$1-report"
  local rc=0
  set +e
  bash "$VERIFY" "$img" "$report" >"$TESTS_DIR/$name.out" 2>&1
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    echo "FAIL [$name]: expected non-zero exit" >&2
    exit 1
  fi
  if ! grep -q "$pattern" "$report/image-verification.txt"; then
    echo "FAIL [$name]: report does not contain '$pattern'" >&2
    cat "$report/image-verification.txt" >&2 || true
    exit 1
  fi
  echo "PASS [$name]"
}

touch "$TESTS_DIR/empty.img"
expect_fail empty "image is empty" "$TESTS_DIR/empty.img"

printf '\x3a\xff\x26\xed' > "$TESTS_DIR/sparse.img"
truncate -s 1048576 "$TESTS_DIR/sparse.img"
expect_fail sparse "Android sparse image detected" "$TESTS_DIR/sparse.img"

truncate -s 3985432577 "$TESTS_DIR/oversized.img"
expect_fail oversized "exceeds device maximum" "$TESTS_DIR/oversized.img"

echo "ALL VERIFY FAILURE-MODE TESTS PASSED"
rm -rf "$TESTS_DIR"

#!/usr/bin/env bash
# Developer helper: clone only the projects touched by the patch stack at their
# current branch tips and apply every configured patch group strictly.
# Pre-checks patch drift locally before spending GitHub Actions minutes.
#
# Requires local reference checkouts in tmp/refs and tmp/repo-init-test (the
# git-ignored scratch dir used during project setup). This script is not used
# by CI.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCHES="$ROOT/tmp/refs/lineage_patches_unified"
APPLY="$ROOT/tmp/repo-init-test/lineage_build_unified/apply_patches.sh"
MANIFEST="$ROOT/tmp/repo-init-test/.repo/manifests/default.xml"
WORK="$ROOT/tmp/preflight/projects"
# Do not name this array GROUPS: bash reserves GROUPS for the current user's
# group IDs, so assignments are silently ignored.
PATCH_GROUPS=(patches_treble_prerequisite patches_treble_phh patches_platform patches_treble)

for need in "$PATCHES" "$APPLY" "$MANIFEST"; do
  if [ ! -e "$need" ]; then
    echo "ERROR: missing local prerequisite: $need" >&2
    exit 2
  fi
done
for g in "${PATCH_GROUPS[@]}"; do
  if [ ! -d "$PATCHES/$g" ]; then
    echo "ERROR: missing patch group directory: $PATCHES/$g" >&2
    exit 2
  fi
done

mkdir -p "$WORK" "$ROOT/tmp/preflight"
trap 'echo "PREFLIGHT_FAILED at line $LINENO (exit=$?)" >&2' ERR

# Overlay the forward-ported patch fixes committed in patches/fixes/ using the
# same relative paths as the pinned lineage_patches_unified tree. Unknown
# targets are fatal so a rename upstream cannot silently skip a fix.
overlay_count=0
if [ -d "$ROOT/patches/fixes" ]; then
  while IFS= read -r -d '' fix; do
    rel="${fix#"$ROOT/patches/fixes/"}"
    target="$PATCHES/$rel"
    if [ ! -f "$target" ]; then
      echo "ERROR: patch overlay target missing: $rel" >&2
      exit 2
    fi
    cp "$fix" "$target"
    overlay_count=$((overlay_count + 1))
  done < <(find "$ROOT/patches/fixes" -type f -name '*.patch' -print0 | sort -z)
fi
echo "Overlaid $overlay_count repo patch fix(es) onto $PATCHES"

# Map every patched project path -> clone URL and ref.
python3 - "$MANIFEST" "$PATCHES" > "$ROOT/tmp/preflight/projects.tsv" <<'PY'
import os, sys, xml.etree.ElementTree as ET
manifest, patches = sys.argv[1:]
projects = {}
remotes = {}
def load(fn):
    r = ET.parse(fn).getroot()
    for e in r:
        if e.tag == 'remote':
            remotes[e.get('name')] = e.get('fetch')
        elif e.tag == 'project':
            path = e.get('path') or e.get('name')
            projects[path] = (e.get('name'), e.get('remote', 'github'), e.get('revision'))
        elif e.tag == 'include':
            load(os.path.join(os.path.dirname(fn), e.get('name')))
load(manifest)
local = {
    'device/phh/treble': ('https://github.com/phhusson/device_phh_treble', 'a4f61cfcbb4109e1a74fffa23a91704b6ccdac7a'),
    'vendor/partner_gms': ('https://gitlab.com/00p513-dev/partner_gms', 'be83d179870eb0651871213bf20a3b86fbe9e5ba'),
    'vendor/hardware_overlay': ('https://github.com/phhusson/vendor_hardware_overlay', '51a175d0f5ad6dbb9817b43c752e001563b27bb9'),
    'vendor/vndk-tests': ('https://github.com/phhusson/vendor_vndk-tests', '533390a1d6bc98d86de6b9aab56825c1f03fddcb'),
    'vendor/interfaces': ('https://github.com/phhusson/vendor_interfaces', 'c79b16d7ffabec1390a272d8d51b18b7d1a75349'),
    'vendor/magisk': ('https://github.com/phhusson/vendor_magisk', 'd8056f8032a0f60f365ddfe5e9fccd7eaf3a655d'),
    'lineage_build_unified': ('https://github.com/MeisterLone/lineage_build_unified', '5ecf530ffbd5f98ade8f15c0f6b69431d9241d39'),
    'lineage_patches_unified': ('https://github.com/MeisterLone/lineage_patches_unified', '12aa15df70eb54ae48d805a0e938c7ae69197b5a'),
}
default_rev = 'refs/heads/lineage-18.1'
aosp_rev = 'refs/tags/android-11.0.0_r46'
paths = []
for g in ['patches_treble_prerequisite', 'patches_treble_phh', 'patches_platform', 'patches_treble']:
    d = os.path.join(patches, g)
    for name in sorted(os.listdir(d)):
        p = name.replace('_', '/')
        if p.startswith('platform/'):
            p = p[len('platform/'):]
        if p == 'build':
            p = 'build/make'
        if p == 'vendor/hardware/overlay':
            p = 'vendor/hardware_overlay'
        if p == 'vendor/partner/gms':
            p = 'vendor/partner_gms'
        if p not in paths:
            paths.append(p)
for p in paths:
    if p in local:
        url, rev = local[p]
    else:
        name, remote, rev = projects[p]
        if remote == 'aosp':
            url = 'https://android.googlesource.com/' + name
            rev = rev or aosp_rev
        else:
            url = 'https://github.com/' + name
            rev = default_rev
    print(f'{p}\t{url}\t{rev}')
PY

cat > "$ROOT/tmp/preflight/clone-one.sh" <<'SH'
#!/usr/bin/env bash
set -Eeuo pipefail
path="$1"; url="$2"; rev="$3"; work="${WORK:?}"
dest="$work/$path"

valid_clone() {
  [ -d "$dest/.git" ] || return 1
  git -C "$dest" rev-parse --verify -q HEAD >/dev/null 2>&1 || return 1
  [ -n "$(find "$dest" -mindepth 1 -maxdepth 1 ! -name .git -print -quit 2>/dev/null)" ] || return 1
}

if valid_clone; then
  echo "exists $path @ $(git -C "$dest" rev-parse --short HEAD)"
else
  rm -rf "$dest"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "$url"
  ok=0
  for attempt in 1 2 3; do
    echo "fetch $path attempt=$attempt ($url @ $rev)"
    if [ "$path" = "vendor/partner_gms" ]; then
      # Large GApps prebuilt repo: sparse/partial clone only the patched files.
      if git -C "$dest" -c http.version=HTTP/1.1 fetch -q --depth 1 --filter=blob:none origin "$rev" \
        && git -C "$dest" sparse-checkout init --cone \
        && git -C "$dest" sparse-checkout set apps/SearchLauncher \
        && git -C "$dest" checkout -q FETCH_HEAD; then
        ok=1
        break
      fi
    else
      if git -C "$dest" -c http.version=HTTP/1.1 fetch -q --depth 1 origin "$rev" \
        && git -C "$dest" checkout -q FETCH_HEAD; then
        ok=1
        break
      fi
    fi
    sleep $((attempt * 10))
  done
  if [ "$ok" -ne 1 ]; then
    echo "CLONE_FAILED $path" >&2
    exit 1
  fi
  echo "cloned $path @ $(git -C "$dest" rev-parse --short HEAD)"
fi

base_file="$dest/.git/preflight-base-sha"
if [ ! -f "$base_file" ]; then
  git -C "$dest" rev-parse HEAD > "$base_file"
fi
SH
chmod +x "$ROOT/tmp/preflight/clone-one.sh"

export WORK
echo "Cloning $(wc -l < "$ROOT/tmp/preflight/projects.tsv") projects into $WORK (parallel 3)"
if ! while IFS=$'\t' read -r p u r; do
  printf '%s\0%s\0%s\0' "$p" "$u" "$r"
done < "$ROOT/tmp/preflight/projects.tsv" \
  | xargs -0 -n3 -P3 bash "$ROOT/tmp/preflight/clone-one.sh"; then
  echo "One or more clones failed; re-run to retry." >&2
  exit 1
fi

# Verify all clones exist, then reset every project to its recorded base
# commit so the script is re-runnable after a partial patch attempt.
cd "$WORK"
while IFS=$'\t' read -r p u r; do
  d="$WORK/$p"
  if [ ! -d "$d/.git" ] || [ ! -f "$d/.git/preflight-base-sha" ]; then
    echo "MISSING_CLONE $p" >&2
    exit 1
  fi
  base="$(cat "$d/.git/preflight-base-sha")"
  git -C "$d" reset -q --hard "$base"
  git -C "$d" clean -qfdx
done < "$ROOT/tmp/preflight/projects.tsv"

python3 - "$PATCHES" > "$ROOT/tmp/preflight/expected.tsv" <<'PY'
import os, sys
patches = sys.argv[1]
counts = {}
for g in ['patches_treble_prerequisite', 'patches_treble_phh', 'patches_platform', 'patches_treble']:
    d = os.path.join(patches, g)
    for name in sorted(os.listdir(d)):
        p = name.replace('_', '/')
        if p.startswith('platform/'):
            p = p[len('platform/'):]
        if p == 'build':
            p = 'build/make'
        if p == 'vendor/hardware/overlay':
            p = 'vendor/hardware_overlay'
        if p == 'vendor/partner/gms':
            p = 'vendor/partner_gms'
        n = len([f for f in os.listdir(os.path.join(d, name)) if f.endswith('.patch')])
        if n:
            counts[p] = counts.get(p, 0) + n
for p, n in sorted(counts.items()):
    print(f'{p}\t{n}')
PY

export GIT_AUTHOR_NAME=preflight GIT_AUTHOR_EMAIL=preflight@localhost
export GIT_COMMITTER_NAME=preflight GIT_COMMITTER_EMAIL=preflight@localhost
export GIT_EDITOR=true GIT_TERMINAL_PROMPT=0
# Every patched path must be a real repository. GIT_CEILING_DIRECTORIES stops
# a stray git command in a non-repo subdir from walking up to the outer
# x625d-lineage-gsi repo and cleaning/rewriting anything there.
while IFS=$'\t' read -r p expected; do
  d="$WORK/$p"
  if [ ! -d "$d/.git" ]; then
    echo "ERROR: patched project is not a git clone: $p" >&2
    exit 2
  fi
done < "$ROOT/tmp/preflight/expected.tsv"
export GIT_CEILING_DIRECTORIES="$WORK"

echo "Clones complete. Applying patch groups in order..."
for g in "${PATCH_GROUPS[@]}"; do
  echo "=== $g ==="
  bash "$APPLY" "$PATCHES/$g"
  echo "PATCH_GROUP_OK $g"
done

failed=0
total=0
while IFS=$'\t' read -r p expected; do
  d="$WORK/$p"
  base="$(cat "$d/.git/preflight-base-sha")"
  actual="$(git -C "$d" rev-list --count "$base"..HEAD)"
  total=$((total + actual))
  if [ "$actual" != "$expected" ]; then
    echo "PATCH_COUNT_MISMATCH $p expected=$expected actual=$actual" >&2
    failed=1
  fi
  if [ -n "$(git -C "$d" status --porcelain)" ]; then
    echo "PATCH_DIRTY_TREE $p" >&2
    git -C "$d" status --short | head -10 >&2
    failed=1
  fi
done < "$ROOT/tmp/preflight/expected.tsv"
if [ "$failed" -ne 0 ]; then
  echo "PREFLIGHT_FAILED verification of applied patches" >&2
  exit 1
fi
echo "PREFLIGHT_OK all patch groups applied cleanly ($total commits commits; $overlay_count overlays)"

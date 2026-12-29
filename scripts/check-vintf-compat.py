#!/usr/bin/env python3
"""Check a device VINTF manifest against a framework compatibility matrix.

Usage: check-vintf-compat.py <compatibility_matrix.xml> <manifest.xml>

For every non-optional <hal> requirement in the matrix, verify that the
manifest provides a matching HIDL fqname: same HAL name, a version inside the
required major.minor[-max_minor] range, a required interface name, and (when
the requirement restricts instances) a required instance. An empty instance
list in the requirement means any instance satisfies it. This matches the
VINTF semantics where one manifest <hal> block may satisfy several matrix
entries via its fqname list.

Exit status: 0 if all required entries are satisfied, 1 otherwise, 2 on usage
or parse errors.
"""

import sys
import xml.etree.ElementTree as ET


def parse_version_range(text):
    """Return (major, min_minor, max_minor) for 'M.m' or 'M.m-n'."""
    text = (text or "").strip()
    if not text:
        raise ValueError("empty version")
    if "-" in text:
        left, right = text.split("-", 1)
        major, minor = left.split(".")
        max_minor = int(right)
        major = int(major)
        minor = int(minor)
        if max_minor < minor:
            raise ValueError("bad range %r" % text)
        return major, minor, max_minor
    major, minor = text.split(".")
    return int(major), int(minor), int(minor)


def parse_fqname(fqname):
    """Parse '@M.m::Interface/instance' -> (major, minor, iface, instance)."""
    fqname = (fqname or "").strip()
    if not fqname.startswith("@") or "::" not in fqname or "/" not in fqname:
        raise ValueError("bad fqname %r" % fqname)
    ver, rest = fqname[1:].split("::", 1)
    major, minor = ver.split(".")
    iface, instance = rest.split("/", 1)
    return int(major), int(minor), iface, instance


def manifest_provides(manifest_root):
    """Collect {hal_name: set((major, minor, iface, instance))} for HIDL."""
    provides = {}
    for hal in manifest_root.findall("hal"):
        if hal.get("format", "hidl") != "hidl":
            continue
        name = (hal.findtext("name") or "").strip()
        if not name:
            continue
        entries = provides.setdefault(name, set())
        fqnames = [(f.text or "").strip() for f in hal.findall("fqname")]
        fqnames = [f for f in fqnames if f]
        if fqnames:
            for f in fqnames:
                entries.add(parse_fqname(f))
        else:
            # Fallback for manifests that only list version/interface blocks.
            versions = [v for v in hal.findall("version")]
            for v in versions:
                major, min_minor, max_minor = parse_version_range(v.text)
                for iface in hal.findall("interface"):
                    iname = (iface.findtext("name") or "").strip()
                    instances = [(i.text or "").strip() for i in iface.findall("instance")]
                    instances = [i for i in instances if i] or ["default"]
                    for minor in range(min_minor, max_minor + 1):
                        for inst in instances:
                            entries.add((major, minor, iname, inst))
    return provides


def requirement_satisfied(req, provides):
    name = (req.findtext("name") or "").strip()
    version = req.findtext("version")
    if version is None:
        return False, "requirement has no <version> (AIDL/unsupported?)"
    rmajor, rmin, rmax = parse_version_range(version)
    req_ifaces = []
    for iface in req.findall("interface"):
        iname = (iface.findtext("name") or "").strip()
        instances = [(i.text or "").strip() for i in iface.findall("instance")]
        instances = [i for i in instances if i]
        req_ifaces.append((iname, instances))
    if not req_ifaces:
        return False, "requirement has no <interface>"
    provided = provides.get(name, set())
    missing = []
    for iname, instances in req_ifaces:
        candidates = [
            (major, minor, iface, inst)
            for (major, minor, iface, inst) in provided
            if major == rmajor and rmin <= minor <= rmax and iface == iname
        ]
        if not instances:
            if not candidates:
                missing.append("%s @%d.%d-%d (any instance)" % (iname, rmajor, rmin, rmax))
        else:
            for inst in instances:
                if not any(c[3] == inst for c in candidates):
                    missing.append("%s @%d.%d-%d instance %s" % (iname, rmajor, rmin, rmax, inst))
    if missing:
        return False, "missing " + ", ".join(missing)
    return True, "ok"


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    matrix_path, manifest_path = argv
    try:
        matrix = ET.parse(matrix_path).getroot()
        manifest = ET.parse(manifest_path).getroot()
    except (ET.ParseError, OSError) as exc:
        print("parse error: %s" % exc, file=sys.stderr)
        return 2

    provides = manifest_provides(manifest)
    required_total = 0
    required_ok = 0
    failed = []
    optional_missing = []

    for req in matrix.findall("hal"):
        optional = req.get("optional") == "true"
        name = (req.findtext("name") or "").strip()
        version = (req.findtext("version") or "").strip()
        ok, detail = requirement_satisfied(req, provides)
        label = "%s @%s (%s)" % (name, version, req.get("format", "hidl"))
        if not optional:
            required_total += 1
            if ok:
                required_ok += 1
                print("PASS required %s" % label)
            else:
                failed.append((label, detail))
                print("FAIL required %s: %s" % (label, detail))
        elif not ok:
            optional_missing.append((label, detail))

    print()
    print("required entries: %d total, %d satisfied, %d missing" % (
        required_total, required_ok, len(failed)))
    if optional_missing:
        print("optional entries not provided by manifest: %d" % len(optional_missing))
        for label, detail in optional_missing:
            print("  optional missing %s: %s" % (label, detail))
    if failed:
        print()
        print("RESULT: FAIL (%d required matrix entries unsatisfied)" % len(failed))
        return 1
    print("RESULT: PASS (all required matrix entries satisfied at HAL interface level)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

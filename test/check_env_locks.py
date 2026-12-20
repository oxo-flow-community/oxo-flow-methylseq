#!/usr/bin/env python3
"""Pin audit for the envs/*.lock.yml exact conda closures.

Usage: python3 test/check_env_locks.py [REPO_ROOT]

Checks that:
- every envs/*.yaml upstream direct-pin source has an envs/<stem>.lock.yml;
- main.oxoflow references exactly the lockfiles (never the unpinned sources);
- every lock YAML declares channel::name=version=build for every package,
  with no range or unpinned dependency, and contains every direct upstream
  pin at the same version;
- the closure is transitive (more pinned packages than direct pins) and has
  no duplicate package names.
"""
from __future__ import annotations

import fnmatch
import pathlib
import re
import sys

LOCK_RE = re.compile(
    r"^(conda-forge|bioconda)::([A-Za-z0-9_.+-]+)=([^=]+)=([^=\s]+)$"
)
SOURCE_RE = re.compile(
    r"^(?:(conda-forge|bioconda)::)?([A-Za-z0-9_.+-]+)=([^=\s]+)(?:=(\S+))?$"
)


def parse_yaml(path: pathlib.Path):
    text = path.read_text()
    name = None
    channels = []
    deps = []
    section = None
    for raw in text.splitlines():
        line = raw.rstrip()
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        top = re.match(r"^([A-Za-z_]+):\s*$", line)
        if top:
            section = top.group(1)
            continue
        if line.startswith("name:"):
            name = line.split(":", 1)[1].strip().strip("\"'")
        elif section == "channels" and line.lstrip().startswith("-"):
            channels.append(line.split("-", 1)[1].strip().strip("\"'"))
        elif section == "dependencies":
            m = re.match(r"^\s*-\s+(.+?)\s*$", line)
            if m:
                deps.append(m.group(1).strip().strip("\"'"))
    if name is None:
        m = re.search(r"(?m)^name:\s*(\S+)\s*$", text)
        name = m.group(1) if m else None
    return name, channels, deps


def main(root: pathlib.Path) -> int:
    errors = []
    env_dir = root / "envs"
    sources = sorted(env_dir.glob("*.yaml"))
    locks = sorted(env_dir.glob("*.lock.yml"))
    if not sources:
        errors.append("no envs/*.yaml source specs found")
    if len(sources) != len(locks):
        errors.append(f"{len(sources)} source specs but {len(locks)} lockfiles")

    wf = (root / "main.oxoflow").read_text()
    refs = set(re.findall(r'conda\s*=\s*"envs/([^"]+)"', wf))
    lock_names = {p.name for p in locks}
    if refs != lock_names:
        errors.append(
            "main.oxoflow env refs != lockfiles: "
            f"missing={sorted(lock_names - refs)} extra={sorted(refs - lock_names)}"
        )

    source_stems = {p.name[: -len(".yaml")] for p in sources}
    lock_stems = {p.name[: -len(".lock.yml")] for p in locks}
    if source_stems != lock_stems:
        errors.append(
            f"source/lock stem mismatch: missing locks={sorted(source_stems - lock_stems)} "
            f"extra locks={sorted(lock_stems - source_stems)}"
        )

    total_deps = 0
    for src in sources:
        stem = src.name[: -len(".yaml")]
        lock = env_dir / f"{stem}.lock.yml"
        if not lock.exists():
            continue
        sname, schannels, sdeps = parse_yaml(src)
        lname, lchannels, ldeps = parse_yaml(lock)
        if sname != stem:
            errors.append(f"{src}: name {sname!r} != {stem!r}")
        if lname != stem:
            errors.append(f"{lock}: name {lname!r} != {stem!r}")
        if lchannels != ["conda-forge", "bioconda", "nodefaults"]:
            errors.append(f"{lock}: channels are {lchannels!r}")
        if not ldeps:
            errors.append(f"{lock}: no dependencies")
            continue
        total_deps += len(ldeps)
        direct = []
        for spec in sdeps:
            m = SOURCE_RE.match(spec)
            if not m:
                errors.append(f"{src}: malformed direct pin {spec!r}")
                continue
            ch = m.group(1) or ""
            pkg, ver, build_pat = m.group(2), m.group(3), m.group(4)
            if re.search(r"[<>~^*]", ver):
                errors.append(f"{src}: direct pin is not exact: {spec!r}")
            direct.append((ch, pkg, ver, build_pat))
        seen = {}
        for spec in ldeps:
            m = LOCK_RE.match(spec)
            if not m:
                errors.append(f"{lock}: dependency is not exact channel::name=version=build: {spec!r}")
                continue
            ch, pkg, ver, build = m.groups()
            if pkg in seen:
                errors.append(f"{lock}: duplicate package {pkg} ({seen[pkg]}, {spec})")
            seen[pkg] = spec
        for ch, pkg, ver, build_pat in direct:
            hit = seen.get(pkg)
            if not hit:
                errors.append(f"{lock}: missing direct pin {ch}::{pkg}={ver}")
                continue
            hm = LOCK_RE.match(hit)
            if (not hm or hm.group(3) != ver or (ch and hm.group(1) != ch)
                    or (build_pat and not fnmatch.fnmatchcase(hm.group(4), build_pat))):
                errors.append(
                    f"{lock}: direct pin {ch}::{pkg}={ver}"
                    + (f"={build_pat}" if build_pat else "")
                    + f" resolved to {hit!r}"
                )
        if len(ldeps) <= len(direct):
            errors.append(
                f"{lock}: closure has {len(ldeps)} packages for {len(direct)} direct pins "
                "(no transitive closure shipped)"
            )

    if errors:
        for err in errors:
            print("FAIL:", err, file=sys.stderr)
        return 1
    print(f"env lock audit passed: {len(locks)} closures, {total_deps} exact-pinned packages")
    return 0


if __name__ == "__main__":
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    sys.exit(main(root.resolve()))

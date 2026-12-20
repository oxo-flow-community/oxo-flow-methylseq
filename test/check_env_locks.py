#!/usr/bin/env python3
"""Pin and exact-closure audit for the envs/<stem>.lock.yml lockfiles.

Usage: python3 test/check_env_locks.py [REPO_ROOT] [--solve [STEM ...]]

Checks that:
- every envs/upstream/*.yaml direct-pin source has an
  envs/<stem>.lock.yml;
- main.oxoflow references exactly the runtime lockfiles (never the
  unpinned sources or envs/upstream specs);
- every lock YAML declares channel::name=version=build for every package,
  with no range or unpinned dependency, no duplicate package names, and
  contains every direct upstream pin at the same version/channel/build;
- every lock's package set is EXACTLY equal to the committed conda solve
  manifest (envs/closure-manifest.json): no package may be missing or
  extra, and the manifest's source_sha256 must match the source file (a
  direct-pin change requires re-solving and updating both lock + manifest);
- with --solve, conda is invoked for the selected source specs (all by
  default) as ``conda env create --dry-run --json --platform linux-64``
  with CONDA_OVERRIDE_GLIBC=2.17, and the live solver package set must
  equal the lock + manifest exactly as well.
"""
from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

LOCK_RE = re.compile(
    r"^(conda-forge|bioconda)::([A-Za-z0-9_.+-]+)=([^=]+)=([^=\s]+)$"
)
SOURCE_RE = re.compile(
    r"^(?:(conda-forge|bioconda)::)?([A-Za-z0-9_.+-]+)=([^=\s]+)(?:=(\S+))?$"
)
SOLVE_RE = re.compile(
    r"^([A-Za-z0-9_.-]+)(?:/[^:]+)?::([^=]+)==([^=]+)=(\S+)$"
)
ALLOWED_CHANNELS = {"conda-forge", "bioconda"}
GLIBC_OVERRIDE = "2.17"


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


def exact_set(deps, label, errors):
    """Validate exact channel::name=version=build entries -> {name: spec}."""
    seen = {}
    out = []
    for spec in deps:
        m = LOCK_RE.match(spec)
        if not m:
            errors.append(f"{label}: dependency is not exact channel::name=version=build: {spec!r}")
            continue
        ch, pkg, ver, build = m.groups()
        if pkg in seen:
            errors.append(f"{label}: duplicate package {pkg} ({seen[pkg]}, {spec})")
        seen[pkg] = spec
        out.append(spec)
    return out


def normalize_solve(deps, label, errors):
    """Normalize conda dry-run dependency strings to exact lock format."""
    out = []
    for raw in deps:
        m = SOLVE_RE.match(str(raw))
        if not m:
            errors.append(f"{label}: solver returned malformed dependency {raw!r}")
            continue
        ch, pkg, ver, build = m.groups()
        if ch not in ALLOWED_CHANNELS:
            errors.append(f"{label}: solver selected package from unexpected channel {ch!r}: {raw!r}")
            continue
        out.append(f"{ch}::{pkg}={ver}={build}")
    return sorted(out)


def conda_solve(source: pathlib.Path, timeout: int, errors):
    env = dict(os.environ)
    env["CONDA_OVERRIDE_GLIBC"] = GLIBC_OVERRIDE
    cmd = [
        os.environ.get("CONDA", "conda"),
        "env",
        "create",
        "--dry-run",
        "--json",
        "--platform",
        "linux-64",
        "-f",
        str(source),
    ]
    try:
        proc = subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout, env=env
        )
    except FileNotFoundError:
        errors.append(
            f"{source}: --solve requested but conda was not found on PATH"
        )
        return None
    except subprocess.TimeoutExpired:
        errors.append(f"{source}: conda solve timed out after {timeout}s")
        return None
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip().splitlines()
        errors.append(
            f"{source}: conda solve failed (rc={proc.returncode}): "
            + ((detail[-1] if detail else "")[:300])
        )
        return None
    try:
        payload = json.loads(proc.stdout)
    except json.JSONDecodeError as exc:
        errors.append(f"{source}: conda solve output is not JSON: {exc}")
        return None
    deps = payload.get("dependencies")
    if not deps:
        errors.append(f"{source}: conda solve returned no dependencies")
        return None
    return normalize_solve(deps, f"{source} (conda solve)", errors)


def load_manifest(root: pathlib.Path, errors):
    path = root / "envs" / "closure-manifest.json"
    if not path.exists():
        errors.append(f"missing exact closure manifest {path.relative_to(root)}")
        return None
    try:
        data = json.loads(path.read_text())
    except json.JSONDecodeError as exc:
        errors.append(f"{path.relative_to(root)}: invalid JSON: {exc}")
        return None
    if data.get("schema") != 1:
        errors.append(f"{path.relative_to(root)}: unsupported schema {data.get('schema')!r}")
    if data.get("platform") != "linux-64":
        errors.append(f"{path.relative_to(root)}: platform is {data.get('platform')!r}, not linux-64")
    envs = data.get("envs")
    if not isinstance(envs, dict) or not envs:
        errors.append(f"{path.relative_to(root)}: missing/empty envs mapping")
        return None
    return data


def main(root: pathlib.Path, solve_stems, timeout: int) -> int:
    errors = []
    env_dir = root / "envs"
    source_dir = env_dir / "upstream"
    sources = sorted(source_dir.glob("*.yaml"))
    locks = sorted(env_dir.glob("*.lock.yml"))
    if not sources:
        errors.append("no envs/upstream/*.yaml source specs found")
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

    manifest = load_manifest(root, errors)
    manifest_envs = manifest["envs"] if manifest else {}
    if manifest and set(manifest_envs) != source_stems:
        errors.append(
            "closure manifest envs != sources: "
            f"missing={sorted(source_stems - set(manifest_envs))} "
            f"extra={sorted(set(manifest_envs) - source_stems)}"
        )

    source_bytes = {p.stem: p.read_bytes() for p in sources}
    lock_sets = {}
    lock_direct = {}
    total_deps = 0
    for src in sources:
        stem = src.stem
        lock = env_dir / f"{stem}.lock.yml"
        if not lock.exists():
            continue
        sname, schannels, sdeps = parse_yaml(src)
        lname, lchannels, ldeps = parse_yaml(lock)
        if sname != stem:
            errors.append(f"{src}: name {sname!r} != {stem!r}")
        if lname != stem:
            errors.append(f"{lock}: name {lname!r} != {stem!r}")
        if schannels != ["conda-forge", "bioconda", "nodefaults"]:
            errors.append(f"{src}: channels are {schannels!r}")
        if lchannels != ["conda-forge", "bioconda", "nodefaults"]:
            errors.append(f"{lock}: channels are {lchannels!r}")
        if not ldeps:
            errors.append(f"{lock}: no dependencies")
            continue
        total_deps += len(ldeps)
        exact_lock = exact_set(ldeps, str(lock), errors)
        lock_specs = {LOCK_RE.match(s).group(2): s for s in exact_lock}
        lock_sets[stem] = set(exact_lock)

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
        lock_direct[stem] = [(pkg, ver, build_pat) for _ch, pkg, ver, build_pat in direct]
        for ch, pkg, ver, build_pat in direct:
            hit = lock_specs.get(pkg)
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

        # Exact closure check against the committed conda solve manifest.
        menv = manifest_envs.get(stem)
        if menv is not None:
            expected_source = f"envs/upstream/{src.name}"
            if menv.get("source") != expected_source:
                errors.append(
                    f"closure manifest {stem}: source is {menv.get('source')!r}, "
                    f"expected {expected_source!r}"
                )
            digest = hashlib.sha256(source_bytes[stem]).hexdigest()
            if menv.get("source_sha256") != digest:
                errors.append(
                    f"closure manifest {stem}: source_sha256 does not match "
                    f"{expected_source} (source changed without re-solving)"
                )
            mpkgs = menv.get("packages")
            if not isinstance(mpkgs, list) or not mpkgs:
                errors.append(f"closure manifest {stem}: missing/empty packages list")
            else:
                exact_manifest = exact_set(
                    mpkgs, f"closure manifest {stem}", errors
                )
                mset = set(exact_manifest)
                if len(exact_manifest) <= len(direct):
                    errors.append(
                        f"closure manifest {stem}: {len(exact_manifest)} packages for "
                        f"{len(direct)} direct pins (no transitive closure)"
                    )
                missing = sorted(mset - lock_sets[stem])
                extra = sorted(lock_sets[stem] - mset)
                if missing or extra:
                    errors.append(
                        f"{lock}: closure differs from the conda solve manifest {stem}: "
                        f"missing={missing} extra={extra}"
                    )

    # Optional live conda re-solve: true exact closure against the solver.
    solve_count = 0
    if solve_stems is not None:
        chosen = sorted(source_stems) if not solve_stems else solve_stems
        for stem in chosen:
            if stem not in source_stems:
                errors.append(f"--solve: unknown env stem {stem!r}")
                continue
            src = source_dir / f"{stem}.yaml"
            solved = conda_solve(src, timeout, errors)
            if solved is None:
                continue
            solve_count += 1
            sset = set(solved)
            lset = lock_sets.get(stem)
            if lset is None:
                continue
            if sset != lset:
                errors.append(
                    f"{stem}: live conda solve differs from {stem}.lock.yml: "
                    f"missing={sorted(lset - sset)} extra={sorted(sset - lset)}"
                )
            if manifest is not None and stem in manifest_envs:
                mset = set(manifest_envs[stem].get("packages", []))
                if sset != mset:
                    errors.append(
                        f"{stem}: live conda solve differs from closure manifest: "
                        f"missing={sorted(mset - sset)} extra={sorted(sset - mset)}"
                    )

    if errors:
        for err in errors:
            print("FAIL:", err, file=sys.stderr)
        return 1
    tail = f"; exact match to conda solve manifest ({len(manifest_envs)} envs)"
    if solve_stems is not None:
        tail += f"; live conda solve verified for {solve_count} env(s)"
    print(
        f"env lock audit passed: {len(locks)} closures, {total_deps} exact-pinned packages{tail}"
    )
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", nargs="?", default=".")
    parser.add_argument(
        "--solve",
        nargs="*",
        metavar="STEM",
        default=None,
        help="re-solve these source specs (or all when empty) with conda and compare exactly",
    )
    parser.add_argument("--solve-timeout", type=int, default=600)
    args = parser.parse_args()
    sys.exit(main(pathlib.Path(args.root).resolve(), args.solve, args.solve_timeout))

#!/usr/bin/env python3
"""Drift, plan and execution-evidence checker for the methylseq branch-coverage inventory.

The inventory (test/branch_coverage_inventory.json) is generated from
main.oxoflow and the runtime evidence log written by rendered shells that the
test suite actually executes. This checker recomputes the rule set, `when`
expressions and atoms, the default static gate truth table, and cross-checks
the engine's default dry-run plan and the recorded execution evidence. Any
rule/when/atom/config/metadata/evidence drift fails the suite.

Usage:
  python3 test/check_branch_coverage.py --plan DEFAULT_PLAN --evidence LOG
  python3 test/check_branch_coverage.py --plan ... --evidence ... --write

The default paths are relative to the repository root (the current
directory unless --root is given).
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import sys
from pathlib import PurePosixPath

DEFAULT_WORKFLOW = "main.oxoflow"
DEFAULT_INVENTORY = "test/branch_coverage_inventory.json"

# The 12 distinct rule templates observed in the default host live run
# 4957d7dc (19 instances, exit 0). endedness_guard is added by this PR and is
# default-plan-run but not yet observed on the host.
LIVE_DEFAULT_OBSERVED = [
    "bismark_align",
    "bismark_deduplicate",
    "bismark_genomepreparation",
    "bismark_methylationextractor",
    "bismark_report",
    "bismark_summary",
    "config_guard",
    "multiqc",
    "multiqc_versions",
    "samtools_index",
    "samtools_sort",
    "trimgalore",
]
NEW_DEFAULT_PLAN_ONLY = ["endedness_guard"]

# Extra sample names declared by deterministic fixture variants in the test
# suite (g4_audit_fixes.sh). Combined with the workflow's default samples and
# metadata rows, this is the closed set of known sample names used to validate
# runtime evidence instance ownership.
FIXTURE_SAMPLE_NAMES = ["Ctrl", "Ctrl_2", "S1_extra", "tumor", "tumor_rep2"]


class CheckError(Exception):
    pass


def parse_toml_string(raw: str) -> str:
    raw = raw.strip()
    if raw.startswith('"'):
        return json.loads(raw)
    if raw.startswith("'"):
        return raw[1:-1].replace("''", "'")
    raise CheckError(f"not a quoted TOML string: {raw!r}")


def parse_scalar(raw: str):
    raw = raw.strip()
    if raw.startswith('"'):
        return parse_toml_string(raw)
    if raw.startswith("'"):
        return parse_toml_string(raw)
    if raw == "true":
        return True
    if raw == "false":
        return False
    if re.fullmatch(r"-?\d+", raw):
        return int(raw)
    if re.fullmatch(r"-?\d+\.\d+", raw):
        return float(raw)
    raise CheckError(f"unsupported config scalar: {raw!r}")


def strip_toml_comment(line: str) -> str:
    """Strip a trailing comment outside quotes."""
    out = []
    quote = None
    escaped = False
    for ch in line:
        if quote:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\" and quote == '"':
                escaped = True
            elif ch == quote:
                quote = None
        else:
            if ch in ('"', "'"):
                quote = ch
                out.append(ch)
            elif ch == "#":
                break
            else:
                out.append(ch)
    return "".join(out).rstrip()


def split_rule_blocks(text: str) -> dict[str, str]:
    blocks: dict[str, str] = {}
    for match in re.finditer(r"\[\[rules\]\](.*?)(?=\n\[\[rules\]\]|\Z)", text, re.S):
        block = match.group(1)
        name_match = re.search(r'(?m)^name = "([^"]+)"', block)
        if not name_match:
            continue
        name = name_match.group(1)
        if name in blocks:
            raise CheckError(f"duplicate rule {name!r}")
        blocks[name] = block
    return blocks


def parse_config(text: str) -> dict[str, object]:
    match = re.search(r"(?ms)^\[config\]\n(.*?)(?=^\[)", text + "\n[")
    if not match:
        raise CheckError("no [config] section in workflow")
    config: dict[str, object] = {}
    for raw_line in match.group(1).splitlines():
        line = strip_toml_comment(raw_line).strip()
        if not line or line.startswith("["):
            continue
        m = re.match(r"^([A-Za-z0-9_{}]+)\s*=\s*(.+)$", line)
        if not m:
            raise CheckError(f"cannot parse config line: {raw_line!r}")
        config[m.group(1)] = parse_scalar(m.group(2))
    return config


def parse_workflow_metadata_file(text: str) -> str | None:
    # Only the [workflow] section, before the next top-level table.
    m = re.search(r"(?ms)^\[workflow\]\n(.*?)(?=^\[)", text + "\n[")
    if not m:
        raise CheckError("no [workflow] section in workflow")
    section = m.group(1)
    mm = re.search(r'(?m)^metadata_file\s*=\s*"([^"]+)"\s*$', section)
    return mm.group(1) if mm else None


def parse_default_samples(text: str) -> list[str]:
    groups = []
    for match in re.finditer(r"\[\[sample_groups\]\](.*?)(?=\n\[\[|\Z)", text, re.S):
        block = match.group(1)
        name_m = re.search(r'(?m)^name = "([^"]+)"', block)
        samples_m = re.search(r"(?m)^samples\s*=\s*(\[[^\]]*\])", block)
        if not name_m or not samples_m:
            continue
        samples = json.loads(samples_m.group(1))
        groups.append((name_m.group(1), samples))
    if not groups:
        raise CheckError("no [[sample_groups]] in workflow")
    # The inventory's default plan uses the first (cohort) sample group.
    return list(groups[0][1]), [g[0] for g in groups]


def parse_metadata(path: str) -> dict[str, str]:
    rows: dict[str, str] = {}
    header = None
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.rstrip("\r\n")
            if not line or line.lstrip().startswith("#"):
                continue
            fields = line.split("\t")
            if header is None:
                header = fields
                if "sample" not in header or "endedness" not in header:
                    raise CheckError(f"metadata header lacks sample/endedness: {header}")
                continue
            row = dict(zip(header, fields))
            rows[row["sample"]] = row.get("endedness", "")
    if header is None:
        raise CheckError(f"metadata file {path} has no header")
    return rows


# ---------------------------------------------------------------- when parser


TOKEN_RE = re.compile(
    r"""
    \s*(?:
      (?P<and>&&) |
      (?P<or>\|\|) |
      (?P<eq>==) |
      (?P<ne>!=) |
      (?P<not>!) |
      (?P<lparen>\() |
      (?P<rparen>\)) |
      (?P<meta>\{meta\.[A-Za-z0-9_]+\}) |
      (?P<config>config\.[A-Za-z0-9_]+) |
      (?P<string>'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*") |
      (?P<ident>[A-Za-z_][A-Za-z0-9_]*) |
      (?P<bad>.)
    )
    """,
    re.X,
)


def decode_string(tok: str) -> str:
    if tok.startswith("'"):
        body = tok[1:-1]
        return body.replace("\\'", "'").replace("\\\\", "\\")
    return json.loads(tok)


def tokenize(expr: str):
    tokens = []
    pos = 0
    while pos < len(expr):
        m = TOKEN_RE.match(expr, pos)
        if not m:
            raise CheckError(f"cannot tokenize when expression at {expr[pos:]!r}")
        pos = m.end()
        kind = m.lastgroup
        text = m.group(kind)
        if kind == "bad":
            raise CheckError(f"unexpected character {text!r} in when expression: {expr!r}")
        tokens.append((kind, text))
    return tokens


class WhenParser:
    def __init__(self, expr: str):
        self.expr = expr
        self.tokens = tokenize(expr)
        self.i = 0
        self.atoms: set[str] = set()

    def peek(self):
        return self.tokens[self.i] if self.i < len(self.tokens) else (None, None)

    def take(self, kind=None):
        tok = self.peek()
        if tok[0] is None:
            raise CheckError(f"unexpected end of when expression: {self.expr!r}")
        if kind is not None and tok[0] != kind:
            raise CheckError(f"expected {kind}, got {tok} in {self.expr!r}")
        self.i += 1
        return tok

    def parse(self):
        node = self.parse_or()
        if self.i != len(self.tokens):
            raise CheckError(f"trailing tokens {self.tokens[self.i:]} in {self.expr!r}")
        return node

    def parse_or(self):
        node = self.parse_and()
        while self.peek()[0] == "or":
            self.take()
            node = ("or", node, self.parse_and())
        return node

    def parse_and(self):
        node = self.parse_not()
        while self.peek()[0] == "and":
            self.take()
            node = ("and", node, self.parse_not())
        return node

    def parse_not(self):
        if self.peek()[0] == "not":
            self.take()
            return ("not", self.parse_not())
        return self.parse_primary()

    def parse_primary(self):
        kind, text = self.peek()
        if kind == "lparen":
            self.take()
            node = self.parse_or()
            self.take("rparen")
            return node
        left = self.parse_operand()
        if self.peek()[0] in ("eq", "ne"):
            op = self.take()[0]
            right = self.parse_operand()
            canon = f"{self.canon_operand(left)} { '==' if op == 'eq' else '!=' } {self.canon_operand(right)}"
            self.atoms.add(canon)
            return ("cmp", op, left, right)
        canon = self.canon_operand(left)
        self.atoms.add(canon)
        return ("value", left)

    def parse_operand(self):
        kind, text = self.peek()
        if kind == "config":
            self.take()
            return ("config", text[len("config."):])
        if kind == "meta":
            self.take()
            return ("meta", text[len("{meta."):-1])
        if kind == "string":
            self.take()
            return ("string", decode_string(text))
        if kind == "ident" and text in ("true", "false"):
            self.take()
            return ("bool", text == "true")
        raise CheckError(f"bad operand {text!r} in when expression: {self.expr!r}")

    def canon_operand(self, operand):
        kind, value = operand
        if kind == "config":
            return f"config.{value}"
        if kind == "meta":
            return f"{{meta.{value}}}"
        if kind == "string":
            return json.dumps(value)
        if kind == "bool":
            return "true" if value else "false"
        raise CheckError(f"unknown operand {operand}")


def parse_when(expr: str | None):
    if expr is None:
        return None, []
    if expr.strip() == "true":
        return ("bool", True), ["true"]
    parser = WhenParser(expr)
    ast = parser.parse()
    return ast, sorted(parser.atoms)


def resolve_operand(operand, config, row):
    kind, value = operand
    if kind == "config":
        if value not in config:
            raise CheckError(f"when references unknown config key config.{value}")
        return config[value]
    if kind == "meta":
        if value != "endedness":
            return row.get(value, "")
        return row.get("endedness", "")
    if kind == "string":
        return value
    if kind == "bool":
        return value
    raise CheckError(f"unknown operand kind {kind}")


def eval_when(ast, config, row) -> bool:
    if ast is None:
        return True
    kind = ast[0]
    if kind == "or":
        return eval_when(ast[1], config, row) or eval_when(ast[2], config, row)
    if kind == "and":
        return eval_when(ast[1], config, row) and eval_when(ast[2], config, row)
    if kind == "not":
        return not eval_when(ast[1], config, row)
    if kind == "cmp":
        _, op, left, right = ast
        lv = resolve_operand(left, config, row)
        rv = resolve_operand(right, config, row)
        if op == "eq":
            return lv == rv
        return lv != rv
    if kind == "value":
        val = resolve_operand(ast[1], config, row)
        if isinstance(val, bool):
            return val
        if isinstance(val, str):
            return val != ""
        if isinstance(val, (int, float)):
            return val != 0
        return bool(val)
    if kind == "bool":
        return ast[1]
    raise CheckError(f"unknown AST node {ast}")


def when_string_from_block(block: str) -> str | None:
    m = re.search(r"(?m)^when\s*=\s*(.+)$", block)
    if not m:
        return None
    return parse_toml_string(strip_toml_comment(m.group(1)).strip())


def input_groups_patterns(block: str) -> list[str]:
    if not re.search(r"(?m)^input_groups\s*=", block):
        return []
    return re.findall(r'pattern\s*=\s*"([^"]+)"', block)


def optional_any(block: str) -> bool:
    return re.search(r'(?m)^optional\s*=\s*(?:true|"any"|\'any\')', block) is not None


def uses_per_sample(block: str) -> bool:
    """True when the rule body references {sample} outside a cohort-wide input pattern."""
    singleton_pattern = re.compile(
        r'variables\s*=\s*\{\s*sample\s*=\s*"config\.samples_list"\s*\}'
    )
    for line in block.splitlines():
        if "{sample}" in line and not singleton_pattern.search(line):
            return True
    return False


def input_group_matches(pattern: str, config: dict, samples: list[str], root: str) -> bool:
    if "{unit}" not in pattern and "{sample}" not in pattern:
        # A pattern without sample/unit has no per-sample expansion to match.
        pass
    for sample in samples:
        pat = pattern
        pat = pat.replace("{config.raw_dir}", str(config.get("raw_dir", "")))
        pat = pat.replace("{sample}", sample)
        # Every remaining placeholder is a wildcard.
        pat = re.sub(r"\{[A-Za-z0-9_.]+\}", "*", pat)
        if not os.path.isabs(pat):
            pat = os.path.join(root, pat)
        if glob.glob(pat):
            return True
    return False


def default_metadata_row(rows: dict[str, str], sample: str) -> dict:
    # Only endedness is referenced by rules (swept below); expose the whole
    # row for future placeholders.
    return {"endedness": rows.get(sample, ""), "sample": sample}


def parse_plan(plan_text: str, rule_names: set[str], group_names: list[str]) -> dict:
    """Map template rule -> {instance: state}; state is run/optional/when_false/other."""
    instances: dict[str, dict[str, str]] = {}
    unknown: list[str] = []
    ordered = sorted(rule_names, key=len, reverse=True)
    line_re = re.compile(r"^\s*\d+\.\s+(\S+)\s+\[(run:|skip: [^\]]*\]?)")
    for raw in plan_text.splitlines():
        m = line_re.match(raw)
        if not m:
            continue
        inst = m.group(1)
        raw_state = m.group(2)
        if raw_state.startswith("run:"):
            state = "run"
        elif raw_state.startswith("skip: optional inputs missing"):
            state = "optional"
        elif raw_state.startswith("skip: when condition false"):
            state = "when_false"
        else:
            state = "other"
        template = None
        if inst in rule_names:
            template = inst
        else:
            for rule in ordered:
                for group in group_names:
                    prefix = f"{rule}_{group}_"
                    if inst.startswith(prefix):
                        template = rule
                        break
                if template:
                    break
        if template is None:
            unknown.append(inst)
            continue
        instances.setdefault(template, {})[inst] = state
    if unknown:
        raise CheckError(f"default plan has instances that map to no rule: {unknown[:10]}")
    return instances


def plan_listing_for(instances: dict[str, str]) -> str:
    states = set(instances.values())
    if "run" in states:
        return "run"
    if "optional" in states:
        return "skip_optional"
    if "when_false" in states:
        return "skip_when_false"
    return "absent"


def plan_consistency_errors(model, plan_text: str) -> list[str]:
    """Check one engine plan against the workflow's static default gates.

    Used both for the committed default plan and for variant truth-table
    plans (`--plan-only`). Optional-any rules may legitimately appear as
    [skip: optional inputs missing] on oxo-flow 0.38; that state is treated
    as plan-eligible (the suite executes those shells), matching run.sh's
    ENGINE_OPTIONAL_ANY_SKIP boundary.
    """
    errors: list[str] = []
    instances = parse_plan(plan_text, set(model["rules"]), model["groups"])
    all_default_samples = list(model["samples"])
    seen_eligible: set[str] = set()
    for name in model["order"]:
        r = model["rules"][name]
        execution = r["default"]["execution"]
        observed = instances.get(name, {})
        eligible = [inst for inst, state in observed.items() if state in ("run", "optional")]
        if execution == "run":
            true_samples = r["default"]["when_true_samples"]
            if eligible:
                if any(inst == name for inst in eligible):
                    if len(eligible) != 1:
                        errors.append(f"{name}: singleton rule has extra eligible instances {eligible}")
                    if set(true_samples) != set(all_default_samples):
                        errors.append(
                            f"{name}: singleton runs but static gate is not true for all default samples: {true_samples}"
                        )
                else:
                    got_samples = []
                    for inst in eligible:
                        matched = False
                        for group in model["groups"]:
                            prefix = f"{name}_{group}_"
                            if inst.startswith(prefix):
                                got_samples.append(inst[len(prefix):])
                                matched = True
                                break
                        if not matched:
                            errors.append(f"{name}: cannot extract sample from instance {inst}")
                    if sorted(got_samples) != sorted(true_samples):
                        errors.append(
                            f"{name}: plan eligible samples {sorted(got_samples)} != static true samples {sorted(true_samples)}"
                        )
            else:
                errors.append(f"{name}: rule should run in plan but has no eligible instance")
            seen_eligible.update(eligible)
        elif execution == "input_groups_no_match":
            if eligible:
                errors.append(f"{name}: input_groups-unmatched rule unexpectedly runs: {eligible}")
                seen_eligible.update(eligible)
        elif execution == "when_false":
            if eligible:
                errors.append(f"{name}: plan runs a rule whose static gate is false: {eligible}")
                seen_eligible.update(eligible)
        else:
            errors.append(f"{name}: unknown execution class {execution!r}")
    # Any eligible plan instance not claimed by a run rule is a mismatch too.
    for name, observed in instances.items():
        for inst, state in observed.items():
            if state in ("run", "optional") and inst not in seen_eligible:
                errors.append(f"{inst}: plan-eligible instance is not accounted for")
    return errors


def build_rule_model(root: str, workflow_path: str):
    text = open(workflow_path, encoding="utf-8").read()
    blocks = split_rule_blocks(text)
    config = parse_config(text)
    samples, group_names = parse_default_samples(text)
    metadata_rel = parse_workflow_metadata_file(text)
    if metadata_rel is None:
        raise CheckError("workflow has no active [workflow] metadata_file")
    metadata_path = metadata_rel
    if not os.path.isabs(metadata_path):
        metadata_path = os.path.join(os.path.dirname(os.path.abspath(workflow_path)), metadata_path)
        if not os.path.exists(metadata_path):
            metadata_path = os.path.join(root, metadata_rel)
    rows = parse_metadata(metadata_path)

    rules = {}
    for name, block in blocks.items():
        when_expr = when_string_from_block(block)
        ast, atoms = parse_when(when_expr)
        true_samples, false_samples = [], []
        for sample in samples:
            if eval_when(ast, config, default_metadata_row(rows, sample)):
                true_samples.append(sample)
            else:
                false_samples.append(sample)
        patterns = input_groups_patterns(block)
        has_input_groups = bool(re.search(r"(?m)^input_groups\s*=", block))
        input_group_match = None
        if has_input_groups:
            input_group_match = any(
                input_group_matches(p, config, samples, root) for p in patterns
            )
        if not true_samples:
            execution = "when_false"
        elif has_input_groups and not input_group_match:
            execution = "input_groups_no_match"
        else:
            execution = "run"
        if has_input_groups and any("{sample}" in p for p in patterns):
            instance_kind = "input_groups"
        elif uses_per_sample(block):
            instance_kind = "sample"
        else:
            instance_kind = "singleton"
        rules[name] = {
            "when": when_expr,
            "atoms": atoms,
            "input_groups": has_input_groups,
            "instance_kind": instance_kind,
            "optional_any": optional_any(block),
            "default": {
                "when_true_samples": true_samples,
                "when_false_samples": false_samples,
                "execution": execution,
            },
        }
    return {
        "text": text,
        "blocks": blocks,
        "config": config,
        "samples": samples,
        "groups": group_names,
        "metadata": rows,
        "rules": rules,
        "order": list(blocks.keys()),
    }


def parse_evidence(path: str) -> dict[str, dict]:
    """Parse runtime execution evidence written by rendered rule shells.

    Production shells write four fields (executed, template, instance,
    test_file) or five with an explicit label. Only two labels are valid:
    exact ``production`` (counted as production execution evidence) and
    ``mutant`` or ``mutant:<detail>`` (recorded in the log but excluded from
    production evidence; mutation self-tests set OXO_EVIDENCE_LABEL). Any
    other label (wrong case such as MUTANT, empty, or a typo) is rejected as
    an error instead of being silently counted as production or excluded.
    """
    observed: dict[str, dict[str, set]] = {}
    if not path or not os.path.exists(path):
        return {}
    for lineno, raw in enumerate(
        open(path, encoding="utf-8", errors="replace"), start=1
    ):
        line = raw.rstrip("\n")
        if not line:
            continue
        fields = line.split("\t")
        if len(fields) not in (4, 5) or fields[0] != "executed":
            continue
        _, template, instance, test_file = fields[:4]
        label = fields[4] if len(fields) == 5 else "production"
        if label == "production":
            pass
        elif label == "mutant" or label.startswith("mutant:"):
            continue
        else:
            raise CheckError(
                f"evidence log {path}:{lineno}: unsupported evidence label "
                f"{label!r} for instance {instance!r} "
                "(allowed: 'production', 'mutant', 'mutant:*')"
            )
        entry = observed.setdefault(template, {"test_files": set(), "instances": set()})
        entry["test_files"].add(test_file)
        entry["instances"].add(instance)
    return observed


def evidence_instance_owner(instance: str, rule_names) -> str | None:
    """Return the rule that owns an evidence instance name.

    Instance names are either the singleton rule name or <rule>_<sample>
    (optionally with a <rule>_se_* suffix for SE-gated rules). The longest
    matching rule name wins so fastqc_se_cohort_S3 is owned by fastqc_se,
    not fastqc.
    """
    for name in sorted(rule_names, key=len, reverse=True):
        if instance == name or instance.startswith(name + "_"):
            return name
    return None


def known_sample_names(model) -> list[str]:
    """Closed set of declared sample names used for evidence instance validation."""
    return sorted(
        set(model["samples"])
        | set(model["metadata"])
        | set(FIXTURE_SAMPLE_NAMES)
    )


def allowed_rule_instances(model, name: str) -> set[str]:
    """Build the exact instance names a rule can legitimately emit.

    Singleton/aggregation rules emit only the rule name; input_groups rules
    (cat_fastq) emit <rule>_<sample>; per-sample rules emit
    <rule>_<group>_<sample>. Suffixes must therefore be declared group and
    known sample names, not just an arbitrary string after the rule prefix.
    """
    kind = model["rules"][name]["instance_kind"]
    samples = known_sample_names(model)
    if kind == "singleton":
        return {name}
    if kind == "input_groups":
        return {f"{name}_{sample}" for sample in samples}
    if kind == "sample":
        return {
            f"{name}_{group}_{sample}"
            for group in model["groups"]
            for sample in samples
        }
    raise CheckError(f"unknown instance kind {kind!r} for rule {name!r}")


def validate_evidence_instances(model, evidence) -> list[str]:
    """Validate evidence rule ownership and declared instance shapes."""
    errors: list[str] = []
    rule_names = set(model["rules"])
    allowed_cache: dict[str, set[str]] = {}
    for tmpl in sorted(evidence):
        if tmpl not in rule_names:
            errors.append(f"evidence log names unknown rule {tmpl!r}")
            continue
        allowed = allowed_cache.get(tmpl)
        if allowed is None:
            allowed = allowed_rule_instances(model, tmpl)
            allowed_cache[tmpl] = allowed
        for inst in sorted(evidence[tmpl]["instances"]):
            owner = evidence_instance_owner(inst, rule_names)
            if owner != tmpl:
                if owner is None:
                    errors.append(
                        f"{tmpl}: evidence instance {inst!r} does not match any rule instance name"
                    )
                else:
                    errors.append(
                        f"{tmpl}: evidence instance {inst!r} belongs to rule {owner!r}"
                    )
            elif inst not in allowed:
                errors.append(
                    f"{tmpl}: evidence instance {inst!r} is not a declared instance of rule {tmpl!r}"
                )
    return errors


def compute_summary(model, instances, evidence) -> dict:
    """Recompute the inventory summary aggregates from model/plan/evidence."""
    evidence = evidence or {}
    default_run = sorted(
        n for n, r in model["rules"].items() if r["default"]["execution"] == "run"
    )
    executed_rules = 0
    executed_instances: set[str] = set()
    not_executed = []
    for name in model["order"]:
        obs = evidence.get(name, {"test_files": set(), "instances": set()})
        if obs["instances"]:
            executed_rules += 1
            executed_instances.update(obs["instances"])
        else:
            not_executed.append(name)
    default_executed_instances = sorted(
        inst
        for name in default_run
        for inst, state in instances.get(name, {}).items()
        if state in ("run", "optional")
    )
    listings = {
        name: plan_listing_for(instances.get(name, {})) for name in model["order"]
    }
    return {
        "rules": len(model["order"]),
        "default_plan_run_rules": len(default_run),
        "default_plan_run_instances": len(default_executed_instances),
        "default_execution": {
            "run": sum(
                1 for n in model["order"]
                if model["rules"][n]["default"]["execution"] == "run"
            ),
            "when_false": sum(
                1 for n in model["order"]
                if model["rules"][n]["default"]["execution"] == "when_false"
            ),
            "input_groups_no_match": sum(
                1 for n in model["order"]
                if model["rules"][n]["default"]["execution"] == "input_groups_no_match"
            ),
        },
        "plan_listing": {
            k: sum(1 for n in model["order"] if listings[n] == k)
            for k in ("run", "skip_optional", "skip_when_false", "absent")
        },
        "executed_shell_rules": executed_rules,
        "executed_shell_instances": len(executed_instances),
        "not_executed_shell_rules": sorted(not_executed),
    }


def static_inventory(model) -> dict:
    rules = {}
    for name in model["order"]:
        r = model["rules"][name]
        rules[name] = {
            "when": r["when"],
            "atoms": r["atoms"],
            "input_groups": r["input_groups"],
            "optional_any": r["optional_any"],
            "default": {
                "when_true_samples": r["default"]["when_true_samples"],
                "when_false_samples": r["default"]["when_false_samples"],
                "execution": r["default"]["execution"],
            },
        }
    return rules


def check_inventory(model, inventory, plan_text, evidence, root, write_mode=False):
    errors: list[str] = []
    inv_rules = inventory.get("rules", {})
    expected_static = static_inventory(model)

    # 1. Rule set drift.
    missing = sorted(set(expected_static) - set(inv_rules))
    extra = sorted(set(inv_rules) - set(expected_static))
    if missing:
        errors.append(f"inventory is missing rules: {missing[:12]}")
    if extra:
        errors.append(f"inventory has unknown rules: {extra[:12]}")

    # 2. when/atoms/static-default drift.
    for name in sorted(set(expected_static) & set(inv_rules)):
        exp = expected_static[name]
        inv = inv_rules[name]
        if inv.get("when") != exp["when"]:
            errors.append(f"{name}: when drift (inventory {inv.get('when')!r} != workflow {exp['when']!r})")
        if inv.get("atoms") != exp["atoms"]:
            errors.append(f"{name}: atom drift (inventory {inv.get('atoms')} != workflow {exp['atoms']})")
        for key in ("when_true_samples", "when_false_samples", "execution"):
            inv_def = inv.get("default", {})
            if inv_def.get(key) != exp["default"][key]:
                errors.append(
                    f"{name}: default.{key} drift (inventory {inv_def.get(key)!r} != computed {exp['default'][key]!r})"
                )

    # 3. Plan cross-check.
    instances = parse_plan(plan_text, set(model["rules"]), model["groups"])
    all_default_samples = list(model["samples"])
    for name in model["order"]:
        r = model["rules"][name]
        inv = inv_rules.get(name, {})
        inv_def = inv.get("default", {})
        execution = r["default"]["execution"]
        observed = instances.get(name, {})
        listing = plan_listing_for(observed)
        eligible = [inst for inst, state in observed.items() if state in ("run", "optional")]
        if execution == "run":
            true_samples = r["default"]["when_true_samples"]
            if eligible:
                if any(inst == name for inst in eligible):
                    if len(eligible) != 1:
                        errors.append(f"{name}: singleton rule has extra eligible instances {eligible}")
                    if set(true_samples) != set(all_default_samples):
                        errors.append(
                            f"{name}: singleton runs but static gate is not true for all default samples: {true_samples}"
                        )
                else:
                    got_samples = []
                    for inst in eligible:
                        matched = False
                        for group in model["groups"]:
                            prefix = f"{name}_{group}_"
                            if inst.startswith(prefix):
                                got_samples.append(inst[len(prefix):])
                                matched = True
                                break
                        if not matched:
                            errors.append(f"{name}: cannot extract sample from instance {inst}")
                    if sorted(got_samples) != sorted(true_samples):
                        errors.append(
                            f"{name}: plan eligible samples {sorted(got_samples)} != static true samples {sorted(true_samples)}"
                        )
            elif listing == "skip_optional":
                if not r["optional_any"]:
                    errors.append(f"{name}: plan skips optional but rule is not optional")
            else:
                errors.append(f"{name}: rule should run in default plan but is {listing}")
            expected_listing = inv.get("plan_listing")
            if write_mode:
                pass
            elif expected_listing not in ("run", "skip_optional"):
                errors.append(f"{name}: inventory plan_listing {expected_listing!r} contradicts execution=run")
            elif expected_listing == "run" and listing not in ("run", "skip_optional"):
                errors.append(f"{name}: plan listing {listing!r} contradicts inventory run")
            elif expected_listing == "skip_optional" and listing != "skip_optional":
                errors.append(f"{name}: plan listing {listing!r} contradicts inventory skip_optional")
            elif expected_listing == "skip_optional" and not r["optional_any"]:
                errors.append(f"{name}: inventory plan_listing=skip_optional on non-optional rule")
        elif execution == "when_false":
            if eligible:
                errors.append(f"{name}: plan runs a rule whose default static gate is false: {eligible}")
            expected_listing = inv.get("plan_listing")
            if write_mode:
                pass
            elif expected_listing not in ("skip_when_false", "absent"):
                errors.append(
                    f"{name}: inventory plan_listing {expected_listing!r} contradicts execution=when_false"
                )
            elif expected_listing == "skip_when_false" and listing not in ("skip_when_false", "absent"):
                errors.append(f"{name}: plan listing {listing!r} contradicts inventory skip_when_false")
            elif expected_listing == "absent" and listing not in ("absent", "skip_when_false"):
                errors.append(f"{name}: plan listing {listing!r} contradicts inventory absent")
        elif execution == "input_groups_no_match":
            if eligible:
                errors.append(f"{name}: input_groups-unmatched rule unexpectedly runs: {eligible}")
            if inv.get("plan_listing") not in ("absent", "skip_when_false") and not write_mode:
                errors.append(
                    f"{name}: inventory plan_listing {inv.get('plan_listing')!r} contradicts input_groups_no_match"
                )
            if listing not in ("absent", "skip_when_false"):
                errors.append(f"{name}: plan listing {listing!r} contradicts input_groups_no_match")
        else:
            errors.append(f"{name}: unknown execution class {execution!r}")

    # 4. Evidence cross-check (runtime execution log).
    evidence = evidence or {}
    errors.extend(validate_evidence_instances(model, evidence))
    if not write_mode:
        expected_samples = known_sample_names(model)
        if inventory.get("known_sample_names") != expected_samples:
            errors.append(
                "known_sample_names drift "
                f"(inventory {inventory.get('known_sample_names')!r} != expected {expected_samples!r})"
            )
        expected_summary = compute_summary(model, instances, evidence)
        inv_summary = inventory.get("summary", {})
        for key in (
            "rules",
            "default_plan_run_rules",
            "default_plan_run_instances",
            "default_execution",
            "plan_listing",
            "executed_shell_rules",
            "executed_shell_instances",
            "not_executed_shell_rules",
        ):
            if inv_summary.get(key) != expected_summary[key]:
                errors.append(
                    f"summary.{key} drift (inventory {inv_summary.get(key)!r} != observed {expected_summary[key]!r})"
                )
    for name in model["order"]:
        inv = inv_rules.get(name, {})
        inv_ev = inv.get("evidence", {})
        obs = evidence.get(name, {"test_files": set(), "instances": set()})
        obs_files = sorted(obs["test_files"])
        obs_instances = sorted(obs["instances"])
        if write_mode:
            continue
        if sorted(inv_ev.get("test_files", [])) != obs_files:
            errors.append(
                f"{name}: evidence test_files drift (inventory {inv_ev.get('test_files')} != observed {obs_files})"
            )
        if sorted(inv_ev.get("instances", [])) != obs_instances:
            errors.append(
                f"{name}: evidence instances drift (inventory {inv_ev.get('instances')} != observed {obs_instances})"
            )

    # 5. Live-default observed list sanity (the 12 rules of host run 4957d7dc
    #    plus the new guard added by this PR).
    live = inventory.get("live_default_run", {})
    if not write_mode:
        obs_live = live.get("observed_rules_4957d7dc", [])
        if sorted(obs_live) != sorted(LIVE_DEFAULT_OBSERVED):
            errors.append(f"inventory live_default_run observed list drifted: {obs_live}")
        default_run_rules = sorted(
            n for n, r in model["rules"].items() if r["default"]["execution"] == "run"
        )
        expected_plan_only = sorted(set(default_run_rules) - set(LIVE_DEFAULT_OBSERVED))
        if sorted(live.get("new_default_plan_rules", [])) != expected_plan_only:
            errors.append(
                f"inventory live_default_run new_default_plan_rules {live.get('new_default_plan_rules')} "
                f"!= expected {expected_plan_only}"
            )
        if sorted(set(LIVE_DEFAULT_OBSERVED) | set(expected_plan_only)) != default_run_rules:
            errors.append(
                "live_default_run observed + new rules do not equal the default-plan execution rules"
            )
    return errors


def build_inventory(model, plan_text, evidence):
    inv_rules = static_inventory(model)
    instances = parse_plan(plan_text, set(model["rules"]), model["groups"])
    evidence = evidence or {}
    for name in model["order"]:
        r = inv_rules[name]
        r["plan_listing"] = plan_listing_for(instances.get(name, {}))
        obs = evidence.get(name, {"test_files": set(), "instances": set()})
        r["evidence"] = {
            "test_files": sorted(obs["test_files"]),
            "instances": sorted(obs["instances"]),
        }
    default_run = sorted(
        n for n, r in model["rules"].items() if r["default"]["execution"] == "run"
    )
    live_observed = sorted(LIVE_DEFAULT_OBSERVED)
    new_plan_only = sorted(set(default_run) - set(live_observed))
    summary = compute_summary(model, instances, evidence)
    return {
        "schema_version": 1,
        "workflow": "oxo-flow-methylseq",
        "upstream_reference": {
            "source": "nf-core/methylseq",
            "tag": "5.0.0",
            "commit": "46c8b0a474ec379d4bd6b20d7f496c7d32455cc5",
        },
        "generated_by": "python3 test/check_branch_coverage.py --write",
        "known_sample_names": known_sample_names(model),
        "notes": [
            "when/atoms/default truth table computed from main.oxoflow + metadata/samples.tsv (default cohort samples).",
            "plan_listing is the observed engine dry-run default-plan state (oxo-flow 0.38.1; optional-skip accepted as run boundary on newer engines).",
            "evidence is compiled from the runtime marker written by rendered shells when the test suite executes them; shells merely rendered and grepped are not counted; mutant-labeled runs are excluded. The marker records that the rendered shell body ran to its end (or reached its explicit final exit), not that the rule succeeded; expected-failure/fail-closed runs therefore also contribute evidence, and tests assert the expected pass/fail outcome separately.",
            "evidence instance names must match the rule's declared shape (singleton rule name, <rule>_<sample> for input_groups, or <rule>_<group>_<sample> for per-sample rules) with group and sample from known_sample_names; arbitrary suffixes after a rule prefix are rejected. Validation is closed-set shape/sample-set validation, not plan/provenance authentication: a fabricated line with a real rule and known sample in a valid shape (e.g. fastqc_se_cohort_S1) is accepted when the evidence log, inventory instances and summary counts agree.",
            "evidence lines may carry a fifth label field: exact production is counted, mutant/mutant:* is excluded for audit, and any other label is rejected as an error.",
            "known_sample_names is the closed set of default sample_groups entries, active metadata rows, and deterministic test fixture variant samples (Ctrl, Ctrl_2, S1_extra, tumor, tumor_rep2).",
        ],
        "live_default_run": {
            "observed_rules_4957d7dc": live_observed,
            "observed_instances": 19,
            "observed_failures": 0,
            "new_default_plan_rules": new_plan_only,
            "note": "4957d7dc is the last host live run at base; endedness_guard is added by this PR and runs in the default plan (2 instances), pending the next host live run after merge.",
        },
        "summary": summary,
        "rules": {name: inv_rules[name] for name in model["order"]},
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=".")
    parser.add_argument("--workflow", default=DEFAULT_WORKFLOW)
    parser.add_argument("--inventory", default=DEFAULT_INVENTORY)
    parser.add_argument("--plan", required=True)
    parser.add_argument("--evidence", default="")
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--plan-only", action="store_true",
                        help="validate only the static gate model against the plan (truth-table mode)")
    args = parser.parse_args(argv)
    root = os.path.abspath(args.root)
    workflow_path = args.workflow if os.path.isabs(args.workflow) else os.path.join(root, args.workflow)
    inventory_path = args.inventory if os.path.isabs(args.inventory) else os.path.join(root, args.inventory)
    try:
        model = build_rule_model(root, workflow_path)
        plan_text = open(args.plan, encoding="utf-8", errors="replace").read()
        if args.plan_only:
            errors = plan_consistency_errors(model, plan_text)
            if errors:
                for e in errors[:80]:
                    print(f"FAIL: {e}", file=sys.stderr)
                if len(errors) > 80:
                    print(f"FAIL: ... and {len(errors) - 80} more", file=sys.stderr)
                return 1
            eligible = sum(
                1
                for observed in parse_plan(plan_text, set(model["rules"]), model["groups"]).values()
                for state in observed.values()
                if state in ("run", "optional")
            )
            print(f"plan matches static truth table: {len(model['rules'])} rules, {eligible} eligible instances")
            return 0
        if not args.evidence and not args.write:
            raise CheckError("--evidence is required unless --plan-only or --write is used")
        evidence = parse_evidence(args.evidence) if args.evidence else {}
        if args.write:
            ev_errors = validate_evidence_instances(model, evidence)
            if ev_errors:
                for e in ev_errors[:80]:
                    print(f"FAIL: {e}", file=sys.stderr)
                return 1
            inventory = build_inventory(model, plan_text, evidence)
            os.makedirs(os.path.dirname(inventory_path), exist_ok=True)
            with open(inventory_path, "w", encoding="utf-8") as fh:
                json.dump(inventory, fh, indent=2, sort_keys=False)
                fh.write("\n")
            print(
                f"wrote {inventory_path}: {inventory['summary']['rules']} rules, "
                f"{inventory['summary']['executed_shell_rules']} executed-shell rules, "
                f"{inventory['summary']['default_plan_run_rules']} default-plan-run rules"
            )
            return 0
        inventory = json.load(open(inventory_path, encoding="utf-8"))
        errors = check_inventory(model, inventory, plan_text, evidence, root, write_mode=False)
        if errors:
            for e in errors[:80]:
                print(f"FAIL: {e}", file=sys.stderr)
            if len(errors) > 80:
                print(f"FAIL: ... and {len(errors) - 80} more", file=sys.stderr)
            return 1
        s = inventory["summary"]
        print(
            "branch coverage inventory OK: "
            f"{s['rules']} rules, default plan run {s['default_plan_run_rules']} rules/{s['default_plan_run_instances']} instances, "
            f"executed-shell {s['executed_shell_rules']} rules/{s['executed_shell_instances']} instances, "
            f"not executed-shell {len(s['not_executed_shell_rules'])} rules"
        )
        return 0
    except CheckError as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

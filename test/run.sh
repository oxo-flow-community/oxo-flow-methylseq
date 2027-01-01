#!/usr/bin/env bash
# Acceptance test for oxo-flow-methylseq port.
# Usage: ./test/run.sh            (uses ./main.oxoflow)
set -euo pipefail
cd "$(dirname "$0")/.."
OXO=${OXO:-oxo-flow}
REPO_ROOT=$PWD

# The suite asserts `[run` plan states, but oxo-flow's freshness gate skips a
# rule when its complete output set already exists on disk. results/ is
# gitignored, so leftovers from a previous live run silently flip those
# assertions on re-runs (CI-fresh clones are unaffected) — start every suite
# from a clean slate, preserving any pre-existing user outputs first.
source test/lib_preserve.sh
TMPDIR_TEST=""
cleanup_on_exit() {
    local rc=$?
    local restore_rc=0
    local temp_rc=0
    if ! rm -f .phase2-*.oxoflow .phase3-*.oxoflow .g4-*.oxoflow .se-tmp.oxoflow 2>/dev/null; then
        echo "ERROR: test/run.sh cleanup could not remove temporary workflow copies" >&2
        temp_rc=1
    fi
    if [ -n "${TMPDIR_TEST:-}" ]; then
        if ! rm -rf -- "$TMPDIR_TEST"; then
            echo "ERROR: test/run.sh cleanup could not remove temporary directory: $TMPDIR_TEST" >&2
            temp_rc=1
        fi
    fi
    restore_outputs || restore_rc=$?
    if [ "$restore_rc" -ne 0 ]; then
        echo "ERROR: test/run.sh cleanup could not restore all pre-existing outputs (restore rc=$restore_rc); backup retained" >&2
        if [ "$rc" -eq 0 ]; then
            rc="$restore_rc"
        fi
    elif [ "$temp_rc" -ne 0 ] && [ "$rc" -eq 0 ]; then
        rc=1
    fi
    exit "$rc"
}
trap cleanup_on_exit EXIT
preserve_outputs results .oxo-flow logs refs
echo "==> Output preservation safety checks"
bash test/preserve_outputs_test.sh
rm -rf results .oxo-flow logs refs
if ! TMPDIR_TEST=$(mktemp -d "${TMPDIR:-/tmp}/oxo-methylseq-test.XXXXXX"); then
    echo "ERROR: test/run.sh could not create a temporary test directory" >&2
    exit 1
fi
# Runtime execution evidence: rendered rule shells append one line here only
# when the test suite actually executes them to their end (or explicit final
# exit). The marker records execution, not success; expected-failure and
# fail-closed probes also contribute evidence while their tests assert the
# expected pass/fail outcome separately. The inventory checker
# (test/check_branch_coverage.py) compares this log with the committed
# test/branch_coverage_inventory.json, so merely rendering or grepping a shell
# never counts as executed.
OXO_EVIDENCE_TEST="test/run.sh"
OXO_EVIDENCE_LOG="$TMPDIR_TEST/executed-shells.log"
export OXO_EVIDENCE_TEST OXO_EVIDENCE_LOG
: > "$OXO_EVIDENCE_LOG"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# Engine capability probe: oxo-flow 0.38 evaluates optional="any" inputs at
# plan time against files already on disk, so a rule whose candidates are all
# produced by in-plan rules is reported [skip: optional inputs missing] in
# dry-run even though execution-time re-evaluation runs it (oxo-flow #1667).
# Detect that behavior once; positive plan assertions below accept the
# optional-missing state only for declared optional rules (optional="any"
# or optional = true) and print each accepted state. Executed shell tests
# (test/audit_2026_12_22_optional_any.sh and the existing audit suites) cover
# those branches deterministically.
# Negative assertions reject the optional-missing state as well as [run:] so a
# wrongly enabled gate cannot hide behind the engine boundary.
ENGINE_OPTIONAL_ANY_SKIP=0
OPTIONAL_ANY_RULES=$(python3 - <<'PY'
import re
text = open("main.oxoflow", encoding="utf-8").read()
names = []
for match in re.finditer(r"\[\[rules\]\](.*?)(?=\n\[\[rules\]\]|\Z)", text, re.S):
    block = match.group(1)
    name = re.search(r'name = "([^"]+)"', block)
    if name and re.search(r'^optional\s*=\s*(?:true|"any")\s*$', block, re.M):
        names.append(name.group(1))
print(" ".join(names))
PY
)
OPTIONAL_PROBE_DIR="$TMPDIR_TEST/optional-any-probe"
mkdir -p "$OPTIONAL_PROBE_DIR"
cat > "$OPTIONAL_PROBE_DIR/probe.oxoflow" <<'EOF'
[workflow]
name = "optional_probe"
[[sample_groups]]
name = "cohort"
samples = ["S1"]
[[rules]]
name = "producer"
output = ["out/a.txt", "out/b.txt"]
shell = "mkdir -p out; echo ok > out/a.txt; echo ok > out/b.txt"
[[rules]]
name = "consumer"
input = ["out/a.txt", "out/b.txt"]
optional = "any"
output = ["out/c.txt"]
shell = "cp {input[0]} {output[0]}"
EOF
if "$OXO" dry-run "$OPTIONAL_PROBE_DIR/probe.oxoflow" > "$OPTIONAL_PROBE_DIR/plan.txt" 2>&1 \
    && grep -q 'consumer .*\[skip: optional inputs missing\]' "$OPTIONAL_PROBE_DIR/plan.txt"; then
    ENGINE_OPTIONAL_ANY_SKIP=1
    echo "note: engine skips in-plan optional-any inputs at plan time (oxo-flow #1667); plan assertions accept that state only for optional-any rules and executed shell tests cover the branches"
fi

is_optional_any_rule() {
    case " $OPTIONAL_ANY_RULES " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

plan_rule_state() {
    # plan_rule_state <plan-file> <rule> <state-prefix-after-[>
    grep -qE "^[[:space:]]*[0-9]+\. ${2}(_cohort_[^[:space:]]+)?[[:space:]]+\[${3}" "$1"
}

OPTIONAL_SKIP_NOTED=" "
note_optional_skip() {
    case "$OPTIONAL_SKIP_NOTED" in
        *" $1 "*) return 0 ;;
    esac
    OPTIONAL_SKIP_NOTED="$OPTIONAL_SKIP_NOTED$1 "
    echo "  note: $1 planned [skip: optional inputs missing] (oxo-flow #1667 boundary; executed shell tests cover the branch)" >&2
}

plan_rule_ran_or_optional_boundary() {
    local file=$1 rule=$2
    if plan_rule_state "$file" "$rule" "run:"; then
        return 0
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] \
        && is_optional_any_rule "$rule" \
        && plan_rule_state "$file" "$rule" "skip: optional inputs missing\]"; then
        note_optional_skip "$rule"
        return 0
    fi
    return 1
}

plan_section() {
    # plan_section <plan-file> <rule> <trailing-lines> <out>
    local file=$1 rule=$2 lines=$3 out=$4
    : > "$out"
    if plan_rule_state "$file" "$rule" "run:"; then
        grep -A "$lines" -E "^[[:space:]]*[0-9]+\. ${rule}(_cohort_[^[:space:]]+)?[[:space:]]+\[run:" "$file" > "$out"
        return 0
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] \
        && is_optional_any_rule "$rule" \
        && plan_rule_state "$file" "$rule" "skip: optional inputs missing\]"; then
        note_optional_skip "$rule"
        grep -A "$lines" -E "^[[:space:]]*[0-9]+\. ${rule}(_cohort_[^[:space:]]+)?[[:space:]]+\[skip: optional inputs missing\]" "$file" > "$out"
        return 0
    fi
    return 0
}

# Extract a rule's expanded debug shell plus the [rules.envvars] exports the
# engine prepends at execution time. The engine renders envvars as
# `export KEY='value'` (single-quote escaping), not in the debug shell text,
# so the test harness supplies the same exports from the debug Envvars line.
render_debug_shell() {
    # render_debug_shell <debug-output-file> <out> <all|instance> [target] [template]
    python3 - "$@" <<'PY'
import re
import sys

debug_path, out_path, mode = sys.argv[1], sys.argv[2], sys.argv[3]
target = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] != "" else None
template = sys.argv[5] if len(sys.argv) > 5 else (target or "")
text = open(debug_path, encoding="utf-8", errors="replace", newline="").read()
lines = text.split('\n')
header_re = re.compile(r"^── Rule: (.+) ──$")
rule_blocks = []
cur_name = None
cur_lines = []
for line in lines:
    m = header_re.match(line)
    if m:
        if cur_name is not None:
            rule_blocks.append((cur_name, cur_lines))
        cur_name = m.group(1)
        cur_lines = []
    elif cur_name is not None:
        cur_lines.append(line)
if cur_name is not None:
    rule_blocks.append((cur_name, cur_lines))


def parse_rust_string(s, i):
    # s[i] == '"'; parse a Rust debug-escaped string and return (value, next_i)
    assert s[i] == '"'
    i += 1
    out = []
    while i < len(s):
        c = s[i]
        if c == '"':
            return ''.join(out), i + 1
        if c == '\\':
            i += 1
            if i >= len(s):
                break
            e = s[i]
            if e == 'n':
                out.append('\n'); i += 1
            elif e == 'r':
                out.append('\r'); i += 1
            elif e == 't':
                out.append('\t'); i += 1
            elif e == '0':
                out.append('\0'); i += 1
            elif e == '\\':
                out.append('\\'); i += 1
            elif e == '"':
                out.append('"'); i += 1
            elif e == "'":
                out.append("'"); i += 1
            elif e == 'x' and i + 2 < len(s):
                out.append(chr(int(s[i + 1:i + 3], 16))); i += 3
            elif e == 'u' and i + 1 < len(s) and s[i + 1] == '{':
                j = s.index('}', i + 2)
                out.append(chr(int(s[i + 2:j], 16))); i = j + 1
            else:
                out.append(e); i += 1
        else:
            out.append(c); i += 1
    raise ValueError("unterminated Rust string")


def parse_env_line(line):
    idx = line.find('{')
    if idx < 0:
        return {}
    s = line[idx:]
    env = {}
    i = 1
    while i < len(s):
        while i < len(s) and s[i] in ' ,\t':
            i += 1
        if i >= len(s) or s[i] == '}':
            break
        if s[i] != '"':
            raise ValueError(f"bad envvars line: {line!r}")
        key, i = parse_rust_string(s, i)
        while i < len(s) and s[i] in ' :\t':
            i += 1
        if i >= len(s) or s[i] != '"':
            raise ValueError(f"bad envvars line: {line!r}")
        val, i = parse_rust_string(s, i)
        env[key] = val
    return env


def shell_of(block_lines):
    shell_lines = []
    env = {}
    in_shell = False
    for line in block_lines:
        if line.startswith('  Envvars: '):
            env = parse_env_line(line)
            continue
        m = re.match(r'^  Shell \(expanded\): ?(.*)$', line)
        if m and not in_shell:
            in_shell = True
            if m.group(1) != '':
                shell_lines.append(m.group(1))
            continue
        if in_shell:
            if re.match(r'^  (Description|Outputs|Dependencies): ', line):
                in_shell = False
                continue
            shell_lines.append(line)
    return env, '\n'.join(shell_lines)


def quote_env(v):
    return "'" + v.replace("'", "'\\''") + "'"


def shell_quote(v):
    return "'" + v.replace("'", "'\\''") + "'"


def with_evidence_marker(shell, instance, template):
    # Append the runtime marker at the end of the shell body so it is only
    # reached by a shell that actually ran to its end. Preserve the body's
    # exit status: several rules intentionally have no `set -e` and rely on
    # their final command's status, so a bare trailing printf would mask
    # failures. Explicit final `exit 0` / `exit N` statements (e.g.
    # config_guard and the fail-fast error rules) get the marker just before
    # the exit. The marker records that execution reached the end (or the
    # explicit final exit), not that the rule succeeded: a shell without a
    # top-level final exit whose last command failed still emits the marker
    # (the process rc is preserved), and expected-failure/fail-closed probes
    # rely on this. Tests assert the expected pass/fail outcome separately.
    marker = (
        "printf 'executed\\t%s\\t%s\\t%s\\t%s\\n' "
        f"{shell_quote(template)} {shell_quote(instance)} "
        "\"${OXO_EVIDENCE_TEST:-unknown}\" \"${OXO_EVIDENCE_LABEL:-production}\" "
        ">> \"${OXO_EVIDENCE_LOG:-/dev/null}\""
    )
    lines = shell.rstrip('\n').split('\n')
    if lines and re.match(r'^exit\s+[0-9]+$', lines[-1].strip()):
        lines = lines[:-1] + [marker, lines[-1]]
    else:
        lines = lines + ['__oxo_evidence_rc=$?', marker, '(exit "$__oxo_evidence_rc")']
    return '\n'.join(lines)


def emit(env, shells, strip_comments):
    out = []
    if env:
        for k in sorted(env):
            out.append(f"export {k}={quote_env(env[k])}")
    for instance, shell in shells:
        if strip_comments:
            shell = '\n'.join(
                l for l in shell.split('\n') if not l.lstrip().startswith('#')
            )
        out.append(with_evidence_marker(shell, instance, template))
    open(out_path, 'w', encoding='utf-8', newline='').write('\n'.join(out) + ('\n' if out else ''))


if mode == 'all':
    shells = []
    env = {}
    for _name, blk in rule_blocks:
        e, sh = shell_of(blk)
        if sh and not env:
            env = e
        if sh:
            shells.append((_name, sh))
    emit(env, shells, True)
elif mode == 'instance':
    for name, blk in rule_blocks:
        if name == target:
            e, sh = shell_of(blk)
            emit(e, [(name, sh)] if sh else [], False)
            break
    else:
        raise SystemExit(f"rule instance {target!r} not found in debug output")
else:
    raise SystemExit(f"unknown mode {mode!r}")
PY
}

# Expanded shell for one rule (all instances), comments stripped so assertions
# match executable flags rather than explanatory comments.
expanded_to() {
    local workflow=${2:-main.oxoflow}
    local out=$3
    local dbg
    dbg=$(mktemp "${TMPDIR:-/tmp}/oxo-debug.XXXXXX")
    "$OXO" debug "$workflow" -r "$1" > "$dbg" 2>&1
    render_debug_shell "$dbg" "$out" all "" "$1"
    rm -f "$dbg"
}

# Expanded shell for one rule instance (e.g. bob_cohort_S1), comments kept so
# block markers can be sliced out (LOW 11).
expanded_instance() {
    local rule=$1 inst=$2 workflow=$3 out=$4
    local dbg
    dbg=$(mktemp "${TMPDIR:-/tmp}/oxo-debug.XXXXXX")
    "$OXO" debug "$workflow" -r "$rule" > "$dbg" 2>&1
    render_debug_shell "$dbg" "$out" instance "$inst" "$rule"
    rm -f "$dbg"
}

make_stub() {
    mkdir -p "$(dirname "$1")"
    cat > "$1"
    chmod +x "$1"
}

assert_runs() {
    # A rule may be a singleton (no {sample}) or a cohort instance.
    plan_rule_ran_or_optional_boundary "$1" "$2" || fail "$3"
}

echo "==> validate"
"$OXO" validate main.oxoflow

echo "==> lint (warnings are acceptable, errors are not)"
"$OXO" lint main.oxoflow

echo "==> tool pins match nf-core/methylseq 5.0.0"
grep -q 'bioconda::bismark=3.6.0' envs/upstream/bismark.yaml envs/upstream/bismark_genomeprep.yaml \
    || fail "Bismark is not pinned to 3.6.0"
grep -q 'bioconda::trim-galore=2.7.0' envs/upstream/trimgalore.yaml \
    || fail "Trim Galore is not pinned to 2.7.0"
if grep -q 'trim-galore=0.6.10\|cutadapt=4.9\|pigz=2.8' envs/upstream/trimgalore.yaml; then
    fail "Trim Galore 2.7.0 env still carries the 0.6.10 cutadapt/pigz pins"
fi
grep -q 'bioconda::samtools=1.25' envs/upstream/samtools.yaml envs/upstream/samtools_faidx.yaml \
    || fail "samtools is not pinned to 1.25"
grep -q 'bioconda::samtools=1.22.1' envs/upstream/bwa.yaml \
    || fail "the BWA-MEM env must keep the upstream 1.22.1 samtools pin"
grep -q 'bioconda::picard=3.5.0' envs/upstream/picard.yaml \
    || fail "markduplicates/addorreplacereadgroups Picard is not pinned to 3.5.0"
grep -q 'bioconda::picard=3.4.0' envs/upstream/picard_targeted.yaml \
    || fail "targeted Picard rules are not pinned to the upstream 3.4.0"
grep -A1 'PICARD_MARKDUPLICATES:' main.oxoflow | grep -q 'picard: 3.5.0' \
    || fail "software-versions file does not report Picard 3.5.0 for MarkDuplicates"
grep -A1 'PICARD_COLLECTHSMETRICS:' main.oxoflow | grep -q 'picard: 3.4.0' \
    || fail "software-versions file does not report Picard 3.4.0 for CollectHsMetrics"
grep -q 'bioconda::multiqc=1.35' envs/upstream/multiqc.yaml \
    || fail "MultiQC is not pinned to 1.35"
grep -q 'bioconda::bwameth=0.2.10' envs/upstream/bwameth.yaml \
    || fail "bwameth is not pinned to 0.2.10"
grep -q '"tag": "5.0.0"' metadata.json \
    || fail "metadata.json source tag is not 5.0.0"
grep -q '"sha": "46c8b0a474ec379d4bd6b20d7f496c7d32455cc5"' metadata.json \
    || fail "metadata.json source sha is not the 5.0.0 tag"
python3 - <<'PY' || fail "metadata scope does not equal the actual rule names / rule_count"
import json, re, sys
meta = json.load(open("metadata.json"))
text = open("main.oxoflow").read()
# Only [[rules]] blocks define rules; metadata_schema columns also use name =.
rules = []
for block in re.split(r'(?m)^\[\[rules\]\]$', text)[1:]:
    m = re.search(r'(?m)^name = "([^"]+)"$', block)
    if m:
        rules.append(m.group(1))
if sorted(meta["scope"]) != sorted(rules):
    missing = sorted(set(rules) - set(meta["scope"]))
    extra = sorted(set(meta["scope"]) - set(rules))
    print("scope missing:", missing, "scope extra:", extra, file=sys.stderr)
    sys.exit(1)
if meta["rule_count"] != len(rules):
    print("rule_count", meta["rule_count"], "!= actual", len(rules), file=sys.stderr)
    sys.exit(1)
PY
grep -q 'bioconda::bwa-mem3=0.18.0' envs/upstream/bwamem3.yaml envs/upstream/bwamem3_index.yaml envs/upstream/bismark.yaml \
    || fail "bwa-mem3 is not pinned to 0.18.0"
grep -q 'bioconda::dupblaster=0.3.1' envs/upstream/dupblaster.yaml \
    || fail "dupblaster is not pinned to 0.3.1"
grep -q 'bioconda::fg-mako=0.1.8' envs/upstream/mako.yaml \
    || fail "mako is not pinned to 0.1.8"
grep -q 'bioconda::rastair=2.2.0' envs/upstream/rastair2.yaml \
    || fail "rastair 2 is not pinned to 2.2.0"
grep -q 'bioconda::bcftools=1.25' envs/upstream/bcftools.yaml \
    || fail "bcftools is not pinned to 1.25"
grep -q 'conda-forge::gawk=5.3.1' envs/upstream/methylation_summary.yaml \
    || fail "the rastair2 summary gawk is not pinned to 5.3.1"
grep -q 'bioconda::riker=0.5.0' envs/upstream/riker.yaml \
    || fail "riker is not pinned to 0.5.0"
grep -q 'bioconda::methurator=2.2.0' envs/upstream/methurator.yaml \
    || fail "methurator is not pinned to 2.2.0"
grep -q 'bioconda::methylsieve=0.3.0' envs/upstream/methylsieve.yaml \
    || fail "methylsieve is not pinned to 0.3.0"
grep -q 'bioconda::samtools=1.25' envs/upstream/methylsieve.yaml \
    || fail "the methylsieve region env does not pin samtools 1.25"
grep -q 'bioconda::fgumi=0.9.0' envs/upstream/fgumi.yaml envs/upstream/fgumi_runall.yaml \
    || fail "fgumi is not pinned to 0.9.0"
grep -q 'bioconda::bwa-mem3=0.18.0' envs/upstream/fgumi_runall.yaml \
    || fail "the fgumi runall env does not pin bwa-mem3 0.18.0"
grep -q 'conda-forge::gzip=1.14' envs/upstream/fgumi.yaml \
    || fail "the fgumi fastq gzip is not pinned to 1.14"
for entry in BWAMEM3_INDEX BWAMEM3_MEM DUPBLASTER MAKO RASTAIR2_MBIAS RASTAIR2_CALL RASTAIR2_SUMMARY BCFTOOLS_STATS \
    RIKER_MULTI METHURATOR_GTESTIMATOR METHYLSIEVE FGUMI_RUNALL FGUMI_DEDUP METHYLATION_SUMMARY; do
    grep -q "^$entry:" main.oxoflow || fail "software-versions file has no $entry entry"
done

echo "==> README Markdown table guard"
python3 test/check_markdown_tables.py README.md || fail "README Markdown tables are malformed"

echo "==> dry-run with default config"
# oxo-flow v0.11.0 prints the plan to stderr; capture both streams
"$OXO" dry-run main.oxoflow --samples first:1 > "$TMPDIR_TEST/default.txt" 2>&1
grep -qE "would (run|execute)" "$TMPDIR_TEST/default.txt"
echo "==> dry-run with the full default sample set (branch-coverage plan)"
"$OXO" dry-run main.oxoflow > "$TMPDIR_TEST/default-live.txt" 2>&1
grep -qE "would (run|execute)" "$TMPDIR_TEST/default-live.txt"

echo "==> debug: expanded commands contain no literal {wildcards}"
"$OXO" debug main.oxoflow > "$TMPDIR_TEST/debug-all.txt" 2>&1 || true
# Extract only the executed shell bodies; descriptions and warnings legitimately
# contain the pattern text.
awk '
  /Shell \(expanded\):/ { sub(/^.*Shell \(expanded\):/, ""); if ($0 != "") print; f=1; next }
  /^── Rule:|^  (Description|Outputs|Dependencies):/ { f=0 }
  f { print }
' "$TMPDIR_TEST/debug-all.txt" > "$TMPDIR_TEST/debug-shells.txt"
if grep -q '{sample}' "$TMPDIR_TEST/debug-shells.txt"; then
    fail "unexpanded wildcards in debug shell output"
fi

# The Phase 3 rules are inactive under the default config, so their expanded
# shells are checked from branch-specific variant workflows below (see
# "every Phase 3 branch expands to valid bash").

echo "==> 5.0.0 default path: combined index + Bismark 3.6 threading"
expanded_to bismark_genomepreparation main.oxoflow "$TMPDIR_TEST/genomeprep.shell"
grep -q -- '--combined_genome' "$TMPDIR_TEST/genomeprep.shell" \
    || fail "genome preparation does not request --combined_genome"
grep -q -- '--parallel $pthreads' "$TMPDIR_TEST/genomeprep.shell" \
    || fail "genome preparation does not request --parallel"
expanded_to bismark_align main.oxoflow "$TMPDIR_TEST/align.shell"
grep -q -- '--combined_index' "$TMPDIR_TEST/align.shell" \
    || fail "Bismark alignment has no --combined_index path"
grep -q -- '-p $pthreads' "$TMPDIR_TEST/align.shell" \
    || fail "Bismark alignment has no Bowtie 2 -p threading"
if grep -q -- '--multicore' "$TMPDIR_TEST/align.shell"; then
    fail "Bismark alignment still uses the 4.x --multicore model"
fi
expanded_to bismark_deduplicate main.oxoflow "$TMPDIR_TEST/dedup.shell"
grep -q -- '--parallel $pthreads' "$TMPDIR_TEST/dedup.shell" \
    || fail "deduplicate_bismark does not request --parallel"

echo "==> 5.0.0 default path: Trim Galore 2.7.0 raw + trimmed FastQC"
expanded_to trimgalore main.oxoflow "$TMPDIR_TEST/trimgalore.shell"
grep -q -- '--fastqc_raw --fastqc' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore does not request raw + trimmed FastQC"
grep -q -- '--fastqc_args' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore FastQC does not receive --fastqc_args"
grep -q -- 'trimming_report.json' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore JSON reports are not produced"
# FastQC runs inside Trim Galore in the default path (upstream 5.0.0)
if grep -qE '^  [0-9]+\. fastqc_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/default.txt"; then
    fail "standalone FastQC should not run when trimming is enabled"
fi

echo "==> 5.0.0 default path: split methylation calls + R2 auto defaults"
plan_section "$TMPDIR_TEST/default.txt" bismark_methylationextractor 6 \
    "$TMPDIR_TEST/extractor.section"
grep -q 'methylation_calls/CpG_OT_' "$TMPDIR_TEST/extractor.section" \
    || fail "default extraction does not declare the split CpG_OT files"
if grep -q 'CpG_context_' "$TMPDIR_TEST/extractor.section"; then
    fail "default extraction declares merged CpG_context files"
fi
expanded_to bismark_methylationextractor main.oxoflow "$TMPDIR_TEST/extractor.shell"
grep -q -- '--ignore_r2 \$ignore_r2' "$TMPDIR_TEST/extractor.shell" \
    || fail "extraction has no --ignore_r2 path"
grep -q 'ignore_r2=2' "$TMPDIR_TEST/extractor.shell" \
    || fail "default extraction does not fall back to --ignore_r2 2"
grep -q -- '--ignore_3prime_r2 \$ignore_3prime_r2' "$TMPDIR_TEST/extractor.shell" \
    || fail "extraction has no --ignore_3prime_r2 path"
grep -q 'ignore_3prime_r2=2' "$TMPDIR_TEST/extractor.shell" \
    || fail "default extraction does not fall back to --ignore_3prime_r2 2"
if grep -q -e '--multicore' -e '--buffer_size' "$TMPDIR_TEST/extractor.shell"; then
    fail "methylation extractor still passes 4.x --multicore/--buffer_size"
fi
# an R2 end handled by Trim Galore drops the default ignore
"$OXO" dry-run main.oxoflow --samples first:1 clip_r2=5 > "$TMPDIR_TEST/clip.txt" 2>&1
grep -q 'r2_5p_handled=true' "$TMPDIR_TEST/clip.txt" \
    || fail "R2 ignore auto rule does not react to clip_r2"

echo "==> 5.0.0 --skip_fastqc: Trim Galore runs without FastQC"
"$OXO" dry-run main.oxoflow --samples first:1 skip_fastqc=true > "$TMPDIR_TEST/nofastqc.txt" 2>&1
assert_runs "$TMPDIR_TEST/nofastqc.txt" trimgalore_nofastqc "skip_fastqc does not select the no-FastQC Trim Galore rule"
if grep -qE 'trimgalore_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/nofastqc.txt"; then
    fail "skip_fastqc still runs the FastQC Trim Galore rule"
fi

echo "==> 5.0.0 --skip_trimming: raw reads reach Bismark, standalone FastQC runs"
"$OXO" dry-run main.oxoflow --samples first:1 skip_trimming=true > "$TMPDIR_TEST/skiptrim.txt" 2>&1
assert_runs "$TMPDIR_TEST/skiptrim.txt" fastqc "skip_trimming does not run the standalone FASTQC rule"
assert_runs "$TMPDIR_TEST/skiptrim.txt" bismark_align "skip_trimming does not run Bismark alignment"
if grep -qE 'trimgalore_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/skiptrim.txt"; then
    fail "skip_trimming still runs Trim Galore"
fi
grep -q 'test/fixtures/raw/S1_R1.fastq.gz' "$TMPDIR_TEST/skiptrim.txt" \
    || fail "skip_trimming alignment has no raw-read fallback"

echo "==> 5.0.0 --comprehensive: merged methylation-call variant"
"$OXO" dry-run main.oxoflow --samples first:1 comprehensive=true > "$TMPDIR_TEST/comp.txt" 2>&1
assert_runs "$TMPDIR_TEST/comp.txt" bismark_methylationextractor_comprehensive "comprehensive=true does not select the merged-call rule"
if grep -qE 'bismark_methylationextractor_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/comp.txt"; then
    fail "comprehensive=true still runs the split-call rule"
fi
plan_section "$TMPDIR_TEST/comp.txt" bismark_methylationextractor_comprehensive 6 \
    "$TMPDIR_TEST/comp-extractor.section"
grep -q 'CpG_context_' "$TMPDIR_TEST/comp-extractor.section" \
    || fail "comprehensive=true does not declare merged CpG output"
if grep -q 'methylation_calls/CpG_OT_' "$TMPDIR_TEST/comp-extractor.section"; then
    fail "comprehensive=true also declares split CpG_OT files"
fi

echo "==> 5.0.0 bwameth branch: task-local reference + Picard metrics naming"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth > "$TMPDIR_TEST/bwameth.txt" 2>&1
grep -q 'bwameth_ref' "$TMPDIR_TEST/bwameth.txt" \
    || fail "bwameth alignment does not build the task-local reference dir"
expanded_to bwameth_align main.oxoflow "$TMPDIR_TEST/bwameth.shell"
grep -q -- '--reference "$SCRATCH/bwameth_ref/\$fa"' "$TMPDIR_TEST/bwameth.shell" \
    || fail "bwameth alignment does not read the task-local reference"
if grep -q 'ln -sf "$PWD".*refs/BwamethIndex' "$TMPDIR_TEST/bwameth.shell"; then
    fail "bwameth alignment still writes into the shared index"
fi
grep -q 'markdup.sorted.metrics.txt' "$TMPDIR_TEST/bwameth.txt" \
    || fail "Picard MarkDuplicates metrics do not use the 5.0.0 .metrics.txt name"
if grep -q 'MarkDuplicates.metrics.txt' "$TMPDIR_TEST/bwameth.txt"; then
    fail "Picard MarkDuplicates still uses the 4.x metrics file name"
fi

echo "==> config_guard: removed and incompatible keys fail fast"
# undeclared keys are ignored by the engine (with a warning) — document that
"$OXO" dry-run main.oxoflow --samples first:1 definitely_not_a_key=1 > "$TMPDIR_TEST/unknown-key.txt" 2>&1
grep -q 'not a declared \[config\] key' "$TMPDIR_TEST/unknown-key.txt" \
    || fail "engine no longer warns about undeclared config keys"
grep -q 'Plan:' "$TMPDIR_TEST/unknown-key.txt" \
    || fail "an undeclared key unexpectedly stopped the plan"
# the slamseq tombstone and invalid 5.0.0 combinations are rejected
for bad in "slamseq=true" "combined_index=true local_alignment=true" "combined_index=true aligner=bwameth" "local_alignment=true relax_mismatches=true"; do
    # shellcheck disable=SC2086
    "$OXO" dry-run main.oxoflow --samples first:1 $bad > "$TMPDIR_TEST/guard-dry.txt" 2>&1
    assert_runs "$TMPDIR_TEST/guard-dry.txt" config_guard "config_guard was not selected for: $bad"
done
# and a real run fails before doing any work
rm -rf .oxo-flow
if "$OXO" run main.oxoflow --samples first:1 -t config_guard slamseq=true > "$TMPDIR_TEST/guard-run.txt" 2>&1; then
    fail "slamseq=true did not fail fast"
fi
grep -q 'slamseq was removed' "$TMPDIR_TEST/guard-run.txt" \
    || fail "slamseq guard did not explain the removal"
rm -rf .oxo-flow
if "$OXO" run main.oxoflow --samples first:1 -t config_guard combined_index=true local_alignment=true > "$TMPDIR_TEST/guard-run2.txt" 2>&1; then
    fail "combined_index=true + local_alignment did not fail fast"
fi
grep -q 'combined_index = true cannot be combined with local_alignment' "$TMPDIR_TEST/guard-run2.txt" \
    || fail "combined_index guard did not explain the conflict"
rm -rf .oxo-flow

echo "==> coverage2cytosine: Bismark 3.6.0 report names"
"$OXO" dry-run main.oxoflow --samples first:1 cytosine_report=true > "$TMPDIR_TEST/cyt.txt" 2>&1
plan_section "$TMPDIR_TEST/cyt.txt" bismark_coverage2cytosine 8 \
    "$TMPDIR_TEST/cyt.section"
grep -q 'CpG_report.txt.gz' "$TMPDIR_TEST/cyt.section" \
    || fail "cytosine_report does not declare the 3.6.0 CpG_report.txt.gz output"
if grep -q 'coverage/{sample}.cov.gz\|/S1.cov.gz' "$TMPDIR_TEST/cyt.section"; then
    fail "cytosine_report still declares a CpG .cov.gz that Bismark 3.6.0 does not write"
fi
"$OXO" dry-run main.oxoflow --samples first:1 nomeseq=true > "$TMPDIR_TEST/nome.txt" 2>&1
plan_section "$TMPDIR_TEST/nome.txt" bismark_coverage2cytosine_nomeseq 10 \
    "$TMPDIR_TEST/nome.section"
grep -q 'NOMe.CpG_report.txt.gz' "$TMPDIR_TEST/nome.section" \
    || fail "nomeseq does not declare the NOMe.CpG report"
grep -q 'NOMe.GpC.cov.gz' "$TMPDIR_TEST/nome.section" \
    || fail "nomeseq does not declare the NOMe.GpC coverage"

echo "==> Phase 2: new config_guard checks"
guard_run() {
    local name=$1 expected=$2
    shift 2
    rm -rf .oxo-flow
    if "$OXO" run main.oxoflow --samples first:1 -t config_guard "$@" > "$TMPDIR_TEST/guard-$name.txt" 2>&1; then
        fail "config_guard did not reject: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/guard-$name.txt" \
        || { cat "$TMPDIR_TEST/guard-$name.txt" >&2; fail "config_guard rejection for $name does not explain: $expected"; }
}
guard_run taps5base 'taps and --illumina_5base' taps=true illumina_5base=true
guard_run hisat5base 'not supported with aligner = bismark_hisat' aligner=bismark_hisat taps=true
guard_run b3pbat 'only supports directional libraries' aligner=bwamem3 pbat=true
guard_run dedupbad 'needs aligner = bwamem3' aligner=bwameth dedup_tool=dupblaster
guard_run r2license 'accept_rastair2_license' aligner=bwamem3 taps=true taps_caller=rastair2
guard_run combined5 '5-Base/TAPS mode aligns with bwa-mem3' aligner=bismark taps=true combined_index=true
guard_run trimbad 'four comma-separated whole numbers' aligner=bwamem3 taps=true trim_OT=1,2
guard_run mlbad 'rastair2_ml_threshold must be a number' aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=abc
guard_run mlrange 'rastair2_ml_threshold must be a number' aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=1.5
guard_run panels 'multi-panel targeted sequencing' run_targeted_sequencing=true target_regions_file=a.bed,b.bed
guard_run nofile 'target_regions_file must be specified' run_targeted_sequencing=true
# the license gate accepts an explicit acceptance
rm -rf .oxo-flow
"$OXO" run main.oxoflow --samples first:1 -t config_guard aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true > "$TMPDIR_TEST/guard-r2ok.txt" 2>&1 \
    || fail "config_guard rejected an accepted rastair2 license"
grep -q 'free for non-commercial research use only' "$TMPDIR_TEST/guard-r2ok.txt" \
    || fail "config_guard did not print the rastair2 license notice"

echo "==> Phase 2: bwa-mem3 index/align/dedup branches"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 > "$TMPDIR_TEST/bwamem3.txt" 2>&1
for rule in bwamem3_index bwamem3_align_unsorted dupblaster mako methyldackel_extract_bwamem3 methyldackel_mbias_bwamem3 samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3 multiqc_bwamem3; do
    assert_runs "$TMPDIR_TEST/bwamem3.txt" "$rule" "bwamem3 default branch does not run $rule"
done
if grep -qE 'picard_markduplicates_bwamem3_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/bwamem3.txt"; then
    fail "bwamem3 default branch runs Picard MarkDuplicates (dupblaster is the default)"
fi
# bwa-mem3 alignment command: --meth, fixed batch size, read group, plain index
make_variant() {
    local out=$1
    shift
    cp main.oxoflow "$out"
    for pair in "$@"; do
        local key=${pair%%=*}
        local val=${pair#*=}
        sed -E "s|^$key = .*|$key = \"$val\"|" "$out" > "$out.tmp"
        mv "$out.tmp" "$out"
    done
}
# Single-end variant: enable single_end_mode, select S3 (SE in
# metadata/samples.tsv), then apply the requested key=value pairs.
make_se_variant() {
    local out=$1
    shift
    make_variant "$out" "$@"
    sed -E \
        -e 's|^single_end_mode = false$|single_end_mode = true|' \
        -e 's|^samples = \["S1", "S2"\]$|samples = ["S3"]|' \
        "$out" > "$out.tmp"
    mv "$out.tmp" "$out"
}
trap cleanup_on_exit EXIT
make_variant .phase2-b3.oxoflow aligner=bwamem3
expanded_to bwamem3_align_unsorted .phase2-b3.oxoflow "$TMPDIR_TEST/b3-align.shell"
grep -q 'meth="--meth"' "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not pass --meth"
grep -q -- '-K 150000000' "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not fix the batch size"
grep -q "ID:%s" "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not add the read group"
grep -q 'output-fmt-option level=1' "$TMPDIR_TEST/b3-align.shell" \
    || fail "dupblaster-path bwa-mem3 alignment is not lightly compressed"
grep -q '\[ "${OXO_CFG_TAPS}" = "true" \]' "$TMPDIR_TEST/b3-align.shell" \
    && grep -qFx "export OXO_CFG_TAPS='false'" "$TMPDIR_TEST/b3-align.shell" \
    || fail "plain bwa-mem3 alignment does not use the false TAPS envvar"
make_variant .phase2-b3taps.oxoflow aligner=bwamem3 taps=true
expanded_to bwamem3_align_unsorted .phase2-b3taps.oxoflow "$TMPDIR_TEST/b3taps-align.shell"
grep -q '\[ "${OXO_CFG_TAPS}" = "true" \]' "$TMPDIR_TEST/b3taps-align.shell" \
    && grep -qFx "export OXO_CFG_TAPS='true'" "$TMPDIR_TEST/b3taps-align.shell" \
    || fail "TAPS bwa-mem3 alignment does not use the true TAPS envvar"
# Picard dedup path
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 dedup_tool=picard > "$TMPDIR_TEST/b3picard.txt" 2>&1
assert_runs "$TMPDIR_TEST/b3picard.txt" bwamem3_align_sorted "dedup_tool = picard does not sort the bwa-mem3 alignment"
assert_runs "$TMPDIR_TEST/b3picard.txt" picard_markduplicates_bwamem3 "dedup_tool = picard does not run Picard MarkDuplicates"
if grep -qE 'dupblaster_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/b3picard.txt"; then
    fail "dedup_tool = picard still runs dupblaster"
fi
# skip_deduplication uses the sorted alignment downstream
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 skip_deduplication=true > "$TMPDIR_TEST/b3nodedup.txt" 2>&1
assert_runs "$TMPDIR_TEST/b3nodedup.txt" bwamem3_align_sorted "skip_deduplication does not use the sorted bwa-mem3 alignment"
if grep -qE 'mako_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/b3nodedup.txt"; then
    fail "skip_deduplication still runs mako"
fi
# a prebuilt bwa-mem3 index selects the staging rule instead of the build
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 bwamem3_index=prebuilt-index > "$TMPDIR_TEST/b3prebuilt.txt" 2>&1
assert_runs "$TMPDIR_TEST/b3prebuilt.txt" bwamem3_untar "bwamem3_index does not select the prebuilt-index rule"
if grep -qE 'bwamem3_index +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/b3prebuilt.txt"; then
    fail "bwamem3_index still builds an index when one is supplied"
fi

echo "==> Phase 2: Bismark 5-Base/TAPS mode"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bismark taps=true > "$TMPDIR_TEST/bis5.txt" 2>&1
for rule in bwamem3_index bismark_align_5base bismark_deduplicate bismark_methylationextractor samtools_faidx; do
    assert_runs "$TMPDIR_TEST/bis5.txt" "$rule" "Bismark 5-Base/TAPS mode does not run $rule"
done
if grep -qE 'bismark_genomepreparation .*\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/bis5.txt"; then
    fail "Bismark 5-Base/TAPS mode still builds a Bismark index"
fi
make_variant .phase2-bis5.oxoflow aligner=bismark taps=true cytosine_report=true
expanded_to bismark_align_5base .phase2-bis5.oxoflow "$TMPDIR_TEST/bis5-align.shell"
grep -q -- '--taps --bwamem3' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not pass --taps --bwamem3"
grep -q -- '--five_base_index' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode has no --five_base_index"
grep -q -- '--genome refs/FastaRef' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not align against the FASTA"
grep -q 'bismark_bwamem3_pe.bam' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not rename the bwa-mem3 outputs"
make_variant .phase2-bis5q.oxoflow aligner=bismark illumina_5base=true five_base_baseq=20
expanded_to bismark_align_5base .phase2-bis5q.oxoflow "$TMPDIR_TEST/bis5q-align.shell"
grep -q -- '--illumina_5base --bwamem3' "$TMPDIR_TEST/bis5q-align.shell" \
    || fail "Illumina 5-Base mode does not pass --illumina_5base --bwamem3"
grep -q -- '--five_base_baseq ${OXO_CFG_FIVE_BASE_BASEQ}' "$TMPDIR_TEST/bis5q-align.shell" \
    && grep -qFx "export OXO_CFG_FIVE_BASE_BASEQ='20'" "$TMPDIR_TEST/bis5q-align.shell" \
    || fail "Illumina 5-Base mode does not pass --five_base_baseq from the config envvar"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bismark taps=true cytosine_report=true > "$TMPDIR_TEST/bis5cyt.txt" 2>&1
assert_runs "$TMPDIR_TEST/bis5cyt.txt" bismark_coverage2cytosine_5base "5-Base/TAPS cytosine_report does not use the FASTA-genome coverage2cytosine"
if grep -qE 'bismark_coverage2cytosine_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/bis5cyt.txt"; then
    fail "5-Base/TAPS cytosine_report still uses the Bismark-index rule"
fi
expanded_to bismark_coverage2cytosine_5base .phase2-bis5.oxoflow "$TMPDIR_TEST/bis5cyt.shell"
# the expanded command must use the FASTA folder as the genome
grep -q -- '--genome refs/FastaRef' "$TMPDIR_TEST/bis5cyt.shell" \
    || fail "5-Base coverage2cytosine does not use refs/FastaRef"

echo "==> Phase 2: rastair 2 license, calling options and trim overrides"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true > "$TMPDIR_TEST/r2.txt" 2>&1
for rule in rastair2_mbias_bwamem3 rastair2_call bcftools_stats rastair2_summary; do
    assert_runs "$TMPDIR_TEST/r2.txt" "$rule" "rastair2 branch does not run $rule"
done
if grep -qE 'rastair_call_bwamem3_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/r2.txt"; then
    fail "rastair2 branch still runs the rastair 0.8 caller"
fi
make_variant .phase2-r2.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true
expanded_to rastair2_call .phase2-r2.oxoflow "$TMPDIR_TEST/r2-call.shell"
grep -q -- '--cpgs-only' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call does not keep CpG-only calls by default"
grep -q -- '--fasta-file refs/FastaRef/reference.fa' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call has no FASTA"
grep -q 'unpaired="--unpaired"' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call has no --unpaired path"
make_variant .phase2-r2noml.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_no_ml=true
expanded_to rastair2_call .phase2-r2noml.oxoflow "$TMPDIR_TEST/r2noml.shell"
grep -q 'if \[ "${OXO_CFG_RASTAIR2_NO_ML}" = "true" \]; then' "$TMPDIR_TEST/r2noml.shell" \
    && grep -qFx "export OXO_CFG_RASTAIR2_NO_ML='true'" "$TMPDIR_TEST/r2noml.shell" \
    || fail "rastair2_no_ml does not select --no-ml from the config envvar"
make_variant .phase2-r2ml.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=0.7
expanded_to rastair2_call .phase2-r2ml.oxoflow "$TMPDIR_TEST/r2ml.shell"
grep -q -- '--ml ${OXO_CFG_RASTAIR2_ML_THRESHOLD}' "$TMPDIR_TEST/r2ml.shell" \
    && grep -qFx "export OXO_CFG_RASTAIR2_ML_THRESHOLD='0.7'" "$TMPDIR_TEST/r2ml.shell" \
    || fail "rastair2_ml_threshold does not select --ml from the config envvar"
make_variant .phase2-r2all.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_all_sites=true
expanded_to rastair2_call .phase2-r2all.oxoflow "$TMPDIR_TEST/r2all.shell"
grep -q 'if \[ "${OXO_CFG_RASTAIR2_ALL_SITES}" = "true" \]; then cpgs=""; fi' "$TMPDIR_TEST/r2all.shell" \
    && grep -qFx "export OXO_CFG_RASTAIR2_ALL_SITES='true'" "$TMPDIR_TEST/r2all.shell" \
    || fail "rastair2_all_sites does not drop --cpgs-only from the config envvar"
# trim_OT/trim_OB replace the M-bias estimate for both callers
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true trim_OT=0,0,10,0 trim_OB=0,0,3,0 > "$TMPDIR_TEST/r2trim.txt" 2>&1
if grep -qE 'rastair2_mbias_bwamem3_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/r2trim.txt"; then
    fail "trim_OT/trim_OB still run rastair2 mbias"
fi
assert_runs "$TMPDIR_TEST/r2trim.txt" rastair2_call "trim_OT/trim_OB do not run rastair2 call"
make_variant .phase2-r2trim.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true trim_OT=0,0,10,0 trim_OB=0,0,3,0
expanded_to rastair2_call .phase2-r2trim.oxoflow "$TMPDIR_TEST/r2trim.shell"
grep -q 'trim_OT="${OXO_CFG_TRIM_OT}"; trim_OB="${OXO_CFG_TRIM_OB}"' "$TMPDIR_TEST/r2trim.shell" \
    && grep -qFx "export OXO_CFG_TRIM_OT='0,0,10,0'" "$TMPDIR_TEST/r2trim.shell" \
    && grep -qFx "export OXO_CFG_TRIM_OB='0,0,3,0'" "$TMPDIR_TEST/r2trim.shell" \
    || fail "rastair2 call does not use the explicit trim_OT/trim_OB envvars"
make_variant .phase2-r2region.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_mbias_region=chr1:1-500
expanded_to rastair2_mbias_bwamem3 .phase2-r2region.oxoflow "$TMPDIR_TEST/r2region.shell"
grep -q 'region="${OXO_CFG_RASTAIR2_MBIAS_REGION}"' "$TMPDIR_TEST/r2region.shell" \
    && grep -qFx "export OXO_CFG_RASTAIR2_MBIAS_REGION='chr1:1-500'" "$TMPDIR_TEST/r2region.shell" \
    || fail "rastair2_mbias_region does not reach rastair per-read through the config envvar"
grep -q -- '--bed "$SCRATCH/per_read.bed.gz"' "$TMPDIR_TEST/r2region.shell" \
    || fail "rastair2 mbias does not run in its per-sample scratch directory"
[ "$(grep -c 'bin/select_mbias_cutoffs.sh' main.oxoflow)" -eq 3 ] \
    || fail "not every rastair2 mbias rule uses the shared cutoffs selector"

echo "==> Phase 2: rastair2 M-bias cutoffs selection (longest contig, non-empty)"
mkdir -p "$TMPDIR_TEST/mbias"
printf 'chr1\t1000\nchr2\t5000\nchrM\t16000\n' > "$TMPDIR_TEST/mbias/reference.fa.fai"
printf '1,2,3,4\n5,6,7,8\n' > "$TMPDIR_TEST/mbias/chr1_cutoffs.txt"
printf '9,10,11,12\n13,14,15,16\n' > "$TMPDIR_TEST/mbias/chr2_cutoffs.txt"
printf '17,18,19,20\n21,22,23,24\n' > "$TMPDIR_TEST/mbias/chrM_cutoffs.txt"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/out.txt" "$TMPDIR_TEST/mbias"/*_cutoffs.txt
[ -s "$TMPDIR_TEST/mbias/out.txt" ] \
    || fail "mbias cutoffs selection wrote an empty file"
[ "$(cat "$TMPDIR_TEST/mbias/out.txt")" = "$(cat "$TMPDIR_TEST/mbias/chrM_cutoffs.txt")" ] \
    || fail "mbias cutoffs selection did not choose the longest contig"
# sample-prefixed names are accepted too
mkdir -p "$TMPDIR_TEST/mbias/prefixed"
printf '1,2,3,4\n5,6,7,8\n' > "$TMPDIR_TEST/mbias/prefixed/S1.chr1_cutoffs.txt"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/prefixed/out.txt" "$TMPDIR_TEST/mbias/prefixed"/*_cutoffs.txt
[ "$(cat "$TMPDIR_TEST/mbias/prefixed/out.txt")" = "$(cat "$TMPDIR_TEST/mbias/prefixed/S1.chr1_cutoffs.txt")" ] \
    || fail "mbias cutoffs selection does not accept sample-prefixed cutoffs files"
# no estimate: the call must still run, with an empty cutoffs file
mkdir -p "$TMPDIR_TEST/mbias/empty"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/empty/out.txt" "$TMPDIR_TEST/mbias/empty"/*_cutoffs.txt
[ -f "$TMPDIR_TEST/mbias/empty/out.txt" ] && [ ! -s "$TMPDIR_TEST/mbias/empty/out.txt" ] \
    || fail "mbias cutoffs selection without cutoffs did not write an empty file"
# rastair 0.8 with explicit trims
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true trim_OT=2,0,2,0 > "$TMPDIR_TEST/r8trim.txt" 2>&1
if grep -qE 'rastair_mbias_bwamem3_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/r8trim.txt"; then
    fail "trim_OT still runs rastair 0.8 mbias"
fi
if grep -qE 'rastair_mbiasparser_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/r8trim.txt"; then
    fail "trim_OT still runs the rastair 0.8 mbias parser"
fi
assert_runs "$TMPDIR_TEST/r8trim.txt" rastair_call_bwamem3 "trim_OT does not run the rastair 0.8 call"
make_variant .phase2-r8trim.oxoflow aligner=bwamem3 taps=true trim_OT=2,0,2,0
expanded_to rastair_call_bwamem3 .phase2-r8trim.oxoflow "$TMPDIR_TEST/r8trim.shell"
grep -q 'trim_OT="${OXO_CFG_TRIM_OT}"; trim_OB="${OXO_CFG_TRIM_OB}"' "$TMPDIR_TEST/r8trim.shell" \
    && grep -qFx "export OXO_CFG_TRIM_OT='2,0,2,0'" "$TMPDIR_TEST/r8trim.shell" \
    && grep -qFx "export OXO_CFG_TRIM_OB=''" "$TMPDIR_TEST/r8trim.shell" \
    || fail "rastair 0.8 call does not use the explicit trim_OT envvar"

echo "==> Phase 2: 5.0.0 targeted filters and targeted TAPS"
"$OXO" dry-run main.oxoflow --samples first:1 run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true > "$TMPDIR_TEST/target.txt" 2>&1
for rule in widen_targets_cpg bedtools_intersect filter_cov_targets picard_collecthsmetrics; do
    assert_runs "$TMPDIR_TEST/target.txt" "$rule" "targeted bismark branch does not run $rule"
done
make_variant .phase2-target.oxoflow run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to widen_targets_cpg .phase2-target.oxoflow "$TMPDIR_TEST/widen.shell"
grep -q -- 'bin/widen_targets_cpg.sh' "$TMPDIR_TEST/widen.shell" \
    || fail "targets are not widened with the vendored widen_targets_cpg.sh"
expanded_to filter_cov_targets .phase2-target.oxoflow "$TMPDIR_TEST/cov.shell"
grep -q -- 'cut -f 4-' "$TMPDIR_TEST/cov.shell" \
    || fail "Bismark coverage is not filtered with the 5.0.0 FILTER_COV_TARGETS logic"
grep -q -- '.targeted.cov' "$TMPDIR_TEST/cov.shell" \
    || fail "Bismark coverage gets no *.targeted.cov"
expanded_to bedtools_intersect .phase2-target.oxoflow "$TMPDIR_TEST/bed.shell"
grep -q -- 'bedtools intersect -header -a stdin -b' "$TMPDIR_TEST/bed.shell" \
    || fail "the bedGraph filter is not the 5.0.0 header-preserving intersect"
# bwameth all contexts filters each context against the widened targets
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth all_contexts=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed > "$TMPDIR_TEST/targetctx.txt" 2>&1
for rule in bedtools_intersect_bwameth bedtools_intersect_bwameth_chg bedtools_intersect_bwameth_chh; do
    assert_runs "$TMPDIR_TEST/targetctx.txt" "$rule" "bwameth all_contexts targeted branch does not run $rule"
done
# targeted TAPS filters the caller output and skips the CpG widening
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true > "$TMPDIR_TEST/targettaps.txt" 2>&1
for rule in bedtools_intersect_rastair2 picard_collecthsmetrics_bwamem3; do
    assert_runs "$TMPDIR_TEST/targettaps.txt" "$rule" "targeted TAPS branch does not run $rule"
done
if grep -qE 'widen_targets_cpg_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/targettaps.txt"; then
    fail "targeted TAPS still widens targets (rastair calls carry their strand)"
fi
make_variant .phase2-targettaps.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to bedtools_intersect_rastair2 .phase2-targettaps.oxoflow "$TMPDIR_TEST/rastair2target.shell"
grep -q -- '.targeted.bed' "$TMPDIR_TEST/rastair2target.shell" \
    || fail "targeted rastair2 calls are not written to *.targeted.bed"

echo "==> Phase 3: riker multi"
"$OXO" dry-run main.oxoflow --samples first:1 run_riker=true > "$TMPDIR_TEST/riker.txt" 2>&1
assert_runs "$TMPDIR_TEST/riker.txt" riker_multi "run_riker does not run riker_multi"
grep -q 'results/riker/S1.alignment-metrics.txt' "$TMPDIR_TEST/riker.txt" \
    || fail "run_riker does not declare the alignment metrics"
grep -q 'results/riker/S1.isize-metrics.txt' "$TMPDIR_TEST/riker.txt" \
    || fail "run_riker does not declare the paired-end insert-size metrics"
make_variant .phase3-riker.oxoflow run_riker=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to riker_multi .phase3-riker.oxoflow "$TMPDIR_TEST/riker.shell"
grep -q -- '--tools alignment basic isize wgs gcbias' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not request the upstream tools"
grep -q -- 'args+=(hybcap)' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not add the hybcap collector with targeted sequencing"
grep -q -- '--hybcap::near-distance 500' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not pass --hybcap::near-distance 500"
grep -q -- '--reference "\$root/refs/FastaRef/reference.fa"' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not get the FASTA"
grep -q -- '--hybcap::baits' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not get the targets as baits"

echo "==> Phase 3: methurator"
"$OXO" dry-run main.oxoflow --samples first:1 run_methurator=true > "$TMPDIR_TEST/methurator.txt" 2>&1
for rule in methurator_gtestimator methurator_plot; do
    assert_runs "$TMPDIR_TEST/methurator.txt" "$rule" "run_methurator does not run $rule"
done
grep -q 'results/methurator/summaries/S1.yml' "$TMPDIR_TEST/methurator.txt" \
    || fail "methurator does not declare the per-sample summary YAML"
make_variant .phase3-methurator.oxoflow run_methurator=true methurator_compute_ci=true methurator_minimum_coverage=2,20 methurator_t_max=4 rrbs=true
expanded_to methurator_gtestimator .phase3-methurator.oxoflow "$TMPDIR_TEST/methurator.shell"
for flag in '--compute_ci' '--rrbs' '--minimum-coverage "${OXO_CFG_METHURATOR_MINIMUM_COVERAGE}"' '--t-max "${OXO_CFG_METHURATOR_T_MAX}"' '--fasta "$root/refs/FastaRef/reference.fa"'; do
    grep -q -- "$flag" "$TMPDIR_TEST/methurator.shell" \
        || fail "methurator gtestimator does not pass $flag"
done
grep -qFx "export OXO_CFG_METHURATOR_MINIMUM_COVERAGE='2,20'" "$TMPDIR_TEST/methurator.shell" \
    && grep -qFx "export OXO_CFG_METHURATOR_T_MAX='4'" "$TMPDIR_TEST/methurator.shell" \
    || fail "methurator config envvars do not carry the requested coverage/t-max"
if grep -q 'for cand in .*reference.fa' "$TMPDIR_TEST/methurator.shell"; then
    fail "methurator treats the reference FASTA as a candidate BAM"
fi

echo "==> Phase 3: methylsieve (rastair route, whole BAM + regions)"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true run_methylsieve=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed control_contigs=chr1 \
    > "$TMPDIR_TEST/methylsieve.txt" 2>&1
for rule in methylsieve_collate methylsieve methylsieve_regions; do
    assert_runs "$TMPDIR_TEST/methylsieve.txt" "$rule" "run_methylsieve does not run $rule"
done
make_variant .phase3-sieve.oxoflow aligner=bwamem3 taps=true run_methylsieve=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed control_contigs=chr1
expanded_to methylsieve .phase3-sieve.oxoflow "$TMPDIR_TEST/methylsieve.shell"
for flag in 'chem="taps"' '--chemistry "$chem"' '--mbias-mask' '--compression-level 1' '--sample S1' '--control-contig "$contig"'; do
    grep -q -- "$flag" "$TMPDIR_TEST/methylsieve.shell" \
        || fail "methylsieve does not pass $flag"
done
grep -q 'contig_args\[@\]+' "$TMPDIR_TEST/methylsieve.shell" \
    || fail "methylsieve expands an empty array unguarded (breaks under bash 3.2 set -u)"
expanded_to methylsieve_regions .phase3-sieve.oxoflow "$TMPDIR_TEST/sieve-regions.shell"
grep -q -- '-F 0xD04 -M -L' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection does not use the upstream template filter"
grep -q -- '-P -L "$scratch/region.bed" -F 0xD00 -N' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection does not use the upstream pair filter"
grep -q -- 'no read pairs of sample S1 overlap the' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection has no zero-template warning"
make_variant .phase3-sieve5.oxoflow aligner=bwamem3 illumina_5base=true run_methylsieve=true
expanded_to methylsieve .phase3-sieve5.oxoflow "$TMPDIR_TEST/methylsieve5.shell"
grep -q 'chem="illumina-5base"' "$TMPDIR_TEST/methylsieve5.shell" \
    || fail "methylsieve does not select illumina-5base chemistry"
# absent FASTA index / non-rastair route are rejected at launch
guard_run sievebismark 'run_methylsieve only applies to the rastair route' run_methylsieve=true
make_variant .phase3-sieveidx.oxoflow aligner=bwamem3 taps=true run_methylsieve=true
"$OXO" debug .phase3-sieveidx.oxoflow -r methylsieve > "$TMPDIR_TEST/sieve-index.shell" 2>&1
grep -q 'samtools_faidx' "$TMPDIR_TEST/sieve-index.shell" \
    || fail "methylsieve does not depend on the FASTA index"

echo "==> Phase 3: general methylation summary and spike-in controls"
"$OXO" dry-run main.oxoflow --samples first:1 run_methylation_summary=true \
    control_fasta=test/fixtures/refs/controls.fa > "$TMPDIR_TEST/summary.txt" 2>&1
for rule in methylation_summary control_bismark_genomepreparation control_bismark_calls; do
    assert_runs "$TMPDIR_TEST/summary.txt" "$rule" "run_methylation_summary/control_fasta does not run $rule"
done
make_variant .phase3-summary.oxoflow run_methylation_summary=true control_fasta=test/fixtures/refs/controls.fa control_contigs=chr1
expanded_to methylation_summary .phase3-summary.oxoflow "$TMPDIR_TEST/summary.shell"
grep -q -- '-f bedgraph -n bismark' "$TMPDIR_TEST/summary.shell" \
    || fail "the Bismark summary does not use the bedgraph/bismark modes"
grep -q -- '-c ${OXO_CFG_CONTROL_CONTIGS}' "$TMPDIR_TEST/summary.shell" \
    && grep -qFx "export OXO_CFG_CONTROL_CONTIGS='chr1'" "$TMPDIR_TEST/summary.shell" \
    || fail "the methylation summary does not pass control_contigs from the config envvar"
grep -q 'controls.S1_report.txt' "$TMPDIR_TEST/summary.shell" \
    || fail "the methylation summary does not stage the control alignment report"
expanded_to control_bismark_calls .phase3-summary.oxoflow "$TMPDIR_TEST/controls.shell"
grep -q -- '--CX' "$TMPDIR_TEST/controls.shell" \
    || fail "the control extractor/caller does not request --CX"
grep -q -- '--upto' "$TMPDIR_TEST/controls.shell" \
    || fail "the control alignment has no control_reads --upto slice"
grep -q 'aligned uniquely to the controls' "$TMPDIR_TEST/controls.shell" \
    && grep -q 'too few for reliable control figures' "$TMPDIR_TEST/controls.shell" \
    || fail "the control alignment has no low-read warning"
# control_fasta outside plain Bismark is a warning, matching upstream 5.0.0.
# Execute the expanded config_guard shell directly (the engine's run log also
# echoes expanded shell source, which made an unanchored grep vacuously pass)
# and require a real emitted line starting with "warning: ".
control_warn_check() {
    local name=$1 wf=$2 expected=$3
    local shell="$TMPDIR_TEST/control-warn-$name.sh"
    local sb="$TMPDIR_TEST/control-warn-$name-sb"
    expanded_to config_guard "$wf" "$shell" 2>/dev/null
    mkdir -p "$sb/stubs" "$sb/tmp"
    if ! ( cd "$sb" && env TMPDIR="$sb/tmp" PATH="$sb/stubs:$PATH" bash "$shell" ) \
        > "$TMPDIR_TEST/control-warn-$name.log" 2>&1; then
        return 2
    fi
    grep '^warning: ' "$TMPDIR_TEST/control-warn-$name.log" | grep -qF -- "$expected"
}
control_warn_run() {
    local name=$1 expected=$2
    shift 2
    local wf=".phase3-cw-$name.oxoflow"
    make_variant "$wf" "$@"
    if ! control_warn_check "$name" "$wf" "$expected"; then
        cat "$TMPDIR_TEST/control-warn-$name.log" >&2
        fail "config_guard warning for $name lacks an emitted warning line: $expected"
    fi
}
CONTROL_FA="$REPO_ROOT/test/fixtures/refs/controls.fa"
control_warn_run taps 'not supported in Bismark' aligner=bismark taps=true "control_fasta=$CONTROL_FA"
control_warn_run nome 'mix the cytosine contexts with --nomeseq' nomeseq=true "control_fasta=$CONTROL_FA"
control_warn_run bwa 'only applies with --aligner bismark or bismark_hisat' aligner=bwameth "control_fasta=$CONTROL_FA"
# Self-check: suppressing the emitted warning (but keeping the expanded shell
# text, as the engine run log did) must make the checker fail.
make_variant .phase3-cw-mut.oxoflow aligner=bwameth "control_fasta=$CONTROL_FA"
python3 - .phase3-cw-mut.oxoflow .phase3-cw-mut-nowarn.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
s = open(src, encoding="utf-8").read()
old = 'warn() { echo "warning: $*" >&2; }'
assert old in s
open(dst, "w", encoding="utf-8").write(s.replace(old, 'warn() { :; }', 1))
PY
if control_warn_check mut-missing .phase3-cw-mut-nowarn.oxoflow \
    'only applies with --aligner bismark or bismark_hisat'; then
    fail "control warning self-check passed without an emitted warning line (vacuous grep)"
fi

echo "==> Phase 3: UMI / fgumi"
"$OXO" dry-run main.oxoflow --samples first:1 with_umi=true umi_read_structure='8M+T 8M+T' \
    > "$TMPDIR_TEST/umi-bismark.txt" 2>&1
for rule in umi_check fgumi_extract fgumi_fastq bismark_deduplicate; do
    assert_runs "$TMPDIR_TEST/umi-bismark.txt" "$rule" "the Bismark UMI route does not run $rule"
done
make_variant .phase3-umi.oxoflow with_umi=true umi_read_structure='8M+T 8M+T' umi_dedup_strategy=identity
expanded_to bismark_deduplicate .phase3-umi.oxoflow "$TMPDIR_TEST/umi-dedup.shell"
grep -q -- '--barcode --umi_mismatches \$mismatches' "$TMPDIR_TEST/umi-dedup.shell" \
    || fail "Bismark UMI dedup does not pass --barcode/--umi_mismatches"
grep -q '\[ "${OXO_CFG_UMI_DEDUP_STRATEGY}" = "identity" \] && mismatches=0' "$TMPDIR_TEST/umi-dedup.shell" \
    && grep -qFx "export OXO_CFG_UMI_DEDUP_STRATEGY='identity'" "$TMPDIR_TEST/umi-dedup.shell" \
    || fail "Bismark UMI dedup does not use identity mismatches for umi_dedup_strategy = identity"
grep -q 'with_umi needs the fgumi-fastq reads' "$TMPDIR_TEST/umi-bismark.txt" \
    || fail "Trim Galore/FastQC has no UMI-read guard"
expanded_to fgumi_fastq .phase3-umi.oxoflow "$TMPDIR_TEST/umi-fastq.shell"
grep -q -- '--annotate-read-names' "$TMPDIR_TEST/umi-fastq.shell" \
    || fail "fgumi fastq does not annotate read names for Bismark"
expanded_to fgumi_extract .phase3-umi.oxoflow "$TMPDIR_TEST/umi-extract.shell"
grep -qF -- 'cmd+=(--read-structures "${structures[@]}")' "$TMPDIR_TEST/umi-extract.shell" \
    && grep -qFx "export OXO_CFG_UMI_READ_STRUCTURE='8M+T 8M+T'" "$TMPDIR_TEST/umi-extract.shell" \
    || fail "fgumi extract does not receive the read structures through the config envvar"
# bwa-mem3 route: fgumi runall then dedup + coordinate sort
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 with_umi=true umi_read_structure='8M+T 8M+T' \
    > "$TMPDIR_TEST/umi-b3.txt" 2>&1
for rule in umi_check fgumi_runall fgumi_dedup_bwamem3 fgumi_sort_bwamem3; do
    assert_runs "$TMPDIR_TEST/umi-b3.txt" "$rule" "the bwa-mem3 UMI route does not run $rule"
done
if grep -qE 'bwamem3_align_unsorted_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/umi-b3.txt"; then
    fail "the bwa-mem3 UMI route still runs the plain bwa-mem3 alignment"
fi
make_variant .phase3-umi-b3.oxoflow aligner=bwamem3 taps=true with_umi=true umi_read_structure='8M+T 8M+T'
expanded_to fgumi_runall .phase3-umi-b3.oxoflow "$TMPDIR_TEST/umi-runall.shell"
grep -q -- '--meth=taps' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not select bwa-mem3 --meth=taps"
grep -q -- '--start-from extract' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not start from extract"
grep -q -- '--stop-after sort' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not stop after sort"
# skip_deduplication keeps the fgumi runall BAM, coordinate-sorted
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 with_umi=true skip_deduplication=true \
    > "$TMPDIR_TEST/umi-b3-nodedup.txt" 2>&1
assert_runs "$TMPDIR_TEST/umi-b3-nodedup.txt" fgumi_sort_bwamem3_nodedup "skip_deduplication + UMI does not sort the runall BAM"
if grep -qE 'fgumi_dedup_bwamem3_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/umi-b3-nodedup.txt"; then
    fail "skip_deduplication + UMI still runs fgumi dedup"
fi
# UMI validation failures (umi_check runs per sample)
umi_check_run() {
    local name=$1 expected=$2
    shift 2
    rm -rf .oxo-flow
    if "$OXO" run main.oxoflow --samples first:1 -t umi_check with_umi=true "$@" > "$TMPDIR_TEST/umi-$name.txt" 2>&1; then
        fail "umi_check did not reject: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/umi-$name.txt" \
        || { cat "$TMPDIR_TEST/umi-$name.txt" >&2; fail "umi_check rejection for $name does not explain: $expected"; }
}
umi_check_run rrbs 'would remove the start of an inline read 2 UMI' aligner=bwamem3 rrbs=true umi_read_structure='8M+T 8M+T'
umi_check_run m 'gives sample S1 no UMI' umi_read_structure='8T 8T'
umi_check_run count 'has 3 read structure(s)' umi_read_structure='8M+T 8M+T 4M+T'
guard_run umistrategy 'umi_dedup_strategy must be' with_umi=true umi_dedup_strategy=bogus

echo "==> Phase 3: multi-panel targeted sequencing (manifest)"
"$OXO" dry-run main.oxoflow --samples first:1 run_targeted_sequencing=true \
    target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true run_methylation_summary=true \
    > "$TMPDIR_TEST/panels.txt" 2>&1
for rule in widen_targets_cpg_panels filter_bedgraph_panels filter_cov_panels picard_collecthsmetrics_panels \
    target_panels_multiqc_config targeted_panels_methylation_summary; do
    assert_runs "$TMPDIR_TEST/panels.txt" "$rule" "the multi-panel branch does not run $rule"
done
if grep -qE 'widen_targets_cpg_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/panels.txt"; then
    fail "the multi-panel branch still runs the single-panel widen rule"
fi
if grep -qE 'picard_collecthsmetrics_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/panels.txt"; then
    fail "the multi-panel branch still runs the single-panel HsMetrics rule"
fi
make_variant .phase3-panels.oxoflow run_targeted_sequencing=true target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true run_methylation_summary=true
expanded_to filter_cov_panels .phase3-panels.oxoflow "$TMPDIR_TEST/panels-cov.shell"
grep -q 'panels/widened/\$panel.widened.bed' "$TMPDIR_TEST/panels-cov.shell" \
    || fail "the per-panel coverage filter does not use the widened BED"
grep -q '\.\$panel\.targeted\.cov' "$TMPDIR_TEST/panels-cov.shell" \
    || fail "the per-panel coverage filter does not use the panel label"
expanded_to picard_collecthsmetrics_panels .phase3-panels.oxoflow "$TMPDIR_TEST/panels-picard.shell"
grep -q '\.\$panel\.CollectHsMetrics\.coverage_metrics' "$TMPDIR_TEST/panels-picard.shell" \
    || fail "per-panel CollectHsMetrics does not use the upstream <sample>.<panel> name"
expanded_to target_panels_multiqc_config .phase3-panels.oxoflow "$TMPDIR_TEST/panels-mqc.shell"
grep -q 'picard_hsmetrics_%s' "$TMPDIR_TEST/panels-mqc.shell" \
    || fail "the generated MultiQC config has no per-panel anchors"
expanded_to targeted_panels_methylation_summary .phase3-panels.oxoflow "$TMPDIR_TEST/panels-summary.shell"
grep -q -- '-l \$panel -H' "$TMPDIR_TEST/panels-summary.shell" \
    || fail "the per-panel summary does not use the methylation_summary -l label"
# manifest validation: duplicates, missing/empty BEDs, mixed modes
printf 'panel\tbed\npanel_a\ttest/fixtures/refs/panel_a.bed\npanel_a\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/dup.tsv"
printf 'panel\tbed\npanel_a\ttest/fixtures/refs/does-not-exist.bed\n' > "$TMPDIR_TEST/missing.tsv"
: > "$TMPDIR_TEST/empty.bed"
printf 'panel\tbed\npanel_a\t%s\n' "$TMPDIR_TEST/empty.bed" > "$TMPDIR_TEST/empty.tsv"
printf 'panel\tbed\n' > "$TMPDIR_TEST/no-rows.tsv"
for bad in "dup:$TMPDIR_TEST/dup.tsv" "missing:$TMPDIR_TEST/missing.tsv" "empty:$TMPDIR_TEST/empty.tsv" "norows:$TMPDIR_TEST/no-rows.tsv"; do
    name=${bad%%:*}; path=${bad#*:}
    guard_run "panel-$name" 'target_panels_manifest' run_targeted_sequencing=true "target_panels_manifest=$path"
done
guard_run panelboth 'mutually exclusive' run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed target_panels_manifest=test/fixtures/refs/panels.tsv
guard_run panelnoflag 'requires run_targeted_sequencing' target_panels_manifest=test/fixtures/refs/panels.tsv
# single-panel rastair 2 targeted summary (the genome-wide summary is skipped)
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true \
    > "$TMPDIR_TEST/panel-r2.txt" 2>&1
assert_runs "$TMPDIR_TEST/panel-r2.txt" targeted_methylation_summary_rastair2 \
    "the single-panel rastair 2 targeted summary does not run"
if grep -qE 'methylation_summary_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/panel-r2.txt"; then
    fail "the rastair 2 route still runs the genome-wide methylation summary"
fi

echo "==> Phase 3: --unmapped publication"
"$OXO" dry-run main.oxoflow --samples first:1 unmapped=true > "$TMPDIR_TEST/unmapped.txt" 2>&1
assert_runs "$TMPDIR_TEST/unmapped.txt" bismark_unmapped "unmapped=true does not publish the unmapped FASTQs"
grep -q 'S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz' "$TMPDIR_TEST/unmapped.txt" \
    || fail "the unmapped FASTQ 1 is not declared"
grep -q 'S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz' "$TMPDIR_TEST/unmapped.txt" \
    || fail "the unmapped FASTQ 2 is not declared"
if grep -qE 'bismark_unmapped_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/default.txt"; then
    fail "the default run publishes unmapped FASTQs without --unmapped"
fi

echo "==> Phase 3: skip_deduplication/rrbs canonical staging"
"$OXO" dry-run main.oxoflow --samples first:1 skip_deduplication=true > "$TMPDIR_TEST/skipdedup.txt" 2>&1
assert_runs "$TMPDIR_TEST/skipdedup.txt" bismark_stage_skipdedup "skip_deduplication does not stage the Bismark alignment BAM"
assert_runs "$TMPDIR_TEST/skipdedup.txt" bismark_methylationextractor "skip_deduplication leaves the extractor without its BAM"
if grep -qE 'bismark_deduplicate_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/skipdedup.txt"; then
    fail "skip_deduplication still runs deduplicate_bismark"
fi
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth rrbs=true > "$TMPDIR_TEST/rrbs-bwameth.txt" 2>&1
assert_runs "$TMPDIR_TEST/rrbs-bwameth.txt" bwa_stage_skipdedup "rrbs does not stage the bwameth alignment BAM"
if grep -qE 'picard_markduplicates_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/rrbs-bwameth.txt"; then
    fail "rrbs still runs Picard MarkDuplicates on bwameth"
fi
# with UMIs, rrbs keeps deduplication (upstream: the UMI makes the reads unique)
"$OXO" dry-run main.oxoflow --samples first:1 rrbs=true with_umi=true umi_read_structure='8M+T 8M+T' > "$TMPDIR_TEST/rrbs-umi.txt" 2>&1
assert_runs "$TMPDIR_TEST/rrbs-umi.txt" bismark_deduplicate "rrbs + UMI does not deduplicate with the barcode"
if grep -qE 'bismark_stage_skipdedup_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/rrbs-umi.txt"; then
    fail "rrbs + UMI still stages the skipped-dedup BAM"
fi

echo "==> Phase 3: rastair 0.8 single-end warning"
expanded_to rastair_call_bwamem3 main.oxoflow "$TMPDIR_TEST/rastair-se.shell"
grep -q 'only calls properly paired reads' "$TMPDIR_TEST/rastair-se.shell" \
    || fail "rastair 0.8 call has no single-end warning"
grep -q 'Use --taps_caller rastair2 for single-end TAPS data' "$TMPDIR_TEST/rastair-se.shell" \
    || fail "the rastair 0.8 single-end warning does not name the alternative"

echo "==> Phase 3: NOMe GpC audit"
make_variant .phase3-nome.oxoflow nomeseq=true cytosine_report=true
expanded_to bismark_methylationextractor .phase3-nome.oxoflow "$TMPDIR_TEST/nome-extract.shell"
grep -q -- '--CX' "$TMPDIR_TEST/nome-extract.shell" \
    || fail "NOMe extraction does not pass --CX"
expanded_to bismark_coverage2cytosine_nomeseq .phase3-nome.oxoflow "$TMPDIR_TEST/nome-cov.shell"
grep -q -- '--nome-seq' "$TMPDIR_TEST/nome-cov.shell" \
    || fail "NOMe coverage2cytosine does not pass --nome-seq"
grep -q 'NOMe.CpG' "$TMPDIR_TEST/nome-cov.shell" \
    || fail "NOMe coverage2cytosine does not produce the NOMe.CpG files"

echo "==> absolute fasta and out_dir paths"
FASTA_ABS="$PWD/test/fixtures/refs/genome.fa"
OUT_ABS="$PWD/abs-results"
make_variant .phase3-abs.oxoflow "fasta=$FASTA_ABS" "out_dir=$OUT_ABS"
expanded_to bismark_genomepreparation .phase3-abs.oxoflow "$TMPDIR_TEST/abs-genome.shell"
grep -q 'case "${OXO_CFG_FASTA}" in' "$TMPDIR_TEST/abs-genome.shell" \
    || fail "genome preparation has no absolute-path case for the fasta config envvar"
grep -q 'fasta_abs="${OXO_CFG_FASTA}"' "$TMPDIR_TEST/abs-genome.shell" \
    || fail "genome preparation does not use the absolute fasta path"
grep -qFx "export OXO_CFG_FASTA='$FASTA_ABS'" "$TMPDIR_TEST/abs-genome.shell" \
    || fail "genome preparation did not receive the absolute fasta config"
if grep -qF 'ln -sf "$PWD/${OXO_CFG_FASTA}"' "$TMPDIR_TEST/abs-genome.shell"; then
    fail "genome preparation still prefixes an absolute fasta with \$PWD"
fi
expanded_to multiqc .phase3-abs.oxoflow "$TMPDIR_TEST/abs-mqc.shell"
grep -q 'out_dir_abs="${OXO_CFG_OUT_DIR}"' "$TMPDIR_TEST/abs-mqc.shell" \
    || fail "MultiQC has no absolute out_dir case"
grep -qFx "export OXO_CFG_OUT_DIR='$OUT_ABS'" "$TMPDIR_TEST/abs-mqc.shell" \
    || fail "MultiQC did not receive the absolute out_dir config"
grep -q 'case "$src" in' "$TMPDIR_TEST/abs-mqc.shell" \
    || fail "MultiQC staging has no absolute input-path case"
# absolute cleanup must be relative-deletion based (engine safety guard)
grep -qF '(cd "$(dirname "'"$OUT_ABS"'/multiqc/bismark/multiqc_report.html")" && rm -rf multiqc_data)' "$TMPDIR_TEST/abs-mqc.shell" \
    || fail "MultiQC does not clean its absolute data dir with a relative deletion"
if grep -qF 'rm -rf '"$OUT_ABS" "$TMPDIR_TEST/abs-mqc.shell"; then
    fail "an absolute recursive deletion is still present"
fi
make_variant .phase3-abs-qual.oxoflow "out_dir=$OUT_ABS" run_qualimap=true
expanded_instance qualimap_bamqc qualimap_bamqc_cohort_S1 .phase3-abs-qual.oxoflow \
    "$TMPDIR_TEST/abs-qual.shell"
grep -qFx "export OXO_CFG_OUT_DIR='$OUT_ABS'" "$TMPDIR_TEST/abs-qual.shell" \
    || fail "qualimap did not receive the absolute out_dir config"
grep -qF '(cd "${OXO_CFG_OUT_DIR}"/bismark/qualimap/bamqc && rm -rf S1)' "$TMPDIR_TEST/abs-qual.shell" \
    || fail "qualimap does not clean its absolute output dir with a relative deletion"

echo "==> single-end mode: engine metadata capability probe"
# Metadata binding ({meta.*} + [workflow] metadata_file) landed in the engine
# after the 0.16.0 release. Old engines render the placeholder literally in
# the dry-run plan; the resolved engine bakes the metadata row in. The
# single-end dry-run below needs the resolved engine, so skip it otherwise.
# Engine 0.38 exits 1 for a non-runnable plan; the probe only inspects whether
# {meta.*} was resolved, and the single-end branch below is skipped when the
# placeholder remains.
"$OXO" dry-run test/fixtures/metaprobe/probe.oxoflow > "$TMPDIR_TEST/metaprobe.txt" 2>&1 || true
if grep -q '{meta\.' "$TMPDIR_TEST/metaprobe.txt"; then
    echo "SKIP single-end test (engine does not resolve {meta.*}; needs oxo-flow >= 0.17.0)"
else
    echo "==> single-end mode dry-run (metadata_file + single_end_mode = true, sample S3)"
    # Materialize the single-end configuration: metadata_file is active by
    # default; switch single_end_mode on so SE rows route to the SE chain.
    sed -e 's/^single_end_mode = false$/single_end_mode = true/' \
        main.oxoflow > .se-tmp.oxoflow
    trap cleanup_on_exit EXIT
    "$OXO" dry-run .se-tmp.oxoflow --samples @test/fixtures/samples_se.tsv > "$TMPDIR_TEST/sedry.txt" 2>&1
    grep -qE "would (run|execute)" "$TMPDIR_TEST/sedry.txt"
    # the single-end chain runs for S3 ...
    for se_rule in trimgalore_se bismark_align_se bismark_deduplicate_se bismark_methylationextractor_se bismark_report_se; do
        assert_runs "$TMPDIR_TEST/sedry.txt" "$se_rule" "single-end chain does not run $se_rule"
    done
    # ... with the 5.0.0 raw + trimmed FastQC reports and JSON logs ...
    grep -q -- '--fastqc_raw --fastqc' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end Trim Galore does not request raw + trimmed FastQC"
    grep -q -- 'S3.fastq.gz_trimming_report.json' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end Trim Galore JSON reports are not produced"
    grep -q -- 'S3_raw_fastqc.html' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end raw FastQC output is not written"
    # ... and the paired-end chain stays off. Since engine 0.17.0 (#293/#239)
    # when-false instances are pruned from the plan instead of being listed
    # with [skip: when condition false], so assert they never run.
    for pe_rule in fastqc trimgalore bismark_align bismark_deduplicate bismark_methylationextractor bismark_report; do
        if grep -qE "${pe_rule}_cohort_S3 +\[(run:|skip: optional inputs missing\])" "$TMPDIR_TEST/sedry.txt"; then
            echo "FAIL: ${pe_rule}_cohort_S3 should not run in single-end mode"; exit 1
        fi
    done
    # Single-end samples fail fast in Bismark's 5-Base/TAPS mode (upstream
    # validates this per sample); the error rule is selected for S3.
    "$OXO" dry-run .se-tmp.oxoflow --samples @test/fixtures/samples_se.tsv taps=true > "$TMPDIR_TEST/se5base.txt" 2>&1
    assert_runs "$TMPDIR_TEST/se5base.txt" bismark_5base_se_error \
        "single-end + Bismark 5-Base/TAPS mode does not select the per-sample error rule"
    if grep -qE 'bismark_align_5base_cohort_S3 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/se5base.txt"; then
        fail "single-end sample still runs the paired-end Bismark 5-Base alignment"
    fi
fi

echo "==> review MEDIUM 7: every Phase 3 branch expands to non-empty, valid bash"
cp main.oxoflow .phase3-check-default.oxoflow
make_variant .phase3-check-bis5.oxoflow aligner=bismark taps=true
make_variant .phase3-check-bwameth.oxoflow aligner=bwameth all_contexts=true with_umi=true skip_deduplication=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-check-bwamem.oxoflow aligner=bwamem with_umi=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-check-rrbs.oxoflow aligner=bwameth rrbs=true
make_variant .phase3-check-skipdedup.oxoflow skip_deduplication=true
make_variant .phase3-check-umi.oxoflow with_umi=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-check-umi-b3.oxoflow aligner=bwamem3 taps=true with_umi=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-check-umi-b3n.oxoflow aligner=bwamem3 taps=true with_umi=true skip_deduplication=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-check-sieve.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true \
    run_methylsieve=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    collecthsmetrics=true run_riker=true run_methurator=true run_methylation_summary=true
make_variant .phase3-check-panels.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true \
    run_targeted_sequencing=true target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true \
    run_methylation_summary=true run_riker=true run_methurator=true run_methylsieve=true
make_variant .phase3-check-control.oxoflow run_methylation_summary=true \
    control_fasta=test/fixtures/refs/controls.fa control_contigs=chr1
make_variant .phase3-check-unmapped.oxoflow unmapped=true
make_se_variant .phase3-check-se.oxoflow aligner=bismark skip_deduplication=true unmapped=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed run_riker=true collecthsmetrics=true
make_se_variant .phase3-check-se-umi.oxoflow aligner=bismark with_umi=true umi_read_structure='8M+T'
for variant in default bis5 bwameth bwamem rrbs skipdedup umi umi-b3 umi-b3n sieve panels control unmapped se se-umi; do
    "$OXO" debug ".phase3-check-$variant.oxoflow" > "$TMPDIR_TEST/check-$variant.debug" 2>&1 \
        || fail "debug failed for the $variant branch variant"
done
python3 -I test/check_expanded_shells.py "$TMPDIR_TEST"/check-*.debug \
    || fail "a Phase 3 rule has no non-empty, syntactically valid expanded shell"

echo "==> review HIGH 1: UMI + skip_trimming aligns the fgumi-stripped reads"
make_variant .phase3-reg-umi-skip.oxoflow with_umi=true skip_trimming=true \
    umi_read_structure='8M+T 8M+T' combined_index=false
"$OXO" dry-run .phase3-reg-umi-skip.oxoflow --samples first:1 > "$TMPDIR_TEST/reg-h1-plan.txt" 2>&1
for rule in umi_check fgumi_extract fgumi_fastq; do
    assert_runs "$TMPDIR_TEST/reg-h1-plan.txt" "$rule" "UMI + skip_trimming does not run $rule"
done
for aligner in bwameth bwamem; do
    make_variant ".phase3-reg-umi-skip-$aligner.oxoflow" aligner="$aligner" with_umi=true \
        skip_trimming=true umi_read_structure='8M+T 8M+T'
    "$OXO" dry-run ".phase3-reg-umi-skip-$aligner.oxoflow" --samples first:1 \
        > "$TMPDIR_TEST/reg-h1-$aligner.txt" 2>&1
    assert_runs "$TMPDIR_TEST/reg-h1-$aligner.txt" fgumi_fastq \
        "UMI + skip_trimming on $aligner does not run fgumi_fastq"
done
expanded_instance bismark_align bismark_align_cohort_S1 .phase3-reg-umi-skip.oxoflow "$TMPDIR_TEST/reg-h1.sh"
SB="$TMPDIR_TEST/reg-h1-sb"
mkdir -p "$SB/refs/BismarkIndex" "$SB/results/fgumi" "$SB/results/trimgalore" \
    "$SB/results/bismark/alignments/logs" "$SB/test/fixtures/raw" "$SB/stubs"
: > "$SB/results/fgumi/S1.umi_extract_1.fastq.gz"
: > "$SB/results/fgumi/S1.umi_extract_2.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
touch S1_1_val_1_bismark_bt2_pe.bam S1_1_val_1_bismark_bt2_PE_report.txt
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" bash "$TMPDIR_TEST/reg-h1.sh" ) \
    > "$TMPDIR_TEST/reg-h1-run.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-h1-run.txt" >&2; fail "the UMI + skip_trimming Bismark shell failed"; }
[ "$(readlink "$SB/S1_1_val_1.fq.gz")" = "results/fgumi/S1.umi_extract_1.fastq.gz" ] \
    || fail "UMI + skip_trimming stages R1 from the raw pair, not the fgumi FASTQ"
[ "$(readlink "$SB/S1_2_val_2.fq.gz")" = "results/fgumi/S1.umi_extract_2.fastq.gz" ] \
    || fail "UMI + skip_trimming stages R2 from the raw pair, not the fgumi FASTQ"
grep -q -- '-1 S1_1_val_1.fq.gz -2 S1_2_val_2.fq.gz' "$SB/bismark.log" \
    || fail "Bismark is not invoked on the fgumi-stripped staged reads"

# bwameth and bwa-mem must use the same fgumi fallbacks (indices 7/8 for the
# pair, 9 for the single-end read) and bwa-mem must emit a real BAM.
for aligner in bwameth bwamem; do
    if [ "$aligner" = bwameth ]; then
        rule=bwameth_align
        tool=bwameth.py
    else
        rule=bwa_mem
        tool=bwa
    fi
    expanded_instance "$rule" "${rule}_cohort_S1" \
        ".phase3-reg-umi-skip-$aligner.oxoflow" "$TMPDIR_TEST/reg-h1-$aligner.sh"
    SB="$TMPDIR_TEST/reg-h1-$aligner-sb"
    mkdir -p "$SB/results/fgumi" "$SB/results/trimgalore" "$SB/results/$aligner/alignments" \
        "$SB/test/fixtures/raw" "$SB/test/fixtures/refs" "$SB/stubs"
    : > "$SB/results/fgumi/S1.umi_extract_1.fastq.gz"
    : > "$SB/results/fgumi/S1.umi_extract_2.fastq.gz"
    : > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
    : > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
    : > "$SB/test/fixtures/refs/genome.fa"
    if [ "$aligner" = bwameth ]; then
        mkdir -p "$SB/refs/BwamethIndex"
        : > "$SB/refs/BwamethIndex/genome.fa"
    else
        mkdir -p "$SB/refs/BwaMemIndex"
        : > "$SB/refs/BwaMemIndex/genome.amb"
    fi
    make_stub "$SB/stubs/$tool" <<'STUB'
#!/usr/bin/env bash
printf '%s
' "$*" >> "$STUB_LOG"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\nr1\t0\tchr1\t1\t60\t10M\t*\t0\t0\tACGTACGTAC\t**********\n'
STUB
    make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
if [ "$1" = view ] || [ "$1" = sort ]; then
    out=""
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
    done
    cat > /dev/null
    [ -n "$out" ] && printf 'BAM\001' > "$out"
fi
STUB
    ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
        bash "$TMPDIR_TEST/reg-h1-$aligner.sh" ) > "$TMPDIR_TEST/reg-h1-$aligner-run.txt" 2>&1 \
        || { cat "$TMPDIR_TEST/reg-h1-$aligner-run.txt" >&2; fail "the UMI + skip_trimming $aligner shell failed"; }
    grep -q 'results/fgumi/S1.umi_extract_1.fastq.gz' "$SB/calls.log" \
        || fail "UMI + skip_trimming $aligner does not align the fgumi R1"
    grep -q 'results/fgumi/S1.umi_extract_2.fastq.gz' "$SB/calls.log" \
        || fail "UMI + skip_trimming $aligner does not align the fgumi R2"
    [ "$(od -An -t x1 -N4 "$SB/results/$aligner/alignments/S1.bam" | tr -d ' \n')" = "42414d01" ] \
        || fail "the UMI + skip_trimming $aligner output is not a BAM"
done

echo "==> review HIGH 2: the bwa-mem UMI route leaves alignments in input order"
make_variant .phase3-reg-bwamem-umi.oxoflow aligner=bwamem with_umi=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-reg-bwamem.oxoflow aligner=bwamem
expanded_instance bwa_mem bwa_mem_cohort_S1 .phase3-reg-bwamem-umi.oxoflow "$TMPDIR_TEST/reg-h2-umi.sh"
expanded_instance bwa_mem bwa_mem_cohort_S1 .phase3-reg-bwamem.oxoflow "$TMPDIR_TEST/reg-h2-plain.sh"
for mode in umi plain; do
    SB="$TMPDIR_TEST/reg-h2-$mode"
    mkdir -p "$SB/refs/BwaMemIndex" "$SB/results/trimgalore" "$SB/results/bwamem/alignments" "$SB/stubs"
    : > "$SB/refs/BwaMemIndex/genome.amb"
    : > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
    : > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
    make_stub "$SB/stubs/bwa" <<'STUB'
#!/usr/bin/env bash
printf 'bwa %s\n' "$*" >> "$STUB_LOG"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\nr1\t0\tchr1\t1\t60\t10M\t*\t0\t0\tACGTACGTAC\t**********\n'
STUB
    make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
if [ "$1" = view ] || [ "$1" = sort ]; then
    out=""
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
    done
    cat > /dev/null
    [ -n "$out" ] && printf 'BAM\001' > "$out"
fi
STUB
    ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-h2-$mode.sh" ) \
        > "$TMPDIR_TEST/reg-h2-$mode.txt" 2>&1 \
        || { cat "$TMPDIR_TEST/reg-h2-$mode.txt" >&2; fail "the bwa-mem $mode shell failed"; }
done
grep -q '^bwa ' "$TMPDIR_TEST/reg-h2-umi/calls.log" || fail "the bwa-mem UMI route did not run bwa"
if grep -q '^samtools sort ' "$TMPDIR_TEST/reg-h2-umi/calls.log"; then
    fail "the bwa-mem UMI route coordinate-sorts before fgumi zipper"
fi
grep -q '^samtools view ' "$TMPDIR_TEST/reg-h2-umi/calls.log" \
    || fail "the bwa-mem UMI route does not emit BAM through samtools view"
[ "$(od -An -t x1 -N4 "$TMPDIR_TEST/reg-h2-umi/results/bwamem/alignments/S1.bam" | tr -d ' \n')" = "42414d01" ] \
    || fail "the bwa-mem UMI route writes SAM text, not a BAM"
if ! grep -q '^samtools sort ' "$TMPDIR_TEST/reg-h2-plain/calls.log"; then
    fail "the non-UMI bwa-mem route no longer sorts its alignment"
fi

echo "==> review HIGH 3: UMI + skip_deduplication still stages the bwameth BAM"
make_variant .phase3-reg-umi-skipdedup.oxoflow aligner=bwameth with_umi=true \
    skip_deduplication=true umi_read_structure='8M+T 8M+T'
"$OXO" dry-run .phase3-reg-umi-skipdedup.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/reg-h3-plan.txt" 2>&1
for rule in bwa_stage_skipdedup methyldackel_extract methyldackel_mbias; do
    assert_runs "$TMPDIR_TEST/reg-h3-plan.txt" "$rule" \
        "UMI + skip_deduplication prunes $rule"
done
if grep -qE 'picard_markduplicates_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/reg-h3-plan.txt"; then
    fail "UMI + skip_deduplication still runs Picard MarkDuplicates"
fi
expanded_instance bwa_stage_skipdedup bwa_stage_skipdedup_cohort_S1 \
    .phase3-reg-umi-skipdedup.oxoflow "$TMPDIR_TEST/reg-h3.sh"
SB="$TMPDIR_TEST/reg-h3-sb"
mkdir -p "$SB/results/bwameth/alignments"
: > "$SB/results/bwameth/alignments/S1.sorted.bam"
: > "$SB/results/bwameth/alignments/S1.sorted.bam.bai"
( cd "$SB" && bash "$TMPDIR_TEST/reg-h3.sh" ) > "$TMPDIR_TEST/reg-h3-run.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-h3-run.txt" >&2; fail "the UMI + skip_deduplication staging shell failed"; }
[ -L "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam" ] \
    || fail "UMI + skip_deduplication does not publish the canonical markdup BAM"
[ -L "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai" ] \
    || fail "UMI + skip_deduplication does not publish the canonical markdup BAI"
case "$(readlink "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam")" in
    */results/bwameth/alignments/S1.sorted.bam) ;;
    *) fail "bwa_stage_skipdedup BAM symlink does not resolve to the sorted alignment" ;;
esac
case "$(readlink "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai")" in
    */results/bwameth/alignments/S1.sorted.bam.bai) ;;
    *) fail "bwa_stage_skipdedup BAI symlink does not resolve to the sorted alignment BAI" ;;
esac

echo "==> review HIGH 4: riker tolerates the absent hybcap per-target table"
make_variant .phase3-reg-riker.oxoflow run_riker=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed
expanded_instance riker_multi riker_multi_cohort_S1 .phase3-reg-riker.oxoflow "$TMPDIR_TEST/reg-h4.sh"
SB="$TMPDIR_TEST/reg-h4-sb"
mkdir -p "$SB/refs/FastaRef" "$SB/results/bismark/deduplicated" "$SB/results/riker" "$SB/stubs"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
make_stub "$SB/stubs/riker" <<'STUB'
#!/usr/bin/env bash
printf 'riker %s\n' "$*" >> "$STUB_LOG"
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           isize-histogram isize-metrics wgs-metrics wgs-coverage; do
    printf 'x\n' > "S1.$out.txt"
done
printf 'x\n' > S1.hybcap-metrics.txt
# riker 0.5.0 writes no per-target table for BED3 targets: absent on purpose.
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-h4.sh" ) \
    > "$TMPDIR_TEST/reg-h4-run.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-h4-run.txt" >&2; fail "riker + targeted failed on the absent hybcap per-target file"; }
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           isize-histogram isize-metrics wgs-metrics wgs-coverage hybcap-metrics; do
    [ -f "$SB/results/riker/S1.$out.txt" ] \
        || fail "riker + targeted did not publish S1.$out.txt"
done
[ ! -e "$SB/results/riker/S1.hybcap-per-target.txt" ] \
    || fail "the optional hybcap per-target table unexpectedly exists"
grep -q -- '--hybcap::targets' "$SB/calls.log" \
    || fail "riker did not receive the target BED for hybcap metrics"

echo "==> review MEDIUM: absolute out_dir keeps staged input paths absolute"
ABS_OUT="$TMPDIR_TEST/abs-out"
make_variant .phase3-reg-abs-sieve.oxoflow aligner=bwamem3 taps=true run_methylsieve=true \
    "out_dir=$ABS_OUT"
expanded_instance methylsieve methylsieve_cohort_S1 .phase3-reg-abs-sieve.oxoflow \
    "$TMPDIR_TEST/reg-abs-sieve.sh"
SB="$TMPDIR_TEST/reg-abs-sieve-sb"
mkdir -p "$SB/refs/FastaRef" "$ABS_OUT/methylsieve/collate" "$SB/stubs" "$SB/bin"
cp -R bin/. "$SB/bin/"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$ABS_OUT/methylsieve/collate/S1.collated.bam"
make_stub "$SB/stubs/methylsieve" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
in=""; ref=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--input" ] && in=${args[$((i + 1))]}
    [ "${args[$i]}" = "--reference" ] && ref=${args[$((i + 1))]}
done
[ -f "$in" ] || { echo "methylsieve input does not exist: $in" >&2; exit 1; }
[ -f "$ref" ] || { echo "methylsieve reference does not exist: $ref" >&2; exit 1; }
printf 'BAM\001' > S1.masked.bam
printf 'scope\tn_evaluated\tCpG_meth_rate\tCpH_conv_rate\tCpA_conv_rate\tCpC_conv_rate\tCpT_conv_rate\tr1_mask_5p\tr2_mask_5p\tse_mask_5p\tse_mask_3p\n' > S1.summary.tsv
printf 'genome\t100\t0.5\t0\t0\t0\t0\t1\t2\t0\t0\n' >> S1.summary.tsv
printf 'read\tend\tcontext\tcycle\tn_total\tn_methylated\n' > S1.mbias.tsv
printf 'r1\t5p\tCpG\t1\t10\t5\n' >> S1.mbias.tsv
printf 'pdf\n' > S1.mbias.pdf
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-abs-sieve.sh" ) \
    > "$TMPDIR_TEST/reg-abs-sieve.log" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-abs-sieve.log" >&2; fail "methylsieve failed with an absolute out_dir"; }
[ -f "$ABS_OUT/methylsieve/S1/S1.summary.tsv" ] \
    || fail "methylsieve did not publish metrics under an absolute out_dir"
grep -q -- "$ABS_OUT/methylsieve/collate/S1.collated.bam" "$SB/calls.log" \
    || fail "methylsieve did not receive the absolute input path"

ABS_PLOT="$TMPDIR_TEST/abs-plot"
make_variant .phase3-reg-abs-methurator.oxoflow run_methurator=true "out_dir=$ABS_PLOT"
expanded_instance methurator_plot methurator_plot_cohort_S1 \
    .phase3-reg-abs-methurator.oxoflow "$TMPDIR_TEST/reg-abs-methurator.sh"
SB="$TMPDIR_TEST/reg-abs-methurator-sb"
mkdir -p "$SB/stubs" "$ABS_PLOT/methurator/summaries"
printf 'x\n' > "$ABS_PLOT/methurator/summaries/S1.yml"
make_stub "$SB/stubs/methurator" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
summary=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--summary" ] && summary=${args[$((i + 1))]}
done
[ -f "$summary" ] || { echo "methurator summary does not exist: $summary" >&2; exit 1; }
mkdir -p plots
printf '<html>\n' > plots/S1.html
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-abs-methurator.sh" ) \
    > "$TMPDIR_TEST/reg-abs-methurator.log" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-abs-methurator.log" >&2; fail "methurator plot failed with an absolute out_dir"; }
[ -f "$ABS_PLOT/methurator/plots/S1/S1.html" ] \
    || fail "methurator plot did not publish its report under an absolute out_dir"
grep -q -- "$ABS_PLOT/methurator/summaries/S1.yml" "$SB/calls.log" \
    || fail "methurator plot did not receive the absolute summary path"

echo "==> review HIGH 5: multi-panel MethylDackel files keep their context names"
make_variant .phase3-reg-panels.oxoflow aligner=bwameth all_contexts=true \
    run_targeted_sequencing=true target_panels_manifest=test/fixtures/refs/panels.tsv \
    run_methylation_summary=true
expanded_instance filter_bedgraph_panels filter_bedgraph_panels_cohort_S1 \
    .phase3-reg-panels.oxoflow "$TMPDIR_TEST/reg-h5.sh"
SB="$TMPDIR_TEST/reg-h5-sb"
mkdir -p "$SB/results/methyldackel" "$SB/results/targeted/panels/widened" "$SB/stubs" \
    "$SB/test/fixtures/refs"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
for ctx in CpG CHG CHH; do
    printf 'chr1\t500\t501\t50\t1\t1\n' > "$SB/results/methyldackel/S1.markdup.sorted_$ctx.bedGraph"
done
mkdir -p "$SB/results/bismark/methylation_calls/bedGraph"
printf 'chr1\t500\t501\t50\t1\t1\n' \
    | gzip > "$SB/results/bismark/methylation_calls/bedGraph/S1_1_val_1_bismark_bt2_pe.deduplicated.bedGraph.gz"
: > "$SB/results/targeted/panels/widened/panel_a.widened.bed"
: > "$SB/results/targeted/panels/widened/panel_b.widened.bed"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
a=""
prev=""
for arg in "$@"; do
    [ "$prev" = "-a" ] && a=$arg
    prev=$arg
done
if [ "$a" = stdin ]; then cat; else cat "$a"; fi
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/reg-h5.sh" ) \
    > "$TMPDIR_TEST/reg-h5-run.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-h5-run.txt" >&2; fail "the multi-panel bedGraph filter failed"; }
PANEL_OUT="$SB/results/targeted/panels/bedgraph/S1"
for ctx in CpG CHG CHH; do
    [ -f "$PANEL_OUT/S1.markdup.sorted_$ctx.panel_a.targeted.bedGraph" ] \
        || fail "the panel filter does not name the $ctx file <base>.<panel>.targeted.bedGraph"
done
if ls "$PANEL_OUT"/S1.markdup.sorted_*.bedGraph.panel_a.targeted.bedGraph > /dev/null 2>&1; then
    fail "the panel filter keeps the MethylDackel .bedGraph extension in the prefix"
fi
[ -f "$PANEL_OUT/S1_1_val_1_bismark_bt2_pe.deduplicated.bedGraph.panel_a.targeted.bedGraph" ] \
    || fail "a gzipped Bismark bedGraph does not keep the upstream .bedGraph prefix"
( cd "$SB" && "$REPO_ROOT/bin/methylation_summary.sh" -f bedgraph -n methyldackel -l panel_a -- S1 \
    results/targeted/panels/bedgraph/S1/*.panel_a.targeted.bedGraph ) > /dev/null 2>&1 \
    || fail "the methylation summary cannot read the filtered panel files from the sandbox"
awk -F '\t' '$1 == "S1" && $3 == 2 && $5 != "" && $6 != "" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/S1.methyldackel_panel_a_generalstats_mqc.tsv" \
    || fail "CHG/CHH panel calls are summarised as CpG (CpG sites should be 2, CHG/CHH non-empty)"

echo "==> review HIGH 6: two samples cannot steal each other's summary scratch files"
expanded_instance methylation_summary methylation_summary_cohort_S1 main.oxoflow "$TMPDIR_TEST/reg-h6-s1.sh"
expanded_instance methylation_summary methylation_summary_cohort_S2 main.oxoflow "$TMPDIR_TEST/reg-h6-s2.sh"
SB="$TMPDIR_TEST/reg-h6-sb"
mkdir -p "$SB/bin" "$SB/tmp" "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/results/methylation_summary"
cp -R bin/. "$SB/bin/"
for sample in S1 S2; do
    { printf 'chr1\t500\t501\t50\t1\t1\n'; printf 'chr1\t600\t601\t100\t2\t0\n'; } \
        | gzip > "$SB/results/bismark/methylation_calls/methylation_coverage/${sample}_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
done
( cd "$SB" && TMPDIR="$SB/tmp" OXO_TEST_SUMMARY_SLEEP=2 bash "$TMPDIR_TEST/reg-h6-s1.sh" ) \
    > "$TMPDIR_TEST/reg-h6-s1.log" 2>&1 &
H6_PID1=$!
( cd "$SB" && TMPDIR="$SB/tmp" OXO_TEST_SUMMARY_SLEEP=2 bash "$TMPDIR_TEST/reg-h6-s2.sh" ) \
    > "$TMPDIR_TEST/reg-h6-s2.log" 2>&1 &
H6_PID2=$!
H6_RC=0
wait "$H6_PID1" || H6_RC=1
wait "$H6_PID2" || H6_RC=1
if [ "$H6_RC" -ne 0 ]; then
    cat "$TMPDIR_TEST/reg-h6-s1.log" "$TMPDIR_TEST/reg-h6-s2.log" >&2
    fail "concurrent per-sample methylation summaries failed"
fi
for sample in S1 S2; do
    [ -f "$SB/results/methylation_summary/$sample/$sample.bismark_generalstats_mqc.tsv" ] \
        || fail "concurrent summaries lost $sample's MultiQC table"
    [ -f "$SB/results/methylation_summary/$sample/$sample.bismark_beta_hist_mqc.tsv" ] \
        || fail "concurrent summaries lost $sample's beta histogram"
done
if find "$SB" -maxdepth 1 -name '.methylation-summary*' | grep -q .; then
    fail "a per-sample methylation summary left a shared scratch directory behind"
fi
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "a per-sample methylation summary left its private scratch directory behind"
fi

echo "==> review MEDIUM 8: methylsieve region tables are collected case-insensitively"
SB="$TMPDIR_TEST/reg-m8"
mkdir -p "$SB/scratch" "$SB/out"
printf 'a\n' > "$SB/scratch/S1.methylsieve_panel_emptyregion_mqc.tsv"
printf 'b\n' > "$SB/scratch/S1.methylsieve_panel_emptyregion_mqc.yaml"
bin/collect_mqc_outputs.sh "$SB/out" "$SB/scratch" \
    || fail "the MultiQC collector rejects a lowercase region id"
[ -f "$SB/out/S1.methylsieve_panel_emptyregion_mqc.tsv" ] \
    || fail "the uppercase region label lost its MultiQC TSV"
[ -f "$SB/out/S1.methylsieve_panel_emptyregion_mqc.yaml" ] \
    || fail "the uppercase region label lost its MultiQC YAML"
expanded_instance methylsieve_regions methylsieve_regions_cohort_S1 \
    .phase3-check-sieve.oxoflow "$TMPDIR_TEST/reg-m8-sieve.sh"
grep -q 'collect_mqc_outputs.sh' "$TMPDIR_TEST/reg-m8-sieve.sh" \
    || fail "the methylsieve region rule does not use the case-insensitive collector"

echo "==> review MEDIUM 9: control FASTA validation (checkControlFasta)"
printf '>dup\nACGT\n>dup\nACGT\n' > "$TMPDIR_TEST/control-dup.fa"
printf '>bad!name\nACGT\n' > "$TMPDIR_TEST/control-bad.fa"
printf '>empty\n>ok\nACGT\n' > "$TMPDIR_TEST/control-emptyrec.fa"
: > "$TMPDIR_TEST/control-none.fa"
{ printf '>big\n'; head -c 10000001 /dev/zero | tr '\0' 'A'; } > "$TMPDIR_TEST/control-big.fa"
control_check_run() {
    local name=$1 expected=$2 file=$3 rc
    rm -rf .oxo-flow
    rm -f refs/control_fasta.checked
    rc=0
    "$OXO" run main.oxoflow --samples first:1 -t control_fasta_check \
        "control_fasta=$file" > "$TMPDIR_TEST/control-$name.log" 2>&1 || rc=$?
    if [ "$rc" -eq 0 ]; then
        fail "control_fasta_check accepted: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/control-$name.log" \
        || { cat "$TMPDIR_TEST/control-$name.log" >&2; fail "control_fasta_check rejection for $name lacks: $expected"; }
}
control_check_run dup 'names these sequences more than once: dup' "$TMPDIR_TEST/control-dup.fa"
control_check_run bad "may only hold letters, digits and ._:|+@~-, got: 'bad!name'" "$TMPDIR_TEST/control-bad.fa"
control_check_run empty 'these records have no sequence: empty' "$TMPDIR_TEST/control-emptyrec.fa"
control_check_run none 'holds no sequences' "$TMPDIR_TEST/control-none.fa"
rm -rf .oxo-flow
rm -f refs/control_fasta.checked
"$OXO" run main.oxoflow --samples first:1 -t control_fasta_check \
    control_fasta=test/fixtures/refs/controls.fa > "$TMPDIR_TEST/control-valid.log" 2>&1 \
    || fail "control_fasta_check rejected the valid control FASTA"
[ -f refs/control_fasta.checked ] || fail "control_fasta_check did not write its marker for a valid FASTA"
# The engine does not surface stderr from successful rules, so run the
# expanded (system-environment) shell directly to observe the warning.
make_variant .phase3-reg-control-big.oxoflow "control_fasta=$TMPDIR_TEST/control-big.fa"
expanded_instance control_fasta_check control_fasta_check \
    .phase3-reg-control-big.oxoflow "$TMPDIR_TEST/control-big.sh"
mkdir -p "$TMPDIR_TEST/control-big-sb"
( cd "$TMPDIR_TEST/control-big-sb" && bash "$TMPDIR_TEST/control-big.sh" ) \
    > "$TMPDIR_TEST/control-big.log" 2>&1 \
    || fail "control_fasta_check rejected a large (only warned) control FASTA"
grep -q 'is 10 MB' "$TMPDIR_TEST/control-big.log" \
    || fail "control_fasta_check does not warn about a >10 MB control FASTA"
[ -f "$TMPDIR_TEST/control-big-sb/refs/control_fasta.checked" ] \
    || fail "control_fasta_check did not accept the large control FASTA"

echo "==> review MEDIUM 10: raw_taps is a distinct, used TAPS fixture"
for mate in 1 2; do
    if cmp -s "test/fixtures/raw/S1_R$mate.fastq.gz" "test/fixtures/raw_taps/S1_R$mate.fastq.gz"; then
        fail "test/fixtures/raw_taps/S1_R$mate.fastq.gz is still byte-identical to raw"
    fi
done
gzip -cd test/fixtures/raw_taps/S1_R1.fastq.gz > "$TMPDIR_TEST/raw-taps-r1.fastq"
head -n 1 "$TMPDIR_TEST/raw-taps-r1.fastq" | grep -q 'TAPS' \
    || fail "the raw_taps fixture carries no TAPS read names"
"$OXO" dry-run main.oxoflow --samples first:1 raw_dir=test/fixtures/raw_taps \
    aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true \
    > "$TMPDIR_TEST/reg-m10.txt" 2>&1
grep -q 'test/fixtures/raw_taps' "$TMPDIR_TEST/reg-m10.txt" \
    || fail "no suite plan uses the raw_taps fixture"

echo "==> review LOW 11: the methurator MultiQC table keeps every coverage row"
make_variant .phase3-reg-methurator.oxoflow run_methurator=true
expanded_instance multiqc multiqc .phase3-reg-methurator.oxoflow "$TMPDIR_TEST/reg-l11-all.sh"
{
    grep '^export OXO_CFG_' "$TMPDIR_TEST/reg-l11-all.sh"
    sed -n '/^# methurator custom content/,/^# Multi-panel targeted sequencing/p' \
        "$TMPDIR_TEST/reg-l11-all.sh"
} > "$TMPDIR_TEST/reg-l11-block.sh"
[ -s "$TMPDIR_TEST/reg-l11-block.sh" ] || fail "the methurator MultiQC block is empty"
SB="$TMPDIR_TEST/reg-l11-sb"
mkdir -p "$SB/multiqc_work" "$SB/results/methurator/summaries"
cat > "$SB/results/methurator/summaries/S1.yml" <<'YML'
- minimum_coverage: 1
  reads: 100
  asymptote(1000t): 0.5
  data:
- minimum_coverage: 10
  reads: 500
  asymptote(1000t): 0.7
  data:
- minimum_coverage: 15
  reads: 594
  asymptote(1000t): 0.8
  data:
YML
( cd "$SB" && WORK="$SB/multiqc_work" bash "$TMPDIR_TEST/reg-l11-block.sh" ) \
    || fail "the methurator MultiQC staging block failed"
for cov in 1 10 15; do
    grep -q "S1 @${cov}x" "$SB/multiqc_work/methurator_mqc.tsv" \
        || fail "the methurator MultiQC table dropped the ${cov}x row"
done
awk -F '\t' '$0 ~ /^#/ || $1 == "Sample" { next } { key = $1; if (seen[key]++) dup = 1 } END { exit dup ? 1 : 0 }' \
    "$SB/multiqc_work/methurator_mqc.tsv" \
    || fail "the methurator MultiQC table collapses coverage rows onto one key"

echo "==> review LOW 12: the per-panel MultiQC config carries module_order/table_columns_visible"
make_variant .phase3-reg-panelconfig.oxoflow run_targeted_sequencing=true \
    "target_panels_manifest=$PWD/test/fixtures/refs/panels.tsv" collecthsmetrics=true
expanded_instance target_panels_multiqc_config target_panels_multiqc_config \
    .phase3-reg-panelconfig.oxoflow "$TMPDIR_TEST/reg-l12.sh"
SB="$TMPDIR_TEST/reg-l12-sb"
mkdir -p "$SB"
( cd "$SB" && bash "$TMPDIR_TEST/reg-l12.sh" ) || fail "the per-panel MultiQC config generator failed"
CFG="$SB/results/targeted/panels/multiqc_config_target_panels.yml"
grep -q '^module_order:' "$CFG" || fail "the per-panel MultiQC config has no module_order"
grep -q '^table_columns_visible:' "$CFG" || fail "the per-panel MultiQC config has no table_columns_visible"
grep -q '"HsMetrics: panel_a: HsMetrics": false' "$CFG" \
    || fail "the per-panel MultiQC config does not hide the merged HsMetrics columns"
line_of() { grep -n -- "$1" "$CFG" | cut -d: -f1 | head -n 1; }
B_ORDER=$(line_of '^  - bismark$')
R_ORDER=$(line_of '^  - riker$')
C_ORDER=$(line_of '^  - custom_content$')
Q_ORDER=$(line_of '^  - qualimap$')
P_ORDER=$(line_of '^  - preseq$')
BC_ORDER=$(line_of '^  - bcftools$')
S_ORDER=$(line_of '^  - samtools$')
FR_ORDER=$(line_of 'name: "FastQC (raw)"')
T_ORDER=$(line_of '^  - trim_galore$')
FT_ORDER=$(line_of 'name: "FastQC (trimmed)"')
for order in "$B_ORDER" "$R_ORDER" "$C_ORDER" "$Q_ORDER" "$P_ORDER" "$BC_ORDER" \
             "$S_ORDER" "$FR_ORDER" "$T_ORDER" "$FT_ORDER"; do
    [ -n "$order" ] || fail "the per-panel MultiQC module_order is incomplete"
done
[ "$B_ORDER" -lt "$R_ORDER" ] && [ "$R_ORDER" -lt "$C_ORDER" ] \
    && [ "$C_ORDER" -lt "$Q_ORDER" ] && [ "$Q_ORDER" -lt "$P_ORDER" ] \
    && [ "$P_ORDER" -lt "$BC_ORDER" ] && [ "$BC_ORDER" -lt "$S_ORDER" ] \
    && [ "$S_ORDER" -lt "$FR_ORDER" ] && [ "$FR_ORDER" -lt "$T_ORDER" ] \
    && [ "$T_ORDER" -lt "$FT_ORDER" ] \
    || fail "the per-panel MultiQC module_order is not the upstream order"

echo "==> review LOW 13/14: excluded scope and environment comments stay current"
grep -q 'methurator error-ignore' metadata.json \
    || fail "metadata.json still does not name the excluded methurator error-ignore policy"
if grep -q 'Only the upstream mouse test_taps dataset and the riker PDF/RNA/BigWig extras remain excluded' metadata.json; then
    fail "metadata.json still carries the stale exclusion sentence"
fi
if grep -q 'rastair2 summary mode only\|Phase 2 entries are wired' envs/upstream/methylation_summary.yaml config/multiqc_config.yml; then
    fail "a stale Phase 2-only environment/report comment is still present"
fi
grep -q 'Phase 3' envs/upstream/methylation_summary.yaml || fail "the methylation summary env comment does not mention Phase 3"
grep -q 'Phase 3' config/multiqc_config.yml || fail "the MultiQC config comment does not mention Phase 3"

echo "==> review LOW 15: single-panel labels are sanitised and controls gate minins on PE"
SINGLE_BED="$TMPDIR_TEST/My Panel! (v1).bed"
: > "$SINGLE_BED"
make_variant .phase3-reg-label.oxoflow run_targeted_sequencing=true "target_regions_file=$SINGLE_BED"
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-reg-label.oxoflow "$TMPDIR_TEST/reg-l15.sh"
SB="$TMPDIR_TEST/reg-l15-sb"
mkdir -p "$SB/bin" "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/results/methylation_summary"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > \
    "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
printf 'chr1\t500\t501\t50\t1\t1\n' > \
    "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
( cd "$SB" && bash "$TMPDIR_TEST/reg-l15.sh" ) > "$TMPDIR_TEST/reg-l15.log" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-l15.log" >&2; fail "the single-panel labelled summary failed"; }
if find "$SB/results/methylation_summary/S1" -name '*My Panel*' | grep -q .; then
    fail "the single-panel label leaked its punctuation into the output names"
fi
find "$SB/results/methylation_summary/S1" -name '*my_panel*' | grep -q . \
    || fail "the single-panel label was not sanitised into the output names"

make_se_variant .phase3-reg-control-se.oxoflow control_fasta=test/fixtures/refs/controls.fa minins=100 maxins=500
expanded_instance control_bismark_calls control_bismark_calls_cohort_S3 \
    .phase3-reg-control-se.oxoflow "$TMPDIR_TEST/reg-l15-control.sh"
SB="$TMPDIR_TEST/reg-l15-control-sb"
mkdir -p "$SB/refs/ControlBismarkIndex" "$SB/results/trimgalore" \
    "$SB/results/controls/alignments" "$SB/results/controls/methylation_calls" "$SB/stubs"
: > "$SB/refs/ControlBismarkIndex/control.fa"
: > "$SB/results/trimgalore/S3_trimmed.fq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
printf 'Sequences analysed in total:\t100\nNumber of alignments with a unique best hit from the different alignments:\t200\n' > S3.controls_bismark_bt2_SE_report.txt
: > S3.controls_bismark_bt2.bam
STUB
make_stub "$SB/stubs/bismark_methylation_extractor" <<'STUB'
#!/usr/bin/env bash
printf 'extractor %s\n' "$*" >> "$STUB_LOG"
bam=$1
[ -f "$bam" ] || { echo "missing BAM argument: $bam" >&2; exit 1; }
printf 'CG\n' | gzip > S3.controls.bismark.cov.gz
printf 'splitting report\n' > S3.controls.bismark_bt2_splitting_report.txt
STUB
make_stub "$SB/stubs/coverage2cytosine" <<'STUB'
#!/usr/bin/env bash
printf 'cov2cyt %s\n' "$*" >> "$STUB_LOG"
printf 'CX\n' | gzip > S3.controls.CX_report.txt.gz
printf 'summary\n' > S3.controls.cytosine_context_summary.txt
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-l15-control.sh" ) \
    > "$TMPDIR_TEST/reg-l15-control.log" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-l15-control.log" >&2; fail "the single-end control alignment shell failed"; }
if grep -q -- '--minins\|--maxins' "$SB/calls.log"; then
    fail "the single-end control alignment still passes --minins/--maxins"
fi

# The paired-end control path must also hand the extractor a BAM that exists
# in its scratch cwd (it used to pass a project-root-relative path).
make_variant .phase3-reg-control-pe.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    minins=100 maxins=500
expanded_instance control_bismark_calls control_bismark_calls_cohort_S1 \
    .phase3-reg-control-pe.oxoflow "$TMPDIR_TEST/reg-control-pe.sh"
SB="$TMPDIR_TEST/reg-control-pe-sb"
mkdir -p "$SB/refs/ControlBismarkIndex" "$SB/results/trimgalore" \
    "$SB/results/controls/alignments" "$SB/results/controls/methylation_calls" "$SB/stubs"
: > "$SB/refs/ControlBismarkIndex/control.fa"
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
printf 'Sequence pairs analysed in total:\t100\nNumber of paired-end alignments with a unique best hit:\t200\n' > S1.controls_bismark_bt2_PE_report.txt
: > S1.controls_bismark_bt2.bam
STUB
make_stub "$SB/stubs/bismark_methylation_extractor" <<'STUB'
#!/usr/bin/env bash
printf 'extractor %s\n' "$*" >> "$STUB_LOG"
bam=$1
[ -f "$bam" ] || { echo "missing BAM argument: $bam" >&2; exit 1; }
printf 'CG\n' | gzip > S1.controls.bismark.cov.gz
printf 'splitting report\n' > S1.controls.bismark_bt2_pe_splitting_report.txt
STUB
make_stub "$SB/stubs/coverage2cytosine" <<'STUB'
#!/usr/bin/env bash
printf 'cov2cyt %s\n' "$*" >> "$STUB_LOG"
printf 'CX\n' | gzip > S1.controls.CX_report.txt.gz
printf 'summary\n' > S1.controls.cytosine_context_summary.txt
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/reg-control-pe.sh" ) \
    > "$TMPDIR_TEST/reg-control-pe.log" 2>&1 \
    || { cat "$TMPDIR_TEST/reg-control-pe.log" >&2; fail "the paired-end control alignment shell failed"; }
grep -q -- '--minins 100 --maxins 500' "$SB/calls.log" \
    || fail "the paired-end control alignment dropped --minins/--maxins"
grep -q '^extractor ' "$SB/calls.log" \
    || fail "the paired-end control extractor did not run"

echo "==> W40: private scratch isolation, derived QualiMap heap and unchanged strictness"
make_variant .phase3-w40-bismark.oxoflow run_qualimap=true run_preseq=true
make_variant .phase3-w40-bwameth.oxoflow aligner=bwameth run_qualimap=true run_preseq=true
make_variant .phase3-w40-bwamem.oxoflow aligner=bwamem run_qualimap=true
make_variant .phase3-w40-bwamem3.oxoflow aligner=bwamem3 run_qualimap=true run_preseq=true
make_variant .phase3-w40-bwamem3-picard.oxoflow aligner=bwamem3 dedup_tool=picard
make_variant .phase3-w40-umi-bwameth.oxoflow aligner=bwameth with_umi=true umi_read_structure='8M+T 8M+T'
make_variant .phase3-w40-targeted-bismark.oxoflow run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true run_methylation_summary=true
make_variant .phase3-w40-panels-bismark.oxoflow run_targeted_sequencing=true \
    target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true run_methylation_summary=true
make_variant .phase3-w40-rastair-bwameth.oxoflow aligner=bwameth taps=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
make_variant .phase3-w40-rastair-bwamem.oxoflow aligner=bwamem taps=true
make_variant .phase3-w40-rastair-bwamem3.oxoflow aligner=bwamem3 taps=true
make_variant .phase3-w40-rastair2-bwameth.oxoflow aligner=bwameth taps=true taps_caller=rastair2 \
    accept_rastair2_license=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    run_methylation_summary=true
make_variant .phase3-w40-rastair2-bwamem.oxoflow aligner=bwamem taps_caller=rastair2 accept_rastair2_license=true
make_variant .phase3-w40-controls.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    control_contigs=chr1 run_riker=true
make_variant .phase3-w40-hisat.oxoflow aligner=bismark_hisat known_splices=test/fixtures/refs/targets.bed
# Audit branches: comprehensive/SE extractors, MethyDackel contexts/methylKit
# on both bwa branches, and targeted bismark/bwameth filters (scratch templates
# and expanded-shell validity below).
make_variant .phase3-audit-comp.oxoflow comprehensive=true
make_se_variant .phase3-audit-se.oxoflow aligner=bismark
make_se_variant .phase3-audit-se-comp.oxoflow comprehensive=true
make_variant .phase3-audit-md-bwameth.oxoflow aligner=bwameth all_contexts=false methyl_kit=true
make_variant .phase3-audit-md-bwameth-all.oxoflow aligner=bwameth all_contexts=true
make_variant .phase3-audit-md-bwameth-bedgraph.oxoflow aligner=bwameth
make_variant .phase3-audit-md-bwameth-mk-all.oxoflow aligner=bwameth all_contexts=true methyl_kit=true
make_variant .phase3-audit-md-bwamem3.oxoflow aligner=bwamem3 all_contexts=false methyl_kit=true
make_variant .phase3-audit-md-bwamem3-all.oxoflow aligner=bwamem3 all_contexts=true
make_variant .phase3-audit-md-bwamem3-bedgraph.oxoflow aligner=bwamem3
make_variant .phase3-audit-md-bwamem3-mk-all.oxoflow aligner=bwamem3 all_contexts=true methyl_kit=true
make_variant .phase3-audit-target-bismark.oxoflow run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
make_variant .phase3-audit-target-bwameth.oxoflow aligner=bwameth all_contexts=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed
make_variant .phase3-audit-target-bwamem3.oxoflow aligner=bwamem3 \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    collecthsmetrics=true
for variant in bismark bwameth bwamem bwamem3 bwamem3-picard umi-bwameth targeted-bismark \
               panels-bismark rastair-bwameth rastair-bwamem rastair-bwamem3 rastair2-bwameth rastair2-bwamem controls hisat; do
    "$OXO" debug ".phase3-w40-$variant.oxoflow" > "$TMPDIR_TEST/w40-$variant.debug" 2>&1 \
        || fail "debug failed for the W40 $variant branch variant"
done
for variant in comp se se-comp md-bwameth md-bwameth-all md-bwameth-bedgraph \
               md-bwameth-mk-all md-bwamem3 md-bwamem3-all md-bwamem3-bedgraph \
               md-bwamem3-mk-all target-bismark target-bwameth target-bwamem3; do
    "$OXO" debug ".phase3-audit-$variant.oxoflow" > "$TMPDIR_TEST/check-audit-$variant.debug" 2>&1 \
        || fail "debug failed for the audit $variant branch variant"
done
python3 - "$TMPDIR_TEST" <<'PY' || fail "W40 scratch/QualiMap/strictness assertions failed"
import re
import sys
from pathlib import Path

tmp = Path(sys.argv[1])
text = Path("main.oxoflow").read_text()

SAMPLE = {
    "bismark_align", "bismark_align_se", "bwameth_align", "bwamem3_align_sorted",
    "samtools_sort", "samtools_sort_alignment", "samtools_sort_preseq",
    "picard_markduplicates", "picard_markduplicates_bwamem", "dupblaster", "mako",
    "picard_markduplicates_bwamem3", "rastair2_mbias_bwameth", "rastair2_mbias_bwamem",
    "rastair2_mbias_bwamem3", "rastair2_summary", "bismark_report", "bismark_report_se",
    "preseq_lcextrap", "preseq_lcextrap_alt", "preseq_lcextrap_bwamem3",
    "picard_addorreplacereadgroups", "picard_collecthsmetrics",
    "picard_collecthsmetrics_alt", "picard_collecthsmetrics_bwamem3",
    "rastair_mbias_bwameth", "rastair_mbias_bwamem", "rastair_mbias_bwamem3",
    "rastair_mbiasparser", "rastair_call_bwameth", "rastair_call_bwamem",
    "rastair_call_bwamem3", "rastair2_call", "bcftools_stats",
    "rastair_methylkit",
    "qualimap_bamqc", "qualimap_bamqc_alt", "qualimap_bamqc_bwamem3",
    "bedtools_intersect", "bedtools_intersect_bwameth", "bedtools_intersect_bwameth_chg",
    "bedtools_intersect_bwameth_chh", "filter_cov_targets",
    "bedtools_intersect_rastair", "bedtools_intersect_rastair2",
    "bismark_methylationextractor", "bismark_methylationextractor_comprehensive",
    "bismark_methylationextractor_se", "bismark_methylationextractor_se_comprehensive",
    "methyldackel_extract", "methyldackel_extract_allcontexts", "methyldackel_extract_methylkit",
    "methyldackel_extract_methylkit_allcontexts",
    "methyldackel_mbias", "methyldackel_extract_bwamem3",
    "methyldackel_extract_allcontexts_bwamem3", "methyldackel_extract_methylkit_bwamem3",
    "methyldackel_extract_methylkit_allcontexts_bwamem3",
    "methyldackel_mbias_bwamem3",
    "riker_multi", "riker_multi_se", "methurator_gtestimator", "methurator_plot",
    "control_bismark_calls", "methylation_summary", "methylsieve_collate",
    "methylsieve", "methylsieve_regions", "fgumi_sort_template",
    "fgumi_sort_coordinate", "fgumi_runall", "fgumi_sort_bwamem3",
    "fgumi_sort_bwamem3_nodedup", "filter_bedgraph_panels", "filter_cov_panels",
    "picard_collecthsmetrics_panels", "targeted_panels_methylation_summary",
    "targeted_methylation_summary_rastair2",
}
SINGLE = {
    "bwamem3_index", "bwamem3_index_high_memory", "bismark_summary", "picard_bedtointervallist",
    "widen_targets_cpg", "widen_targets_cpg_panels",
    "picard_createsequencedictionary", "multiqc_versions",
    "multiqc", "multiqc_bwameth", "multiqc_bwamem", "multiqc_bwamem3",
}
CONTIG = {"control_contigs_check"}
NONSTRICT = {
    "bwamem3_index", "bwamem3_index_high_memory", "bismark_align", "bismark_align_se", "bwameth_align",
    "bwamem3_align_sorted", "samtools_sort", "samtools_sort_alignment",
    "picard_markduplicates", "picard_markduplicates_bwamem", "dupblaster", "mako",
    "picard_markduplicates_bwamem3", "bismark_report", "bismark_report_se",
    "bismark_summary", "qualimap_bamqc", "qualimap_bamqc_alt",
    "qualimap_bamqc_bwamem3", "picard_bedtointervallist", "widen_targets_cpg",
    "control_contigs_check", "multiqc", "multiqc_bwameth", "multiqc_bwamem",
    "multiqc_bwamem3", "bedtools_intersect", "bedtools_intersect_bwameth",
    "bedtools_intersect_bwameth_chg", "bedtools_intersect_bwameth_chh",
    "filter_cov_targets",
}
STRICT = SAMPLE | SINGLE | CONTIG
STRICT = {
    r for r in STRICT
    if r not in NONSTRICT
}

def parse_rules(src):
    rules = {}
    cur = None
    in_rule = False
    in_shell = False
    buf = []
    for line in src.splitlines():
        if line.strip() == "[[rules]]":
            if cur is not None:
                rules[cur] = "\n".join(buf)
            cur = None
            in_rule = True
            in_shell = False
            buf = []
        elif in_rule and cur is None and line.startswith('name = "'):
            cur = line.split('"')[1]
        elif cur is not None and line.startswith('shell = """'):
            in_shell = True
        elif in_shell and line.strip() == '"""':
            in_shell = False
        elif in_shell:
            buf.append(line)
    if cur is not None:
        rules[cur] = "\n".join(buf)
    return rules

rules = parse_rules(text)
errors = []

def check(cond, msg):
    if not cond:
        errors.append(msg)

expected_all = SAMPLE | SINGLE | CONTIG
for name in sorted(expected_all):
    if name not in rules:
        check(False, f"{name}: rule not found in main.oxoflow")
for name in sorted(rules):
    if "mktemp " in rules[name] and name not in expected_all:
        check(False, f"{name}: unexpected mktemp scratch rule")

FORBIDDEN = [
    "mkdir -p tmp", "--TMP_DIR tmp", "--TMP_DIR .", "--tmp-dir .",
    "tmpdir=./tmp", "java.io.tmpdir=./tmp", "-T collate_tmp",
    "> known_splices.txt", "--known-splicesite-infile known_splices.txt",
    'scratch=".', 'scratch="$PWD', "report_work", "summary_work",
    "mkdir -p bwameth_ref", '--reference "bwameth_ref/',
    ".rastair2-mbias-", ".targeted-{sample}", ".riker-{sample}",
    ".methurator-{sample}", ".methurator-plot-{sample}", ".control-bismark-{sample}",
    ".methylation-summary-{sample}", ".methylsieve-{sample}",
    ".methylsieve-region-{sample}", ".fgumi-runall-{sample}",
    ".targeted-panel-bed-{sample}", ".filter-cov-panels-{sample}",
    ".picard-panels-{sample}", ".targeted-panel-summary-{sample}",
    ".targeted-panel-rastair2-{sample}", ".targeted-panels-widen",
]
TRAP = "trap 'rm -rf \"$SCRATCH\"' EXIT"
for name in sorted(expected_all):
    sh = rules.get(name, "")
    if name in SAMPLE:
        base = {
            "bismark_methylationextractor_comprehensive": "bismark_methylationextractor",
            "bismark_methylationextractor_se_comprehensive": "bismark_methylationextractor_se",
        }.get(name, name)
        prefix = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{base}.{{sample}}.XXXXXX")'
        check(prefix in sh, f"{name}: missing per-sample scratch template")
        check(TRAP in sh, f"{name}: missing EXIT trap")
    elif name in SINGLE:
        line = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{name}.XXXXXX")'
        check(line in sh, f"{name}: missing singleton scratch template")
        check(TRAP in sh, f"{name}: missing EXIT trap")
    else:
        check('CONTIGS=$(mktemp "${TMPDIR:-/tmp}/control_contigs_check.XXXXXX")' in sh,
              f"{name}: missing scratch file template")
        check("trap 'rm -f \"$CONTIGS\"' EXIT" in sh, f"{name}: missing EXIT trap")
    for bad in FORBIDDEN:
        if bad in sh:
            check(False, f"{name}: fixed/shared scratch pattern remains: {bad!r}")
    if name in NONSTRICT:
        check(re.search(r'(?m)^\s*set -e', sh) is None,
              f"{name}: strictness changed (expected non-strict)")
        m = re.search(r'(?m)^.*mktemp .*$', sh)
        check(m is not None and "|| exit 1" in m.group(0),
              f"{name}: non-strict mktemp setup lacks '|| exit 1'")
    else:
        check(re.search(r'(?m)^\s*set -euo pipefail', sh) is not None,
              f"{name}: strictness changed (missing set -euo pipefail)")

for name in ("multiqc", "multiqc_bwameth", "multiqc_bwamem", "multiqc_bwamem3"):
    sh = rules.get(name, "")
    check(sh.count("multiqc_work") == 1 and "WORK=\"$SCRATCH/multiqc_work\"" in sh,
          f"{name}: MultiQC staging dir is not tied to $SCRATCH")
    check('--outdir "$SCRATCH"' in sh and 'mv "$SCRATCH/multiqc_data"' in sh
          and 'mv "$SCRATCH/multiqc_report.html"' in sh,
          f"{name}: MultiQC outputs are not staged in $SCRATCH")

check("--java-mem-size=29491M" not in text, "QualiMap heap is still hardcoded to 29491M")
check(36864 * 8 // 10 == 29491, "QualiMap 0.8 x 36G arithmetic changed")
for name in ("qualimap_bamqc", "qualimap_bamqc_alt", "qualimap_bamqc_bwamem3"):
    sh = rules.get(name, "")
    check("29491" not in sh, f"{name}: literal 29491 heap hardcode remains")
    check("XMX=$(({effective_memory_mb} * 8 / 10))" in sh,
          f"{name}: heap is not derived from effective_memory_mb")
    check("--java-mem-size=${XMX}M" in sh, f"{name}: java heap flag not derived")
    check('export _JAVA_OPTIONS="-Djava.io.tmpdir=$SCRATCH"' in sh,
          f"{name}: _JAVA_OPTIONS tmpdir is not per-sample scratch")

ms = rules.get("methylation_summary", "")
check("|| true" not in ms and "2>/dev/null || cp" not in ms,
      "methylation_summary still masks missing/copy failures")
for probe in ("no $call_desc file for sample", "could not copy $call_desc",
              "no MethylDackel bedGraph for sample", "no rastair 0.8 call file for sample",
              "No spike-in control calls for sample", "wrote no sample methylation tables"):
    check(probe in ms, f"methylation_summary lost its fail-closed guard: {probe}")

# Sweep: no masked shell failures anywhere in the rule shells, and every
# declared directory output is cleared before publishing.
for name in sorted(rules):
    check("|| true" not in rules[name], f"{name}: masked '|| true' remains")
    check(not re.search(r'\|\|\s*:', rules[name]), f"{name}: masked '|| :' remains")

# Expanded-shell checks over the branch variants.
debug_text = ""
for pattern in ("check-*.debug", "w40-*.debug"):
    for path in sorted(tmp.glob(pattern)):
        debug_text += path.read_text(errors="replace")
check(bool(debug_text),"no expanded debug shells found for the scratch checks")
SCRATCH_NAME = {
    "bismark_methylationextractor_comprehensive": "bismark_methylationextractor",
    "bismark_methylationextractor_se_comprehensive": "bismark_methylationextractor_se",
}
for name in sorted(SAMPLE):
    base = SCRATCH_NAME.get(name, name)
    prefix = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{base}.'
    check(prefix in debug_text, f"{name}: per-sample scratch template missing from expanded shells")
for name in sorted(SINGLE):
    line = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{name}.XXXXXX")'
    check(line in debug_text, f"{name}: singleton scratch template missing from expanded shells")
check('CONTIGS=$(mktemp "${TMPDIR:-/tmp}/control_contigs_check.XXXXXX")' in debug_text,
      "control_contigs_check: scratch file template missing from expanded shells")
for line in debug_text.splitlines():
    if "mktemp " in line and ".{sample}." in line:
        check(False, f"unexpanded sample placeholder in mktemp line: {line.strip()}")
for bad in ("mkdir -p tmp", "--TMP_DIR tmp", "--TMP_DIR .", "--tmp-dir .",
            "java.io.tmpdir=./tmp", "-T collate_tmp", "> known_splices.txt",
            'scratch=".', ".rastair2-mbias-", ".targeted-panels-widen"):
    if bad in debug_text:
        check(False, f"fixed/shared scratch pattern remains in expanded shells: {bad!r}")
for line in debug_text.splitlines():
    if "--java-mem-size=" in line:
        check("29491" not in line, f"hardcoded 29491M heap in expanded shell: {line.strip()}")
check("--java-mem-size=${XMX}M" in debug_text, "expanded QualiMap shell has no derived heap flag")
heaps = re.findall(r"XMX=\$\(\(([0-9]+) \* 8 / 10\)\)", debug_text)
check(bool(heaps), "expanded QualiMap shell has no derived heap arithmetic")
check("XMX=$(({effective_memory_mb} * 8 / 10))" not in debug_text,
      "unexpanded effective_memory_mb placeholder remains in expanded shell")
check('export _JAVA_OPTIONS="-Djava.io.tmpdir=$SCRATCH"' in debug_text,
      "expanded QualiMap shell has no per-sample java.io.tmpdir")

if errors:
    for err in errors:
        print("FAIL:", err, file=sys.stderr)
    sys.exit(1)
print(f"W40 scratch/heap/strictness checks passed: {len(expected_all)} rules")
PY

audit_source() {
    OXO_EVIDENCE_TEST=$1
    export OXO_EVIDENCE_TEST
    shift
    . "$@"
}

echo "==> audit 2026-12 live-audit fixes (executed boundary-stub tests + static sweep)"
audit_source test/audit_fixes.sh test/audit_fixes.sh

echo "==> G4 audit 2026-12-20 fixes (executed branch tests + mutation checks + static sweep)"
audit_source test/g4_audit_fixes.sh test/g4_audit_fixes.sh

echo "==> audit 2026-12-22: executed tests for plan-skipped optional-any branches"
audit_source test/audit_2026_12_22_optional_any.sh test/audit_2026_12_22_optional_any.sh

echo "==> audit 2026-12-30: branch-coverage tests for preseq/multiqc/config flags/untested rules"
audit_source test/audit_2026_12_30_branch_coverage.sh test/audit_2026_12_30_branch_coverage.sh

echo "==> audit 2026-12-31: P1/P2 scientific audit fixes"
audit_source test/audit_2026_12_31_p1.sh test/audit_2026_12_31_p1.sh

echo "==> audit 2026-12-31 P2 (deferred findings): samtools routing, MethylDackel contexts, control extractor opts"
audit_source test/audit_2026_12_31_p2.sh test/audit_2026_12_31_p2.sh

echo "==> audit 2026-12-31 P3: dupblaster predicate, control semantics, MultiQC config/versions, rastair hardening, meth_cutoff"
audit_source test/audit_2026_12_31_p3.sh test/audit_2026_12_31_p3.sh

echo "==> audit 2027-01-01 P4: warning-grep vacuity, rastair2_summary scratch, route-aware MultiQC summaries, alignment fallback"
audit_source test/audit_2027_01_01_p4.sh test/audit_2027_01_01_p4.sh

echo "==> audit 2027-01-01 branch coverage: endedness, inventory drift, gated branches"
audit_source test/audit_2027_01_01_branch_coverage.sh test/audit_2027_01_01_branch_coverage.sh

echo "==> branch-coverage inventory drift check"
OXO_EVIDENCE_TEST="test/run.sh"
export OXO_EVIDENCE_TEST
python3 test/check_branch_coverage.py \
    --plan "$TMPDIR_TEST/default-live.txt" \
    --evidence "$OXO_EVIDENCE_LOG"

echo "PASS"

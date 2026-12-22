#!/usr/bin/env bash
# =============================================================================
# One-Command Linux Cross-Verification & Asterisk-Conversion Kit
# Verifies public GitHub zero-inflation SE(3) congruent packing releases:
#   - Tao 102b v2.0.0 (Regular Octahedra,    <= 0.972854901, DOI 10.5281/zenodo.25448100, aiXiv:2612.07821)
#   - Tao 102c v2.0.0 (Regular Dodecahedra,  <= 0.936902555, DOI 10.5281/zenodo.25448104, aiXiv:2612.07820)
#   - Tao 102e v1.0.0 (Regular Cuboctahedra, <= 0.960157007, DOI 10.5281/zenodo.25485097, aiXiv:2612.08209)
#
# Checks performed per release:
#   1. Complete preflight (incl. symlinks, wrappers, logs, receipt) + exclusive receipt temp file
#   2. Strict platform (Linux), compiler identity/major-version (GCC 14 / Clang 19), and
#      project-local Lean 4.33.1 enforcement (with explicit opt-in fallback flags)
#   3. Anonymous HTTPS download (or verified local zip) + pinned SHA-256 + strict SHA256SUMS.txt
#   4. Zero-FMA C++17 build (-frounding-math -ffp-contract=off [-mno-fma on x86_64]) + make verify-all
#   5. Platform-specific fail-closed `nm` dynamic symbol audit rejecting invalid records and all
#      imported FMA symbols (standard + glibc/C23 narrowing + libquadmath fmaq)
#   6. Lean 4 v4.33.1 fresh kernel check: `lake build` (`--wfail` on 102e), declaration-by-declaration
#      exact sequence & standard-axiom verification against `check_axioms.lean`, and direct
#      `lake env leanchecker --fresh <Module>`
#   7. Authentic 4-line SLAB/TAIL_TAU + PROVENANCE spot-log grammar & true structured parity
#      comparison against archived logs (domain, hex bounds, roots, shard, header/src hashes, live
#      bin_sha256) in --mode spot, or full forced-rebuild replay with mandatory role-specific
#      full-log binary provenance verification in --mode full
# =============================================================================
set -euo pipefail

SCRIPT_SELF="${BASH_SOURCE[0]}"

# Sanitize inherited GNU Make, Python, compiler-driver, shell, and binutils override variables immediately (M2 + M5 fix!)
unset CDPATH MAKEFLAGS MFLAGS GNUMAKEFLAGS MAKEFILES MAKELEVEL MAKEOVERRIDES \
      CXXFLAGS CFLAGS LDFLAGS CPPFLAGS CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH \
      OBJC_INCLUDE_PATH LIBRARY_PATH GCC_EXEC_PREFIX COMPILER_PATH \
      CCC_OVERRIDE_OPTIONS CLANG_CONFIG_FILE_USER_DIR CLANG_CONFIG_FILE_SYSTEM_DIR \
      COLLECT_GCC_OPTIONS \
      PYTHON SYM_PY OBJDUMP NM NM_CMD TECTONIC \
      PYTHONHOME PYTHONPATH PYTHONOPTIMIZE PYTHONSTARTUP PYTHONUSERBASE \
      PYTHONNOUSERSITE PYTHONINSPECT PYTHONWARNINGS PYTHONUTF8 || true

# Execute compiler, Make, Lean, and replay processes in a strict minimal allowlisted environment (MAJOR 2 fix!)
# Automatically strips unknown driver overrides such as CCC_OVERRIDE_OPTIONS, LD_PRELOAD, DYLD_*, etc.
run_clean_env() {
  local -a env_args=()
  local k
  for k in PATH HOME USER LOGNAME TERM TMPDIR LANG LC_ALL TZ ELAN_HOME RUSTUP_HOME; do
    if [[ -n "${!k+x}" ]]; then
      env_args+=("$k=${!k}")
    fi
  done
  env -i ${env_args[@]+"${env_args[@]}"} "$@"
}

URL_102B="https://github.com/joangorting/ainders-octahedron-packing-102b/releases/download/v2.0.0/tao_102b_v2_0_0_verification.zip"
SHA_102B="fc771b9e405cc90b5b2ed82f3acd2f283fa683a99b3b1b4a6fff021983d5e7f9"

URL_102C="https://github.com/joangorting/ainders-dodecahedron-packing-102c/releases/download/v2.0.0/tao_102c_v2_0_0_verification.zip"
SHA_102C="686a1c2476cb130cd4ed0238f4babd41ae7ec611d86d4be00481dd4f3f72ad8a"

URL_102E="https://github.com/joangorting/ainders-cuboctahedron-packing-102e/releases/download/v1.0.0/cuboctahedron_102e_v1_0_0_verification.zip"
SHA_102E="5ce8d3466eae8615a7a150b9ce7d1b621f07b1c3cea8f16d7594124ed47ec786"

TARGET="all"
COMPILER="both"
MODE="spot"
SLAB_COUNT=2
SEED="${SEED:-20261221}"
THREADS="${THREADS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
if [[ "$THREADS" =~ ^[1-9][0-9]{0,2}$ ]] && (( THREADS > 256 )); then
  THREADS=256
elif [[ "$THREADS" =~ ^[1-9][0-9]{3,}$ ]]; then
  THREADS=256
fi
WORKDIR="${WORKDIR:-}"
WORKDIR_DEFAULT_PENDING=0
if [[ -z "$WORKDIR" ]]; then
  WORKDIR_DEFAULT_PENDING=1
fi
LOCAL_ZIP_102B=""
LOCAL_ZIP_102C=""
LOCAL_ZIP_102E=""
SKIP_LEAN=0
FORCE=0
ALLOW_ANY_CXX=0
ALLOW_NON_LINUX=0
SELF_TEST=0
NM_CMD=""

usage() {
  printf '%s\n' \
    "Usage: verify_released_v2.sh [options]" \
    "  --target <102b|102c|102e|all> Which published SE(3) release(s) to verify (default: all)" \
    "  --compiler <gcc|clang|both>   C++17 compiler(s): verifies GCC 14 / Clang 19 identity" \
    "                                unless --allow-any-cxx is passed (default: both)" \
    "  --mode <static|spot|full>     static: make verify-all + Lean + nm (no slab replay)" \
    "                                spot:   + randomized Linux slab cross-checks (default)" \
    "                                full:   + complete fresh Linux certification replay" \
    "  --slabs <1..4>                Randomized fast slabs per target in spot mode (default: 2)" \
    "  --seed <uint>                 Non-negative base-10 PRNG seed (default: 20261221)" \
    "  --threads <1..256>            Worker threads for C++ replays (default: min(nproc, 256))" \
    "  --workdir <dir>               Output directory for unpacked files & audit receipt" \
    "  --local-zip-102b <path>       Optional offline zip for 102b v2.0.0 (still SHA-256 verified)" \
    "  --local-zip-102c <path>       Optional offline zip for 102c v2.0.0 (still SHA-256 verified)" \
    "  --local-zip-102e <path>       Optional offline zip for 102e v1.0.0 (still SHA-256 verified)" \
    "  --allow-any-cxx               Allow non-14/19 fallback compilers (recorded in receipt)" \
    "  --allow-non-linux             Allow execution on non-Linux hosts (receipt titled non-Linux)" \
    "  --skip-lean                   Skip Lean 4 checks (receipt explicitly marked PARTIAL PASS)" \
    "  --force                       Allow overwriting existing files/directories in --workdir" \
    "  --self-test                   Run internal fail-closed unit checks (nm, axioms, logs, CLI)" \
    "  -h, --help                    Show this help"
}

need_val() {
  local opt="$1" argc="$2" val="${3:-}"
  if [[ "$argc" -lt 2 || -z "$val" || "$val" == -* ]]; then
    echo "ERROR: Option $opt requires a non-empty non-option value." >&2
    exit 2
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)         need_val "$1" "$#" "${2:-}"; TARGET="$2"; shift 2 ;;
    --compiler)       need_val "$1" "$#" "${2:-}"; COMPILER="$2"; shift 2 ;;
    --mode)           need_val "$1" "$#" "${2:-}"; MODE="$2"; shift 2 ;;
    --slabs)          need_val "$1" "$#" "${2:-}"; SLAB_COUNT="$2"; shift 2 ;;
    --seed)           need_val "$1" "$#" "${2:-}"; SEED="$2"; shift 2 ;;
    --threads)        need_val "$1" "$#" "${2:-}"; THREADS="$2"; shift 2 ;;
    --workdir)        need_val "$1" "$#" "${2:-}"; WORKDIR="$2"; shift 2 ;;
    --local-zip-102b) need_val "$1" "$#" "${2:-}"; LOCAL_ZIP_102B="$2"; shift 2 ;;
    --local-zip-102c) need_val "$1" "$#" "${2:-}"; LOCAL_ZIP_102C="$2"; shift 2 ;;
    --local-zip-102e) need_val "$1" "$#" "${2:-}"; LOCAL_ZIP_102E="$2"; shift 2 ;;
    --allow-any-cxx)  ALLOW_ANY_CXX=1; shift ;;
    --allow-non-linux) ALLOW_NON_LINUX=1; shift ;;
    --skip-lean)      SKIP_LEAN=1; shift ;;
    --force)          FORCE=1; shift ;;
    --self-test)      SELF_TEST=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

ARCH="$(uname -m)"
OS_NAME="$(uname -s)"

# Resolve & verify real isolated Python >= 3.9 BEFORE any validator or --self-test runs (M5 + MINOR 1 fix: math.nextafter requires >= 3.9!)
PYTHON_BIN="$(command -v python3 || true)"
if [[ -z "$PYTHON_BIN" ]] || ! "$PYTHON_BIN" -I -c 'import sys; assert sys.version_info >= (3, 9)' >/dev/null 2>&1; then
  echo "FATAL: Valid Python >= 3.9 interpreter not found on PATH." >&2; exit 2
fi

# Hash via stdin so GNU sha256sum NEVER prefixes a leading '\' escape on backslash-containing paths (B1 + m7 fix!)
sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum < "$1" | awk '{print $1}'
  else
    shasum -a 256 < "$1" | awk '{print $1}'
  fi
}

# -----------------------------------------------------------------------------
# Platform-specific fail-closed dynamic/undefined FMA symbol validator (B2 + B4 fix!)
# -----------------------------------------------------------------------------
audit_nm_no_fma() {
  local bin="$1"
  local os_override="${2:-$OS_NAME}"
  local nm_flags nm_out nm_rc
  if [[ "$os_override" == "Linux" ]]; then
    nm_flags="-D -u"
  else
    nm_flags="-u"
  fi
  echo "  [nm $nm_flags] Checking dynamic/undefined symbol table of $bin for imported FMA symbols..."
  set +e
  # shellcheck disable=SC2086
  nm_out="$(run_clean_env "$NM_CMD" $nm_flags "$bin" 2>&1)"
  nm_rc=$?
  set -e
  if [[ "$nm_rc" -ne 0 ]]; then
    echo "FATAL: $NM_CMD $nm_flags failed on $bin (exit $nm_rc):" >&2
    echo "$nm_out" >&2
    return 1
  fi
  "$PYTHON_BIN" -I - "$bin" "$nm_out" "$os_override" <<'PY'
import re, sys

bin_name, out, os_name = sys.argv[1], sys.argv[2], sys.argv[3]
lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
if not lines:
    sys.stderr.write(f"FATAL: Empty nm output for {bin_name}\n")
    sys.exit(1)

diag_pat = re.compile(r"^(?:nm:|.*:\s*no symbols|.*file format not recognized)", re.IGNORECASE)
if os_name == "Linux":
    # Linux ELF `nm -D -u` strictly requires a type letter (U/w/v) + whitespace + symbol name
    sym_line_pat = re.compile(r"^[Uwv]\s+([A-Za-z_.$][A-Za-z0-9_.$@]*)$")
else:
    # macOS Mach-O `nm -u` outputs leading-underscore C/C++ symbols (optionally prefixed with U/u)
    sym_line_pat = re.compile(r"^(?:[Uu]\s+)?(_[A-Za-z0-9_.$]+)$")

# Complete FMA family: standard (fma/fmaf/fmal/__fma*), binary16/32/64/128/x,
# glibc/C23 narrowing (ffma/ffmal/dfmal/f32fmaf64/f32xfmaf64/...), libquadmath (fmaq),
# AND glibc/Darwin _finite variants (e.g. __fma_finite@GLIBC_2.15, __fmal_finite, ___fma_finite — B2 fix!)
fma_sym_pat = re.compile(
    r"^_*(?:__)?(?:[df]|f(?:16|32|64|128)x?)?fma(?:[flq]|f(?:16|32|64|128)x?)?(?:_finite)?(?:@|$)"
)

symbols = []
for ln in lines:
    if diag_pat.search(ln):
        sys.stderr.write(f"FATAL: Diagnostic/error line in nm output for {bin_name}: {ln}\n")
        sys.exit(1)
    m = sym_line_pat.match(ln)
    if not m:
        sys.stderr.write(f"FATAL: Invalid/unrecognized {os_name} nm record for {bin_name}: {ln}\n")
        sys.exit(1)
    symbols.append(m.group(1))

if not symbols:
    sys.stderr.write(f"FATAL: Zero parsed undefined symbols for {bin_name}\n")
    sys.exit(1)

hits = [s for s in symbols if fma_sym_pat.match(s)]
if hits:
    sys.stderr.write(f"FATAL: Imported FMA symbol(s) detected in {bin_name}: {hits}\n")
    sys.exit(1)
print(f"  [nm] PASS ({os_name}): {len(symbols)} undefined symbols inspected, 0 imported FMA symbols in {bin_name}")
PY
}

# -----------------------------------------------------------------------------
# Declaration-by-declaration Lean check_axioms.lean validator (B3 fix!)
# -----------------------------------------------------------------------------
validate_axioms_output() {
  local txt="$1"
  local check_file="$2"
  "$PYTHON_BIN" -I - "$txt" "$check_file" <<'PY'
import re, sys

text, check_file = sys.argv[1], sys.argv[2]
allowed = {"propext", "Classical.choice", "Quot.sound"}

with open(check_file, "r", encoding="utf-8") as f:
    expected_decls = re.findall(r"^\s*#print\s+axioms\s+(\S+)", f.read(), flags=re.MULTILINE)
if not expected_decls:
    sys.stderr.write(f"FATAL: No '#print axioms' commands found in {check_file}\n")
    sys.exit(1)

for i, ln in enumerate(text.splitlines(), 1):
    if re.search(r"\berror:|\bsorryAx\b|\bwarning:", ln, flags=re.IGNORECASE):
        sys.stderr.write(f"FATAL: Error/warning/sorryAx on line {i} of check_axioms output: {ln}\n")
        sys.exit(1)

merged = []
for raw in text.splitlines():
    s = raw.strip()
    if not s:
        continue
    if merged and merged[-1].endswith("depends on axioms:"):
        merged[-1] = merged[-1] + " " + s
    elif merged and merged[-1].startswith("'") and "[" in merged[-1] and "]" not in merged[-1]:
        merged[-1] = merged[-1] + " " + s
    else:
        merged.append(s)

# Non-greedy name match + single-statement-per-line guard (rejects concatenated lines & empty [])
dep_pat = re.compile(r"^'([^'\n]+(?:'[^'\n]+)*?)'\s+depends on axioms:\s*\[([^\]]+)\]\s*$")
none_pat = re.compile(r"^'([^'\n]+(?:'[^'\n]+)*?)'\s+does not depend on any axioms\s*$")

seen = []
for ln in merged:
    if ln.count("depends on axioms:") + ln.count("does not depend on any axioms") != 1:
        sys.stderr.write(f"FATAL: Malformed or concatenated axiom line: {ln}\n")
        sys.exit(1)
    m1 = dep_pat.match(ln)
    m2 = none_pat.match(ln)
    if m1:
        name, raw_ax = m1.group(1), m1.group(2).strip()
        axs = [a.strip() for a in raw_ax.split(",")]
        if not axs or any(a == "" for a in axs):
            sys.stderr.write(f"FATAL: Empty or malformed axiom separator in declaration '{name}': [{raw_ax}]\n")
            sys.exit(1)
        bad = [a for a in axs if a not in allowed]
        if bad:
            sys.stderr.write(f"FATAL: Disallowed axiom(s) {bad} in declaration '{name}'!\n")
            sys.exit(1)
        seen.append(name)
    elif m2:
        seen.append(m2.group(1))
    else:
        sys.stderr.write(f"FATAL: Unrecognized/unparsed line in check_axioms output: {ln}\n")
        sys.exit(1)

# Exact ordered sequence match (including multiplicity) against #print axioms commands!
if seen != expected_decls:
    sys.stderr.write(
        f"FATAL: Axiom declaration sequence mismatch!\n"
        f"  Expected ({len(expected_decls)}): {expected_decls[:5]}...\n"
        f"  Observed ({len(seen)}): {seen[:5]}...\n"
    )
    sys.exit(1)

print(f"  [Lean axioms] PASS: exact sequence of {len(seen)}/{len(expected_decls)} declarations verified, all within {sorted(allowed)}")
PY
}

# -----------------------------------------------------------------------------
# Authentic release-specific 4-line SLAB/TAIL_TAU + PROVENANCE parser & parity check
# (B1, B2, B4, B5, M1, M2, M4, m2, m3 fixes: ASCII-only digits, finite timings,
#  mode-specific ov/skip invariants, depth lower/upper bounds, live thread reconciliation)
# -----------------------------------------------------------------------------
validate_spot_log() {
  local tag="$1"           # 102b | 102c | 102e
  local logfile="$2"
  local kind="$3"          # SLAB | TAIL
  local req_arg1="$4"      # r_lo (for SLAB) or r_tail (for TAIL)
  local req_arg2="$5"      # r_hi (for SLAB) or "inf" (for TAIL)
  local archived_log="$6"
  local live_bin_sha="$7"
  local req_threads="${8:-0}" # expected live thread count (>0 enforces fresh log threads == req_threads)
  "$PYTHON_BIN" -I - "$tag" "$logfile" "$kind" "$req_arg1" "$req_arg2" "$archived_log" "$live_bin_sha" "$req_threads" <<'PY'
from fractions import Fraction
import math, os, re, struct, sys

tag, logfile, kind, req_a1, req_a2, arch, live_bin_sha, req_thr_str = sys.argv[1:9]
req_threads = int(req_thr_str)
if tag not in ("102b", "102c", "102e"):
    sys.stderr.write(f"FATAL: Unknown target tag '{tag}'\n")
    sys.exit(1)

SOUNDNESS_EXACT = {
    "102b": "SOUNDNESS AUDIT PASS (TM guards M1/M2/M3/M5 + 1500 finite + 1500 TAIL_TAU = 3000 pts, sym=6 ov=6 slem=0 verified!)",
    "102c": "SOUNDNESS AUDIT PASS (TM guards E1/M1/M2/M5/REF + 1000 finite + 1000 TAIL_TAU = 2000 randomized 6D points across C_{Ih} x V_I verified inside [lb, ub]!)",
    "102e": "SOUNDNESS AUDIT PASS (TM guards M1/M2/M3/M5 + 1500 finite + 1500 TAIL_TAU = 3000 pts, sym=6 ov=4 slem=1 verified!)",
}

# Strict outer radius 2*R_out*(1 + eps_hi) beyond which overlap pruning MUST be identically zero (B2 fix!)
OVERLAP_OUTER_LIMIT = {
    "102b": Fraction(203, 100),  # 2 * 1 * 1.01 = 2.02
    "102c": Fraction(257, 100),  # 2 * 1.25841 * 1.02 = 2.5672
    "102e": Fraction(286, 100),  # 2 * sqrt(2) * 1.01 = 2.8568
}

EXPECTED_FLAGS_102C = "recenter:1,max_depth:56,cegar_cap:8,max_nodes:0"

def _check_timing_rate_exact(wall_str, est_str, nodes, rate_i, tag, path):
    """Exact attainable binary64 endpoint intersection of %.3f wall, %.2f est_full, and %.0f rate (M6+M7 fix!)."""
    w_q = Fraction(wall_str)
    e_q = Fraction(est_str)
    w_odd = (int(w_q * 1000) % 2 == 1)
    e_odd = (int(e_q * 100) % 2 == 1)

    def intersect_iv(a_lo, a_lo_o, a_hi, a_hi_o, b_lo, b_lo_o, b_hi, b_hi_o):
        if a_lo > b_lo:
            lo, lo_o = a_lo, a_lo_o
        elif b_lo > a_lo:
            lo, lo_o = b_lo, b_lo_o
        else:
            lo, lo_o = a_lo, (a_lo_o or b_lo_o)
        if a_hi < b_hi:
            hi, hi_o = a_hi, a_hi_o
        elif b_hi < a_hi:
            hi, hi_o = b_hi, b_hi_o
        else:
            hi, hi_o = a_hi, (a_hi_o or b_hi_o)
        nonempty = (lo < hi) or (lo == hi and (not lo_o) and (not hi_o))
        return nonempty, lo, lo_o, hi, hi_o

    w_lo, w_lo_o = (Fraction(0), False) if w_q < Fraction(1, 2000) else (w_q - Fraction(1, 2000), w_odd)
    w_hi, w_hi_o = w_q + Fraction(1, 2000), w_odd
    e_lo, e_lo_o = (Fraction(0), False) if e_q < Fraction(1, 200) else (e_q - Fraction(1, 200), e_odd)
    e_hi, e_hi_o = e_q + Fraction(1, 200), e_odd
    ok_t, t_lo, t_lo_o, t_hi, t_hi_o = intersect_iv(w_lo, w_lo_o, w_hi, w_hi_o, e_lo, e_lo_o, e_hi, e_hi_o)
    if not ok_t:
        sys.stderr.write(f"FATAL: Inconsistent est_full={est_str} vs wall={wall_str} for full shard in {path}\n")
        sys.exit(1)

    # Find exact smallest and largest binary64 doubles dt_min_f <= dt_max_f inside I_t
    dt_min_f = float(t_lo)
    while Fraction(dt_min_f) < t_lo or (t_lo_o and Fraction(dt_min_f) == t_lo):
        dt_min_f = math.nextafter(dt_min_f, math.inf)
    while dt_min_f > 0.0:
        prev_f = math.nextafter(dt_min_f, 0.0)
        if Fraction(prev_f) > t_lo or ((not t_lo_o) and Fraction(prev_f) == t_lo):
            dt_min_f = prev_f
        else:
            break

    dt_max_f = float(t_hi)
    while Fraction(dt_max_f) > t_hi or (t_hi_o and Fraction(dt_max_f) == t_hi):
        dt_max_f = math.nextafter(dt_max_f, -math.inf)
    while math.isfinite(dt_max_f):
        nxt_f = math.nextafter(dt_max_f, math.inf)
        if not math.isfinite(nxt_f):
            break
        if Fraction(nxt_f) < t_hi or ((not t_hi_o) and Fraction(nxt_f) == t_hi):
            dt_max_f = nxt_f
        else:
            break

    if not (math.isfinite(dt_min_f) and math.isfinite(dt_max_f) and dt_min_f <= dt_max_f):
        sys.stderr.write(f"FATAL: No attainable binary64 dt for est_full={est_str} vs wall={wall_str} in {path}\n")
        sys.exit(1)

    # Exact binary64 attainability search over ordered IEEE-754 bit patterns [te_min_f, te_max_f] (M6+M7+R15-M6 fix!):
    # Checks whether an ACTUAL binary64 double dt in I_t exists whose printf("%.0f", (double)nodes / max(dt, 1e-6)) == rate_i!
    te_min_f = 1e-6 if dt_min_f < 1e-6 else dt_min_f
    te_max_f = 1e-6 if dt_max_f < 1e-6 else dt_max_f
    n_f = float(nodes)

    def rate_at_u64(u_bits):
        dt_val = struct.unpack(">d", struct.pack(">Q", u_bits))[0]
        return int(f"{n_f / dt_val:.0f}")

    lo_u = struct.unpack(">Q", struct.pack(">d", te_min_f))[0]
    hi_u = struct.unpack(">Q", struct.pack(">d", te_max_f))[0]
    hi_rate = rate_at_u64(lo_u)
    lo_rate = rate_at_u64(hi_u)
    found = False
    if lo_rate <= rate_i <= hi_rate:
        a_u, b_u = lo_u, hi_u
        while a_u <= b_u:
            mid_u = (a_u + b_u) >> 1
            rv = rate_at_u64(mid_u)
            if rv == rate_i:
                found = True
                break
            if rv > rate_i:
                a_u = mid_u + 1
            else:
                b_u = mid_u - 1
    if not found:
        sys.stderr.write(
            f"FATAL: Inconsistent {tag} rate {rate_i}/s for nodes={nodes}, wall={wall_str}s, est_full={est_str}s "
            f"(no attainable binary64 dt in [{te_min_f:.17g}, {te_max_f:.17g}] produces {rate_i}/s; range [{lo_rate}, {hi_rate}]) in {path}\n"
        )
        sys.exit(1)


def parse_authentic_bulk_log(path, label, expected_tag, expected_kind):
    if not os.path.isfile(path):
        sys.stderr.write(f"FATAL: Missing required {label} log: {path}\n")
        sys.exit(1)
    # Disable universal newline translation so CR / CRLF are strictly detected and rejected (m4 fix!)
    with open(path, "r", encoding="utf-8", errors="replace", newline="") as f:
        raw_text = f.read()
    # Require strictly ASCII LF line endings including terminal LF (matching C++ emitters — MINOR 7 + R16-m3 fix!)
    if "\r" in raw_text or "\u2028" in raw_text or "\u2029" in raw_text or "\x85" in raw_text:
        sys.stderr.write(f"FATAL: Non-LF line separator in {label} log ({path})\n")
        sys.exit(1)
    if not raw_text.endswith("\n"):
        sys.stderr.write(f"FATAL: Missing terminal LF in {label} log ({path})\n")
        sys.exit(1)
    raw_text = raw_text[:-1]
    raw_lines = raw_text.split("\n")
    if len(raw_lines) != 4 or any(ln != ln.strip() or not ln for ln in raw_lines):
        sys.stderr.write(f"FATAL: {label} log ({path}) must contain exactly 4 non-empty LF-delimited lines with no blank lines, got {len(raw_lines)}\n")
        sys.exit(1)
    lines = raw_lines

    bad_pat = re.compile(r"\b(fail|failed|error|abort|aborted|assert|assertion|killed|segfault|uncertified|capped|partial)\b", re.IGNORECASE | re.ASCII)
    for i, ln in enumerate(lines, 1):
        if bad_pat.search(ln):
            sys.stderr.write(f"FATAL: Failure/error/partial marker on line {i} of {label} log ({path}): {ln}\n")
            sys.exit(1)

    if lines[0] != SOUNDNESS_EXACT[expected_tag]:
        sys.stderr.write(f"FATAL: Line 1 of {label} log ({path}) does not match expected {expected_tag} SOUNDNESS AUDIT PASS record: {lines[0]}\n")
        sys.exit(1)

    if expected_tag == "102c":
        prov_pat = re.compile(
            r"^PROVENANCE: header=(\S+) hdr_sha256=([0-9a-f]{64}) "
            r"src_sha256=([0-9a-f]{64}) bin_sha256=([0-9a-f]{64}) flags=(\S+)$",
            re.ASCII,
        )
        mp = prov_pat.match(lines[3])
        if not mp:
            sys.stderr.write(f"FATAL: Line 4 of {label} log ({path}) is not a valid 102c PROVENANCE record: {lines[3]}\n")
            sys.exit(1)
        header, hdr_sha, src_sha, bin_sha, flags = mp.groups()
        if flags != EXPECTED_FLAGS_102C:
            sys.stderr.write(f"FATAL: Unexpected 102c PROVENANCE flags in {label} log ({path}): {flags} != {EXPECTED_FLAGS_102C}\n")
            sys.exit(1)
    else:
        prov_pat = re.compile(
            r"^PROVENANCE: header=(\S+) hdr_sha256=([0-9a-f]{64}) "
            r"src_sha256=([0-9a-f]{64}) bin_sha256=([0-9a-f]{64})$",
            re.ASCII,
        )
        mp = prov_pat.match(lines[3])
        if not mp:
            sys.stderr.write(f"FATAL: Line 4 of {label} log ({path}) is not a valid {expected_tag} PROVENANCE record: {lines[3]}\n")
            sys.exit(1)
        header, hdr_sha, src_sha, bin_sha = mp.groups()
        flags = ""

    cov_line = lines[1]
    summ = lines[2]
    prefix_tag = "SLAB" if expected_kind == "SLAB" else "TAIL_TAU"
    # Canonical ASCII-only C++ printf formats with NO leading-zero integer parts (MINOR 7 fix!)
    int_re = r"(?:0|[1-9][0-9]*)"
    dec6_re = r"(?:0|[1-9][0-9]*)\.[0-9]{6}"
    dec9_re = r"(?:0|[1-9][0-9]*)\.[0-9]{9}"
    dec3_re = r"(?:0|[1-9][0-9]*)\.[0-9]{3}"
    dec2_re = r"(?:0|[1-9][0-9]*)\.[0-9]{2}"

    if expected_tag == "102c":
        sm = re.match(
            rf"^{prefix_tag} \[({dec6_re}), ({dec6_re})\] \(({int_re})/({int_re}) roots, shard ({int_re}/{int_re}), ({int_re}) threads\): "
            rf"wall=({dec3_re})s \(est_full=({dec2_re})s\) \| nodes=({int_re}) \(vis=({int_re}), ({int_re})/s\) maxD=({int_re}) \| "
            rf"neg=({int_re}) ov=({int_re}) skip=({int_re}) dom=({int_re}) uncert=0 tree_ok=1 -> PASS$",
            summ,
            re.ASCII,
        )
        if not sm:
            sys.stderr.write(f"FATAL: Line 3 of {label} log ({path}) does not match exact 102c {prefix_tag} grammar: {summ}\n")
            sys.exit(1)
        s_lo, s_hi = float(sm.group(1)), float(sm.group(2))
        r_done, r_tot, shard, n_thr = int(sm.group(3)), int(sm.group(4)), sm.group(5), int(sm.group(6))
        wall_s, est_s, rate_i = float(sm.group(7)), float(sm.group(8)), int(sm.group(11))
        nodes, vis, max_d = int(sm.group(9)), int(sm.group(10)), int(sm.group(12))
        neg, ov, skip, dom = int(sm.group(13)), int(sm.group(14)), int(sm.group(15)), int(sm.group(16))
        if not all(math.isfinite(v) for v in (s_lo, s_hi, wall_s, est_s)) or wall_s < 0.0 or est_s < 0.0 or rate_i < 0:
            sys.stderr.write(f"FATAL: Non-finite or negative timing/rate in {path}\n")
            sys.exit(1)
        # Signed 64-bit C++ long long (%lld) representation bound (M2 fix!)
        max_ll = (1 << 63) - 1
        if not all(0 <= v <= max_ll for v in (nodes, vis, neg, ov, skip, dom)):
            sys.stderr.write(f"FATAL: Out-of-range signed 64-bit C++ counter in {path}\n")
            sys.exit(1)
        # Exact rational triple intersection of wall (%.3f), est_full (%.2f), and rate (%.0f) intervals (M6 fix!)
        _check_timing_rate_exact(sm.group(7), sm.group(8), nodes, rate_i, "102c", path)
        if r_done != 576 or r_tot != 576 or shard != "0/1" or not (1 <= n_thr <= 256):
            sys.stderr.write(f"FATAL: Invalid 102c roots/shard/threads in {path}: roots={r_done}/{r_tot}, shard={shard}, threads={n_thr}\n")
            sys.exit(1)
        if nodes <= 0 or neg <= 0:
            sys.stderr.write(f"FATAL: Invalid 102c status in {path}: nodes={nodes}, neg={neg}\n")
            sys.exit(1)
        n_work = 64 * 576
        n_init_eval, n_init_dom = 21600, 15264
        n_wholly_int, n_boundary = 3808, 21600 - 3808
        d0, d_cap = 6, 56
        if vis != nodes + dom or vis < n_work or vis != 2 * (neg + ov + dom) - n_work:
            sys.stderr.write(f"FATAL: 102c binary-tree identity mismatch in {path}: vis={vis}, nodes+dom={nodes+dom}, rhs={2*(neg+ov+dom)-n_work}\n")
            sys.exit(1)
        if dom < n_init_dom or nodes < n_init_eval:
            sys.stderr.write(f"FATAL: 102c initial-grid invariant violated in {path}: dom={dom} (<{n_init_dom}) or nodes={nodes} (<{n_init_eval})\n")
            sys.exit(1)
        # Every one of the 21,600 surviving depth-6 work boxes contains an interior point of C_Ih x V_I (margin > 0.0118),
        # so EVERY surviving initial box MUST yield >= 1 non-domain terminal leaf (neg + ov >= 21600 — M3 fix!)
        if (neg + ov) < n_init_eval:
            sys.stderr.write(f"FATAL: 102c non-domain leaf conservation violated in {path}: neg+ov={neg+ov} (<{n_init_eval})\n")
            sys.exit(1)
        n_splits = (vis - n_work) // 2
        if n_splits > nodes:
            sys.stderr.write(f"FATAL: Impossible 102c splits={n_splits} (> nodes {nodes}) in {path}\n")
            sys.exit(1)
        if (n_splits == 0 or nodes == n_init_eval) and (nodes != n_init_eval or dom != n_init_dom or n_splits != 0):
            sys.stderr.write(f"FATAL: 102c zero-extra-node initial-grid invariant violated in {path}: nodes={nodes}, dom={dom}, splits={n_splits}\n")
            sys.exit(1)
        # Sharp two-sided depth bound: maxD - d0 <= min(n_splits, nodes - n_init_eval) (MAJOR 3 fix!)
        extra_nodes = nodes - n_init_eval
        if not (d0 <= max_d <= d_cap) or (max_d - d0) > min(n_splits, extra_nodes) or nodes > n_init_eval * ((1 << (max_d - d0 + 1)) - 1):
            sys.stderr.write(
                f"FATAL: Impossible 102c maxD={max_d} for nodes={nodes} (extra={extra_nodes}), splits={n_splits} "
                f"(d0={d0}, cap={d_cap}) in {path}\n"
            )
            sys.exit(1)
        # Necessary depth-dependent split-capacity, forced-split interior-box, and exact s2=0 / conditional (s_2, dom) bounds (M4+M6+R15-M4+R16-M5+R17-M4+R18-M3+R19-m2 fix!):
        # Because 102c's domain constraints are linear halfspaces on fixed-sign depth-6+ boxes, any split of an evaluated box
        # leaves >= 1 evaluated child at depth+1, so NO box at depth maxD can split => n_splits <= 21600*(2^delta - 1).
        # Let s1 = dom - 15264 (Type-1 splits: 1 surviving + 1 dom) and s2 = (neg + ov) - 21600 = n_splits - s1 (Type-2 splits).
        # Exhaustive enumeration over all 21,600 surviving depth-6 boxes proves every single-survivor chain terminates at length <= 7
        # with exact length histogram {0: 13728, 1: 3552, 2: 192, 3: 1056, 4: 2688, 5: 192, 6: 0, 7: 192}:
        #   - If s2 == 0: maxD <= 13 (delta <= 7) is STRICTLY REQUIRED, and s1 <= C0(delta) is EXACT for every delta:
        #       C0 = [0, 7872, 12192, 16320, 19392, 19776, 19968, 20160] (constant 20160 for delta >= 7).
        #   - At delta == 2 (maxD=8): exact per-box Pareto profiles (0,0,0):9984, (0,1,1):3744, (1,2,2):3552, (2,2,2):4320
        #     give the exact concave Pareto hull s1 <= min(19488, 12192 + s2) for ALL s2 >= 0.
        #   - At delta >= 3 (maxD>=9) with s2 > 0: deepest-Type-2-split induction gives the conservative necessary bound
        #     s1 <= C0(delta) + 2*(delta - 1)*s2.
        delta_d = max_d - d0
        max_total_splits = n_init_eval * ((1 << delta_d) - 1)
        if n_splits > max_total_splits:
            sys.stderr.write(
                f"FATAL: 102c split-capacity bound violated in {path}: splits={n_splits} exceeds {max_total_splits} at maxD={max_d}\n"
            )
            sys.exit(1)
        cap_b_nodes = n_boundary * ((1 << (delta_d + 1)) - 1)
        cap_b_splits = n_boundary * ((1 << delta_d) - 1)
        s2_type2 = (neg + ov) - n_init_eval
        # Exact separable small-s2 depth ceilings verified by exhaustive DP on 102c's depth-6 grid (R19-m2 + R20-m2 fix!):
        # s2 == 0 => delta <= 7 (maxD <= 13); s2 == 1 => delta <= 12 (maxD <= 18); s2 == 2 => delta <= 20 (maxD <= 26).
        small_s2_max_delta = {0: 7, 1: 12, 2: 20}
        if s2_type2 in small_s2_max_delta and delta_d > small_s2_max_delta[s2_type2]:
            max_allowed_d = d0 + small_s2_max_delta[s2_type2]
            sys.stderr.write(
                f"FATAL: 102c small-Type-2-split depth bound violated in {path}: maxD={max_d} (>{max_allowed_d}) impossible when s2={s2_type2}\n"
            )
            sys.exit(1)
        n_b1, n_b2 = 7872, n_boundary - 7872
        c0_table = (0, 7872, 12192, 16320, 19392, 19776, 19968, 20160)
        c0_delta = c0_table[min(delta_d, 7)]
        if delta_d == 0:
            max_dom_extra = 0
        elif delta_d == 1:
            max_dom_extra = min(n_splits, n_b1)
        elif delta_d == 2:
            max_dom_extra = min(n_splits, 19488, 12192 + s2_type2)
        else:
            active_b = n_b1 + min(n_b2, s2_type2)
            cap_by_active = active_b * (1 << (delta_d - 1))
            cap_by_s2 = c0_delta + 2 * (delta_d - 1) * s2_type2
            max_dom_extra = min(n_splits, cap_by_active, cap_by_s2)
        max_dom_allowed = n_init_dom + max_dom_extra
        if dom > max_dom_allowed:
            sys.stderr.write(
                f"FATAL: 102c interior-box conservation violated in {path}: dom={dom} exceeds depth-{max_d} capacity {max_dom_allowed} (s2={s2_type2})\n"
            )
            sys.exit(1)
        forced_int_splits = max(0, (nodes - n_wholly_int - cap_b_nodes + 1) // 2, n_splits - cap_b_splits)
        if (neg + ov) < n_init_eval + forced_int_splits:
            sys.stderr.write(
                f"FATAL: 102c forced-split leaf conservation violated in {path}: neg+ov={neg+ov} "
                f"(< {n_init_eval + forced_int_splits} required by {forced_int_splits} forced interior splits at maxD={max_d})\n"
            )
            sys.exit(1)
        if skip > n_splits:
            sys.stderr.write(f"FATAL: Impossible 102c skip={skip} (> splits {n_splits}) in {path}\n")
            sys.exit(1)
    else:
        sm = re.match(
            rf"^{prefix_tag} \[({dec6_re}), ({dec6_re})\] \(({int_re})/({int_re}) roots, shard ({int_re}/{int_re}), ({int_re}) threads\): "
            rf"wall=({dec3_re})s \(est_full=({dec2_re})s\) \| nodes=({int_re}) \(({int_re})/s\) maxD=({int_re}) \| "
            rf"neg=({int_re}) ov=({int_re}) sym=({int_re}) skip=({int_re}) dom=({int_re}) uncert=0 tree_ok=1 -> PASS$",
            summ,
            re.ASCII,
        )
        if not sm:
            sys.stderr.write(f"FATAL: Line 3 of {label} log ({path}) does not match exact {expected_tag} {prefix_tag} grammar: {summ}\n")
            sys.exit(1)
        s_lo, s_hi = float(sm.group(1)), float(sm.group(2))
        r_done, r_tot, shard, n_thr = int(sm.group(3)), int(sm.group(4)), sm.group(5), int(sm.group(6))
        wall_s, est_s, rate_i = float(sm.group(7)), float(sm.group(8)), int(sm.group(10))
        nodes, max_d = int(sm.group(9)), int(sm.group(11))
        neg, ov, sym, skip, dom = int(sm.group(12)), int(sm.group(13)), int(sm.group(14)), int(sm.group(15)), int(sm.group(16))
        if not all(math.isfinite(v) for v in (s_lo, s_hi, wall_s, est_s)) or wall_s < 0.0 or est_s < 0.0 or rate_i < 0:
            sys.stderr.write(f"FATAL: Non-finite or negative timing/rate in {path}\n")
            sys.exit(1)
        max_ll = (1 << 63) - 1
        if not all(0 <= v <= max_ll for v in (nodes, neg, ov, sym, skip, dom)):
            sys.stderr.write(f"FATAL: Out-of-range signed 64-bit C++ counter in {path}\n")
            sys.exit(1)
        # Exact rational triple intersection of wall (%.3f), est_full (%.2f), and rate (%.0f) intervals (M6 fix!)
        _check_timing_rate_exact(sm.group(7), sm.group(8), nodes, rate_i, expected_tag, path)
        if r_done != 640 or r_tot != 640 or shard != "0/1" or not (1 <= n_thr <= 256):
            sys.stderr.write(f"FATAL: Invalid {expected_tag} roots/shard/threads in {path}: roots={r_done}/{r_tot}, shard={shard}, threads={n_thr}\n")
            sys.exit(1)
        if nodes <= 0 or neg <= 0:
            sys.stderr.write(f"FATAL: Invalid {expected_tag} status in {path}: nodes={nodes}, neg={neg}\n")
            sys.exit(1)
        n_work = 32 * 640
        d0, d_cap = 5, 72
        if (nodes + dom) < n_work or (nodes + dom) != 2 * (neg + ov + sym + dom) - n_work:
            sys.stderr.write(f"FATAL: {expected_tag} binary-tree identity mismatch in {path}: lhs={nodes+dom}, rhs={2*(neg+ov+sym+dom)-n_work}\n")
            sys.exit(1)
        if nodes < n_work:
            sys.stderr.write(f"FATAL: {expected_tag} initial-grid invariant violated in {path}: nodes={nodes} (<{n_work})\n")
            sys.exit(1)
        # Conservative necessary lower bound derived from exact integer witness evaluation over the 20,480 depth-5 work boxes
        # of 102b/102e (reproducibly verified in --self-test using 3 exact rational t-points per bin x 2 upper-b (a,b) corners):
        # at least 17,326 distinct depth-5 boxes contain a rational point in the closed fundamental domain C_{O_h} x V_O
        # (0 <= a <= b <= 1, |t_k| < sqrt(2)-1, sum|t_k| < 1) with I4(u) <= I4(R^T u), immune to both dom and sym pruning (R15-M5+R16-M6+R17-m3 fix!).
        if (neg + ov) < 17326:
            sys.stderr.write(f"FATAL: {expected_tag} non-domain leaf conservation violated in {path}: neg+ov={neg+ov} (<17326)\n")
            sys.exit(1)
        n_splits = (nodes + dom - n_work) // 2
        if n_splits > nodes:
            sys.stderr.write(f"FATAL: Impossible {expected_tag} splits={n_splits} (> nodes {nodes}) in {path}\n")
            sys.exit(1)
        # Exact first-bisection two-survivor invariant (R17-M3 + R18-M2 fix!):
        # Exhaustive enumeration across all 20,480 depth-5 boxes and all 6 bisection axes confirms EVERY depth-5 split
        # leaves BOTH depth-6 children surviving box_outside_fundamental_domain (exact dyadic a <= b, max L1 < 0.984,
        # min I4 exchange margin > 0.091). Therefore:
        #   - n_splits == 0 <=> nodes == 20480 <=> maxD == 5 (forcing dom == 0);
        #   - n_splits > 0  => at least one depth-5 split adds 2 surviving depth-6 nodes and 0 dom leaves, so
        #                      nodes >= 20482 AND dom <= 2*(n_splits - 1);
        #   - maxD == 6     => all splits occur at depth 5, forcing dom == 0 and 1 <= n_splits <= 20480 (nodes == 20480 + 2*n_splits);
        #   - dom > 0       => maxD >= 7 AND n_splits >= 2 AND nodes >= 20482.
        if (n_splits == 0 or nodes == n_work or max_d == d0) and (nodes != n_work or dom != 0 or n_splits != 0 or max_d != d0):
            sys.stderr.write(
                f"FATAL: {expected_tag} first-bisection surviving-child invariant violated in {path}: "
                f"nodes={nodes}, dom={dom}, splits={n_splits}, maxD={max_d}\n"
            )
            sys.exit(1)
        if n_splits > 0:
            if nodes < n_work + 2 or dom > 2 * (n_splits - 1):
                sys.stderr.write(
                    f"FATAL: {expected_tag} first-bisection two-survivor invariant violated in {path}: "
                    f"nodes={nodes}, dom={dom}, splits={n_splits}, maxD={max_d}\n"
                )
                sys.exit(1)
            if max_d == d0 + 1 and (dom != 0 or n_splits > n_work or nodes != n_work + 2 * n_splits):
                sys.stderr.write(
                    f"FATAL: {expected_tag} first-bisection two-survivor invariant violated in {path}: "
                    f"maxD={max_d} requires dom=0 and 1<=splits<={n_work}, got dom={dom}, splits={n_splits}, nodes={nodes}\n"
                )
                sys.exit(1)
            if dom > 0 and (max_d < d0 + 2 or n_splits < 2):
                sys.stderr.write(
                    f"FATAL: {expected_tag} first-bisection two-survivor invariant violated in {path}: "
                    f"dom={dom}>0 requires maxD>={d0+2} and splits>=2, got maxD={max_d}, splits={n_splits}\n"
                )
                sys.exit(1)
        extra_nodes = nodes - n_work
        # Split-vs-extra-node conservation (R20-m1 fix!):
        # Let S = S_5 + S_{>=6}. Every depth-5 split creates 2 evaluated depth-6 nodes => 2*S_5 <= E => S_5 <= E // 2,
        # and every split at depth >= 6 consumes one of the E evaluated nodes at depth >= 6 => S_{>=6} <= E.
        # Therefore S <= E + (E // 2) unconditionally!
        if n_splits > extra_nodes + (extra_nodes // 2):
            sys.stderr.write(
                f"FATAL: {expected_tag} split-capacity conservation violated in {path}: "
                f"splits={n_splits} exceeds E + floor(E/2) = {extra_nodes + (extra_nodes // 2)} (E={extra_nodes})\n"
            )
            sys.exit(1)
        # Because every depth-5 split consumes >= 2 extra evaluated nodes for its first +1 depth increment,
        # and g_reached_depth updates only on evaluated nodes, any positive depth increment requires
        # maxD - 5 <= min(n_splits, extra_nodes - 1) (R19-m1 fix!).
        max_depth_inc = 0 if n_splits == 0 else min(n_splits, extra_nodes - 1)
        if not (d0 <= max_d <= d_cap) or (max_d - d0) > max_depth_inc or nodes > n_work * ((1 << (max_d - d0 + 1)) - 1):
            sys.stderr.write(
                f"FATAL: Impossible {expected_tag} maxD={max_d} for nodes={nodes} (extra={extra_nodes}), splits={n_splits} "
                f"(d0={d0}, cap={d_cap}) in {path}\n"
            )
            sys.exit(1)
        if skip > n_splits:
            sys.stderr.write(f"FATAL: Impossible {expected_tag} skip={skip} (> splits {n_splits}) in {path}\n")
            sys.exit(1)

    if expected_kind == "SLAB":
        cm = re.match(
            rf"^COVERED_R_HEX=\[(0x[0-9a-f.p+-]+), (0x[0-9a-f.p+-]+)\] \(dec=\[({dec9_re}), ({dec9_re})\]\)$",
            cov_line,
            re.ASCII,
        )
        if not cm:
            sys.stderr.write(f"FATAL: Line 2 of {label} log ({path}) is not a valid COVERED_R_HEX record: {cov_line}\n")
            sys.exit(1)
        hex_bounds = (cm.group(1), cm.group(2))
        dec_bounds = (float(cm.group(3)), float(cm.group(4)))
        h_lo_q = Fraction(float.fromhex(cm.group(1)))
        h_hi_q = Fraction(float.fromhex(cm.group(2)))
        if not (h_lo_q < h_hi_q) or h_lo_q > Fraction(req_a1) or h_hi_q < Fraction(req_a2):
            sys.stderr.write(f"FATAL: COVERED_R_HEX [{h_lo_q}, {h_hi_q}] does not outwardly enclose [{req_a1}, {req_a2}]\n")
            sys.exit(1)
        # Mode-specific outer-radius overlap invariant: beyond 2*R_out*(1+eps), ov and skip MUST be 0 (B2 fix!)
        if h_lo_q > OVERLAP_OUTER_LIMIT[expected_tag] and (ov != 0 or skip != 0):
            sys.stderr.write(f"FATAL: Nonzero ov={ov} or skip={skip} outside overlap zone (r_lo={float(h_lo_q)}) in {path}\n")
            sys.exit(1)
        # Tight decimal consistency against exact hex endpoints (MINOR 7 fix: %.9f <= 5.01e-10, %.6f <= 5.01e-7!)
        if abs(dec_bounds[0] - float(h_lo_q)) > 5.01e-10 or abs(dec_bounds[1] - float(h_hi_q)) > 5.01e-10:
            sys.stderr.write(f"FATAL: COVERED_R_HEX dec bounds {dec_bounds} != hex {(float(h_lo_q), float(h_hi_q))}\n")
            sys.exit(1)
        if abs(float(h_lo_q) - s_lo) > 5.01e-7 or abs(float(h_hi_q) - s_hi) > 5.01e-7:
            sys.stderr.write(f"FATAL: COVERED_R_HEX values inconsistent with SLAB {(s_lo, s_hi)}\n")
            sys.exit(1)
    else:
        # Reciprocal infinite tail disables overlap pruning completely: ov == skip == 0 MUST hold (B2 fix!)
        if ov != 0 or skip != 0:
            sys.stderr.write(f"FATAL: Nonzero ov={ov} or skip={skip} in reciprocal TAIL_TAU log ({path})!\n")
            sys.exit(1)
        cm = re.match(
            rf"^COVERED_TAU_HEX=\[(0x[0-9a-f.p+-]+), (0x[0-9a-f.p+-]+)\] "
            rf"\(strictly covers r in \[(0x[0-9a-f.p+-]+), inf\], dec=\[({dec9_re}), inf\]\)$",
            cov_line,
            re.ASCII,
        )
        if not cm:
            sys.stderr.write(f"FATAL: Line 2 of {label} log ({path}) is not a valid COVERED_TAU_HEX record: {cov_line}\n")
            sys.exit(1)
        hex_bounds = (cm.group(1), cm.group(2), cm.group(3))
        dec_bounds = (float(cm.group(4)), float("inf"))
        tau_lo_q = Fraction(float.fromhex(cm.group(1)))
        tau_hi_q = Fraction(float.fromhex(cm.group(2)))
        r_lo_q = Fraction(float.fromhex(cm.group(3)))
        if tau_lo_q != 0 or tau_hi_q <= 0 or r_lo_q <= 0:
            sys.stderr.write(f"FATAL: Invalid COVERED_TAU_HEX endpoints in {path}\n")
            sys.exit(1)
        if tau_hi_q * r_lo_q < Fraction(1) or r_lo_q > Fraction(req_a1):
            sys.stderr.write(
                f"FATAL: Exact reciprocal enclosure failed in {path}: "
                f"tau_hi*r_lo={float(tau_hi_q * r_lo_q):.17g} (< 1) or r_lo > {req_a1}\n"
            )
            sys.exit(1)
        if abs(s_lo - float(tau_lo_q)) > 5.01e-7 or abs(s_hi - float(tau_hi_q)) > 5.01e-7:
            sys.stderr.write(f"FATAL: TAIL_TAU summary [{s_lo}, {s_hi}] != COVERED_TAU_HEX [{float(tau_lo_q)}, {float(tau_hi_q)}]\n")
            sys.exit(1)
        if abs(float(r_lo_q) - dec_bounds[0]) > 5.01e-10:
            sys.stderr.write(f"FATAL: COVERED_TAU_HEX dec bound {dec_bounds[0]} != r_lo {float(r_lo_q)}\n")
            sys.exit(1)

    return {
        "tag": expected_tag,
        "kind": expected_kind,
        "hex_bounds": hex_bounds,
        "dec_bounds": dec_bounds,
        "roots": (r_done, r_tot),
        "shard": shard,
        "threads": n_thr,
        "nodes": nodes,
        "header": header,
        "hdr_sha": hdr_sha,
        "src_sha": src_sha,
        "bin_sha": bin_sha,
        "flags": flags,
    }

live = parse_authentic_bulk_log(logfile, "fresh spot", tag, kind)
ref = parse_authentic_bulk_log(arch, "archived reference", tag, kind)

if req_threads > 0 and live["threads"] != req_threads:
    sys.stderr.write(f"FATAL: Fresh log reported {live['threads']} threads != requested {req_threads}\n")
    sys.exit(1)

req_lo = float(req_a1)
if abs(live["dec_bounds"][0] - req_lo) > 1e-6:
    sys.stderr.write(f"FATAL: Fresh lower bound {live['dec_bounds'][0]} != requested {req_lo}\n")
    sys.exit(1)
if kind == "SLAB":
    req_hi = float(req_a2)
    if abs(live["dec_bounds"][1] - req_hi) > 1e-6:
        sys.stderr.write(f"FATAL: Fresh upper bound {live['dec_bounds'][1]} != requested {req_hi}\n")
        sys.exit(1)

for field in ("tag", "kind", "hex_bounds", "roots", "shard", "header", "hdr_sha", "src_sha", "flags"):
    if live[field] != ref[field]:
        sys.stderr.write(f"FATAL PARITY MISMATCH on '{field}': fresh={live[field]} vs archived={ref[field]}\n")
        sys.exit(1)

if live["bin_sha"] != live_bin_sha:
    sys.stderr.write(f"FATAL: Fresh log bin_sha256={live['bin_sha']} != audited binary {live_bin_sha}\n")
    sys.exit(1)

print(
    f"    [PASS] {tag} {kind} parity verified: hex={live['hex_bounds']} roots={live['roots'][0]}/{live['roots'][1]} "
    f"threads={live['threads']} nodes(live={live['nodes']}, arch={ref['nodes']}) hdr/src/bin provenance OK"
)
PY
}

select_pool_indices() {
  local seed_str="$1" offset="$2" pool_len="$3" req_count="$4"
  "$PYTHON_BIN" -I - "$seed_str" "$offset" "$pool_len" "$req_count" <<'PY'
import random, sys
seed = int(sys.argv[1], 10) + int(sys.argv[2], 10)
n = int(sys.argv[3], 10)
k = int(sys.argv[4], 10)
assert 1 <= k <= n
r = random.Random(seed)
idx = list(range(n))
r.shuffle(idx)
print(" ".join(str(i) for i in idx[:k]))
PY
}

# -----------------------------------------------------------------------------
# Complete role-specific full-replay binary provenance checker (M2 fix!)
# -----------------------------------------------------------------------------
verify_full_log_bin_provenance() {
  local tag="$1" logdir="$2" col_sha="$3" blk_sha="$4"
  "$PYTHON_BIN" -I - "$tag" "$logdir" "$col_sha" "$blk_sha" <<'PY'
import os, re, sys

tag, logdir, col_sha, blk_sha = sys.argv[1:5]

EXPECTED = {
    "102b": (
        ["collar_FV.log", "collar_EE_pos.log", "collar_EE_neg.log"],
        [f"slab_{i}.log" for i in range(12)],
    ),
    "102c": (
        ["collar_FV.log", "collar_EE_pos.log", "collar_EE_neg.log"],
        [
            "slab0_2039_230.log", "slab1_230_245.log", "slab2_245_260.log", "slab3a_260_290.log",
            "slab3b_290_320.log", "slab4a_320_345.log", "slab4b_345_370.log", "slab5a_370_400.log",
            "slab5b_400_430.log", "slab6a_430_465.log", "slab6b_465_500.log", "slab7a_500_528.log",
            "slab7b_528_556.log", "slab7c_556_590.log", "slab7d_590_625.log", "slab8a_625_6625.log",
            "slab8b_6625_700.log", "slab8c_700_750.log", "slab8d_750_800.log", "tail_800.log",
        ],
    ),
    "102e": (
        ["collar_SV.log", "collar_TV.log", "collar_EE_pos.log", "collar_EE_neg.log"],
        [f"slab_{i}.log" for i in range(12)],
    ),
}

col_logs, blk_logs = EXPECTED[tag]
prov_pat = re.compile(
    r"^PROVENANCE:\s+header=\S+\s+hdr_sha256=[0-9a-f]{64}\s+src_sha256=[0-9a-f]{64}\s+"
    r"bin_sha256=([0-9a-f]{64})(?:\s+flags=\S+)?$"
)

def check_role(names, expected_sha, role):
    for fn in names:
        p = os.path.join(logdir, fn)
        if not os.path.isfile(p):
            sys.stderr.write(f"FATAL: Missing expected {role} log: {p}\n")
            sys.exit(1)
        with open(p, "r", encoding="utf-8", errors="replace") as f:
            lines = [ln.strip() for ln in f if ln.strip()]
        if not lines:
            sys.stderr.write(f"FATAL: Empty {role} log: {p}\n")
            sys.exit(1)
        m = prov_pat.match(lines[-1])
        if not m:
            sys.stderr.write(f"FATAL: Missing/malformed final PROVENANCE record in {p}: {lines[-1]}\n")
            sys.exit(1)
        got = m.group(1)
        if got != expected_sha:
            sys.stderr.write(f"FATAL: {role} provenance mismatch in {fn}: got {got}, expected {expected_sha}\n")
            sys.exit(1)

check_role(col_logs, col_sha, "collar")
check_role(blk_logs, blk_sha, "bulk")
print(f"  [Provenance] PASS: all {len(col_logs)} collar + {len(blk_logs)} bulk logs matched role-specific 64-char bin_sha256")
PY
}

verify_lean_version_exact_file() {
  local ver_file="$1"
  "$PYTHON_BIN" -I - "$ver_file" <<'PY'
import re, sys
with open(sys.argv[1], "rb") as f:
    raw_b = f.read()
# Raw byte-exact check BEFORE decoding: catches NUL bytes stripped by Bash command substitution & non-ASCII bytes (R17-m5 fix!)
if b"\x00" in raw_b or b"\r" in raw_b:
    sys.stderr.write(f"FATAL: NUL or CR byte in Lean stdout banner {raw_b!r}\n")
    sys.exit(1)
if raw_b.endswith(b"\n"):
    raw_b = raw_b[:-1]
if b"\n" in raw_b or not re.match(rb"^Lean \(version 4\.33\.1, [\x21-\x27\x2a-\x7e][\x20-\x27\x2a-\x7e]*\)$", raw_b):
    sys.stderr.write(f"FATAL: Project-local Lean stdout banner {raw_b!r} does not match single-line ASCII 'Lean (version 4.33.1, <info>)'!\n")
    sys.exit(1)
PY
}

verify_lean_version_exact() {
  local ver_stdout="$1"
  "$PYTHON_BIN" -I - "$ver_stdout" <<'PY'
import re, sys
raw = sys.argv[1]
if "\r" in raw or "\x00" in raw:
    sys.stderr.write(f"FATAL: CR or NUL in Lean stdout banner {raw!r}\n")
    sys.exit(1)
if raw.endswith("\n"):
    raw = raw[:-1]
# Strict single-line printable-ASCII non-empty suffix balanced banner (MINOR 8 + m6 fix: rejects trailing blank lines & Unicode line seps!)
if "\n" in raw or not re.match(r"^Lean \(version 4\.33\.1, [\x21-\x27\x2a-\x7e][\x20-\x27\x2a-\x7e]*\)$", raw, re.ASCII):
    sys.stderr.write(f"FATAL: Project-local Lean stdout banner {raw!r} does not match single-line ASCII 'Lean (version 4.33.1, <info>)'!\n")
    sys.exit(1)
PY
}

# Verify compiler identity, major version, AND positive strict-FP flags across BOTH -O2 and -O3 with -pthread (M1 + M2 fix!)
verify_cxx_identity() {
  local cxx="$1" want="$2"
  local ver_out ver macros cc1_o2 cc1_o3
  local -a extra_arch=()
  if [[ "$ARCH" == "x86_64" || "$ARCH" == "amd64" ]]; then
    extra_arch=(-mno-fma)
  fi
  if ! ver_out="$(run_clean_env "$cxx" --version 2>&1)"; then
    echo "ERROR: '$cxx --version' exited nonzero!" >&2; return 1
  fi
  ver="${ver_out%%$'\n'*}"
  if ! macros="$(run_clean_env "$cxx" -dM -E -O3 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -pthread -x c++ /dev/null 2>&1)"; then
    echo "ERROR: '$cxx -dM -E -O3 -std=c++17 -frounding-math -ffp-contract=off ...' exited nonzero!" >&2; return 1
  fi
  # Interrogate BOTH -O2 (102c) and -O3 (102b/102e) build flag sets including -Wall -Wextra -pthread (M1 fix!)
  if ! cc1_o2="$(run_clean_env "$cxx" -### -O2 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -pthread -c -x c++ /dev/null -o /dev/null 2>&1)"; then
    echo "ERROR: '$cxx -### -O2 -std=c++17 ...' exited nonzero!" >&2; return 1
  fi
  if ! cc1_o3="$(run_clean_env "$cxx" -### -O3 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -pthread -c -x c++ /dev/null -o /dev/null 2>&1)"; then
    echo "ERROR: '$cxx -### -O3 -std=c++17 ...' exited nonzero!" >&2; return 1
  fi
  # Emitted-IR (Clang) / emitted-assembly (GCC) behavioral strict-FP probe at BOTH -O2 and -O3 (R20-M2 fix!):
  # Catches ANY unsafe-FP flag alias (e.g. -cl-unsafe-math-optimizations, -mreassociate, -ffp-eval-method=extended)
  # directly in the generated arithmetic regardless of frontend spelling!
  local probe_src='double fp_probe(double a, double b, double c) { double p = a * b; return (p + c) + (a - a); }'
  local emit_o2="" emit_o3=""
  if [[ "$want" == "clang" ]]; then
    if ! emit_o2="$(run_clean_env "$cxx" -S -emit-llvm -O2 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -x c++ - -o - <<<"$probe_src" 2>&1)"; then
      echo "ERROR: '$cxx -S -emit-llvm -O2 ...' strict-FP IR probe failed!" >&2; return 1
    fi
    if ! emit_o3="$(run_clean_env "$cxx" -S -emit-llvm -O3 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -x c++ - -o - <<<"$probe_src" 2>&1)"; then
      echo "ERROR: '$cxx -S -emit-llvm -O3 ...' strict-FP IR probe failed!" >&2; return 1
    fi
  else
    if ! emit_o2="$(run_clean_env "$cxx" -S -O2 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -x c++ - -o - <<<"$probe_src" 2>&1)"; then
      echo "ERROR: '$cxx -S -O2 ...' strict-FP assembly probe failed!" >&2; return 1
    fi
    if ! emit_o3="$(run_clean_env "$cxx" -S -O3 -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off ${extra_arch[@]+"${extra_arch[@]}"} -x c++ - -o - <<<"$probe_src" 2>&1)"; then
      echo "ERROR: '$cxx -S -O3 ...' strict-FP assembly probe failed!" >&2; return 1
    fi
  fi
  "$PYTHON_BIN" -I -c '
import re, shlex, sys
cxx, want, allow_any, ver, cc1_o2, cc1_o3, emit_o2, emit_o3 = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6], sys.argv[7], sys.argv[8]
macros = sys.stdin.read()
has_clang = bool(re.search(r"^#define __clang__\b", macros, re.M))
m_gnuc = re.search(r"^#define __GNUC__ ([0-9]+)$", macros, re.M)
m_clang_maj = re.search(r"^#define __clang_major__ ([0-9]+)$", macros, re.M)
if re.search(r"^#define __FAST_MATH__\b", macros, re.M) or re.search(r"^#define __FINITE_MATH_ONLY__ 1\b", macros, re.M):
    sys.stderr.write(f"ERROR: {cxx} enabled fast-math/finite-math-only despite -frounding-math -ffp-contract=off!\n")
    sys.exit(1)
if want == "gcc":
    if has_clang or "clang" in ver.lower():
        sys.stderr.write(f"ERROR: {cxx} is Clang (defines __clang__), not GNU GCC ({ver})\n")
        sys.exit(1)
    if not m_gnuc:
        sys.stderr.write(f"ERROR: {cxx} does not define __GNUC__ ({ver})\n")
        sys.exit(1)
    if not allow_any and m_gnuc.group(1) != "14":
        sys.stderr.write(f"ERROR: {cxx} is GCC {m_gnuc.group(1)}, expected GCC 14 ({ver}); pass --allow-any-cxx to override.\n")
        sys.exit(1)
else:
    if not has_clang or not m_clang_maj:
        sys.stderr.write(f"ERROR: {cxx} does not define __clang__/__clang_major__ ({ver})\n")
        sys.exit(1)
    if not allow_any and m_clang_maj.group(1) != "19":
        sys.stderr.write(f"ERROR: {cxx} is Clang {m_clang_maj.group(1)}, expected Clang 19 ({ver}); pass --allow-any-cxx to override.\n")
        sys.exit(1)

def audit_driver_trace(trace_label, cc1_out):
    invocations = []
    for ln in cc1_out.splitlines():
        s = ln.strip()
        if not s:
            continue
        # Fail closed on malformed/unparseable frontend lines instead of skipping them (M2 fix!)
        try:
            toks = shlex.split(s)
        except ValueError as exc:
            if ("-cc1" in s) or ("cc1plus" in s):
                sys.stderr.write(f"ERROR: Unparseable {want} frontend line in {trace_label} ({cxx}): {exc}: {s}\n")
                sys.exit(1)
            continue
        if not toks:
            continue
        if want == "clang":
            if "-cc1" in toks[1:]:
                invocations.append(toks)
        else:
            if any(tok.endswith("/cc1plus") or tok == "cc1plus" for tok in toks[:2]):
                invocations.append(toks)

    if not invocations:
        sys.stderr.write(f"ERROR: Could not parse effective compiler invocation ({want}/{trace_label}) from {cxx} -### output!\n")
        sys.exit(1)

    for inv_idx, inv_tokens in enumerate(invocations):
        rounding_on = False
        contract_off = False
        unsafe_flags = set()
        for tok in inv_tokens:
            if tok == "-frounding-math":
                rounding_on = True
            if tok == "-fno-rounding-math":
                rounding_on = False
            if tok == "-ffp-contract=off":
                contract_off = True
            elif tok.startswith("-ffp-contract="):
                contract_off = False
            if tok in ("-ffast-math", "-Ofast"):
                rounding_on = False
                contract_off = False
                unsafe_flags.add(tok)
            if tok == "-fno-fast-math":
                unsafe_flags.discard("-ffast-math")
            # Reject non-IEEE denormal flushing modes (e.g. -fdenormal-fp-math=positive-zero — M2 fix!)
            if tok.startswith("-fdenormal-fp-math=") or tok.startswith("-fdenormal-fp-math-f32="):
                val = tok.split("=", 1)[1]
                if val not in ("ieee", "ieee,ieee"):
                    unsafe_flags.add(tok)
                else:
                    unsafe_flags = {u for u in unsafe_flags if not u.startswith(tok.split("=", 1)[0] + "=")}
            if tok.startswith("-ffp-model="):
                val = tok.split("=", 1)[1]
                if val not in ("strict", "precise"):
                    unsafe_flags.add(tok)
                else:
                    unsafe_flags = {u for u in unsafe_flags if not u.startswith("-ffp-model=")}
            if tok.startswith("-ffp-eval-method="):
                val = tok.split("=", 1)[1]
                if val not in ("source", "double"):
                    unsafe_flags.add(tok)
                else:
                    unsafe_flags = {u for u in unsafe_flags if not u.startswith("-ffp-eval-method=")}
            if tok.startswith("-fexcess-precision="):
                val = tok.split("=", 1)[1]
                if val != "standard":
                    unsafe_flags.add(tok)
                else:
                    unsafe_flags = {u for u in unsafe_flags if not u.startswith("-fexcess-precision=")}
            if tok.startswith("-mfpmath="):
                val = tok.split("=", 1)[1]
                if "387" in val or "both" in val:
                    unsafe_flags.add(tok)
                else:
                    unsafe_flags = {u for u in unsafe_flags if not u.startswith("-mfpmath=")}
            if tok in (
                "-funsafe-math-optimizations", "-menable-unsafe-fp-math",
                "-cl-unsafe-math-optimizations", "-cl-fast-relaxed-math",
                "-cl-finite-math-only", "-cl-no-signed-zeros",
                "-cl-mad-enable", "-cl-denorms-are-zero",
                "-cl-single-precision-constant",
                "-freciprocal-math", "-mreassoc", "-mreassociate", "-fassociative-math",
                "-fno-signed-zeros", "-ffinite-math-only",
                "-menable-no-infs", "-menable-no-nans",
                "-fno-honor-infinities", "-fno-honor-nans",
                "-fapprox-func", "-mdaz-ftz", "-mno-ieee-fp",
                "-m80387",
            ):
                unsafe_flags.add(tok)
            if tok == "-fno-reciprocal-math":
                unsafe_flags.discard("-freciprocal-math")
            if tok == "-fno-associative-math":
                unsafe_flags.discard("-fassociative-math")
            if tok == "-mno-reassociate":
                unsafe_flags.discard("-mreassociate")
                unsafe_flags.discard("-mreassoc")
            if tok == "-fsigned-zeros":
                unsafe_flags.discard("-fno-signed-zeros")
            if tok == "-fno-finite-math-only":
                unsafe_flags.discard("-ffinite-math-only")
            if tok == "-fhonor-infinities":
                unsafe_flags.discard("-fno-honor-infinities")
                unsafe_flags.discard("-menable-no-infs")
            if tok == "-fhonor-nans":
                unsafe_flags.discard("-fno-honor-nans")
                unsafe_flags.discard("-menable-no-nans")
            if tok == "-fno-approx-func":
                unsafe_flags.discard("-fapprox-func")
            if tok == "-fno-unsafe-math-optimizations":
                unsafe_flags.discard("-funsafe-math-optimizations")

        if not (rounding_on and contract_off) or unsafe_flags:
            sys.stderr.write(
                f"ERROR: Effective {want} ({trace_label}) invocation #{inv_idx} for {cxx} failed strict-FP audit "
                f"(rounding_on={rounding_on}, contract_off={contract_off}, unsafe={sorted(unsafe_flags)})!\n"
            )
            sys.exit(1)

audit_driver_trace("-O2", cc1_o2)
audit_driver_trace("-O3", cc1_o3)

def audit_emitted_probe(opt_label, code):
    if want == "clang":
        if "x86_fp80" in code:
            sys.stderr.write(f"ERROR: Clang ({opt_label}) strict-FP IR probe for {cxx} emitted x86_fp80 extended precision!\n")
            sys.exit(1)
        if re.search(r"@llvm\.(?:experimental\.constrained\.)?(?:fma|fmuladd)\b", code):
            sys.stderr.write(f"ERROR: Clang ({opt_label}) strict-FP IR probe for {cxx} emitted FMA contraction!\n")
            sys.exit(1)
        for req_op in ("fmul", "fadd", "fsub"):
            pat = rf"call\s+([^\n@]*?)double\s+@llvm\.experimental\.constrained\.{req_op}\.f64\([^\n]*round\.dynamic"
            matches = re.findall(pat, code)
            if not matches:
                sys.stderr.write(
                    f"ERROR: Clang ({opt_label}) strict-FP IR probe for {cxx} missing round.dynamic constrained {req_op}!\n"
                )
                sys.exit(1)
            for prefix in matches:
                bad_fmf = re.findall(r"\b(reassoc|nnan|ninf|nsz|arcp|contract|afn|fast)\b", prefix)
                if bad_fmf:
                    sys.stderr.write(
                        f"ERROR: Clang ({opt_label}) strict-FP IR probe for {cxx} emitted unsafe fast-math flags {bad_fmf} on {req_op}!\n"
                    )
                    sys.exit(1)
        # Also reject ANY unconstrained fmul/fadd/fsub or any fast-math flag on any call/fp instruction
        for ln in code.splitlines():
            s = ln.strip()
            if re.match(r"^%\S+\s*=\s*(?:fmul|fadd|fsub)\b", s):
                sys.stderr.write(f"ERROR: Clang ({opt_label}) strict-FP IR probe for {cxx} emitted unconstrained FP op: {s}\n")
                sys.exit(1)
    else:
        # GCC assembly behavioral audit: reject FMA, reject x87 80-bit instructions, require non-folded FP mul/add/sub
        insns = [ln.strip().lower() for ln in code.splitlines() if ln.strip() and not ln.strip().startswith((".", "#", "/", "@"))]
        for ln in insns:
            tok0 = ln.split()[0] if ln.split() else ""
            if re.match(r"^v?f(?:n)?m(?:add|sub)", tok0):
                sys.stderr.write(f"ERROR: GCC ({opt_label}) strict-FP asm probe for {cxx} emitted FMA instruction: {ln}\n")
                sys.exit(1)
            if tok0 in ("fld", "fldl", "flds", "fldt", "fstp", "fstpl", "fstpt", "faddp", "fmulp", "fsubp", "fdivp"):
                sys.stderr.write(f"ERROR: GCC ({opt_label}) strict-FP asm probe for {cxx} emitted x87 80-bit instruction: {ln}\n")
                sys.exit(1)
        has_mul = any(re.match(r"^(?:v?mulsd|fmul)\b", ln) for ln in insns)
        has_add = any(re.match(r"^(?:v?addsd|fadd)\b", ln) for ln in insns)
        has_sub = any(re.match(r"^(?:v?subsd|fsub)\b", ln) for ln in insns)
        if not (has_mul and has_add and has_sub):
            sys.stderr.write(
                f"ERROR: GCC ({opt_label}) strict-FP asm probe for {cxx} missing non-folded FP mul/add/sub "
                f"(mul={has_mul}, add={has_add}, sub={has_sub})!\n"
            )
            sys.exit(1)

audit_emitted_probe("-O2", emit_o2)
audit_emitted_probe("-O3", emit_o3)
' "$cxx" "$want" "$ALLOW_ANY_CXX" "$ver" "$cc1_o2" "$cc1_o3" "$emit_o2" "$emit_o3" <<<"$macros"
}

# Reject control characters in physical CWD unconditionally (m4 fix!)
check_cwd_safe() {
  "$PYTHON_BIN" -I - <<'PY'
import os, sys
cwd = os.getcwd()
if any(ord(c) < 32 or ord(c) == 127 for c in cwd):
    sys.stderr.write(f"FATAL: Current working directory contains ASCII control characters: {cwd!r}\n")
    sys.exit(2)
PY
}

# Reject mounted cleanup roots or mounted descendants (incl. same-FS Linux bind mounts — B1 + M5 fix!).
# Production entrypoint NEVER reads any environment variable override; self-tests call _reject_mounts_in_cleanup_paths_impl directly.
_reject_mounts_in_cleanup_paths_impl() {
  local mode="$1" mountinfo_file="$2"
  shift 2
  "$PYTHON_BIN" -I - "$mode" "$mountinfo_file" "$@" <<'PY'
import os, re, sys

mode = sys.argv[1]
mountinfo_path = sys.argv[2]
cleanup_paths = sys.argv[3:]

def unescape_mountinfo_bytes(b):
    return re.sub(rb"\\([0-7]{3})", lambda m: bytes([int(m.group(1), 8)]), b)

def parse_mountinfo_bytes(path):
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError as exc:
        sys.stderr.write(f"FATAL: Cannot read mount table '{path}' before --force cleanup: {exc}\n")
        sys.exit(2)
    targets = set()
    n_lines = 0
    for idx, line in enumerate(raw.split(b"\n"), 1):
        if not line:
            continue
        n_lines += 1
        # Linux proc(5) mountinfo separates fields strictly by ASCII space 0x20 (spaces in paths are \040-escaped)
        # Format: mount_id parent_id major:minor root mount_point mount_opts [optional...] - fstype mount_source super_opts
        parts = line.split(b" ")
        if len(parts) < 10 or b"-" not in parts[6:]:
            sys.stderr.write(f"FATAL: Malformed mountinfo line {idx} in '{path}' before --force cleanup!\n")
            sys.exit(2)
        sep_idx = parts.index(b"-", 6)
        if len(parts) < sep_idx + 4 or not all(parts[sep_idx + k] for k in (1, 2, 3)):
            sys.stderr.write(f"FATAL: Truncated mountinfo fields after '-' on line {idx} in '{path}' before --force cleanup!\n")
            sys.exit(2)
        if not (parts[0].isdigit() and parts[1].isdigit() and re.fullmatch(rb"[0-9]+:[0-9]+", parts[2])):
            sys.stderr.write(f"FATAL: Invalid mountinfo header on line {idx} in '{path}' before --force cleanup!\n")
            sys.exit(2)
        mt = os.path.normpath(unescape_mountinfo_bytes(parts[4]))
        if not mt.startswith(b"/"):
            sys.stderr.write(f"FATAL: Non-absolute mount target on line {idx} in '{path}' before --force cleanup!\n")
            sys.exit(2)
        targets.add(mt)
    if n_lines == 0:
        sys.stderr.write(f"FATAL: Empty mount table '{path}' before --force cleanup!\n")
        sys.exit(2)
    return targets

require_mountinfo = (mode == "fixture") or sys.platform.startswith("linux")
mount_targets = set()
if require_mountinfo:
    mount_targets = parse_mountinfo_bytes(mountinfo_path)

def fail_walk(err):
    sys.stderr.write(f"FATAL: Incomplete directory inspection before --force cleanup ({err}); refusing to delete!\n")
    sys.exit(2)

for p in cleanup_paths:
    p_b = os.fsencode(p)
    if not os.path.lexists(p_b):
        continue
    try:
        pr = os.path.realpath(p_b)
        root_st = os.lstat(pr)
    except OSError as exc:
        sys.stderr.write(f"FATAL: Cannot inspect cleanup path '{p}' before --force cleanup: {exc}\n")
        sys.exit(2)
    # 1. Check raw-byte /proc/self/mountinfo targets for ANY mount at or strictly inside pr
    for mt in mount_targets:
        if mt == pr or pr == b"/" or mt.startswith(pr + b"/"):
            sys.stderr.write(f"FATAL: Refusing --force cleanup across mount point {mt!r} inside {pr!r}!\n")
            sys.exit(2)
    # 2. Portable checks: reject os.path.ismount and cross-device descendants (fail closed on any OSError)
    if os.path.ismount(pr):
        sys.stderr.write(f"FATAL: Refusing --force cleanup of mount point {pr!r}!\n")
        sys.exit(2)
    if os.path.isdir(pr) and not os.path.islink(pr):
        root_dev = root_st.st_dev
        for dirpath, dirnames, _ in os.walk(pr, followlinks=False, onerror=fail_walk):
            for d in dirnames:
                sub = os.path.join(dirpath, d)
                try:
                    st = os.lstat(sub)
                except OSError as exc:
                    sys.stderr.write(f"FATAL: Cannot lstat descendant {sub!r} before --force cleanup: {exc}\n")
                    sys.exit(2)
                if os.path.islink(sub):
                    continue
                if os.path.ismount(sub):
                    sys.stderr.write(f"FATAL: Refusing --force cleanup across mounted descendant {sub!r}!\n")
                    sys.exit(2)
                if st.st_dev != root_dev:
                    sys.stderr.write(f"FATAL: Refusing --force cleanup across cross-device descendant {sub!r}!\n")
                    sys.exit(2)
PY
}

reject_mounts_in_cleanup_paths() {
  _reject_mounts_in_cleanup_paths_impl production "/proc/self/mountinfo" "$@"
}

# Exact-path atomic publication via os.link / os.replace (MAJOR 5 fix: NEVER moves file into a late directory!)
publish_file_exact() {
  local tmp_file="$1" dst_file="$2" force_flag="$3" label="${4:-file}"
  "$PYTHON_BIN" -I - "$tmp_file" "$dst_file" "$force_flag" "$label" <<'PY'
import os, sys
tmp_f, dst_f, force, label = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
if os.path.isdir(dst_f) and not os.path.islink(dst_f):
    sys.stderr.write(f"FATAL: Refusing to publish {label} onto existing directory '{dst_f}'!\n")
    sys.exit(2)
if force == 0:
    try:
        os.link(tmp_f, dst_f)
    except FileExistsError:
        sys.stderr.write(f"FATAL: Refusing to overwrite existing {label} '{dst_f}' without --force!\n")
        sys.exit(2)
    except OSError as exc:
        sys.stderr.write(f"FATAL: Exclusive publication of {label} '{dst_f}' failed: {exc}\n")
        sys.exit(2)
    os.unlink(tmp_f)
else:
    try:
        os.replace(tmp_f, dst_f)
    except OSError as exc:
        sys.stderr.write(f"FATAL: Atomic replacement of {label} '{dst_f}' failed: {exc}\n")
        sys.exit(2)
PY
}

publish_receipt() {
  publish_file_exact "$1" "$2" "$3" "receipt"
}

# Bind SHA-256 verification and ZIP extraction to the EXACT SAME open file descriptor (MAJOR 6 fix!)
verify_and_extract_zip_fd() {
  local zip_path="$1" expected_sha="$2" dest_dir="$3"
  "$PYTHON_BIN" -I - "$zip_path" "$expected_sha" "$dest_dir" <<'PY'
import hashlib, os, stat, sys, zipfile

zip_path, expected_sha, dest_dir = sys.argv[1], sys.argv[2], sys.argv[3]
dest_real = os.path.realpath(dest_dir)
with open(zip_path, "rb") as fp:
    h = hashlib.sha256()
    while True:
        chunk = fp.read(1024 * 1024)
        if not chunk:
            break
        h.update(chunk)
    got_sha = h.hexdigest()
    if got_sha != expected_sha:
        sys.stderr.write(f"FATAL: SHA-256 mismatch for '{zip_path}'! Expected {expected_sha}, got {got_sha}\n")
        sys.exit(1)
    print(f"  [SHA-256] PASS (fd-bound): {got_sha}")
    fp.seek(0)
    with zipfile.ZipFile(fp, "r") as zf:
        for info in zf.infolist():
            mode = info.external_attr >> 16
            if stat.S_ISLNK(mode):
                sys.stderr.write(f"FATAL: Refusing symlink entry '{info.filename}' inside archive!\n")
                sys.exit(1)
            norm = os.path.normpath(info.filename)
            if os.path.isabs(info.filename) or norm == ".." or norm.startswith(".." + os.sep):
                sys.stderr.write(f"FATAL: Refusing unsafe path '{info.filename}' inside archive!\n")
                sys.exit(1)
            out_path = os.path.realpath(os.path.join(dest_real, norm))
            if out_path != dest_real and not out_path.startswith(dest_real + os.sep):
                sys.stderr.write(f"FATAL: Archive entry '{info.filename}' escapes destination!\n")
                sys.exit(1)
            if info.is_dir():
                os.makedirs(out_path, exist_ok=True)
            else:
                os.makedirs(os.path.dirname(out_path), exist_ok=True)
                with zf.open(info, "r") as src_f, open(out_path, "wb") as dst_f:
                    while True:
                        buf = src_f.read(65536)
                        if not buf:
                            break
                        dst_f.write(buf)
                perm = mode & 0o777
                if perm:
                    os.chmod(out_path, perm)
PY
}

# Reject control characters (in BOTH raw arg and CWD!), '..' traversal, and symlinks across ALL components (BLOCKER 2 fix!)
reject_symlinks_in_path() {
  local target_path="$1"
  "$PYTHON_BIN" -I - "$target_path" <<'PY'
import os, sys
raw = sys.argv[1]
if not raw:
    sys.stderr.write("FATAL: Empty path supplied.\n")
    sys.exit(2)
if any(ord(c) < 32 or ord(c) == 127 for c in raw):
    sys.stderr.write(f"FATAL: Refusing path containing ASCII control characters: {raw!r}\n")
    sys.exit(2)
raw_parts = [p for p in raw.split("/") if p]
if ".." in raw_parts:
    sys.stderr.write(f"FATAL: Refusing path '{raw}' containing parent-traversal component '..'!\n")
    sys.exit(2)
if os.path.isabs(raw):
    cur = ""
    parts = raw_parts
else:
    cwd = os.getcwd()
    if any(ord(c) < 32 or ord(c) == 127 for c in cwd):
        sys.stderr.write(f"FATAL: Refusing relative path '{raw}' because current working directory contains ASCII control characters: {cwd!r}\n")
        sys.exit(2)
    cwd_parts = [p for p in cwd.split("/") if p]
    cur = ""
    for part in cwd_parts:
        cur = cur + "/" + part
        if os.path.islink(cur):
            sys.stderr.write(f"FATAL: Refusing relative path '{raw}' whose working directory traverses symlink '{cur}'!\n")
            sys.exit(2)
    parts = raw_parts
for part in parts:
    if part == ".":
        continue
    cur = (cur + "/" + part) if cur else ("/" + part)
    if os.path.islink(cur):
        sys.stderr.write(f"FATAL: Refusing path '{raw}' traversing symlink component '{cur}'!\n")
        sys.exit(2)
PY
}

# Check offline archives against the ENTIRE preflight/cleanup set by BOTH lexical realpath AND filesystem identity (st_dev, st_ino)
# Catches case-insensitive aliases like $W/102B/keep.zip vs $W/102b (BLOCKER 1 fix!)
check_offline_archives_safe() {
  "$PYTHON_BIN" -I - "$@" <<'PY'
import os, sys

sep = sys.argv.index("--")
raw_zips = sys.argv[1:sep]
raw_paths = sys.argv[sep + 1:]

def ancestors_real(path):
    res = []
    cur = os.path.realpath(path)
    while True:
        res.append(cur)
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    return res

def stat_key(path):
    try:
        st = os.stat(path)
        return (st.st_dev, st.st_ino)
    except OSError:
        return None

path_real_list = [os.path.realpath(p) for p in raw_paths]
# Collect filesystem identities of EVERY existing planned cleanup/work path
path_identities = {}
for p in raw_paths:
    k = stat_key(p)
    if k is not None:
        path_identities[k] = p

for z in raw_zips:
    zr = os.path.realpath(z)
    # 1. Lexical prefix intersection check (covers non-existent planned paths too)
    for pr in path_real_list:
        if zr == pr or zr.startswith(pr + os.sep) or pr.startswith(zr + os.sep):
            sys.stderr.write(f"FATAL: Offline archive '{zr}' intersects planned work/cleanup path '{pr}'!\n")
            sys.exit(2)
    # 2. Filesystem-identity (st_dev, st_ino) check across the archive and EVERY ancestor directory
    #    Catches case-insensitive aliases ($W/102B/input.zip vs $W/102b) and bind/hardlink aliases!
    for anc in ancestors_real(z):
        ak = stat_key(anc)
        if ak is not None and ak in path_identities:
            sys.stderr.write(
                f"FATAL: Offline archive '{z}' (ancestor '{anc}') shares filesystem identity with "
                f"planned work/cleanup path '{path_identities[ak]}'!\n"
            )
            sys.exit(2)
    zk = stat_key(z)
    if zk is not None:
        for p in raw_paths:
            for panc in ancestors_real(p):
                if stat_key(panc) == zk:
                    sys.stderr.write(f"FATAL: Offline archive '{z}' is an ancestor of planned path '{p}'!\n")
                    sys.exit(2)
PY
}

run_self_test() {
  # Run inside an isolated subshell with an EXIT trap so any set -e abort still cleans $td (m8 fix!)
  (
  set -euo pipefail
  echo "=== Running verify_released_v2.sh fail-closed self-tests ==="
  local td
  td="$(mktemp -d /tmp/c2_kit_selftest.XXXXXX)"
  trap 'rm -rf "$td"' EXIT

  # Helper asserting a command fails AND emits the expected diagnostic substring (m6 fix!)
  assert_fails_with() {
    local expected_sub="$1"; shift
    local out rc
    set +e
    out="$("$@" 2>&1)"
    rc=$?
    set -e
    if [[ "$rc" -eq 0 ]]; then
      echo "SELF-TEST FAIL: expected failure containing '$expected_sub', but command succeeded!" >&2
      return 1
    fi
    if [[ "$out" != *"$expected_sub"* ]]; then
      echo "SELF-TEST FAIL: expected diagnostic '$expected_sub', got: $out" >&2
      return 1
    fi
  }

  # 1. Platform-specific nm validator tests (incl. _finite negative controls — B2 + B4)
  for bad_out in "" "nm: foo: no symbols" "U" "garbage" \
    "U fma@GLIBC_2.2.5" "U fmaf64" "U f32fmaf64" "U __fma" "U ffma@GLIBC_2.35" \
    "U ffmal" "U dfmal" "U f32xfmaf64" "U fmaq@QUADMATH_1.0" \
    "U __fma_finite@GLIBC_2.15" "U __fmal_finite" "U __fmaf_finite@GLIBC_2.15"; do
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "$bad_out" > "$td/nm_t"
    chmod +x "$td/nm_t"
    if NM_CMD="$td/nm_t" audit_nm_no_fma "/dev/null" "Linux" >/dev/null 2>&1; then
      echo "SELF-TEST FAIL: bad Linux nm case '$bad_out' was accepted!" >&2; return 1
    fi
  done
  # Darwin ___fma_finite negative control (B2)
  printf '#!/usr/bin/env bash\nprintf "___fma_finite\\n"\n' > "$td/nm_mac_bad"
  chmod +x "$td/nm_mac_bad"
  if NM_CMD="$td/nm_mac_bad" audit_nm_no_fma "/dev/null" "Darwin" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: Darwin ___fma_finite was accepted (B2)!" >&2; return 1
  fi
  # Legitimate C++ symbol containing 'invalid' and fmax must PASS (B2 + B4)
  printf '#!/usr/bin/env bash\nprintf "U printf\\nU fmax@GLIBC_2.2.5\\nU _ZSt24__throw_invalid_argumentPKc@GLIBCXX_3.4\\n"\n' > "$td/nm_ok"
  chmod +x "$td/nm_ok"
  NM_CMD="$td/nm_ok" audit_nm_no_fma "/dev/null" "Linux" >/dev/null

  # 1b. Compiler identity + positive -### strict-FP driver + emitted-IR/asm verification tests (B1 + MAJOR 4 + R20-M2)
  cat > "$td/fake_gcc14" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -quiet -frounding-math -ffp-contract=off /dev/null' >&2
elif [[ "$1" == "-S" ]]; then printf '\tmulsd %%xmm1, %%xmm0\n\taddsd %%xmm2, %%xmm0\n\tsubsd %%xmm1, %%xmm1\n\tret\n'
else printf '#define __GNUC__ 14\n#define __GNUC_MINOR__ 2\n'; fi
EOF
  cat > "$td/fake_gcc13" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-13 (Ubuntu 13.3.0) 13.3.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/13/cc1plus -quiet -frounding-math -ffp-contract=off /dev/null' >&2
elif [[ "$1" == "-S" ]]; then printf '\tmulsd %%xmm1, %%xmm0\n\taddsd %%xmm2, %%xmm0\n\tsubsd %%xmm1, %%xmm1\n\tret\n'
else printf '#define __GNUC__ 13\n'; fi
EOF
  cat > "$td/fake_clang19" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-triple" "x86_64-pc-linux-gnu" "-ffp-contract=off" "-frounding-math" "-x" "c++" "/dev/null"' >&2
elif [[ "$1" == "-S" ]]; then
  cat <<'IR'
  %4 = tail call double @llvm.experimental.constrained.fmul.f64(double %0, double %1, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %5 = tail call double @llvm.experimental.constrained.fadd.f64(double %4, double %2, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %6 = tail call double @llvm.experimental.constrained.fsub.f64(double %0, double %0, metadata !"round.dynamic", metadata !"fpexcept.ignore")
IR
else
  for i in $(seq 1 4000); do echo "#define DUMMY_MACRO_$i 1"; done
  printf '#define __clang__ 1\n#define __clang_major__ 19\n#define __GNUC__ 4\n'
fi
EOF
  cat > "$td/fake_clang19_cl_unsafe" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-ffp-contract=off" "-frounding-math" "-cl-unsafe-math-optimizations"' >&2
elif [[ "$1" == "-S" ]]; then
  cat <<'IR'
  %4 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fmul.f64(double %0, double %1, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %5 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fadd.f64(double %4, double %2, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %6 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fsub.f64(double %0, double %0, metadata !"round.dynamic", metadata !"fpexcept.ignore")
IR
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_clang19_eval_ext" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-ffp-contract=off" "-frounding-math" "-ffp-eval-method=extended"' >&2
elif [[ "$1" == "-S" ]]; then echo '  %4 = fpext double %0 to x86_fp80'
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_clang19_ir_reassoc" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-ffp-contract=off" "-frounding-math"' >&2
elif [[ "$1" == "-S" ]]; then
  cat <<'IR'
  %4 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fmul.f64(double %0, double %1, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %5 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fadd.f64(double %4, double %2, metadata !"round.dynamic", metadata !"fpexcept.ignore")
  %6 = tail call reassoc nsz arcp afn double @llvm.experimental.constrained.fsub.f64(double %0, double %0, metadata !"round.dynamic", metadata !"fpexcept.ignore")
IR
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_clang19_ir_fp80" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-ffp-contract=off" "-frounding-math"' >&2
elif [[ "$1" == "-S" ]]; then echo '  %4 = fpext double %0 to x86_fp80'
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_gcc14_asm_fma" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -quiet -frounding-math -ffp-contract=off /dev/null' >&2
elif [[ "$1" == "-S" ]]; then printf '\tvfmadd213sd %%xmm2, %%xmm1, %%xmm0\n\tsubsd %%xmm1, %%xmm1\n\tret\n'
else printf '#define __GNUC__ 14\n'; fi
EOF
  cat > "$td/fake_gcc14_asm_foldsub" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -quiet -frounding-math -ffp-contract=off /dev/null' >&2
elif [[ "$1" == "-S" ]]; then printf '\tmulsd %%xmm1, %%xmm0\n\taddsd %%xmm2, %%xmm0\n\tret\n'
else printf '#define __GNUC__ 14\n'; fi
EOF
  cat > "$td/fake_empty_cxx" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "fake-cxx 1.0"; fi
EOF
  cat > "$td/fake_clang19_no_cc1" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ""
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_clang19_fail_probe" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo "driver error" >&2; exit 1
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_gcc14_missing_fp" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -quiet -ffp-contract=off /dev/null' >&2
else printf '#define __GNUC__ 14\n'; fi
EOF
  cat > "$td/fake_gcc14_recip" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -quiet -frounding-math -ffp-contract=off -freciprocal-math /dev/null' >&2
else printf '#define __GNUC__ 14\n'; fi
EOF
  cat > "$td/fake_gcc14_fastmath_order" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "g++-14 (Ubuntu 14.2.0) 14.2.0"
elif [[ "$1" == "-###" ]]; then echo ' /usr/libexec/gcc/x86_64-linux-gnu/14/cc1plus -ffp-contract=off -ffast-math -frounding-math /dev/null' >&2
else printf '#define __GNUC__ 14\n'; fi
EOF
  cat > "$td/fake_clang19_denormal" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo ' "/usr/lib/llvm-19/bin/clang" "-cc1" "-ffp-contract=off" "-frounding-math" "-fdenormal-fp-math=positive-zero,positive-zero"' >&2
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  cat > "$td/fake_clang19_unterminated" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then
  printf 'clang -cc1 -frounding-math -ffp-contract=off\nclang -cc1 -ffast-math "unterminated\n' >&2
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  chmod +x "$td/fake_gcc14" "$td/fake_gcc13" "$td/fake_clang19" "$td/fake_empty_cxx" \
           "$td/fake_clang19_no_cc1" "$td/fake_clang19_fail_probe" "$td/fake_gcc14_missing_fp" \
           "$td/fake_gcc14_recip" "$td/fake_gcc14_fastmath_order" \
           "$td/fake_clang19_denormal" "$td/fake_clang19_unterminated" \
           "$td/fake_clang19_cl_unsafe" "$td/fake_clang19_eval_ext" \
           "$td/fake_clang19_ir_reassoc" "$td/fake_clang19_ir_fp80" \
           "$td/fake_gcc14_asm_fma" "$td/fake_gcc14_asm_foldsub"
  ALLOW_ANY_CXX=0 verify_cxx_identity "$td/fake_gcc14" gcc
  ALLOW_ANY_CXX=0 verify_cxx_identity "$td/fake_clang19" clang
  ALLOW_ANY_CXX=1 verify_cxx_identity "$td/fake_gcc13" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "expected GCC 14" verify_cxx_identity "$td/fake_gcc13" gcc
  ALLOW_ANY_CXX=1 assert_fails_with "is Clang" verify_cxx_identity "$td/fake_clang19" gcc
  ALLOW_ANY_CXX=1 assert_fails_with "does not define __clang__" verify_cxx_identity "$td/fake_gcc14" clang
  ALLOW_ANY_CXX=0 assert_fails_with "does not define __GNUC__" verify_cxx_identity "$td/fake_empty_cxx" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "Could not parse effective compiler invocation" verify_cxx_identity "$td/fake_clang19_no_cc1" clang
  ALLOW_ANY_CXX=0 assert_fails_with "exited nonzero" verify_cxx_identity "$td/fake_clang19_fail_probe" clang
  ALLOW_ANY_CXX=0 assert_fails_with "failed strict-FP audit" verify_cxx_identity "$td/fake_gcc14_missing_fp" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "failed strict-FP audit" verify_cxx_identity "$td/fake_gcc14_recip" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "failed strict-FP audit" verify_cxx_identity "$td/fake_gcc14_fastmath_order" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "failed strict-FP audit" verify_cxx_identity "$td/fake_clang19_denormal" clang
  ALLOW_ANY_CXX=0 assert_fails_with "Unparseable clang frontend line" verify_cxx_identity "$td/fake_clang19_unterminated" clang
  ALLOW_ANY_CXX=0 assert_fails_with "-cl-unsafe-math-optimizations" verify_cxx_identity "$td/fake_clang19_cl_unsafe" clang
  ALLOW_ANY_CXX=0 assert_fails_with "-ffp-eval-method=extended" verify_cxx_identity "$td/fake_clang19_eval_ext" clang
  ALLOW_ANY_CXX=0 assert_fails_with "emitted unsafe fast-math flags" verify_cxx_identity "$td/fake_clang19_ir_reassoc" clang
  ALLOW_ANY_CXX=0 assert_fails_with "emitted x86_fp80" verify_cxx_identity "$td/fake_clang19_ir_fp80" clang
  ALLOW_ANY_CXX=0 assert_fails_with "emitted FMA instruction" verify_cxx_identity "$td/fake_gcc14_asm_fma" gcc
  ALLOW_ANY_CXX=0 assert_fails_with "missing non-folded FP mul/add/sub" verify_cxx_identity "$td/fake_gcc14_asm_foldsub" gcc

  # 1c. Path safety, CWD trailing-newline (BLOCKER 2 + m4), offline-archive identity (BLOCKER 1),
  #     clean env sentinel (MAJOR 2 + M3), & exclusive receipt publication (MAJOR 6)
  if reject_symlinks_in_path $'/example/audit\n' >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: trailing newline path accepted (M4)!" >&2; return 1
  fi
  if reject_symlinks_in_path "/example/../audit" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: '..' traversal path accepted (M4)!" >&2; return 1
  fi
  local nl_dir="$td/cwd_nl"$'\n'
  mkdir -p "$nl_dir"
  if (cd "$nl_dir" && check_cwd_safe >/dev/null 2>&1); then
    echo "SELF-TEST FAIL: trailing-newline CWD accepted by check_cwd_safe (m4)!" >&2; return 1
  fi
  if (cd "$nl_dir" && reject_symlinks_in_path "." >/dev/null 2>&1); then
    echo "SELF-TEST FAIL: relative '.' inside trailing-newline CWD accepted (BLOCKER 2)!" >&2; return 1
  fi
  # Offline archive filesystem-identity check (BLOCKER 1: exact + case-alias when FS is case-insensitive!)
  mkdir -p "$td/w/102b" "$td/w/safe_outside"
  touch "$td/w/102b/keep.zip" "$td/w/safe_outside/ok.zip"
  check_offline_archives_safe "$td/w/safe_outside/ok.zip" -- "$td/w/102b" >/dev/null
  if check_offline_archives_safe "$td/w/102b/keep.zip" -- "$td/w/102b" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: offline archive inside cleanup dir accepted (BLOCKER 1)!" >&2; return 1
  fi
  if [[ -e "$td/w/102B/keep.zip" ]]; then
    if check_offline_archives_safe "$td/w/102B/keep.zip" -- "$td/w/102b" >/dev/null 2>&1; then
      echo "SELF-TEST FAIL: case-alias offline archive $td/w/102B/keep.zip vs $td/w/102b accepted (BLOCKER 1)!" >&2; return 1
    fi
  fi
  # Clean allowlisted environment strips CCC_OVERRIDE_OPTIONS and AUDIT_SENTINEL (MAJOR 2 + MAJOR 3)
  local leaked_override
  leaked_override="$(CCC_OVERRIDE_OPTIONS='+-fno-rounding-math' AUDIT_SENTINEL=x run_clean_env "$PYTHON_BIN" -I -c 'import os; print(os.environ.get("CCC_OVERRIDE_OPTIONS", "") + os.environ.get("AUDIT_SENTINEL", ""))')"
  if [[ -n "$leaked_override" ]]; then
    echo "SELF-TEST FAIL: CCC_OVERRIDE_OPTIONS/AUDIT_SENTINEL survived run_clean_env (MAJOR 2/3)!" >&2; return 1
  fi
  # Fake Clang reporting -fno-rounding-math or Clang's actual -mreassociate in -### MUST FAIL (MAJOR 2 + R19-M2)
  cat > "$td/fake_clang19_override" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo '"/usr/bin/clang-19" "-cc1" "-ffp-contract=off" "-frounding-math" "-fno-rounding-math"' >&2
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  chmod +x "$td/fake_clang19_override"
  if ALLOW_ANY_CXX=0 verify_cxx_identity "$td/fake_clang19_override" clang >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: Clang overriding -frounding-math accepted (MAJOR 2/4)!" >&2; return 1
  fi
  cat > "$td/fake_clang19_reassoc" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "Ubuntu clang version 19.1.1"
elif [[ "$1" == "-###" ]]; then echo '"/usr/bin/clang-19" "-cc1" "-triple" "x86_64-pc-linux-gnu" "-emit-obj" "-ffp-contract=off" "-frounding-math" "-mreassociate" "-O3"' >&2
else printf '#define __clang__ 1\n#define __clang_major__ 19\n'; fi
EOF
  chmod +x "$td/fake_clang19_reassoc"
  if ALLOW_ANY_CXX=0 verify_cxx_identity "$td/fake_clang19_reassoc" clang >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: Clang -mreassociate accepted (R19-M2)!" >&2; return 1
  fi
  local reassoc_out
  reassoc_out="$(ALLOW_ANY_CXX=0 verify_cxx_identity "$td/fake_clang19_reassoc" clang 2>&1 || true)"
  [[ "$reassoc_out" == *"-mreassociate"* ]] || { echo "SELF-TEST FAIL: -mreassociate diagnostic missing: $reassoc_out" >&2; return 1; }
  # Exclusive receipt/file publication refuses late overwrite AND late directory even with FORCE=1 (MAJOR 5)
  printf 'tmp\n' > "$td/r.tmp"
  printf 'existing\n' > "$td/r.dst"
  mkdir "$td/r_dir"
  assert_fails_with "Refusing to overwrite existing receipt" publish_receipt "$td/r.tmp" "$td/r.dst" 0
  assert_fails_with "onto existing directory" publish_receipt "$td/r.tmp" "$td/r_dir" 0
  assert_fails_with "onto existing directory" publish_receipt "$td/r.tmp" "$td/r_dir" 1
  publish_receipt "$td/r.tmp" "$td/r.new" 0
  [[ -f "$td/r.new" && ! -e "$td/r.tmp" && -z "$(ls -A "$td/r_dir")" ]] || { echo "SELF-TEST FAIL: publish_receipt failed!" >&2; return 1; }

  # B1 + m7: sha256_file works BEFORE preflight AND handles backslash-containing filenames without leading '\'
  printf 'hello\n' > "$td/file\\with_bs"
  local bs_sha
  bs_sha="$(sha256_file "$td/file\\with_bs")"
  [[ "$bs_sha" == "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03" ]] || {
    echo "SELF-TEST FAIL: sha256_file failed on backslash path (got '$bs_sha')!" >&2; return 1
  }
  # B1(R13) + M5(R12): mount-point / same-FS bind-mount cleanup guard (separate fixture, binary-safe, fail-closed!)
  mkdir -p "$td/w/102b/mounted-data" "$td/w/safe_outside"
  local w102b_real
  w102b_real="$("$PYTHON_BIN" -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$td/w/102b")"
  printf '99 28 259:2 /unrelated %s/mounted-data rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw\n' "$w102b_real" > "$td/fake_mountinfo"
  assert_fails_with "Refusing --force cleanup across mount point" \
    _reject_mounts_in_cleanup_paths_impl fixture "$td/fake_mountinfo" "$td/w/102b"
  _reject_mounts_in_cleanup_paths_impl fixture "$td/fake_mountinfo" "$td/w/safe_outside"
  # Escaped space (\040) and non-UTF8 bytes in mountinfo target MUST be detected cleanly without replacement corruption!
  "$PYTHON_BIN" -I -c '
import os, pathlib, sys
base = os.fsencode(os.path.realpath(sys.argv[1]))
line = b"100 28 259:2 /unrelated " + base + b"/sub\\040dir\\377 rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw\n"
pathlib.Path(sys.argv[2]).write_bytes(line)
' "$td/w/102b" "$td/fake_mountinfo_bytes"
  assert_fails_with "Refusing --force cleanup across mount point" \
    _reject_mounts_in_cleanup_paths_impl fixture "$td/fake_mountinfo_bytes" "$td/w/102b"
  # Missing or malformed mountinfo MUST fail closed (never silently fall back to empty mount set!)
  assert_fails_with "Cannot read mount table" \
    _reject_mounts_in_cleanup_paths_impl fixture "$td/nonexistent_mountinfo" "$td/w/102b"
  printf 'corrupt mountinfo line\n' > "$td/bad_mountinfo"
  assert_fails_with "Malformed mountinfo line" \
    _reject_mounts_in_cleanup_paths_impl fixture "$td/bad_mountinfo" "$td/w/102b"
  printf '1 0 8:1 / / rw -\n' > "$td/trunc_mountinfo"
  assert_fails_with "Malformed mountinfo line" \
    _reject_mounts_in_cleanup_paths_impl fixture "$td/trunc_mountinfo" "$td/w/102b"
  # Production entrypoint MUST ignore inherited MOUNTINFO_OVERRIDE env var!
  MOUNTINFO_OVERRIDE="$td/fake_mountinfo" reject_mounts_in_cleanup_paths "$td/w/safe_outside"

  # 1d. Pristine manifest-less Lake stderr separation, strict ASCII banner, and nonzero exit preservation (B1 + M5 + m6)
  cat > "$td/fake_lake_b1" <<'EOF'
#!/usr/bin/env bash
echo "info: Tao102cV2: no previous manifest, creating one from scratch" >&2
echo "Lean (version 4.33.1, x86_64-unknown-linux-gnu, commit 819816b2e0a3bf405af45ae5c7af2491d8f5bee6, Release)"
EOF
  chmod +x "$td/fake_lake_b1"
  cat > "$td/fake_lake_fail7" <<'EOF'
#!/usr/bin/env bash
echo "Lean (version 4.33.1, x86_64-unknown-linux-gnu, commit 819816b2e0a3bf405af45ae5c7af2491d8f5bee6, Release)"
exit 7
EOF
  chmod +x "$td/fake_lake_fail7"
  local b1_out
  b1_out="$(run_clean_env "$td/fake_lake_b1" 2>"$td/b1.err" && printf 'x')"
  b1_out="${b1_out%x}"
  verify_lean_version_exact "$b1_out"
  if b1_out="$(run_clean_env "$td/fake_lake_fail7" 2>"$td/b1.err" && printf 'x')"; then
    echo "SELF-TEST FAIL: nonzero exit status 7 from Lean version probe was masked (M5)!" >&2; return 1
  fi
  assert_fails_with "does not match single-line" verify_lean_version_exact $'info: Tao102cV2: no previous manifest\nLean (version 4.33.1, Linux)'
  assert_fails_with "does not match single-line" verify_lean_version_exact $'\nLean (version 4.33.1,  )'
  assert_fails_with "does not match single-line" verify_lean_version_exact "Lean (version 4.33.1,   )"
  assert_fails_with "does not match single-line" verify_lean_version_exact $'Lean (version 4.33.1, Linux)\n\n'
  local u2028_lean
  u2028_lean="$("$PYTHON_BIN" -I -c 'print("Lean (version 4.33.1, Linux\u2028x)")')"
  assert_fails_with "does not match single-line" verify_lean_version_exact "$u2028_lean"
  # R17-m5: raw byte-exact Lean stdout file validator rejects embedded NUL bytes that Bash $(...) would strip!
  "$PYTHON_BIN" -I -c 'import pathlib, sys; pathlib.Path(sys.argv[1]).write_bytes(b"Lean (version 4.33.1, Linux)\x00\n")' "$td/lean_nul.out"
  assert_fails_with "NUL or CR byte" verify_lean_version_exact_file "$td/lean_nul.out"
  "$PYTHON_BIN" -I -c 'import pathlib, sys; pathlib.Path(sys.argv[1]).write_bytes(b"Lean (version 4.33.1, Linux)\n")' "$td/lean_ok.out"
  verify_lean_version_exact_file "$td/lean_ok.out"

  # 1e. End-to-end CLI validation subprocess checks (MINOR 9 + MINOR 10 + m8: no compiler needed for colon check!)
  assert_fails_with "Invalid --target" bash "$SCRIPT_SELF" --allow-non-linux --target bogus
  assert_fails_with "Invalid --mode" bash "$SCRIPT_SELF" --allow-non-linux --mode bogus
  assert_fails_with "Invalid --slabs" bash "$SCRIPT_SELF" --allow-non-linux --slabs 9
  assert_fails_with "Invalid --threads" bash "$SCRIPT_SELF" --allow-non-linux --threads 999
  assert_fails_with "Invalid --compiler" bash "$SCRIPT_SELF" --allow-non-linux --compiler bogus
  assert_fails_with "Invalid --seed" bash "$SCRIPT_SELF" --allow-non-linux --seed "$("$PYTHON_BIN" -I -c 'print("9"*4301)')"
  assert_fails_with "cannot contain ':'" bash "$SCRIPT_SELF" --allow-non-linux --mode full --workdir "/tmp/a:b" --target 102b
  assert_fails_with "cannot contain backslash" bash "$SCRIPT_SELF" --allow-non-linux --mode full --workdir '/tmp/a\b' --target 102b
  # B1 integration regression: offline preflight reaches SHA-256 comparison cleanly (NOT 'sha256_file: command not found'!)
  mkdir -p "$td/b1_off_w" "$td/b1_fakebin"
  ln -sf "$td/fake_gcc14" "$td/b1_fakebin/g++-14"
  printf 'not-a-valid-zip\n' > "$td/b1_bad.zip"
  local b1_w_real b1_z_real
  b1_w_real="$("$PYTHON_BIN" -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$td/b1_off_w")"
  b1_z_real="$("$PYTHON_BIN" -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$td/b1_bad.zip")"
  PATH="$td/b1_fakebin:$PATH" assert_fails_with "SHA-256 mismatch BEFORE cleanup" \
    bash "$SCRIPT_SELF" --allow-non-linux --target 102b --compiler gcc --mode static \
      --workdir "$b1_w_real" --local-zip-102b "$b1_z_real"

  # 2. Lean axiom validator tests: exact sequence, duplicate rejection, empty [], concat line (B3)
  printf '#print axioms Foo.a\n#print axioms Foo.b\n' > "$td/ca.lean"
  validate_axioms_output $'\'Foo.a\' depends on axioms: [propext, Classical.choice]\n\'Foo.b\' does not depend on any axioms' "$td/ca.lean" >/dev/null
  # Duplicate Foo.a replacing Foo.b MUST FAIL
  if validate_axioms_output $'\'Foo.a\' depends on axioms: [propext]\n\'Foo.a\' depends on axioms: [propext]' "$td/ca.lean" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: duplicate declaration accepted!" >&2; return 1
  fi
  # Empty bracket [] MUST FAIL
  if validate_axioms_output $'\'Foo.a\' depends on axioms: []\n\'Foo.b\' does not depend on any axioms' "$td/ca.lean" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: empty axiom bracket accepted!" >&2; return 1
  fi
  # Concatenated line hiding Custom.ax MUST FAIL
  if validate_axioms_output $'\'Foo.a\' depends on axioms: [Custom.ax] \'Foo.b\' depends on axioms: [propext]' "$td/ca.lean" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: concatenated axiom line accepted!" >&2; return 1
  fi
  # Malformed empty comma separator [propext,,Classical.choice] MUST FAIL (m2)
  if validate_axioms_output $'\'Foo.a\' depends on axioms: [propext,,Classical.choice]\n\'Foo.b\' does not depend on any axioms' "$td/ca.lean" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: malformed axiom separator accepted!" >&2; return 1
  fi

  # 3. Authentic release-specific 4-line SLAB + TAIL_TAU + PROVENANCE parity tests (B1, B2, B4, B5, M2)
  local h64="fcd591af3ef98d6b84899b1568b34fe73dbd15f70d0715845074204ede2591aa"
  local s64="f72d0efd41057226d14ef0150e0adef1334d4376f6da957476a9556987860774"
  local b_arch="5e93a9af23f8f3517f072d84d1600aac9b4c959506f1e5d38111d14e4c33a69a"
  local b_live="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  local snd_102b="SOUNDNESS AUDIT PASS (TM guards M1/M2/M3/M5 + 1500 finite + 1500 TAIL_TAU = 3000 pts, sym=6 ov=6 slem=0 verified!)"
  local snd_102c="SOUNDNESS AUDIT PASS (TM guards E1/M1/M2/M5/REF + 1000 finite + 1000 TAIL_TAU = 2000 randomized 6D points across C_{Ih} x V_I verified inside [lb, ub]!)"

  cat > "$td/arch_slab.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 4 threads): wall=471.665s (est_full=471.66s) | nodes=26944087 (57125/s) maxD=19 | neg=12411243 ov=0 sym=919647 skip=0 dom=302787 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_arch
EOF
  cat > "$td/live_slab.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=120.100s (est_full=120.10s) | nodes=26944089 (224347/s) maxD=19 | neg=12411244 ov=0 sym=919647 skip=0 dom=302787 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  validate_spot_log "102b" "$td/live_slab.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null

  cat > "$td/arch_tail.log" <<EOF
$snd_102b
COVERED_TAU_HEX=[0x0p+0, 0x1.745d1745d1746p-3] (strictly covers r in [0x1.6p+2, inf], dec=[5.500000000, inf])
TAIL_TAU [0.000000, 0.181818] (640/640 roots, shard 0/1, 4 threads): wall=730.709s (est_full=730.71s) | nodes=50908721 (69670/s) maxD=21 | neg=24618200 ov=0 sym=629194 skip=0 dom=434413 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_arch
EOF
  cat > "$td/live_tail.log" <<EOF
$snd_102b
COVERED_TAU_HEX=[0x0p+0, 0x1.745d1745d1746p-3] (strictly covers r in [0x1.6p+2, inf], dec=[5.500000000, inf])
TAIL_TAU [0.000000, 0.181818] (640/640 roots, shard 0/1, 8 threads): wall=200.000s (est_full=200.00s) | nodes=50908721 (254543/s) maxD=21 | neg=24618200 ov=0 sym=629194 skip=0 dom=434413 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  validate_spot_log "102b" "$td/live_tail.log" "TAIL" "5.50" "inf" "$td/arch_tail.log" "$b_live" "8" >/dev/null
  # Mismatched requested thread count MUST FAIL (m3)
  if validate_spot_log "102b" "$td/live_slab.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "4" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: mismatched live thread count accepted (m3)!" >&2; return 1
  fi
  # Impossible tail ov/skip (B2 + m2: preserve neg>0 and tree identity!), outer-slab ov=1,
  # impossible low maxD=0 & high zero-split maxD=56 (M1), 2^64 counter (M2), and non-ASCII digit MUST FAIL
  sed 's/neg=24618200 ov=0/neg=24618199 ov=1/' "$td/live_tail.log" > "$td/bad_tail_ov.log"
  if validate_spot_log "102b" "$td/bad_tail_ov.log" "TAIL" "5.50" "inf" "$td/arch_tail.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: impossible tail ov=1 (neg>0, tree ok) accepted (m2)!" >&2; return 1
  fi
  sed 's/skip=0/skip=1/' "$td/live_tail.log" > "$td/bad_tail_skip.log"
  if validate_spot_log "102b" "$td/bad_tail_skip.log" "TAIL" "5.50" "inf" "$td/arch_tail.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: impossible tail skip=1 accepted (m2)!" >&2; return 1
  fi
  sed 's/neg=12411244 ov=0/neg=12411243 ov=1/' "$td/live_slab.log" > "$td/bad_outer_ov.log"
  if validate_spot_log "102b" "$td/bad_outer_ov.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: impossible outer-slab ov=1 accepted!" >&2; return 1
  fi
  sed 's/maxD=19/maxD=0/' "$td/live_slab.log" > "$td/bad_low_maxd.log"
  if validate_spot_log "102b" "$td/bad_low_maxd.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: impossible low maxD=0 accepted (M1)!" >&2; return 1
  fi
  # M1: zero-split tree (nodes=neg=20480) claiming maxD=56 MUST FAIL
  cat > "$td/bad_zerosplit_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20480 (20480/s) maxD=56 | neg=20480 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  if validate_spot_log "102b" "$td/bad_zerosplit_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: zero-split maxD=56 accepted on 102b (M1)!" >&2; return 1
  fi
  # M2: impossible C++ long long counter nodes=2^64 (reconciled tree identity) MUST FAIL
  cat > "$td/bad_u64_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=18446744073709551616 (1000/s) maxD=56 | neg=9223372036854786048 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  if validate_spot_log "102b" "$td/bad_u64_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: out-of-range C++ long long counter 2^64 accepted (M2)!" >&2; return 1
  fi
  "$PYTHON_BIN" -I -c 'import pathlib; p=pathlib.Path("'"$td"'/live_slab.log"); pathlib.Path("'"$td"'/bad_unicode.log").write_text(p.read_text().replace("tree_ok=1", "tree_ok=\u0661"))'
  if validate_spot_log "102b" "$td/bad_unicode.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: non-ASCII Arabic-Indic digit accepted (m2)!" >&2; return 1
  fi

  if validate_spot_log "102b" "$td/live_slab.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_arch" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: mismatched live bin_sha256 accepted!" >&2; return 1
  fi
  if validate_spot_log "102b" "$td/live_slab.log" "SLAB" "3.50" "4.30" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: mismatched upper bound accepted!" >&2; return 1
  fi
  sed 's/nodes=26944089/nodes=0/' "$td/live_slab.log" > "$td/zero_nodes.log"
  if validate_spot_log "102b" "$td/zero_nodes.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: zero-node log accepted!" >&2; return 1
  fi
  { echo "EXTRA JUNK LINE"; cat "$td/live_slab.log"; } > "$td/five_lines.log"
  if validate_spot_log "102b" "$td/five_lines.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: 5-line spot log accepted!" >&2; return 1
  fi
  sed 's/0.181818/0.100000/' "$td/live_tail.log" > "$td/bad_tail.log"
  if validate_spot_log "102b" "$td/bad_tail.log" "TAIL" "5.50" "inf" "$td/arch_tail.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: mismatched TAIL_TAU endpoint accepted!" >&2; return 1
  fi
  sed 's/neg=12411244/neg=12411245/' "$td/live_slab.log" > "$td/bad_tree.log"
  if validate_spot_log "102b" "$td/bad_tree.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: inconsistent tree counter with tree_ok=1 accepted!" >&2; return 1
  fi
  sed 's/wall=/uncert=17 tree_ok=0 -> CAPPED | wall=/' "$td/live_slab.log" > "$td/injected_capped.log"
  if validate_spot_log "102b" "$td/injected_capped.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: contradictory injected CAPPED text accepted (B4)!" >&2; return 1
  fi
  sed '1s/.*/SOUNDNESS AUDIT PASS_DISABLED (0 pts)/' "$td/live_slab.log" > "$td/bad_snd.log"
  if validate_spot_log "102b" "$td/bad_snd.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: forged SOUNDNESS AUDIT PASS_DISABLED line accepted (B4)!" >&2; return 1
  fi
  sed 's/0x1.745d1745d1746p-3/0x1.745d1745d1745p-3/g' "$td/arch_tail.log" > "$td/inward_arch.log"
  sed 's/0x1.745d1745d1746p-3/0x1.745d1745d1745p-3/g' "$td/live_tail.log" > "$td/inward_live.log"
  if validate_spot_log "102b" "$td/inward_live.log" "TAIL" "5.50" "inf" "$td/inward_arch.log" "$b_live" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: 1-ULP inward reciprocal tail accepted (M2)!" >&2; return 1
  fi
  cat > "$td/arch_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=789.267s (est_full=789.27s) | nodes=11192051 (vis=11550574, 14180/s) maxD=26 | neg=2839414 ov=2595782 skip=352159 dom=358523 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_arch flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  # Syntactically valid 102c log satisfying the wrong (32*roots) tree identity MUST FAIL at the binary-tree identity check (m6 fix!)
  cat > "$td/cross_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21600 (vis=36864, 21600/s) maxD=6 | neg=12384 ov=0 skip=0 dom=15264 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "binary-tree identity mismatch" validate_spot_log "102c" "$td/cross_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # Impossible 102c counters (maxD=999, skip > splits, malformed wall=..s) MUST FAIL (M4)
  sed 's/maxD=26/maxD=999/' "$td/arch_102c.log" | sed "s/$b_arch/$b_live/" > "$td/bad_maxd.log"
  assert_fails_with "Impossible 102c maxD=999" validate_spot_log "102c" "$td/bad_maxd.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  sed 's/skip=352159/skip=999999999/' "$td/arch_102c.log" | sed "s/$b_arch/$b_live/" > "$td/bad_skip.log"
  assert_fails_with "Impossible 102c skip=" validate_spot_log "102c" "$td/bad_skip.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  sed 's/wall=789.267s/wall=..s/' "$td/arch_102c.log" | sed "s/$b_arch/$b_live/" > "$td/bad_wall.log"
  assert_fails_with "does not match exact 102c" validate_spot_log "102c" "$td/bad_wall.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"

  # MAJOR 5 Counterexample A: 102b impossible initial-grid tree (nodes=320, dom=20160, maxD=5) MUST FAIL at initial-grid invariant
  cat > "$td/bad_320_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=320 (320/s) maxD=5 | neg=320 ov=0 sym=0 skip=0 dom=20160 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "initial-grid invariant violated" validate_spot_log "102b" "$td/bad_320_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # MINOR 4 + m5 grammar negative controls: 7-decimal endpoint, tree_ok=01, fractional rate 0.125/s, 9-dec mismatch, est_full diff > 0.006, blank line MUST FAIL
  sed 's/SLAB \[3.500000,/SLAB [3.5000009,/' "$td/live_slab.log" > "$td/bad_dec7.log"
  assert_fails_with "does not match exact 102b" validate_spot_log "102b" "$td/bad_dec7.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's/tree_ok=1/tree_ok=01/' "$td/live_slab.log" > "$td/bad_tree01.log"
  assert_fails_with "does not match exact 102b" validate_spot_log "102b" "$td/bad_tree01.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's|(224347/s)|(0.125/s)|' "$td/live_slab.log" > "$td/bad_rate_frac.log"
  assert_fails_with "does not match exact 102b" validate_spot_log "102b" "$td/bad_rate_frac.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's/3.500000000/3.500000900/' "$td/live_slab.log" > "$td/bad_dec9.log"
  assert_fails_with "COVERED_R_HEX dec bounds" validate_spot_log "102b" "$td/bad_dec9.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's/est_full=120.10s/est_full=120.12s/' "$td/live_slab.log" > "$td/bad_est.log"
  assert_fails_with "Inconsistent est_full" validate_spot_log "102b" "$td/bad_est.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  { cat "$td/live_slab.log"; echo ""; } > "$td/bad_blank.log"
  assert_fails_with "no blank lines" validate_spot_log "102b" "$td/bad_blank.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"

  # Positive 102c & 102e spot-parity fixtures (MINOR 7 fix!)
  sed "s/$b_arch/$b_live/" "$td/arch_102c.log" > "$td/live_102c.log"
  validate_spot_log "102c" "$td/live_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3" >/dev/null
  local snd_102e="SOUNDNESS AUDIT PASS (TM guards M1/M2/M3/M5 + 1500 finite + 1500 TAIL_TAU = 3000 pts, sym=6 ov=4 slem=1 verified!)"
  cat > "$td/arch_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=100.125s (est_full=100.13s) | nodes=26944089 (269104/s) maxD=19 | neg=12411244 ov=0 sym=919647 skip=0 dom=302787 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_arch
EOF
  sed "s/$b_arch/$b_live/" "$td/arch_102e.log" > "$td/live_102e.log"
  validate_spot_log "102e" "$td/live_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8" >/dev/null
  assert_fails_with "bin_sha256=" validate_spot_log "102e" "$td/live_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_arch" "8"

  # M1 on 102c: valid initial-grid zero-split tree (nodes=21600, dom=15264) claiming maxD=56 MUST FAIL at maxD check
  cat > "$td/bad_zerosplit_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21600 (vis=36864, 21600/s) maxD=56 | neg=21600 ov=0 skip=0 dom=15264 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "Impossible 102c maxD=56" validate_spot_log "102c" "$td/bad_zerosplit_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # MAJOR 5 Counterexample B: 102c impossible initial-grid tree (nodes=30720, dom=6144, maxD=6) MUST FAIL at initial-grid invariant
  cat > "$td/bad_dom6144_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=30720 (vis=36864, 30720/s) maxD=6 | neg=30720 ov=0 skip=0 dom=6144 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "initial-grid invariant violated" validate_spot_log "102c" "$td/bad_dom6144_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"

  # MAJOR 3(R11) counterexamples: all three targets with valid 1-split (n_splits=1) claiming maxD > d0+1 MUST FAIL!
  cat > "$td/bad_m3_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=7 | neg=20481 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Impossible 102b maxD=7" validate_spot_log "102b" "$td/bad_m3_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m3_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=7 | neg=20481 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Impossible 102e maxD=7" validate_spot_log "102e" "$td/bad_m3_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  cat > "$td/bad_m3_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21601 (vis=36866, 21601/s) maxD=8 | neg=21600 ov=0 skip=0 dom=15265 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "Impossible 102c maxD=8" validate_spot_log "102c" "$td/bad_m3_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"

  # M3(R12) + M4(R13) counterexamples: impossible low-leaf / forced-split trees MUST FAIL on 102b, 102e, and 102c!
  cat > "$td/bad_m3_r12_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21600 (vis=80062, 21600/s) maxD=6 | neg=1 ov=0 skip=0 dom=58462 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "non-domain leaf conservation violated" validate_spot_log "102c" "$td/bad_m3_r12_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m4_r13_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=47007 (vis=80064, 47007/s) maxD=7 | neg=25407 ov=0 skip=0 dom=33057 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m4_r13_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m3_r12_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=6 | neg=1024 ov=0 sym=0 skip=0 dom=38914 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "non-domain leaf conservation violated" validate_spot_log "102b" "$td/bad_m3_r12_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m4_r13_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=6 | neg=1024 ov=0 sym=0 skip=0 dom=38914 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "non-domain leaf conservation violated" validate_spot_log "102e" "$td/bad_m4_r13_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"

  # M5(R14) + R15-M5 + R16-M6 counterexamples & reproducible exact-integer witness verification (>= 17,326 immune boxes)!
  "$PYTHON_BIN" -I - <<'PY'
from fractions import Fraction as F
T_OH_HI = 4.14213562373095145e-01
tg4 = [-T_OH_HI if i == 0 else (T_OH_HI if i == 4 else (-T_OH_HI + (2.0 * T_OH_HI) * i / 4)) for i in range(5)]
tg8 = []
for i in range(4):
    m = 0.5 * (tg4[i] + tg4[i + 1])
    tg8.append((F(tg4[i]), F(m)))
    tg8.append((F(m), F(tg4[i + 1])))
T_IN = F(41421356, 100000000)
bin_pts = [(max(lo, -T_IN), (max(lo, -T_IN) + min(hi, T_IN)) / 2, min(hi, T_IN)) for lo, hi in tg8]
immune = 0
for j in range(4):
    bhi = F(j + 1, 4)
    for i in range(2 * (j + 1)):
        alo, ahi = F(i, 8), F(i + 1, 8)
        ab_list = ((ahi, bhi), (alo, bhi))
        for i1 in range(8):
            for i2 in range(8):
                for i3 in range(8):
                    found = False
                    for t1 in bin_pts[i1]:
                        for t2 in bin_pts[i2]:
                            for t3 in bin_pts[i3]:
                                if abs(t1) + abs(t2) + abs(t3) >= 1:
                                    continue
                                den = 1 + t1*t1 + t2*t2 + t3*t3
                                den4 = den ** 4
                                R00 = 1 + t1*t1 - t2*t2 - t3*t3
                                R01 = 2*(t1*t2 - t3); R02 = 2*(t1*t3 + t2)
                                R10 = 2*(t1*t2 + t3); R11 = 1 + t2*t2 - t1*t1 - t3*t3
                                R12 = 2*(t2*t3 - t1); R20 = 2*(t1*t3 - t2)
                                R21 = 2*(t2*t3 + t1); R22 = 1 + t3*t3 - t1*t1 - t2*t2
                                for a, b in ab_list:
                                    V0 = a*R00 + b*R10 + R20
                                    V1 = a*R01 + b*R11 + R21
                                    V2 = a*R02 + b*R12 + R22
                                    if (a**4 + b**4 + 1) * den4 <= (V0**4 + V1**4 + V2**4):
                                        found = True; break
                                if found: break
                            if found: break
                        if found: break
                    if found:
                        immune += 2
assert immune == 17326, f"Expected 17326 exact immune boxes, got {immune}"
PY
  cat > "$td/bad_m5_r14_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20480 (20480/s) maxD=5 | neg=17325 ov=0 sym=3155 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "non-domain leaf conservation violated" validate_spot_log "102b" "$td/bad_m5_r14_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m5_r14_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20480 (20480/s) maxD=5 | neg=14895 ov=0 sym=5585 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "non-domain leaf conservation violated" validate_spot_log "102e" "$td/bad_m5_r14_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  # M6(R14) + R15-M4 + R16-M5 counterexamples: 102c splits=21601 at maxD=7, dom=33056 (>23136) at maxD=7, AND dom=55264 (>50848) at maxD=8 MUST FAIL!
  cat > "$td/bad_m5_r16_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=47008 (vis=80064, 47008/s) maxD=7 | neg=25408 ov=0 skip=0 dom=33056 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m5_r16_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m6_r14_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=64800 (vis=80066, 64800/s) maxD=7 | neg=43199 ov=0 skip=0 dom=15266 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "split-capacity bound violated" validate_spot_log "102c" "$td/bad_m6_r14_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m4_r15_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=111200 (vis=166464, 111200/s) maxD=8 | neg=46400 ov=0 skip=0 dom=55264 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m4_r15_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # R17-M3 counterexamples: 102b/102e depth-5 split into two dom children (nodes=20480, maxD=5, dom=2) MUST FAIL!
  cat > "$td/bad_m3_r17_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20480 (20480/s) maxD=5 | neg=20479 ov=0 sym=0 skip=0 dom=2 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "first-bisection surviving-child invariant violated" validate_spot_log "102b" "$td/bad_m3_r17_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m3_r17_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20480 (20480/s) maxD=5 | neg=20479 ov=0 sym=0 skip=0 dom=2 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "first-bisection surviving-child invariant violated" validate_spot_log "102e" "$td/bad_m3_r17_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  # R17-M4 + R18-M3 counterexamples & tight boundary test:
  # At maxD=8 with s2=0, exact conditional ceiling is s1 <= 12192 (dom <= 27456)!
  cat > "$td/bad_m4_r17_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=41600 (vis=76864, 41600/s) maxD=8 | neg=21600 ov=0 skip=0 dom=35264 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m4_r17_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m3_r18_102c.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=37344 (vis=68352, 37344/s) maxD=8 | neg=21600 ov=0 skip=0 dom=31008 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m3_r18_102c.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/bad_m3_r18_102c_off1.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=33793 (vis=61250, 33793/s) maxD=8 | neg=21600 ov=0 skip=0 dom=27457 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m3_r18_102c_off1.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  cat > "$td/ok_m3_r18_102c_tight.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=33792 (vis=61248, 33792/s) maxD=8 | neg=21600 ov=0 skip=0 dom=27456 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  validate_spot_log "102c" "$td/ok_m3_r18_102c_tight.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3" >/dev/null
  # R18-M2 counterexamples: 102b/102e single first bisection with dom=1 (nodes=20481, maxD=6) MUST FAIL!
  cat > "$td/bad_m2_r18_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20481 (20481/s) maxD=6 | neg=20480 ov=0 sym=0 skip=0 dom=1 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "first-bisection two-survivor invariant violated" validate_spot_log "102b" "$td/bad_m2_r18_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m2_r18_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20481 (20481/s) maxD=6 | neg=20480 ov=0 sym=0 skip=0 dom=1 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "first-bisection two-survivor invariant violated" validate_spot_log "102e" "$td/bad_m2_r18_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  cat > "$td/bad_m2_r18_102b_d6dom2.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=6 | neg=20480 ov=0 sym=0 skip=0 dom=2 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "first-bisection two-survivor invariant violated" validate_spot_log "102b" "$td/bad_m2_r18_102b_d6dom2.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # R19-m1 counterexamples: 102b/102e nodes=20482, dom=2 (splits=2) claiming maxD=7 MUST FAIL (extra_nodes - 1 == 1 < 2)!
  cat > "$td/bad_m1_r19_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=7 | neg=20480 ov=0 sym=0 skip=0 dom=2 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Impossible 102b maxD=7" validate_spot_log "102b" "$td/bad_m1_r19_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m1_r19_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20482 (20482/s) maxD=7 | neg=20480 ov=0 sym=0 skip=0 dom=2 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Impossible 102e maxD=7" validate_spot_log "102e" "$td/bad_m1_r19_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  # R19-m2 counterexamples: 102c s2=0 maxD=14 (>13) AND s2=0 depth-11 s1=19777 (>19776) MUST FAIL!
  cat > "$td/bad_m2_r19_102c_d14.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21608 (vis=36880, 21608/s) maxD=14 | neg=21600 ov=0 skip=0 dom=15272 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "small-Type-2-split depth bound violated" validate_spot_log "102c" "$td/bad_m2_r19_102c_d14.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # R20-m2 counterexamples: 102c s2=1 maxD=56 and maxD=19 (>18) MUST FAIL, while s2=1 maxD=18 passes!
  cat > "$td/bad_m2_r20_102c_s2_1.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=21651 (vis=36964, 21651/s) maxD=56 | neg=21601 ov=0 skip=0 dom=15313 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "small-Type-2-split depth bound violated" validate_spot_log "102c" "$td/bad_m2_r20_102c_s2_1.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # R20-m1 counterexamples: 102b/102e nodes=20483 (E=3), dom=7 (splits=5 > E + floor(E/2) = 4) MUST FAIL!
  cat > "$td/bad_m1_r20_102b.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20483 (20483/s) maxD=7 | neg=20478 ov=0 sym=0 skip=0 dom=7 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "split-capacity conservation violated" validate_spot_log "102b" "$td/bad_m1_r20_102b.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  cat > "$td/bad_m1_r20_102e.log" <<EOF
$snd_102e
COVERED_R_HEX=[0x1.4333333333333p+2, 0x1.6cccccccccccdp+2] (dec=[5.050000000, 5.700000000])
SLAB [5.050000, 5.700000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=20483 (20483/s) maxD=7 | neg=20478 ov=0 sym=0 skip=0 dom=7 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102e.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "split-capacity conservation violated" validate_spot_log "102e" "$td/bad_m1_r20_102e.log" "SLAB" "5.05" "5.70" "$td/arch_102e.log" "$b_live" "8"
  cat > "$td/bad_m2_r19_102c_d11.log" <<EOF
$snd_102c
COVERED_R_HEX=[0x1.04fdf3b645a1cp+1, 0x1.2666666666667p+1] (dec=[2.039000000, 2.300000000])
SLAB [2.039000, 2.300000] (576/576 roots, shard 0/1, 3 threads): wall=1.000s (est_full=1.00s) | nodes=41377 (vis=76418, 41377/s) maxD=11 | neg=21600 ov=0 skip=0 dom=35041 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102c.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live flags=recenter:1,max_depth:56,cegar_cap:8,max_nodes:0
EOF
  assert_fails_with "interior-box conservation violated" validate_spot_log "102c" "$td/bad_m2_r19_102c_d11.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"
  # R16-m3: missing terminal LF MUST FAIL!
  "$PYTHON_BIN" -I -c 'import pathlib; b=pathlib.Path("'"$td"'/live_slab.log").read_bytes(); pathlib.Path("'"$td"'/bad_nolf.log").write_bytes(b.rstrip(b"\n"))'
  assert_fails_with "Missing terminal LF" validate_spot_log "102b" "$td/bad_nolf.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"

  # MINOR 7(R11) + m4/m5(R12) + M6(R13) + M7(R14) + R15-M6 exact binary64 attainability negative controls
  sed 's|(224347/s)|(0/s)|' "$td/live_slab.log" > "$td/bad_rate0.log"
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_rate0.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's|(224347/s)|(224344/s)|' "$td/live_slab.log" > "$td/bad_rate_off.log"
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_rate_off.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # M6(R13) counterexample 1: 2836219900/s exceeds exact max 26944089 / 0.0095 = 2836219894.7 at wall=0.010s
  sed 's#wall=120.100s (est_full=120.10s) | nodes=26944089 (224347/s)#wall=0.010s (est_full=0.01s) | nodes=26944089 (2836219900/s)#' "$td/live_slab.log" > "$td/bad_m6_rate1.log"
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_m6_rate1.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # M6(R13) counterexample 2: wall=0.015s & est_full=0.02s intersect to [0.015, 0.0155), excluding rate from t=0.0146s!
  sed 's#wall=120.100s (est_full=120.10s) | nodes=26944089 (224347/s)#wall=0.015s (est_full=0.02s) | nodes=26944089 (1845485548/s)#' "$td/live_slab.log" > "$td/bad_m6_rate2.log"
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_m6_rate2.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # M7(R14) counterexample: wall=1.000s, est_full=1.00s, nodes=1999000000999 -> max attainable binary64 rate is 2000000000999/s (NOT 2000000001000/s)!
  cat > "$td/bad_m7_r14_rate.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=1.000s (est_full=1.00s) | nodes=1999000000999 (2000000001000/s) maxD=56 | neg=999500010740 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_m7_r14_rate.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  # R15-M6 counterexample: wall=0.000s, nodes=17179869184 -> adjacent binary64 dt skip 8633100092462311/s (8633100092462312 -> ...310)!
  cat > "$td/bad_m6_r15_gap.log" <<EOF
$snd_102b
COVERED_R_HEX=[0x1.cp+1, 0x1.0cccccccccccdp+2] (dec=[3.500000000, 4.200000000])
SLAB [3.500000, 4.200000] (640/640 roots, shard 0/1, 8 threads): wall=0.000s (est_full=0.00s) | nodes=17179869184 (8633100092462311/s) maxD=30 | neg=8589944832 ov=0 sym=0 skip=0 dom=0 uncert=0 tree_ok=1 -> PASS
PROVENANCE: header=cert_102b.h hdr_sha256=$h64 src_sha256=$s64 bin_sha256=$b_live
EOF
  assert_fails_with "Inconsistent 102b rate" validate_spot_log "102b" "$td/bad_m6_r15_gap.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's/SLAB \[3.500000,/SLAB [003.500000,/' "$td/live_slab.log" > "$td/bad_lz.log"
  assert_fails_with "does not match exact 102b" validate_spot_log "102b" "$td/bad_lz.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  "$PYTHON_BIN" -I -c 'import pathlib; p=pathlib.Path("'"$td"'/live_slab.log"); pathlib.Path("'"$td"'/bad_u2028.log").write_text(p.read_text().replace("\n", "\u2028"), encoding="utf-8")'
  assert_fails_with "Non-LF line separator" validate_spot_log "102b" "$td/bad_u2028.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  "$PYTHON_BIN" -I -c 'import pathlib; b=pathlib.Path("'"$td"'/live_slab.log").read_bytes(); pathlib.Path("'"$td"'/bad_crlf.log").write_bytes(b.replace(b"\n", b"\r\n")); pathlib.Path("'"$td"'/bad_cr.log").write_bytes(b.replace(b"\n", b"\r"))'
  assert_fails_with "Non-LF line separator" validate_spot_log "102b" "$td/bad_crlf.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  assert_fails_with "Non-LF line separator" validate_spot_log "102b" "$td/bad_cr.log" "SLAB" "3.50" "4.20" "$td/arch_slab.log" "$b_live" "8"
  sed 's/2.300000\]/2.300001]/' "$td/live_102c.log" > "$td/bad_c_end.log"
  assert_fails_with "COVERED_R_HEX values inconsistent" validate_spot_log "102c" "$td/bad_c_end.log" "SLAB" "2.039" "2.30" "$td/arch_102c.log" "$b_live" "3"

  # 6. Complete balanced Lean 4.33.1 banner matching (M6 + MINOR 5 + MINOR 8 fix!)
  verify_lean_version_exact "Lean (version 4.33.1, arm64-apple-darwin25.0.0, commit abcdef)"
  for bad_lean in \
    "Lean (version 4.33.10, x86_64-unknown-linux-gnu)" \
    "Lean (version 4.33.1-rc1, x86_64-unknown-linux-gnu)" \
    "Lean (version 4.33.2, x86_64-unknown-linux-gnu)" \
    "Lean (version 4.33.1," \
    "Lean (version 4.33.1 broken)" \
    "OtherTool (version 4.33.1, Linux)" \
    "Lean (version 4.32.0) requires version 4.33.1"; do
    if verify_lean_version_exact "$bad_lean" >/dev/null 2>&1; then
      echo "SELF-TEST FAIL: invalid Lean version '$bad_lean' accepted (M6/MINOR 5)!" >&2; return 1
    fi
  done

  # 4. Base-10 leading-zero seed
  local idxs
  idxs="$(select_pool_indices "08" 0 4 2)"
  [[ -n "$idxs" ]] || { echo "SELF-TEST FAIL: seed 08 failed!" >&2; return 1; }

  # 5. Full-replay role-specific binary provenance test (M2)
  local pdir="$td/prov_102b"
  mkdir -p "$pdir"
  local c_sha="cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  local b_sha="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  for fn in collar_FV.log collar_EE_pos.log collar_EE_neg.log; do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s\n' "$h64" "$s64" "$c_sha" > "$pdir/$fn"
  done
  for i in $(seq 0 11); do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s\n' "$h64" "$s64" "$b_sha" > "$pdir/slab_${i}.log"
  done
  verify_full_log_bin_provenance "102b" "$pdir" "$c_sha" "$b_sha" >/dev/null
  # Swapped collar/bulk hashes MUST FAIL
  if verify_full_log_bin_provenance "102b" "$pdir" "$b_sha" "$c_sha" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: swapped collar/bulk provenance accepted!" >&2; return 1
  fi
  # Missing expected log MUST FAIL
  rm -f "$pdir/slab_11.log"
  if verify_full_log_bin_provenance "102b" "$pdir" "$c_sha" "$b_sha" >/dev/null 2>&1; then
    echo "SELF-TEST FAIL: missing slab_11.log provenance accepted!" >&2; return 1
  fi
  # Positive 102c & 102e full-provenance fixtures (MINOR 7 fix!)
  local pdir_c="$td/prov_102c" pdir_e="$td/prov_102e"
  mkdir -p "$pdir_c" "$pdir_e"
  for fn in collar_FV.log collar_EE_pos.log collar_EE_neg.log; do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s flags=f\n' "$h64" "$s64" "$c_sha" > "$pdir_c/$fn"
  done
  for fn in slab0_2039_230.log slab1_230_245.log slab2_245_260.log slab3a_260_290.log \
            slab3b_290_320.log slab4a_320_345.log slab4b_345_370.log slab5a_370_400.log \
            slab5b_400_430.log slab6a_430_465.log slab6b_465_500.log slab7a_500_528.log \
            slab7b_528_556.log slab7c_556_590.log slab7d_590_625.log slab8a_625_6625.log \
            slab8b_6625_700.log slab8c_700_750.log slab8d_750_800.log tail_800.log; do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s flags=f\n' "$h64" "$s64" "$b_sha" > "$pdir_c/$fn"
  done
  verify_full_log_bin_provenance "102c" "$pdir_c" "$c_sha" "$b_sha" >/dev/null
  for fn in collar_SV.log collar_TV.log collar_EE_pos.log collar_EE_neg.log; do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s\n' "$h64" "$s64" "$c_sha" > "$pdir_e/$fn"
  done
  for i in $(seq 0 11); do
    printf 'PROVENANCE: header=h.h hdr_sha256=%s src_sha256=%s bin_sha256=%s\n' "$h64" "$s64" "$b_sha" > "$pdir_e/slab_${i}.log"
  done
  verify_full_log_bin_provenance "102e" "$pdir_e" "$c_sha" "$b_sha" >/dev/null

  echo "=== ALL SELF-TESTS PASSED ==="
  )
}

if [[ "$SELF_TEST" -eq 1 ]]; then
  run_self_test
  exit 0
fi

# Validate physical CWD unconditionally BEFORE constructing default WORKDIR (m4 fix!)
check_cwd_safe
if [[ "$WORKDIR_DEFAULT_PENDING" -eq 1 && -z "$WORKDIR" ]]; then
  WORKDIR="$(pwd -P)/audit_run_$(date -u +%Y%m%dT%H%M%SZ)"
fi

# Platform enforcement (M4 fix!)
if [[ "$OS_NAME" != "Linux" && "$ALLOW_NON_LINUX" -ne 1 ]]; then
  echo "ERROR: Host OS is '$OS_NAME' (not Linux). Use Docker/Linux or pass --allow-non-linux." >&2
  exit 2
fi

case "$TARGET" in
  102b|102c|102e|all) ;;
  *) echo "Invalid --target: $TARGET (expected 102b, 102c, 102e, or all)" >&2; exit 2 ;;
esac
case "$MODE" in
  static|spot|full) ;;
  *) echo "Invalid --mode: $MODE (expected static, spot, or full)" >&2; exit 2 ;;
esac
# Reject colons & backslashes in --workdir under --mode full BEFORE compiler lookup (MINOR 10 + m8 + R15-M7 fix:
# colons break PATH wrapper resolution; backslashes trigger GNU sha256sum leading '\' escaping in pinned upstream full runners!)
if [[ "$MODE" == "full" && "$WORKDIR" == *:* ]]; then
  echo "ERROR: --workdir cannot contain ':' in --mode full (breaks PATH wrapper resolution): '$WORKDIR'" >&2
  exit 2
fi
if [[ "$MODE" == "full" && "$WORKDIR" == *\\* ]]; then
  echo "ERROR: --workdir cannot contain backslash '\\' in --mode full (triggers GNU sha256sum escaping in upstream runners): '$WORKDIR'" >&2
  exit 2
fi
if ! [[ "$SLAB_COUNT" =~ ^[1-4]$ ]]; then
  echo "Invalid --slabs: $SLAB_COUNT (expected integer in 1..4)" >&2; exit 2
fi
if ! [[ "$SEED" =~ ^[0-9]+$ ]] || (( ${#SEED} > 1000 )) || ! "$PYTHON_BIN" -I -c 'import sys; int(sys.argv[1], 10)' "$SEED" >/dev/null 2>&1; then
  echo "Invalid --seed: expected non-negative base-10 integer (<= 1000 digits)" >&2; exit 2
fi
# Strictly cap --threads to 1..3 decimal digits BEFORE Bash arithmetic to prevent 64-bit wraparound (M3 fix!)
if ! [[ "$THREADS" =~ ^[1-9][0-9]{0,2}$ ]] || (( THREADS < 1 || THREADS > 256 )); then
  echo "Invalid --threads: $THREADS (expected 1..3 digit integer in 1..256 matching upstream certifiers)" >&2; exit 2
fi

# Verify real objdump and nm in live mode (M5: PYTHON_BIN already verified above!)
OBJDUMP_BIN="$(command -v objdump || true)"
NM_CMD="$(command -v nm || true)"
if [[ -z "$NM_CMD" ]]; then
  echo "FATAL: 'nm' tool not found on PATH." >&2; exit 2
fi

detect_cxx() {
  local want="$1"
  if [[ "$want" == "gcc" ]]; then
    if command -v g++-14 >/dev/null 2>&1; then verify_cxx_identity g++-14 gcc && { echo "g++-14"; return 0; }; fi
    if [[ "$ALLOW_ANY_CXX" -eq 1 ]]; then
      for c in g++-15 g++-13 g++; do command -v "$c" >/dev/null 2>&1 && verify_cxx_identity "$c" gcc && { echo "$c"; return 0; }; done
    fi
    echo "ERROR: Required GNU GCC 14 (g++-14) not found (pass --allow-any-cxx for fallback)." >&2
    return 1
  else
    if command -v clang++-19 >/dev/null 2>&1; then verify_cxx_identity clang++-19 clang && { echo "clang++-19"; return 0; }; fi
    if [[ "$ALLOW_ANY_CXX" -eq 1 ]]; then
      for c in clang++-18 clang++; do command -v "$c" >/dev/null 2>&1 && verify_cxx_identity "$c" clang && { echo "$c"; return 0; }; done
    fi
    echo "ERROR: Required Clang 19 (clang++-19) not found (pass --allow-any-cxx for fallback)." >&2
    return 1
  fi
}

COMPILERS=()
case "$COMPILER" in
  gcc)   c_gcc="$(detect_cxx gcc)"; COMPILERS+=("$c_gcc") ;;
  clang) c_clang="$(detect_cxx clang)"; COMPILERS+=("$c_clang") ;;
  both)  c_gcc="$(detect_cxx gcc)"; c_clang="$(detect_cxx clang)"; COMPILERS+=("$c_gcc" "$c_clang") ;;
  *) echo "Invalid --compiler: $COMPILER" >&2; exit 2 ;;
esac

TARGETS=()
if [[ "$TARGET" == "all" ]]; then
  TARGETS=(102b 102c 102e)
else
  TARGETS=("$TARGET")
fi

# Reject offline-archive options supplied for unselected targets BEFORE any directory creation or cleanup (M3 fix!)
for _pair in "102b:$LOCAL_ZIP_102B" "102c:$LOCAL_ZIP_102C" "102e:$LOCAL_ZIP_102E"; do
  _t_opt="${_pair%%:*}"
  _z_opt="${_pair#*:}"
  if [[ -n "$_z_opt" && "$TARGET" != "all" && "$TARGET" != "$_t_opt" ]]; then
    echo "ERROR: --local-zip-$_t_opt was supplied but target '$_t_opt' is not selected (--target $TARGET)." >&2
    exit 2
  fi
done

RAW_WORKDIR="$WORKDIR"
reject_symlinks_in_path "$RAW_WORKDIR"
mkdir -p "$RAW_WORKDIR"
# Resolve physical WORKDIR via isolated Python without shell newline stripping and verify filesystem identity (BLOCKER 2 fix!)
WORKDIR="$("$PYTHON_BIN" -I - "$RAW_WORKDIR" <<'PY'
import os, sys
raw = sys.argv[1]
real = os.path.realpath(raw)
if any(ord(c) < 32 or ord(c) == 127 for c in real):
    sys.stderr.write(f"FATAL: Resolved workdir contains ASCII control characters: {real!r}\n")
    sys.exit(2)
if not os.path.samefile(raw, real):
    sys.stderr.write(f"FATAL: Resolved workdir '{real}' does not match filesystem identity of requested '{raw}'!\n")
    sys.exit(2)
sys.stdout.write(real)
PY
)"
if [[ "$MODE" == "full" && "$WORKDIR" == *:* ]]; then
  echo "ERROR: Resolved --workdir cannot contain ':' in --mode full: '$WORKDIR'" >&2
  exit 2
fi
if [[ "$MODE" == "full" && "$WORKDIR" == *\\* ]]; then
  echo "ERROR: Resolved --workdir cannot contain backslash '\\' in --mode full: '$WORKDIR'" >&2
  exit 2
fi
# Verify resolved WORKDIR still shares exact filesystem identity with RAW_WORKDIR after shell capture
"$PYTHON_BIN" -I -c 'import os, sys; assert os.path.samefile(sys.argv[1], sys.argv[2])' "$RAW_WORKDIR" "$WORKDIR" >/dev/null 2>&1 || {
  echo "FATAL: Workdir identity mismatch after canonicalization!" >&2
  exit 2
}
RECEIPT_MD="$WORKDIR/LINUX_AUDIT_RECEIPT.md"
LOCK_DIR="$WORKDIR/.verify_released_v2.lock"
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  echo "FATAL: Another verification run holds lock '$LOCK_DIR' (or stale lock exists; use a fresh --workdir)." >&2
  exit 2
fi
RECEIPT_TMP=""
cleanup_run() {
  [[ -n "$RECEIPT_TMP" ]] && rm -f "$RECEIPT_TMP"
  rmdir "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup_run EXIT

# Build COMPLETE mode-scoped preflight/cleanup set FIRST (BLOCKER 1 + MAJOR 1 fix!)
preflight_paths=("$RECEIPT_MD")
offline_zips=()
for t in "${TARGETS[@]}"; do
  preflight_paths+=("$WORKDIR/$t")
  local_zip_var=""
  case "$t" in
    102b) local_zip_var="$LOCAL_ZIP_102B" ;;
    102c) local_zip_var="$LOCAL_ZIP_102C" ;;
    102e) local_zip_var="$LOCAL_ZIP_102E" ;;
  esac
  if [[ -z "$local_zip_var" ]]; then
    preflight_paths+=("$WORKDIR/${t}_verification.zip")
  else
    reject_symlinks_in_path "$local_zip_var"
    if [[ ! -f "$local_zip_var" ]]; then
      echo "FATAL: Offline archive not found: '$local_zip_var'" >&2
      exit 2
    fi
    offline_zips+=("$local_zip_var")
  fi
  for cxx in "${COMPILERS[@]}"; do
    cxx_tag="$(basename "$cxx" | tr '+' 'p')"
    if [[ "$MODE" == "spot" ]]; then
      preflight_paths+=("$WORKDIR/slabs_${t}_${cxx_tag}")
    elif [[ "$MODE" == "full" ]]; then
      preflight_paths+=("$WORKDIR/bin_${t}_${cxx_tag}")
      preflight_paths+=("$WORKDIR/full_logs_${t}_${cxx_tag}")
      # Only 102c writes a sibling _FULL_LOG_AUDIT.log outside full_logdir
      if [[ "$t" == "102c" ]]; then
        preflight_paths+=("$WORKDIR/full_logs_${t}_${cxx_tag}_FULL_LOG_AUDIT.log")
      fi
    fi
  done
done

# Verify EVERY preflight path for symlinks/existence AND check EVERY offline archive
# against the ENTIRE preflight/cleanup set by lexical realpath + filesystem identity BEFORE any deletion (BLOCKER 1 fix!)
for p in "${preflight_paths[@]}"; do
  reject_symlinks_in_path "$p"
  if [[ "$FORCE" -ne 1 && -e "$p" ]]; then
    echo "FATAL: Refusing to overwrite existing path '$p' (use a fresh --workdir or pass --force)." >&2
    exit 2
  fi
done
if [[ "${#offline_zips[@]}" -gt 0 ]]; then
  check_offline_archives_safe "${offline_zips[@]}" -- "${preflight_paths[@]}"
  # Pre-validate pinned SHA-256 of EVERY supplied offline archive BEFORE any --force cleanup (MAJOR 6 fix!)
  for t in "${TARGETS[@]}"; do
    local_zip_chk="" exp_sha_chk=""
    case "$t" in
      102b) local_zip_chk="$LOCAL_ZIP_102B"; exp_sha_chk="$SHA_102B" ;;
      102c) local_zip_chk="$LOCAL_ZIP_102C"; exp_sha_chk="$SHA_102C" ;;
      102e) local_zip_chk="$LOCAL_ZIP_102E"; exp_sha_chk="$SHA_102E" ;;
    esac
    if [[ -n "$local_zip_chk" ]]; then
      got_pre_sha="$(sha256_file "$local_zip_chk")"
      if [[ "$got_pre_sha" != "$exp_sha_chk" ]]; then
        echo "FATAL: Offline archive '$local_zip_chk' SHA-256 mismatch BEFORE cleanup! Expected $exp_sha_chk, got $got_pre_sha" >&2
        exit 1
      fi
    fi
  done
fi

if [[ "$FORCE" -eq 1 ]]; then
  # Reject mount points & same-filesystem bind mounts at/inside planned cleanup paths BEFORE deleting anything (M5 fix!)
  reject_mounts_in_cleanup_paths "${preflight_paths[@]}"
  for p in "${preflight_paths[@]}"; do
    rm -rf "$p"
  done
fi

RECEIPT_TMP="$(mktemp "$WORKDIR/.LINUX_AUDIT_RECEIPT.XXXXXX")"

check_manifest() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum --strict -c SHA256SUMS.txt
  else
    "$PYTHON_BIN" -I - <<'PY'
import hashlib, os, re, sys
with open("SHA256SUMS.txt", "r", encoding="utf-8") as f:
    lines = f.readlines()
if not lines:
    sys.exit("Empty SHA256SUMS.txt")
for i, raw in enumerate(lines, 1):
    m = re.match(r"^([0-9a-f]{64})  (.+)\n?$", raw)
    if not m:
        sys.exit(f"Malformed SHA256SUMS.txt line {i}: {raw!r}")
    exp, rel = m.group(1), m.group(2)
    if not os.path.isfile(rel):
        sys.exit(f"Missing manifested file: {rel}")
    with open(rel, "rb") as fp:
        got = hashlib.sha256(fp.read()).hexdigest()
    if got != exp:
        sys.exit(f"Digest mismatch for {rel}: expected {exp}, got {got}")
PY
  fi
}

LAST_LEAN_STATUS="NOT RUN"
LAST_TARGET_NOTES=""

run_lean_fresh() {
  local dir="$1" mod="$2" tag="$3"
  if [[ "$SKIP_LEAN" -eq 1 ]]; then
    echo "  [Lean] SKIPPED (--skip-lean; receipt marked PARTIAL PASS)"
    LAST_LEAN_STATUS="SKIPPED (--skip-lean)"
    return 0
  fi
  local local_lean_ver lean_stdout lean_stderr
  lean_stdout="$(mktemp "$WORKDIR/.lean_ver_stdout.XXXXXX")"
  lean_stderr="$(mktemp "$WORKDIR/.lean_ver_stderr.XXXXXX")"
  # Capture raw stdout bytes directly to a file (preserving trailing newlines, NUL bytes, AND nonzero exit status — B1+M5+m6+R17-m5 fix!)
  if ! (cd "$dir/lean" && run_clean_env lake env lean --version >"$lean_stdout" 2>"$lean_stderr"); then
    echo "FATAL: 'lake env lean --version' failed in $dir/lean:" >&2
    cat "$lean_stderr" >&2
    rm -f "$lean_stdout" "$lean_stderr"
    return 1
  fi
  rm -f "$lean_stderr"
  if ! verify_lean_version_exact_file "$lean_stdout"; then
    rm -f "$lean_stdout"
    return 1
  fi
  local_lean_ver="$(cat "$lean_stdout")"
  rm -f "$lean_stdout"
  echo "  [Lean 4] Building & checking $mod with $local_lean_ver and direct 'leanchecker --fresh'..."
  local ax_out
  (
    cd "$dir/lean"
    if [[ "$tag" == "102e" ]]; then
      run_clean_env lake --wfail build
    else
      run_clean_env lake build
    fi
  )
  ax_out="$(cd "$dir/lean" && run_clean_env lake env lean check_axioms.lean 2>&1)"
  validate_axioms_output "$ax_out" "$dir/lean/check_axioms.lean"
  (
    cd "$dir/lean"
    run_clean_env lake env leanchecker --fresh "$mod"
  )
  echo "  [Lean 4] PASS: $mod verified ($local_lean_ver, exact axiom sequence enforced, leanchecker --fresh clean)"
  LAST_LEAN_STATUS="PASS ($local_lean_ver + exact axiom sequence + leanchecker --fresh $mod)"
}

fetch_and_unpack() {
  local tag="$1" url="$2" expected_sha="$3" local_zip="$4"
  local dest="$WORKDIR/$tag"
  local zip_path dl_tmp=""

  if [[ -n "$local_zip" ]]; then
    # Verify and unpack offline archive directly from the SAME open file descriptor (MAJOR 6 fix!)
    zip_path="$local_zip"
  else
    zip_path="$WORKDIR/${tag}_verification.zip"
    dl_tmp="$(mktemp "$WORKDIR/.dl_${tag}_zip.XXXXXX")"
    echo "=== [$tag] Downloading anonymous public GitHub archive ==="
    # Download to exclusive temp file via curl -q inside clean env (MAJOR 5A + m7 fix!)
    if ! run_clean_env curl -q -fsSL "$url" -o "$dl_tmp"; then
      rm -f "$dl_tmp"
      return 1
    fi
  fi

  # Atomic directory creation with ZERO late rm -rf (MAJOR 1 fix!)
  if ! mkdir "$dest"; then
    [[ -n "$dl_tmp" ]] && rm -f "$dl_tmp"
    echo "FATAL: Refusing to overwrite unexpectedly existing destination '$dest'!" >&2
    exit 2
  fi

  # Bind SHA-256 verification and extraction to the EXACT SAME open file descriptor (MAJOR 6 fix!)
  if [[ -n "$dl_tmp" ]]; then
    if ! verify_and_extract_zip_fd "$dl_tmp" "$expected_sha" "$dest"; then
      rm -f "$dl_tmp"
      return 1
    fi
    publish_file_exact "$dl_tmp" "$zip_path" "$FORCE" "downloaded archive"
  else
    verify_and_extract_zip_fd "$zip_path" "$expected_sha" "$dest"
  fi

  (cd "$dest" && check_manifest >/dev/null)
  echo "  [Manifest] PASS: SHA256SUMS.txt strictly verified in $dest"
}

run_spot_slabs_102b() {
  local dir="$1" cxx_tag="$2" blk_sha="$3"
  local logdir="$WORKDIR/slabs_102b_${cxx_tag}"
  if ! mkdir "$logdir"; then
    echo "FATAL: Refusing to overwrite unexpectedly existing logdir '$logdir'!" >&2; return 1
  fi
  local pool=(
    "slab_0|SLAB|1.165|1.35|slab_0.log"
    "slab_9|SLAB|3.50|4.20|slab_9.log"
    "slab_10|SLAB|4.20|5.50|slab_10.log"
    "slab_11|TAIL|5.50|inf|slab_11.log"
  )
  local chosen chosen_names=""
  chosen="$(select_pool_indices "$SEED" 0 "${#pool[@]}" "$SLAB_COUNT")"
  for idx in $chosen; do
    IFS='|' read -r name kind a1 a2 arch_name <<< "${pool[$idx]}"
    chosen_names="${chosen_names:+$chosen_names,}$name"
    local logfile="$logdir/${name}.log"
    if [[ "$kind" == "TAIL" ]]; then
      run_clean_env "$dir/certify_102b_f4_bulk" --tail "$a1" --threads "$THREADS" 2>&1 | tee "$logfile"
    else
      run_clean_env "$dir/certify_102b_f4_bulk" "$a1" "$a2" --threads "$THREADS" 2>&1 | tee "$logfile"
    fi
    validate_spot_log "102b" "$logfile" "$kind" "$a1" "$a2" "$dir/logs/$arch_name" "$blk_sha" "$THREADS"
  done
  LAST_TARGET_NOTES="${LAST_TARGET_NOTES}; spot[$cxx_tag]=[$chosen_names]"
}

run_spot_slabs_102c() {
  local dir="$1" cxx_tag="$2" blk_sha="$3"
  local logdir="$WORKDIR/slabs_102c_${cxx_tag}"
  if ! mkdir "$logdir"; then
    echo "FATAL: Refusing to overwrite unexpectedly existing logdir '$logdir'!" >&2; return 1
  fi
  local pool=(
    "slab0_2039_230|SLAB|2.039|2.30|slab0_2039_230.log"
    "slab2_245_260|SLAB|2.45|2.60|slab2_245_260.log"
    "slab3a_260_290|SLAB|2.60|2.90|slab3a_260_290.log"
    "slab8d_750_800|SLAB|7.50|8.00|slab8d_750_800.log"
  )
  local chosen chosen_names=""
  chosen="$(select_pool_indices "$SEED" 102 "${#pool[@]}" "$SLAB_COUNT")"
  for idx in $chosen; do
    IFS='|' read -r name kind a1 a2 arch_name <<< "${pool[$idx]}"
    chosen_names="${chosen_names:+$chosen_names,}$name"
    local logfile="$logdir/${name}.log"
    run_clean_env "$dir/certify_102c_v2_bulk" "$a1" "$a2" --threads "$THREADS" 2>&1 | tee "$logfile"
    validate_spot_log "102c" "$logfile" "$kind" "$a1" "$a2" "$dir/logs/$arch_name" "$blk_sha" "$THREADS"
  done
  LAST_TARGET_NOTES="${LAST_TARGET_NOTES}; spot[$cxx_tag]=[$chosen_names]"
}

run_spot_slabs_102e() {
  local dir="$1" cxx_tag="$2" blk_sha="$3"
  local logdir="$WORKDIR/slabs_102e_${cxx_tag}"
  if ! mkdir "$logdir"; then
    echo "FATAL: Refusing to overwrite unexpectedly existing logdir '$logdir'!" >&2; return 1
  fi
  local pool=(
    "slab_0|SLAB|2.015|2.25|slab_0.log"
    "slab_9|SLAB|5.05|5.70|slab_9.log"
    "slab_10|SLAB|5.70|6.50|slab_10.log"
    "slab_11|TAIL|6.50|inf|slab_11.log"
  )
  local chosen chosen_names=""
  chosen="$(select_pool_indices "$SEED" 1025 "${#pool[@]}" "$SLAB_COUNT")"
  for idx in $chosen; do
    IFS='|' read -r name kind a1 a2 arch_name <<< "${pool[$idx]}"
    chosen_names="${chosen_names:+$chosen_names,}$name"
    local logfile="$logdir/${name}.log"
    if [[ "$kind" == "TAIL" ]]; then
      run_clean_env "$dir/certify_cuboctahedron_bulk" --tail "$a1" --threads "$THREADS" 2>&1 | tee "$logfile"
    else
      run_clean_env "$dir/certify_cuboctahedron_bulk" "$a1" "$a2" --threads "$THREADS" 2>&1 | tee "$logfile"
    fi
    validate_spot_log "102e" "$logfile" "$kind" "$a1" "$a2" "$dir/logs/$arch_name" "$blk_sha" "$THREADS"
  done
  LAST_TARGET_NOTES="${LAST_TARGET_NOTES}; spot[$cxx_tag]=[$chosen_names]"
}

# Mandatory strict-FP wrapper for full replays (MAJOR 1 + MAJOR 2 fix!):
# Executed directly (never inside command substitution) into a dedicated preflighted 0700 dir $WORKDIR/bin_${tag}_${cxx_tag}
# using atomic mkdir (ZERO late rm -rf!) and clean allowlisted env execution.
LAST_WRAPPER_NAME=""
LAST_WRAPPER_DIR=""
make_full_cxx_wrapper() {
  local tag="$1" cxx="$2" cxx_tag="$3"
  local extra=""
  if [[ "$ARCH" == "x86_64" || "$ARCH" == "amd64" ]]; then
    extra="-mno-fma"
  fi
  local wdir="$WORKDIR/bin_${tag}_${cxx_tag}"
  if [[ -L "$wdir" ]] || ! mkdir -m 0700 "$wdir"; then
    echo "FATAL: Refusing to overwrite or use existing/symlinked wrapper dir '$wdir'!" >&2; return 1
  fi
  local w_name="cxx_strictfp_${cxx_tag}"
  local w="$wdir/$w_name"
  cat > "$w" <<EOF
#!/usr/bin/env bash
unset CCC_OVERRIDE_OPTIONS CLANG_CONFIG_FILE_USER_DIR CLANG_CONFIG_FILE_SYSTEM_DIR COLLECT_GCC_OPTIONS || true
if [[ \$# -eq 1 && ( "\$1" == "--version" || "\$1" == "-v" || "\$1" == "-dumpversion" ) ]]; then
  exec "$cxx" "\$@"
fi
exec "$cxx" "\$@" -frounding-math -ffp-contract=off $extra
EOF
  chmod 0700 "$w"
  if [[ ! -f "$w" || ! -x "$w" || -L "$w" ]]; then
    echo "FATAL: Strict-FP wrapper '$w' was not created cleanly!" >&2; return 1
  fi
  local resolved
  resolved="$(PATH="$wdir:$PATH" command -v "$w_name")"
  if [[ "$resolved" != "$w" ]]; then
    echo "FATAL: Wrapper '$w_name' resolved to '$resolved' instead of '$w'!" >&2; return 1
  fi
  LAST_WRAPPER_NAME="$w_name"
  LAST_WRAPPER_DIR="$wdir"
}

verify_release() {
  local tag="$1"
  local dir="$WORKDIR/$tag"
  local mod col_bin blk_bin opt_flag extra_no_fma=""
  LAST_TARGET_NOTES=""
  if [[ "$ARCH" == "x86_64" || "$ARCH" == "amd64" ]]; then
    extra_no_fma="-mno-fma"
  fi
  case "$tag" in
    102b) mod="Tao102bV2";       col_bin="certify_102b_f4_collar";       blk_bin="certify_102b_f4_bulk";       opt_flag="-O3" ;;
    102c) mod="Tao102cV2";       col_bin="certify_102c_v2_collar";       blk_bin="certify_102c_v2_bulk";       opt_flag="-O2" ;;
    102e) mod="CuboctahedronV1"; col_bin="certify_cuboctahedron_collar"; blk_bin="certify_cuboctahedron_bulk"; opt_flag="-O3" ;;
  esac

  run_lean_fresh "$dir" "$mod" "$tag"

  for cxx in "${COMPILERS[@]}"; do
    local cxx_tag col_sha blk_sha flags
    cxx_tag="$(basename "$cxx" | tr '+' 'p')"
    flags="$opt_flag -std=c++17 -Wall -Wextra -frounding-math -ffp-contract=off $extra_no_fma -pthread"
    echo "=== [$tag] Full Verification Suite with CXX=$cxx ($ARCH) ==="
    (
      cd "$dir"
      run_clean_env make clean
      run_clean_env make build audit-fma CXX="$cxx" CXXFLAGS="$flags" PYTHON="$PYTHON_BIN" SYM_PY="$PYTHON_BIN" OBJDUMP="$OBJDUMP_BIN" NM="$NM_CMD"
      audit_nm_no_fma "./$col_bin"
      audit_nm_no_fma "./$blk_bin"
      run_clean_env make verify-all CXX="$cxx" CXXFLAGS="$flags" PYTHON="$PYTHON_BIN" SYM_PY="$PYTHON_BIN" OBJDUMP="$OBJDUMP_BIN" NM="$NM_CMD"
    )
    col_sha="$(sha256_file "$dir/$col_bin")"
    blk_sha="$(sha256_file "$dir/$blk_bin")"
    LAST_TARGET_NOTES="${LAST_TARGET_NOTES} | $cxx_tag(flags=[$flags],col_sha256=$col_sha,blk_sha256=$blk_sha)"

    if [[ "$MODE" == "spot" ]]; then
      case "$tag" in
        102b) run_spot_slabs_102b "$dir" "$cxx_tag" "$blk_sha" ;;
        102c) run_spot_slabs_102c "$dir" "$cxx_tag" "$blk_sha" ;;
        102e) run_spot_slabs_102e "$dir" "$cxx_tag" "$blk_sha" ;;
      esac
    elif [[ "$MODE" == "full" ]]; then
      local full_logdir="$WORKDIR/full_logs_${tag}_${cxx_tag}"
      # Atomic exclusive creation of full_logdir BEFORE invoking 102b/102e (102c itself enforces atomic mkdir -- "$LOGDIR" — MAJOR 6 fix!)
      if [[ "$tag" == "102b" || "$tag" == "102e" ]]; then
        if ! mkdir "$full_logdir"; then
          echo "FATAL: Refusing to overwrite unexpectedly existing full_logdir '$full_logdir'!" >&2; return 1
        fi
      else
        if [[ -e "$full_logdir" || -e "${full_logdir}_FULL_LOG_AUDIT.log" ]]; then
          echo "FATAL: Refusing to overwrite unexpectedly existing 102c full-replay path '$full_logdir'!" >&2; return 1
        fi
      fi
      rm -f "$dir/$col_bin" "$dir/$blk_bin"
      make_full_cxx_wrapper "$tag" "$cxx" "$cxx_tag"
      local full_cxx="$LAST_WRAPPER_NAME"
      local full_wdir="$LAST_WRAPPER_DIR"
      echo "=== [$tag] FULL FRESH REPLAY with strict-FP wrapper $full_cxx via PATH ($THREADS threads) ==="
      case "$tag" in
        102b) run_clean_env PATH="$full_wdir:$PATH" PYTHON="$PYTHON_BIN" OBJDUMP="$OBJDUMP_BIN" THREADS="$THREADS" CXX="$full_cxx" bash "$dir/run_full_cert_102b_v2.sh" "$full_logdir" ;;
        102c) run_clean_env PATH="$full_wdir:$PATH" PYTHON="$PYTHON_BIN" OBJDUMP="$OBJDUMP_BIN" THREADS="$THREADS" CXX="$full_cxx" CXXFLAGS="$flags" LOGDIR="$full_logdir" bash "$dir/run_full_cert_102c_v2.sh" ;;
        102e) run_clean_env PATH="$full_wdir:$PATH" PYTHON="$PYTHON_BIN" OBJDUMP="$OBJDUMP_BIN" NM="$NM_CMD" THREADS="$THREADS" CXX="$full_cxx" bash "$dir/run_full_cert_cuboctahedron.sh" "$full_logdir" ;;
      esac
      (
        cd "$dir"
        audit_nm_no_fma "./$col_bin"
        audit_nm_no_fma "./$blk_bin"
        run_clean_env "$PYTHON_BIN" -I -S -B audit_fma.py "./$col_bin"
        run_clean_env "$PYTHON_BIN" -I -S -B audit_fma.py "./$blk_bin"
      )
      col_sha="$(sha256_file "$dir/$col_bin")"
      blk_sha="$(sha256_file "$dir/$blk_bin")"
      verify_full_log_bin_provenance "$tag" "$full_logdir" "$col_sha" "$blk_sha"
      LAST_TARGET_NOTES="${LAST_TARGET_NOTES}; full_replayed_bins(col_sha256=$col_sha,blk_sha256=$blk_sha)"
    fi
  done
}

RECEIPT_TITLE="Independent Linux Cross-Verification Audit Receipt"
if [[ "$OS_NAME" != "Linux" ]]; then
  RECEIPT_TITLE="Non-Linux Cross-Verification Audit Receipt ($OS_NAME/$ARCH)"
fi

{
  echo "# $RECEIPT_TITLE"
  echo ""
  echo "- **UTC Timestamp:** $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- **Platform:** $(uname -a)"
  echo "- **Compilers Audited:**"
  for cxx in "${COMPILERS[@]}"; do
    echo "  - \`$cxx\`: $(run_clean_env "$cxx" --version 2>&1 | head -n 1)"
  done
  echo "- **Mode:** \`$MODE\` (targets: \`$TARGET\`, slabs/target: \`$SLAB_COUNT\`, seed: \`$SEED\`, threads: \`$THREADS\`, allow_any_cxx: \`$ALLOW_ANY_CXX\`, allow_non_linux: \`$ALLOW_NON_LINUX\`)"
  if [[ "$SKIP_LEAN" -eq 1 ]]; then
    echo "- **Overall Status:** **PARTIAL PASS — Lean verification SKIPPED (\`--skip-lean\`; NOT valid for full verification)**"
  else
    echo "- **Overall Status:** **PASS (Full requested suite including Lean 4.33.1 \`leanchecker --fresh\`)**"
  fi
  echo ""
} > "$RECEIPT_TMP"

VERDICT_LABEL="PASS"
if [[ "$SKIP_LEAN" -eq 1 ]]; then
  VERDICT_LABEL="PARTIAL PASS (Lean SKIPPED)"
fi

for t in "${TARGETS[@]}"; do
  case "$t" in
    102b)
      fetch_and_unpack "102b" "$URL_102B" "$SHA_102B" "$LOCAL_ZIP_102B"
      verify_release "102b"
      echo "- **Tao 102b v2.0.0** (\`<= 0.972854901\`, DOI \`10.5281/zenodo.25448100\`, SHA-256 \`$SHA_102B\`): **$VERDICT_LABEL** (manifest, \`make verify-all\`, zero-FMA disassembly + fail-closed \`nm\`, Lean: $LAST_LEAN_STATUS, mode=\`$MODE\`$LAST_TARGET_NOTES)" >> "$RECEIPT_TMP"
      ;;
    102c)
      fetch_and_unpack "102c" "$URL_102C" "$SHA_102C" "$LOCAL_ZIP_102C"
      verify_release "102c"
      echo "- **Tao 102c v2.0.0** (\`<= 0.936902555\`, DOI \`10.5281/zenodo.25448104\`, SHA-256 \`$SHA_102C\`): **$VERDICT_LABEL** (manifest, \`make verify-all\`, zero-FMA disassembly + fail-closed \`nm\`, Lean: $LAST_LEAN_STATUS, mode=\`$MODE\`$LAST_TARGET_NOTES)" >> "$RECEIPT_TMP"
      ;;
    102e)
      fetch_and_unpack "102e" "$URL_102E" "$SHA_102E" "$LOCAL_ZIP_102E"
      verify_release "102e"
      echo "- **Tao 102e v1.0.0** (\`<= 0.960157007\`, DOI \`10.5281/zenodo.25485097\`, SHA-256 \`$SHA_102E\`): **$VERDICT_LABEL** (manifest, \`make verify-all\`, zero-FMA disassembly + fail-closed \`nm\`, Lean: $LAST_LEAN_STATUS, mode=\`$MODE\`$LAST_TARGET_NOTES)" >> "$RECEIPT_TMP"
      ;;
  esac
done

publish_receipt "$RECEIPT_TMP" "$RECEIPT_MD" "$FORCE"
RECEIPT_TMP=""

echo ""
echo "============================================================================="
echo "ALL REQUESTED CROSS-VERIFICATION CHECKS COMPLETED ($VERDICT_LABEL)!"
echo "Audit receipt written to: $RECEIPT_MD"
echo "============================================================================="

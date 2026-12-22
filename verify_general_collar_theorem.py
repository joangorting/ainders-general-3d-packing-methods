#!/usr/bin/env python3
"""
Self-Contained Pure-Stdlib Computational Verification of the
General Fiber-Extremality Facet-Collar Coverage Theorem
for Arbitrary Convex 3-Polytopes K subset R^3 (zero external dependencies).

Scope & Conditioning Envelope:
  Given a well-conditioned irredundant H-representation K = {y : n_i . y <= b_i}
  (with origin strictly in int(K), b_i > 0; non-unit rows are normalized on BOTH sides
  n_i / ||n_i|| and b_i / ||n_i|| via exact common-scale reduction and 60-digit Decimal,
  assuming normalized vertex/facet separations comfortably above the 1e-7 incidence
  tolerance, e.g. >= 1e-5, and moderate aspect ratios — binary64 chart evaluation is
  validated through aspect ratio 1,448; extreme rotated aspect ratios such as 10^5 can
  lose > 5 digits of binary64 precision as expected from kappa * eps_mach)
  together with a caller-supplied finite orthogonal symmetry subgroup G <= O(3) (exact
  symmetry of K under G is a caller precondition; geometric permutation matching checks
  invariance of the normalized facets/vertices/edges within 1e-7) and expected chart orbit
  counts, this script:
    1. Normalizes all rows (n_i, b_i) -> (n_i/||n_i||, b_i/||n_i||) and performs all
       internal geometric computations in unit-scaled coordinates (scale = max_i b_i)
       with complete finite-value (math.isfinite) guards on inputs, physical bounds,
       and outputs.
    2. Extracts vertices, combinatorial cyclic facet incidences, and edge directions
       directly from incident facet-normal cross products (n_0 x n_1, oriented along
       v_j - v_i) so short edges suffer zero vertex-subtraction cancellation (M5 fix),
       verifying full orthogonality ||B^T B - I||_F < 1e-12 on all frames.
    3. Enforces verified bijective symmetry permutations of facets, vertices, and edges,
       triangulates N_K(v) around its Stab_G(v)-invariant interior ray c_v in int(N_K(v)),
       and quotients the 2*d_v subcones by exact combinatorial flag permutations (f_i, f_j).
    4. Computes reference contact radii using 60-digit Decimal cross products on
       near-parallel edge pairs (||e_a x R e_b|| < 1e-2) with 1e-14 binary64 tie-breaking
       (tested down to theta = 1e-12; sub-1e-14 twists lie within binary64 support roundoff).
    5. Verifies exact rational seam inequalities against the ACTUAL published binary64
       header enclosures (EPS_CERT_LO, EPS_CERT_HI) and hexadecimal collar/bulk endpoints
       of 102b v2.0.0, 102c v2.0.0, and 102e v1.0.0 (M8 fix), plus coverage, boundary +
       interior zero-overlap leakage, outer-radius + competing-direction pruning, and
       empirical seam consistency across 6 canonical polytopes + 8 adversarial regressions.
"""
import decimal
import fractions
import itertools
import math
import random
import sys
import time

if not __debug__:
    raise SystemExit("Run without -O / -OO so all assertions remain active.")

F = fractions.Fraction
# Fully explicit, self-contained 60-digit Decimal context (MINOR 5 fix: independent of DefaultContext traps/limits!)
DEC_CTX = decimal.Context(
    prec=60,
    rounding=decimal.ROUND_HALF_EVEN,
    Emin=-999999,
    Emax=999999,
    capitals=1,
    clamp=0,
    traps=[],
)


def req(cond, msg):
    if not cond:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {msg}")


def _is_finite_real(val):
    """Check numeric finiteness without premature float conversion (safe on >float_max Fraction/Decimal/int)."""
    if isinstance(val, bool):
        return False
    if isinstance(val, (int, F)):
        return True
    if isinstance(val, decimal.Decimal):
        return val.is_finite()
    if isinstance(val, float):
        return math.isfinite(val)
    return False


def req_finite(val, label):
    if not _is_finite_real(val):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Nonfinite value in {label}: {_safe_short_repr(val)}")


def req_vec_finite(v, label):
    if not (len(v) == 3 and all(isinstance(c, (int, float)) and not isinstance(c, bool) and math.isfinite(c) for c in v)):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Nonfinite vector in {label}: {_safe_short_repr(v)}")


def req_vec_exact_finite(v, label):
    if not (len(v) == 3 and all(_is_finite_real(c) for c in v)):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Nonfinite exact vector in {label}: {_safe_short_repr(v)}")


def req_mat_finite(M, label):
    if not (len(M) == 3 and all(len(r) == 3 and all(math.isfinite(c) for c in r) for r in M)):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Nonfinite matrix in {label}")


# =============================================================================
# 1. Pure-Stdlib 3D Linear Algebra & SO(3) Utilities
# =============================================================================
I3 = ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def vadd(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def vsub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def vscale(s, a):
    return (s * a[0], s * a[1], s * a[2])


def vnorm_safe(a):
    """Exact exponent-scaled Euclidean norm in R^3 without intermediate overflow/underflow."""
    req_vec_finite(a, "vnorm_safe")
    exps = [math.frexp(float(x))[1] for x in a if x != 0.0]
    if not exps:
        return 0.0
    e_max = max(exps)
    x, y, z = (math.ldexp(float(c), -e_max) for c in a)
    nm = math.sqrt(x * x + y * y + z * z)
    try:
        return math.ldexp(nm, e_max)
    except OverflowError:
        return float("inf")


def vnorm(a):
    return math.sqrt(dot(a, a))


def vunit(a):
    """Exact exponent-scaled unit normalization (safe on subnormals 2^-1074 and 1e308)."""
    req_vec_finite(a, "vunit")
    exps = [math.frexp(float(x))[1] for x in a if x != 0.0]
    if not exps:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Cannot normalize zero vector {_safe_short_repr(a)}")
    e_max = max(exps)
    x, y, z = (math.ldexp(float(c), -e_max) for c in a)
    n = math.sqrt(x * x + y * y + z * z)
    if not (math.isfinite(n) and n > 0.0):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Cannot normalize vector {_safe_short_repr(a)}")
    return (x / n, y / n, z / n)


def _solve3_exact_q(n0, n1, n2, b0, b1, b2):
    """Exact rational 3x3 Cramer solver for n_i . v = b_i (returns None if singular)."""
    def det3(r0, r1, r2):
        return (
            r0[0] * (r1[1] * r2[2] - r1[2] * r2[1])
            - r0[1] * (r1[0] * r2[2] - r1[2] * r2[0])
            + r0[2] * (r1[0] * r2[1] - r1[1] * r2[0])
        )
    d = det3(n0, n1, n2)
    if d == 0:
        return None
    dx = det3((b0, n0[1], n0[2]), (b1, n1[1], n1[2]), (b2, n2[1], n2[2]))
    dy = det3((n0[0], b0, n0[2]), (n1[0], b1, n1[2]), (n2[0], b2, n2[2]))
    dz = det3((n0[0], n0[1], b0), (n1[0], n1[1], b1), (n2[0], n2[1], b2))
    return (dx / d, dy / d, dz / d)


def _safe_short_repr(x):
    """Safe short representation avoiding Python 3.12 int_max_str_digits on giant Fractions/ints/tuples."""
    if isinstance(x, F):
        nb, db = x.numerator.bit_length(), x.denominator.bit_length()
        if nb > 256 or db > 256:
            return f"Fraction(<{nb}b>/<{db}b>)"
        return str(x)
    if isinstance(x, int) and not isinstance(x, bool):
        if x.bit_length() > 256:
            return f"int(<{x.bit_length()}b>)"
        return str(x)
    if isinstance(x, (tuple, list)):
        inner = ", ".join(_safe_short_repr(e) for e in x[:8])
        if len(x) > 8:
            inner += f", ... ({len(x)} items)"
        return f"({inner})" if isinstance(x, tuple) else f"[{inner}]"
    return repr(x)


# Exact rational binary64 representability boundaries (M3 fix: eliminate Decimal-to-binary64 double rounding!)
BINARY64_MIN_NORMAL_Q = F(sys.float_info.min)
BINARY64_MIN_NORMAL_SQ_Q = BINARY64_MIN_NORMAL_Q * BINARY64_MIN_NORMAL_Q
BINARY64_MAX_FINITE_Q = F(sys.float_info.max)
BINARY64_MAX_FINITE_SQ_Q = BINARY64_MAX_FINITE_Q * BINARY64_MAX_FINITE_Q


def _frac_to_float(q, label="value"):
    """Exact single-rounded Fraction -> finite binary64 conversion (no Decimal double rounding)."""
    try:
        val = float(q)
    except OverflowError as exc:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label} overflows binary64 ({_safe_short_repr(q)})") from exc
    req_finite(val, label)
    return val


def _clamp_to_exact_disk(ua, ub, rho2_bound_q):
    """Nudge (ua, ub) inward by binary64 ULPs until exact F(ua)^2 + F(ub)^2 <= rho2_bound_q (M1 fix)."""
    if rho2_bound_q <= 0:
        return 0.0, 0.0
    ua_q, ub_q = F(ua), F(ub)
    while ua_q * ua_q + ub_q * ub_q > rho2_bound_q:
        if abs(ua) >= abs(ub) and ua != 0.0:
            ua = math.nextafter(ua, 0.0)
            ua_q = F(ua)
        elif ub != 0.0:
            ub = math.nextafter(ub, 0.0)
            ub_q = F(ub)
        else:
            break
    return ua, ub


def _clamp_to_exact_simplex(l1, l2):
    """Nudge (l1, l2) inward by binary64 ULPs until exact F(1) - F(l1) - F(l2) >= 0 (M1 fix)."""
    l1 = max(0.0, min(1.0, l1))
    l2 = max(0.0, min(1.0, l2))
    while F(l1) + F(l2) > F(1):
        if l2 >= l1 and l2 != 0.0:
            l2 = math.nextafter(l2, 0.0)
        elif l1 != 0.0:
            l1 = math.nextafter(l1, 0.0)
        else:
            break
    return l1, l2


def _frac_to_dec(q, prec=60):
    """Exact round-to-nearest-even prec-digit Decimal conversion of any Fraction q (context-independent)."""
    if q == 0:
        return decimal.Decimal(0)
    sign_bit = 1 if q < 0 else 0
    p = abs(q.numerator)
    r = q.denominator
    # Estimate d_exp = floor(log10(p / r)) from bit lengths, then adjust by exact integer comparison
    # so 10^(prec-1) <= (p / r) * 10^(prec - 1 - d_exp) < 10^prec. Zero truncation / double-rounding!
    d_exp = math.floor((p.bit_length() - r.bit_length()) * 0.3010299956639812)
    if d_exp > decimal.MAX_EMAX:
        return decimal.Decimal("-Infinity") if sign_bit else decimal.Decimal("Infinity")
    if d_exp < decimal.MIN_EMIN - (prec + 5):
        return decimal.Decimal(0)

    def scaled_pair(exp10):
        k = (prec - 1) - exp10
        if k >= 0:
            return p * (10 ** k), r
        return p, r * (10 ** (-k))

    num, den = scaled_pair(d_exp)
    lim_lo = 10 ** (prec - 1)
    lim_hi = 10 ** prec
    while num < lim_lo * den:
        d_exp -= 1
        num, den = scaled_pair(d_exp)
    while num >= lim_hi * den:
        d_exp += 1
        num, den = scaled_pair(d_exp)
    quot, rem = divmod(num, den)
    twice_rem = rem << 1
    if twice_rem > den or (twice_rem == den and (quot & 1)):
        quot += 1
        if quot == lim_hi:
            quot //= 10
            d_exp += 1
    digits = _int_to_dec_digits(quot)
    return decimal.Decimal((sign_bit, digits, d_exp - (prec - 1)))


def _frac_to_dec60(q):
    """Exact round-to-nearest-even 60-digit Decimal conversion of any Fraction q (context-independent)."""
    return _frac_to_dec(q, 60)


def _sqrt_frac_to_float(q2, label="value"):
    """Exact single-rounded IEEE-754 binary64 sqrt(q2) for positive rational q2 (MAJOR 4 fix: zero Decimal double-rounding!)."""
    req(isinstance(q2, F) and q2 > 0, f"{label}: sqrt input must be positive Fraction")
    req(
        BINARY64_MIN_NORMAL_SQ_Q <= q2 <= BINARY64_MAX_FINITE_SQ_Q,
        f"{label}: squared value {_safe_short_repr(q2)} is outside binary64 normal finite range",
    )
    # Scale q2 by 2^(-2*e) into [1/4, 4) for fast binary64 initial estimate
    e = (q2.numerator.bit_length() - q2.denominator.bit_length()) // 2
    q2_scaled = (q2 / (1 << (2 * e))) if e >= 0 else (q2 * (1 << (-2 * e)))
    x = math.ldexp(math.sqrt(float(q2_scaled)), e)
    if not math.isfinite(x):
        x = sys.float_info.max
    elif x < sys.float_info.min:
        x = sys.float_info.min
    # Bracket sqrt(q2) between adjacent binary64 values lo <= sqrt(q2) <= hi
    fx = F(x)
    fx2 = fx * fx
    if fx2 == q2:
        return x
    if fx2 < q2:
        lo = x
        while True:
            hi = math.nextafter(lo, math.inf)
            if not math.isfinite(hi):
                return lo
            fhi = F(hi)
            fhi2 = fhi * fhi
            if fhi2 == q2:
                return hi
            if fhi2 > q2:
                break
            lo = hi
    else:
        hi = x
        while True:
            lo = math.nextafter(hi, 0.0)
            flo = F(lo)
            flo2 = flo * flo
            if flo2 == q2:
                return lo
            if flo2 < q2:
                break
            hi = lo
    # Exact rational midpoint comparison: q2 vs ((lo + hi) / 2)^2
    mid_q = (F(lo) + F(hi)) / 2
    mid2_q = mid_q * mid_q
    if q2 < mid2_q:
        return lo
    if q2 > mid2_q:
        return hi
    # Exact tie: round-to-nearest-even (binary64 significand LSB even)
    m_lo, _ = math.frexp(lo)
    return lo if (int(round(m_lo * (1 << 53))) & 1) == 0 else hi


def _int_to_dec_digits(val):
    """Convert non-negative Python int to Decimal digit tuple without hitting CPython 4,300-digit str(int) limit (R16-M3 fix)."""
    if val == 0:
        return (0,)
    chunks = []
    while val:
        val, rem = divmod(val, 1000000000)
        chunks.append(rem)
    digits = [int(ch) for ch in str(chunks[-1])]
    for c in reversed(chunks[:-1]):
        digits.extend(int(ch) for ch in f"{c:09d}")
    return tuple(digits)


def _frac_to_dec_iv(q, prec):
    """Exact rigorous [lo, hi] prec-digit Decimal enclosure of any Fraction q (directed floor/ceil — R15-M2 + R16-M3 fix)."""
    if q == 0:
        z = decimal.Decimal(0)
        return z, z
    sign_bit = 1 if q < 0 else 0
    p = abs(q.numerator)
    r = q.denominator
    d_exp = math.floor((p.bit_length() - r.bit_length()) * 0.3010299956639812)

    def scaled_pair(exp10):
        k = (prec - 1) - exp10
        if k >= 0:
            return p * (10 ** k), r
        return p, r * (10 ** (-k))

    num, den = scaled_pair(d_exp)
    lim_lo = 10 ** (prec - 1)
    lim_hi = 10 ** prec
    while num < lim_lo * den:
        d_exp -= 1
        num, den = scaled_pair(d_exp)
    while num >= lim_hi * den:
        d_exp += 1
        num, den = scaled_pair(d_exp)
    quot, rem = divmod(num, den)
    exp_out = d_exp - (prec - 1)

    def make_dec(sb, val, eo):
        if val == lim_hi:
            val //= 10
            eo += 1
        return decimal.Decimal((sb, _int_to_dec_digits(val), eo))

    if rem == 0:
        d = make_dec(sign_bit, quot, exp_out)
        return d, d
    if sign_bit == 0:
        return make_dec(0, quot, exp_out), make_dec(0, quot + 1, exp_out)
    return make_dec(1, quot + 1, exp_out), make_dec(1, quot, exp_out)


class _DecIvOps:
    """Rigorous directed-rounding Decimal interval arithmetic at arbitrary precision prec (R15-M2 + R16-M1/M2/M3 fix)."""

    def __init__(self, prec):
        self.prec = prec
        self.dn = decimal.Context(
            prec=prec, rounding=decimal.ROUND_FLOOR, Emin=-999999, Emax=999999,
            traps=[decimal.InvalidOperation, decimal.DivisionByZero, decimal.Overflow],
        )
        self.up = decimal.Context(
            prec=prec, rounding=decimal.ROUND_CEILING, Emin=-999999, Emax=999999,
            traps=[decimal.InvalidOperation, decimal.DivisionByZero, decimal.Overflow],
        )

    def frac(self, q):
        return _frac_to_dec_iv(q, self.prec)

    def add(self, a, b):
        return (self.dn.add(a[0], b[0]), self.up.add(a[1], b[1]))

    def sub(self, a, b):
        return (self.dn.subtract(a[0], b[1]), self.up.subtract(a[1], b[0]))

    def mul(self, a, b):
        p_dn = (
            self.dn.multiply(a[0], b[0]), self.dn.multiply(a[0], b[1]),
            self.dn.multiply(a[1], b[0]), self.dn.multiply(a[1], b[1]),
        )
        p_up = (
            self.up.multiply(a[0], b[0]), self.up.multiply(a[0], b[1]),
            self.up.multiply(a[1], b[0]), self.up.multiply(a[1], b[1]),
        )
        return (min(p_dn), max(p_up))

    def sqr(self, a):
        if a[0] <= 0 <= a[1]:
            lo = decimal.Decimal(0)
            hi = max(self.up.multiply(a[0], a[0]), self.up.multiply(a[1], a[1]))
            return (lo, hi)
        if a[0] > 0:
            return (self.dn.multiply(a[0], a[0]), self.up.multiply(a[1], a[1]))
        return (self.dn.multiply(a[1], a[1]), self.up.multiply(a[0], a[0]))

    def div_pos(self, a, b):
        req(b[0] > 0, "Decimal interval division by non-positive denominator")
        p_dn = (
            self.dn.divide(a[0], b[0]), self.dn.divide(a[0], b[1]),
            self.dn.divide(a[1], b[0]), self.dn.divide(a[1], b[1]),
        )
        p_up = (
            self.up.divide(a[0], b[0]), self.up.divide(a[0], b[1]),
            self.up.divide(a[1], b[0]), self.up.divide(a[1], b[1]),
        )
        return (min(p_dn), max(p_up))

    def sqrt_nonneg(self, a):
        """Certified outward-rounded sqrt (libmpdec ignores Context.rounding on sqrt, so verify s^2 directly — R16-M1 fix!)."""
        z = decimal.Decimal(0)
        lo_in = a[0] if a[0] > z else z
        hi_in = a[1] if a[1] > z else z
        s_lo = self.dn.sqrt(lo_in)
        while s_lo > z and self.up.multiply(s_lo, s_lo) > lo_in:
            s_lo = self.dn.next_minus(s_lo)
        s_hi = self.up.sqrt(hi_in)
        while self.dn.multiply(s_hi, s_hi) < hi_in:
            s_hi = self.up.next_plus(s_hi)
        return (s_lo, s_hi)

    def max_zero(self, a):
        z = decimal.Decimal(0)
        return (a[0] if a[0] > z else z, a[1] if a[1] > z else z)

    def cos_sin_point(self, x_q):
        """Rigorous context-independent interval enclosure of (cos(x_q), sin(x_q)) for exact rational |x_q| <= 4 (R16-M2 fix!)."""
        x_iv = self.frac(x_q)
        x2_iv = self.sqr(x_iv)
        # Context-independent copy_abs / copy_negate NEVER consult ambient decimal.getcontext()!
        abs_x_hi = max(x_iv[0].copy_abs(), x_iv[1].copy_abs())
        one = (decimal.Decimal(1), decimal.Decimal(1))
        eps_stop = decimal.Decimal((0, (1,), -(self.prec - 12)))
        # Cosine: sum_{k=0}^{N-1} (-1)^k x^{2k}/(2k)! with Lagrange remainder <= |x|^{2N}/(2N)!
        c_sum = one
        term = one
        pow_hi = decimal.Decimal(1)
        fact = 1
        k = 1
        while True:
            fact *= (2 * k - 1) * (2 * k)
            pow_hi = self.up.multiply(pow_hi, self.up.multiply(abs_x_hi, abs_x_hi))
            fact_dec = decimal.Decimal((0, _int_to_dec_digits(fact), 0))
            rem_hi = self.up.divide(pow_hi, fact_dec)
            if rem_hi <= eps_stop:
                c_sum = (self.dn.subtract(c_sum[0], rem_hi), self.up.add(c_sum[1], rem_hi))
                break
            step_dec = decimal.Decimal((2 * k - 1) * (2 * k))
            t_pos = self.div_pos(self.mul(term, x2_iv), (step_dec, step_dec))
            term = (t_pos[1].copy_negate(), t_pos[0].copy_negate())
            c_sum = self.add(c_sum, term)
            k += 1
        # Sine: sum_{k=0}^{N-1} (-1)^k x^{2k+1}/(2k+1)! with Lagrange remainder <= |x|^{2N+1}/(2N+1)!
        s_sum = x_iv
        term = x_iv
        pow_hi = abs_x_hi
        fact = 1
        k = 1
        while True:
            fact *= (2 * k) * (2 * k + 1)
            pow_hi = self.up.multiply(pow_hi, self.up.multiply(abs_x_hi, abs_x_hi))
            fact_dec = decimal.Decimal((0, _int_to_dec_digits(fact), 0))
            rem_hi = self.up.divide(pow_hi, fact_dec)
            if rem_hi <= eps_stop:
                s_sum = (self.dn.subtract(s_sum[0], rem_hi), self.up.add(s_sum[1], rem_hi))
                break
            step_dec = decimal.Decimal((2 * k) * (2 * k + 1))
            t_pos = self.div_pos(self.mul(term, x2_iv), (step_dec, step_dec))
            term = (t_pos[1].copy_negate(), t_pos[0].copy_negate())
            s_sum = self.add(s_sum, term)
            k += 1
        return c_sum, s_sum


DEC_HI_CTX = decimal.Context(prec=260, Emin=-999999, Emax=999999, traps=[decimal.InvalidOperation, decimal.DivisionByZero, decimal.Overflow])


def normalize_halfspace_exact(n, b, label="halfspace"):
    """
    Exact rational + 60-digit Decimal H-representation normalization (B1/B2/B3/B4 fix):
    validates raw coefficients by numeric type WITHOUT converting exact Fraction/Decimal
    inputs to binary64 before exact common-scale reduction, so ordinary physical-scale
    polytopes with huge exact row multipliers (e.g. Fraction(11*10**307), Decimal('1e309'),
    or 5000-digit Fractions) normalize cleanly with full 60-digit precision and lazy diagnostics.
    """
    if not (isinstance(n, (tuple, list)) and len(n) == 3):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: facet normal must be a 3-vector")
    n_q = tuple(to_exact_fraction(c, f"{label}: facet normal") for c in n)
    b_q = to_exact_fraction(b, f"{label}: facet offset")
    if b_q <= 0:
        raise AssertionError(
            f"GENERAL COLLAR VERIFY FAIL: {label}: origin must lie strictly in int(K), got offset {_safe_short_repr(b)}"
        )
    max_nq = max(abs(c) for c in n_q)
    if max_nq == 0:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: zero facet normal")
    # Exact algebraic row normalization by max_k |n_q[k]| > 0 cancels huge common multipliers exactly!
    n_scaled_q = tuple(c / max_nq for c in n_q)
    b_scaled_q = b_q / max_nq
    n2_scaled_q = (
        n_scaled_q[0] * n_scaled_q[0]
        + n_scaled_q[1] * n_scaled_q[1]
        + n_scaled_q[2] * n_scaled_q[2]
    )
    d2_q = (b_scaled_q * b_scaled_q) / n2_scaled_q

    with decimal.localcontext(DEC_CTX):
        nm_d = tuple(_frac_to_dec60(c) for c in n_scaled_q)
        norm_d = (nm_d[0] * nm_d[0] + nm_d[1] * nm_d[1] + nm_d[2] * nm_d[2]).sqrt()
        if not (norm_d.is_finite() and norm_d > 0):
            raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: invalid mantissa norm")
        n_unit_dec = tuple(c / norm_d for c in nm_d)
        n_unit = tuple(float(c) for c in n_unit_dec)
        # Derive normalized physical distance directly from exact squared distance d2_q = b_q^2 / ||n_q||^2
        d2_dec = _frac_to_dec60(d2_q)
        if not (d2_dec.is_finite() and d2_dec > 0):
            raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: invalid/overflowing physical squared offset")
        b_over_norm_dec = d2_dec.sqrt()
    if not (b_over_norm_dec.is_finite() and b_over_norm_dec > 0):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: invalid normalized offset")
    return n_scaled_q, b_scaled_q, d2_q, n_unit, n_unit_dec, b_over_norm_dec


def to_exact_fraction(x, label="parameter"):
    """Exact conversion of Fraction, int, finite Decimal, or finite float without float rounding (B3 fix)."""
    if isinstance(x, F):
        return x
    if isinstance(x, int) and not isinstance(x, bool):
        return F(x)
    if isinstance(x, decimal.Decimal):
        if not x.is_finite():
            raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: non-finite Decimal {x}")
        return F(x)
    if isinstance(x, float):
        if not math.isfinite(x):
            raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: non-finite float {x}")
        return F(x)
    raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {label}: unsupported numeric type {type(x).__name__}")


def mv(M, v):
    return (
        M[0][0] * v[0] + M[0][1] * v[1] + M[0][2] * v[2],
        M[1][0] * v[0] + M[1][1] * v[1] + M[1][2] * v[2],
        M[2][0] * v[0] + M[2][1] * v[1] + M[2][2] * v[2],
    )


def mtv(M, v):
    return (
        M[0][0] * v[0] + M[1][0] * v[1] + M[2][0] * v[2],
        M[0][1] * v[0] + M[1][1] * v[1] + M[2][1] * v[2],
        M[0][2] * v[0] + M[1][2] * v[1] + M[2][2] * v[2],
    )


def mm(A, B):
    return tuple(
        tuple(A[i][0] * B[0][j] + A[i][1] * B[1][j] + A[i][2] * B[2][j] for j in range(3))
        for i in range(3)
    )


def mT(A):
    return tuple(tuple(A[j][i] for j in range(3)) for i in range(3))


def mdet(A):
    return (
        A[0][0] * (A[1][1] * A[2][2] - A[1][2] * A[2][1])
        - A[0][1] * (A[1][0] * A[2][2] - A[1][2] * A[2][0])
        + A[0][2] * (A[1][0] * A[2][1] - A[1][1] * A[2][0])
    )


def m_inv3(A):
    d = mdet(A)
    req(math.isfinite(d) and abs(d) > 1e-14, "Singular 3x3 matrix")
    c00 = (A[1][1] * A[2][2] - A[1][2] * A[2][1]) / d
    c01 = (A[0][2] * A[2][1] - A[0][1] * A[2][2]) / d
    c02 = (A[0][1] * A[1][2] - A[0][2] * A[1][1]) / d
    c10 = (A[1][2] * A[2][0] - A[1][0] * A[2][2]) / d
    c11 = (A[0][0] * A[2][2] - A[0][2] * A[2][0]) / d
    c12 = (A[0][2] * A[1][0] - A[0][0] * A[1][2]) / d
    c20 = (A[1][0] * A[2][1] - A[1][1] * A[2][0]) / d
    c21 = (A[0][1] * A[2][0] - A[0][0] * A[2][1]) / d
    c22 = (A[0][0] * A[1][1] - A[0][1] * A[1][0]) / d
    return ((c00, c01, c02), (c10, c11, c12), (c20, c21, c22))


def cols_to_mat(c0, c1, c2):
    return ((c0[0], c1[0], c2[0]), (c0[1], c1[1], c2[1]), (c0[2], c1[2], c2[2]))


def vclose(a, b, tol=1e-8):
    return max(abs(a[i] - b[i]) for i in range(3)) < tol


def mnorm_diff(A, B):
    return math.sqrt(sum((A[i][j] - B[i][j]) ** 2 for i in range(3) for j in range(3)))


def req_so3(M, label):
    req_mat_finite(M, label)
    req(abs(mdet(M) - 1.0) < 1e-12 and mnorm_diff(mm(mT(M), M), I3) < 1e-12,
        f"{label}: failed SO(3) orthogonality/determinant check")


def rot_x(ang):
    req_finite(ang, "rot_x angle")
    c, s = math.cos(ang), math.sin(ang)
    return ((1.0, 0.0, 0.0), (0.0, c, -s), (0.0, s, c))


def rot_y(ang):
    req_finite(ang, "rot_y angle")
    c, s = math.cos(ang), math.sin(ang)
    return ((c, 0.0, s), (0.0, 1.0, 0.0), (-s, 0.0, c))


def rot_z(ang):
    req_finite(ang, "rot_z angle")
    c, s = math.cos(ang), math.sin(ang)
    return ((c, -s, 0.0), (s, c, 0.0), (0.0, 0.0, 1.0))


def rot_axis(ax, ang):
    req_finite(ang, "rot_axis angle")
    u = vunit(ax)
    c, s = math.cos(ang), math.sin(ang)
    K = ((0.0, -u[2], u[1]), (u[2], 0.0, -u[0]), (-u[1], u[0], 0.0))
    K2 = mm(K, K)
    return tuple(
        tuple((1.0 if i == j else 0.0) + s * K[i][j] + (1.0 - c) * K2[i][j] for j in range(3))
        for i in range(3)
    )


def min_rot_from_e1(v):
    """Minimal SO(3) rotation sending e1 -> v (valid whenever v[0] > -1 + 1e-9)."""
    req_vec_finite(v, "min_rot_from_e1")
    v1, v2, v3 = v
    d = 1.0 + v1
    if not (math.isfinite(d) and d > 1e-10):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: Near-antipodal vector in min_rot_from_e1: {_safe_short_repr(v)}")
    return (
        (v1, -v2, -v3),
        (v2, 1.0 - v2 * v2 / d, -v2 * v3 / d),
        (v3, -v2 * v3 / d, 1.0 - v3 * v3 / d),
    )


def orthonormal_frame_from_first(e1):
    """Deterministic SO(3) frame [e1, e2, e3] with arbitrary first unit vector e1."""
    ref = (1.0, 0.0, 0.0) if abs(e1[0]) < 0.9 else (0.0, 1.0, 0.0)
    e2 = vunit(vsub(ref, vscale(dot(ref, e1), e1)))
    e3 = cross(e1, e2)
    M = cols_to_mat(e1, e2, e3)
    req_so3(M, "orthonormal_frame_from_first")
    return M


def random_unit(rng):
    while True:
        x, y, z = rng.gauss(0.0, 1.0), rng.gauss(0.0, 1.0), rng.gauss(0.0, 1.0)
        n = math.sqrt(x * x + y * y + z * z)
        if n > 1e-9:
            return (x / n, y / n, z / n)


def random_SO3(rng):
    while True:
        w, x, y, z = rng.gauss(0.0, 1.0), rng.gauss(0.0, 1.0), rng.gauss(0.0, 1.0), rng.gauss(0.0, 1.0)
        n = math.sqrt(w * w + x * x + y * y + z * z)
        if n > 1e-9:
            w /= n; x /= n; y /= n; z /= n
            return (
                (1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w)),
                (2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w)),
                (2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y)),
            )


def generate_group(gens, expected_order):
    def key_m(M):
        return tuple(int(round(M[i][j] * 1e6)) for i in range(3) for j in range(3))

    seen = {key_m(I3): I3}
    q = [I3]
    while q:
        cur = q.pop()
        for g in gens:
            nxt = mm(cur, g)
            k = key_m(nxt)
            if k not in seen:
                seen[k] = nxt
                q.append(nxt)
    grp = list(seen.values())
    req(len(grp) == expected_order, f"Group order {len(grp)} != {expected_order}")
    return grp


# High-precision 60-digit Decimal helpers for near-parallel edge-edge cross products
def _to_dec(v):
    return tuple(DEC_CTX.create_decimal(float(x)) for x in v)


def _dec_dot(a, b):
    return DEC_CTX.add(
        DEC_CTX.add(DEC_CTX.multiply(a[0], b[0]), DEC_CTX.multiply(a[1], b[1])),
        DEC_CTX.multiply(a[2], b[2]),
    )


def _dec_cross(a, b):
    return (
        DEC_CTX.subtract(DEC_CTX.multiply(a[1], b[2]), DEC_CTX.multiply(a[2], b[1])),
        DEC_CTX.subtract(DEC_CTX.multiply(a[2], b[0]), DEC_CTX.multiply(a[0], b[2])),
        DEC_CTX.subtract(DEC_CTX.multiply(a[0], b[1]), DEC_CTX.multiply(a[1], b[0])),
    )


def _dec_mv(M, v):
    return tuple(_dec_dot(M[i], v) for i in range(3))


def _dec_mtv(M, v):
    return tuple(
        DEC_CTX.add(
            DEC_CTX.add(DEC_CTX.multiply(M[0][j], v[0]), DEC_CTX.multiply(M[1][j], v[1])),
            DEC_CTX.multiply(M[2][j], v[2]),
        )
        for j in range(3)
    )


def _dec_unit(v):
    n2 = _dec_dot(v, v)
    if n2 <= decimal.Decimal("1e-90"):
        return None
    n = DEC_CTX.sqrt(n2)
    return tuple(DEC_CTX.divide(c, n) for c in v)


def _solve3_dec(c0, c1, c2, rhs):
    """60-digit Decimal 3x3 Cramer solver for [c0 c1 c2] * al = rhs (MAJOR 1 fix!)."""
    with decimal.localcontext(DEC_CTX):
        def det3(a, b, c):
            return (
                a[0] * (b[1] * c[2] - b[2] * c[1])
                - b[0] * (a[1] * c[2] - a[2] * c[1])
                + c[0] * (a[1] * b[2] - a[2] * b[1])
            )
        d = det3(c0, c1, c2)
        if d.copy_abs() <= decimal.Decimal("1e-50"):
            return None
        return (
            det3(rhs, c1, c2) / d,
            det3(c0, rhs, c2) / d,
            det3(c0, c1, rhs) / d,
        )


def _match_bijection(items_src, items_dst, dist_fn, tol, label):
    n = len(items_src)
    req(n == len(items_dst), f"{label}: size mismatch")
    perm = []
    used = set()
    for i, a in enumerate(items_src):
        best_j = None
        best_d = 1e300
        second_d = 1e300
        for j, b in enumerate(items_dst):
            d = dist_fn(a, b)
            if d < best_d:
                second_d = best_d
                best_d = d
                best_j = j
            elif d < second_d:
                second_d = d
        req(best_j is not None and best_d < tol, f"{label}: no match within {tol} for index {i} (best={best_d})")
        if n > 1:
            req(best_d * 100.0 < second_d or second_d > tol,
                f"{label}: ambiguous match at index {i} (best={best_d}, second={second_d})")
        req(best_j not in used, f"{label}: non-bijective action (collision at {best_j})")
        used.add(best_j)
        perm.append(best_j)
    return perm


# =============================================================================
# 2. General Convex 3-Polytope Representation (Scale-Invariant, No CS Assumed!)
# =============================================================================
class Polytope3D:
    """
    H-representation convex 3-polytope K = {y : n_i . y <= b_i} with 0 in int(K) (b_i > 0).
    Normalizes BOTH n_i and b_i using overflow/underflow-safe norm scaling, verifies
    finite physical bounds, derives edge directions from incident facet normals (n0 x n1)
    to eliminate short-edge cancellation, and enforces bijective symmetry permutations.
    """

    def __init__(self, name, facets, G_full, expected_charts):
        self.name = name
        req(len(facets) >= 4, f"{name}: fewer than 4 facets")

        # Exact rational + 60-digit Decimal H-rep normalization through scale selection (B1 + B2 fix!)
        parsed_facets = [normalize_halfspace_exact(n, b, name) for n, b in facets]
        self.facets_exact_q = [(nq, bq) for nq, bq, _, _, _, _ in parsed_facets]
        d2_list_q = [d2q for _, _, d2q, _, _, _ in parsed_facets]
        self.facets_d2_q = d2_list_q
        self.scale2_q = max(d2_list_q)
        self.r_in2_q = min(d2_list_q)
        self.r_in_norm2_q = self.r_in2_q / self.scale2_q

        self.facets_n_dec = [nd for _, _, _, _, nd, _ in parsed_facets]
        self.facets_b_dec = [bd for _, _, _, _, _, bd in parsed_facets]
        dec_facets = [(nu, bd) for _, _, _, nu, _, bd in parsed_facets]
        # Exact rational normal-range check & exact single-rounded sqrt(d2_q) (M3 + M4 fix: zero Decimal double rounding!)
        req(
            BINARY64_MIN_NORMAL_SQ_Q <= self.scale2_q <= BINARY64_MAX_FINITE_SQ_Q,
            f"{name}: physical scale^2={_safe_short_repr(self.scale2_q)} is subnormal or overflows binary64",
        )
        for fi_chk, d2_q in enumerate(d2_list_q):
            req(
                BINARY64_MIN_NORMAL_SQ_Q <= d2_q <= BINARY64_MAX_FINITE_SQ_Q,
                f"{name}: physical facet[{fi_chk}] offset^2={_safe_short_repr(d2_q)} is subnormal or overflows binary64",
            )
        self.scale_dec = max(bd for _, bd in dec_facets)
        self.scale = _sqrt_frac_to_float(self.scale2_q, f"{name}: physical scale")
        req(
            math.isfinite(self.scale) and self.scale >= sys.float_info.min,
            f"{name}: physical scale {self.scale_dec} is subnormal or overflows binary64 (unsupported physical scale)",
        )
        with decimal.localcontext(DEC_CTX):
            self.facets_norm = [(n, float(bd / self.scale_dec)) for n, bd in dec_facets]
        self.facets = [
            (dec_facets[i][0], _sqrt_frac_to_float(d2_list_q[i], f"{name}: physical facet[{i}] offset"))
            for i in range(len(dec_facets))
        ]
        for _, b_phys in self.facets:
            req(
                math.isfinite(b_phys) and b_phys >= sys.float_info.min,
                f"{name}: physical facet offset {b_phys} is subnormal or non-finite in binary64",
            )
        self.F = len(self.facets)
        self.G = G_full
        self.G_plus = [g for g in G_full if mdet(g) > 0]
        self.expected_charts = expected_charts

        # Approximate diagnostic (1e-7 tolerance) for geometric central symmetry of K (m2 fix!)
        self.is_centrally_symmetric_approx = all(
            any(vclose(vscale(-1.0, n), n2, 1e-7) and abs(b - b2) < 1e-7 for n2, b2 in self.facets_norm)
            for n, b in self.facets_norm
        )
        self.is_centrally_symmetric = self.is_centrally_symmetric_approx
        self.group_has_inversion = any(
            mnorm_diff(g, ((-1, 0, 0), (0, -1, 0), (0, 0, -1))) < 1e-7 for g in self.G
        )

        # Verify G is orthogonal and induces verified bijections on facets
        self.f_perms = []
        for idx_g, g in enumerate(self.G):
            req_mat_finite(g, f"{name}: symmetry g[{idx_g}]")
            req(mnorm_diff(mm(mT(g), g), I3) < 1e-7, f"{name}: non-orthogonal symmetry matrix")
            src = [(mv(g, n), b) for n, b in self.facets_norm]
            perm = _match_bijection(
                src,
                self.facets_norm,
                lambda p, q: max(max(abs(p[0][k] - q[0][k]) for k in range(3)), abs(p[1] - q[1])),
                1e-7,
                f"{name}: facet permutation g[{idx_g}]",
            )
            self.f_perms.append(perm)

        # Extract vertices directly via exact rational 3x3 Cramer solves on ALL facet triples
        # (ZERO floating-point determinant or feasibility pre-filters — R19-M1 fix!).
        # Maintain BOTH deduplicated nominal combinatorial vertices (verts_q) AND the complete set of
        # exactly feasible rational extreme points (exact_support_verts_q) so public h_K and exact
        # contact-radius fallbacks never use an infeasible intersection even on binary64-approximated
        # irrational solids like I_h (MAJOR 3 fix!).
        verts_norm = []
        verts_norm_dec = []
        verts_phys = []
        verts_q = []
        exact_support_verts_set = set()
        exact_support_verts_q = []
        max_v2_exact_q = F(0)
        max_v2_tol_q = F(0)
        all_triples_exact_feasible = True
        with decimal.localcontext(DEC_CTX):
            for i in range(self.F):
                nqi, bqi = self.facets_exact_q[i]
                for j in range(i + 1, self.F):
                    nqj, bqj = self.facets_exact_q[j]
                    for k in range(j + 1, self.F):
                        nqk, bqk = self.facets_exact_q[k]
                        v_q = _solve3_exact_q(nqi, nqj, nqk, bqi, bqj, bqk)
                        if v_q is None:
                            continue
                        exact_feas = all(
                            nq[0] * v_q[0] + nq[1] * v_q[1] + nq[2] * v_q[2] <= bq
                            for nq, bq in self.facets_exact_q
                        )
                        v_phys_d = tuple(_frac_to_dec60(c) for c in v_q)
                        v_d = tuple(c / self.scale_dec for c in v_phys_d)
                        v = tuple(float(c) for c in v_d)
                        if not all(math.isfinite(c) for c in v):
                            continue
                        if exact_feas or all(dot(n, v) <= b + 1e-8 for n, b in self.facets_norm):
                            v2_q = v_q[0] * v_q[0] + v_q[1] * v_q[1] + v_q[2] * v_q[2]
                            if exact_feas:
                                if v_q not in exact_support_verts_set:
                                    exact_support_verts_set.add(v_q)
                                    exact_support_verts_q.append(v_q)
                                if v2_q > max_v2_exact_q:
                                    max_v2_exact_q = v2_q
                            else:
                                all_triples_exact_feasible = False
                            if v2_q > max_v2_tol_q:
                                max_v2_tol_q = v2_q
                            if not any(vclose(v, u, 1e-7) for u in verts_norm):
                                v_phys = tuple(_frac_to_float(c, f"{name}: physical vertex") for c in v_q)
                                verts_norm.append(v)
                                verts_norm_dec.append(v_d)
                                verts_phys.append(v_phys)
                                verts_q.append(v_q)
        self.vertices_norm = verts_norm
        self.vertices_norm_dec = verts_norm_dec
        self.vertices_q = verts_q
        self.exact_support_vertices_q = exact_support_verts_q
        self.exact_rational_geometry = all_triples_exact_feasible and (max_v2_exact_q > 0)
        # For exact rational H-reps, R_out2_q is the exact rational maximum; for tolerance-reconstructed
        # binary64 irrational approximations (e.g. I_h), R_out2_q conservatively upper-bounds all triples.
        self.R_out2_exact_q = max_v2_exact_q if max_v2_exact_q > 0 else None
        self.R_out2_q = max_v2_exact_q if self.exact_rational_geometry else max(max_v2_exact_q, max_v2_tol_q)
        self.vertices = verts_phys
        self.V = len(verts_norm)
        req(self.V >= 4 and len(self.exact_support_vertices_q) >= 4 and self.R_out2_q > 0, f"{name}: fewer than 4 vertices extracted")

        # Complete exact rational edge incidence of K_Q = {y : n_q . y <= b_q} (R16-M4 fix: catches all 54 exact edges of I_h!)
        exact_pair_counts = {}
        for v_q in self.exact_support_vertices_q:
            tight_f = [
                fi for fi, (nq, bq) in enumerate(self.facets_exact_q)
                if nq[0] * v_q[0] + nq[1] * v_q[1] + nq[2] * v_q[2] == bq
            ]
            for idx_a in range(len(tight_f)):
                fa = tight_f[idx_a]
                for idx_b in range(idx_a + 1, len(tight_f)):
                    pair = (fa, tight_f[idx_b])
                    exact_pair_counts[pair] = exact_pair_counts.get(pair, 0) + 1
        exact_edges_q = []
        for (f0, f1), cnt in sorted(exact_pair_counts.items()):
            if cnt >= 2:
                n0_q = self.facets_exact_q[f0][0]
                n1_q = self.facets_exact_q[f1][0]
                d_q = (
                    n0_q[1] * n1_q[2] - n0_q[2] * n1_q[1],
                    n0_q[2] * n1_q[0] - n0_q[0] * n1_q[2],
                    n0_q[0] * n1_q[1] - n0_q[1] * n1_q[0],
                )
                if d_q != (0, 0, 0):
                    exact_edges_q.append((d_q, n0_q, n1_q))
        self.exact_edges_q = exact_edges_q

        # Vertex -> incident facet indices (exact tightness OR normalized tolerance for irrational approximations)
        self.v_facets = []
        for vi_idx, v in enumerate(self.vertices_norm):
            vq = self.vertices_q[vi_idx]
            inc = [
                fi for fi, ((n, b), (nq, bq)) in enumerate(zip(self.facets_norm, self.facets_exact_q))
                if (nq[0] * vq[0] + nq[1] * vq[1] + nq[2] * vq[2] == bq) or abs(dot(n, v) - b) < 1e-7
            ]
            req(len(inc) >= 3, f"{name}: vertex has < 3 incident facets")
            self.v_facets.append(inc)

        # Extract edges using 60-digit Decimal facet normals (n0_d, n1_d) for ed = n0 x n1,
        # bisector f1_bis = unit(n0 + n1), and c_half/s_half so nearly antipodal facets
        # (stretched tetrahedra) and short edges (R8) retain full 53-bit precision (M5 + B3 fix!)
        facets_n_dec = self.facets_n_dec

        edges = []
        for i in range(self.V):
            si = set(self.v_facets[i])
            for j in range(i + 1, self.V):
                shared = sorted(si.intersection(self.v_facets[j]))
                if len(shared) == 2:
                    vi_n, vj_n = self.vertices_norm[i], self.vertices_norm[j]
                    mid_n = vscale(0.5, vadd(vi_n, vj_n))
                    f0, f1 = shared[0], shared[1]
                    n0_d, n1_d = facets_n_dec[f0], facets_n_dec[f1]
                    ed_d = _dec_unit(_dec_cross(n0_d, n1_d))
                    if ed_d is None:
                        ed_d = _dec_unit(tuple(DEC_CTX.subtract(self.vertices_norm_dec[j][k], self.vertices_norm_dec[i][k]) for k in range(3)))
                    else:
                        dv_d = tuple(DEC_CTX.subtract(self.vertices_norm_dec[j][k], self.vertices_norm_dec[i][k]) for k in range(3))
                        if _dec_dot(ed_d, dv_d) < 0:
                            ed_d = tuple(DEC_CTX.minus(c) for c in ed_d)
                    sum_d = tuple(DEC_CTX.add(n0_d[k], n1_d[k]) for k in range(3))
                    f1_d = _dec_unit(sum_d)
                    # Gram-Schmidt orthogonalize f1_d against ed_d in 60-digit Decimal
                    proj_d = _dec_dot(f1_d, ed_d)
                    f1_d = _dec_unit(tuple(DEC_CTX.subtract(f1_d[k], DEC_CTX.multiply(proj_d, ed_d[k])) for k in range(3)))
                    f2_d = _dec_unit(_dec_cross(f1_d, ed_d))
                    ed = tuple(float(c) for c in ed_d)
                    f1_bis = tuple(float(c) for c in f1_d)
                    f2_ax = tuple(float(c) for c in f2_d)
                    B_e = cols_to_mat(ed, f2_ax, f1_bis)
                    req_so3(B_e, f"{name}: edge frame B_e")
                    c_half_d = _dec_dot(n0_d, f1_d)
                    s_half_d = _dec_dot(n0_d, f2_d).copy_abs()
                    c_half = float(c_half_d)
                    s_half = float(s_half_d)
                    alpha_half = math.atan2(s_half, c_half)
                    a0 = math.atan2(-float(_dec_dot(n0_d, f2_d)), float(_dec_dot(n0_d, f1_d)))
                    a1 = math.atan2(-float(_dec_dot(n1_d, f2_d)), float(_dec_dot(n1_d, f1_d)))
                    req(abs(a0 + a1) < 1e-9, f"{name}: bisector not centered")
                    if a0 > a1:
                        f0, f1 = f1, f0
                    n0, _ = self.facets_norm[f0]
                    n1, _ = self.facets_norm[f1]
                    edges.append({
                        "vi": i, "vj": j,
                        "mid_norm": mid_n,
                        "dir": ed,
                        "f0": f0, "f1": f1, "n0": n0, "n1": n1,
                        "b0_norm": self.facets_norm[f0][1],
                        "b1_norm": self.facets_norm[f1][1],
                        "B": B_e, "f1_bis": f1_bis, "f2": f2_ax,
                        "alpha_half": alpha_half,
                        "c_half": c_half,
                        "s_half": s_half,
                        "sin_2alpha": float(DEC_CTX.multiply(decimal.Decimal(2), DEC_CTX.multiply(s_half_d, c_half_d))),
                        "c_mid_norm": dot(mid_n, f1_bis),
                        "s_mid_norm": -dot(mid_n, f2_ax),
                        "dir_dec": ed_d,
                        "f1_dec": f1_d,
                        "f2_dec": f2_d,
                    })
        self.edges = edges
        self.E = len(edges)

        req(self.V - self.E + self.F == 2, f"{name}: Euler V-E+F = {self.V}-{self.E}+{self.F} != 2")

        self.v_perms = []
        self.e_perms = []
        for idx_g, g in enumerate(self.G):
            self.v_perms.append(
                _match_bijection(
                    [mv(g, v) for v in self.vertices_norm],
                    self.vertices_norm,
                    lambda p, q: max(abs(p[k] - q[k]) for k in range(3)),
                    1e-7,
                    f"{name}: vertex permutation g[{idx_g}]",
                )
            )
            self.e_perms.append(
                _match_bijection(
                    [mv(g, e["mid_norm"]) for e in self.edges],
                    [e["mid_norm"] for e in self.edges],
                    lambda p, q: max(abs(p[k] - q[k]) for k in range(3)),
                    1e-7,
                    f"{name}: edge permutation g[{idx_g}]",
                )
            )

        self.r_in_norm = min(b for _, b in self.facets_norm)
        self.R_out_norm = max(vnorm(v) for v in self.vertices_norm)
        req_finite(self.r_in_norm, f"{name}: r_in_norm")
        req_finite(self.R_out_norm, f"{name}: R_out_norm")
        # Enforce finite NORMAL physical r_in and R_out using exact rational squares + single-rounded sqrt (B1+M7+M3+M4 fix!)
        req(
            BINARY64_MIN_NORMAL_SQ_Q <= self.r_in2_q <= BINARY64_MAX_FINITE_SQ_Q,
            f"{name}: physical r_in^2={_safe_short_repr(self.r_in2_q)} is subnormal or overflows binary64",
        )
        req(
            BINARY64_MIN_NORMAL_SQ_Q <= self.R_out2_q <= BINARY64_MAX_FINITE_SQ_Q,
            f"{name}: physical R_out^2={_safe_short_repr(self.R_out2_q)} is subnormal or overflows binary64",
        )
        self.r_in = _sqrt_frac_to_float(self.r_in2_q, f"{name}: physical r_in")
        self.R_out = _sqrt_frac_to_float(self.R_out2_q, f"{name}: physical R_out")
        req(
            math.isfinite(self.r_in) and self.r_in >= sys.float_info.min,
            f"{name}: physical r_in={self.r_in} is subnormal or non-finite in binary64",
        )
        req(
            math.isfinite(self.R_out) and self.R_out >= sys.float_info.min,
            f"{name}: physical R_out={self.R_out} is subnormal or non-finite in binary64",
        )
        # Exact rational rho^2 (when exact_rational_geometry is True) or conservative upper bound
        # (for tolerance-reconstructed binary64 irrational solids like I_h), non-underestimating outward rounding
        self.rho2_bound_q = self.R_out2_q / self.r_in2_q - F(1)
        self.rho2_exact_q = self.rho2_bound_q if self.exact_rational_geometry else None
        if self.rho2_bound_q < 0:
            raise AssertionError(
                f"GENERAL COLLAR VERIFY FAIL: {name}: negative rho^2 bound={_safe_short_repr(self.rho2_bound_q)}"
            )
        rho2_f = float(self.rho2_bound_q)
        req_finite(rho2_f, f"{name}: rho2_disk")
        if F(rho2_f) < self.rho2_bound_q:
            rho2_f = math.nextafter(rho2_f, math.inf)
        self.rho2_disk = rho2_f
        req_finite(self.rho2_disk, f"{name}: rho2_disk")
        # Conditioning-derived binary64 tangent-disk membership margin: O(eps_mach * (1 + rho^2)^(3/2)) (B4 fix!)
        self.rho2_tol = 64.0 * sys.float_info.epsilon * ((1.0 + self.rho2_disk) ** 1.5) + 1e-9

        self.facet_orbits = self._compute_orbits(self.F, self.f_perms)
        self.vertex_orbits = self._compute_orbits(self.V, self.v_perms)
        self.edge_orbits = self._compute_orbits(self.E, self.e_perms)
        self.fv_chart_reps = self._compute_fv_chart_reps()
        self.ee_chart_reps = self._compute_ee_chart_reps()
        req(
            (len(self.fv_chart_reps), len(self.ee_chart_reps)) == expected_charts,
            f"{name}: chart counts {(len(self.fv_chart_reps), len(self.ee_chart_reps))} != {expected_charts}",
        )

    def h_K_norm(self, w):
        req_vec_finite(w, "h_K_norm input")
        val = max(dot(v, w) for v in self.vertices_norm)
        req_finite(val, "h_K_norm")
        return val

    def h_K(self, w):
        """Exact single-rounded physical support function h_{K_Q}(w) over all exactly feasible extreme points (MAJOR 1 + MAJOR 3 + R19-m3 fix!)."""
        req_vec_exact_finite(w, "h_K input")
        w_q = tuple(to_exact_fraction(c, "h_K input") for c in w)
        val_q = max(
            v_q[0] * w_q[0] + v_q[1] * w_q[1] + v_q[2] * w_q[2]
            for v_q in self.exact_support_vertices_q
        )
        return _frac_to_float(val_q, "h_K (overflow/nonfinite at physical scale)")

    def _compute_orbits(self, count, perms):
        plus_idxs = [idx for idx, g in enumerate(self.G) if mdet(g) > 0]
        unseen = set(range(count))
        orbits = []
        while unseen:
            x0 = min(unseen)
            orb = {perms[idx][x0] for idx in plus_idxs}
            req(x0 in orb, f"{self.name}: orbit computation failed to contain representative {x0}")
            orbits.append(sorted(orb))
            unseen -= orb
        return orbits

    def _compute_fv_chart_reps(self):
        dets = [1 if mdet(g) > 0 else -1 for g in self.G]
        unseen = {(fi, vi) for fi in range(self.F) for vi in range(self.V)}
        reps = []
        while unseen:
            rep = min(unseen)
            fi0, vi0 = rep
            orb = set()
            for idx1, d1 in enumerate(dets):
                f_img = self.f_perms[idx1][fi0]
                for idx2, d2 in enumerate(dets):
                    if d1 == d2:
                        orb.add((f_img, self.v_perms[idx2][vi0]))
            req(rep in orb, f"{self.name}: FV orbit missing representative {rep}")
            reps.append(rep)
            unseen -= orb
        return reps

    def _compute_ee_chart_reps(self):
        dets = [1 if mdet(g) > 0 else -1 for g in self.G]
        unseen = {(a, b) for a in range(self.E) for b in range(self.E)}
        reps = []
        while unseen:
            rep = min(unseen)
            a0, b0 = rep
            orb = set()
            for idx1, d1 in enumerate(dets):
                ea1 = self.e_perms[idx1][a0]
                eb1 = self.e_perms[idx1][b0]
                for idx2, d2 in enumerate(dets):
                    if d1 == d2:
                        orb.add((ea1, self.e_perms[idx2][b0]))
                        orb.add((eb1, self.e_perms[idx2][a0]))
            req(rep in orb, f"{self.name}: EE orbit missing representative {rep}")
            reps.append(rep)
            unseen -= orb
        return reps

    def is_in_edge_normal_cone(self, e_idx, w, tol=1e-12):
        e = self.edges[e_idx]
        if abs(dot(w, e["dir"])) > tol:
            return False
        ca = dot(w, e["f1_bis"])
        sa = -dot(w, e["f2"])
        if ca <= -tol:
            return False
        ang = math.atan2(sa, ca)
        return abs(ang) <= e["alpha_half"] + tol

    def _is_in_edge_normal_cone_dec(self, e_idx, w_dec):
        e = self.edges[e_idx]
        if _dec_dot(w_dec, e["dir_dec"]).copy_abs() > decimal.Decimal("1e-20"):
            return False
        ca = float(_dec_dot(w_dec, e["f1_dec"]))
        sa = float(DEC_CTX.minus(_dec_dot(w_dec, e["f2_dec"])))
        if ca <= -1e-12:
            return False
        ang = math.atan2(sa, ca)
        return abs(ang) <= e["alpha_half"] + 1e-12

    def contact_radius_and_facet_norm(self, u, R):
        """
        Compute unit-scaled r_c(u, R) / scale for D(R) = K - R K over candidate facet normals
        (FV, VF, transverse EE with 60-digit Decimal cross products when ||e_a x R e_b|| < 1e-2
        and 1e-14 binary64 tie-breaking; validated down to theta = 1e-12).
        """
        req_vec_finite(u, "contact_radius u")
        req_so3(R, "contact_radius R")
        req(abs(vnorm(u) - 1.0) < 1e-12, f"contact_radius u must be a unit vector (norm={vnorm(u)})")
        best_rc = 1e300
        best_type = None
        best_data = None

        for fi, (nf, bf) in enumerate(self.facets_norm):
            dt = dot(u, nf)
            if dt <= 1e-13:
                continue
            w2 = vscale(-1.0, mtv(R, nf))
            h2 = self.h_K_norm(w2)
            r = (bf + h2) / dt
            if r < best_rc - 1e-14 * max(1.0, best_rc):
                best_rc = r
                best_type = "FV"
                best_data = (fi, nf, w2)

        # Exact cofactor matrix cof(R) so w = -cof(R) nf is the exact outward VF normal -R^{-T} nf (R17-m1 fix!)
        c0_r = (R[0][0], R[1][0], R[2][0])
        c1_r = (R[0][1], R[1][1], R[2][1])
        c2_r = (R[0][2], R[1][2], R[2][2])
        cof0_r = cross(c1_r, c2_r)
        cof1_r = cross(c2_r, c0_r)
        cof2_r = cross(c0_r, c1_r)
        cof_R = (
            (cof0_r[0], cof1_r[0], cof2_r[0]),
            (cof0_r[1], cof1_r[1], cof2_r[1]),
            (cof0_r[2], cof1_r[2], cof2_r[2]),
        )
        for fi, (nf, bf) in enumerate(self.facets_norm):
            w = vscale(-1.0, mv(cof_R, nf))
            dt = dot(u, w)
            if dt <= 1e-13:
                continue
            h1 = self.h_K_norm(w)
            h2 = self.h_K_norm(vscale(-1.0, mtv(R, w)))
            r = (h1 + h2) / dt
            if r < best_rc - 1e-14 * max(1.0, best_rc):
                best_rc = r
                best_type = "VF"
                best_data = (fi, w, nf)

        R_edirs = [mv(R, e["dir"]) for e in self.edges]
        R_dec = None
        R_edirs_dec = None
        u_dec = None

        for a, ea in enumerate(self.edges):
            da = ea["dir"]
            for b, reb in enumerate(R_edirs):
                ax = cross(da, reb)
                an = vnorm(ax)
                use_dec = (an < 1e-2)
                if not use_dec:
                    w = vscale(1.0 / an, ax)
                    dt = dot(u, w)
                    if abs(dt) <= 1e-13:
                        continue
                    if abs(dt) < 5e-2:
                        use_dec = True
                if use_dec:
                    if R_dec is None:
                        R_dec = tuple(_to_dec(row) for row in R)
                        R_edirs_dec = [_dec_mv(R_dec, e["dir_dec"]) for e in self.edges]
                        u_dec = _to_dec(u)
                    ax_d = _dec_cross(ea["dir_dec"], R_edirs_dec[b])
                    w_d = _dec_unit(ax_d)
                    if w_d is None:
                        continue
                    dt_d = _dec_dot(u_dec, w_d)
                    if dt_d.copy_abs() <= decimal.Decimal("1e-13"):
                        continue
                    if dt_d < 0:
                        w_d = tuple(DEC_CTX.minus(c) for c in w_d)
                        dt_d = DEC_CTX.minus(dt_d)
                    w2_d = tuple(DEC_CTX.minus(c) for c in _dec_mtv(R_dec, w_d))
                    if not (self._is_in_edge_normal_cone_dec(a, w_d) and self._is_in_edge_normal_cone_dec(b, w2_d)):
                        continue
                    h1_d = max(_dec_dot(vd, w_d) for vd in self.vertices_norm_dec)
                    h2_d = max(_dec_dot(vd, w2_d) for vd in self.vertices_norm_dec)
                    r = float(DEC_CTX.divide(DEC_CTX.add(h1_d, h2_d), dt_d))
                    w = tuple(float(c) for c in w_d)
                else:
                    if dt < 0.0:
                        w = vscale(-1.0, w)
                        dt = -dt
                    w2 = vscale(-1.0, mtv(R, w))
                    if not (self.is_in_edge_normal_cone(a, w) and self.is_in_edge_normal_cone(b, w2)):
                        continue
                    h1 = self.h_K_norm(w)
                    h2 = self.h_K_norm(w2)
                    r = (h1 + h2) / dt

                if r < best_rc - 1e-14 * max(1.0, best_rc):
                    best_rc = r
                    best_type = "EE"
                    best_data = (a, b, w)

        req(best_type is not None and math.isfinite(best_rc), f"{self.name}: no finite supporting facet found")

        for n_test in [n for n, _ in self.facets_norm] + [e["f1_bis"] for e in self.edges]:
            for w_cand in (n_test, vscale(-1.0, mv(R, n_test))):
                dt = dot(u, w_cand)
                if dt > 1e-12:
                    r_ub = (self.h_K_norm(w_cand) + self.h_K_norm(vscale(-1.0, mtv(R, w_cand)))) / dt
                    req(
                        best_rc <= r_ub + 1e-11 * max(1.0, r_ub),
                        f"{self.name}: missed supporting direction (best_rc={best_rc} > r_ub={r_ub})",
                    )

        return best_rc, best_type, best_data

    def _contact_radius_dec_norm_decimal(self, u, R):
        """High-precision 60-digit Decimal contact-radius returning exact Decimal (B2 + MINOR 6 + M2 fix)."""
        req_vec_finite(u, "contact_radius_dec u")
        req_so3(R, "contact_radius_dec R")
        req(abs(vnorm(u) - 1.0) < 1e-12, f"contact_radius_dec u must be a unit vector (norm={vnorm(u)})")
        u_d = _to_dec(u)
        R_d = tuple(_to_dec(row) for row in R)
        # Exact cofactor matrix cof(R_d) so -cof(R_d) n_d is the exact outward normal -R_d^{-T} n_d (MAJOR 1 fix!)
        c0_d = (R_d[0][0], R_d[1][0], R_d[2][0])
        c1_d = (R_d[0][1], R_d[1][1], R_d[2][1])
        c2_d = (R_d[0][2], R_d[1][2], R_d[2][2])
        cof0_d = _dec_cross(c1_d, c2_d)
        cof1_d = _dec_cross(c2_d, c0_d)
        cof2_d = _dec_cross(c0_d, c1_d)
        det_d = _dec_dot(c0_d, cof0_d)
        req(det_d > 0, f"{self.name}: non-positive determinant in Decimal contact radius")
        cof_R_d = (
            (cof0_d[0], cof1_d[0], cof2_d[0]),
            (cof0_d[1], cof1_d[1], cof2_d[1]),
            (cof0_d[2], cof1_d[2], cof2_d[2]),
        )
        best = None
        for n, b in self.facets_norm:
            n_d = _to_dec(n)
            dt_d = _dec_dot(u_d, n_d)
            if dt_d > decimal.Decimal("1e-13"):
                w2_d = tuple(DEC_CTX.minus(c) for c in _dec_mtv(R_d, n_d))
                h1_d = max(_dec_dot(vd, n_d) for vd in self.vertices_norm_dec)
                h2_d = max(_dec_dot(vd, w2_d) for vd in self.vertices_norm_dec)
                r_d = DEC_CTX.divide(DEC_CTX.add(h1_d, h2_d), dt_d)
                if best is None or r_d < best:
                    best = r_d
            w_d = tuple(DEC_CTX.minus(c) for c in _dec_mv(cof_R_d, n_d))
            dt_d = _dec_dot(u_d, w_d)
            if dt_d > decimal.Decimal("1e-13"):
                w2_vf_d = tuple(DEC_CTX.minus(c) for c in _dec_mtv(R_d, w_d))
                h1_d = max(_dec_dot(vd, w_d) for vd in self.vertices_norm_dec)
                h2_d = max(_dec_dot(vd, w2_vf_d) for vd in self.vertices_norm_dec)
                r_d = DEC_CTX.divide(DEC_CTX.add(h1_d, h2_d), dt_d)
                if best is None or r_d < best:
                    best = r_d
        R_edirs_d = [_dec_mv(R_d, e["dir_dec"]) for e in self.edges]
        for a, ea in enumerate(self.edges):
            for b, reb_d in enumerate(R_edirs_d):
                ax_d = _dec_cross(ea["dir_dec"], reb_d)
                w_d = _dec_unit(ax_d)
                if w_d is None:
                    continue
                dt_d = _dec_dot(u_d, w_d)
                if dt_d.copy_abs() <= decimal.Decimal("1e-13"):
                    continue
                if dt_d < 0:
                    w_d = tuple(DEC_CTX.minus(c) for c in w_d)
                    dt_d = DEC_CTX.minus(dt_d)
                w2_d = tuple(DEC_CTX.minus(c) for c in _dec_mtv(R_d, w_d))
                if not (self._is_in_edge_normal_cone_dec(a, w_d) and self._is_in_edge_normal_cone_dec(b, w2_d)):
                    continue
                h1_d = max(_dec_dot(vd, w_d) for vd in self.vertices_norm_dec)
                h2_d = max(_dec_dot(vd, w2_d) for vd in self.vertices_norm_dec)
                r_d = DEC_CTX.divide(DEC_CTX.add(h1_d, h2_d), dt_d)
                if best is None or r_d < best:
                    best = r_d
        req(best is not None, f"{self.name}: Decimal contact radius failed")
        return best

    def contact_radius_dec_norm(self, u, R):
        return float(self._contact_radius_dec_norm_decimal(u, R))

    def _contact_radius_phys_exact_q(self, u, R):
        """Exact rational physical contact radius (degree-0 homogeneous in w) for extreme-scale boundary accuracy (M2 fix)."""
        u_q = (F(u[0]), F(u[1]), F(u[2]))
        R_q = tuple(tuple(F(c) for c in row) for row in R)

        def dot_q(a, b):
            return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]

        def cross_q(a, b):
            return (
                a[1] * b[2] - a[2] * b[1],
                a[2] * b[0] - a[0] * b[2],
                a[0] * b[1] - a[1] * b[0],
            )

        def mv_q(M, v):
            return (dot_q(M[0], v), dot_q(M[1], v), dot_q(M[2], v))

        def mtv_q(M, v):
            return (
                M[0][0] * v[0] + M[1][0] * v[1] + M[2][0] * v[2],
                M[0][1] * v[0] + M[1][1] * v[1] + M[2][1] * v[2],
                M[0][2] * v[0] + M[1][2] * v[1] + M[2][2] * v[2],
            )

        def h_q(w):
            return max(dot_q(v, w) for v in self.exact_support_vertices_q)

        # Exact cofactor matrix cof(R_q) so w = -sign(det) * cof(R_q) n_q is the EXACT outward normal -R_q^{-T} n_q
        # of the second body -R_q K for any invertible stored binary64 matrix R_q (MAJOR 1 fix!)
        c0_q = (R_q[0][0], R_q[1][0], R_q[2][0])
        c1_q = (R_q[0][1], R_q[1][1], R_q[2][1])
        c2_q = (R_q[0][2], R_q[1][2], R_q[2][2])
        cof0_q = cross_q(c1_q, c2_q)
        cof1_q = cross_q(c2_q, c0_q)
        cof2_q = cross_q(c0_q, c1_q)
        det_q = dot_q(c0_q, cof0_q)
        req(det_q > 0, f"{self.name}: non-positive determinant in exact rational contact radius")
        cof_R_q = (
            (cof0_q[0], cof1_q[0], cof2_q[0]),
            (cof0_q[1], cof1_q[1], cof2_q[1]),
            (cof0_q[2], cof1_q[2], cof2_q[2]),
        )

        best_q = None
        for n_q, _ in self.facets_exact_q:
            dt = dot_q(u_q, n_q)
            if dt > 0:
                w2 = tuple(-c for c in mtv_q(R_q, n_q))
                rq = (h_q(n_q) + h_q(w2)) / dt
                if best_q is None or rq < best_q:
                    best_q = rq
            # Exact VF outward normal proportional to -R_q^{-T} n_q = -(1/det) cof(R_q) n_q (det > 0)
            w = tuple(-c for c in mv_q(cof_R_q, n_q))
            dt = dot_q(u_q, w)
            if dt > 0:
                w2_vf = tuple(-c for c in mtv_q(R_q, w))
                rq = (h_q(w) + h_q(w2_vf)) / dt
                if best_q is None or rq < best_q:
                    best_q = rq
        e_dirs_q = self.exact_edges_q
        R_edirs_q = [mv_q(R_q, dq) for dq, _, _ in e_dirs_q]

        def in_econe_q(w, n0_q, n1_q, d_q):
            # w in cone(n0_q, n1_q) iff w . d_q == 0 and (n0_q x w).d_q >= 0 and (w x n1_q).d_q >= 0
            # (with sign orientation fixed by (n0_q x n1_q) . d_q = ||d_q||^2 > 0)
            c0 = dot_q(cross_q(n0_q, w), d_q)
            c1 = dot_q(cross_q(w, n1_q), d_q)
            return c0 >= 0 and c1 >= 0

        for a, (da_q, n0a_q, n1a_q) in enumerate(e_dirs_q):
            if da_q == (0, 0, 0):
                continue
            for b, (db_q, n0b_q, n1b_q) in enumerate(e_dirs_q):
                if db_q == (0, 0, 0):
                    continue
                w_q = cross_q(da_q, R_edirs_q[b])
                if w_q == (0, 0, 0):
                    continue
                dt = dot_q(u_q, w_q)
                if dt == 0:
                    continue
                if dt < 0:
                    w_q = (-w_q[0], -w_q[1], -w_q[2])
                    dt = -dt
                w2_q = tuple(-c for c in mtv_q(R_q, w_q))
                if not (in_econe_q(w_q, n0a_q, n1a_q, da_q) and in_econe_q(w2_q, n0b_q, n1b_q, db_q)):
                    continue
                rq = (h_q(w_q) + h_q(w2_q)) / dt
                if best_q is None or rq < best_q:
                    best_q = rq
        return best_q

    def contact_radius_and_facet(self, u, R):
        rc_n, bt, bd = self.contact_radius_and_facet_norm(u, R)
        rc = rc_n * self.scale
        if (not math.isfinite(rc)) or rc >= 1e300 or rc <= 1e-300:
            rc_q = self._contact_radius_phys_exact_q(u, R)
            if rc_q is not None and rc_q > 0:
                if not (BINARY64_MIN_NORMAL_Q <= rc_q <= BINARY64_MAX_FINITE_Q):
                    raise AssertionError(
                        f"GENERAL COLLAR VERIFY FAIL: {self.name}: physical contact radius "
                        f"{_safe_short_repr(rc_q)} overflows or is subnormal in binary64"
                    )
                rc = _frac_to_float(rc_q, f"{self.name}: physical contact radius")
            else:
                with decimal.localcontext(DEC_CTX):
                    rc_d = DEC_CTX.multiply(self._contact_radius_dec_norm_decimal(u, R), self.scale_dec)
                rc = float(rc_d)
        req(
            math.isfinite(rc) and rc >= sys.float_info.min,
            f"{self.name}: physical contact radius {rc} overflows or is subnormal in binary64",
        )
        return rc, bt, bd


# =============================================================================
# 3. Universal Symmetry-Reduced Collar Chart Engine (Exact Combinatorial Orbits!)
# =============================================================================
class GeneralFVChart:
    def __init__(self, poly, f_rep, v_rep):
        self.poly = poly
        self.f_rep = f_rep
        self.v_rep = v_rep
        self.n_f, self.h_f_norm = poly.facets_norm[f_rep]
        self.v_vec_norm = poly.vertices_norm[v_rep]
        self.v_hat = vunit(self.v_vec_norm)

        self.Q_f = orthonormal_frame_from_first(self.n_f)
        self.e_t = (self.Q_f[0][1], self.Q_f[1][1], self.Q_f[2][1])
        self.e_b = (self.Q_f[0][2], self.Q_f[1][2], self.Q_f[2][2])
        self.U_v = orthonormal_frame_from_first(self.v_hat)

        inc_fids = list(poly.v_facets[v_rep])
        d = len(inc_fids)
        adj = {fi: [] for fi in inc_fids}
        for e in poly.edges:
            if e["vi"] == v_rep or e["vj"] == v_rep:
                f0, f1 = e["f0"], e["f1"]
                if f0 in adj and f1 in adj:
                    adj[f0].append(f1)
                    adj[f1].append(f0)
        for fi in inc_fids:
            req(len(adj[fi]) == 2, f"{poly.name}: vertex facet-cycle degree != 2 at v={v_rep}")

        ordered_fids = [inc_fids[0]]
        prev_f = None
        cur_f = inc_fids[0]
        for _ in range(d - 1):
            nxt_f = next(nf for nf in adj[cur_f] if nf != prev_f)
            ordered_fids.append(nxt_f)
            prev_f, cur_f = cur_f, nxt_f
        req(len(set(ordered_fids)) == d and ordered_fids[0] in adj[ordered_fids[-1]],
            f"{poly.name}: incident facets at v={v_rep} did not form a single cycle")
        self.ordered_fids = ordered_fids
        inc_normals = [poly.facets_norm[fi][0] for fi in ordered_fids]
        self.inc_normals = inc_normals
        self.n_f_dec = poly.facets_n_dec[f_rep]

        # Build c_v and edge bisectors in 60-digit Decimal so shallow normal cones stay accurate (MAJOR 1 fix!)
        with decimal.localcontext(DEC_CTX):
            sum_n_d = [decimal.Decimal(0), decimal.Decimal(0), decimal.Decimal(0)]
            for fi in ordered_fids:
                nd = poly.facets_n_dec[fi]
                sum_n_d[0] += nd[0]; sum_n_d[1] += nd[1]; sum_n_d[2] += nd[2]
            self.c_v_dec = _dec_unit(tuple(sum_n_d))
            req(self.c_v_dec is not None, f"{poly.name}: degenerate Decimal normal-cone interior ray")
        sum_n = (0.0, 0.0, 0.0)
        sum_b = 0.0
        for fi in ordered_fids:
            nf_i, bf_i = poly.facets_norm[fi]
            sum_n = vadd(sum_n, nf_i)
            sum_b += bf_i
        req(dot(sum_n, self.v_vec_norm) >= d * poly.r_in_norm - 1e-9,
            f"{poly.name}: sum of incident normals failed strict positivity against v")
        self.c_v = tuple(float(c) for c in self.c_v_dec)
        h_cv = sum_b / vnorm_safe(sum_n)

        self.stab_f_idxs = [idx for idx in range(len(poly.G)) if poly.f_perms[idx][f_rep] == f_rep]
        self.stab_v_idxs = [idx for idx in range(len(poly.G)) if poly.v_perms[idx][v_rep] == v_rep]
        self.stab_f = [poly.G[idx] for idx in self.stab_f_idxs]
        self.stab_v = [poly.G[idx] for idx in self.stab_v_idxs]
        self.stab_f_plus = [g for g in self.stab_f if mdet(g) > 0]
        self.m_f = len(self.stab_f_plus)
        self.psi_max = math.pi / self.m_f

        for g in self.stab_v:
            req(vclose(mv(g, self.c_v), self.c_v, 1e-7), f"{poly.name}: c_v not Stab_G(v)-invariant")

        has_improper_f = any(mdet(g) < 0 for g in self.stab_f)
        eff_stab_v_idxs = self.stab_v_idxs if has_improper_f else [idx for idx in self.stab_v_idxs if mdet(poly.G[idx]) > 0]

        flag_to_tri = {}
        flag_to_tri_dec = {}
        flag_to_hs = {}
        flag_order = []
        for i in range(d):
            fi = ordered_fids[i]
            fj = ordered_fids[(i + 1) % d]
            ni, bi = poly.facets_norm[fi]
            nj, bj = poly.facets_norm[fj]
            ni_d, nj_d = poly.facets_n_dec[fi], poly.facets_n_dec[fj]
            with decimal.localcontext(DEC_CTX):
                mij_d = _dec_unit((ni_d[0] + nj_d[0], ni_d[1] + nj_d[1], ni_d[2] + nj_d[2]))
                req(mij_d is not None, f"{poly.name}: degenerate Decimal edge bisector")
            nij_sum = vadd(ni, nj)
            mij = tuple(float(c) for c in mij_d)
            h_mij = (bi + bj) / vnorm_safe(nij_sum)
            for flag, tri, tri_d, hs in (
                ((fi, fj), (self.c_v, ni, mij), (self.c_v_dec, ni_d, mij_d), (h_cv, bi, h_mij)),
                ((fj, fi), (self.c_v, nj, mij), (self.c_v_dec, nj_d, mij_d), (h_cv, bj, h_mij)),
            ):
                mid_tri = vunit(vadd(tri[0], vadd(tri[1], tri[2])))
                for w_chk in (tri[0], tri[1], tri[2], mid_tri):
                    req(
                        dot(w_chk, self.v_vec_norm) >= poly.h_K_norm(w_chk) - 1e-10,
                        f"{poly.name}: generated triangle vector outside N_K(v_rep)!",
                    )
                req(_solve3_dec(tri_d[0], tri_d[1], tri_d[2], tri_d[0]) is not None,
                    f"{poly.name}: degenerate normal-cone subcone")
                flag_to_tri[flag] = tri
                flag_to_tri_dec[flag] = tri_d
                flag_to_hs[flag] = hs
                flag_order.append(flag)

        rep_tris = []
        rep_tris_dec = []
        rep_hs = []
        rep_flags = []
        covered = set()
        for fl in flag_order:
            if fl in covered:
                continue
            rep_tris.append(flag_to_tri[fl])
            rep_tris_dec.append(flag_to_tri_dec[fl])
            rep_hs.append(flag_to_hs[fl])
            rep_flags.append(fl)
            fi, fj = fl
            orb = set()
            for idx_g in eff_stab_v_idxs:
                fp = poly.f_perms[idx_g]
                img = (fp[fi], fp[fj])
                req(img in flag_to_tri, f"{poly.name}: symmetry mapped flag {fl} outside incident flag set")
                orb.add(img)
            req(fl in orb, f"{poly.name}: flag orbit missing representative {fl}")
            covered |= orb
        self.subcones = rep_tris
        self.subcones_dec = rep_tris_dec
        self.subcone_hs = rep_hs
        self.subcone_flags = rep_flags

    def eval_norm(self, sub_idx, ua, ub, lam1, lam2, psi):
        for val, lbl in ((ua, "ua"), (ub, "ub"), (lam1, "lam1"), (lam2, "lam2"), (psi, "psi")):
            req_finite(val, f"FV eval_norm {lbl}")
        if not (isinstance(sub_idx, int) and 0 <= sub_idx < len(self.subcones)):
            raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: FV eval_norm invalid sub_idx={_safe_short_repr(sub_idx)}")
        # Strictly enforce exact mathematical parameter domain in Q (M1 fix: exact closed disk & exact closed simplex!)
        ua_q, ub_q = to_exact_fraction(ua, "FV eval_norm ua"), to_exact_fraction(ub, "FV eval_norm ub")
        l1_q, l2_q = to_exact_fraction(lam1, "FV eval_norm lam1"), to_exact_fraction(lam2, "FV eval_norm lam2")
        psi_q = to_exact_fraction(psi, "FV eval_norm psi")
        l0_q = F(1) - l1_q - l2_q
        req(ua_q * ua_q + ub_q * ub_q <= self.poly.rho2_bound_q, "FV eval_norm (ua,ub) outside exact closed tangent disk")
        req(l0_q >= 0 and l1_q >= 0 and l2_q >= 0, "FV eval_norm (lam0,lam1,lam2) outside exact closed simplex")
        req(-F(self.psi_max) <= psi_q <= F(self.psi_max), "FV eval_norm psi outside [-psi_max, psi_max]")
        ua_f, ub_f = float(ua_q), float(ub_q)
        lam0, lam1_f, lam2_f = float(l0_q), float(l1_q), float(l2_q)
        psi_f = float(psi_q)
        a, b, c = self.subcones[sub_idx]
        ha, hb, hc = self.subcone_hs[sub_idx]
        w2_raw = vadd(vscale(lam0, a), vadd(vscale(lam1_f, b), vscale(lam2_f, c)))
        w2_norm = vnorm_safe(w2_raw)
        w2 = vunit(w2_raw)

        v_loc = mtv(self.U_v, w2)
        A = mm(self.U_v, min_rot_from_e1(v_loc))

        J = ((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, -1.0))
        R = mm(self.Q_f, mm(rot_x(-psi_f), mm(J, mT(A))))

        su = math.sqrt(1.0 + ua_f * ua_f + ub_f * ub_f)
        u = vscale(1.0 / su, vadd(self.n_f, vadd(vscale(ua_f, self.e_t), vscale(ub_f, self.e_b))))
        # Cancellation-free positive conic support h_K(w2) = (l0*ha + l1*hb + l2*hc) / ||w2_raw|| (B3 fix!)
        h2_n = (lam0 * ha + lam1_f * hb + lam2_f * hc) / w2_norm
        r_fv_norm = (self.h_f_norm + h2_n) * su
        req_vec_finite(u, "FV eval_norm u")
        req_mat_finite(R, "FV eval_norm R")
        req_finite(r_fv_norm, "FV eval_norm radius")
        return u, R, r_fv_norm

    def _eval_phys_radius_hi(self, sub_idx, ua, ub, lam1, lam2):
        """Rigorous adaptive directed-rounding Decimal interval enclosure for true physical FV support radius (R15-M2 + R17-M2 fix)."""
        ua_q, ub_q = F(ua), F(ub)
        l1_q, l2_q = F(lam1), F(lam2)
        l0_q = F(1) - l1_q - l2_q
        fi, fj = self.subcone_flags[sub_idx]
        exact_verts_q = self.poly.exact_support_vertices_q
        for prec in (400, 800, 1600, 3200, 6400):
            iv = _DecIvOps(prec)

            def unit_iv(vec_q):
                v = tuple(iv.frac(c) for c in vec_q)
                n2 = iv.add(iv.add(iv.sqr(v[0]), iv.sqr(v[1])), iv.sqr(v[2]))
                nrm = iv.sqrt_nonneg(n2)
                return (iv.div_pos(v[0], nrm), iv.div_pos(v[1], nrm), iv.div_pos(v[2], nrm))

            def h_exact_iv(w_iv):
                lo_max = None
                hi_max = None
                for vq in exact_verts_q:
                    d_iv = iv.add(
                        iv.add(iv.mul(iv.frac(vq[0]), w_iv[0]), iv.mul(iv.frac(vq[1]), w_iv[1])),
                        iv.mul(iv.frac(vq[2]), w_iv[2]),
                    )
                    if lo_max is None or d_iv[0] > lo_max:
                        lo_max = d_iv[0]
                    if hi_max is None or d_iv[1] > hi_max:
                        hi_max = d_iv[1]
                return (lo_max, hi_max)

            n_f_iv = unit_iv(self.poly.facets_exact_q[self.f_rep][0])
            h_f_iv = h_exact_iv(n_f_iv)
            z = (decimal.Decimal(0), decimal.Decimal(0))
            sum_n = [z, z, z]
            for fk in self.ordered_fids:
                nk = unit_iv(self.poly.facets_exact_q[fk][0])
                sum_n[0] = iv.add(sum_n[0], nk[0])
                sum_n[1] = iv.add(sum_n[1], nk[1])
                sum_n[2] = iv.add(sum_n[2], nk[2])
            sn_nrm = iv.sqrt_nonneg(iv.add(iv.add(iv.sqr(sum_n[0]), iv.sqr(sum_n[1])), iv.sqr(sum_n[2])))
            c_v_iv = (iv.div_pos(sum_n[0], sn_nrm), iv.div_pos(sum_n[1], sn_nrm), iv.div_pos(sum_n[2], sn_nrm))

            ni_iv = unit_iv(self.poly.facets_exact_q[fi][0])
            nj_iv = unit_iv(self.poly.facets_exact_q[fj][0])
            sij = (iv.add(ni_iv[0], nj_iv[0]), iv.add(ni_iv[1], nj_iv[1]), iv.add(ni_iv[2], nj_iv[2]))
            sij_nrm = iv.sqrt_nonneg(iv.add(iv.add(iv.sqr(sij[0]), iv.sqr(sij[1])), iv.sqr(sij[2])))
            mij_iv = (iv.div_pos(sij[0], sij_nrm), iv.div_pos(sij[1], sij_nrm), iv.div_pos(sij[2], sij_nrm))

            l0_iv, l1_iv, l2_iv = iv.frac(l0_q), iv.frac(l1_q), iv.frac(l2_q)
            w2 = tuple(
                iv.add(iv.mul(l0_iv, c_v_iv[k]), iv.add(iv.mul(l1_iv, ni_iv[k]), iv.mul(l2_iv, mij_iv[k])))
                for k in range(3)
            )
            w2_nrm = iv.sqrt_nonneg(iv.add(iv.add(iv.sqr(w2[0]), iv.sqr(w2[1])), iv.sqr(w2[2])))
            w2_unit_iv = (iv.div_pos(w2[0], w2_nrm), iv.div_pos(w2[1], w2_nrm), iv.div_pos(w2[2], w2_nrm))
            # Direct exact support h_{K_Q}(w2) over all exactly feasible vertices (no common-vertex assumption — R17-M2 fix!)
            h2_iv = h_exact_iv(w2_unit_iv)
            su_iv = iv.sqrt_nonneg(iv.frac(F(1) + ua_q * ua_q + ub_q * ub_q))
            r_iv = iv.mul(iv.add(h_f_iv, h2_iv), su_iv)

            r_min_iv = iv.frac(BINARY64_MIN_NORMAL_Q)
            r_max_iv = iv.frac(BINARY64_MAX_FINITE_Q)
            if r_iv[0] > r_max_iv[1] or r_iv[1] < r_min_iv[0]:
                raise AssertionError("GENERAL COLLAR VERIFY FAIL: FV eval physical radius outside binary64 normal finite range")
            if r_iv[0] >= r_min_iv[1] and r_iv[1] <= r_max_iv[0]:
                f_lo, f_hi = float(r_iv[0]), float(r_iv[1])
                if math.isfinite(f_lo) and f_lo == f_hi:
                    return f_lo
        raise AssertionError("GENERAL COLLAR VERIFY FAIL: FV eval physical radius indeterminate at 6400-digit rigorous enclosure")

    def eval(self, sub_idx, ua, ub, lam1, lam2, psi):
        u, R, r_n = self.eval_norm(sub_idx, ua, ub, lam1, lam2, psi)
        r = r_n * self.poly.scale
        if (not math.isfinite(r)) or r >= 1e300 or r <= 1e-300 or self.poly.scale <= 1e-295:
            r = self._eval_phys_radius_hi(sub_idx, ua, ub, lam1, lam2)
            # Reconcile returned binary64 pose (u, R) representability against exact physical contact radius (R18-M1 fix!)
            q_pose = self.poly._contact_radius_phys_exact_q(u, R)
            if q_pose is not None and q_pose > 0:
                if not (BINARY64_MIN_NORMAL_Q <= q_pose <= BINARY64_MAX_FINITE_Q):
                    raise AssertionError(
                        f"GENERAL COLLAR VERIFY FAIL: FV eval returned binary64 pose contact radius "
                        f"{_safe_short_repr(q_pose)} outside binary64 normal finite range"
                    )
            else:
                with decimal.localcontext(DEC_CTX):
                    rc_d = DEC_CTX.multiply(self.poly._contact_radius_dec_norm_decimal(u, R), self.poly.scale_dec)
                rc_f = float(rc_d)
                req(math.isfinite(rc_f) and rc_f >= sys.float_info.min, "FV eval returned binary64 pose contact radius outside binary64 normal finite range")
        req(math.isfinite(r) and r >= sys.float_info.min, "FV eval physical radius")
        return u, R, r

    def try_map(self, u, R, f_idx, rc_norm_ref):
        n_act = self.poly.facets_norm[f_idx][0]
        w2_act = vscale(-1.0, mtv(R, n_act))
        h2 = self.poly.h_K_norm(w2_act)
        v_cands = [vi for vi, v in enumerate(self.poly.vertices_norm) if dot(v, w2_act) >= h2 - 1e-9]

        g1_cands = [self.poly.G[idx] for idx in range(len(self.poly.G)) if self.poly.f_perms[idx][f_idx] == self.f_rep]
        if not g1_cands:
            return None

        J = ((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, -1.0))
        best = None
        for v_act in v_cands:
            g2_cands = [self.poly.G[idx] for idx in range(len(self.poly.G)) if self.poly.v_perms[idx][v_act] == self.v_rep]
            if not g2_cands:
                continue
            base_pair = None
            for g1 in g1_cands:
                d1 = mdet(g1)
                for g2 in g2_cands:
                    if d1 * mdet(g2) > 0:
                        base_pair = (g1, g2)
                        break
                if base_pair is not None:
                    break
            if base_pair is None:
                continue

            g1_0, g2_0 = base_pair
            u0 = mv(g1_0, u)
            R0 = mm(g1_0, mm(R, mT(g2_0)))

            for s1 in self.stab_f:
                d1 = mdet(s1)
                for s2 in self.stab_v:
                    if d1 * mdet(s2) < 0:
                        continue
                    uc = mv(s1, u0)
                    Rc = mm(s1, mm(R0, mT(s2)))
                    wc2 = vscale(-1.0, mtv(Rc, self.n_f))
                    wc2_d = None

                    for sub_idx, (a, b, c) in enumerate(self.subcones):
                        M_cone = cols_to_mat(a, b, c)
                        det_f = abs(mdet(M_cone))
                        use_dec_cone = (det_f < 1e-2)
                        al = None
                        if not use_dec_cone:
                            al = mv(m_inv3(M_cone), wc2)
                            if min(al) < -1e-11:
                                use_dec_cone = True
                        if use_dec_cone:
                            a_d, b_d, c_d = self.subcones_dec[sub_idx]
                            if wc2_d is None:
                                Rc_d = tuple(_to_dec(row) for row in Rc)
                                wc2_d = tuple(DEC_CTX.minus(x) for x in _dec_mtv(Rc_d, self.n_f_dec))
                            al_d = _solve3_dec(a_d, b_d, c_d, wc2_d)
                            if al_d is None:
                                continue
                            al = tuple(float(x) for x in al_d)
                        # Adaptive shallow-cone membership tolerance (MAJOR 1 fix: verified by < 1e-10 reconstruction!)
                        cone_tol = max(1e-11, min(1e-5, 1e-13 / max(1e-12, math.sqrt(max(det_f, 1e-24)))))
                        if al[0] >= -cone_tol and al[1] >= -cone_tol and al[2] >= -cone_tol:
                            c0 = max(0.0, al[0])
                            c1 = max(0.0, al[1])
                            c2 = max(0.0, al[2])
                            s_al = c0 + c1 + c2
                            if s_al <= 1e-12:
                                continue
                            l1 = min(1.0, max(0.0, c1 / s_al))
                            l2 = min(1.0, max(0.0, c2 / s_al))
                            if l1 + l2 > 1.0:
                                sc = l1 + l2
                                l1 /= sc
                                l2 /= sc
                            l1, l2 = _clamp_to_exact_simplex(l1, l2)
                            v_loc = mtv(self.U_v, wc2)
                            A = mm(self.U_v, min_rot_from_e1(v_loc))
                            Rx = mm(mT(self.Q_f), mm(Rc, mm(A, mT(J))))
                            psi = math.atan2(Rx[1][2], Rx[1][1])
                            if -self.psi_max - 1e-11 <= psi <= self.psi_max + 1e-11:
                                psi_c = max(-self.psi_max, min(self.psi_max, psi))
                                un = dot(uc, self.n_f)
                                if un <= 1e-12:
                                    continue
                                ua = dot(uc, self.e_t) / un
                                ub = dot(uc, self.e_b) / un
                                r2u = ua * ua + ub * ub
                                if r2u <= self.poly.rho2_disk + self.poly.rho2_tol:
                                    ua_c, ub_c = ua, ub
                                    if r2u > self.poly.rho2_disk and self.poly.rho2_disk > 0.0:
                                        sc_d = math.sqrt(self.poly.rho2_disk / r2u)
                                        ua_c *= sc_d; ub_c *= sc_d
                                    ua_c, ub_c = _clamp_to_exact_disk(ua_c, ub_c, self.poly.rho2_bound_q)
                                    u_rec, R_rec, r_rec_norm = self.eval_norm(sub_idx, ua_c, ub_c, l1, l2, psi_c)
                                    du = vnorm(vsub(u_rec, uc))
                                    dR = mnorm_diff(R_rec, Rc)
                                    dr_rel = abs(r_rec_norm - rc_norm_ref) / max(1.0, rc_norm_ref)
                                    req_finite(du, "FV du")
                                    req_finite(dR, "FV dR")
                                    req_finite(dr_rel, "FV dr_rel")
                                    cand = (True, du, dR, dr_rel, r2u)
                                    if best is None or (du + dR + dr_rel) < (best[1] + best[2] + best[3]):
                                        best = cand
                                        if du + dR + dr_rel < 1e-13:
                                            return best
        return best


class GeneralEEChart:
    def __init__(self, poly, ea_rep, eb_rep):
        self.poly = poly
        self.ea_rep = ea_rep
        self.eb_rep = eb_rep
        self.ea = poly.edges[ea_rep]
        self.eb = poly.edges[eb_rep]
        self.Ba = self.ea["B"]
        self.Bb = self.eb["B"]
        self.alpha_half_a = self.ea["alpha_half"]
        self.alpha_half_b = self.eb["alpha_half"]

        self.stab_a = [poly.G[idx] for idx in range(len(poly.G)) if poly.e_perms[idx][ea_rep] == ea_rep]
        self.stab_b = [poly.G[idx] for idx in range(len(poly.G)) if poly.e_perms[idx][eb_rep] == eb_rep]

        self.has_face_swap_a = any(
            mdet(g) > 0
            and vclose(mv(g, self.ea["f1_bis"]), self.ea["f1_bis"], 1e-7)
            and vclose(mv(g, self.ea["f2"]), vscale(-1.0, self.ea["f2"]), 1e-7)
            for g in self.stab_a
        )
        self.has_face_swap_b = any(
            mdet(g) > 0
            and vclose(mv(g, self.eb["f1_bis"]), self.eb["f1_bis"], 1e-7)
            and vclose(mv(g, self.eb["f2"]), vscale(-1.0, self.eb["f2"]), 1e-7)
            for g in self.stab_b
        )
        self.has_theta_fold = any(
            mdet(ga) * mdet(gb) > 0
            and vclose(mv(ga, self.ea["f1_bis"]), self.ea["f1_bis"], 1e-7)
            and vclose(mv(ga, self.ea["f2"]), self.ea["f2"], 1e-7)
            and vclose(mv(ga, self.ea["dir"]), vscale(-1.0, self.ea["dir"]), 1e-7)
            and vclose(mv(gb, self.eb["f1_bis"]), self.eb["f1_bis"], 1e-7)
            and vclose(mv(gb, self.eb["f2"]), self.eb["f2"], 1e-7)
            and vclose(mv(gb, self.eb["dir"]), vscale(-1.0, self.eb["dir"]), 1e-7)
            for ga in self.stab_a
            for gb in self.stab_b
        )
        self.alpha_min = 0.0 if self.has_face_swap_a else -self.alpha_half_a
        self.phi_min = 0.0 if self.has_face_swap_b else -self.alpha_half_b
        self.use_alpha_le_phi = (ea_rep == eb_rep)
        self.theta_min = 0.0 if self.has_theta_fold else -math.pi
        self.theta_max = math.pi

    def eval_norm(self, ua, ub, alpha, theta, phi):
        for val, lbl in ((ua, "ua"), (ub, "ub"), (alpha, "alpha"), (theta, "theta"), (phi, "phi")):
            req_finite(val, f"EE eval_norm {lbl}")
        # Strictly enforce exact mathematical parameter domain in Q (M1 fix: exact closed tangent disk & cone!)
        ua_q, ub_q = to_exact_fraction(ua, "EE eval_norm ua"), to_exact_fraction(ub, "EE eval_norm ub")
        a_q = to_exact_fraction(alpha, "EE eval_norm alpha")
        t_q = to_exact_fraction(theta, "EE eval_norm theta")
        p_q = to_exact_fraction(phi, "EE eval_norm phi")
        req(ua_q * ua_q + ub_q * ub_q <= self.poly.rho2_bound_q, "EE eval_norm (ua,ub) outside exact closed tangent disk")
        req(F(self.alpha_min) <= a_q <= F(self.alpha_half_a), "EE eval_norm alpha outside closed edge normal cone")
        req(F(self.phi_min) <= p_q <= F(self.alpha_half_b), "EE eval_norm phi outside closed edge normal cone")
        req(F(self.theta_min) <= t_q <= F(self.theta_max), "EE eval_norm theta outside [theta_min, theta_max]")
        if self.use_alpha_le_phi:
            req(a_q <= p_q, "EE eval_norm violates alpha <= phi")
        ua_f, ub_f = float(ua_q), float(ub_q)
        alpha_f, theta_f, phi_f = float(a_q), float(t_q), float(p_q)
        ca, sa = math.cos(alpha_f), math.sin(alpha_f)
        cp, sp = math.cos(phi_f), math.sin(phi_f)
        w = vsub(vscale(ca, self.ea["f1_bis"]), vscale(sa, self.ea["f2"]))
        b2 = vadd(vscale(sa, self.ea["f1_bis"]), vscale(ca, self.ea["f2"]))
        su = math.sqrt(1.0 + ua_f * ua_f + ub_f * ub_f)
        u = vscale(1.0 / su, vadd(w, vadd(vscale(ua_f, self.ea["dir"]), vscale(ub_f, b2))))

        Jz = ((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0))
        R = mm(self.Ba, mm(rot_x(alpha_f), mm(rot_z(theta_f), mm(Jz, mm(rot_x(-phi_f), mT(self.Bb))))))

        # Cancellation-free positive conic support using full-precision (c_half, s_half) from Decimal (B3 fix!)
        w0_a = max(0.0, self.ea["s_half"] * ca - self.ea["c_half"] * sa)
        w1_a = max(0.0, self.ea["s_half"] * ca + self.ea["c_half"] * sa)
        w0_b = max(0.0, self.eb["s_half"] * cp - self.eb["c_half"] * sp)
        w1_b = max(0.0, self.eb["s_half"] * cp + self.eb["c_half"] * sp)
        h1_n = (w0_a * self.ea["b0_norm"] + w1_a * self.ea["b1_norm"]) / self.ea["sin_2alpha"]
        h2_n = (w0_b * self.eb["b0_norm"] + w1_b * self.eb["b1_norm"]) / self.eb["sin_2alpha"]
        r_ee_norm = (h1_n + h2_n) * su
        req_vec_finite(u, "EE eval_norm u")
        req_mat_finite(R, "EE eval_norm R")
        req_finite(r_ee_norm, "EE eval_norm radius")
        return u, R, r_ee_norm

    def _eval_phys_radius_hi(self, ua, ub, alpha, phi):
        """Rigorous adaptive directed-rounding Decimal interval enclosure for true physical EE support radius (R15-M2 + R17-M1 fix)."""
        ua_q, ub_q = F(ua), F(ub)
        a_q, p_q = F(alpha), F(phi)
        exact_verts_q = self.poly.exact_support_vertices_q
        for prec in (400, 800, 1600, 3200, 6400):
            iv = _DecIvOps(prec)

            def unit_iv(vec_q):
                v = tuple(iv.frac(c) for c in vec_q)
                n2 = iv.add(iv.add(iv.sqr(v[0]), iv.sqr(v[1])), iv.sqr(v[2]))
                nrm = iv.sqrt_nonneg(n2)
                return (iv.div_pos(v[0], nrm), iv.div_pos(v[1], nrm), iv.div_pos(v[2], nrm))

            def h_exact_iv(w_iv):
                lo_max = None
                hi_max = None
                for vq in exact_verts_q:
                    d_iv = iv.add(
                        iv.add(iv.mul(iv.frac(vq[0]), w_iv[0]), iv.mul(iv.frac(vq[1]), w_iv[1])),
                        iv.mul(iv.frac(vq[2]), w_iv[2]),
                    )
                    if lo_max is None or d_iv[0] > lo_max:
                        lo_max = d_iv[0]
                    if hi_max is None or d_iv[1] > hi_max:
                        hi_max = d_iv[1]
                return (lo_max, hi_max)

            def edge_h_iv(e, ang_q):
                f0, f1 = e["f0"], e["f1"]
                n0 = unit_iv(self.poly.facets_exact_q[f0][0])
                n1 = unit_iv(self.poly.facets_exact_q[f1][0])
                # Exact orthonormal pair in edge normal plane: f1_b = unit(n0 + n1), f2_b = unit(n0 - n1)
                # (since ||n0||=||n1||=1 => (n0+n1).(n0-n1)=0 and n0.f2_b > 0, n1.f2_b < 0 matching Polytope3D!)
                s_p = (iv.add(n0[0], n1[0]), iv.add(n0[1], n1[1]), iv.add(n0[2], n1[2]))
                sn_p = iv.sqrt_nonneg(iv.add(iv.add(iv.sqr(s_p[0]), iv.sqr(s_p[1])), iv.sqr(s_p[2])))
                f1_b = (iv.div_pos(s_p[0], sn_p), iv.div_pos(s_p[1], sn_p), iv.div_pos(s_p[2], sn_p))
                s_m = (iv.sub(n0[0], n1[0]), iv.sub(n0[1], n1[1]), iv.sub(n0[2], n1[2]))
                sn_m = iv.sqrt_nonneg(iv.add(iv.add(iv.sqr(s_m[0]), iv.sqr(s_m[1])), iv.sqr(s_m[2])))
                f2_b = (iv.div_pos(s_m[0], sn_m), iv.div_pos(s_m[1], sn_m), iv.div_pos(s_m[2], sn_m))
                ca, sa = iv.cos_sin_point(ang_q)
                w_iv = tuple(iv.sub(iv.mul(ca, f1_b[k]), iv.mul(sa, f2_b[k])) for k in range(3))
                # Direct exact support h_{K_Q}(w) over all exactly feasible vertices (ZERO clamping error — R17-M1 fix!)
                return h_exact_iv(w_iv)

            h1_iv = edge_h_iv(self.ea, a_q)
            h2_iv = edge_h_iv(self.eb, p_q)
            su_iv = iv.sqrt_nonneg(iv.frac(F(1) + ua_q * ua_q + ub_q * ub_q))
            r_iv = iv.mul(iv.add(h1_iv, h2_iv), su_iv)

            r_min_iv = iv.frac(BINARY64_MIN_NORMAL_Q)
            r_max_iv = iv.frac(BINARY64_MAX_FINITE_Q)
            if r_iv[0] > r_max_iv[1] or r_iv[1] < r_min_iv[0]:
                raise AssertionError("GENERAL COLLAR VERIFY FAIL: EE eval physical radius outside binary64 normal finite range")
            if r_iv[0] >= r_min_iv[1] and r_iv[1] <= r_max_iv[0]:
                f_lo, f_hi = float(r_iv[0]), float(r_iv[1])
                if math.isfinite(f_lo) and f_lo == f_hi:
                    return f_lo
        raise AssertionError("GENERAL COLLAR VERIFY FAIL: EE eval physical radius indeterminate at 6400-digit rigorous enclosure")

    def eval(self, ua, ub, alpha, theta, phi):
        u, R, r_n = self.eval_norm(ua, ub, alpha, theta, phi)
        r = r_n * self.poly.scale
        if (not math.isfinite(r)) or r >= 1e300 or r <= 1e-300 or self.poly.scale <= 1e-295:
            r = self._eval_phys_radius_hi(ua, ub, alpha, phi)
            # Reconcile returned binary64 pose (u, R) representability against exact physical contact radius (R18-M1 fix!)
            q_pose = self.poly._contact_radius_phys_exact_q(u, R)
            if q_pose is not None and q_pose > 0:
                if not (BINARY64_MIN_NORMAL_Q <= q_pose <= BINARY64_MAX_FINITE_Q):
                    raise AssertionError(
                        f"GENERAL COLLAR VERIFY FAIL: EE eval returned binary64 pose contact radius "
                        f"{_safe_short_repr(q_pose)} outside binary64 normal finite range"
                    )
            else:
                with decimal.localcontext(DEC_CTX):
                    rc_d = DEC_CTX.multiply(self.poly._contact_radius_dec_norm_decimal(u, R), self.poly.scale_dec)
                rc_f = float(rc_d)
                req(math.isfinite(rc_f) and rc_f >= sys.float_info.min, "EE eval returned binary64 pose contact radius outside binary64 normal finite range")
        req(math.isfinite(r) and r >= sys.float_info.min, "EE eval physical radius")
        return u, R, r

    def try_map(self, u, R, a_idx, b_idx, w_act, rc_norm_ref):
        Jz = ((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0))
        candidates = [
            (u, R, a_idx, b_idx, w_act),
            (vscale(-1.0, mtv(R, u)), mT(R), b_idx, a_idx, vscale(-1.0, mtv(R, w_act))),
        ]
        best = None

        for u_cur, R_cur, ai, bi, w_cur in candidates:
            g1_cands = [self.poly.G[idx] for idx in range(len(self.poly.G)) if self.poly.e_perms[idx][ai] == self.ea_rep]
            g2_cands = [self.poly.G[idx] for idx in range(len(self.poly.G)) if self.poly.e_perms[idx][bi] == self.eb_rep]
            if not g1_cands or not g2_cands:
                continue
            base = None
            for g1 in g1_cands:
                d1 = mdet(g1)
                for g2 in g2_cands:
                    if d1 * mdet(g2) > 0:
                        base = (g1, g2)
                        break
                if base is not None:
                    break
            if base is None:
                continue
            g1_0, g2_0 = base
            u0 = mv(g1_0, u_cur)
            R0 = mm(g1_0, mm(R_cur, mT(g2_0)))
            w0 = mv(g1_0, w_cur)

            for s1 in self.stab_a:
                d1 = mdet(s1)
                wc = mv(s1, w0)
                ca = dot(wc, self.ea["f1_bis"])
                sa = -dot(wc, self.ea["f2"])
                alpha = math.atan2(sa, ca)
                if alpha < self.alpha_min - 1e-11 or alpha > self.alpha_half_a + 1e-11:
                    continue
                for s2 in self.stab_b:
                    if d1 * mdet(s2) < 0:
                        continue
                    Rc = mm(s1, mm(R0, mT(s2)))
                    w2c = vscale(-1.0, mtv(Rc, wc))
                    cp = dot(w2c, self.eb["f1_bis"])
                    sp = -dot(w2c, self.eb["f2"])
                    phi = math.atan2(sp, cp)
                    if phi < self.phi_min - 1e-11 or phi > self.alpha_half_b + 1e-11:
                        continue
                    if self.use_alpha_le_phi and alpha > phi + 1e-11:
                        continue
                    M_th = mm(rot_x(-alpha), mm(mT(self.Ba), mm(Rc, mm(self.Bb, mm(rot_x(phi), Jz)))))
                    theta = math.atan2(M_th[1][0], M_th[0][0])
                    if theta < self.theta_min - 1e-11 or theta > self.theta_max + 1e-11:
                        continue
                    uc = mv(s1, u0)
                    den = dot(uc, wc)
                    if den <= 1e-12:
                        continue
                    b2 = vadd(vscale(math.sin(alpha), self.ea["f1_bis"]), vscale(math.cos(alpha), self.ea["f2"]))
                    ua = dot(uc, self.ea["dir"]) / den
                    ub = dot(uc, b2) / den
                    r2u = ua * ua + ub * ub
                    if r2u <= self.poly.rho2_disk + self.poly.rho2_tol:
                        ua_c, ub_c = ua, ub
                        if r2u > self.poly.rho2_disk and self.poly.rho2_disk > 0.0:
                            sc_d = math.sqrt(self.poly.rho2_disk / r2u)
                            ua_c *= sc_d; ub_c *= sc_d
                        ua_c, ub_c = _clamp_to_exact_disk(ua_c, ub_c, self.poly.rho2_bound_q)
                        a_c = max(self.alpha_min, min(self.alpha_half_a, alpha))
                        p_c = max(self.phi_min, min(self.alpha_half_b, phi))
                        if self.use_alpha_le_phi and a_c > p_c:
                            mid_ap = 0.5 * (a_c + p_c)
                            a_c = p_c = mid_ap
                        th_c = max(self.theta_min, min(self.theta_max, theta))
                        u_rec, R_rec, r_rec_norm = self.eval_norm(ua_c, ub_c, a_c, th_c, p_c)
                        du = vnorm(vsub(u_rec, uc))
                        dR = mnorm_diff(R_rec, Rc)
                        dr_rel = abs(r_rec_norm - rc_norm_ref) / max(1.0, rc_norm_ref)
                        req_finite(du, "EE du")
                        req_finite(dR, "EE dR")
                        req_finite(dr_rel, "EE dr_rel")
                        cand = (True, du, dR, dr_rel, r2u)
                        if best is None or (du + dR + dr_rel) < (best[1] + best[2] + best[3]):
                            best = cand
                            if du + dR + dr_rel < 1e-13:
                                return best
        return best


# =============================================================================
# 4. Construct the 6 Canonical Polytopes + 8 Adversarial Regression Solids
# =============================================================================
def build_Oh():
    grp = []
    for perm in itertools.permutations((0, 1, 2)):
        for signs in itertools.product((-1.0, 1.0), repeat=3):
            M = [[0.0, 0.0, 0.0] for _ in range(3)]
            for i in range(3):
                M[i][perm[i]] = signs[i]
            grp.append(tuple(tuple(r) for r in M))
    req(len(grp) == 48, "|O_h| != 48")
    return grp


def build_Ih():
    s5 = math.sqrt(5.0)
    phi = 0.5 * (1.0 + s5)
    L = math.sqrt(1.0 + phi * phi)
    ax = (0.0, 1.0 / L, phi / L)
    r_x = ((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))
    cyc = ((0.0, 1.0, 0.0), (0.0, 0.0, 1.0), (1.0, 0.0, 0.0))
    inv = ((-1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0))
    rot5 = rot_axis(ax, 2.0 * math.pi / 5.0)
    return generate_group([r_x, cyc, rot5, inv], 120)


def build_Td():
    grp = []
    for perm in itertools.permutations((0, 1, 2)):
        for signs in itertools.product((-1.0, 1.0), repeat=3):
            if signs[0] * signs[1] * signs[2] > 0:
                M = [[0.0, 0.0, 0.0] for _ in range(3)]
                for i in range(3):
                    M[i][perm[i]] = signs[i]
                grp.append(tuple(tuple(r) for r in M))
    req(len(grp) == 24, "|T_d| != 24")
    return grp


def build_D2_chiral():
    return [
        ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
        ((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0)),
        ((-1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, -1.0)),
        ((-1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, 1.0)),
    ]


def tetrahedron_facets_from_vertices(verts):
    req(len(verts) == 4, "Need 4 vertices")
    facets = []
    for skip in range(4):
        tri = [verts[i] for i in range(4) if i != skip]
        opp = verts[skip]
        n = vunit(cross(vsub(tri[1], tri[0]), vsub(tri[2], tri[0])))
        b = dot(n, tri[0])
        if b < 0.0:
            n = vscale(-1.0, n)
            b = -b
        req(b > 1e-12 and dot(n, opp) < b - 1e-12, "Origin not strictly inside tetrahedron")
        facets.append((n, b))
    return facets


def make_canonical_polytopes():
    Oh = build_Oh()
    Ih = build_Ih()
    Td = build_Td()

    inv_s3 = 1.0 / math.sqrt(3.0)
    oct_facets = [((sx * inv_s3, sy * inv_s3, sz * inv_s3), inv_s3)
                  for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    P_oct = Polytope3D("1. Regular Octahedron (O_h)", oct_facets, Oh, (1, 1))

    s5 = math.sqrt(5.0)
    phi = 0.5 * (1.0 + s5)
    L = math.sqrt(1.0 + phi * phi)
    m6 = [
        (0.0, -1.0 / L, -phi / L), (-1.0 / L, -phi / L, 0.0), (-phi / L, 0.0, -1.0 / L),
        (0.0, -1.0 / L, phi / L), (-1.0 / L, phi / L, 0.0), (phi / L, 0.0, -1.0 / L),
    ]
    dod_facets = [(m, 1.0) for m in m6] + [(vscale(-1.0, m), 1.0) for m in m6]
    P_dod = Polytope3D("2. Regular Dodecahedron (I_h)", dod_facets, Ih, (1, 1))

    ico_normals = [vunit(v) for v in P_dod.vertices]
    ico_facets = [(n, 1.0) for n in ico_normals]
    P_ico = Polytope3D("3. Regular Icosahedron (I_h)", ico_facets, Ih, (1, 1))

    cuboct_facets = [
        ((1.0, 0.0, 0.0), 1.0), ((-1.0, 0.0, 0.0), 1.0),
        ((0.0, 1.0, 0.0), 1.0), ((0.0, -1.0, 0.0), 1.0),
        ((0.0, 0.0, 1.0), 1.0), ((0.0, 0.0, -1.0), 1.0),
    ] + [((sx * inv_s3, sy * inv_s3, sz * inv_s3), 2.0 * inv_s3)
         for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    P_cuboct = Polytope3D("4. Regular Cuboctahedron (O_h)", cuboct_facets, Oh, (2, 1))

    cube_facets = [
        ((1.0, 0.0, 0.0), 1.0), ((-1.0, 0.0, 0.0), 1.0),
        ((0.0, 1.0, 0.0), 1.0), ((0.0, -1.0, 0.0), 1.0),
        ((0.0, 0.0, 1.0), 1.0), ((0.0, 0.0, -1.0), 1.0),
    ]
    P_cube = Polytope3D("5. Aligned / Degenerate Cube (O_h)", cube_facets, Oh, (1, 1))

    tet_facets = [
        ((-inv_s3, -inv_s3, -inv_s3), inv_s3),
        ((-inv_s3, inv_s3, inv_s3), inv_s3),
        ((inv_s3, -inv_s3, inv_s3), inv_s3),
        ((inv_s3, inv_s3, -inv_s3), inv_s3),
    ]
    P_tet = Polytope3D("6. [Non-CS] Regular Tetrahedron (T_d)", tet_facets, Td, (1, 1))

    return [P_oct, P_dod, P_ico, P_cuboct, P_cube, P_tet]


def make_regression_polytopes():
    Oh = build_Oh()
    D2 = build_D2_chiral()

    r1_facets = tetrahedron_facets_from_vertices([(1.0, 2.0, 2.0), (3.0, 2.0, 2.0), (-5.0, -6.0, 2.0), (0.0, 0.0, -1.0)])
    P_r1 = Polytope3D("R1. Asymmetric Tet (|G|=1, v_hat not in N_K)", r1_facets, [I3], (16, 21))

    r2_facets = tetrahedron_facets_from_vertices([(0.0, 0.0, 1.0), (1.0, 0.0, 1.0), (0.0, 2.0, 1.0), (-1.0, -1.0, -3.0)])
    P_r2 = Polytope3D("R2. Parallel-Normal Tet (|G|=1, n_f || v_hat)", r2_facets, [I3], (16, 21))

    r3_verts = [(1.0, 2.0, 3.0), (1.0, -2.0, -3.0), (-1.0, 2.0, -3.0), (-1.0, -2.0, 3.0)]
    r3_facets = tetrahedron_facets_from_vertices(r3_verts)
    P_r3 = Polytope3D("R3. Chiral Disphenoid (G=D_2, no reflections)", r3_facets, D2, (1, 6))

    base_cube = [
        ((1.0, 0.0, 0.0), 1.0), ((-1.0, 0.0, 0.0), 1.0),
        ((0.0, 1.0, 0.0), 1.0), ((0.0, -1.0, 0.0), 1.0),
        ((0.0, 0.0, 1.0), 1.0), ((0.0, 0.0, -1.0), 1.0),
    ]
    P_r4 = Polytope3D("R4. Scale-Invariance Cube (scale=1e-8)", [(n, b * 1e-8) for n, b in base_cube], Oh, (1, 1))
    P_r5 = Polytope3D("R5. Scale-Invariance Cube (scale=1e+6)", [(n, b * 1e6) for n, b in base_cube], Oh, (1, 1))

    nonunit_cube = [((2.0 * n[0], 2.0 * n[1], 2.0 * n[2]), 2.0 * b) for n, b in base_cube]
    P_r6 = Polytope3D("R6. Non-Unit H-Rep Cube (+/-2 x_i <= 2)", nonunit_cube, Oh, (1, 1))

    a_eps = 1.5e-6
    r7_facets = [
        ((1.0, a_eps, 0.0), 1.0),
        ((1.0, -a_eps, 0.0), 1.0),
        ((-1.0, 0.0, 0.0), 1.0),
        ((0.0, 1.0, 0.0), 1.0),
        ((0.0, -1.0, 0.0), 0.92),
        ((0.0, 0.0, 1.0), 1.0),
        ((0.0, 0.0, -1.0), 0.94),
    ]
    P_r7 = Polytope3D("R7. Near-Coplanar 7-Facet Polytope (420 exact subcones)", r7_facets, [I3], (70, 120))

    # R8: Short-edge corner-truncated cube (physical edge ~4.17e-6, normalized ~2.49e-6) — stress test below 1e-5 (M5/m1)
    r8_facets = base_cube + [((2.0, 3.0, 4.0), 9.0 - 1e-5)]
    P_r8 = Polytope3D("R8. Corner-Truncated Cube (phys edge ~4.17e-6, norm ~2.49e-6)", r8_facets, [I3], (70, 120))

    return [P_r1, P_r2, P_r3, P_r4, P_r5, P_r6, P_r7, P_r8]


def run_targeted_adversarial_regressions(canon_polys, reg_polys):
    """Explicit unit regressions for B5, B6, B7/M7, B8, M5 (R8 short-edge cut cube)."""
    P_r6 = reg_polys[5]
    req(abs(P_r6.r_in - 1.0) < 1e-14, f"B5 regression fail: R6 r_in={P_r6.r_in} != 1.0")
    rc_r6, bt_r6, _ = P_r6.contact_radius_and_facet((1.0, 0.0, 0.0), I3)
    req(abs(rc_r6 - 2.0) < 1e-14 and bt_r6 in ("FV", "VF"), f"B5 regression fail: R6 rc={rc_r6}")

    P_r7 = reg_polys[6]
    fv_r7 = [GeneralFVChart(P_r7, fi, vi) for fi, vi in P_r7.fv_chart_reps]
    tot_sub = sum(len(ch.subcones) for ch in fv_r7)
    req(tot_sub == 420, f"B6 regression fail: R7 retained {tot_sub} subcones != 420")
    a_eps = 1.5e-6
    n_p = vunit((1.0, a_eps, 0.0))
    n_m = vunit((1.0, -a_eps, 0.0))
    e3 = (0.0, 0.0, 1.0)
    c_v = vunit(vadd(n_p, vadd(n_m, e3)))
    m_v = vunit(vadd(n_p, e3))
    w2 = vunit(vadd(c_v, vadd(e3, m_v)))
    R_b6 = mT(orthonormal_frame_from_first(w2))
    v_tgt = (1.0, 0.0, 1.0)
    y_b6 = vsub((-1.0, 0.0, 0.0), mv(R_b6, v_tgt))
    u_b6 = vunit(y_b6)
    rc_b6, bt_b6, bd_b6 = P_r7.contact_radius_and_facet_norm(u_b6, R_b6)
    req(bt_b6 == "FV", f"B6 regression fail: expected FV, got {bt_b6}")
    mapped_b6 = [m for m in (ch.try_map(u_b6, R_b6, bd_b6[0], rc_b6) for ch in fv_r7) if m is not None]
    req(len(mapped_b6) >= 1 and mapped_b6[0][3] < 1e-13, "B6 regression fail: narrow-cone contact pose not mapped!")

    # B7/M7 checks: physical overflow at 1.1e308 (R_out=inf), 6e307 (r_c=inf), NaN twist, and row-scaling 1e-15/1e155
    Oh = build_Oh()
    base_cube = [
        ((1.0, 0.0, 0.0), 1.0), ((-1.0, 0.0, 0.0), 1.0),
        ((0.0, 1.0, 0.0), 1.0), ((0.0, -1.0, 0.0), 1.0),
        ((0.0, 0.0, 1.0), 1.0), ((0.0, 0.0, -1.0), 1.0),
    ]
    threw_11e308 = False
    try:
        Polytope3D("OverflowCube", [(n, b * 1.1e308) for n, b in base_cube], Oh, (1, 1))
    except AssertionError:
        threw_11e308 = True
    req(threw_11e308, "M7 regression fail: 1.1e308 cube with R_out=inf was not rejected!")

    P_huge = Polytope3D("HugeCube", [(n, b * 6e307) for n, b in base_cube], Oh, (1, 1))
    threw_6e307 = False
    try:
        P_huge.contact_radius_and_facet(vunit((1.0, 1.0, 1.0)), I3)
    except AssertionError:
        threw_6e307 = True
    req(threw_6e307, "B7 regression fail: infinite physical contact radius was not rejected!")

    # Overflow/underflow-safe row scaling (1e-15 and 1e155) must recover exact unit cube
    for sc in (1e-15, 1e155):
        P_sc = Polytope3D("ScaledRowCube", [(vscale(sc, n), b * sc) for n, b in base_cube], Oh, (1, 1))
        req(abs(P_sc.r_in - 1.0) < 1e-14, f"M7 row-scaling fail at {sc}")

    # NaN twist in chart eval and infinite u in contact_radius must be rejected
    P_cube = canon_polys[4]
    ch_ee_cube = GeneralEEChart(P_cube, *P_cube.ee_chart_reps[0])
    threw_nan = False
    try:
        ch_ee_cube.eval_norm(0.0, 0.0, 0.0, float("nan"), 0.0)
    except AssertionError:
        threw_nan = True
    req(threw_nan, "M7 regression fail: NaN twist was not rejected!")

    # B1 regression: exact shared-exponent H-rep normalization on octahedron at 2^-1074 and 1.1e308,
    # AND explicit rejection of subnormal-sized physical polytope [(n, 2*2^-1074)]!
    oct_base = [((s1, s2, s3), 1.0) for s1 in (-1.0, 1.0) for s2 in (-1.0, 1.0) for s3 in (-1.0, 1.0)]
    for alpha in (math.ldexp(1.0, -1074), 1.1e308):
        P_oct_s = Polytope3D(
            f"OctAlpha({alpha:.2e})",
            [(vscale(alpha, n), alpha * b) for n, b in oct_base],
            Oh,
            (1, 1),
        )
        req(abs(P_oct_s.r_in - 1.0 / math.sqrt(3.0)) < 1e-14,
            f"B1 regression fail at alpha={alpha}: r_in={P_oct_s.r_in}")
        rc_s, _, _ = P_oct_s.contact_radius_and_facet((1.0, 0.0, 0.0), I3)
        req(abs(rc_s - 2.0) < 1e-14, f"B1 regression fail at alpha={alpha}: rc={rc_s}")

    d_sub = math.ldexp(1.0, -1074)
    threw_sub = False
    try:
        Polytope3D("SubnormalOct", [(n, 2.0 * d_sub) for n, _ in oct_base], Oh, (1, 1))
    except AssertionError:
        threw_sub = True
    req(threw_sub, "B1 regression fail: subnormal physical octahedron [(n, 2*2^-1074)] was not rejected!")

    # M1 regression: outward-rounded rho2_disk must strictly enclose exact rho^2 on cube, oct, cuboct!
    req(canon_polys[0].rho2_disk >= 2.0, f"M1 regression fail: Oct rho2_disk={canon_polys[0].rho2_disk} < 2")
    req(canon_polys[3].rho2_disk >= 1.0, f"M1 regression fail: Cuboct rho2_disk={canon_polys[3].rho2_disk} < 1")
    req(canon_polys[4].rho2_disk >= 2.0, f"M1 regression fail: Cube rho2_disk={canon_polys[4].rho2_disk} < 2")

    # B2 & m1 regressions: high-aspect-ratio thin boxes (1e-4, 1/1030) AND stretched tetrahedron (m=1024)
    G_box16 = [
        g for g in Oh
        if abs(g[0][0]) > 0.5 and abs(g[0][1]) < 0.5 and abs(g[0][2]) < 0.5
    ]
    req(len(G_box16) == 16, f"Expected 16 symmetries for square prism, got {len(G_box16)}")
    for hw in (1e-4, 1.0 / 1030.0):
        box_facets = [
            ((1.0, 0.0, 0.0), hw), ((-1.0, 0.0, 0.0), hw),
            ((0.0, 1.0, 0.0), 1.0), ((0.0, -1.0, 0.0), 1.0),
            ((0.0, 0.0, 1.0), 1.0), ((0.0, 0.0, -1.0), 1.0),
        ]
        P_box = Polytope3D(f"ThinBox({hw:.4g})", box_facets, G_box16, (2, 3))
        verify_polytope(P_box, random.Random(1), 5, 5, quiet=True)

    m_str = 1024.0
    H_str = [
        ((-1.0, -m_str, -m_str), m_str),
        ((-1.0,  m_str,  m_str), m_str),
        (( 1.0, -m_str,  m_str), m_str),
        (( 1.0,  m_str, -m_str), m_str),
    ]
    G_str = [g for g in build_Td() if abs(g[0][0]) > 0.5]
    P_str = Polytope3D("StretchedTet(1024)", H_str, G_str, (1, 4))
    verify_polytope(P_str, random.Random(1), 5, 5, quiet=True)

    # B3 & M1 regressions: exact rational/Decimal seam checks BEFORE float conversion
    P_cube = canon_polys[4]
    verify_polytope(P_cube, random.Random(1), 1, 1, F(1, 8), F(1, 4), 2.25, quiet=True)
    verify_polytope(P_cube, random.Random(1), 1, 1, F(1, 8), F(1, 8) + F(1, 2**60), F(9, 4), quiet=True)
    for bad_eps, bad_tau, bad_rb in (
        (F(1, 8), float("inf"), 2.0),
        (F(1, 8), F(1, 4), float("-inf")),
        (F(-1, 4), 0.0, 1.0),
        (F(1, 8), F(1, 8), 2.0),
        (F(1, 8), F(1, 4), 0.0),
        (F(1, 8), F(1, 4), decimal.Decimal("2.25000000000000001")),
    ):
        threw_seam = False
        try:
            verify_polytope(P_cube, random.Random(1), 1, 1, bad_eps, bad_tau, bad_rb, quiet=True)
        except (AssertionError, ValueError, OverflowError):
            threw_seam = True
        req(threw_seam, f"B3/M1 regression fail: invalid seam ({bad_eps}, {bad_tau}, {bad_rb}) was accepted!")

    # B8 check on unit cube: u=(0,1,1)/sqrt(2), small twist theta in {1e-3, 1e-8, 1e-11, 4e-12, 1e-12}
    u_b8 = vunit((0.0, 1.0, 1.0))
    exact_rc = 2.0 * math.sqrt(2.0)
    for th in (1e-3, 1e-8, 1e-11, 4e-12, 1e-12):
        R_b8 = rot_axis(u_b8, th)
        rc_b8, bt_b8, _ = P_cube.contact_radius_and_facet_norm(u_b8, R_b8)
        req(bt_b8 == "EE" and abs(rc_b8 - exact_rc) < 1e-14,
            f"B8 regression fail at theta={th}: got {bt_b8}, err={abs(rc_b8 - exact_rc)}")

    # B2/B3/B4 Round-6 regressions: exact rational seams K_3/K_10, rotated stretched tets m=512 & m=1024, rotated thin box Q/84!
    # 1. Exact rational seam equality & rejection on K_k = {|k*x|<=1, |y|<=1, |z|<=1} (B1)
    K3 = Polytope3D(
        "BoxK3",
        [((3, 0, 0), 1), ((-3, 0, 0), 1), ((0, 1, 0), 1), ((0, -1, 0), 1), ((0, 0, 1), 1), ((0, 0, -1), 1)],
        G_box16,
        (2, 3),
    )
    verify_polytope(K3, random.Random(1), 1, 1, F(1, 8), F(1, 4), F(3, 4), quiet=True)
    K10 = Polytope3D(
        "BoxK10",
        [((10, 0, 0), 1), ((-10, 0, 0), 1), ((0, 1, 0), 1), ((0, -1, 0), 1), ((0, 0, 1), 1), ((0, 0, -1), 1)],
        G_box16,
        (2, 3),
    )
    threw_k10 = False
    try:
        verify_polytope(K10, random.Random(1), 1, 1, F(1, 8), F(1, 4), decimal.Decimal("0.22500000000000001"), quiet=True)
    except AssertionError:
        threw_k10 = True
    req(threw_k10, "B1(R6) regression fail: K_10 accepted invalid Decimal('0.22500000000000001')!")

    # 2. Rotated stretched tet m=512 (exact outward rho2_disk >= 2*m^2 + 4 + 2/m^2 — B2)
    Q512 = ((1, 2, 2), (2, 1, -2), (-2, 2, -1))
    R512 = tuple(tuple(c / 3.0 for c in row) for row in Q512)
    m512 = 512
    H512 = [
        (tuple(sum(Q512[r][c] * v[c] for c in range(3)) for r in range(3)), 3 * m512)
        for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)
        if i * j * k == -1
        for v in ((i, m512 * j, m512 * k),)
    ]
    G_rot512 = [mm(R512, mm(g, mT(R512))) for g in G_str]
    P_rot512 = Polytope3D("RotStretchedTet(512)", H512, G_rot512, (1, 4))
    exact_rho2_512 = F(2 * m512 * m512 + 4) + F(2, m512 * m512)
    req(F(P_rot512.rho2_disk) >= exact_rho2_512,
        f"B2(R6) regression fail: rho2_disk={P_rot512.rho2_disk} < exact {float(exact_rho2_512)}")
    verify_polytope(P_rot512, random.Random(1), 5, 5, quiet=True)

    # 3. Rotated stretched tet m=1024 (cancellation-free support — B3)
    Q1024 = ((-20, 4, 22), (20, -10, 20), (10, 28, 4))
    R1024 = tuple(tuple(c / 30.0 for c in row) for row in Q1024)
    m1024 = 1024
    H1024 = [
        (tuple(sum(Q1024[r][c] * v[c] for c in range(3)) for r in range(3)), 30 * m1024)
        for i in (-1, 1) for j in (-1, 1) for k in (-1, 1)
        if i * j * k == -1
        for v in ((i, m1024 * j, m1024 * k),)
    ]
    G_rot1024 = [mm(R1024, mm(g, mT(R1024))) for g in G_str]
    P_rot1024 = Polytope3D("RotStretchedTet(1024)", H1024, G_rot1024, (1, 4))
    verify_polytope(P_rot1024, random.Random(1), 5, 5, quiet=True)

    # 4. Rotated thin box Q/84 (conditioning-derived tangent-disk bound — B4)
    Q84 = ((-64, 16, 52), (44, -32, 64), (32, 76, 16))
    R84 = tuple(tuple(c / 84.0 for c in row) for row in Q84)
    H_rbox = [
        (tuple(10000 * Q84[r][0] for r in range(3)), 84),
        (tuple(-10000 * Q84[r][0] for r in range(3)), 84),
        (tuple(Q84[r][1] for r in range(3)), 84),
        (tuple(-Q84[r][1] for r in range(3)), 84),
        (tuple(Q84[r][2] for r in range(3)), 84),
        (tuple(-Q84[r][2] for r in range(3)), 84),
    ]
    G_rbox = [mm(R84, mm(g, mT(R84))) for g in G_box16]
    P_rbox = Polytope3D("RotThinBox(1e-4)", H_rbox, G_rbox, (2, 3))
    verify_polytope(P_rbox, random.Random(1), 5, 5, quiet=True)

    # B4(R7) regression: exact rational extreme-scale cube n = +-t e_i, b = 3t/2 with t = Fraction(1, 2^1074)
    t_ex = F(1, 1 << 1074)
    H_exact_cube = [
        ((t_ex, F(0), F(0)), F(3, 2) * t_ex), ((-t_ex, F(0), F(0)), F(3, 2) * t_ex),
        ((F(0), t_ex, F(0)), F(3, 2) * t_ex), ((F(0), -t_ex, F(0)), F(3, 2) * t_ex),
        ((F(0), F(0), t_ex), F(3, 2) * t_ex), ((F(0), F(0), -t_ex), F(3, 2) * t_ex),
    ]
    P_ex_cube = Polytope3D("ExactFractionSubnormalScaledCube([-1.5,1.5]^3)", H_exact_cube, Oh, (1, 1))
    req(abs(P_ex_cube.r_in - 1.5) < 1e-14 and P_ex_cube.exact_rational_geometry and P_ex_cube.r_in2_q == F(9, 4),
        f"B4(R7) regression fail: exact subnormal-scaled cube gave r_in={P_ex_cube.r_in}")
    verify_polytope(P_ex_cube, random.Random(1), 5, 5, quiet=True)

    # B3(R8) regressions: exact huge row multipliers Fraction(11*10^307), Decimal('1e309'), and 5000-digit Fractions!
    p_r6 = reg_polys[5]
    for label_huge, t_huge in (
        ("ExactHugeR6(11e307)", F(11 * 10**307)),
        ("ExactDecimalR6(1e309)", decimal.Decimal("1e309")),
        ("Exact5000DigitR6", F(10**5000 + 1, 10**5000) * F(10**5000)),
    ):
        if isinstance(t_huge, decimal.Decimal):
            H_huge = [
                (tuple(t_huge * decimal.Decimal(c.numerator) / decimal.Decimal(c.denominator) for c in nq),
                 t_huge * decimal.Decimal(bq.numerator) / decimal.Decimal(bq.denominator))
                for nq, bq in p_r6.facets_exact_q
            ]
        else:
            H_huge = [(tuple(t_huge * c for c in nq), t_huge * bq) for nq, bq in p_r6.facets_exact_q]
        P_huge = Polytope3D(label_huge, H_huge, p_r6.G, p_r6.expected_charts)
        req(
            abs(P_huge.r_in - 1.0) < 1e-14
            and abs(P_huge.R_out - math.sqrt(3.0)) < 1e-14
            and P_huge.exact_rational_geometry
            and P_huge.r_in2_q == F(1)
            and P_huge.rho2_disk == 2.0,
            f"B3(R8) regression fail for {label_huge}: r_in={P_huge.r_in}, rho2={P_huge.rho2_disk}",
        )
        verify_polytope(P_huge, random.Random(1), 5, 5, quiet=True)

    # M4(R9) regression: caller ambient Decimal context (prec=8, prec=4, ROUND_DOWN) MUST NOT corrupt 60-digit Decimal!
    p_oct = canon_polys[0]
    for amb_prec, amb_rnd in ((8, decimal.ROUND_HALF_EVEN), (4, decimal.ROUND_DOWN)):
        with decimal.localcontext() as ctx:
            ctx.prec = amb_prec
            ctx.rounding = amb_rnd
            q_oct = Polytope3D(f"AmbientDecOct(p={amb_prec})", p_oct.facets_exact_q, p_oct.G, p_oct.expected_charts)
            verify_polytope(q_oct, random.Random(1), 5, 5, quiet=True)

    # M5(R9) regression: overflowing / underflowing empirical seam parameters MUST BE REJECTED!
    for bad_e, bad_t, bad_r in (
        (decimal.Decimal("1e308"), decimal.Decimal("1.1e308"), F(1)),
        (decimal.Decimal("1e-400"), decimal.Decimal("2e-400"), decimal.Decimal("1e-400")),
    ):
        threw_m5 = False
        try:
            verify_polytope(P_cube, random.Random(1), 1, 1, bad_e, bad_t, bad_r, quiet=True)
        except (AssertionError, OverflowError, ValueError):
            threw_m5 = True
        req(threw_m5, f"M5(R9) regression fail: overflowing/underflowing seam ({bad_e}, {bad_t}, {bad_r}) accepted!")

    # m1(R9) & m2(R9) regressions: 5000+ digit rho2_bound_q box & exact _frac_to_dec60 rounding/exponents
    hw_x = F(6, 5) + F(1, 10**2500)
    H_m1 = [
        ((1, 0, 0), hw_x), ((-1, 0, 0), hw_x),
        ((0, 1, 0), 1), ((0, -1, 0), 1),
        ((0, 0, 1), 1), ((0, 0, -1), 1),
    ]
    P_m1 = Polytope3D("HighPrecBox(10^-2500)", H_m1, [I3], (48, 78))
    req(F(P_m1.rho2_disk) >= P_m1.rho2_bound_q, "m1(R9) regression fail: rho2_disk underestimated rho2_bound_q")
    d_round_test = _frac_to_dec60(F(1) + F(5, 10**60) + F(1, 10**100))
    req(d_round_test == decimal.Decimal("1." + "0" * 58 + "1"), f"m2(R9) rounding fail: got {d_round_test}")
    req(_frac_to_dec60(F(1 << 4001)).is_finite() and _frac_to_dec60(F(1, 1 << 4001)) > 0, "m2(R9) 2^+-4001 fail")

    # M2(R10) regression: mathematically valid exact rational tight seam on K3 at eps = 10^-16 and 10^-20 MUST PASS!
    for eps_tight in (F(1, 10**16), F(1, 10**20)):
        verify_polytope(K3, random.Random(1), 1, 1, eps_tight, F(5, 4) * eps_tight, F(2, 3) * (F(1) + eps_tight), quiet=True)

    # m3(R10) + MAJOR 2(R11) regression: strict closed parameter-domain guards reject both large and near-boundary violations!
    ee_cube = GeneralEEChart(P_cube, 0, 0)
    fv_cube = GeneralFVChart(P_cube, *P_cube.fv_chart_reps[0])
    hw_b2 = F(1, 1000)
    H_b2 = [(tuple(s if j == i else 0 for j in range(3)), hw_b2 if i == 0 else 1) for i in range(3) for s in (1, -1)]
    P_b2 = Polytope3D("ThinBoxM2", H_b2, [I3], (48, 78))
    fv_b2 = GeneralFVChart(P_b2, 0, 0)
    ee_b2 = GeneralEEChart(P_b2, 0, 1)
    for bad_call in (
        lambda: ee_cube.eval_norm(0.0, 0.0, math.pi / 2.0, 0.0, math.pi / 2.0),
        lambda: fv_cube.eval_norm(0, 0.0, 0.0, 2.0, 0.0, 0.0),
        lambda: fv_b2.eval_norm(0, 0.0, -707.0, 0.0, 1.0 + 9e-13, 0.0),
        lambda: ee_b2.eval_norm(500.0, 500.0, math.pi / 4.0, 0.0, -math.pi / 4.0 - 9e-13),
    ):
        threw_dom = False
        try:
            bad_call()
        except AssertionError:
            threw_dom = True
        req(threw_dom, "MAJOR 2(R11)/m3(R10) regression fail: out-of-domain chart eval_norm call was accepted!")

    # MAJOR 1(R11) regression: rotated shallow 4-sided roof (h=50000, Q/45) MUST achieve 0 uncovered contacts!
    Q_rf = ((19, 8, 40), (40, 5, -20), (-8, 44, -5))
    M_rf = tuple(tuple(F(x, 45) for x in row) for row in Q_rf)
    h_rf = 50000
    rows_rf = [((-1, 0, 0), 1)]
    rows_rf += [(n, h_rf) for n in ((h_rf, 1, 0), (h_rf, -1, 0), (h_rf, 0, 1), (h_rf, 0, -1))]
    rows_rf += [(n, 1) for n in ((0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1))]
    P_rf = Polytope3D(
        "RotShallowRoof(50000)",
        [(tuple(sum(M_rf[r][c] * n[c] for c in range(3)) for r in range(3)), b) for n, b in rows_rf],
        [I3],
        (81, 136),
    )
    verify_polytope(P_rf, random.Random(1), 1, 1, quiet=True)

    # MINOR 5(R11) regression: DefaultContext Inexact trap MUST NOT break DEC_CTX!
    old_inexact = decimal.DefaultContext.traps[decimal.Inexact]
    try:
        decimal.DefaultContext.traps[decimal.Inexact] = True
        normalize_halfspace_exact((1, 1, 1), 1, "InexactTrapTest")
    finally:
        decimal.DefaultContext.traps[decimal.Inexact] = old_inexact

    # MINOR 6(R11) regression: public contact-radius routines MUST reject non-SO(3) matrices like 0!
    Z0 = ((0.0, 0.0, 0.0), (0.0, 0.0, 0.0), (0.0, 0.0, 0.0))
    for bad_rc_call in (
        lambda: P_cube.contact_radius_and_facet_norm((1.0, 0.0, 0.0), Z0),
        lambda: P_cube.contact_radius_dec_norm((1.0, 0.0, 0.0), Z0),
    ):
        threw_so3 = False
        try:
            bad_rc_call()
        except AssertionError:
            threw_so3 = True
        req(threw_so3, "MINOR 6(R11) regression fail: zero matrix accepted as SO(3) rotation!")

    # M4(R12) + M2(R13) regressions: finite physical octahedron at sys.float_info.max and half-max MUST produce
    # finite physical vertices, finite h_K(e1)=M, and finite contact_radius_and_facet(e1, I)=M without spurious overflow!
    M_max = F(sys.float_info.max)
    k_m4 = F(26, 25)
    H_m4 = [((x, k_m4 * y, k_m4 * z), M_max) for x, y, z in itertools.product((-1, 1), repeat=3)]
    P_m4 = Polytope3D("FiniteMaxOct", H_m4, [I3], (48, 78))
    req(all(all(math.isfinite(c) for c in v) for v in P_m4.vertices), "M4(R12) fail: infinite physical vertex!")
    req(P_m4.h_K((1.0, 0.0, 0.0)) == sys.float_info.max, "M2(R13) fail: FiniteMaxOct h_K(e1) != float_info.max!")
    H_m4_half = [((x, k_m4 * y, k_m4 * z), M_max / 2) for x, y, z in itertools.product((-1, 1), repeat=3)]
    P_m4_half = Polytope3D("HalfFiniteMaxOct", H_m4_half, [I3], (48, 78))
    rc_m4_half, _, _ = P_m4_half.contact_radius_and_facet((1.0, 0.0, 0.0), I3)
    req(rc_m4_half == sys.float_info.max, f"M2(R13) fail: HalfFiniteMaxOct rc(e1, I)={rc_m4_half} != float_info.max!")

    # M1(R13) + m1/m2(R12) regressions: exact rational closed tangent disk & simplex (incl. 1+2^-54 and 0.1+0.9!) & unit u
    P_co_m1 = canon_polys[3]
    fv_co_m1 = GeneralFVChart(P_co_m1, *P_co_m1.fv_chart_reps[0])
    ee_co_m1 = GeneralEEChart(P_co_m1, *P_co_m1.ee_chart_reps[0])
    for bad_m1 in (
        lambda: fv_cube.eval_norm(0, math.sqrt(2.0 + 5e-10), 0.0, 0.0, 0.0, 0.0),
        lambda: ee_cube.eval_norm(math.sqrt(2.0 + 5e-10), 0.0, 0.0, 0.0, 0.0),
        lambda: fv_cube.eval_norm(0, 0.0, 0.0, 0.5, math.nextafter(0.5, 1.0), 0.0),
        lambda: fv_co_m1.eval_norm(0, 1.0, 2.0 ** -27, 0.0, 0.0, 0.0),
        lambda: ee_co_m1.eval_norm(1.0, 2.0 ** -27, 0.0, 0.0, 0.0),
        lambda: fv_co_m1.eval_norm(0, 0.0, 0.0, 0.1, 0.9, 0.0),
        lambda: P_cube.contact_radius_and_facet_norm((1.0000009, 0.0, 0.0), I3),
        lambda: P_cube.contact_radius_dec_norm((1.0000009, 0.0, 0.0), I3),
    ):
        threw_m12 = False
        try:
            bad_m1()
        except AssertionError:
            threw_m12 = True
        req(threw_m12, "M1(R13)/m1-m2(R12) regression fail: outside exact closed disk/simplex or non-unit u accepted!")

    # M3(R13) regression: exact subnormal rational q = 2^-1022 - 2^-1075 - 2^-2000 MUST be rejected (no Decimal double rounding!)
    q_sub_m3 = F(1, 1 << 1022) - F(1, 1 << 1075) - F(1, 1 << 2000)
    for bad_m3 in (
        lambda: Polytope3D(
            "SubnormalDoubleRoundCube",
            [((1, 0, 0), q_sub_m3), ((-1, 0, 0), q_sub_m3),
             ((0, 1, 0), q_sub_m3), ((0, -1, 0), q_sub_m3),
             ((0, 0, 1), q_sub_m3), ((0, 0, -1), q_sub_m3)],
            build_Oh(),
            (1, 1),
        ),
        lambda: verify_polytope(P_cube, random.Random(1), 1, 1, eps_bulk=q_sub_m3, tau_hi=F(1, 100), quiet=True),
        lambda: verify_polytope(P_cube, random.Random(1), 1, 1, eps_bulk=F(1, 100), tau_hi=F(2, 100), r_bulk_min_norm=q_sub_m3, quiet=True),
    ):
        threw_m3 = False
        try:
            bad_m3()
        except AssertionError:
            threw_m3 = True
        req(threw_m3, "M3(R13) regression fail: subnormal double-rounded rational 2^-1022 - 2^-1075 - 2^-2000 accepted!")

    # M1(R14) regression: exact rational h_K prevents intermediate underflow (2^998 * 2^-1074) and overflow (2^-40 * float_max)!
    P_box_big = Polytope3D(
        "Box2_998_1000",
        [((1, 0, 0), F(1 << 998)), ((-1, 0, 0), F(1 << 998)),
         ((0, 1, 0), F(1 << 1000)), ((0, -1, 0), F(1 << 1000)),
         ((0, 0, 1), F(1 << 1000)), ((0, 0, -1), F(1 << 1000))],
        [I3],
        (48, 78),
    )
    req(P_box_big.h_K((2.0 ** -1074, 0.0, 0.0)) == 2.0 ** -76, "M1(R14) fail: h_K underflowed on 2^998 * 2^-1074!")
    req(P_box_big.h_K((3.0 * (2.0 ** -1074), 0.0, 0.0)) == 3.0 * (2.0 ** -76), "M1(R14) fail: h_K inaccurate on 3*2^-1074!")
    P_cube_small = Polytope3D(
        "Cube2_m40",
        [((1, 0, 0), F(1, 1 << 40)), ((-1, 0, 0), F(1, 1 << 40)),
         ((0, 1, 0), F(1, 1 << 40)), ((0, -1, 0), F(1, 1 << 40)),
         ((0, 0, 1), F(1, 1 << 40)), ((0, 0, -1), F(1, 1 << 40))],
        build_Oh(),
        (1, 1),
    )
    hk_big_dir = P_cube_small.h_K((sys.float_info.max, sys.float_info.max, 0.0))
    req(math.isfinite(hk_big_dir) and abs(hk_big_dir - float(F(sys.float_info.max) * F(2, 1 << 40))) == 0.0,
        "M1(R14) fail: h_K spuriously overflowed on 2^-40 * (float_max, float_max, 0)!")

    # M2(R14) regression: 260-digit physical FV.eval and EE.eval accept finite 2*sqrt(2)*q < M on 100-digit rational cube!
    q_m2 = F(sys.float_info.max) * (10 ** 100) / (2 * (math.isqrt(2 * (10 ** 200)) + 1))
    P_cube_m2 = Polytope3D(
        "CubeMaxChartR",
        [((1, 0, 0), q_m2), ((-1, 0, 0), q_m2),
         ((0, 1, 0), q_m2), ((0, -1, 0), q_m2),
         ((0, 0, 1), q_m2), ((0, 0, -1), q_m2)],
        build_Oh(),
        (1, 1),
    )
    fv_m2 = GeneralFVChart(P_cube_m2, *P_cube_m2.fv_chart_reps[0])
    ee_m2 = GeneralEEChart(P_cube_m2, *P_cube_m2.ee_chart_reps[0])
    r_fv_m2_ideal = fv_m2._eval_phys_radius_hi(0, 1.0, 0.0, 1.0, 0.0)
    r_ee_m2_ideal = ee_m2._eval_phys_radius_hi(0.0, 0.0, 0.0, 0.0)
    req(math.isfinite(r_fv_m2_ideal) and math.isfinite(r_ee_m2_ideal),
        "M2(R14) fail: finite 2*sqrt(2)*q < M rejected by ideal FV/EE _eval_phys_radius_hi!")
    # Returned binary64 pose (u, R) has |u_x| < 1/sqrt(2), pushing exact contact radius above M -> eval() MUST reject!
    for lbl_m2, fn_m2 in (("FV", lambda: fv_m2.eval(0, 1.0, 0.0, 1.0, 0.0, 0.0)), ("EE", lambda: ee_m2.eval(0.0, 0.0, 0.0, 0.0, 0.0))):
        threw_m2_pose = False
        try:
            fn_m2()
        except AssertionError:
            threw_m2_pose = True
        req(threw_m2_pose, f"R18-M1 fail: {lbl_m2}.eval on CubeMaxChartR accepted overflowing returned binary64 pose!")

    # M3(R14) regression: exact contact-radius fallback evaluates exact h_K(-R_q^T w) without assuming R_q^T R_q = I!
    a_r45 = math.sqrt(0.5)
    R_r45 = ((a_r45, -a_r45, 0.0), (a_r45, a_r45, 0.0), (0.0, 0.0, 1.0))
    s_m3 = F(sys.float_info.max) / (F(13, 10) + F(3, 10) / F(a_r45))
    P_box_m3 = Polytope3D(
        "BoxApproxRotOverflow",
        [((1, 0, 0), s_m3), ((-1, 0, 0), s_m3),
         ((0, 1, 0), s_m3 * F(3, 10)), ((0, -1, 0), s_m3 * F(3, 10)),
         ((0, 0, 1), s_m3), ((0, 0, -1), s_m3)],
        [I3],
        (48, 78),
    )
    threw_m3_rot = False
    try:
        P_box_m3.contact_radius_and_facet((1.0, 0.0, 0.0), R_r45)
    except AssertionError:
        threw_m3_rot = True
    req(threw_m3_rot, "M3(R14) fail: exact fallback accepted > float_max radius via R^T R = I shortcut!")

    # M4(R14) regression: exact single-rounded sqrt(d2_q) eliminates 60-digit Decimal double rounding on 1 + 2^-53 + 10^-100!
    q_m4 = F(1) + F(1, 1 << 53) + F(1, 10 ** 100)
    P_cube_m4 = Polytope3D(
        "CubeMidpointPlus1e_100",
        [((1, 0, 0), q_m4), ((-1, 0, 0), q_m4),
         ((0, 1, 0), q_m4), ((0, -1, 0), q_m4),
         ((0, 0, 1), q_m4), ((0, 0, -1), q_m4)],
        build_Oh(),
        (1, 1),
    )
    exp_m4 = float(q_m4)
    req(
        P_cube_m4.scale == exp_m4 and P_cube_m4.r_in == exp_m4 and all(b == exp_m4 for _, b in P_cube_m4.facets),
        f"M4(R14) fail: Decimal double-rounding on 1+2^-53+10^-100 (got scale={P_cube_m4.scale}, r_in={P_cube_m4.r_in}, exp={exp_m4})!",
    )

    # M1(R15) regression: exact cofactor VF normal -A^{-T} n resolves stored-matrix finite contact radius!
    s_11 = F(11, 28) * F(sys.float_info.max)
    P_cube_11 = Polytope3D(
        "Cube11M28",
        [((1, 0, 0), s_11), ((-1, 0, 0), s_11),
         ((0, 1, 0), s_11), ((0, -1, 0), s_11),
         ((0, 0, 1), s_11), ((0, 0, -1), s_11)],
        build_Oh(),
        (1, 1),
    )
    A_11 = (
        (6.0 / 11.0, -6.0 / 11.0, -7.0 / 11.0),
        (2.0 / 11.0,  9.0 / 11.0, -6.0 / 11.0),
        (9.0 / 11.0,  2.0 / 11.0,  6.0 / 11.0),
    )
    u_11 = (6.0 / 11.0, 2.0 / 11.0, 9.0 / 11.0)
    rc_11, _, _ = P_cube_11.contact_radius_and_facet(u_11, A_11)
    req(rc_11 == sys.float_info.max, f"M1(R15) fail: stored-matrix finite contact radius rejected (got {rc_11})!")

    # M2(R15) regression: adaptive rigorous interval enclosure separates 300-digit s_- (<M), s_+ (>M), and M/2+1 (>M)!
    N_300 = 10 ** 300
    t_300 = math.isqrt(2 * (N_300 ** 2))
    s_minus_300 = F(sys.float_info.max) * N_300 / (2 * (t_300 + 1))
    s_plus_300 = F(sys.float_info.max) * N_300 / (2 * t_300)
    P_cm = Polytope3D(
        "Cube300Minus",
        [((1, 0, 0), s_minus_300), ((-1, 0, 0), s_minus_300),
         ((0, 1, 0), s_minus_300), ((0, -1, 0), s_minus_300),
         ((0, 0, 1), s_minus_300), ((0, 0, -1), s_minus_300)],
        build_Oh(),
        (1, 1),
    )
    P_cp = Polytope3D(
        "Cube300Plus",
        [((1, 0, 0), s_plus_300), ((-1, 0, 0), s_plus_300),
         ((0, 1, 0), s_plus_300), ((0, -1, 0), s_plus_300),
         ((0, 0, 1), s_plus_300), ((0, 0, -1), s_plus_300)],
        build_Oh(),
        (1, 1),
    )
    s_half_p1 = F(sys.float_info.max) / 2 + 1
    P_chp1 = Polytope3D(
        "CubeHalfMaxPlus1",
        [((1, 0, 0), s_half_p1), ((-1, 0, 0), s_half_p1),
         ((0, 1, 0), s_half_p1), ((0, -1, 0), s_half_p1),
         ((0, 0, 1), s_half_p1), ((0, 0, -1), s_half_p1)],
        build_Oh(),
        (1, 1),
    )
    fv_cm = GeneralFVChart(P_cm, *P_cm.fv_chart_reps[0])
    ee_cm = GeneralEEChart(P_cm, *P_cm.ee_chart_reps[0])
    r_cm_fv_ideal = fv_cm._eval_phys_radius_hi(0, 1.0, 0.0, 1.0, 0.0)
    r_cm_ee_ideal = ee_cm._eval_phys_radius_hi(0.0, 0.0, 0.0, 0.0)
    req(r_cm_fv_ideal == sys.float_info.max and r_cm_ee_ideal == sys.float_info.max, "M2(R15) fail: 300-digit s_- (<M) rejected by ideal enclosure!")
    for lbl_cm, fn_cm in (("FV", lambda: fv_cm.eval(0, 1.0, 0.0, 1.0, 0.0, 0.0)), ("EE", lambda: ee_cm.eval(0.0, 0.0, 0.0, 0.0, 0.0))):
        threw_cm_pose = False
        try:
            fn_cm()
        except AssertionError:
            threw_cm_pose = True
        req(threw_cm_pose, f"R18-M1 fail: {lbl_cm}.eval on Cube300Minus accepted overflowing returned binary64 pose!")
    for bad_m2_r15 in (
        lambda: GeneralFVChart(P_cp, *P_cp.fv_chart_reps[0]).eval(0, 1.0, 0.0, 1.0, 0.0, 0.0),
        lambda: GeneralEEChart(P_cp, *P_cp.ee_chart_reps[0]).eval(0.0, 0.0, 0.0, 0.0, 0.0),
        lambda: GeneralFVChart(P_chp1, *P_chp1.fv_chart_reps[0]).eval(0, 0.0, 0.0, 1.0, 0.0, 0.0),
    ):
        threw_m2 = False
        try:
            bad_m2_r15()
        except AssertionError:
            threw_m2 = True
        req(threw_m2, "M2(R15) fail: > float_max chart radius (s_+ or M/2+1) accepted!")

    # M3(R15) regression: public h_K on canonical icosahedron uses ALL 36 exactly feasible extreme points!
    P_ico_m3 = canon_polys[2]
    req(P_ico_m3.h_K((-3.0, -1.0, 2.0)) == float.fromhex("0x1.22365c374f076p+2"), "M3(R15) fail: icosahedron h_K(-3,-1,2) mismatch!")
    req(P_ico_m3.h_K((-5.0, -5.0, 3.0)) == float.fromhex("0x1.1520cd1372febp+3"), "M3(R15) fail: icosahedron h_K(-5,-5,3) mismatch!")

    # R16-M1/M2/M3/M4 regressions: certified sqrt_nonneg, ambient-Decimal-immune cos_sin_point, 6400-digit int conversion, and exact 54-edge I_h fallback!
    iv_400 = _DecIvOps(400)
    s2_lo, s2_hi = iv_400.sqrt_nonneg(iv_400.frac(F(2)))
    req(F(s2_lo) * F(s2_lo) < 2 < F(s2_hi) * F(s2_hi), "R16-M1 fail: sqrt_nonneg(2) failed outward enclosure!")
    # R16-M1: M/2 cube with ua=1e-220 has exact r = M*sqrt(1+1e-440) > M (MUST reject!), and b=2^1000+2^947+10^-300 rounds up!
    s_half_m = F(sys.float_info.max) / 2
    P_half_m = Polytope3D(
        "CubeHalfMax",
        [((1, 0, 0), s_half_m), ((-1, 0, 0), s_half_m),
         ((0, 1, 0), s_half_m), ((0, -1, 0), s_half_m),
         ((0, 0, 1), s_half_m), ((0, 0, -1), s_half_m)],
        build_Oh(),
        (1, 1),
    )
    threw_m1_16 = False
    try:
        GeneralFVChart(P_half_m, *P_half_m.fv_chart_reps[0]).eval(0, 1e-220, 0.0, 1.0, 0.0, 0.0)
    except AssertionError:
        threw_m1_16 = True
    req(threw_m1_16, "R16-M1 fail: M*sqrt(1+1e-440) > M was accepted!")
    b_mid300 = F(1 << 1000) + F(1 << 947) + F(1, 10 ** 300)
    P_mid300 = Polytope3D(
        "CubeMid300",
        [((1, 0, 0), b_mid300), ((-1, 0, 0), b_mid300),
         ((0, 1, 0), b_mid300), ((0, -1, 0), b_mid300),
         ((0, 0, 1), b_mid300), ((0, 0, -1), b_mid300)],
        build_Oh(),
        (1, 1),
    )
    _, _, r_mid300 = GeneralFVChart(P_mid300, *P_mid300.fv_chart_reps[0]).eval(0, 0.0, 0.0, 1.0, 0.0, 0.0)
    req(r_mid300 == float.fromhex("0x1.0000000000001p+1001"), f"R16-M1 fail: wrong rounding on b_mid300 ({r_mid300.hex()})!")
    # R16-M2: cos_sin_point MUST be immune to ambient Decimal precision (prec=2 vs prec=28) and enclose true cos(1/2)!
    with decimal.localcontext() as amb:
        amb.prec = 2
        c_p2, _ = _DecIvOps(400).cos_sin_point(F(1, 2))
        ee_amb = GeneralEEChart(P_mid300, *P_mid300.ee_chart_reps[0])
        _, _, r_ee_p2 = ee_amb.eval(0.0, 0.0, 0.2, 0.0, 0.3)
    with decimal.localcontext() as amb:
        amb.prec = 28
        c_p28, _ = _DecIvOps(400).cos_sin_point(F(1, 2))
        _, _, r_ee_p28 = ee_amb.eval(0.0, 0.0, 0.2, 0.0, 0.3)
    req(c_p2 == c_p28 and r_ee_p2 == r_ee_p28, "R16-M2 fail: ambient Decimal precision leaked into cos_sin_point / EE.eval!")
    # R16-M3: 6400-digit _frac_to_dec_iv and 3600-digit cube EE.eval MUST NOT hit CPython 4300-digit int_max_str_digits!
    d64_lo, d64_hi = _frac_to_dec_iv(F(1, 3), 6400)
    req(d64_lo < d64_hi, "R16-M3 fail: 6400-digit _frac_to_dec_iv failed!")
    M_int = int(sys.float_info.max)
    N_3600 = 10 ** 3600
    b_3600 = F(math.isqrt((N_3600 * M_int) ** 2 // 8), N_3600)
    P_c3600 = Polytope3D(
        "Cube3600",
        [((1, 0, 0), b_3600), ((-1, 0, 0), b_3600),
         ((0, 1, 0), b_3600), ((0, -1, 0), b_3600),
         ((0, 0, 1), b_3600), ((0, 0, -1), b_3600)],
        build_Oh(),
        (1, 1),
    )
    ee_c3600 = GeneralEEChart(P_c3600, *P_c3600.ee_chart_reps[0])
    r_3600_ideal = ee_c3600._eval_phys_radius_hi(0.0, 0.0, 0.0, 0.0)
    req(r_3600_ideal == sys.float_info.max, "R16-M3 fail: 3600-digit cube ideal _eval_phys_radius_hi failed at prec=6400!")
    # R18-M1 regression: when returned binary64 pose (u, R) overflows BINARY64_MAX_FINITE_Q, eval() MUST reject it!
    for th_ov in (0.0, 0.4):
        threw_c3600 = False
        try:
            ee_c3600.eval(0.0, 0.0, 0.0, th_ov, 0.0)
        except AssertionError:
            threw_c3600 = True
        req(threw_c3600, f"R18-M1 fail: Cube3600 EE.eval accepted overflowing returned binary64 pose at theta={th_ov}!")
    h_m18 = math.isqrt(M_int ** 2 // 8)
    P_m18 = Polytope3D(
        "CubeR18M1",
        [((1, 0, 0), h_m18), ((-1, 0, 0), h_m18),
         ((0, 1, 0), h_m18), ((0, -1, 0), h_m18),
         ((0, 0, 1), h_m18), ((0, 0, -1), h_m18)],
        build_Oh(),
        (1, 1),
    )
    ee_m18 = GeneralEEChart(P_m18, *P_m18.ee_chart_reps[0])
    threw_m18 = False
    try:
        ee_m18.eval(0.0, 0.0, 0.0, 0.4, 0.0)
    except AssertionError:
        threw_m18 = True
    req(threw_m18, "R18-M1 fail: extreme cube EE.eval returned finite radius for unrepresentable binary64 pose!")
    # Positive counterpart: 1-ULP below M_int at 3600 digits MUST succeed in BOTH EE.eval and contact_radius_and_facet!
    b_3600_safe = F(math.isqrt((N_3600 * (M_int - (1 << 971))) ** 2 // 8), N_3600)
    P_c3600_safe = Polytope3D(
        "Cube3600Safe",
        [((1, 0, 0), b_3600_safe), ((-1, 0, 0), b_3600_safe),
         ((0, 1, 0), b_3600_safe), ((0, -1, 0), b_3600_safe),
         ((0, 0, 1), b_3600_safe), ((0, 0, -1), b_3600_safe)],
        build_Oh(),
        (1, 1),
    )
    u_s36, R_s36, r_s36 = GeneralEEChart(P_c3600_safe, *P_c3600_safe.ee_chart_reps[0]).eval(0.0, 0.0, 0.0, 0.4, 0.0)
    rc_s36, _, _ = P_c3600_safe.contact_radius_and_facet(u_s36, R_s36)
    req(math.isfinite(r_s36) and math.isfinite(rc_s36), "R18-M1 fail: 1-ULP-safe 3600-digit cube rejected!")
    # R18-m2 + R19-m3 regressions: valid 5000-digit rational inputs AND >float_max exact Fraction/Decimal directions in h_K!
    t_5000 = F(10 ** 5000 + 1, 2 * 10 ** 5000)
    P_cube_m2 = canon_polys[4]
    req(P_cube_m2.h_K((t_5000, 0, 0)) == 0.5, "R18-m2 fail: 5000-digit rational h_K failed!")
    _, _, r_fv5000 = GeneralFVChart(P_cube_m2, *P_cube_m2.fv_chart_reps[0]).eval(0, t_5000, 0, 0, 0, 0)
    _, _, r_ee5000 = GeneralEEChart(P_cube_m2, *P_cube_m2.ee_chart_reps[0]).eval(t_5000, 0, 0, 0, 0)
    req(math.isfinite(r_fv5000) and math.isfinite(r_ee5000), "R18-m2 fail: 5000-digit rational chart eval failed!")
    # R19-m3: >float_max Fraction(2^1024) and Decimal("1e309") on small cube (scale 2^-40) produce exact finite h_K!
    req(P_cube_small.h_K((F(1 << 1024), 0, 0)) == float(F(1 << 984)), "R19-m3 fail: h_K rejected finite Fraction(2^1024)!")
    req(P_cube_small.h_K((decimal.Decimal("1e309"), 0, 0)) == float(F(10 ** 309, 1 << 40)), "R19-m3 fail: h_K rejected finite Decimal('1e309')!")
    for bad_w19 in ((decimal.Decimal("Inf"), 0, 0), (float("nan"), 0, 0), (True, 0, 0)):
        threw_w19 = False
        try:
            P_cube_small.h_K(bad_w19)
        except AssertionError:
            threw_w19 = True
        req(threw_w19, f"R19-m3 fail: h_K accepted invalid/nonfinite direction {_safe_short_repr(bad_w19)}!")
    # R19-M1 regression: rotated ill-conditioned rational 7-facet polytope MUST recover all 9 vertices & 14 edges!
    a19, b19, p19 = F(11, 10 ** 6), F(1, 40000000), F(1, 250)
    H19 = [((0, 0, 1), 1)]
    H19 += [((s * a19, b19, 1), 1) for s in (-1, 1)]
    H19 += [((x * p19, y * p19, -1), 1) for x, y in ((1, 0), (-1, 0), (0, 1), (0, -1))]
    Q19 = tuple(tuple(F(x, 65) for x in row) for row in ((-39, 0, 52), (48, 25, 36), (-20, 60, -15)))
    P_orig19 = Polytope3D("R19M1Orig", H19, [I3], (63, 105))
    P_rot19 = Polytope3D("R19M1Rot", [(mv(Q19, n), h) for n, h in H19], [I3], (63, 105))
    req(P_orig19.V == 9 and P_orig19.E == 14 and P_rot19.V == 9 and P_rot19.E == 14,
        "R19-M1 fail: exact rational vertex extraction dropped rotated ill-conditioned vertex!")
    req((F(4, 5), F(36, 65), F(-3, 13)) in set(P_rot19.exact_support_vertices_q),
        "R19-M1 fail: missing exact rotated vertex (4/5, 36/65, -3/13)!")
    # R20-M1 regression: well-separated 9-facet roof where first matching FV chart has ~1.96e-10 residual
    # while a subsequent chart achieves ~1e-15 — verify_polytope MUST select the best chart across all representatives!
    d20, a20, nu20 = F(1, 10 ** 6), F(9, 10), F(14, 10 ** 11)
    faces20 = [
        ((-a20, -1, -d20 * (1 - a20 + nu20)), 1),
        ((1, 1, 0), 1),
        ((-1, 1, 0), 1),
        ((0, 1, d20), 1),
        ((0, -1, 0), 2),
    ] + [
        ((F(i, 4), F(1, 2), F(j, 96)), 1)
        for i in (-1, 1)
        for j in (-1, 1)
    ]
    P_roof20 = Polytope3D("RoofR20M1", faces20, [I3], (117, 210))
    req(P_roof20.V == 13 and P_roof20.E == 20 and P_roof20.F == 9, "R20-M1 fail: unexpected roof topology!")
    _, _, roof_max_err, _ = verify_polytope(P_roof20, random.Random(920), 1, 1, quiet=True, run_leak_checks=False)
    req(roof_max_err < 1e-12, f"R20-M1 fail: roof reconstruction max_err={roof_max_err:.2e} >= 1e-12!")
    # R16-M4: canonical icosahedron MUST extract all 54 exact rational edges and resolve exact scaled EE contact radius < M!
    req(len(P_ico_m3.exact_edges_q) == 54, f"R16-M4 fail: expected 54 exact I_h edges, got {len(P_ico_m3.exact_edges_q)}!")
    R_ico_sw = ((0.0, 1.0, 0.0), (1.0, 0.0, 0.0), (0.0, 0.0, -1.0))
    u_ico_sw = (-0.2831584861794965, -0.2831584861794965, -0.9163201096827853)
    rc_ico_base = P_ico_m3._contact_radius_phys_exact_q(u_ico_sw, R_ico_sw)
    req(rc_ico_base is not None, "R16-M4 fail: exact icosahedron contact radius returned None!")
    s_ico_scale = F(sys.float_info.max) / rc_ico_base - F(1, 1 << 40)
    P_ico_big = Polytope3D(
        "ScaledIco54Edges",
        [(nq, bq * s_ico_scale) for nq, bq in P_ico_m3.facets_exact_q],
        [I3],
        (240, 465),
    )
    rc_ico_big, _, _ = P_ico_big.contact_radius_and_facet(u_ico_sw, R_ico_sw)
    req(math.isfinite(rc_ico_big), "R16-M4 fail: scaled exact 54-edge icosahedron contact radius spuriously overflowed!")

    # R17-M1 regression: EE._eval_phys_radius_hi uses true h_{K_Q}(w) and REJECTS overflowing rational prism at rounded alpha_half!
    k_p17 = F(7, 6)
    B_p17 = F(768295371441073949, 10 ** 18) * F(sys.float_info.max)
    P_prism17 = Polytope3D(
        "PrismR17M1",
        [((1, k_p17, 0), B_p17), ((1, -k_p17, 0), B_p17),
         ((-1, k_p17, 0), B_p17), ((-1, -k_p17, 0), B_p17),
         ((0, 0, 1), B_p17 / 4), ((0, 0, -1), B_p17 / 4)],
        [I3],
        (48, 78),
    )
    e_p17_idx = next(idx for idx, e in enumerate(P_prism17.edges) if abs(e["mid_norm"][0] - P_prism17.R_out_norm * 0.0) >= 0 and e["f0"] in (0, 1) and e["f1"] in (0, 1))
    ee_p17 = GeneralEEChart(P_prism17, e_p17_idx, e_p17_idx)
    threw_r17_m1 = False
    try:
        ee_p17.eval(0.0, 0.0, ee_p17.alpha_half_a, 0.0, ee_p17.alpha_half_b)
    except AssertionError:
        threw_r17_m1 = True
    req(threw_r17_m1, "R17-M1 fail: EE.eval accepted overflowing prism support quotient via clamped conic formula!")

    # R17-M2 regression: FV._eval_phys_radius_hi uses true h_{K_Q}(w2) over all 36 exact I_h vertices and ACCEPTS finite scaled I_h radius!
    B_i17 = F(4427896759853698795, 10 ** 19) * F(sys.float_info.max)
    P_ico17 = Polytope3D(
        "ScaledIcoR17M2",
        [(nq, bq * B_i17) for nq, bq in P_ico_m3.facets_exact_q],
        [I3],
        (240, 465),
    )
    fv_ico17 = GeneralFVChart(P_ico17, 0, 0)
    r_ico17_ideal = fv_ico17._eval_phys_radius_hi(0, 0.0, 0.0, 0.0, 0.0)
    req(math.isfinite(r_ico17_ideal), "R17-M2 fail: ideal FV _eval_phys_radius_hi rejected finite scaled icosahedron radius!")
    threw_ico17_pose = False
    try:
        fv_ico17.eval(0, 0.0, 0.0, 0.0, 0.0, 0.0)
    except AssertionError:
        threw_ico17_pose = True
    req(threw_ico17_pose, "R18-M1 fail: FV.eval on ScaledIcoR17M2 accepted overflowing returned binary64 pose!")
    B_i17_safe = B_i17 * (F(1) - F(4, 1 << 52))
    P_ico17_safe = Polytope3D(
        "ScaledIcoR17M2Safe",
        [(nq, bq * B_i17_safe) for nq, bq in P_ico_m3.facets_exact_q],
        [I3],
        (240, 465),
    )
    u_i17s, R_i17s, r_i17s = GeneralFVChart(P_ico17_safe, 0, 0).eval(0, 0.0, 0.0, 0.0, 0.0, 0.0)
    rc_i17s, _, _ = P_ico17_safe.contact_radius_and_facet(u_i17s, R_i17s)
    req(math.isfinite(r_i17s) and math.isfinite(rc_i17s), "R17-M2/R18-M1 fail: safe scaled icosahedron FV.eval rejected!")

    # R17-m1 regression: ordinary binary64 contact_radius_and_facet_norm matches exact cofactor VF normal on near-orthogonal shear!
    P_thin17 = Polytope3D(
        "ThinBoxR17m1",
        [((1, 0, 0), 1), ((-1, 0, 0), 1),
         ((0, 1, 0), F(1, 1000)), ((0, -1, 0), F(1, 1000)),
         ((0, 0, 1), 1), ((0, 0, -1), 1)],
        [I3],
        (48, 78),
    )
    R_sh17 = ((1.0, 0.0, 0.0), (6e-13, 1.0, 0.0), (0.0, 0.0, 1.0))
    u_sh17 = vunit((1.0, 0.002, 0.0))
    rc_n17, _, _ = P_thin17.contact_radius_and_facet_norm(u_sh17, R_sh17)
    rc_d17 = P_thin17.contact_radius_dec_norm(u_sh17, R_sh17)
    req(abs(rc_n17 - rc_d17) < 1e-13, f"R17-m1 fail: binary64 VF normal drifted from cofactor Decimal ({rc_n17} vs {rc_d17})!")

    print("[Targeted Regressions] Best-chart FV/VF/EE selection (R20-M1), exact-Q all-triple vertex extraction (R19-M1), >float_max exact h_K (R19-m3), "
          "returned-pose binary64 reconciliation (R18-M1), lazy 5000-digit diagnostics (R18-m2), "
          "exact-support FV/EE adaptive enclosures (prism R17-M1, scaled I_h R17-M2), cofactor VF norm (R17-m1), "
          "certified sqrt_nonneg, ambient-immune cos_sin_point, 6400-digit Cube3600, 54-edge exact I_h fallback, "
          "cofactor -A^{-T}n VF fallback, 300-digit s_-/s_+ & M/2+1, exact feasible I_h h_K, exact-Q h_K underflow/overflow, "
          "single-rounded sqrt(q2), FiniteMaxOct/HalfFiniteMaxOct, exact-Q disk/simplex, exact-Q subnormal rejection, rotated shallow roof: ALL PASS")


# =============================================================================
# 5. Stress Test Suite (Random + Genuine Boundary Ties + Leakage + Pruning + Seam)
# =============================================================================
def build_adversarial_poses(poly, rng, n_rand=1500):
    poses = []
    for n, _ in poly.facets_norm:
        poses.append((n, I3))
    for v in poly.vertices_norm:
        poses.append((vunit(v), I3))
    for e in poly.edges:
        poses.append((vunit(e["mid_norm"]), I3))

    for n, _ in poly.facets_norm[:3]:
        for ang in (0.0, 1e-8, 1e-4, math.pi / 4.0, math.pi / 2.0, math.pi):
            R = rot_axis(n, ang)
            poses.append((n, R))
            poses.append((vunit(vadd(n, (1e-5, 2e-5, -1e-5))), R))

    e0 = poly.edges[0]
    for th in (0.0, 1e-8, 1e-4, 0.02, math.pi / 2.0, math.pi - 1e-6, math.pi):
        R_ee = mm(e0["B"], mm(rot_z(th), mT(e0["B"])))
        poses.append((e0["f1_bis"], R_ee))
        poses.append((vunit(vadd(e0["f1_bis"], vscale(0.1, e0["dir"]))), R_ee))

    for _ in range(150):
        Rv = random_SO3(rng)
        w_dir = random_unit(rng)
        w2_dir = vscale(-1.0, mtv(Rv, w_dir))
        v1 = max(poly.vertices_norm, key=lambda v: dot(v, w_dir))
        v2 = max(poly.vertices_norm, key=lambda v: dot(v, w2_dir))
        y = vsub(v1, mv(Rv, v2))
        if vnorm(y) > 1e-9:
            poses.append((vunit(y), Rv))

    for eps in (0.0, 1e-9, 1e-6, 1e-3):
        R_pert = mm(rot_z(eps), mm(rot_y(0.7 * eps), rot_x(0.3 * eps)))
        for u_deg in ((1, 0, 0), (0, 1, 0), (1, 1, 0), (1, 1, 1), (1, 1 - 1e-7, 1 - 2e-7)):
            poses.append((vunit(u_deg), R_pert))

    for _ in range(n_rand):
        poses.append((random_unit(rng), random_SO3(rng)))

    return poses


def audit_published_release_seams():
    """
    Exact rational verification of the ACTUAL published binary64 header enclosures
    (EPS_CERT_LO, EPS_CERT_HI) and hexadecimal collar/bulk endpoints (M8 fix!):
      - 102b v2.0.0: OCT_EPS_CERT_LO/HI, tau_hi=0x1.47b677f6b1a2bp-7, r_bulk=0x1.2a3d70a3d70a3p+0 (r_in=1/sqrt(3))
      - 102c v2.0.0: DOD_EPS_CERT_LO/HI, tau_hi=0x1.47d805e5f30e8p-6, r_bulk=0x1.04fdf3b645a1cp+1 (r_in=1)
      - 102e v1.0.0: CO_EPS_CERT_LO/HI,  tau_hi=0x1.47b677f6b1a2bp-7, r_bulk=0x1.01eb851eb851ep+1 (r_in=1)
    """
    # 102b v2.0.0 (Regular Octahedron, r_in = 1/sqrt(3))
    eps_lo_b = F(9.99999999999999847e-03)
    eps_hi_b = F(1.00000000000000002e-02)
    tau_hi_b = F(float.fromhex("0x1.47b677f6b1a2bp-7"))
    rmin_b = F(float.fromhex("0x1.2a3d70a3d70a3p+0"))
    req(eps_lo_b <= F(1, 100) <= eps_hi_b, "102b eps enclosure invalid")
    req(tau_hi_b > eps_hi_b and 3 * rmin_b * rmin_b < 4 * (1 + eps_lo_b) ** 2, "102b exact enclosure seam failed")

    # 102c v2.0.0 (Regular Dodecahedron, r_in = 1)
    eps_lo_c = F(1.99999999999999969e-02)
    eps_hi_c = F(2.00000000000000004e-02)
    tau_hi_c = F(float.fromhex("0x1.47d805e5f30e8p-6"))
    rmin_c = F(float.fromhex("0x1.04fdf3b645a1cp+1"))
    req(eps_lo_c <= F(1, 50) <= eps_hi_c, "102c eps enclosure invalid")
    req(tau_hi_c > eps_hi_c and rmin_c < 2 * (1 + eps_lo_c), "102c exact enclosure seam failed")

    # 102e v1.0.0 (Regular Cuboctahedron, r_in = 1)
    eps_lo_e = F(9.99999999999999847e-03)
    eps_hi_e = F(1.00000000000000002e-02)
    tau_hi_e = F(float.fromhex("0x1.47b677f6b1a2bp-7"))
    rmin_e = F(float.fromhex("0x1.01eb851eb851ep+1"))
    req(eps_lo_e <= F(1, 100) <= eps_hi_e, "102e eps enclosure invalid")
    req(tau_hi_e > eps_hi_e and rmin_e < 2 * (1 + eps_lo_e), "102e exact enclosure seam failed")


def verify_polytope(poly, rng, n_rand=1500, n_leak=1500, eps_bulk=F(1, 100), tau_hi=None, r_bulk_min_norm=None, quiet=False, run_leak_checks=True):
    t0 = time.time()
    # Exact mathematical seam-parameter validation in Fraction arithmetic BEFORE any float conversion (B3 fix; lazy diagnostics!)
    eps_q = to_exact_fraction(eps_bulk, f"{poly.name}: eps_bulk")
    if eps_q <= 0:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {poly.name}: invalid eps_bulk={_safe_short_repr(eps_bulk)} (must be > 0)")
    if tau_hi is None:
        tau_q = eps_q + F(1, 1000000)
    else:
        tau_q = to_exact_fraction(tau_hi, f"{poly.name}: tau_hi")
    if tau_q <= eps_q:
        raise AssertionError(
            f"GENERAL COLLAR VERIFY FAIL: {poly.name}: invalid tau_hi={_safe_short_repr(tau_hi)} "
            f"(must satisfy tau_hi > eps_bulk={_safe_short_repr(eps_bulk)})"
        )
    if r_bulk_min_norm is None:
        rb_q = F(2) * F(poly.r_in_norm) * (F(1) + eps_q) * F(999, 1000)
    else:
        rb_q = to_exact_fraction(r_bulk_min_norm, f"{poly.name}: r_bulk_min_norm")
    if rb_q <= 0:
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {poly.name}: invalid r_bulk_min_norm={_safe_short_repr(r_bulk_min_norm)} (must be > 0)")
    # Exact squared rational inner seam inequality: rb_q^2 <= 4 * r_in_norm2_q * (1 + eps_q)^2 in Q (B1 fix!)
    if rb_q * rb_q > F(4) * poly.r_in_norm2_q * (F(1) + eps_q) * (F(1) + eps_q):
        raise AssertionError(
            f"GENERAL COLLAR VERIFY FAIL: {poly.name}: exact rational inner seam inequality violated "
            f"({_safe_short_repr(rb_q)}^2 > 4*r_in_norm^2*(1+eps)^2)"
        )
    # Exact rational normal-range validation BEFORE single-rounded float conversion (M3 fix: zero Decimal double rounding!)
    if not (
        BINARY64_MIN_NORMAL_Q <= eps_q <= BINARY64_MAX_FINITE_Q
        and BINARY64_MIN_NORMAL_Q <= tau_q <= BINARY64_MAX_FINITE_Q
        and BINARY64_MIN_NORMAL_Q <= rb_q <= BINARY64_MAX_FINITE_Q
    ):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {poly.name}: seam parameter subnormal or non-finite in binary64")
    eps_f = _frac_to_float(eps_q, f"{poly.name}: eps_bulk")
    tau_f = _frac_to_float(tau_q, f"{poly.name}: tau_hi")
    rb_f = _frac_to_float(rb_q, f"{poly.name}: r_bulk_min_norm")
    if not (
        math.isfinite(eps_f) and eps_f >= sys.float_info.min
        and math.isfinite(tau_f) and tau_f >= sys.float_info.min
        and math.isfinite(rb_f) and rb_f >= sys.float_info.min
    ):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {poly.name}: seam parameter subnormal or non-finite in binary64")
    bulk_probe_delta_f = max(1.5 * tau_f, 1e-8)
    if not math.isfinite((1.0 + max(1.5 * eps_f, bulk_probe_delta_f)) * (2.0 * poly.R_out_norm)):
        raise AssertionError(f"GENERAL COLLAR VERIFY FAIL: {poly.name}: empirical seam test radius overflows binary64")
    fv_charts = [GeneralFVChart(poly, fi, vi) for fi, vi in poly.fv_chart_reps]
    ee_charts = [GeneralEEChart(poly, ea, eb) for ea, eb in poly.ee_chart_reps]

    poses = build_adversarial_poses(poly, rng, n_rand=n_rand)
    n_fv = n_vf = n_ee = 0
    uncovered = 0
    max_du = max_dR = max_dr_rel = 0.0
    max_r2u = 0.0

    for u, R in poses:
        rc_n, btype, bdata = poly.contact_radius_and_facet_norm(u, R)
        req(
            2.0 * poly.r_in_norm - 1e-9 <= rc_n <= 2.0 * poly.R_out_norm + 1e-9,
            f"{poly.name}: r_c/scale={rc_n} out of universal bounds [{2*poly.r_in_norm}, {2*poly.R_out_norm}]",
        )

        mapped = None

        def _pick_better(cur_best, cand):
            if cand is None:
                return cur_best
            if cur_best is None:
                return cand
            return cand if max(cand[1], cand[2], cand[3]) < max(cur_best[1], cur_best[2], cur_best[3]) else cur_best

        if btype == "FV":
            n_fv += 1
            f_idx = bdata[0]
            for ch in fv_charts:
                mapped = _pick_better(mapped, ch.try_map(u, R, f_idx, rc_n))
                if mapped is not None and max(mapped[1], mapped[2], mapped[3]) <= 1e-13:
                    break
        elif btype == "VF":
            n_vf += 1
            f_idx = bdata[0]
            u_ex = vscale(-1.0, mtv(R, u))
            R_ex = mT(R)
            for ch in fv_charts:
                mapped = _pick_better(mapped, ch.try_map(u_ex, R_ex, f_idx, rc_n))
                if mapped is not None and max(mapped[1], mapped[2], mapped[3]) <= 1e-13:
                    break
        else:
            n_ee += 1
            a_idx, b_idx, w_act = bdata
            for ch in ee_charts:
                mapped = _pick_better(mapped, ch.try_map(u, R, a_idx, b_idx, w_act, rc_n))
                if mapped is not None and max(mapped[1], mapped[2], mapped[3]) <= 1e-13:
                    break

        if mapped is None:
            uncovered += 1
        else:
            _, du, dR, dr_rel, r2u = mapped
            max_du = max(max_du, du)
            max_dR = max(max_dR, dR)
            max_dr_rel = max(max_dr_rel, dr_rel)
            max_r2u = max(max_r2u, r2u)

    leaks = 0
    max_leak_mixed = 0.0
    pruning_errors = 0
    pruned_by_outer = 0
    pruned_by_competing = 0
    total_leak_tests = 0
    tol_leak = 1e-11
    ru_max = math.sqrt(poly.rho2_disk)
    ru_max, _ = _clamp_to_exact_disk(ru_max, 0.0, poly.rho2_bound_q)
    facet_normals = [n for n, _ in poly.facets_norm]

    def check_chart_point(u_pt, R_pt, r_ch_n):
        nonlocal leaks, max_leak_mixed, pruning_errors, pruned_by_outer, pruned_by_competing, total_leak_tests
        req_finite(r_ch_n, "chart radius")
        total_leak_tests += 1
        rc_pt_n, _, _ = poly.contact_radius_and_facet_norm(u_pt, R_pt)
        denom = max(1.0, rc_pt_n)
        tol_rel = tol_leak * denom
        if r_ch_n < rc_pt_n:
            shortfall = (rc_pt_n - r_ch_n) / denom
            if r_ch_n < rc_pt_n - tol_rel:
                # High-precision 60-digit Decimal re-check on disputed support quotients (B2 fix!)
                rc_dec = poly.contact_radius_dec_norm(u_pt, R_pt)
                denom_dec = max(1.0, rc_dec)
                shortfall = max(0.0, (rc_dec - r_ch_n) / denom_dec)
                if r_ch_n < rc_dec - tol_leak * denom_dec:
                    leaks += 1
            if shortfall > max_leak_mixed:
                max_leak_mixed = shortfall
        if r_ch_n > 2.0 * poly.R_out_norm + tol_rel:
            pruned_by_outer += 1
            if abs(r_ch_n - rc_pt_n) <= tol_rel:
                pruning_errors += 1
        for nf in facet_normals:
            dt = dot(u_pt, nf)
            if dt > 1e-12:
                r_comp = (poly.h_K_norm(nf) + poly.h_K_norm(vscale(-1.0, mtv(R_pt, nf)))) / dt
                if r_comp < r_ch_n - tol_rel:
                    pruned_by_competing += 1
                    if abs(r_ch_n - rc_pt_n) <= tol_rel:
                        pruning_errors += 1
                    break

    fv_boundary_pts = (
        (0.0, 0.0), (1.0, 0.0), (0.0, 1.0),
        (0.5, 0.0), (0.0, 0.5), (0.5, 0.5), (1.0 / 3.0, 1.0 / 3.0),
    )
    if run_leak_checks:
        for ch in fv_charts:
            for sub_idx in range(len(ch.subcones)):
                for l1, l2 in fv_boundary_pts:
                    for ua, ub in ((0.0, 0.0), (ru_max, 0.0)):
                        for psi in (-ch.psi_max, 0.0, ch.psi_max):
                            check_chart_point(*ch.eval_norm(sub_idx, ua, ub, l1, l2, psi))
            for _ in range(n_leak):
                sub_idx = rng.randrange(len(ch.subcones))
                ru = math.sqrt(rng.uniform(0.0, poly.rho2_disk))
                ang = rng.uniform(0.0, 2.0 * math.pi)
                ua, ub = _clamp_to_exact_disk(ru * math.cos(ang), ru * math.sin(ang), poly.rho2_bound_q)
                r1, r2 = rng.random(), rng.random()
                if r1 + r2 > 1.0:
                    r1, r2 = 1.0 - r1, 1.0 - r2
                r1, r2 = _clamp_to_exact_simplex(r1, r2)
                psi = rng.uniform(-ch.psi_max, ch.psi_max)
                check_chart_point(*ch.eval_norm(sub_idx, ua, ub, r1, r2, psi))

        for ch in ee_charts:
            a_vals = sorted({ch.alpha_min, 0.0, ch.alpha_half_a})
            p_vals = sorted({ch.phi_min, 0.0, ch.alpha_half_b})
            th_vals = sorted({ch.theta_min, 0.0, ch.theta_max})
            for a_v in a_vals:
                for p_v in p_vals:
                    if ch.use_alpha_le_phi and a_v > p_v:
                        continue
                    for th in th_vals:
                        check_chart_point(*ch.eval_norm(0.0, 0.0, a_v, th, p_v))
                        check_chart_point(*ch.eval_norm(ru_max, 0.0, a_v, th, p_v))
            for _ in range(n_leak):
                ru = math.sqrt(rng.uniform(0.0, poly.rho2_disk))
                ang = rng.uniform(0.0, 2.0 * math.pi)
                ua, ub = _clamp_to_exact_disk(ru * math.cos(ang), ru * math.sin(ang), poly.rho2_bound_q)
                a_v = rng.uniform(ch.alpha_min, ch.alpha_half_a)
                p_v = rng.uniform(ch.phi_min, ch.alpha_half_b)
                if ch.use_alpha_le_phi and a_v > p_v:
                    a_v, p_v = p_v, a_v
                th = rng.uniform(ch.theta_min, ch.theta_max)
                check_chart_point(*ch.eval_norm(ua, ub, a_v, th, p_v))

    seam_poses = poses[:100] + poses[-min(200, len(poses)):]
    seam_uncovered = 0
    # Authoritative exact lower bound 4*r_in_norm^2 (MINOR 4 + m3 + m1 fix: always probe a representable bulk-only radius!)
    r_in_lb_sq_q = F(4) * poly.r_in_norm2_q
    bulk_only_f = 1.0 + bulk_probe_delta_f
    bulk_only_q = max(F(1) + F(3, 2) * tau_q, F(bulk_only_f))
    for u, R in seam_poses:
        rc_n, _, _ = poly.contact_radius_and_facet_norm(u, R)
        for mult_f, mult_q in (
            (1.0, F(1)),
            (1.0 + eps_f * 0.5, F(1) + eps_q / 2),
            (1.0 + eps_f, F(1) + eps_q),
            (1.0 + tau_f, F(1) + tau_q),
            (1.0 + 1.5 * eps_f, F(1) + F(3, 2) * eps_q),
            (bulk_only_f, bulk_only_q),
        ):
            r_test = mult_f * rc_n
            col_lim = (1.0 + tau_f) * rc_n
            blk_lim = (1.0 + eps_f) * rc_n
            req(
                math.isfinite(r_test) and math.isfinite(col_lim) and math.isfinite(blk_lim),
                f"{poly.name}: non-finite empirical seam radius/threshold",
            )
            in_collar = (r_test <= col_lim + 1e-12)
            in_bulk = (r_test >= rb_f - 1e-12) and (r_test >= blk_lim - 1e-12)
            in_collar_q = (mult_q <= F(1) + tau_q)
            in_bulk_q = (mult_q * mult_q * r_in_lb_sq_q >= rb_q * rb_q) and (mult_q >= F(1) + eps_q)
            if not ((in_collar or in_bulk) and (in_collar_q or in_bulk_q)):
                seam_uncovered += 1
    # Theorem 2.2 Part 4: strict tau_hi > eps_hi AND exact squared rational r_bulk_min^2 <= 4 * r_in^2 * (1 + eps_lo)^2 (B1/B3 fix!)
    seam_ok = (tau_q > eps_q) and (rb_q * rb_q <= F(4) * poly.r_in_norm2_q * (F(1) + eps_q) * (F(1) + eps_q)) and (seam_uncovered == 0)

    dt = time.time() - t0
    n_sub = sum(len(ch.subcones) for ch in fv_charts)
    ee_info = [(ch.has_face_swap_a, ch.has_theta_fold) for ch in ee_charts]
    max_err = max(max_du, max_dR, max_dr_rel)

    if not quiet:
        print(f"\n[{poly.name}]  (V={poly.V}, E={poly.E}, F={poly.F}, |G|={len(poly.G)}, CS_approx={poly.is_centrally_symmetric_approx})")
        print(f"  Orbits (G^+): F={len(poly.facet_orbits)}, V={len(poly.vertex_orbits)}, E={len(poly.edge_orbits)}"
              f"  ==>  Exact Charts: {len(fv_charts)} FV ({n_sub} reduced subcone(s)) + {len(ee_charts)} EE (face_swap,theta_fold={ee_info[:3]}{'...' if len(ee_info)>3 else ''})")
        print(f"  Geometry: r_in={poly.r_in:.6g}, R_out={poly.R_out:.6g}, disk rho^2={poly.rho2_disk:.6f}, max observed r2u={max_r2u:.6f}")
        print(f"  Coverage ({len(poses)} poses = {n_fv} FV + {n_vf} VF + {n_ee} EE): uncovered={uncovered}/{len(poses)}"
              f" | max errs: du={max_du:.2e} (L2), dR={max_dR:.2e} (Frob), dr_rel={max_dr_rel:.2e}")
        print(f"  Zero-Overlap Leakage (mixed tol=1e-11*max(1,r_c/scale)): {leaks}/{total_leak_tests} (max_shortfall={max_leak_mixed:.2e})"
              f" | Pruning: errs={pruning_errors} (outer={pruned_by_outer}, comp={pruned_by_competing}) | Seam OK={seam_ok} | {dt:.2f}s")

    req(uncovered == 0, f"{poly.name}: {uncovered} uncovered poses!")
    req(leaks == 0, f"{poly.name}: {leaks} overlap leaks!")
    req(pruning_errors == 0, f"{poly.name}: {pruning_errors} pruning errors!")
    req(max_err < 1e-10, f"{poly.name}: reconstruction error too large ({max_du}, {max_dR}, {max_dr_rel})")
    req(max_r2u <= poly.rho2_disk + poly.rho2_tol, f"{poly.name}: tangent disk bound exceeded ({max_r2u} > {poly.rho2_disk})!")
    req(seam_ok, f"{poly.name}: seam overlap check failed!")
    return len(poses), total_leak_tests, max_err, max_leak_mixed


def main():
    if len(sys.argv) > 3:
        raise SystemExit("Usage: verify_general_collar_theorem.py [n_rand>0] [n_leak>0]")
    try:
        n_rand = int(sys.argv[1]) if len(sys.argv) >= 2 else 1500
        n_leak = int(sys.argv[2]) if len(sys.argv) >= 3 else 1500
    except ValueError as exc:
        raise SystemExit(f"Invalid integer argument: {exc}")
    if n_rand <= 0 or n_leak <= 0:
        raise SystemExit("Both n_rand and n_leak must be positive integers.")

    rng = random.Random(20261220)

    print("=" * 84)
    print("GENERAL FIBER-EXTREMALITY FACET-COLLAR COVERAGE THEOREM — VERIFICATION SUITE")
    print("=" * 84)

    audit_published_release_seams()
    print("[Published Release Seams] Exact rational checks PASS against actual binary64 EPS_CERT_LO/HI "
          "and hex endpoints: 102b, 102c, 102e")

    canon_polys = make_canonical_polytopes()
    reg_polys = make_regression_polytopes()
    run_targeted_adversarial_regressions(canon_polys, reg_polys)

    canon_seams = [
        (F(1, 100), F(float.fromhex("0x1.47b677f6b1a2bp-7")), float.fromhex("0x1.2a3d70a3d70a3p+0") / canon_polys[0].scale),
        (F(1, 50),  F(float.fromhex("0x1.47d805e5f30e8p-6")), float.fromhex("0x1.04fdf3b645a1cp+1") / canon_polys[1].scale),
        (F(1, 50),  F(float.fromhex("0x1.47d805e5f30e8p-6")), None),
        (F(1, 100), F(float.fromhex("0x1.47b677f6b1a2bp-7")), float.fromhex("0x1.01eb851eb851ep+1") / canon_polys[3].scale),
        (F(1, 100), F(float.fromhex("0x1.47b677f6b1a2bp-7")), None),
        (F(1, 100), F(float.fromhex("0x1.47b677f6b1a2bp-7")), None),
    ]
    tot_poses = 0
    tot_leaks = 0
    max_leak_all = 0.0
    for p, (ep, th, rb) in zip(canon_polys, canon_seams):
        np, nl, _, ml = verify_polytope(p, rng, n_rand=n_rand, n_leak=n_leak, eps_bulk=ep, tau_hi=th, r_bulk_min_norm=rb)
        tot_poses += np
        tot_leaks += nl
        max_leak_all = max(max_leak_all, ml)

    print("\n" + "-" * 84)
    print("ADVERSARIAL REGRESSION SUITE (R1..R8: Asym, n_f||v, Chiral, Scale, Non-Unit, 420-Sub, Short-Edge)")
    print("-" * 84)
    reg_rand = min(n_rand, 150)
    reg_leak = min(n_leak, 150)
    reg_poses = 0
    reg_leaks = 0
    for idx_r, p in enumerate(reg_polys):
        rl = min(reg_leak, 15) if idx_r in (6, 7) else reg_leak
        np, nl, _, ml = verify_polytope(p, rng, n_rand=reg_rand, n_leak=rl, eps_bulk=F(1, 100))
        reg_poses += np
        reg_leaks += nl
        max_leak_all = max(max_leak_all, ml)

    print("\n" + "=" * 84)
    print(f"[ALL PASS] 6/6 canonical + 8/8 adversarial regression polytopes verified:")
    print(f"  Canonical suite  : {tot_poses} contact poses (0 uncovered) | {tot_leaks} leak checks (0 leaks)")
    print(f"  Regression suite : {reg_poses} contact poses (0 uncovered) | {reg_leaks} leak checks (0 leaks)")
    print(f"  Max leakage shortfall (r_c - r_chart)/max(scale, r_c): {max_leak_all:.3e} (mixed tol=1.00e-11)")
    print("  Exact chart counts verified: Oct(2), Dod(2), Ico(2), Cuboct(3: SV+TV+EE), Cube(2), Tet(2)")
    print("=" * 84)


if __name__ == "__main__":
    main()

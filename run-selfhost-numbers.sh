#!/bin/sh
# Stone 69 proof: the interpreter reads exactly — the
# generated and hand-aimed number battery.
#
# Stone 67 brought the front end's number reader to
# correct rounding and recorded, plainly, that the
# self-host interpreter (selfhost/nifla-in-nifla.nifla)
# still read with its own older fold — whole plus
# fraction-over-scale — and missed at extreme scales:
# the tiny fraction one ulp high, the 303-digit literal
# several ulp low. Stone 69 carries the same exact
# reading (the keeper of Stone 66, the single correct
# rounding of Stone 67) into the interpreter's own
# textToNumber, and this gate is its proof: every case
# is one literal standing in its own `say <lit>` file,
# and four readings of it must agree —
#
#   the Swift interpreter (./nifla, the seed) running
#     the file — its said line is the value it read;
#   the self-host interpreter, compiled with niflac,
#     running the same file — stdout, stderr and exit
#     compared byte for byte with the seed's;
#   the front oracle (untouched src/Lexer.swift through
#     tools/front-oracle.swift) in tokens mode;
#   the Nifla-written front end in tokens mode —
#     compared byte for byte with the oracle's whole
#     dump, and the number the dump names must be the
#     very text the seed said, so the front's reading
#     and the interpreters' reading are tied together,
#     not merely each to its own oracle.
#
# The fixed family is hand-aimed: the two literals that
# pinned the interpreter's fault (taken out of
# front-examples/boundary-tiny-fraction.nifla and
# boundary-long-number.nifla themselves), exact
# midpoints — ties at the 2^53 integer scale, beside 1,
# and at the subnormal quantum 2^-1075, where ties go
# to the even neighbour — exact subnormals and their
# neighbours, the overflow midpoint and its neighbours,
# the largest number, underflow past the smallest
# subnormal, and long digit strings. The generated
# families are seeded (python's random.Random with
# fixed seeds, so the same cases are made on every run
# and any failure reproduces exactly from its family
# and index): deep fractions at scales down past
# 1e-340, whole strings in overflow country, and mixed
# strings up to 400 digits.
#
# Prints per-family counts and PASS or FAIL.

set -u
cd "$(dirname "$0")"

./build.sh >/dev/null || { echo "FAIL: build.sh failed"; exit 1; }

# Find swiftc the way build.sh does.
SWIFTC="${SWIFTC:-}"
if [ -z "$SWIFTC" ]; then
    if command -v swiftc >/dev/null 2>&1; then
        SWIFTC="$(command -v swiftc)"
    elif [ -x /opt/swift/usr/bin/swiftc ]; then
        SWIFTC=/opt/swift/usr/bin/swiftc
    elif [ -x "$HOME/swift/usr/bin/swiftc" ]; then
        SWIFTC="$HOME/swift/usr/bin/swiftc"
    elif [ -x "$HOME/workspace/turtle-browser/harness-038/toolchain/swift-6.0.3-RELEASE-ubuntu24.04/usr/bin/swiftc" ]; then
        SWIFTC="$HOME/workspace/turtle-browser/harness-038/toolchain/swift-6.0.3-RELEASE-ubuntu24.04/usr/bin/swiftc"
    else
        echo "FAIL: no swiftc found (set SWIFTC=/path/to/swiftc)"
        exit 1
    fi
fi

SCRATCH="$(mktemp -d)"
trap 'rm -rf "$SCRATCH"' EXIT

echo "Building the oracle (untouched src/Lexer.swift + src/Parser.swift + tools/front-oracle.swift)..."
"$SWIFTC" src/Lexer.swift src/Parser.swift tools/front-oracle.swift -o "$SCRATCH/front-oracle" || { echo "FAIL: the oracle did not build"; exit 1; }

echo "Compiling the front end (selfhost/nifla-front.nifla) with niflac..."
if ! timeout 600 ./niflac selfhost/nifla-front.nifla -o "$SCRATCH/nifla-front" > "$SCRATCH/front-build.log" 2>&1; then
    echo "FAIL: niflac could not compile the front end:"
    cat "$SCRATCH/front-build.log"
    exit 1
fi

echo "Compiling the self-host interpreter (selfhost/nifla-in-nifla.nifla) with niflac..."
if ! timeout 600 ./niflac selfhost/nifla-in-nifla.nifla -o "$SCRATCH/nifla-in-nifla" > "$SCRATCH/selfhost-build.log" 2>&1; then
    echo "FAIL: niflac could not compile the self-host interpreter:"
    cat "$SCRATCH/selfhost-build.log"
    exit 1
fi

SEED=./nifla
SELFHOST="$SCRATCH/nifla-in-nifla"
ORACLE="$SCRATCH/front-oracle"
FRONT="$SCRATCH/nifla-front"

# Generate the cases. Fixed seeds: the same files on
# every run, so a failure reproduces exactly from its
# family and index (the file names carry both).
python3 - "$SCRATCH" <<'PYEOF'
import os
import random
import sys

scratch = sys.argv[1]

def dyadic(num, k):
    # The exact decimal text of num / 2^k, by whole
    # arithmetic: num / 2^k == (num mod 2^k) * 5^k / 10^k
    # past the point.
    whole = num // (2 ** k)
    rem = num % (2 ** k)
    if k == 0 or rem == 0:
        return str(whole)
    frac = str(rem * (5 ** k)).rjust(k, "0")
    return f"{whole}.{frac}"

def fixture_literal(path):
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line.startswith("let x = "):
            return line[len("let x = "):]
    raise SystemExit(f"FAIL: no literal found in {path}")

fixed = []
def add(name, lit):
    fixed.append((name, lit))

# The two literals that pinned the interpreter's fault,
# taken out of the fixtures themselves.
add("fault-tiny-fraction", fixture_literal("front-examples/boundary-tiny-fraction.nifla"))
add("fault-long-number", fixture_literal("front-examples/boundary-long-number.nifla"))

# Exact midpoints at the 2^53 integer scale: odd steps
# past a power of two are exactly halfway between two
# whole numbers a Double can hold, and ties go to the
# even neighbour.
for v in (2**53 - 1, 2**53, 2**53 + 1, 2**53 + 3, 2**53 + 5, 2**54 + 2, 2**54 + 6):
    add(f"tie-int-{v}", str(v))

# Exact midpoints and exact steps beside 1 and beside
# one half, written out in full decimal.
add("tie-one-up-half", dyadic(2**53 + 1, 53))      # 1 + 2^-53
add("tie-one-up-3half", dyadic(2**53 + 3, 53))     # 1 + 3*2^-53
add("exact-one-up", dyadic(2**52 + 1, 52))         # 1 + 2^-52
add("tie-one-down-half", dyadic(2**54 - 1, 54))    # 1 - 2^-54
add("tie-half-up-half", dyadic(2**53 + 1, 54))     # 1/2 + 2^-54
add("tie-half-up-3half", dyadic(2**53 + 3, 54))    # 1/2 + 3*2^-54
add("tie-3half-up", dyadic(3 * 2**51 + 1, 52))     # 3/2 + 2^-52

# Exact midpoints at the subnormal quantum: odd
# multiples of 2^-1075 stand exactly halfway between
# two subnormals (or between zero and the smallest),
# and ties go to the even neighbour.
for m in (1, 3, 5, 7, 9):
    add(f"tie-subnormal-{m}", dyadic(m, 1075))
# Exact subnormals themselves.
for m in (1, 2, 3, 5, 100):
    add(f"exact-subnormal-{m}", dyadic(m, 1074))
# Subnormal and underflow edges in short written form.
add("subnormal-4e-324", "0." + "0" * 323 + "4")
add("subnormal-5e-324", "0." + "0" * 323 + "5")
add("underflow-2e-324", "0." + "0" * 323 + "2")
add("deep-1e-320", "0." + "0" * 319 + "1")
add("deep-25e-322", "0." + "0" * 320 + "25")
add("underflow-1e-400", "0." + "0" * 399 + "1")
add("underflow-1e-401", "0." + "0" * 400 + "1")

# The overflow midpoint and its neighbours: at
# 2^1024 - 2^970 the tie goes to the even side, which
# is past the top — infinity; one less is the largest
# number there is.
add("overflow-midpoint", str(2**1024 - 2**970))
add("overflow-midpoint-minus1", str(2**1024 - 2**970 - 1))
add("overflow-midpoint-plus1", str(2**1024 - 2**970 + 1))
add("largest-number", str(2**1024 - 2**971))
add("overflow-57", "17976931348623157" + "0" * 292)
add("overflow-58", "17976931348623158" + "0" * 292)
add("overflow-59", "17976931348623159" + "0" * 292)
add("huge-9s", "9" * 400)
add("huge-1e400", "1" + "0" * 400)

# Long digit strings, leading zeros, and plain cases.
add("long-whole-400", "1234567890" * 40)
add("long-frac-400", "0." + "1234567890" * 40)
add("long-point-mid", "1234567890" * 20 + "." + "9876543210" * 20)
add("deep-leading-zeros", "0." + "0" * 290 + "5")
add("pi-110", "3.141592653589793238462643383279502884197169399375105820974944592307816406286208998628034825342117067982148086513282306647")
add("zero", "0")
add("zero-frac", "0.000")
add("one", "1")
add("plain-half", "0.5")
add("plain-2p5", "2.5")
add("plain-3p5", "3.5")

fixed_dir = os.path.join(scratch, "fixed")
os.makedirs(fixed_dir)
for name, lit in fixed:
    with open(os.path.join(fixed_dir, f"{name}.nifla"), "wb") as f:
        f.write(f"say {lit}\n".encode("ascii"))

def digits(rng, n):
    return "".join(rng.choice("0123456789") for _ in range(n))

# Deep country: tiny fractions at scales down past
# 1e-340, and whole strings nothing can hold.
deep_dir = os.path.join(scratch, "deep")
os.makedirs(deep_dir)
rng = random.Random(69069)
for i in range(1, 121):
    if rng.random() < 0.6:
        lit = "0." + "0" * rng.randint(250, 340) + digits(rng, rng.randint(1, 30))
    else:
        lit = "0." + "0" * rng.randint(340, 420) + digits(rng, rng.randint(1, 20))
    with open(os.path.join(deep_dir, f"deep-{i:03d}.nifla"), "wb") as f:
        f.write(f"say {lit}\n".encode("ascii"))

# Huge country: whole strings around and past the
# overflow midpoint's scale.
huge_dir = os.path.join(scratch, "huge")
os.makedirs(huge_dir)
rng = random.Random(69070)
for i in range(1, 121):
    lit = digits(rng, rng.randint(280, 330))
    with open(os.path.join(huge_dir, f"huge-{i:03d}.nifla"), "wb") as f:
        f.write(f"say {lit}\n".encode("ascii"))

# Mixed country: long strings with the point anywhere,
# and ordinary strings at every length up to 60 digits.
mixed_dir = os.path.join(scratch, "mixed")
os.makedirs(mixed_dir)
rng = random.Random(69071)
for i in range(1, 121):
    if rng.random() < 0.5:
        lit = digits(rng, rng.randint(100, 400))
    else:
        lit = digits(rng, rng.randint(1, 60))
    if rng.random() < 0.6:
        pos = rng.randint(1, len(lit) - 1)
        lit = lit[:pos] + "." + lit[pos:]
    with open(os.path.join(mixed_dir, f"mixed-{i:03d}.nifla"), "wb") as f:
        f.write(f"say {lit}\n".encode("ascii"))

print(f"generated: fixed {len(fixed)}, deep 120, huge 120, mixed 120 (seeds 69069, 69070, 69071)")
PYEOF
[ $? -eq 0 ] || { echo "FAIL: case generation failed"; exit 1; }

fail=0
SUMMARY=""

# run_family <label> <dir> — every file is run four
# ways and all four readings must agree, as the header
# lays out.
run_family() {
    label="$1"
    dir="$2"
    fpass=0
    ftotal=0
    for f in "$dir"/*.nifla; do
        [ -f "$f" ] || continue
        ftotal=$((ftotal + 1))
        timeout 30 "$SEED" "$f" > "$SCRATCH/s.out" 2> "$SCRATCH/s.err"
        sc=$?
        timeout 30 "$SELFHOST" "$f" > "$SCRATCH/h.out" 2> "$SCRATCH/h.err"
        hc=$?
        timeout 30 "$ORACLE" tokens "$f" > "$SCRATCH/o.out" 2> "$SCRATCH/o.err"
        oc=$?
        timeout 30 "$FRONT" tokens "$f" > "$SCRATCH/f.out" 2> "$SCRATCH/f.err"
        fc=$?
        # The number the oracle's dump names, for tying
        # the front's reading to the seed's said line.
        onum=$(grep '^number ' "$SCRATCH/o.out" | head -n 1 | cut -d' ' -f2)
        ok=1
        [ "$sc" -eq "$hc" ] && cmp -s "$SCRATCH/s.out" "$SCRATCH/h.out" && cmp -s "$SCRATCH/s.err" "$SCRATCH/h.err" || ok=0
        [ "$oc" -eq "$fc" ] && cmp -s "$SCRATCH/o.out" "$SCRATCH/f.out" && cmp -s "$SCRATCH/o.err" "$SCRATCH/f.err" || ok=0
        [ "$sc" -eq 0 ] && [ "$oc" -eq 0 ] || ok=0
        [ -n "$onum" ] && [ "$(cat "$SCRATCH/s.out")" = "$onum" ] || ok=0
        if [ "$ok" -eq 1 ]; then
            fpass=$((fpass + 1))
        else
            echo "FAIL $f (seed exit $sc, selfhost exit $hc, oracle exit $oc, front exit $fc)"
            echo "--- the seed said:"; cat "$SCRATCH/s.out"
            echo "--- the self-host said:"; cat "$SCRATCH/h.out"
            echo "--- the oracle's number: $onum"
            echo "--- the front's dump:"; cat "$SCRATCH/f.out"
            echo "--- case:"; cat "$f"
            echo "---"
            fail=$((fail + 1))
        fi
    done
    echo "$label: $fpass/$ftotal"
    SUMMARY="$SUMMARY $label $fpass/$ftotal,"
}

run_family fixed "$SCRATCH/fixed"
run_family deep "$SCRATCH/deep"
run_family huge "$SCRATCH/huge"
run_family mixed "$SCRATCH/mixed"

echo "battery:$SUMMARY"
if [ "$fail" -eq 0 ]; then
    echo "PASS selfhost-numbers (Stone 69: the self-host interpreter's reading of every battery literal — the two fault literals, exact midpoints, subnormals, overflow and underflow edges, long digit strings, and the seeded families — agrees byte for byte with the Swift interpreter's, and the front end's token reading agrees with the front oracle's and names the same value)"
else
    echo "FAIL selfhost-numbers: $fail failure(s)"
    exit 1
fi

#!/bin/sh
# Stone 72 proof: the finders come home.
#
# tools/finders.nifla is the driver's tool-finding
# helpers — findAssembler (src/Compiler.swift) and
# findLLVMTool (src/BareCompilerARM.swift) — ported
# into Nifla, probing the system through runprogram
# (Stone 71). This proof builds a Swift oracle from
# the untouched toolchain sources and the Nifla port
# with niflac, then runs both over a battery of
# controlled environments and requires their answers
# to agree byte for byte, exit codes included.
#
# The oracle: findLLVMTool is private to its file,
# so the oracle is built from a scratch copy of
# src/BareCompilerARM.swift with tools/finders-oracle.swift
# appended (a small @main fragment asking one
# question); the copy's first bytes are verified
# against the original before compiling. The src/
# originals are never touched.
#
# The battery controls the environment rather than
# depending on this bench's real tools: every case
# builds a fresh scratch world (stub executables,
# plain non-executable files, empty folders, a fake
# HOME carrying fabricated toolchain trees) and runs
# both sides under env -i with exactly that case's
# HOME / PATH / CC. The LLVM cases mostly use a stub
# tool name, so the real /usr/bin can never leak in.
#
# Prints PASS or FAIL.

set -u
cd "$(dirname "$0")"
fail() { echo "FAIL finders: $1"; exit 1; }

./build.sh >/dev/null || fail "build.sh failed"
[ -x ./niflac ] || fail "niflac was not built"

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
        fail "no swiftc found (set SWIFTC=/path/to/swiftc)"
    fi
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# The oracle, from the untouched sources (see header).
cp src/BareCompilerARM.swift "$WORK/BareCompilerARM.swift" \
    || fail "the ARM source copy was not made"
cat tools/finders-oracle.swift >> "$WORK/BareCompilerARM.swift" \
    || fail "the oracle fragment was not appended"
ORIGBYTES=$(wc -c < src/BareCompilerARM.swift)
head -c "$ORIGBYTES" "$WORK/BareCompilerARM.swift" | cmp -s - src/BareCompilerARM.swift \
    || fail "the oracle's ARM copy does not begin with the original file, byte for byte"
"$SWIFTC" src/Lexer.swift src/Parser.swift src/Interpreter.swift \
    src/BareCompiler.swift src/Checker.swift src/Compiler.swift \
    "$WORK/BareCompilerARM.swift" -o "$WORK/finders-oracle" \
    || fail "the oracle did not build"
ORACLE="$WORK/finders-oracle"

# The port, compiled by the repo's normal flow.
./niflac tools/finders.nifla -o "$WORK/finders" >/dev/null \
    || fail "the Nifla finders did not compile"
PORT="$WORK/finders"

STUB="llvm-stub-72"
TOTAL=0
AGREED=0

# stub <path> <mode> — a file that is (755) or is
# not (644) executable.
stub() {
    mkdir -p "$(dirname "$1")"
    printf '#!/bin/sh\nexit 0\n' > "$1"
    chmod "$2" "$1"
}

# compare <label> <env assignments...> -- <args...>
# Runs oracle and port under env -i plus the given
# assignments, and compares stdout byte for byte
# and the exit codes.
compare() {
    label="$1"; shift
    envs=""
    while [ "$1" != "--" ]; do envs="$envs $1"; shift; done
    shift
    # envs is a controlled list built by this script.
    # shellcheck disable=SC2086
    env -i $envs "$ORACLE" "$@" >"$WORK/o.out" 2>"$WORK/o.err"; ocode=$?
    # shellcheck disable=SC2086
    env -i $envs "$PORT" "$@" >"$WORK/p.out" 2>"$WORK/p.err"; pcode=$?
    TOTAL=$((TOTAL + 1))
    [ "$ocode" = "$pcode" ] || fail "$label: exit codes differ (oracle $ocode, port $pcode)"
    cmp -s "$WORK/o.out" "$WORK/p.out" || fail "$label: the answers differ:
--- oracle ---
$(cat "$WORK/o.out")
--- port ---
$(cat "$WORK/p.out")"
    AGREED=$((AGREED + 1))
    echo "agree: $label -> $(cat "$WORK/o.out")"
}

newcase() {
    CASE="$WORK/case$TOTAL"
    mkdir -p "$CASE/home" "$CASE/p1" "$CASE/p2" "$CASE/p3"
}

T039() { echo "$1/home/workspace/turtle-browser/harness-039/toolchain/swift-6.0.3-RELEASE-ubuntu24.04/usr/bin"; }
T038() { echo "$1/home/workspace/turtle-browser/harness-038/toolchain/swift-6.0.3-RELEASE-ubuntu24.04/usr/bin"; }
QEMU() { echo "$1/home/qemu-root/usr/bin"; }

# ---------- findAssembler ----------

newcase; stub "$CASE/p1/cc" 755
compare "assembler: cc on PATH" "HOME=$CASE/home" "PATH=$CASE/p1:/usr/bin" -- assembler

newcase; stub "$CASE/p2/cc" 755
compare "assembler: cc in a later PATH folder" "HOME=$CASE/home" "PATH=$CASE/p1:$CASE/p2" -- assembler

newcase; stub "$CASE/p1/cc" 755; stub "$CASE/p2/cc" 755
compare "assembler: two PATH folders, first wins" "HOME=$CASE/home" "PATH=$CASE/p1:$CASE/p2" -- assembler

newcase; stub "$CASE/p1/cc" 644
compare "assembler: only a non-executable cc" "HOME=$CASE/home" "PATH=$CASE/p1" -- assembler

newcase
compare "assembler: cc nowhere" "HOME=$CASE/home" "PATH=$CASE/p1:$CASE/p2" -- assembler

newcase
compare "assembler: CC override, verbatim" "HOME=$CASE/home" "PATH=$CASE/p1" "CC=/no/such/place/cc-custom" -- assembler

newcase; stub "$CASE/p1/cc" 755
compare "assembler: CC override beats PATH" "HOME=$CASE/home" "PATH=$CASE/p1" "CC=custom-cc" -- assembler

newcase; stub "$CASE/p1/cc" 755
compare "assembler: CC set empty, PATH answers" "HOME=$CASE/home" "PATH=$CASE/p1" "CC=" -- assembler

newcase
compare "assembler: no CC, no PATH" "HOME=$CASE/home" -- assembler

newcase; mkdir -p "$CASE/p1/cc"
compare "assembler: a folder named cc" "HOME=$CASE/home" "PATH=$CASE/p1" -- assembler

newcase; stub "$CASE/p2/cc" 755
compare "assembler: PATH with empty pieces" "HOME=$CASE/home" "PATH=:$CASE/p2:" -- assembler

# ---------- findLLVMTool ----------

newcase; stub "$(T039 "$CASE")/$STUB" 755
compare "llvm: harness-039 only" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$(T039 "$CASE")/$STUB" 755; stub "$(T038 "$CASE")/$STUB" 755
compare "llvm: both harness trees, 039 wins" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$(T038 "$CASE")/$STUB" 755
compare "llvm: harness-038 only" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$(QEMU "$CASE")/$STUB" 755
compare "llvm: qemu-root only" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$(QEMU "$CASE")/$STUB" 755; stub "$CASE/p1/$STUB" 755
compare "llvm: qemu-root beats PATH" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$CASE/p1/$STUB" 755
compare "llvm: PATH only" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$CASE/p1/$STUB" 755; stub "$CASE/p2/$STUB" 755
compare "llvm: PATH twice, first wins" "HOME=$CASE/home" "PATH=$CASE/p1:$CASE/p2" -- llvm "$STUB"

newcase; stub "$(T039 "$CASE")/$STUB" 644; stub "$(T038 "$CASE")/$STUB" 755
compare "llvm: non-executable in 039, executable in 038" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "$STUB"

newcase
compare "llvm: absent everywhere" "HOME=$CASE/home" "PATH=$CASE/p1:$CASE/p2" -- llvm "$STUB"

newcase; stub "$CASE/p1/$STUB" 755
compare "llvm: HOME unset, PATH answers" "PATH=$CASE/p1" -- llvm "$STUB"

newcase
compare "llvm: HOME unset, absent everywhere" "PATH=$CASE/p1" -- llvm "$STUB"

newcase; stub "$(T038 "$CASE")/ld.lld" 755
compare "llvm: ld.lld in harness-038 only" "HOME=$CASE/home" "PATH=$CASE/p1" -- llvm "ld.lld"

echo "PASS finders (Stone 72: the Nifla finders agree with the Swift finders on $AGREED/$TOTAL controlled environments)"

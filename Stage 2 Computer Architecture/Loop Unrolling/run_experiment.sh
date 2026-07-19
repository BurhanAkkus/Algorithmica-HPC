#!/usr/bin/env bash
# Compile the loop-unrolling benchmark in all 4 flag combinations, run each,
# and collect its results into a dedicated CSV. Then build the combined plot.
#
#   flag axis 1: -fno-tree-vectorize   (real effect: changes u4/u8/u16 codegen)
#   flag axis 2: -fno-unroll-loops     (no measurable effect here; kept as a control axis)
#
# 2x2 matrix:
#   withoutFlags            -O2                                    (both compiler optims ON)
#   withNoTreeVectorizeFlag -O2 -fno-tree-vectorize
#   withNoUnrollLoopsFlag   -O2                 -fno-unroll-loops
#   bothFlags               -O2 -fno-tree-vectorize -fno-unroll-loops (cleanest ILP curve)
#
# Controlling for code alignment (why this script splits compilation):
#   The flags only belong on the KERNELS (libwork.c), not on the harness (main.c).
#   Compiling main.c with the flags changed its size, which shifted the kernels to
#   different link addresses and landed their hot loops on different 32-byte
#   alignments -- a ~10% confound with byte-identical machine code.
#   Fix: (1) compile main.c ONCE with fixed flags -> identical main.o everywhere;
#        (2) add -falign-functions=64 -falign-loops=32 so every kernel entry and
#            hot loop sits on a fixed boundary regardless of preceding code size.
set -euo pipefail
cd "$(dirname "$0")"

CC=${CC:-gcc}
BASE="-O2 -march=native"                       # kept consistent across all 4 builds
ALIGN="-falign-functions=64 -falign-loops=32"  # pin code/loop alignment (see header)
# matplotlib lives in the .algorithmica venv, not system python
PY=${PY:-../../.algorithmica/bin/python3}
[ -x "$PY" ] || PY=python3

# The harness is NOT part of the experiment: compile it once, fixed flags, so main.o
# is byte-identical in every link and contributes no size/alignment differences.
echo "==> compiling harness once: main.o ($BASE $ALIGN)"
# shellcheck disable=SC2086
$CC $BASE $ALIGN -c main.c -o main.o

# name                      extra flags (applied to the KERNELS only)
declare -a NAMES=(withoutFlags withNoTreeVectorizeFlag withNoUnrollLoopsFlag bothFlags)
declare -a FLAGS=(""          "-fno-tree-vectorize"    "-fno-unroll-loops"    "-fno-tree-vectorize -fno-unroll-loops")

for i in "${!NAMES[@]}"; do
    name=${NAMES[$i]}
    extra=${FLAGS[$i]}
    obj="libwork_${name}.o"
    bin="bench_${name}"
    echo "==> [$((i+1))/4] compiling kernels $name : $BASE $ALIGN $extra"
    # shellcheck disable=SC2086
    $CC $BASE $ALIGN $extra -c libwork.c -o "$obj"   # only libwork varies per combo
    $CC main.o "$obj" -o "$bin"                      # link against the shared harness

    echo "    running $bin ..."
    "./$bin"                       # writes results.csv in cwd
    mv results.csv "${name}.csv"
    echo "    -> ${name}.csv"
done

echo "==> plotting combined figure"
"$PY" mkplot_all.py
echo "done."

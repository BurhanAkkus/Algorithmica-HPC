#!/usr/bin/env bash
# Build and run the inlining experiment in two configs, then dump the codegen
# each result rests on.
#
# The experiment compares two kernels that differ ONLY in how the per-element
# callee is reached --
#
#   sum_inl : square() is always_inline, same TU  -> no call
#   sum_ext : square() lives in extern.c, no LTO   -> a real ABI-conformant call
#
# ...across two compile configs that differ by ONE flag, both at -O2:
#
#   scalar : -O2                     both kernels scalar imul; the ONLY difference
#                                    between them is the call  -> pure call overhead
#   vec    : -O2 -ftree-vectorize    sum_inl becomes 256-bit SIMD (8 ints/iter);
#                                    sum_ext STAYS scalar because the opaque call
#                                    is a barrier the vectorizer cannot cross
#
# We stay at -O2 on purpose and toggle vectorization with a single flag rather
# than jumping to -O3, so the two configs isolate exactly one variable each:
#   scalar          -> the cost of the call itself
#   vec vs scalar   -> the optimization (vectorization) the call blocked
#
# Controls carried over from the Loop Unrolling experiment:
#   1. Compile the harness (main.c) and callee (extern.c) ONCE with fixed flags.
#      They are not what varies; keeping them byte-identical means they inject no
#      code-size or alignment differences across configs.
#   2. Pin alignment: -falign-functions=64 -falign-loops=32. sum_inl and sum_ext
#      are different sizes, so their hot loops would otherwise land on different
#      32-byte offsets and add a placement artifact to the comparison.
#
# NO -flto anywhere: it would inline square_ext across the TU boundary and
# collapse sum_ext into sum_inl, destroying the comparison.
set -euo pipefail
cd "$(dirname "$0")"

CC=${CC:-gcc}
BASE="-O2 -march=native"
ALIGN="-falign-functions=64 -falign-loops=32"
WARN="-Wall -Wextra"

# compiled once -- not part of what the experiment varies
echo "==> compiling harness once: main.o ($BASE $ALIGN)"
# shellcheck disable=SC2086
$CC $BASE $ALIGN $WARN -c main.c   -o main.o
echo "==> compiling callee once (separate TU, no LTO): extern.o"
# shellcheck disable=SC2086
$CC $BASE $ALIGN $WARN -c extern.c -o extern.o

# name    extra flag applied to the KERNELS only
declare -a NAMES=(scalar vec)
declare -a FLAGS=(""      "-ftree-vectorize")

for i in "${!NAMES[@]}"; do
    name=${NAMES[$i]}
    extra=${FLAGS[$i]}
    obj="libwork_${name}.o"
    bin="bench_${name}"

    echo
    echo "==> [$((i+1))/${#NAMES[@]}] config '$name' : $BASE $ALIGN $extra"
    # shellcheck disable=SC2086
    $CC $BASE $ALIGN $WARN $extra -c libwork.c -o "$obj"
    $CC main.o "$obj" extern.o -o "$bin"

    # Materialize the codegen claims so the README's disassembly is reproducible.
    {
        echo "===== sum_inl ($BASE $extra) ====="
        objdump -d -M att --no-show-raw-insn "$obj" | awk '/<sum_inl>:/{p=1} p{print} /ret/{if(p)exit}'
        echo
        echo "===== sum_ext ($BASE $extra) ====="
        objdump -d -M att --no-show-raw-insn "$obj" | awk '/<sum_ext>:/{p=1} p{print} /ret/{if(p)exit}'
    } > "kernels_${name}.asm"

    echo "    running $bin -> ${name}.csv"
    "./$bin"
    mv results.csv "${name}.csv"
done

echo
echo "==> scalar.csv:"; cat scalar.csv
echo
echo "==> vec.csv:";    cat vec.csv
echo
echo "done. codegen in kernels_<config>.asm, timings in <config>.csv"

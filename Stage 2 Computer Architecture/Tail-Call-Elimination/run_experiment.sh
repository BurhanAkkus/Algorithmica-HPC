#!/usr/bin/env bash
# Build, verify, run and plot the tail-call-elimination experiment.
#
#   ./run_experiment.sh                 -> results_{off,on}.json, results.png
#   FORCE=1 ./run_experiment.sh         -> overwrite existing results for that tag
#   CPU=5 ./run_experiment.sh           -> pin to a different core
#   REPS=1000 ./run_experiment.sh       -> more timed windows per kernel
#
# REPS raises confidence in the _min.
# A tag keeps runs side by side instead of clobbering them -- which matters,
# because comparing a noisy-host run against a quiet one is what shows whether
# the _min floor is stable. Existing results are never overwritten without FORCE=1.
set -euo pipefail
cd "$(dirname "$0")"

TAG="${1:-}"
CPU="${CPU:-3}"
FORCE="${FORCE:-0}"
REPS="${REPS:-}"          # empty = harness default (BENCH_REPS, 100)
PY="../../.algorithmica/bin/python"
COMMON="../../common"

suffix=""; [ -n "$TAG" ] && suffix="_$TAG"
OFF_JSON="results_off${suffix}.json"
ON_JSON="results_on${suffix}.json"
PNG="results${suffix}.png"

if [ "$FORCE" != "1" ]; then
    for f in "$OFF_JSON" "$ON_JSON"; do
        if [ -e "$f" ]; then
            echo "refusing to overwrite $f" >&2
            echo "  pass a tag:  ./run_experiment.sh <tag>" >&2
            echo "  or force it: FORCE=1 $0 ${TAG}" >&2
            exit 1
        fi
    done
fi

# ---------------------------------------------------------------- 
# The harness and the driver are built once for each run.
# the difference is only how the libwork is compiled.
ALIGN="-falign-functions=64 -falign-loops=32"

echo "==> building"
g++ -O2 -std=c++17 -I"$COMMON" -c "$COMMON/benchmark.cpp" -o bench_common.o
g++ -O2 -std=c++17 -I"$COMMON" -c main.cpp              -o main.o
g++ -O2 -fno-inline-functions                             $ALIGN -c libwork.cpp -o libwork_on.o
g++ -O2 -fno-inline-functions -fno-optimize-sibling-calls $ALIGN -c libwork.cpp -o libwork_off.o
g++ main.o bench_common.o libwork_on.o  -lbenchmark -pthread -o bench_tce_on
g++ main.o bench_common.o libwork_off.o -lbenchmark -pthread -o bench_tce_off

# ---------------------------------------------------------- verify codegen
# The entire experiment rests on one build keeping its calls and the other not.
# A silent flag change would otherwise produce two identical binaries and a
# beautiful null result, so gate on it rather than trusting the flags.
echo "==> verifying codegen"
n_on=$(objdump -d libwork_on.o  | grep -c "call.*sum_" || true)
n_off=$(objdump -d libwork_off.o | grep -c "call.*sum_" || true)
echo "    libwork_on.o : $n_on call instructions (expect 0)"
echo "    libwork_off.o: $n_off call instructions (expect 3)"
[ "$n_on" -eq 0 ] || { echo "FAIL: TCE-on build still contains calls" >&2; exit 1; }
[ "$n_off" -eq 3 ] || { echo "FAIL: TCE-off build lost its calls" >&2; exit 1; }

for b in bench_tce_off bench_tce_on; do
    bad=$(objdump -d --demangle "$b" | awk '
        /<sum_(loop|acc|rec|acc_ref)\(/ && /:$/ {
            a = strtonum("0x" $1); if (a % 64) { print $2, a % 64 } }')
    [ -z "$bad" ] || { echo "FAIL: misaligned kernels in $b:" >&2; echo "$bad" >&2; exit 1; }
done
echo "    all kernel entries 64-byte aligned in both binaries"

# ------------------------------------------------------------------ run
# Pinned so the run stays on one core. Under WSL2 this binds a vCPU, not a
# physical core -- see common/README.md caveat 4 -- but it does stop guest-side
# migration. Use the same core for both builds or the comparison is confounded.
rep_flag=(); [ -n "$REPS" ] && rep_flag=(--benchmark_repetitions="$REPS")
echo "==> running (cpu $CPU${REPS:+, $REPS repetitions})"
taskset -c "$CPU" ./bench_tce_off "${rep_flag[@]}" --benchmark_out="$OFF_JSON" --benchmark_out_format=json
taskset -c "$CPU" ./bench_tce_on  "${rep_flag[@]}" --benchmark_out="$ON_JSON"  --benchmark_out_format=json

# ----------------------------------------------------------------- plot
echo "==> plotting"
"$PY" plot_results.py "$OFF_JSON" "$ON_JSON" "$PNG" 2>&1 | grep -v findfont || true

# ------------------------------------------------------------ reliability
# _cv is expected to look alarming (5-25%) at these defaults and is not the
# health signal -- see common/README.md caveat 6. Read _min against _median:
# close together means most windows were clean.
echo "==> reliability (_min vs _median; >10% means preemption in most windows)"
"$PY" - "$OFF_JSON" <<'PY'
import json, sys
d = {}
for b in json.load(open(sys.argv[1]))["benchmarks"]:
    agg = b["name"].rsplit("_", 1)[-1]
    if agg in ("min", "median"):
        d.setdefault(b["name"].split("/min_time")[0], {})[agg] = b["time/op"]
for k, v in sorted(d.items(), key=lambda x: (x[0].split("/")[0], int(x[0].split("/")[1]))):
    if {"min", "median"} <= v.keys():
        sp = (v["median"] - v["min"]) / v["min"] * 100
        print(f"    {k:>22} {sp:>6.1f}%{'   <-- suspect' if sp > 10 else ''}")
PY

echo
echo "wrote $OFF_JSON, $ON_JSON, $PNG"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

TAG="${1:-}"
CPU="${CPU:-3}"
FORCE="${FORCE:-0}"
REPS="${REPS:-}"
PY="../../.algorithmica/bin/python"
COMMON="../../common"

suffix=""; [ -n "$TAG" ] && suffix="_$TAG"
JSON="results${suffix}.json"
PNG="results${suffix}.png"

if [ "$FORCE" != "1" ] && [ -e "$JSON" ]; then
    echo "refusing to overwrite $JSON" >&2
    echo "  pass a tag:  ./run_experiment.sh <tag>" >&2
    echo "  or force it: FORCE=1 $0 ${TAG}" >&2
    exit 1
fi

ALIGN="-falign-functions=64 -falign-loops=32"

echo "==> building"
g++ -O2 -std=c++17 -I"$COMMON" -c "$COMMON/benchmark.cpp" -o bench_common.o
g++ -O2 -std=c++17 -I"$COMMON" -c main.cpp               -o main.o
g++ -O2 -fno-inline-functions $ALIGN -c callcost.cpp     -o callcost.o
g++ main.o bench_common.o callcost.o -lbenchmark -pthread -o bench_callcost

echo "==> verifying codegen"
report=$(objdump -d --demangle --no-show-raw-insn bench_callcost | awk '
    BEGIN {
        split("loop_sum loop_jmp loop_jmp2 loop_call_free loop_call", k, " ")
        for (i in k) { need[k[i]] = 1 }
        want_jmp["loop_jmp"] = 1; want_jmp["loop_jmp2"] = 2
        want_call["loop_call_free"] = 1; want_call["loop_call"] = 1
    }
    /^[0-9a-f]+ <.*>:$/ {
        fn = $2; sub(/^</, "", fn); sub(/[(>].*/, "", fn)
        cur = (fn in need) ? fn : ""
        next
    }
    cur == "" { next }
    $2 == "call" { calls[cur]++ }
    $2 ~ /^j/ && $3 ~ /^[0-9a-f]+$/ {
        a = strtonum("0x" substr($1, 1, length($1) - 1))
        t = strtonum("0x" $3)
        if (t < a) {
            loops[cur]++
            if (t % 32) printf "FAIL %s: loop top %x is not 32-byte aligned\n", cur, t
        } else if ($2 == "jmp") {
            jmps[cur]++
            if (t - a != 4) printf "FAIL %s: padded jmp spans %d bytes, expected 4\n", cur, t - a
        }
    }
    END {
        for (f in need) {
            if (!(f in loops)) printf "FAIL %s: no loop, the optimizer folded it away\n", f
            j = (f in jmps)  ? jmps[f]  : 0
            c = (f in calls) ? calls[f] : 0
            wj = (f in want_jmp)  ? want_jmp[f]  : 0
            wc = (f in want_call) ? want_call[f] : 0
            if (j != wj) printf "FAIL %s: %d padded jmps, expected %d\n", f, j, wj
            if (c != wc) printf "FAIL %s: %d calls, expected %d\n", f, c, wc
            printf "    %-16s %d loop  %d jmp  %d call\n", f, loops[f], j, c
        }
    }
' | sort)
echo "$report"
if echo "$report" | grep -q FAIL; then
    echo "codegen gate failed -- the kernels do not measure what they claim" >&2
    exit 1
fi

rep_flag=(); [ -n "$REPS" ] && rep_flag=(--benchmark_repetitions="$REPS")
echo "==> running (cpu $CPU${REPS:+, $REPS repetitions})"
taskset -c "$CPU" ./bench_callcost "${rep_flag[@]}" \
    --benchmark_out="$JSON" --benchmark_out_format=json

echo "==> plotting"
"$PY" plot_results.py "$JSON" "$PNG" 2>&1 | grep -v findfont || true

echo "==> reliability (_min vs _median; >10% means preemption in most windows)"
"$PY" - "$JSON" <<'PY'
import json, sys
d = {}
for b in json.load(open(sys.argv[1]))["benchmarks"]:
    agg = b["name"].rsplit("_", 1)[-1]
    if agg in ("min", "median"):
        d.setdefault(b["name"].split("/min_time")[0], {})[agg] = b["time/op"]
for k, v in sorted(d.items(), key=lambda x: (x[0].split("/")[0], int(x[0].split("/")[1]))):
    if {"min", "median"} <= v.keys():
        sp = (v["median"] - v["min"]) / v["min"] * 100
        print(f"    {k:>24} {sp:>6.1f}%{'   <-- suspect' if sp > 10 else ''}")
PY

echo
echo "wrote $JSON, $PNG"

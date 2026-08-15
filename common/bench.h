// A thin registration layer over Google Benchmark.
//
// GB does the timing, the iteration-count calibration, the statistics and the
// reporting. This header exists only so an experiment can register a kernel in
// one call instead of writing out a BENCHMARK function per kernel per size.
//
// USAGE
// -----
//   #include "bench.h"
//   extern "C" int sum_inl(const int*, size_t);
//
//   int main(int argc, char** argv) {
//       int* a = make_input(8192);
//       bench::add("sum_inl/8192", /*ops_per_rep=*/8192,
//                  [=](long reps) {
//                      int acc = 0;
//                      for (long r = 0; r < reps; r++) acc += sum_inl(a, 8192);
//                      benchmark::DoNotOptimize(acc);
//                  },
//                  /*verify=*/[=] { return sum_inl(a, 8192) == expected; });
//       return bench::run(argc, argv);
//   }
//
// WHY THE BODY TAKES `reps` AND RUNS THE LOOP ITSELF
// --------------------------------------------------
// A body of signature void() would put one std::function indirect call inside
// every timed iteration. For these experiments that is fatal: the whole point of
// the inlining benchmark is to measure what an indirect call costs, so burying
// one in the harness would swamp the effect being measured. With void(long reps)
// the body runs a whole batch, the rep loop inlines in the experiment's own TU,
// and the single type-erased call is amortized to nothing.
//
// The batch size is calibrated at startup so one batch takes roughly
// BENCH_BATCH_US microseconds. GB then treats a batch as its iteration.
//
// READING GB'S OUTPUT ON THIS MACHINE
// -----------------------------------
// Prefer the Time column and the time/op counter over the CPU column. This WSL2
// host's kernel reports a TSC frequency ~10% below the real one, and the guest's
// CPU-time accounting is derived from that bad constant -- `time` on a busy loop
// reports more `user` seconds than `real` seconds. Wall-clock Time is unaffected.
//
// READ THE _min ROW, NOT _mean
// ---------------------------
// One repetition is one timed window (GB takes a single pair of timestamps around
// the whole iteration loop -- iterations are NOT timed individually). Noise here
// is one-sided: preemption and host steal only ever add time. So the floor is the
// kernel's true cost and the mean is the floor plus a bias that averaging cannot
// remove -- measured at 3-8% on this machine.
//
// The defaults are therefore many SHORT windows: BENCH_REPS (100) repetitions of
// BENCH_MIN_TIME (1 ms) each. Under the ~1 ms scheduling quantum most windows are
// preemption-free, so the minimum over them lands on the floor. Verified: _min
// reproduces run-to-run within 0.12%, while _mean wanders 4.4%.
//
// Consequence: _cv is NOT a health signal at this window size (expect 5-25%). It
// measures window shortness, not machine noise. Compare _min to _median instead.
//
// Override with
//   ./bench --benchmark_min_time=0.5s               # GB's default, worse floor
//   ./bench --benchmark_repetitions=500
//   ./bench --benchmark_report_aggregates_only=false   # every repetition
//   ./bench --benchmark_out=results.json --benchmark_out_format=json
// A flag you pass always wins; the defaults are only applied when you do not.
//
// KNOBS (environment variables, so they never collide with GB's --benchmark_*)
//   BENCH_REPS      repetitions when --benchmark_repetitions is absent (default 100)
//   BENCH_MIN_TIME  seconds per timed window, when --benchmark_min_time is absent
//                   (default 0.001). Longer windows report a prettier _cv and a
//                   worse floor -- see common/README.md caveat 5.
//   BENCH_BATCH_US  target microseconds per timed batch   (default 10). Affects
//                   only std::function amortization, NOT noise.
//   BENCH_CPU       pin to this cpu; -1 disables pinning  (default: stay on the
//                   cpu we start on). This stops guest-side migration between
//                   vCPUs. It cannot pick a physical core -- that is a
//                   Windows-side setting, see common/processorAffinity.sh.
#pragma once

#include <benchmark/benchmark.h>

#include <cstddef>
#include <functional>
#include <string>

namespace bench {

// Runs `reps` iterations of the kernel under test.
using Body = std::function<void(long reps)>;
// Optional correctness check, run once before timing. Returning false aborts:
// a kernel the optimizer deleted benchmarks beautifully.
using Verify = std::function<bool()>;

// `ops_per_rep` is the unit results are normalized to -- element count for a
// reduction, key count for a search. Drives items_per_second and the time/op counter.
void add(std::string name, double ops_per_rep, Body body, Verify verify = nullptr);

// Hands off to Google Benchmark. Returns a process exit code.
int run(int argc, char** argv);

}  // namespace bench

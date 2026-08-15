// Registration layer over Google Benchmark. See bench.h for usage.
//
// Build (link into any experiment that provides kernels):
//   g++ -O2 -std=c++17 -I../../common -c ../../common/benchmark.cpp -o bench_common.o
//   g++ bench.o bench_common.o libwork.o -lbenchmark -pthread -o bench
//
// Compile this TU ONCE with fixed flags. It is the harness, not the subject --
// keeping it byte-identical across configs means it injects no code-size or
// alignment differences into a comparison

#include "bench.h"

#include <sched.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

namespace bench {
namespace {

struct Kernel {
    std::string name;
    double ops_per_rep;
    Body body;
    Verify verify;
    long reps = 0;  // calibrated once, then reused (see run_kernel)
};

std::vector<Kernel> g_kernels;
double g_batch_us = 10.0;
// One repetition is one timed window. Short windows are the whole point: host
// preemption arrives at roughly the scheduling quantum (~1 ms here), so a window
// under that is usually preemption-free and the minimum over many of them lands
// on the true floor. Measured on this machine with a fixed ALU kernel:
//
//   min_time   mean     min      cv
//   0.5 s      38.9 ns  38.2 ns  0.84 %   <- GB's default: best cv, worst floor
//   0.005 s    39.2 ns  37.1 ns  5.10 %
//   0.001 s    38.4 ns  37.0 ns  5.30 %   <- floor reached
//   0.0001 s   38.5 ns  37.0 ns  9.16 %   <- no further gain, cv now meaningless
//
// GB's default over-reports the floor by 3.2% and the mean by 5.1%. Note cv and
// accuracy move in OPPOSITE directions -- see common/README.md caveat 5.
double g_min_time = 0.001;
// 100 short windows cost 0.1 s per kernel, against 5 s for GB's 10 x 0.5 s --
// cheaper and more accurate at once, so there is no trade being made here.
long g_reps_default = 100;
int g_pinned_cpu = -1;

// Whether the user named a flag on the command line. Must be asked BEFORE
// benchmark::Initialize, which strips the flags it recognizes out of argv.
// We only supply our own defaults for flags the user did not set, because a
// per-benchmark setting beats the command-line flag in Google Benchmark -- so
// applying ours unconditionally would make --benchmark_repetitions do nothing.
bool has_flag(int argc, char** argv, const char* name) {
    const std::size_t n = std::strlen(name);
    for (int i = 1; i < argc; i++)
        if (std::strncmp(argv[i], name, n) == 0) return true;
    return false;
}

// Pin so the run stays on one core. Default is to stay on whichever cpu we
// already happen to be on rather than picking a number arbitrarily: this is a
// hybrid part, and under WSL2 the guest cannot tell a P-core from an E-core
// (CPUID leaf 0x1A reads zero, there is no cpu_core/cpu_atom PMU split, and the
// reported topology is synthetic), so any hardcoded choice would be a guess.
//
// Worth knowing: guest affinity binds to a vCPU, and the Windows hypervisor
// still places that vCPU on whatever physical core it likes. This prevents
// guest-side migration, not host-side. Confining the VM itself to P-cores is a
// Windows-side job -- see common/processorAffinity.sh -- though measurement here
// found `processors=N` in .wslconfig did far more for run-to-run spread than any
// affinity mask did.
int pin_cpu() {
    const char* e = std::getenv("BENCH_CPU");
    const int want = e ? static_cast<int>(std::strtol(e, nullptr, 10)) : sched_getcpu();
    if (want < 0) return -1;  // BENCH_CPU=-1 disables pinning

    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET(want, &set);
    if (sched_setaffinity(0, sizeof(set), &set) != 0) {
        std::fprintf(stderr, "bench: warning: could not pin to cpu %d: %s\n", want,
                     std::strerror(errno));
        return -1;
    }
    return want;
}


double statistic_min(const std::vector<double>& v) {
    return v.empty() ? 0.0 : *std::min_element(v.begin(), v.end());
}

long calibrate_reps(const Body& body, double target_us) {
    using clock = std::chrono::steady_clock;
    long reps = 1;
    while (reps < (1L << 40)) {
        const auto t0 = clock::now();
        body(reps);
        const double us = std::chrono::duration<double, std::micro>(clock::now() - t0).count();
        if (us >= target_us) {
            const double scaled = reps * (target_us / us);
            return std::max(1L, static_cast<long>(scaled + 0.5));
        }
        reps *= 2;
    }
    return reps;
}

void run_kernel(std::size_t idx, benchmark::State& state) {
    Kernel& k = g_kernels[idx];

    if (k.verify && !k.verify()) {
        state.SkipWithError("verification failed -- kernel returned the wrong result");
        return;
    }

    // Calibrate once and reuse across repetitions. Recalibrating per repetition
    // makes every repetition use a different batch size, so --benchmark_repetitions
    // reports the spread in the batch size rather than in the kernel: the Time
    // column's CV runs 8-32% while the normalized time/op sits near 1%.
    if (k.reps == 0) k.reps = calibrate_reps(k.body, g_batch_us);
    const long reps = k.reps;

    for (auto _ : state) k.body(reps);

    const double ops = static_cast<double>(state.iterations()) * reps * k.ops_per_rep;
    state.SetItemsProcessed(static_cast<std::int64_t>(ops));
    // kIsRate divides by elapsed seconds, kInvert flips it, so this reads out as
    // seconds per op and GB prints it with an SI prefix.
    state.counters["time/op"] =
        benchmark::Counter(ops, benchmark::Counter::kIsRate | benchmark::Counter::kInvert);
    state.counters["reps"] = static_cast<double>(reps);
}

}  // namespace

void add(std::string name, double ops_per_rep, Body body, Verify verify) {
    Kernel k;
    k.name = std::move(name);
    k.ops_per_rep = ops_per_rep;
    k.body = std::move(body);
    k.verify = std::move(verify);
    g_kernels.push_back(std::move(k));
}

int run(int argc, char** argv) {
    const bool user_set_reps = has_flag(argc, argv, "--benchmark_repetitions");
    const bool user_set_agg = has_flag(argc, argv, "--benchmark_report_aggregates_only");
    const bool user_set_min_time = has_flag(argc, argv, "--benchmark_min_time");

    benchmark::Initialize(&argc, argv);
    if (benchmark::ReportUnrecognizedArguments(argc, argv)) return 1;

    if (const char* v = std::getenv("BENCH_BATCH_US")) g_batch_us = std::strtod(v, nullptr);
    if (const char* v = std::getenv("BENCH_REPS")) g_reps_default = std::strtol(v, nullptr, 10);
    if (const char* v = std::getenv("BENCH_MIN_TIME")) g_min_time = std::strtod(v, nullptr);
    g_pinned_cpu = pin_cpu();

    if (g_pinned_cpu >= 0)
        std::printf("bench: pinned to cpu %d, ~%.1f us per timed batch\n", g_pinned_cpu,
                    g_batch_us);
    else
        std::printf("bench: NOT pinned -- guest-side migration between vCPUs is possible\n");
    // Repetitions default to >1 on purpose: one repetition is one timed window,
    // and a single window gives a number with no way to tell whether to believe
    // it. Many SHORT windows is the combination that works here -- see the table
    // by g_min_time above, and common/README.md caveat 5.
    // Report only the defaults actually applied: a flag the user passed wins, and
    // its value then lives inside GB rather than in these globals.
    std::printf("bench: ");
    if (!user_set_reps)
        std::printf("%ld repetitions", g_reps_default);
    else
        std::printf("repetitions per --benchmark_repetitions");
    if (!user_set_min_time)
        std::printf(", ~%.0f us per window", g_min_time * 1e6);
    else
        std::printf(", window per --benchmark_min_time");
    std::printf(" (BENCH_REPS, BENCH_MIN_TIME); read the _min row\n\n");

    for (std::size_t i = 0; i < g_kernels.size(); i++) {
        auto* b = benchmark::RegisterBenchmark(g_kernels[i].name,
                                               [i](benchmark::State& st) { run_kernel(i, st); })
                      ->Unit(benchmark::kNanosecond)
                      ->ComputeStatistics("min", statistic_min);
        if (!user_set_reps) b->Repetitions(g_reps_default);
        if (!user_set_min_time) b->MinTime(g_min_time);
        // Aggregates only, since 10 raw rows per kernel buries the summary. Pass
        // --benchmark_report_aggregates_only=false to see every repetition.
        if (!user_set_agg) b->ReportAggregatesOnly(true);
    }

    benchmark::RunSpecifiedBenchmarks();
    benchmark::Shutdown();
    return 0;
}

}  // namespace bench

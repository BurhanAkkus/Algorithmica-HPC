// Benchmark driver for the tail call elimination experiment.
// The question, the reasoning and the predictions live in README.md.
//
// BUILD
//   g++ -O2 -std=c++17 -I../../common -c ../../common/benchmark.cpp -o bench_common.o
//   g++ -O2 -std=c++17 -I../../common -c main.cpp -o main.o
//   g++ -O2 -fno-inline-functions                             -c libwork.cpp -o libwork_on.o
//   g++ -O2 -fno-inline-functions -fno-optimize-sibling-calls  -c libwork.cpp -o libwork_off.o
//   g++ main.o bench_common.o libwork_on.o  -lbenchmark -pthread -o bench_tce_on
//   g++ main.o bench_common.o libwork_off.o -lbenchmark -pthread -o bench_tce_off
//
// Read the _min row's time/op. See common/README.md caveats 5 and 6 for why.

#include "bench.h"

#include <string>

long sum_rec(long n);
long sum_acc(long n, long p);
long sum_acc_ref(long n, long* p);
long sum_loop(long n, long seed);

namespace {

long expected(int n) { return static_cast<long>(n) * (n + 1) / 2; }

// A zero the compiler cannot fold away.
//
// Successive calls in a timed body are otherwise independent, so with a 512-entry
// reorder buffer the CPU runs several of them at once and the result measures
// cross-call throughput rather than per-level latency.
//
int zero_mask() {
    int z = 0;
    asm volatile("" : "+r"(z));
    return z;
}

// 8/16/32 bracket the 32-entry return-stack buffer: 8 and 16 fit inside it, 32
// sits at the boundary. Everything from 128 up is the post-RSB plateau, then the
// cache thresholds (48 KB L1d at ~3k frames, 2 MB L2 at ~131k).
const int kDepths[] = {8, 16, 32, 128, 512, 4096, 32768, 131072, 400000};

std::string name(const char* kernel, int n) {
    return std::string(kernel) + "/" + std::to_string(n);
}

}  // namespace

int main(int argc, char** argv) {
    // Registered grouped by depth so the four kernels sit adjacent in the output
    // and compare directly at equal n.
    for (int n : kDepths) {
        const long want = expected(n);

        // Every body serializes the same way
        // Feeding `arg & zero_mask()` into the next call forces a real dependency: at run
        // time the AND yields 0 so the argument is unchanged, but the empty asm hides the
        // value from the optimizer, so the AND survives as an instruction and call r+1
        // cannot issue until call r has produced its result.
        bench::add(name("sum_rec", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += sum_rec(n + (long)(a & z));
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return sum_rec(n) == want; });

        bench::add(name("sum_acc", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += sum_acc(n + (long)(a & z), 0);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return sum_acc(n, 0) == want; });

        // sum_acc_ref accumulates THROUGH the pointer, so it is not idempotent:
        bench::add(name("sum_acc_ref", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) {
                            long p = 0;
                            a += sum_acc_ref(n + (long)(a & z), &p);
                       }
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] {
                       long p = 0;
                       return sum_acc_ref(n, &p) == want;
                   });

        bench::add(name("sum_loop", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += sum_loop(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return sum_loop(n, 0) == want; });
    }

    return bench::run(argc, argv);
}

#include "bench.h"

#include <string>

long loop_sum(long n, long seed);
long loop_jmp(long n, long seed);
long loop_jmp2(long n, long seed);
long loop_call_free(long n, long seed);
long loop_call(long n, long seed);

namespace {

int zero_mask() {
    int z = 0;
    asm volatile("" : "+r"(z));
    return z;
}

long triangular(int n) { return static_cast<long>(n) * (n + 1) / 2; }

const int kSizes[] = {256, 1024, 4096, 16384};

std::string name(const char* kernel, int n) {
    return std::string(kernel) + "/" + std::to_string(n);
}

}  // namespace

int main(int argc, char** argv) {
    for (int n : kSizes) {
        const long want = triangular(n);

        bench::add(name("loop_sum", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += loop_sum(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return loop_sum(n, 0) == want; });

        bench::add(name("loop_jmp", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += loop_jmp(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return loop_jmp(n, 0) == want; });

        bench::add(name("loop_jmp2", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += loop_jmp2(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return loop_jmp2(n, 0) == want; });

        bench::add(name("loop_call_free", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += loop_call_free(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return loop_call_free(n, 0) == want; });

        bench::add(name("loop_call", n), n,
                   [n](long reps) {
                       long a = 0;
                       const int z = zero_mask();
                       for (long r = 0; r < reps; r++) a += loop_call(n, a & z);
                       benchmark::DoNotOptimize(a);
                   },
                   [n, want] { return loop_call(n, 0) == want; });
    }

    return bench::run(argc, argv);
}

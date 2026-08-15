#define OPAQUE(x) asm volatile("" : "+r"(x))
#define TAKEN_JMP asm volatile("jmp 1f\n\tnop\n\tnop\n1:")

__attribute__((noinline)) long nop_fn(long x) {
    OPAQUE(x);
    return x;
}

long loop_sum(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++)
        sum += i;
    return sum;
}

long loop_jmp(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++) {
        TAKEN_JMP;
        sum += i;
    }
    return sum;
}

long loop_jmp2(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++) {
        TAKEN_JMP;
        sum += i;
        TAKEN_JMP;
    }
    return sum;
}

long loop_call_free(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++) {
        sum += i;
        nop_fn(sum);
    }
    return sum;
}

long loop_call(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++)
        sum = nop_fn(sum) + i;
    return sum;
}

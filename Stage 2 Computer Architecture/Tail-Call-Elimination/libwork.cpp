#define UNLIKELY(x) __builtin_expect(!!(x), 0)

long sum_rec(long n) {
    if (UNLIKELY(n == 0))
        return 0;
    return sum_rec(n - 1) + n;
}

long sum_acc(long n, long p) {
    if (UNLIKELY(n == 0))
        return p;
    return sum_acc(n - 1, p + n);
}

long sum_acc_ref(long n, long* p) {
    if (UNLIKELY(n == 0))
        return *p;
    *p += n;
    return sum_acc_ref(n - 1, p);
}
// seed is sued to block serialization of sum_loop() calls.
// without it, consecutive calls have no interdependency
// and run concurrently.
long sum_loop(long n, long seed) {
    long sum = seed;
#pragma GCC unroll 1
    for (long i = 1; i <= n; i++)
        sum += i;
    return sum;
}

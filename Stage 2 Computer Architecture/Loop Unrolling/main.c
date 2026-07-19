#include <stdio.h>
#include <time.h>
#include <stdlib.h>
#include <assert.h>

extern long sum_u1(const int*, size_t);
extern long sum_u2(const int*, size_t);
extern long sum_u4(const int*, size_t);
extern long sum_u8(const int*, size_t);
extern long sum_u16(const int*, size_t);

long (*kernels[5])(const int*, size_t) = { sum_u1, sum_u2, sum_u4, sum_u8, sum_u16 };


double time_kernel(long (*f)(const int*, size_t), const int* a, size_t n,
                   long reps, int trials, long long ref) {
    long long acc = f(a, n);                       // warm-up (i-cache + data) AND validate
    if (acc != ref) { fprintf(stderr, "MISMATCH n=%zu got=%lld want=%lld\n", n, acc, ref); exit(1); }
    double best = 1e300;
    for (int t = 0; t < trials; t++) {
        struct timespec s, e;
        clock_gettime(CLOCK_MONOTONIC, &s);
        for (long r = 0; r < reps; r++) acc += f(a, n);
        clock_gettime(CLOCK_MONOTONIC, &e);
        double ns = (e.tv_sec - s.tv_sec)*1e9 + (e.tv_nsec - s.tv_nsec);
        double per = ns / ((double)reps * n);
        if (per < best) best = per;
    }
    volatile long sink = acc; (void)sink;     // keep acc live so nothing is elided
    return best;
}

int main(){

    size_t maxN = 200000000;
    long TOTAL = 1e9;
    int TRIALS = 5;
    double results[50][5];
    size_t sizes[50];                     // record the n actually measured
    int* a = malloc(maxN * sizeof(int));
    if (!a) { perror("malloc"); return 1;}
    for (size_t i = 0; i < maxN; i++) { a[i] = i+1; }
    int i = 0;
    for(size_t  n = maxN; n > 1e3; n/=2,i++){

        long long ref = 0;
        for (size_t i = 0; i < n; i++) {ref += a[i]; }
        printf("n=%zu ref=%lld\n", n, ref);

        sizes[i] = n;
        long reps = TOTAL / n;
        if (reps < 1) reps = 1;
        for (int k = 0; k < 5; k++)
        results[i][k] = time_kernel(kernels[k], a, n, reps, TRIALS, ref);
    }
    FILE* f = fopen("results.csv", "w");
    if (!f) { perror("fopen"); return 1; }
    fprintf(f, "n,u1,u2,u4,u8,u16\n");
    for (int j = 0; j < i; j++) {
        fprintf(f, "%zu", sizes[j]);               // the value the sweep actually used
        for (int k = 0; k < 5; k++) fprintf(f, ",%.5f", results[j][k]);
        fprintf(f, "\n");
    }

    fclose(f);
    return 0;
}
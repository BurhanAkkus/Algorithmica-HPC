#include <stdio.h>
#include <time.h>
#include <stdlib.h>

extern int sum_inl(const int*, size_t);
extern int sum_ext(const int*, size_t);

#define NK 2
int (*kernels[NK])(const int*, size_t) = { sum_inl, sum_ext };
const char* names[NK] = { "inl", "ext" };

typedef struct { double min, p50, p95, p99; } stats_t;

static int cmp_double(const void* a, const void* b){
    double x = *(const double*)a;
    double y = *(const double*)b;
    return (x > y) - (x < y);
}

// nearest-rank percentile, p in [0,100], on an ascending-sorted array
static double pct(const double* s, int n, double p){
    int idx = (int)(p/100.0 * (n - 1) + 0.5);
    if (idx < 0) idx = 0;
    if (idx >= n) idx = n - 1;
    return s[idx];
}

stats_t time_kernel(int (*f)(const int*, size_t), const int* a, size_t n,
                    long reps, int trials, long long ref) {
    long long acc = f(a, n);                       // warm-up (i-cache + data) AND validate
    if (acc != ref) { fprintf(stderr, "MISMATCH n=%zu got=%lld want=%lld\n", n, acc, ref); exit(1); }

    double* samp = malloc(trials * sizeof(double));
    if (!samp) { perror("malloc"); exit(1); }
    for (int t = 0; t < trials; t++) {
        struct timespec s, e;
        clock_gettime(CLOCK_MONOTONIC, &s);
        for (long r = 0; r < reps; r++) acc += f(a, n);
        clock_gettime(CLOCK_MONOTONIC, &e);
        double ns = (e.tv_sec - s.tv_sec)*1e9 + (e.tv_nsec - s.tv_nsec);
        samp[t] = ns / ((double)reps * n);
    }
    volatile long sink = acc; (void)sink;     // keep acc live so nothing is elided

    qsort(samp, trials, sizeof(double), cmp_double);
    stats_t r = { samp[0], pct(samp,trials,50), pct(samp,trials,95), pct(samp,trials,99) };
    free(samp);
    return r;
}

int main(){

    // Both fit into L1 cache. 
    size_t sizes_to_run[] = { 1024, 8192 };
    int NS = sizeof(sizes_to_run) / sizeof(sizes_to_run[0]);
    size_t maxN = 8192;
    
    
    int* a = malloc(maxN * sizeof(int));
    if (!a) { perror("malloc"); return 1;}
    for (size_t i = 0; i < maxN; i++) { a[i] = i % 100; }

    int TRIALS = 200;             // enough samples for a meaningful p95/p99
    long PER_TRIAL = 50000000;    // ~5e7 element-ops/trial: few ms, >> clock resolution
    stats_t results[2][NK];
    for (int i = 0; i < NS; i++) {
        size_t n = sizes_to_run[i];
        long long ref = 0;
        for (size_t o = 0; o < n; o++) {ref += a[o] * a[o]; }
        printf("n=%zu ref=%lld\n", n, ref);

        long reps = PER_TRIAL / n;
        if (reps < 1) reps = 1;
        for (int k = 0; k < NK; k++)
            results[i][k] = time_kernel(kernels[k], a, n, reps, TRIALS, ref);
    }
    FILE* f = fopen("results.csv", "w");
    if (!f) { perror("fopen"); return 1; }
    fprintf(f, "n,kernel,min,p50,p95,p99\n");            // long format: one row per (n,kernel)
    for (int j = 0; j < NS; j++)
        for (int k = 0; k < NK; k++)
            fprintf(f, "%zu,%s,%.5f,%.5f,%.5f,%.5f\n",
                    sizes_to_run[j], names[k],
                    results[j][k].min, results[j][k].p50,
                    results[j][k].p95, results[j][k].p99);

    fclose(f);
    return 0;
}
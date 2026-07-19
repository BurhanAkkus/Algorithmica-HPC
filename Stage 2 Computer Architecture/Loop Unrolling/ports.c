// Execution-port throughput probe.
//
// The unrolling analysis makes claims about how many ports can accept each
// instruction class ("3 load units", "N ALUs", "the shuffle ports are narrow").
// WSL2 exposes no PMU, so those cannot be read from counters -- but they can be
// measured directly: issue 12 INDEPENDENT instances of one instruction per
// iteration (distinct destination registers, fixed source registers) so nothing
// serializes on a dependency chain. Steady-state throughput is then set purely
// by how many execution ports accept that instruction.
//
// Build/run:  gcc -O2 -march=native ports.c -o ports && ./ports
//
// The ops/cycle column lands within ~3% of an integer for every class, which is
// also an independent check on the 4.70 GHz clock used elsewhere in the README:
// a wrong clock would scale all rows by the same factor and they would stop
// landing on integers simultaneously.
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define ITERS 20000000L
#define GHZ   4.70        // from the u1 latency calibration; validated by the integer landings

#define TIME(NAME, BODY)                                                     \
    do {                                                                     \
        double best = 1e300;                                                 \
        for (int t = 0; t < 7; t++) {                                        \
            struct timespec s, e;                                            \
            clock_gettime(CLOCK_MONOTONIC, &s);                              \
            for (long r = 0; r < ITERS; r++) { BODY; }                       \
            clock_gettime(CLOCK_MONOTONIC, &e);                              \
            double ns = (e.tv_sec-s.tv_sec)*1e9 + (e.tv_nsec-s.tv_nsec);     \
            double per = ns / ((double)ITERS * 12);                          \
            if (per < best) best = per;                                      \
        }                                                                    \
        printf("  %-32s %7.4f ns/op   %5.2f ops/cycle\n",                    \
               NAME, best, 1.0 / (best * GHZ));                              \
    } while (0)

#define CLOB_V "xmm0","xmm1","xmm2","xmm3","xmm4","xmm5","xmm6","xmm7",      \
               "xmm8","xmm9","xmm10","xmm11"
#define CLOB_G "rax","rbx","rcx","rdx","rsi","rdi","r8","r9","r10","r11","r12","r13"

// 12 independent ops, YMM destinations
#define V12Y(I, S)                                                           \
    __asm__ volatile(                                                        \
        I " " S ", %%ymm0\n\t"  I " " S ", %%ymm1\n\t"  I " " S ", %%ymm2\n\t"  \
        I " " S ", %%ymm3\n\t"  I " " S ", %%ymm4\n\t"  I " " S ", %%ymm5\n\t"  \
        I " " S ", %%ymm6\n\t"  I " " S ", %%ymm7\n\t"  I " " S ", %%ymm8\n\t"  \
        I " " S ", %%ymm9\n\t"  I " " S ", %%ymm10\n\t" I " " S ", %%ymm11\n\t" \
        ::: CLOB_V)

// 12 independent ops, XMM destinations (the forms the vectorized u4 loop uses)
#define V12X(I, S)                                                           \
    __asm__ volatile(                                                        \
        I " " S ", %%xmm0\n\t"  I " " S ", %%xmm1\n\t"  I " " S ", %%xmm2\n\t"  \
        I " " S ", %%xmm3\n\t"  I " " S ", %%xmm4\n\t"  I " " S ", %%xmm5\n\t"  \
        I " " S ", %%xmm6\n\t"  I " " S ", %%xmm7\n\t"  I " " S ", %%xmm8\n\t"  \
        I " " S ", %%xmm9\n\t"  I " " S ", %%xmm10\n\t" I " " S ", %%xmm11\n\t" \
        ::: CLOB_V)

int main(void) {
    int* a = aligned_alloc(64, 4096);
    if (!a) { perror("aligned_alloc"); return 1; }
    for (int i = 0; i < 1024; i++) a[i] = i;

    printf("execution-port throughput (12 independent ops/iter, best of 7, %.2f GHz)\n\n", GHZ);

    printf("scalar integer ALU:\n");
    TIME("addq r,r", __asm__ volatile(
        "addq %%r15,%%rax\n\t addq %%r15,%%rbx\n\t addq %%r15,%%rcx\n\t"
        "addq %%r15,%%rdx\n\t addq %%r15,%%rsi\n\t addq %%r15,%%rdi\n\t"
        "addq %%r15,%%r8\n\t  addq %%r15,%%r9\n\t  addq %%r15,%%r10\n\t"
        "addq %%r15,%%r11\n\t addq %%r15,%%r12\n\t addq %%r15,%%r13\n\t"
        ::: CLOB_G, "cc"));

    printf("\nload ports:\n");
    TIME("movslq mem,reg  (L1-resident)", __asm__ volatile(
        "movslq 0(%0),%%rax\n\t  movslq 8(%0),%%rbx\n\t  movslq 16(%0),%%rcx\n\t"
        "movslq 24(%0),%%rdx\n\t movslq 32(%0),%%rsi\n\t movslq 40(%0),%%rdi\n\t"
        "movslq 48(%0),%%r8\n\t  movslq 56(%0),%%r9\n\t  movslq 64(%0),%%r10\n\t"
        "movslq 72(%0),%%r11\n\t movslq 80(%0),%%r12\n\t movslq 88(%0),%%r13\n\t"
        :: "r"(a) : CLOB_G));

    printf("\nvector ALU:\n");
    TIME("vpaddq ymm,ymm,ymm", V12Y("vpaddq %%ymm14,", "%%ymm15"));
    TIME("vpaddq xmm,xmm,xmm", V12X("vpaddq %%xmm14,", "%%xmm15"));

    printf("\nshuffle class -- 128-bit forms (used by vectorized u4):\n");
    TIME("vpmovsxdq xmm,xmm", V12X("vpmovsxdq", "%%xmm15"));
    TIME("vpsrldq $8,xmm,xmm", V12X("vpsrldq $8,", "%%xmm15"));

    printf("\nshuffle class -- 256-bit forms (used by vectorized u16):\n");
    TIME("vpmovsxdq xmm,ymm", V12Y("vpmovsxdq", "%%xmm15"));
    TIME("vpshufb ymm,ymm,ymm", V12Y("vpshufb %%ymm14,", "%%ymm15"));
    TIME("vpsrldq $8,ymm,ymm", V12Y("vpsrldq $8,", "%%ymm15"));

    double best = 1e300;
    for (int t = 0; t < 7; t++) {
        struct timespec s, e;
        clock_gettime(CLOCK_MONOTONIC, &s);
        for (long r = 0; r < ITERS; r++)
            __asm__ volatile(
                "vextracti128 $1,%%ymm15,%%xmm0\n\t vextracti128 $1,%%ymm15,%%xmm1\n\t"
                "vextracti128 $1,%%ymm15,%%xmm2\n\t vextracti128 $1,%%ymm15,%%xmm3\n\t"
                "vextracti128 $1,%%ymm15,%%xmm4\n\t vextracti128 $1,%%ymm15,%%xmm5\n\t"
                "vextracti128 $1,%%ymm15,%%xmm6\n\t vextracti128 $1,%%ymm15,%%xmm7\n\t"
                "vextracti128 $1,%%ymm15,%%xmm8\n\t vextracti128 $1,%%ymm15,%%xmm9\n\t"
                "vextracti128 $1,%%ymm15,%%xmm10\n\t vextracti128 $1,%%ymm15,%%xmm11\n\t"
                ::: CLOB_V);
        clock_gettime(CLOCK_MONOTONIC, &e);
        double ns = (e.tv_sec-s.tv_sec)*1e9 + (e.tv_nsec-s.tv_nsec);
        double per = ns / ((double)ITERS * 12);
        if (per < best) best = per;
    }
    printf("  %-32s %7.4f ns/op   %5.2f ops/cycle\n", "vextracti128 $1,ymm,xmm", best, 1.0/(best*GHZ));

    free(a);
    return 0;
}

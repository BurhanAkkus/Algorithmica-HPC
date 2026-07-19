#include <stdio.h>
#include <time.h>

extern long work(long);

int main(){
    long n = 1000000000L;                
    long acc = 0;                         
    struct timespec start, end;           

    clock_gettime(CLOCK_MONOTONIC, &start);
    for (long i = 0; i < n; i++)
        acc = work(acc);
    clock_gettime(CLOCK_MONOTONIC, &end);

    double ns = (end.tv_sec - start.tv_sec) * 1e9
              + (end.tv_nsec - start.tv_nsec);

    printf("acc=%ld   ns/call=%.3f\n", acc, ns / n);
    return 0;
}
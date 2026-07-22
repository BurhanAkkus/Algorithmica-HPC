#include <stddef.h>
extern int square_ext(int);
static inline __attribute__((always_inline))
int square_inl(int x){ return x * x; }

int sum_inl(const int* a, size_t n){
    int s=0;
    for(size_t i = 0 ; i < n; i++){
        s+=square_inl(a[i]);
    }
    return s;
}


int sum_ext(const int* a, size_t n){
    int s = 0;
    for(size_t i = 0; i < n; i++){
        s += square_ext(a[i]);
    }
    return s;
}


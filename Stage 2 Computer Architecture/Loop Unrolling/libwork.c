#include <stddef.h>
long sum_u1(const int* a, size_t n){
    long s = 0;
    for(int i = 0; i < n; i++){
        s += a[i];
    }
    return s;
}

long sum_u2(const int* a, size_t n){
    long s1 = 0;
    long s2 = 0;
    int i = 0;
    for(; i + 1 < n; i+=2){
        s1 += a[i];
        s2 += a[i+1];
    }
    for(; i < n; i++){
        s1 += a[i];
    }
    return s1 + s2;
}


long sum_u4(const int* a, size_t n){
    long s1 = 0;
    long s2 = 0;
    long s3 = 0;
    long s4 = 0;
    int i = 0;
    for(; i + 3 < n; i+=4){
        s1 += a[i];
        s2 += a[i + 1];
        s3 += a[i + 2];
        s4 += a[i + 3];
    }
    
    for(; i < n; i++){
        s1 += a[i];
    }
    return s1 + s2 + s3 + s4;
}

long sum_u8(const int* a, size_t n){
    long s1 = 0;
    long s2 = 0;
    long s3 = 0;
    long s4 = 0;
    long s5 = 0;
    long s6 = 0;
    long s7 = 0;
    long s8 = 0;
    int i = 0;
    for( ; i  + 7 < n; i+=8){
        s1 += a[i];
        s2 += a[i + 1];
        s3 += a[i + 2];
        s4 += a[i + 3];
        s5 += a[i + 4];
        s6 += a[i + 5];
        s7 += a[i + 6];
        s8 += a[i + 7];
    }
    
    for(; i < n; i++){
        s1 += a[i];
    }
    return s1 + s2 + s3 + s4 + s5 + s6 + s7 + s8;
}

long sum_u16(const int* a, size_t n){
    long s1 = 0;
    long s2 = 0;
    long s3 = 0;
    long s4 = 0;
    long s5 = 0;
    long s6 = 0;
    long s7 = 0;
    long s8 = 0;
    long s9 = 0;
    long s10 = 0;
    long s11 = 0;
    long s12 = 0;
    long s13 = 0;
    long s14 = 0;
    long s15 = 0;
    long s16 = 0;
    int i = 0;
    for(; i + 15 < n; i+=16){
        s1 += a[i];
        s2 += a[i + 1];
        s3 += a[i + 2];
        s4 += a[i + 3];
        s5 += a[i + 4];
        s6 += a[i + 5];
        s7 += a[i + 6];
        s8 += a[i + 7];
        s9 += a[i + 8];
        s10 += a[i + 9];
        s11 += a[i + 10];
        s12 += a[i + 11];
        s13 += a[i + 12];
        s14 += a[i + 13];
        s15 += a[i + 14];
        s16 += a[i + 15];
    }
    for(; i < n; i++){
        s1 += a[i];
    }
    return s1 + s2 + s3 + s4 + s5 + s6 + s7 + s8 + s9 + s10 + s11 + s12 + s13 + s14 + s15 + s16;
}
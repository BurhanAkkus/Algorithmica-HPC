#!/bin/bash
#set W= the function you want to test.
W=$1
gcc -O2 -fno-pic -no-pie main.c $W/libwork.c -o $W/bench_static
# static-pic (PIE, one image)
gcc -O2 -fPIC -pie main.c $W/libwork.c -o $W/bench_pie
# PIC no Pie
gcc -O2 -fPIC -no-pie main.c $W/libwork.c -o $W/bench_pic_nopie
# dynamic (.so)
gcc -O2 -fPIC -c $W/libwork.c -o $W/libwork.o
gcc -shared $W/libwork.o -o $W/libwork.so
gcc -O2 -fPIC main.c -L$W -lwork -o $W/bench_dynamic


./$W/bench_static > /dev/null # throwaway: spins the clock up to full speed
echo "== static =="
for i in $(seq 5); do ./$W/bench_static; done
echo "== pie =="
for i in $(seq 5); do ./$W/bench_pie; done
echo "== fPic nopie=="
for i in $(seq 5); do ./$W/bench_pic_nopie; done
echo "== dynamic =="
for i in $(seq 5); do LD_LIBRARY_PATH=$W ./$W/bench_dynamic; done
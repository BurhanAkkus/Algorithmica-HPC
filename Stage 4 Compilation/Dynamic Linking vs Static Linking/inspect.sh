#!/bin/bash

W=$1

echo "== static (-fno-pic -no-pie) ==";  objdump -d $W/bench_static    | grep -A15 '<work>:'
echo "== pie (-fPIC -pie) ==";           objdump -d $W/bench_pie       | grep -A15 '<work>:'
echo "== pic_nopie (-fPIC -no-pie) ==";  objdump -d $W/bench_pic_nopie | grep -A15 '<work>:'
echo "== dynamic (.so, -fPIC -shared) =="; objdump -d $W/libwork.so    | grep -A15 '<work>:'


#!/bin/bash
for d in */; do
  W="${d%/}"
  [ -f "$W/libwork.c" ] || continue
  echo "######## $W ########"
  ./executeExperiment.sh "$W"
done 2>&1 | tee all_results.txt
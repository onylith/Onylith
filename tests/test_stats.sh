#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# src/stats.h alone: at full speed, and under ThreadSanitizer (side by side)
cd "$(dirname "$0")/.."; O=.cache/stats-t; mkdir -p $O; rm -f $O/bad
(clang++ -std=c++20 -O3 -Wall -mcpu=apple-m2 tests/test_stats.cpp -o $O/fast 2>$O/fast.err && $O/fast ${1:-10000000} $O/m.txt $O/d.json && python3 -I tests/prom.py $O/m.txt $O/d.json || { head -5 $O/fast.err; touch $O/bad; }) &
(clang++ -std=c++20 -O1 -g -fsanitize=thread tests/test_stats.cpp -o $O/tsan 2>$O/tsan.err && $O/tsan 200000 > $O/tsan.txt 2>&1 && ! grep -q ThreadSanitizer $O/tsan.txt && echo "ThreadSanitizer: 0 reports ($(head -1 $O/tsan.txt))" || { echo "ThreadSanitizer run WRONG"; head -20 $O/tsan.err $O/tsan.txt; touch $O/bad; }) & wait
[ ! -e $O/bad ]

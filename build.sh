#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# Builds everything of our own into bin/. Needs only Apple's Command Line Tools.
set -euo pipefail; cd "$(dirname "$0")"; mkdir -p bin
F="-std=c++20 -O3 -Wall -Wno-unused-function -fobjc-arc -mcpu=apple-m2 -DACCELERATE_NEW_LAPACK"
pids=(); clang++ $F -dynamiclib src/requant.cpp -o bin/librequant.dylib & pids+=($!)
clang++ $F src/bench_kernels.mm -framework Metal -framework Foundation -framework QuartzCore -o bin/bench_kernels & pids+=($!)
[ -f src/engine.mm ] && { clang++ $F src/engine.mm -framework Metal -framework Foundation -framework QuartzCore -framework Accelerate -o bin/engine & pids+=($!); }
clang++ $F src/texttool.mm -framework Foundation -o bin/texttool & pids+=($!)
clang++ $F src/texttool4.mm -framework Foundation -o bin/texttool4 & pids+=($!)
clang++ $F src/texttool6.mm -framework Foundation -o bin/texttool6 & pids+=($!)
[ -f src/texttool5.mm ] && { clang++ $F src/texttool5.mm -framework Foundation -o bin/texttool5 & pids+=($!); }
rc=0; for p in "${pids[@]}"; do wait $p || rc=1; done; [ $rc = 0 ] && echo built; exit $rc

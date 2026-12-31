# Tests

A part of the tests we use. First: `./build.sh && mkdir -p .cache/stats-t`

| Test | Needs |
|---|---|
| `python3 tests/test_reviewed.py`, `python3 tests/test_get.py`, `python3 tests/test_doctor.py`, `bash tests/test_stats.sh`, `bash tests/test_places.sh` | nothing more |
| `bash tests/test_install.sh` | the two packages of the same version in `release/`, from the releases page |
| `bash tests/test_page.sh`, after `test_stats.sh` | Google Chrome |
| `test_sampler.mm` | `clang++ -std=c++20 -O3 -fobjc-arc -mcpu=apple-m2 -DACCELERATE_NEW_LAPACK tests/test_sampler.mm -framework Metal -framework Foundation -framework QuartzCore -framework Accelerate -o .cache/sampler && .cache/sampler` |
| the others | a model; the first lines of each file say how |

The comparisons with the original models are not here: their reference files are over a gigabyte. Comments in the code sometimes name such files, or tools that only the author has.

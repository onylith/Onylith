#!/bin/bash
# Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
# How many experts fit on Macs with more memory; loads no model.
set -e; cd "$(dirname "$0")/.."; mkdir -p .cache; clang++ -std=c++20 -O1 -w -Isrc tests/test_places.mm -framework Foundation -framework Metal -o .cache/places; .cache/places

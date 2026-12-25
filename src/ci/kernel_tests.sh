#!/usr/bin/env bash
# M3 kernel CI job: build build/kernel from repository sources and run the
# McTT certificate suites. This job does NOT need the out-of-tree reference
# implementation ~/mctt; the differential corpus is checked against the
# in-repo expected outputs (generated from the reference harness earlier).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
cd "$root"

mkdir -p build/ci-tmp
tmp="$(mktemp -d build/ci-tmp/kernel.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT

# Exact kernel build identity used by CSR1 CERT.
nice -n 19 python3 build_kernel.py

# Kernel semantics must stay identical to the frozen expected outputs.
for corpus in manual random exhaustive; do
  ./build/kernel "tests/kernel/cases/corpus_${corpus}.txt" > "$tmp/${corpus}.out"
  diff -u "tests/kernel/expected/corpus_${corpus}.expected" "$tmp/${corpus}.out"
done

# C: CSR1 certificates + tamper negatives (builds a fresh CSR1 each run).
python3 tests/kernel/test_vc_translate.py
python3 tests/kernel/test_cases_bool.py
python3 tests/kernel/test_cases_enum.py
python3 tests/kernel/test_simp_bool.py
python3 tests/kernel/test_pc_selftest.py
python3 tests/m4/test_pc_verify.py
python3 tests/m4/test_pc_verify_source.py

# A/B/C evidence report; --require-kernel fails closed if the kernel is missing.
python3 tests/kernel/m3_acceptance.py --require-kernel

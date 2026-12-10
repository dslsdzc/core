#!/usr/bin/env bash
# Tiered local CI. Do NOT run --full for every edit.
#   --smoke : build + check + state audits + canary (default, ~2 min)
#   --fast  : PR layer (core/m4/suite/bootstrap), ~5-8 min
#   --full  : pre-merge/cutover only (selfhost/full-bootstrap/kernel), long
# Optional: CI_AREAS="m4 generics" overrides the --fast area list.
set -uo pipefail
cd "$(dirname "$0")/.."
MODE="${1:---smoke}"
FAIL=0

step() {
  echo ""
  echo "===== $* ====="
  "$@"
  rc=$?
  if [ $rc -ne 0 ]; then
    echo "LOCAL-CI FAIL: $* (rc=$rc)"
    FAIL=1
  fi
}

step nice -n 19 python3 build_selfhost_native.py
step env CI_SKIP_BUILD=1 CI_JOB_NAME=check nice -n 19 bash src/ci/run.sh
step python3 tests/harness/test_compiler_state_audit.py
step python3 tests/harness/test_state_dependencies.py
step bash tools/baseline/canary_check.sh

if [ "$MODE" = "--fast" ] || [ "$MODE" = "--full" ]; then
  step env CI_SKIP_BUILD=1 CI_JOB_NAME=bootstrap-tests nice -n 19 bash src/ci/run.sh
  for area in ${CI_AREAS:-core m4}; do
    step nice -n 19 python3 src/ci/run_tests.py --area "$area" --profile full
  done
  step env CI_SKIP_BUILD=1 CI_JOB_NAME=suite nice -n 19 bash src/ci/run.sh
fi

if [ "$MODE" = "--full" ]; then
  step env CI_SKIP_BUILD=1 CI_JOB_NAME=selfhost-tests nice -n 19 bash src/ci/run.sh
  step env CI_SKIP_BUILD=1 CI_JOB_NAME=full-bootstrap nice -n 19 bash src/ci/run.sh
  step env CI_SKIP_BUILD=1 CI_JOB_NAME=kernel-tests nice -n 19 bash src/ci/run.sh
fi

echo ""
if [ $FAIL -ne 0 ]; then
  echo "LOCAL-CI: FAIL ($MODE)"
  exit 1
fi
echo "LOCAL-CI: PASS ($MODE)"

#!/usr/bin/env bash
# Build Audit.v and check the axiom set against the allowlist.
#
# Usage: ./audit.sh [coqc]
#
# 允许清单只列当前审计确认的依赖。新增公理必须先审计并更新本文件；
# H10C_SAT_undec 是当前待根治的本地强假设，关闭后应从白名单移除。
set -euo pipefail
cd "$(dirname "$0")"
COQC="${1:-coqc}"

EXTERNAL="${EXTERNAL:-}"
if [ -z "$EXTERNAL" ]; then
  EXTERNAL="$(pwd)/external/coq-library-undecidability/theories"
fi
if [ ! -f "$EXTERNAL/TM/UTM.vo" ]; then
  echo "missing external library: $EXTERNAL/TM/UTM.vo" >&2
  echo "run ./external.sh first, or set EXTERNAL" >&2
  exit 1
fi

LOG="./.audit.log"
trap 'rm -f "$LOG"' EXIT
echo "building Audit.v..."
"$COQC" -R "$EXTERNAL" Undecidability -R . CoreGraphRice Audit.v >"$LOG" 2>&1
cat "$LOG"

python3 - "$LOG" <<'PY'
import re
import sys

ALLOWED = {
    "Classical_Prop.classic",
    "ClassicalEpsilon.constructive_indefinite_description",
    "Description.constructive_definite_description",
    "RiceExternal.H10C_SAT_undec",
}

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
found = set()
in_axioms = False
for line in lines:
    if line == "Axioms:":
        in_axioms = True
        continue
    if not in_axioms:
        continue
    if line.startswith(("  ", "\t")):
        continue
    if line == "" or line == "Closed under the global context" or line.startswith("Section variables"):
        in_axioms = False
        continue
    match = re.match(r"^([A-Za-z0-9_.]+) :", line)
    if match:
        found.add(match.group(1))
        continue
    in_axioms = False

unexpected = sorted(found - ALLOWED)
if unexpected:
    print("unexpected axioms:", ", ".join(unexpected), file=sys.stderr)
    sys.exit(1)
print("audit ok; axioms:", ", ".join(sorted(found)) if found else "(none)")
PY

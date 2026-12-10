#!/usr/bin/env bash
# Build Audit.v and check the axiom set against the allowlist.
#
# Usage: ./audit.sh [coqc]
#
# 允许清单只列当前审计确认的依赖。新增公理必须先审计并更新本文件；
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
}

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
found = set()
reports = 0
for i, line in enumerate(lines):
    if line == "Closed under the global context":
        reports += 1
    if line != "Axioms:":
        continue
    reports += 1
    j = i + 1
    block = set()
    while j < len(lines):
        row = lines[j]
        match = re.match(r"^([A-Za-z0-9_.]+)(?: +:|$)", row)
        if match:
            if ":" not in row and not (
                j + 1 < len(lines) and re.match(r"^\s+:", lines[j + 1])
            ):
                break
            block.add(match.group(1))
        elif not row.startswith((" ", "\t")):
            break
        j += 1
    if not block:
        sys.exit(f"could not parse axiom report at line {i + 1}")
    found.update(block)

if not reports:
    sys.exit("no Print Assumptions output found")
for name in ("tm_self_halting_undecidable", "tm_halting_undecidable"):
    try:
        start = lines.index("BEGIN " + name)
        end = lines.index("END " + name, start + 1)
    except ValueError:
        sys.exit("missing assumption report: " + name)
    if lines[start + 1:end] != ["Closed under the global context"]:
        sys.exit("expected a closed assumption report: " + name)

unexpected = sorted(found - ALLOWED)
if unexpected:
    print("unexpected axioms:", ", ".join(unexpected), file=sys.stderr)
    sys.exit(1)
print("audit ok; axioms:", ", ".join(sorted(found)) if found else "(none)")
PY

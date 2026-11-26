#!/usr/bin/env bash
# Fetch and build the subset of coq-library-undecidability needed by phase 2.
# Usage: ./external.sh [destination]
set -euo pipefail
cd "$(dirname "$0")"
DEST="${1:-external/coq-library-undecidability}"
if [ ! -d "$DEST" ]; then
  git clone --depth 1 --branch rocq-9.2 \
    https://github.com/uds-psl/coq-library-undecidability.git "$DEST"
fi
cd "$DEST/theories"
# Make sure `rocq` (not only `coqc`) is visible.
if command -v coqc >/dev/null 2>&1; then
  export PATH="$(dirname "$(command -v coqc)"):$PATH"
fi
make Makefile.rocq
make -f Makefile.rocq \
  TM/UTM.vo \
  TM/UTM_undec.vo \
  TM/SBTM_undec.vo \
  TM/Reductions/HaltTM_1_to_SBTM_HALT.vo
echo "external library ready: $(cd .. && pwd)"

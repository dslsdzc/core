#!/usr/bin/env bash
# Fetch and build the pinned subset of coq-library-undecidability needed by phase 2.
# Usage: ./external.sh [destination]
set -euo pipefail
cd "$(dirname "$0")"
DEST="${1:-external/coq-library-undecidability}"
EXT_REPO="https://github.com/uds-psl/coq-library-undecidability.git"
# 与 2026-11-29 的证明构建一致；升级外部库时同步改这里并重新审计。
EXT_COMMIT="c7257b736763d7b2bc3bd25ac47d5fb7ce749c9c"

if [ ! -d "$DEST/.git" ]; then
  git clone --no-checkout "$EXT_REPO" "$DEST"
fi

current="$(git -C "$DEST" rev-parse HEAD 2>/dev/null || true)"
if [ "$current" != "$EXT_COMMIT" ] || [ ! -d "$DEST/theories" ]; then
  git -C "$DEST" fetch --depth 1 origin "$EXT_COMMIT"
  git -C "$DEST" checkout --detach FETCH_HEAD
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
  TM/Reductions/HaltTM_1_to_SBTM_HALT.vo \
  FRACTRAN/Reductions/HaltTM_1_to_FRACTRAN_HALTING.vo \
  H10/FRACTRAN_DIO.vo \
  DiophantineConstraints/H10C.vo \
  DiophantineConstraints/Reductions/FRACTRAN_to_H10C_SAT.vo \
  Synthetic/ReducibilityFacts.vo \
  Synthetic/Definitions.vo \
  MuRec/Util/recalg.vo \
  MuRec/Util/ra_simul.vo \
  MuRec/Util/ra_univ.vo \
  MuRec/Util/RA_UNIV_HALT.vo \
  MuRec/Reductions/H10C_SAT_to_RA_UNIV_HALT.vo \
  MinskyMachines/Reductions/MM_to_MMA2.vo \
  TM/Reductions/MMA_HALTING_n_to_HaltTM_n.vo \
  TM/Reductions/mTM_to_TM.vo \
  TM/Reductions/Arbitrary_to_Binary.vo
echo "external library ready: $(cd .. && pwd) at $EXT_COMMIT"

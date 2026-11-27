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
echo "external library ready: $(cd .. && pwd)"

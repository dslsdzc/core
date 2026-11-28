#!/usr/bin/env bash
# Build CoreGraphRice with Rocq 9.2 / Coq 9.x.
# Usage: ./build.sh [coqc]
set -euo pipefail
cd "$(dirname "$0")"
COQC="${1:-coqc}"
# coq-library-undecidability 的 theories 目录。
# 可用 EXTERNAL=/path/to/coq-library-undecidability/theories ./build.sh 覆盖。
if [ -z "${EXTERNAL:-}" ]; then
  for candidate in \
    "$(pwd)/external/coq-library-undecidability/theories" \
    "/home/DslsDZC/data/tmp/opencode/clu/theories"; do
    if [ -f "$candidate/TM/UTM.vo" ] && [ -f "$candidate/TM/UTM_undec.vo" ] && [ -f "$candidate/TM/SBTM_undec.vo" ]; then
      EXTERNAL="$candidate"
      break
    fi
  done
fi
if [ -z "${EXTERNAL:-}" ] || [ ! -f "$EXTERNAL/TM/UTM.vo" ] || [ ! -f "$EXTERNAL/TM/UTM_undec.vo" ] || [ ! -f "$EXTERNAL/TM/SBTM_undec.vo" ]; then
  echo "missing external library: \$EXTERNAL/TM/UTM.vo" >&2
  echo "run ./external.sh first, or set EXTERNAL=/path/to/coq-library-undecidability/theories" >&2
  exit 1
fi
COQFLAGS=(-R "$EXTERNAL" Undecidability -R . CoreGraphRice)
FILES=(
  Base.v
  RiceExternal.v
  SBTMExternal.v
  FiniteAlphabet.v
  TM.v
  SBTMToTM.v
  SBTMToTMSim.v
  SBTMOutput.v
  TMToSBTM.v
  UniversalSBTM.v
  UniversalUndecidable.v
  TMCode.v
  UTMEncoding.v
  Graph.v
  GraphFacts.v
  GraphRewrite.v
  ProgramEncoding.v
  Encoding.v
  Simulation.v
  PathValidity.v
  GraphStepPreservation.v
  PathCounterexample.v
  GraphCompleteness.v
  OutputLength.v
  UniversalInterpreter.v
  UniversalInterpreterReader.v
  UniversalInterpreterPair.v
  UniversalInterpreterCounter.v
  UniversalInterpreterLoop.v
  UniversalInterpreterCycle.v
  UniversalInterpreterMover.v
  UniversalInterpreterSegment.v
  UniversalInterpreterRound.v
  GraphRice.v
  GraphTMCompile.v
  GraphHaltingSynthetic.v
  TuringEquivalence.v
  Diverge.v
  GraphHalting.v
  UniversalProgram.v
  EncodedOutput.v
  BinaryUniversal.v
  BinaryCompiler.v
  TMToExternal.v
  TMToBinary.v
  TMToSBTMBinary.v
  SBTMToBSMOutput.v
  BSMToMMOutput.v
  MMToMMAOutput.v
  MMAToLLOutput.v
  KrivineMMAExact.v
  LToUTMOutput.v
  CPSDecode.v
  RegsDecode.v
  TapeDecode.v
  UTMTapeDecode.v
  TMToBinaryDecode.v
  MMADecode.v
  ChainToUTM.v
  TMToUTMDecode.v
  GraphProgramOfTMOutput.v
  UniversalGraphProgramOutput.v
  UniversalPrefix.v
  UniversalPrefixComplete.v
  UniversalPrefixUMT.v
  UTMInputShape.v
  UniversalPrefixOutput.v
  UniversalPrefixTerm.v
  UTMDecode.v
  HaltTMToH10C.v
  UniversalRA.v
  GraphToH10C.v
  Examples.v
  CoreHDFGRefinement.v
  Audit.v
)
for f in "${FILES[@]}"; do
  echo "== $f"
  "$COQC" "${COQFLAGS[@]}" "$f"
done
echo "all done"

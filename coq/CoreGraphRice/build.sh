#!/usr/bin/env bash
# Build CoreGraphRice with Rocq 9.2 / Coq 9.x.
# Usage: ./build.sh [coqc]
set -euo pipefail
cd "$(dirname "$0")"
COQC="${1:-coqc}"
# make/coq_makefile 会调用同目录的 rocq；把它放进 PATH。
export PATH="$(dirname "$COQC"):$PATH"
# coq-library-undecidability 的 theories 目录。
# 可用 EXTERNAL=/path/to/coq-library-undecidability/theories ./build.sh 覆盖。
if [ -z "${EXTERNAL:-}" ]; then
  for candidate in \
    "$(pwd)/external/coq-library-undecidability/theories"; do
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
# 依赖顺序由 coq_makefile/coqdep 计算，避免手写 FILES 列表的顺序漂移。
# 2026-11-29 修复：旧的手写列表把 GraphRice.v 放在依赖它的文件之后，
# 干净检出上会因 .vo 不一致而失败。
COQ_MAKEFILE="$(dirname "$COQC")/coq_makefile"
if [ ! -x "$COQ_MAKEFILE" ]; then
  COQ_MAKEFILE="$(command -v coq_makefile)"
fi
"$COQ_MAKEFILE" -R "$EXTERNAL" Undecidability -R . CoreGraphRice \
  -o Makefile.coq $(ls -1 *.v)
make -f Makefile.coq COQC="$COQC"
echo "all done"

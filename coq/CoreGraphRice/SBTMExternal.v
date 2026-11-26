(* =====================================================================
   SBTMExternal.v — 复用 coq-library-undecidability 的 SBTM

   来源：https://github.com/uds-psl/coq-library-undecidability
   theories/TM/SBTM.v（MPL-2.0）。

   本文件把库模块 SBTM 别名为 SBTMExternal，使本项目后续的
   compile_sbtm 与库的 UTM 归约共享同一份类型定义。
   ===================================================================== *)

From Undecidability.TM Require Import SBTM.

Module SBTMExternal := SBTM.

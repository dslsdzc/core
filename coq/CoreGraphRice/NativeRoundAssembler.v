(* Assemble a second staged snapshot directly from the physical return
   tape. No host-side decode, list rearrangement, or rule lookup runs
   between calls to the original writeback state. *)
From Stdlib Require Import List Bool PeanoNat ZArith.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeTaggedCopy NativeResultLink NativeLookupReturn.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

(* All live symbols in the private layout are nonzero until the final
   pass. 41 stands for a future physical zero. 40 names the boundary of
   the new copy. 42–50 delimit disjoint source windows. 51–56 track the
   temporary frontier of individual jobs, so an earlier job cannot
   intercept a later job's return sweep. *)
Definition assembly_alphabet :=
  [6;7;8;9;12;14;15;16;17;18;19;25;26;27;28;29;31;32]
  ++ seq 40 18.
Definition without symbols alphabet :=
  filter (fun a => negb (existsb (Nat.eqb a) symbols)) alphabet.
Definition rewrite_walk q change dir alphabet :=
  map (fun a => GraphRule q a q (change a) dir) alphabet.

Fixpoint write_suffix q next bytes :=
  match bytes with
  | [] => []
  | [a] => [GraphRule q 0 next a GoLeft]
  | a::rest => GraphRule q 0 (S q) a GoRight :: write_suffix (S q) next rest
  end.

Record assembly_job := Assemble {
  job_control : nat;
  job_return : nat;
  job_mark : nat;
  job_open : list nat;
  job_copy : list nat;
  job_end : list (nat * list nat);
  job_skip : list (nat * list nat)
}.

Definition carry_rules q mark (ia : nat * nat) :=
  let '(i,a) := ia in
  [GraphRule (q+1) a (q+10+i) mark GoRight;
   GraphRule (q+10+i) 0 (q+2) a GoLeft]
  ++ copy_walk (q+10+i) GoRight assembly_alphabet.

Definition suffix_rules q (ia : nat * (nat * list nat)) :=
  let '(i,(_, bytes)) := ia in
  let from := q+20+8*i in
  copy_walk from GoRight assembly_alphabet ++ write_suffix from (q+3) bytes.

Definition start_suffix q state (ia : nat * (nat * list nat)) :=
  let '(i,(a,_)) := ia in GraphRule state a (q+20+8*i) a GoRight.

Definition enumerate {A} (xs : list A) := combine (seq 0 (length xs)) xs.
Definition assembly_code j :=
  let q := job_control j in let mark := job_mark j in
  let ends := enumerate (job_end j) in
  let skips := combine (seq (length ends) (length (job_skip j))) (job_skip j) in
  map (fun a => GraphRule q a (q+1) a GoRight) (job_open j) ++
  map (start_suffix q q) skips ++
  copy_walk q GoRight (without (job_open j ++ map fst (job_skip j)) assembly_alphabet) ++
  map (start_suffix q (q+1)) ends ++
  flat_map (carry_rules q mark) (enumerate (job_copy j)) ++
  [GraphRule (q+2) mark (q+1) mark GoRight;
   GraphRule (q+3) (job_return j) (q+4) (job_return j) GoRight] ++
  copy_walk (q+2) GoLeft (without [mark] assembly_alphabet) ++
  copy_walk (q+3) GoLeft (without [job_return j] assembly_alphabet) ++
  flat_map (suffix_rules q) (ends ++ skips).

(* Each job returns to the same source origin, except the last which
   returns to the protected rail just before it. The forwarding state is
   a single rightward hop into the next job's seeker. *)
Definition jobs :=
  [Assemble 5200 42 51 [42] [6;7] [(43,[27]); (46,[27])] [];
   Assemble 5300 42 52 [31] [6] [(48,[7;41;8])] [];
   Assemble 5400 42 53 [43] [6;7] [(45,[7;25])] [(46,[25])];
   Assemble 5500 42 54 [45;46] [6] [(44,[26])] [];
   Assemble 5600 42 55 [48] [6] [(49,[17]); (50,[18])] [];
   Assemble 5700 29 56 [44] [6;7] [(47,[9])] []].

(* A normal return to 42 lands one cell to its right. That cell may be a
   retired digit, the first live digit, or a field boundary. Rewind exactly
   one cell to let each next search start at 42. *)
Definition reenter q next := map
 (fun a => GraphRule (q+4) a next a GoLeft) assembly_alphabet.

Definition assembly_probe :=
  [GraphRule 1805 8 4900 8 GoRight; GraphRule 4900 31 4901 31 GoLeft;
   GraphRule 4900 32 4902 32 GoLeft; GraphRule 4901 29 4903 29 GoRight;
   GraphRule 4902 29 4910 29 GoRight; GraphRule 4903 8 4904 42 GoRight;
   GraphRule 4904 8 4905 43 GoRight; GraphRule 4905 17 4906 44 GoLeft;
   GraphRule 4906 7 4907 45 GoRight; GraphRule 4906 43 4907 46 GoRight;
   GraphRule 4907 44 4908 44 GoRight; GraphRule 4908 9 4909 47 GoRight;
   GraphRule 4909 31 4911 31 GoRight; GraphRule 4911 7 4912 48 GoRight;
   GraphRule 4912 17 4913 49 GoRight; GraphRule 4912 18 4913 50 GoRight;
   GraphRule 4913 0 4914 40 GoRight; GraphRule 4914 0 4915 41 GoRight;
   GraphRule 4915 0 4916 41 GoLeft; GraphRule 4916 42 5199 42 GoRight]
  ++ copy_walk 4900 GoRight (without [31;32] assembly_alphabet)
  ++ flat_map (fun q => copy_walk q GoLeft (without [29] assembly_alphabet)) [4901;4902]
  ++ copy_walk 4904 GoRight [6;7] ++ copy_walk 4905 GoRight [6;7]
  ++ copy_walk 4906 GoLeft [6] ++ copy_walk 4907 GoRight [6]
  ++ copy_walk 4908 GoRight [6;7]
  ++ copy_walk 4909 GoRight (without [31] assembly_alphabet)
  ++ copy_walk 4911 GoRight [6] ++ copy_walk 4912 GoRight [6]
  ++ copy_walk 4913 GoRight [28;14;15]
  ++ copy_walk 4916 GoLeft (without [42] assembly_alphabet).

(* Job 1 starts immediately after the marker written by preparation.
   Its other jobs search by their actual unique start marker. *)
Definition first_job_gate :=
  map (fun a => GraphRule 5199 a 5200 a GoLeft) assembly_alphabet.
Definition assembly_driver :=
  assembly_probe ++ first_job_gate ++
  flat_map assembly_code jobs ++
  flat_map (fun '(q,next) => reenter q next)
    [(5200,5300);(5300,5400);(5400,5500);(5500,5600);(5600,5700)] ++
  [GraphRule 5704 42 5800 42 GoLeft; GraphRule 5800 29 5801 29 GoLeft;
   GraphRule 5801 12 5802 12 GoRight;
   GraphRule 5802 40 5803 57 GoRight;
   GraphRule 5803 9 5804 9 GoLeft;
   GraphRule 5804 57 216 28 GoRight]
  ++ copy_walk 5801 GoLeft [28]
  ++ rewrite_walk 5802 (fun _ => 28) GoRight (without [40] assembly_alphabet)
  ++ rewrite_walk 5803 (fun a => if a =? 41 then 0 else a) GoRight [41;6;7;8;17;18;25;26;27]
  ++ copy_walk 5804 GoLeft [0;6;7;8;17;18;25;26;27].

Definition native_assembly_only := GraphProgram 1805 assembly_driver.
Definition native_round_interpreter := append_graph_rules staged_return_program assembly_driver.

(* A single symbolic tape model for the remaining five real jobs.
   Blocks range over all lists with the corresponding finite alphabet;
   nothing in these traces bounds lengths or precomputes dynamic numbers. *)
From Stdlib Require Import List Bool PeanoNat.
From CoreGraphRice Require Import Base TM GraphRewrite NativeLengthParser
  NativeUnaryCompare NativeRoundAssembler NativeRoundReentry NativeRoundPlans.
Import ListNotations.
Local Open Scope nat_scope.
Set Warnings "-abstract-large-number".

Lemma rail_subset : forall xs from to,
  on_rail xs from ->
  forallb (fun a => existsb (Nat.eqb a) to) from = true ->
  on_rail xs to.
Proof.
  intros xs from to Safe Check. rewrite forallb_forall in Check.
  eapply Forall_impl; [|exact Safe].
  intros a I. specialize (Check a I). apply existsb_exists in Check as (b & B & E).
  now apply Nat.eqb_eq in E as ->.
Qed.
Lemma rail_repeat : forall a n rail, In a rail -> on_rail (repeat a n) rail.
Proof. intros a n rail I. induction n; constructor; auto. Qed.

#[local] Ltac norm :=
  repeat (rewrite <- app_assoc || cbn [app]).
#[local] Ltac norm_in H :=
  repeat (rewrite <- app_assoc in H || cbn [app] in H).
#[local] Ltac rail :=
  first [solve [apply Forall_nil]
        |assumption
        |solve [eapply rail_subset; [eassumption|vm_compute; reflexivity]]
        |solve [apply rail_repeat; vm_compute; tauto]
        |solve [apply Forall_app; split; rail]
        |solve [apply Forall_cons; [vm_compute; tauto|rail]]].
#[local] Ltac drive :=
  cbn [p_job p_open p_close p_arm p_more p_last job_control
      job_mark job_copy job_return jnext jleft jhead jwrite jright pnext pleft
      phead_left phead_empty pwrite_left pwrite_right pright paint] in *.
#[local] Ltac tape :=
  first [solve [cbn [In]; tauto] | solve [vm_compute; tauto] |
         solve [unfold on_rail; rail] | match goal with |- ?G => idtac "FAILED RAIL:" G end; fail 1].

Section AnyFields.
Context (Q X H R Scrap Next Write Pad : list nat) (dir : direction) (left_exists : bool).
Hypothesis QT : on_rail Q [6;7].
Hypothesis XT : on_rail X [6;7].
Hypothesis HT : on_rail H [6].
Hypothesis RT : on_rail R [6;7].
Hypothesis ST : on_rail Scrap [6;7;8;9;12;14;15;16;19].
Hypothesis NT : on_rail Next [6].
Hypothesis WT : on_rail Write [6].
Hypothesis PT : on_rail Pad [28;14;15].

(* Q includes its terminator, so in the real layout old_state_frontier
   consists of a leading 51 plus Old. The write direction takes separate
   branches only at the closed delimiter. *)
Context (Old : list nat).
Hypothesis OldT : on_rail Old [51].
Hypothesis SkipLeft : forall pre tail past,
  on_rail (51::pre) (seek_rail jleft) ->
  on_rail tail assembly_alphabet ->
  on_rail (51::pre++[46]++tail) (return_rail jleft) ->
  arun (Cursor 5400 past (42::51::pre++46::tail))
       (Cursor 5500 past (42::51::pre++46::tail++[25])).
Definition need_left := if left_exists then 43::X++[45] else [46].
Definition left_painted := if left_exists then 43::repeat 53 (length X)++[45] else [46].
Definition left_output := if left_exists then X++[7;25] else [25].
Definition dclose := if direction_eq_dec dir GoLeft then 49 else 50.
Definition dbyte := if direction_eq_dec dir GoLeft then 17 else 18.

Definition o1 := [40;41;41]++Q++[27].
Definition o2 := o1++Next++[7;41;8].
Definition o3 := o2++left_output.
Definition o4 := o3++H++[26].
Definition o5 := o4++Write++[dbyte].
Definition o6 := o5++R++[9].
Definition frame1 := [42;51] ++ Old ++ need_left ++ H ++ [44] ++ R ++ [47] ++ Scrap ++ [31] ++ Next ++ [48] ++ Write ++ [dclose] ++ Pad ++ o1.
Definition frame2 := [42;51] ++ Old ++ need_left ++ H ++ [44] ++ R ++ [47] ++ Scrap ++ [31] ++ (repeat 52 (length Next)) ++ [48] ++ Write ++ [dclose] ++ Pad ++ o2.
Definition frame3 := [42;51] ++ Old ++ left_painted ++ H ++ [44] ++ R ++ [47] ++ Scrap ++ [31] ++ (repeat 52 (length Next)) ++ [48] ++ Write ++ [dclose] ++ Pad ++ o3.
Definition frame4 := [42;51] ++ Old ++ left_painted ++ (repeat 54 (length H)) ++ [44] ++ R ++ [47] ++ Scrap ++ [31] ++ (repeat 52 (length Next)) ++ [48] ++ Write ++ [dclose] ++ Pad ++ o4.
Definition frame5 := [42;51] ++ Old ++ left_painted ++ (repeat 54 (length H)) ++ [44] ++ R ++ [47] ++ Scrap ++ [31] ++ (repeat 52 (length Next)) ++ [48] ++ (repeat 55 (length Write)) ++ [dclose] ++ Pad ++ o5.
Definition frame6 := [42;51] ++ Old ++ left_painted ++ (repeat 54 (length H)) ++ [44] ++ (repeat 56 (length R)) ++ [47] ++ Scrap ++ [31] ++ (repeat 52 (length Next)) ++ [48] ++ (repeat 55 (length Write)) ++ [dclose] ++ Pad ++ o6.

#[local] Ltac unfold_frame :=
  unfold frame1,frame2,frame3,frame4,frame5,frame6,
    o6,o5,o4,o3,o2,o1,need_left,left_painted,left_output,dclose,dbyte,
    taking,took,paint in *;
  try (match goal with Lcase : left_exists = _ |- _ => rewrite Lcase in * end);
  try (match goal with Dcase : dir = _ |- _ => rewrite Dcase in * end);
  cbn [p_job p_open p_close p_arm p_more p_last job_control job_mark job_copy
    job_return jnext jleft jhead jwrite jright pnext pleft phead_left phead_empty
    pwrite_left pwrite_right pright direction_eq_dec] in *.


#[local] Ltac take_case p past pre bits tail :=
  let Z := fresh "Trace" in
  assert (Z : arun (Cursor (job_control (p_job p)) past (42::taking p (51::pre) bits tail))
    (Cursor (job_control (p_job p)+100) past (42::took p (51::pre) bits tail)))
    by (apply certified_take_after_origin; unfold_frame; norm; tape);
  unfold_frame; norm_in Z; norm; exact Z.

#[local] Ltac last_case p past pre bits tail :=
  let Z := fresh "Trace" in
  assert (Z : arun (Cursor (job_control (p_job p)) (job_return (p_job p)::past) (taking p pre bits tail))
    (Cursor (job_control (p_job p)+4) (job_return (p_job p)::past) (took p pre bits tail)))
    by (destruct (take_plans_certified p ltac:(cbn [In]; tauto)) as [Cert Check];
      apply certified_actual_job; [exact Cert|exact Check|..]; unfold_frame; norm; tape);
  unfold_frame; norm_in Z; norm; exact Z.

Lemma field_job_2 : forall past,
  arun (Cursor 5300 past frame1) (Cursor 5400 past frame2).
Proof.
  intro past. destruct left_exists eqn:Left; destruct dir eqn:Dir;
    take_case pnext past (Old++need_left++H++[44]++R++[47]++Scrap)
      Next (Write++[dclose]++Pad++o1).
Qed.

Lemma field_job_3 : forall past,
  arun (Cursor 5400 past frame2) (Cursor 5500 past frame3).
Proof.
  intro past. destruct left_exists eqn:Left; destruct dir eqn:Dir.
  all: let tail := constr:(H++[44]++R++[47]++Scrap++[31]++repeat 52 (length Next)++
     [48]++Write++[dclose]++Pad++o2) in
    first [solve [take_case pleft past Old X tail]
          | let F := fresh in pose proof (SkipLeft Old tail past) as F;
            unfold_frame; norm_in F; norm; apply F; tape].
Qed.

Lemma field_job_4 : forall past,
  arun (Cursor 5500 past frame3) (Cursor 5600 past frame4).
Proof.
  intro past. destruct left_exists eqn:Left; destruct dir eqn:Dir.
  all: let tail := constr:(R++[47]++Scrap++[31]++repeat 52 (length Next)++
    [48]++Write++[dclose]++Pad++o3) in
    first [solve [take_case phead_left past (Old++[43]++repeat 53 (length X)) H tail]
          |take_case phead_empty past Old H tail].
Qed.

Lemma field_job_5 : forall past,
  arun (Cursor 5600 past frame4) (Cursor 5700 past frame5).
Proof.
  intro past. destruct left_exists eqn:Left; destruct dir eqn:Dir.
  all: let pre := constr:(Old++left_painted++repeat 54 (length H)++[44]++R++[47]++Scrap++
    [31]++repeat 52 (length Next)) in
    first [solve [take_case pwrite_left past pre Write (Pad++o4)] |
      take_case pwrite_right past pre Write (Pad++o4)].
Qed.

Lemma field_job_6 : forall past,
  arun (Cursor 5700 (29::past) frame5) (Cursor 5704 (29::past) frame6).
Proof.
  intro past. destruct left_exists eqn:Left; destruct dir eqn:Dir;
    last_case pright past ([42;51]++Old++left_painted++repeat 54 (length H))
      R (Scrap++[31]++repeat 52 (length Next)++[48]++repeat 55 (length Write)++
         [dclose]++Pad++o5).
Qed.

Theorem native_run_remaining_five_jobs : forall past,
  arun (Cursor 5300 (29::past) frame1) (Cursor 5704 (29::past) frame6).
Proof.
  intro past.
  eapply cursor_steps_trans; [apply field_job_2|].
  eapply cursor_steps_trans; [apply field_job_3|].
  eapply cursor_steps_trans; [apply field_job_4|].
  eapply cursor_steps_trans; [apply field_job_5|].
  apply field_job_6.
Qed.

End AnyFields.

--  SPDX-License-Identifier: Apache-2.0

with Market.Replay.Intraday;
with Market.Optimization;

package Market.Validation.Intraday is
   --  One chronological split of an admitted minute replay. Count adjacent
   --  equal session days once, even across breaks or missing observations.
   --  Training inherits the source's initial warm-up. Holdout warm-up is
   --  independent and may look back into gap or training sessions.

   --  Session counts starting at the first admitted session.
   type Request is record
      --  Complete source sessions assigned to training, including its warm-up.
      Training : Positive;
      --  Sessions excluded from both evaluations after training.
      Gap : Natural := 0;
      --  Prior sessions replayed only for state before holdout evaluation.
      Warm_Up : Natural := 0;
      --  Sessions evaluated once after the gap; ignore later sessions.
      Holdout : Positive;
   end record;

   --  Inclusive source release coordinates. Gap is Training_Last + 1
   --  through Holdout_First - 1; warm-up ends at Holdout_First - 1.
   type Window is record
      --  First evaluated training release; replay starts at one.
      Training_First : Positive;
      --  Final training release.
      Training_Last : Positive;
      --  First release shown to the new strategy, including warm-up.
      Replay_First : Positive;
      --  First evaluated holdout release.
      Holdout_First : Positive;
      --  Last evaluated holdout release.
      Holdout_Last : Positive;
   end record;

   --  Resolve boundaries from the clock alone, without consulting prices.
   --  @param Input Borrowed immutable replay.
   --  @param Split Session counts, not elapsed dates or minute counts.
   --  @return Closed boundaries with at least one evaluation per phase.
   --  @exception Invalid_Plan Insufficient history or train availability past holdout opening.
   --  @exception Not_Admitted No source clock.
   function Plan (Input : Replay.Intraday.Snapshot; Split : Request) return Window;

   --  Conservative ceilings, including excluded rows and a reserved test run.
   type Budget is record
      --  Raw grid plus one holdout run.
      Evaluations : Natural range 0 .. Optimization.Max_Candidates + 1 := Optimization.Max_Candidates + 1;
      --  Raw training rows plus the fold record, not arbitrary parameter bytes.
      Retained_Rows : Natural range 0 .. Optimization.Max_Candidates + 1 := Optimization.Max_Candidates + 1;
      --  Scheduled releases times instruments including warm-up. Even an
      --  empty grid costs one training slice in addition to holdout replay.
      Slot_Releases : Natural range 0 .. Optimization.Max_Workload := Optimization.Max_Workload;
   end record;
end Market.Validation.Intraday;

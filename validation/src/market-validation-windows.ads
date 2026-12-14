--  SPDX-License-Identifier: Apache-2.0

with Market.Collection;
with Market.Replay;

package Market.Validation.Windows is
   --  Plan inclusive intervals over explicitly scheduled replay sessions.
   --  Neither date arithmetic nor the presence of bars determines a window.

   --  How training history moves between folds.
   type Mode is (
      --  One training/test pair; Step is ignored.
      Fixed_Holdout,
      --  Training start and end both move by Step.
      Rolling,
      --  Training start stays fixed; its end moves by Step.
      Expanding);

   --  Policy when a test starts inside the range but its end would exceed it.
   type Incomplete_Policy is (
      --  Stop before the partial fold; fail if no complete fold exists.
      Drop,
      --  Schedule a final shortened nonempty test.
      Include,
      --  Reject the entire plan.
      Reject);

   --  Scheduled session count, not a calendar-day duration.
   type Session_Count is range 0 .. Natural'Last;

   --  Nonzero count of scheduled sessions.
   subtype Session_Length is Session_Count range 1 .. Session_Count'Last;

   --  Explicit window generation request. Only test warm-up is supported.
   type Configuration is record
      --  Training history movement.
      Kind : Mode;
      --  First source release available to the plan and initial training start.
      First : Positive;
      --  Last source release available to the plan, inclusive.
      Last : Positive;
      --  Initial training size, constant for fixed and rolling plans.
      Training : Session_Length;
      --  Full evaluation size, excluding warm-up.
      Testing : Session_Length;
      --  Advance per fold; must be at least Testing outside Fixed_Holdout.
      Step : Session_Length;
      --  Releases strictly between training end and testing start.
      Gap : Session_Count := 0;
      --  Releases immediately before testing, possibly in the gap or training.
      --  Cannot precede First. Zero starts replay at the first test release.
      Warm_Up : Session_Count := 0;
      --  Treatment of a shortened test, including for a fixed holdout.
      Incomplete : Incomplete_Policy := Reject;
   end record;

   --  Exact position and modeled calendar metadata of a source release.
   type Boundary is record
      --  One-based ordinal in the original replay.
      Sequence : Positive;
      --  Session date, bar label and modeled UTC availability.
      Session : Collection.Session;
   end record;

   --  One inclusive, nonempty interval in a generated fold.
   type Interval is record
      --  First included session.
      First : Boundary;
      --  Last included session.
      Last : Boundary;
   end record;

   --  Exact warm-up boundaries, absent if the plan requests no warm-up.
   --  @field Present True when the interval contains at least one release.
   type Warm_Up_Interval (Present : Boolean := False) is record
      case Present is
         when True =>
            --  Inclusive interval immediately before testing.
            Releases : Interval;
         when False => null;
      end case;
   end record;

   --  Exact chronological intervals of an independently evaluated fold.
   type Fold is record
      --  One-based fold number in chronological test order.
      Ordinal : Positive;
      --  Evaluation-only training releases.
      Training : Interval;
      --  Testing releases that can produce decisions and valuations.
      Testing : Interval;
      --  Prior releases for indicator state, with no orders or financial returns.
      Warm_Up : Warm_Up_Interval;
      --  Warm-up covers this release through Testing.First.Sequence - 1;
      --  equals Testing.First when no warm-up is requested.
      Test_Replay_First : Boundary;
   end record;

   --  Owned chronological fold list with lower bound one.
   type Plan is array (Positive range <>) of Fold;

   --  Resolve boundaries in O(number of folds); ignores observation values.
   --  @param Input Admitted replay providing exact scheduled sessions.
   --  @param Request Counts and inclusive range in source replay coordinates.
   --  @param Fold_Limit Maximum scheduled folds; exceeding it does not truncate.
   --  @return Nonempty plan with disjoint test evaluation intervals.
   --  @exception Invalid_Plan First is after Last, Last is beyond Input,
   --    Training is longer than the range, Step is shorter than Testing for
   --    Rolling or Expanding (tests would overlap), no session remains for Gap
   --    and a test, the warm-up needs history before First, a partial test is
   --    rejected, or Drop leaves no complete fold.
   --  @exception Limit_Exceeded More folds would be generated than Fold_Limit.
   --  @exception Not_Admitted (Market.Replay) Input has not been admitted.
   function Generate (Input : Replay.Snapshot; Request : Configuration; Fold_Limit : Natural) return Plan;
end Market.Validation.Windows;

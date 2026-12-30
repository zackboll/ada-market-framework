--  SPDX-License-Identifier: Apache-2.0
with Market.Validation.Windows;

package Market.Validation.Intraday.Windows is
   --  Clock-only minute planning. Reuse the daily request vocabulary, but
   --  index First and Last by inclusive source release number. All lengths
   --  count represented Day groups clipped to that range, even empty ones.

   --  Fixed, rolling or expanding geometry. Step must cover Testing except
   --  in fixed mode. Warm_Up counts groups immediately before evaluation.
   subtype Configuration is Validation.Windows.Configuration;

   --  Original inclusive coordinates, without any replay ownership.
   type Fold is record
      --  First training release, including source warm-up if present.
      First : Positive;
      --  Training_First begins evaluation. Gap is the open interval between
      --  Training_Last and Holdout_First; Replay_First begins test history.
      Bounds : Window;
   end record;

   --  Indexed chronologically from one; index is the fold ordinal.
   type Plan is array (Positive range <>) of Fold;

   --  Inspect scheduled releases only. No callbacks or observation access.
   --  @param Input Stable admitted minute snapshot borrowed for this call.
   --  @param Split Inclusive range and session geometry.
   --  @param Fold_Limit Maximum retained folds; never silently truncate.
   --  @return Nonempty validated chronology in source coordinates.
   --  @exception Invalid_Plan Invalid range, overlap, unavailable training,
   --  insufficient history, rejected short test or empty plan.
   --  @exception Limit_Exceeded Too many scheduled folds.
   --  @exception Not_Admitted (Market.Replay) Input is not admitted.
   function Generate (Input : Replay.Intraday.Snapshot; Split : Configuration;
                      Fold_Limit : Natural) return Plan;

   --  Hash effective planning inputs and resolved folds, not observations.
   --  @param Split Geometry passed to Generate.
   --  @param Items Unmodified result of Generate for Split.
   --  @return Versioned minute plan digest independent of spare capacity.
   function Identity (Split : Configuration; Items : Plan) return Optimization.Digest;
end Market.Validation.Intraday.Windows;

--  SPDX-License-Identifier: Apache-2.0

with Market.Validation.Intraday.Stability;

generic
package Market.Validation.Intraday.Holdouts.Walk_Forward.Stability is
   --  Parameter stability of a completed independently funded walk-forward,
   --  for fixed-share and account-aware runs. Retained evidence is read in
   --  place: no grid callback, factory, portfolio or replay runs. Copying a
   --  winner copies its typed parameters, so a caller-defined Adjust runs then.

   --  Evidence, policy and report types shared with continuous validation.
   package Common renames Validation.Intraday.Stability;

   --  Typed winner of one scheduled fold.
   --  @field Selected False when no candidate was eligible.
   type Choice (Selected : Boolean := False) is record
      case Selected is
         when True =>
            --  Original typed training row, with its raw ordinal and identities.
            Candidate : Sweep.Candidate;
         when False => null;
      end case;
   end record;
   --  Choices in fold order.
   package Choices is new Ada.Containers.Vectors (Positive, Choice);

   --  Owned analysis, usable after every input is finalized.
   type Analysis is record
      --  Stability evidence; each selected fold holds its own test account.
      Report : Common.Report;
      --  Typed winners, one per scheduled fold.
      Winners : Choices.Vector;
   end record;

   --  Describe a completed validation, including folds without a winner.
   --  @param Item Completed validation, borrowed for this call.
   --  @param Rules Top-set and training-surface policy.
   --  @param Bounds Cumulative ceilings, checked before any ranking is copied.
   --  @return Owned chronological analysis.
   --  @exception Limit_Exceeded (Market.Validation) A ceiling is exceeded.
   --  @exception Invalid_Configuration (Intraday_Analysis) Wrong threshold kind or axes.
   --  @exception Invalid_Metric (Intraday_Analysis) Nonfinite threshold or
   --  unrepresentable ratio difference.
   function Describe (Item : Result; Rules : Common.Policy; Bounds : Common.Limits := (others => <>)) return Analysis;
end Market.Validation.Intraday.Holdouts.Walk_Forward.Stability;

--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Generic_Array_Sort;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Ada.Real_Time; use Ada.Real_Time;
with GNAT.SHA256;

package body Market.Validation.Statistics.Overfitting.CSCV is
   use type Real, Interfaces.Unsigned_64, Trials.Status;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Real, Distributions.Values);

   --  Center is relative to the first included return. Anchor indexes the
   --  exact source, not a rounded return. Sum remains in period units.
   type Block is record
      N : Natural := 0;
      Anchor : Positive := 1;
      Sum, Center, SS : Real := 0.0;
   end record;
   package Blocks_By_Trial is new Ada.Containers.Vectors (Positive, Block);

   function Score (B : Block; Rule : Scoring) return Metric is
      Mean : constant Real := B.Sum / Real (B.N);
   begin
      if Rule = Average then
         return (True, Mean);
      elsif B.SS = 0.0 then
         return (Available => False);
      end if;
      return (True, Mean / Math.Sqrt (B.SS / Real (B.N - 1)));
   end Score;

   function Run (Item : Trials.Family; Blocks : Positive; Rule : Scoring;
                 Percentiles : Levels; Budget : Limits; Sorting : access Duration := null) return Report is
      C : constant Trials.Accounting := Trials.Counts (Item);
      N : constant Natural := C.Aligned;
      Half : constant Natural := Blocks / 2;
      Width : constant Natural := C.Sessions / Blocks;
      Count : Work := 1;
      Evaluations, Observations : Work;
      Cache : Blocks_By_Trial.Vector;
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Elapsed : Duration := 0.0;
      function Bit (B : Positive) return Interfaces.Unsigned_64 is (Interfaces.Shift_Left (1, B - 1));
      function Product (A, B, Ceiling : Work) return Work is
      begin
         if A > 0 and then B > Ceiling / A then
            raise Limit_Exceeded;
         end if;
         return A * B;
      end Product;

      procedure Merge (A : in out Block; B : Block; Ordinal : Positive) is
         Shift, D, Weight : Real;
      begin
         if A.N = 0 then
            A := B;
            return;
         end if;
         if Rule = Sharpe then
            --  Translate B to A's origin before combining centered moments.
            --  Within a block the origins already coincide. Across blocks
            --  only this half's two exact anchor returns enter the shift.
            Shift := (if B.Anchor = A.Anchor then 0.0 else
                      Trials.Return_Difference (Item, Ordinal, B.Anchor, A.Anchor));
            D := (Shift + B.Center) - A.Center;
            Weight := Real (B.N) / Real (A.N + B.N);
            A.SS := A.SS + B.SS + Real (A.N) * Weight * D ** 2;
            A.Center := A.Center + Weight * D;
         end if;
         A.Sum := A.Sum + B.Sum;
         A.N := A.N + B.N;
      end Merge;

      procedure Prepare (Size : Work) is
      begin
         Cache.Reserve_Capacity (Ada.Containers.Count_Type (Size));
         for I in 1 .. N loop
            for J in 1 .. Blocks loop
               declare
                  A : Block;
                  O : constant Positive := Trials.Original (Item, I);
                  Anchor : constant Positive := (J - 1) * Width + 1;
               begin
                  for K in (J - 1) * Width + 1 .. J * Width loop
                     Merge (A, (1, Anchor, Trials.Value (Item, O, K),
                            (if Rule = Sharpe then Trials.Return_Difference (Item, O, K, Anchor) else 0.0),
                            0.0), O);
                  end loop;
                  Cache.Append (A);
               end;
            end loop;
         end loop;
      end Prepare;

      procedure Evaluate (R : in out Report; Mask : Interfaces.Unsigned_64) is
         D : Split := (Ordinal => R.Rows.Last_Index + 1, Mask => Mask, others => <>);
         Testing : Distributions.Values (1 .. N);
         Smaller : Natural := 0;
      begin
         for I in 1 .. N loop
            declare
               Train, Test : Block;
               X, Y : Metric;
               O : constant Positive := Trials.Original (Item, I);
            begin
               for B in 1 .. Blocks loop
                  declare
                     Part : constant Block := Cache.Element ((I - 1) * Blocks + B);
                  begin
                     if (Mask and Bit (B)) /= 0 then
                        Merge (Train, Part, O);
                     else
                        Merge (Test, Part, O);
                     end if;
                  end;
               end loop;
               X := Score (Train, Rule);
               Y := Score (Test, Rule);
               if not X.Available or not Y.Available then
                  D := (Ordinal => D.Ordinal, Mask => Mask, Status => Undefined_Score, others => <>);
                  exit;
               end if;
               Testing (I) := Y.Value;
               --  Strict comparison preserves the earliest raw ordinal on ties.
               if D.Winner = 0 or else X.Value > D.Training then
                  D.Winner := O;
                  D.Training := X.Value;
                  D.Testing := Y.Value;
                  D.Training_Ties := 1;
               elsif X.Value = D.Training then
                  D.Training_Ties := D.Training_Ties + 1;
               end if;
            end;
         end loop;
         if D.Status = Valid then
            for Y of Testing loop
               if Y < D.Testing then
                  Smaller := Smaller + 1;
               elsif Y = D.Testing then
                  D.Testing_Ties := D.Testing_Ties + 1;
               end if;
            end loop;
            D.Rank := Real (Smaller) + (Real (D.Testing_Ties) + 1.0) / 2.0;
            D.Omega := D.Rank / (Real (N) + 1.0);
            D.Logit := Math.Log (D.Omega / (1.0 - D.Omega));
            R.Successful := R.Successful + 1;
            R.Frequency (D.Winner) := R.Frequency.Element (D.Winner) + 1;
            if D.Training_Ties = N and D.Testing_Ties = N then
               R.All_Tied := R.All_Tied + 1;
            end if;
            if D.Testing < 0.0 then
               R.Negative := R.Negative + 1;
            end if;
            if D.Omega < 0.5 then
               R.Below := R.Below + 1;
            elsif D.Omega = 0.5 then
               R.Median := R.Median + 1;
            else
               R.Above := R.Above + 1;
            end if;
         end if;
         R.Rows.Append (D);
         Frame (H, D.Mask'Image);
         Frame (H, D.Status'Image);
         Frame (H, D.Winner'Image);
         Frame (H, D.Training_Ties'Image);
         Frame (H, D.Testing_Ties'Image);
         Frame (H, Smaller'Image);
      end Evaluate;

      procedure Enumerate (R : in out Report; Start, Remaining : Natural; Mask : Interfaces.Unsigned_64) is
      begin
         if Remaining = 0 then
            Evaluate (R, Mask);
         else
            for B in Start .. Blocks - Remaining + 1 loop
               Enumerate (R, B + 1, Remaining - 1, Mask or Bit (B));
            end loop;
         end if;
      end Enumerate;

      --  Reuse a single heap workspace, never an observations-by-split cube.
      procedure Summarize (R : in out Report) is
         type Buffer is access Distributions.Values;
         procedure Free is new Ada.Unchecked_Deallocation (Distributions.Values, Buffer);
         Data : Buffer := new Distributions.Values (1 .. R.Successful);
         Index : Natural;
         Started : Time;
      begin
         for K in Measure loop
            Index := 0;
            for D of R.Rows loop
               if D.Status = Valid then
                  Index := Index + 1;
                  Data (Index) := (case K is
                     when Winning => D.Training, when Held_Out => D.Testing,
                     when Degradation => D.Training - D.Testing,
                     when Relative_Rank => D.Omega, when Log_Odds => D.Logit);
               end if;
            end loop;
            Started := Clock;
            Sort (Data.all);
            Elapsed := Elapsed + To_Duration (Clock - Started);
            R.Stats (K) := Distributions.Summarize (Data.all, R.Attempted, 1);
            for Level of Percentiles loop
               R.Points.Append (Percentile'(K, Level, Distributions.Quantile (Data.all, Level)));
            end loop;
         end loop;
         Free (Data);
      exception
         when others => Free (Data); raise;
      end Summarize;
   begin
      if Blocks < 4 or Blocks mod 2 /= 0 or C.Sessions mod Blocks /= 0 or N < 2 or C.Missing /= 0 then
         raise Invalid_Source with "incomplete matrix or unequal blocks";
      elsif Blocks > 64 or Work (Blocks) > Budget.Blocks then
         raise Limit_Exceeded;
      end if;
      --  The previous intermediate is at most Positive'Last and Blocks <= 64.
      for I in 1 .. Half loop
         Count := Count * Work (Half + I) / Work (I);
         if Count > Budget.Splits or Count > Budget.Records or Count > Work (Positive'Last) then
            raise Limit_Exceeded;
         end if;
      end loop;
      Evaluations := Product (Count, 2 * Work (N), Budget.Evaluations);
      Observations := Product (Evaluations, Work (C.Sessions / 2), Budget.Observations);
      declare
         Size : constant Work := Product (Work (N), Work (Blocks), Work (Positive'Last));
         Points : constant Work := Product (5, Work (Percentiles'Length), Work (Natural'Last));
         Anchors : constant Work := (if Rule = Sharpe then Size else 0);
      begin
         --  All three terms are bounded by Natural'Last before addition.
         if Count + Points + Anchors > Budget.Workspace then
            raise Limit_Exceeded;
         end if;
         Prepare (Size);
      end;
      Frame (H, "market-cscv-v1");
      Frame (H, C.Matrix_ID);
      Frame (H, Blocks'Image);
      Frame (H, Rule'Image);
      Frame (H, Percentiles'Length'Image);
      for Level of Percentiles loop
         Frame (H, Level'Image);
      end loop;
      return R : Report do
         R.Blocks := Blocks;
         R.Rule := Rule;
         R.Family := C;
         R.Attempted := Natural (Count);
         R.Evaluations := Evaluations;
         R.Observations := Observations;
         R.Rows.Reserve_Capacity (Ada.Containers.Count_Type (Count));
         R.Frequency.Append (0, Ada.Containers.Count_Type (C.Scheduled));
         Enumerate (R, 1, Half, 0);
         R.ID := GNAT.SHA256.Digest (H);
         R.Uninformative := R.Successful = R.All_Tied;
         if R.Successful = R.Attempted then
            R.PBO := (True, Real (R.Below + R.Median) / Real (R.Successful));
         end if;
         if R.Successful > 0 then
            R.Negative_Rate := (True, Real (R.Negative) / Real (R.Successful));
         end if;
         Summarize (R);
         if Sorting /= null then
            Sorting.all := Elapsed;
         end if;
      end return;
   end Run;

   function Combine (Item : Trials.Family; Sharpe_Result : Inference.Sensitivity;
                     Pairs : Dependence; Splits : Report; Method : Multiple_Testing.Method;
                     Alpha : Real; Maximum : Natural; Stability : Stability_Evidence := (others => <>))
                     return Selection_Report is
      C : constant Trials.Accounting := Trials.Counts (Item);
   begin
      if C.Declared > Maximum then
         raise Limit_Exceeded;
      elsif C.Matrix_ID /= Sharpe_Result.Family.Matrix_ID or C.Matrix_ID /= Pairs.Family.Matrix_ID
        or C.Matrix_ID /= Splits.Family.Matrix_ID or C.Declared = 0
      then
         raise Invalid_Source;
      end if;
      declare
         Tests : Multiple_Testing.Tests (1 .. C.Executed);
         K : Natural := 0;
      begin
         for I in 1 .. C.Scheduled loop
            if Trials.Row (Item, I).State /= Trials.Excluded then
               K := K + 1;
               Tests (K) := (I, Multiple_Testing.Approximate_PSR,
                 Inference.PSR (Item, I, 0.0, Sharpe_Result.Unadjusted.Minimum).P_Value);
            end if;
         end loop;
         return (Sharpe_Result, Multiple_Testing.Adjust (Tests, C.Declared, Method, Alpha, Maximum),
                 Pairs, Splits, Stability);
      end;
   end Combine;
end Market.Validation.Statistics.Overfitting.CSCV;

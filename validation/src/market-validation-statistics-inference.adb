--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with GNAT.SHA256;

package body Market.Validation.Statistics.Inference is
   use type Real, Trials.Basis, Trials.History, Trials.Status;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   use Math;
   function Present (X : Real) return Metric is ((True, X));

   --  Integrate the density by its positive central series or evaluate
   --  Laplace's continued fraction for the Mills ratio in the small tail.
   function Survival (X : Real) return Real is
      Density, Sum, Term : Real;
   begin
      if X not in -Real'Last .. Real'Last then
         raise Invalid_Source;
      elsif X < 0.0 then
         return 1.0 - Survival (-X);
      elsif X > 160.0 then
         return 0.0;
      end if;
      Density := Exp (-X * X / 2.0) / Sqrt (2.0 * Ada.Numerics.Pi);
      if X < 2.0 then
         Term := X;
         Sum := X;
         for I in 1 .. 64 loop
            Term := Term * X * X / Real (2 * I + 1);
            exit when Term + Sum = Sum;
            Sum := Sum + Term;
         end loop;
         return 0.5 - Density * Sum;
      end if;
      Sum := 0.0;
      for I in reverse 1 .. 256 loop
         Sum := Real (I) / (X + Sum);
      end loop;
      return Density / (X + Sum);
   end Survival;

   function CDF (X : Real) return Real is (Survival (-X));

   function Quantile (P : Real) return Real is
      Low : Real := 0.0;
      High : Real := 160.0;
      Mid : Real;
   begin
      if not (P > 0.0 and P < 1.0) then
         raise Invalid_Source;
      elsif P > 0.5 then
         return -Quantile (1.0 - P);
      elsif P = 0.5 then
         return 0.0;
      end if;
      for I in 1 .. 144 loop
         Mid := (Low + High) / 2.0;
         exit when Mid = Low or Mid = High;
         if Survival (Mid) > P then
            Low := Mid;
         else
            High := Mid;
         end if;
      end loop;
      return -Mid;
   end Quantile;

   function Correlation (Item : Trials.Family; Selected, Lag : Positive) return Metric is
      N : constant Natural := Trials.Counts (Item).Sessions;
      Mean, SS, Cross : Real := 0.0;
      function X (I : Positive) return Real is (Trials.Value (Item, Selected, I, True));
   begin
      if Lag >= N then
         return (Available => False);
      end if;
      for I in 1 .. N loop
         Mean := Mean + X (I) / Real (N);
      end loop;
      for I in 1 .. N loop
         SS := SS + (X (I) - Mean) ** 2;
         if I > Lag then
            Cross := Cross + (X (I) - Mean) * (X (I - Lag) - Mean);
         end if;
      end loop;
      return (if SS > 0.0 then Present (Cross / SS) else (Available => False));
   end Correlation;

   procedure Evaluate (R : in out Estimate; Reference : Real) is
      M : Moments renames R.Sample;
      S, D, Z : Real;
   begin
      R.Reference := Reference;
      if R.Count < R.Minimum then
         R.Status := Too_Short;
      elsif not M.Sharpe.Available then
         R.Status := Constant_Returns;
      else
         S := M.Sharpe.Value;
         D := 1.0 - M.Skewness.Value * S + (M.Pearson.Value - 1.0) * S ** 2 / 4.0;
         R.Status := Invalid_Variance;
         if not (D > 0.0 and D <= Real'Last) then
            return;
         end if;
         R.Sampling_Variance := Present (D / Real (R.Count - 1));
         if R.Sampling_Variance.Value <= 0.0 then
            R.Sampling_Variance := (Available => False);
            return;
         end if;
         Z := (S - Reference) / Sqrt (R.Sampling_Variance.Value);
         if Z in -Real'Last .. Real'Last then
            R.Z := Present (Z);
            R.Probability := Present (CDF (Z));
            R.P_Value := Present (Survival (Z));
            R.Status := Defined;
         end if;
      end if;
   end Evaluate;

   function PSR (Item : Trials.Family; Selected : Positive; Reference : Real;
                 Minimum : Positive := 4) return Estimate is
      C : constant Trials.Accounting := Trials.Counts (Item);
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Mean, Sum, SS, Third, Fourth : Real := 0.0;
      N : constant Real := Real (C.Sessions);
   begin
      if Selected > C.Scheduled or Minimum < 4 then
         raise Invalid_Source;
      end if;
      Frame (H, "market-psr-v1");
      Frame (H, C.Matrix_ID);
      Frame (H, Selected'Image);
      Frame (H, Minimum'Image);
      Frame (H, Trials.Canonical (Reference));
      return R : Estimate do
         R.Selected := Selected;
         R.Reference := Reference;
         R.Minimum := Minimum;
         R.Matrix_ID := C.Matrix_ID;
         R.Scope := C.Scope;
         R.Definition := C.Definition;
         R.ID := GNAT.SHA256.Digest (H);
         declare
            T : constant Trials.Trial := Trials.Row (Item, Selected);
            M : Moments renames R.Sample;
         begin
            if T.Data.Is_Empty then
               return;
            end if;
            declare
               E : constant Evidence := Source_Evidence (T.Data.Constant_Reference.Element.all);
            begin
               R.Count := E.Count;
               R.Stale := (if C.Definition = Trials.Active_Return then E.Either_Stale else E.Strategy_Stale);
               if E.Undefined > 0 then
                  for I in 1 .. E.Count loop
                     declare
                        V : constant Observation := At_Ordinal (T.Data.Constant_Reference.Element.all, I);
                     begin
                        if not V.Strategy.Change.Available or C.Definition = Trials.Active_Return then
                           return;
                        end if;
                     end;
                  end loop;
               end if;
               --  Two passes on exact-before-conversion differences preserve
               --  dispersion even for tiny differences around a large level.
               for I in 1 .. E.Count loop
                  Mean := Mean + Trials.Value (Item, Selected, I, True);
                  Sum := Sum + Trials.Value (Item, Selected, I);
               end loop;
               Mean := Mean / N;
               M.Mean := Present (Sum / N);
               for I in 1 .. E.Count loop
                  declare
                     X : constant Real := Trials.Value (Item, Selected, I, True) - Mean;
                  begin
                     SS := SS + X * X;
                     Third := Third + X ** 3;
                     Fourth := Fourth + X ** 4;
                  end;
               end loop;
               M.M2 := Present (SS / N);
               M.M3 := Present (Third / N);
               M.M4 := Present (Fourth / N);
               if N > 1.0 then
                  M.Variance := Present (SS / (N - 1.0));
                  M.Deviation := Present (Sqrt (M.Variance.Value));
               end if;
               if SS > 0.0 then
                  M.Skewness := Present (M.M3.Value / (M.M2.Value * Sqrt (M.M2.Value)));
                  M.Pearson := Present (M.M4.Value / M.M2.Value ** 2);
                  M.Sharpe := Present (M.Mean.Value / M.Deviation.Value);
                  M.Annualized := Present (M.Sharpe.Value * Sqrt (Real (E.Periods)));
                  M.Lag_One := Correlation (Item, Selected, 1);
               end if;
               Evaluate (R, Reference);
            end;
         end;
      end return;
   end PSR;

   function Deflate (Item : Trials.Family; Selected : Positive; Assumptions : Counts;
                     Minimum : Positive := 4) return Sensitivity is
      C : constant Trials.Accounting := Trials.Counts (Item);
      Gamma : constant Real := 0.57721566490153286060651209;
      H : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Mean, SS : Real := 0.0;
   begin
      if C.Definition /= Trials.Absolute_Return or else Assumptions'Length = 0
        or else Selected > C.Scheduled or else Trials.Row (Item, Selected).State = Trials.Excluded
      then
         raise Invalid_Source;
      elsif Assumptions'Length > C.Declared then
         raise Limit_Exceeded;
      end if;
      for N of Assumptions loop
         if N > C.Declared then
            raise Invalid_Source;
         end if;
      end loop;
      return R : Sensitivity do
         R.Family := C;
         R.Unadjusted := PSR (Item, Selected, 0.0, Minimum);
         Frame (H, "market-dsr-v1");
         Frame (H, R.Unadjusted.ID);
         for I in 1 .. C.Aligned loop
            declare
               S : constant Metric := PSR (Item, Trials.Original (Item, I), 0.0, Minimum).Sample.Sharpe;
               D : Real;
            begin
               if S.Available then
                  R.Available := R.Available + 1;
                  D := S.Value - Mean;
                  Mean := Mean + D / Real (R.Available);
                  SS := SS + D * (S.Value - Mean);
               end if;
            end;
         end loop;
         R.Conditional := C.Scope /= Trials.Complete or R.Available /= C.Declared;
         if R.Available > 1 then
            R.Variance := Present (SS / Real (R.Available - 1));
            R.Deviation := Present (Sqrt (R.Variance.Value));
         end if;
         for N of Assumptions loop
            declare
               A : Scenario := (Effective => N, Status => Missing_Null, others => <>);
               E : Estimate := R.Unadjusted;
            begin
               Frame (H, N'Image);
               --  Reflect lower-tail quantiles to avoid 1-epsilon cancellation.
               if N = 1 then
                  A.Null_Sharpe := Present (0.0);
               elsif R.Deviation.Available then
                  A.Null_Sharpe := Present (-R.Deviation.Value *
                    ((1.0 - Gamma) * Quantile (1.0 / Real (N)) +
                       Gamma * Quantile (1.0 / (Real (N) * Ada.Numerics.e))));
               end if;
               if A.Null_Sharpe.Available then
                  if E.Status = Defined then
                     Evaluate (E, A.Null_Sharpe.Value);
                     if E.Status = Defined then
                        A.DSR := E.Probability;
                     end if;
                  end if;
                  A.Status := E.Status;
               end if;
               R.Cases.Append (A);
            end;
         end loop;
         R.ID := GNAT.SHA256.Digest (H);
      end return;
   end Deflate;
end Market.Validation.Statistics.Inference;

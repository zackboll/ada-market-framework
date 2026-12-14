--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Containers;
with GNAT.SHA256;

package body Market.Backtest.Performance.Relative is
   use type Money.Amount;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package Exact is new Big.Signed_Conversions (Money.Amount);
   use type Big.Big_Integer;

   --  All cross products are bounded by four monetary coefficients (148
   --  decimal digits plus a sign/carry). Convert only after subtraction:
   --  comparing or subtracting separately rounded ratios loses small signals.
   function Q (Value : Money.Amount) return Big.Valid_Big_Integer renames Exact.To_Big_Integer;
   function Approx (N, D : Big.Valid_Big_Integer) return Ratio is
     (Ratio'Value (Big.To_String (N)) / Ratio'Value (Big.To_String (D)));

   function Finite (Value : Ratio) return Metric is
     (if Value in -Ratio'Last .. Ratio'Last then (True, Value) else (Available => False));

   function Difference (Left, Right : Metric) return Metric is
     (if Left.Available and then Right.Available then Finite (Left.Value - Right.Value)
      else (Available => False));

   function Summary_Of (Item : Result) return Report is (Item.Totals);
   function Pair_At (Item : Result; Index : Positive) return Pair is (Item.Values (Index));
   function Identity (Item : Result) return Digest is (Item.ID);
   function Funding_Time (Item : Result) return Collection.Timestamp is (Item.Funding);

   function Analyze
     (Strategy_Initial, Benchmark_Initial : Money.Amount; Baseline_At : Collection.Timestamp;
      Strategy, Benchmark : Observations; Strategy_Periods, Benchmark_Periods : Periods_Per_Year;
      Alignment_Seconds : access Duration := null) return Result
   is
      N : constant Natural := Strategy'Length;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      procedure Field (Value : String) is
      begin
         GNAT.SHA256.Update (Hash, Ada.Strings.Fixed.Trim (Value'Length'Image, Ada.Strings.Left) & ":" & Value);
      end Field;
      PS : Money.Amount := Strategy_Initial;
      PB : Money.Amount := Benchmark_Initial;
      IS0 : constant Big.Valid_Big_Integer := Q (Strategy_Initial);
      IB0 : constant Big.Valid_Big_Integer := Q (Benchmark_Initial);
      Zero : constant Big.Valid_Big_Integer := Big.To_Big_Integer (0);
      One : constant Big.Valid_Big_Integer := Big.To_Big_Integer (1);
      First_S, First_B, First_A : Big.Valid_Big_Integer := Zero;
      First_SD, First_BD, First_AD : Big.Valid_Big_Integer := One;
      Mean_S, Mean_B, Mean_A, SS, BB, AA, SB : Ratio := 0.0;
      Up_S, Up_B, Down_S, Down_B : Ratio := 0.0;
      Wins, Losses : Natural := 0;
      Baseline : constant Endpoint := (0, Baseline_At (1 .. 10), Baseline_At);
      Peak_At : Endpoint := Baseline;
      Peak, Worst_Peak, Worst, Current : Ratio := 0.0;
      Recovered : Boolean := True;
      Worst_From, Worst_To : Endpoint := Baseline;
      Started : Time := Time_First;
   begin
      if N /= Benchmark'Length or else Strategy_Periods /= Benchmark_Periods then
         raise Incompatible_Series with "relative_counts_or_annualization";
      end if;
      if Alignment_Seconds /= null then
         Started := Clock;
      end if;
      for K in 0 .. N - 1 loop
         if Strategy (Strategy'First + K).Day /= Benchmark (Benchmark'First + K).Day
           or else Strategy (Strategy'First + K).At_Time /= Benchmark (Benchmark'First + K).At_Time
         then
            raise Incompatible_Series with "relative_schedule";
         end if;
      end loop;
      if Alignment_Seconds /= null then
         Alignment_Seconds.all := To_Duration (Clock - Started);
      end if;
      Bars.Validate_Timestamp (Baseline_At);
      Peak := 1.0;
      return Output : Result do
         declare
            R : Report renames Output.Totals;
         begin
            R.Strategy := Performance.Analyze (Strategy_Initial, Baseline_At, Strategy, Strategy_Periods);
            R.Benchmark := Performance.Analyze (Benchmark_Initial, Baseline_At, Benchmark, Benchmark_Periods);
            R.Strategy_Start := Strategy_Initial;
            R.Benchmark_Start := Benchmark_Initial;
            R.Periods := Strategy_Periods;
            R.Scheduled := N;
            Output.Values.Reserve_Capacity (Ada.Containers.Count_Type (N));
            Field (Policy);
            Field (Money.Image (Strategy_Initial));
            Field (Money.Image (Benchmark_Initial));
            Field (Baseline_At);
            Field (Strategy_Periods'Image);
            Field (N'Image);
            R.Terminal_Wealth := (True, 1.0);
            R.Relative_Return := (True, 0.0);
            for K in 0 .. N - 1 loop
               declare
                  S : Observation renames Strategy (Strategy'First + K);
                  B : Observation renames Benchmark (Benchmark'First + K);
                  SR : constant Metric := Period_Return (PS, S.Equity);
                  BR : constant Metric := Period_Return (PB, B.Equity);
                  SN : constant Big.Valid_Big_Integer := Q (S.Equity);
                  BN : constant Big.Valid_Big_Integer := Q (B.Equity);
                  AR : Metric;
                  RW : Metric;
               begin
                  if B.Equity /= 0 then
                     declare
                        Num : constant Big.Valid_Big_Integer := SN * IB0;
                        Den : constant Big.Valid_Big_Integer := BN * IS0;
                        W : constant Ratio := Approx (Num, Den);
                        At_Row : constant Endpoint := (K + 1, S.Day, S.At_Time);
                     begin
                        RW := (True, W);
                        R.Relative_Return := (True, Approx (Num - Den, Den));
                        R.Defined_Wealth := R.Defined_Wealth + 1;
                        if W > Peak then
                           Peak := W;
                           Peak_At := At_Row;
                        end if;
                        --  Recovery is judged against the worst episode found so
                        --  far, before this row can replace it: a new worst
                        --  episode starts unrecovered.
                        if W >= Worst_Peak then
                           Recovered := True;
                        end if;
                        Current := (Peak - W) / Peak;
                        if Current > Worst then
                           Worst := Current;
                           Worst_From := Peak_At;
                           Worst_To := At_Row;
                           Worst_Peak := Peak;
                           Recovered := False;
                        end if;
                     end;
                  else
                     R.Relative_Return := (Available => False);
                  end if;
                  R.Terminal_Wealth := RW;
                  if SR.Available and BR.Available then
                     declare
                        DS : constant Big.Valid_Big_Integer := Q (PS);
                        DB : constant Big.Valid_Big_Integer := Q (PB);
                        NS : constant Big.Valid_Big_Integer := SN - DS;
                        NB : constant Big.Valid_Big_Integer := BN - DB;
                        NA : constant Big.Valid_Big_Integer := NS * DB - NB * DS;
                        DA : constant Big.Valid_Big_Integer := DS * DB;
                        X, Y, Z, DX, DY, DZ, M, Weight : Ratio;
                     begin
                        AR := (True, Approx (NA, DA));
                        if R.Defined = 0 then
                           First_S := NS;
                           First_B := NB;
                           First_A := NA;
                           First_SD := DS;
                           First_BD := DB;
                           First_AD := DA;
                        end if;
                        --  Center about the exact first returns before conversion,
                        --  then use Welford's centered product updates. Exact
                        --  constant returns give exact zeros even at huge equity.
                        X := Approx (NS * First_SD - First_S * DS, DS * First_SD);
                        Y := Approx (NB * First_BD - First_B * DB, DB * First_BD);
                        Z := Approx (NA * First_AD - First_A * DA, DA * First_AD);
                        R.Defined := R.Defined + 1;
                        M := Ratio (R.Defined);
                        Weight := (M - 1.0) / M;
                        DX := X - Mean_S;
                        DY := Y - Mean_B;
                        DZ := Z - Mean_A;
                        SS := SS + Weight * DX * DX;
                        BB := BB + Weight * DY * DY;
                        AA := AA + Weight * DZ * DZ;
                        SB := SB + Weight * DX * DY;
                        Mean_S := Mean_S + DX / M;
                        Mean_B := Mean_B + DY / M;
                        Mean_A := Mean_A + DZ / M;
                        if NB > Zero then
                           R.Positive_Benchmark := R.Positive_Benchmark + 1;
                           Up_S := Up_S + SR.Value;
                           Up_B := Up_B + BR.Value;
                        elsif NB < Zero then
                           R.Negative_Benchmark := R.Negative_Benchmark + 1;
                           Down_S := Down_S + SR.Value;
                           Down_B := Down_B + BR.Value;
                        else
                           R.Zero_Benchmark := R.Zero_Benchmark + 1;
                        end if;
                        Wins := (if NA > Zero then Wins + 1 else 0);
                        Losses := (if NA < Zero then Losses + 1 else 0);
                        if Wins > 0 then
                           R.Strategy_Wins := R.Strategy_Wins + 1;
                           R.Longest_Winning := Natural'Max (Wins, R.Longest_Winning);
                        elsif Losses > 0 then
                           R.Benchmark_Wins := R.Benchmark_Wins + 1;
                           R.Longest_Losing := Natural'Max (Losses, R.Longest_Losing);
                        else
                           R.Ties := R.Ties + 1;
                        end if;
                     end;
                  else
                     R.Undefined := R.Undefined + 1;
                     Wins := 0;
                     Losses := 0;
                  end if;
                  if S.Stale or B.Stale then
                     R.Either_Stale := R.Either_Stale + 1;
                  end if;
                  Output.Values.Append
                    (Pair'(S.Day, S.At_Time, S.Equity, B.Equity, S.Stale, B.Stale, SR, BR, AR,
                           Ratio (S.Equity) / Ratio (Strategy_Initial),
                           Ratio (B.Equity) / Ratio (Benchmark_Initial), RW));
                  Field (S.Day);
                  Field (S.At_Time);
                  Field (Money.Image (S.Equity));
                  Field (Money.Image (B.Equity));
                  Field (Boolean'Image (S.Stale));
                  Field (Boolean'Image (B.Stale));
                  PS := S.Equity;
                  PB := B.Equity;
               end;
            end loop;
            R.Strategy_Final := PS;
            R.Benchmark_Final := PB;
            if Strategy_Initial = Benchmark_Initial then
               R.Excess_PnL := (True, PS - PB);
            end if;
            R.Excess_Return := Approx (Q (PS) * IB0 - Q (PB) * IS0, IS0 * IB0);
            R.Excess_CAGR := Difference (R.Strategy.CAGR, R.Benchmark.CAGR);
            if R.Defined_Wealth = N then
               R.Drawdown := (True, Worst, Worst_From, Worst_To, Worst_To.Session - Worst_From.Session,
                              Recovered, Current);
            end if;
            if R.Defined > 0 then
               R.Win_Fraction := (True, Ratio (R.Strategy_Wins) / Ratio (R.Defined));
            end if;
            if N > 0 and R.Undefined = 0 then
               R.Mean_Strategy := Finite (Approx (First_S, First_SD) + Mean_S);
               R.Mean_Benchmark := Finite (Approx (First_B, First_BD) + Mean_B);
               R.Mean_Active := Finite (Approx (First_A, First_AD) + Mean_A);
               if R.Positive_Benchmark > 0 then
                  R.Upside_Capture := Finite (Up_S / Up_B);
               end if;
               if R.Negative_Benchmark > 0 then
                  R.Downside_Capture := Finite (Down_S / Down_B);
               end if;
               if N >= 2 then
                  declare
                     Divisor : constant Ratio := Ratio (N - 1);
                     Sigma : constant Ratio := Math.Sqrt (AA / Divisor);
                     Annualizer : constant Ratio := Math.Sqrt (Ratio (Strategy_Periods));
                  begin
                     R.Strategy_Variance := Finite (SS / Divisor);
                     R.Benchmark_Variance := Finite (BB / Divisor);
                     R.Active_Variance := Finite (AA / Divisor);
                     R.Covariance := Finite (SB / Divisor);
                     R.Tracking_Error := Finite (Sigma * Annualizer);
                     if Sigma > 0.0 then
                        R.Information_Ratio := Finite (R.Mean_Active.Value / Sigma * Annualizer);
                     end if;
                     if SS > 0.0 and BB > 0.0 then
                        R.Correlation := Finite (SB / (Math.Sqrt (SS) * Math.Sqrt (BB)));
                     end if;
                     if BB > 0.0 then
                        R.Beta := Finite (SB / BB);
                        if R.Beta.Available then
                           R.Alpha := Finite (Ratio (Strategy_Periods) *
                             (R.Mean_Strategy.Value - R.Beta.Value * R.Mean_Benchmark.Value));
                        end if;
                     end if;
                  end;
               end if;
            end if;
            Output.ID := GNAT.SHA256.Digest (Hash);
            Output.Funding := Baseline_At;
         end;
      end return;
   exception
      when Bars.Invalid_Bar =>
         raise Invalid_Series with "invalid_relative_baseline_time";
   end Analyze;
end Market.Backtest.Performance.Relative;
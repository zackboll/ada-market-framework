--  SPDX-License-Identifier: Apache-2.0
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Collection.Intraday;

package body Market.Backtest.Intraday.Performance.Relative is
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package Exact is new Big.Signed_Conversions (Money.Amount);
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);
   subtype Integer_Value is Big.Valid_Big_Integer;
   use type Big.Big_Integer, Money.Amount, Ratio;
   function Q (V : Money.Amount) return Integer_Value renames Exact.To_Big_Integer;
   function Real (V : Integer_Value) return Ratio is (Ratio'Value (Big.To_String (V)));
   function Fraction (N, D : Money.Amount) return Metric is
     (if D = 0 then (Available => False) else (True, Ratio (N) / Ratio (D)));

   type Derivatives is record
      Active, Loss : Metric;
   end record;
   type Rows is array (Positive range <>) of Derivatives;
   type Details (N, Days : Positive) is record
      Releases : Rows (1 .. N);
      Sessions : Rows (1 .. Days);
   end record;
   procedure Free is new Ada.Unchecked_Deallocation (Details, Pointer);
   overriding procedure Finalize (Item : in out Owner) is
   begin
      Free (Item.Data);
   end Finalize;

   function Retained_Bytes (Item : Result) return Long_Long_Integer is
     (Performance.Retained_Bytes (Item.Left) + Performance.Retained_Bytes (Item.Right)
      + Long_Long_Integer (Item'Size - Item.Left'Size - Item.Right'Size + Item.Extra.Data.all'Size) / 8);
   function Summary_Of (Item : Result) return Comparison is (Item.Totals);

   function Joined (Initial : Money.Amount; A, B : Point; D : Derivatives) return Pair is
      X : constant Money.Amount := A.Last.Equity;
      Y : constant Money.Amount := B.Last.Equity;
   begin
      return (A, B, Ratio (X) / Ratio (Initial), Ratio (Y) / Ratio (Initial),
              Fraction (X, Y), Fraction (X - Y, Y), D.Active, D.Loss);
   end Joined;

   function Release_At (Item : Result; Index : Positive) return Pair is
     (Joined (Item.Totals.Strategy.Baseline.Equity, Release_At (Item.Left, Index),
              Release_At (Item.Right, Index), Item.Extra.Data.Releases (Index)));
   function Session_At (Item : Result; Index : Positive) return Pair is
     (Joined (Item.Totals.Strategy.Baseline.Equity, Session_At (Item.Left, Index),
              Session_At (Item.Right, Index), Item.Extra.Data.Sessions (Index)));

   procedure Check (A, B : Minute_Timing) is
   begin
      if A.Day /= B.Day or else A.Label /= B.Label or else A.Available_At /= B.Available_At then
         raise Incompatible with "minute timeline";
      end if;
   end Check;

   procedure Admit (N, Days : Natural; Limits : Budget) is
   begin
      if N = 0 or else Days = 0 or else Days > N or else N > Limits.Evaluations or else Days > Limits.Sessions
        or else N + Days > Limits.Pairs
      then
         raise Limit_Exceeded with "minute comparison rows";
      end if;
   end Admit;

   --  Truncate each exact active fraction to 168 decimal places. Distinct
   --  returns differ by at least 1e-148 (four tick coefficients). Sum and
   --  sum of squares cancel in integers; even n*sum(x^2) < 10**420.
   Places : constant := 168;
   Scale : constant Integer_Value := Big.To_Big_Integer (10) ** Places;

   procedure Evaluate (Left, Right : Report; Sessions : Boolean; Stats : out View; Output : out Rows) is
      Initial : constant Money.Amount := Summary_Of (Left).Baseline.Equity;
      Peak_A, Peak_B, Prior_A, Prior_B : Money.Amount := Initial;
      Peak, Run_Up, Run_Down : Natural := 0;
      Worst_N, Sum, Squares : Integer_Value := 0;
      Worst_D : Integer_Value := 1;
      Worst : Episode renames Stats.Maximum_Drawdown;
      N : constant Positive := Output'Length;
   begin
      Stats := (Count => N, others => <>);
      for I in Output'Range loop
         declare
            A : constant Location := (if Sessions then Session_At (Left, I).Last
                                       else Release_At (Left, I).Last);
            B : constant Location := (if Sessions then Session_At (Right, I).Last
                                       else Release_At (Right, I).Last);
            X : constant Integer_Value := Q (A.Equity);
            Y : constant Integer_Value := Q (B.Equity);
            D : Derivatives renames Output (I);
         begin
            D := (others => (Available => False));
            if Prior_A = 0 or else Prior_B = 0 then
               Stats.Undefined := Stats.Undefined + 1;
               Run_Up := 0;
               Run_Down := 0;
            else
               declare
                  Num : constant Integer_Value := X * Q (Prior_B) - Y * Q (Prior_A);
                  Den : constant Integer_Value := Q (Prior_A) * Q (Prior_B);
                  Scaled : constant Integer_Value := Num * Scale / Den;
               begin
                  D.Active := (True, Real (Num) / Real (Den));
                  Sum := Sum + Scaled;
                  Squares := Squares + Scaled * Scaled;
                  Run_Up := (if Num > 0 then Run_Up + 1 else 0);
                  Run_Down := (if Num < 0 then Run_Down + 1 else 0);
                  if Run_Up > 0 then
                     Stats.Wins := Stats.Wins + 1;
                     Stats.Winning_Streak := Natural'Max (Run_Up, Stats.Winning_Streak);
                  elsif Run_Down > 0 then
                     Stats.Losses := Stats.Losses + 1;
                     Stats.Losing_Streak := Natural'Max (Run_Down, Stats.Losing_Streak);
                  else
                     Stats.Ties := Stats.Ties + 1;
                  end if;
               end;
            end if;
            Prior_A := A.Equity;
            Prior_B := B.Equity;

            --  Never bridge a hole in the ratio. Recovery is checked against
            --  the old high before replacing it, and never copied to D.
            if B.Equity = 0 then
               Worst := (Magnitude => (Available => False), others => <>);
            elsif Worst.Magnitude.Available then
               declare
                  Den : constant Integer_Value := Y * Q (Peak_A);
                  Loss : constant Integer_Value := Den - X * Q (Peak_B);
               begin
                  if Loss <= 0 then
                     D.Loss := (True, 0.0);
                     if Worst.Trough /= 0 and Worst.Recovery = 0 then
                        Worst.Recovery := A.Evaluation;
                     end if;
                     if Loss < 0 then
                        Peak := A.Evaluation;
                        Peak_A := A.Equity;
                        Peak_B := B.Equity;
                     end if;
                  else
                     D.Loss := (True, Real (Loss) / Real (Den));
                     if Loss * Worst_D > Worst_N * Den then
                        Worst := (D.Loss, Peak, A.Evaluation, 0);
                        Worst_N := Loss;
                        Worst_D := Den;
                     end if;
                  end if;
               end;
            end if;
         end;
      end loop;
      if Stats.Undefined = 0 then
         Stats.Mean := (True, Real (Sum) / 10.0 ** Places / Ratio (N));
         if N > 1 then
            Stats.Tracking_Error :=
              (True, Math.Sqrt (Real (Big.To_Big_Integer (N) * Squares - Sum * Sum)
               / Ratio (N) / Ratio (N - 1)) / 10.0 ** Places);
            if Stats.Tracking_Error.Value > 0.0 then
               Stats.Information_Ratio := (True, Stats.Mean.Value / Stats.Tracking_Error.Value);
            end if;
         end if;
      end if;
   end Evaluate;

   function Evidence (Item : Result) return Digest is
      package H renames GNAT.SHA256;
      Hash : H.Context := H.Initial_Context;
      T : Comparison renames Item.Totals;
      procedure Field (S : String) is
      begin
         H.Update (Hash, Ada.Strings.Fixed.Trim (S'Length'Image, Ada.Strings.Left) & ":" & S);
      end Field;
      procedure Number (I : Natural) is
      begin
         Field (Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Left));
      end Number;
      procedure Append (V : Point) is
         L : Minute_Timing renames V.Last.Timing;
      begin
         Number (L.Sequence);
         Field (L.Day);
         Number (L.Interval_Index);
         Field (L.Label);
         Field (L.Available_At);
         Field (Money.Image (V.Last.Equity));
         Number (V.Stale_Held);
         Number (V.Stale_Flat);
      end Append;
   begin
      Field ("market-relative-minute-v1");
      Field (Money.Image (T.Strategy.Baseline.Equity));
      Number (T.Strategy.Sessions_Per_Year);
      Number (T.Releases.Count);
      for I in 1 .. T.Releases.Count loop
         Append (Release_At (Item.Left, I));
         Append (Release_At (Item.Right, I));
      end loop;
      Number (T.Sessions.Count);
      for I in 1 .. T.Sessions.Count loop
         Number (Session_At (Item.Left, I).Last.Evaluation);
      end loop;
      return H.Digest (Hash);
   end Evidence;

   procedure Complete (Item : in out Result; Started : Time; Profile : access Timings) is
      T : Comparison renames Item.Totals;
      Built, Computed : Time;
      procedure Annualize (Value : Metric; Annual : out Metric) is
      begin
         Annual := (if Value.Available then
                     (True, Value.Value * Math.Sqrt (Ratio (T.Strategy.Sessions_Per_Year)))
                    else (Available => False));
      end Annualize;
   begin
      T.Strategy := Summary_Of (Item.Left);
      T.Benchmark := Summary_Of (Item.Right);
      Item.Extra.Data := new Details (T.Strategy.Releases.Count, T.Strategy.Sessions.Count);
      Built := Clock;
      T.Excess_Profit := T.Strategy.Ending_Equity - T.Benchmark.Ending_Equity;
      T.Excess_Return := Ratio (T.Excess_Profit) / Ratio (T.Strategy.Baseline.Equity);
      T.Terminal_Wealth := Fraction (T.Strategy.Ending_Equity, T.Benchmark.Ending_Equity);
      T.Cumulative_Return := Fraction (T.Excess_Profit, T.Benchmark.Ending_Equity);
      Evaluate (Item.Left, Item.Right, False, T.Releases, Item.Extra.Data.Releases);
      Evaluate (Item.Left, Item.Right, True, T.Sessions, Item.Extra.Data.Sessions);
      Annualize (T.Sessions.Tracking_Error, T.Annualized_Tracking_Error);
      Annualize (T.Sessions.Information_Ratio, T.Annualized_Information_Ratio);
      Computed := Clock;
      T.Identity := Evidence (Item);
      if Profile /= null then
         Profile.all := (To_Duration (Built - Started), To_Duration (Computed - Built), To_Duration (Clock - Computed));
      end if;
   end Complete;

   function Analyze
     (Strategy_Initial, Benchmark_Initial : Money.Amount; Strategy, Benchmark : Observations;
      Strategy_Rate, Benchmark_Rate : Frequency; Limits : Budget) return Result
   is
      N : constant Natural := Strategy'Length;
      Days : Natural := 0;
      procedure Check_Geometry (T : Minute_Timing) is
      begin
         if T.Sequence > Replay.Intraday.Max_Releases or else T.Interval_Index > Collection.Intraday.Max_Intervals then
            raise Limit_Exceeded with "minute sequence or interval";
         end if;
      end Check_Geometry;
   begin
      if Strategy_Initial /= Benchmark_Initial or else Strategy_Rate /= Benchmark_Rate
        or else N /= Benchmark'Length
      then
         raise Incompatible;
      end if;
      Admit (N, 1, Limits);
      for I in Strategy'Range loop
         declare
            Other : Minute_Timing renames Benchmark (Benchmark'First + (I - Strategy'First)).Timing;
         begin
            Check (Strategy (I).Timing, Other);
            Check_Geometry (Strategy (I).Timing);
            Check_Geometry (Other);
         end;
         if I = Strategy'First or else Strategy (I).Timing.Day /= Strategy (I - 1).Timing.Day then
            Days := Days + 1;
         end if;
      end loop;
      Admit (N, Days, Limits);
      return Item : Result := (Performance.Analyze (Strategy_Initial, Strategy, Strategy_Rate),
                               Performance.Analyze (Benchmark_Initial, Benchmark, Benchmark_Rate), others => <>) do
         Complete (Item, Clock, null);
      end return;
   end Analyze;

   function Analyze
     (Strategy, Benchmark : Portfolios.Result; Strategy_Rate, Benchmark_Rate : Frequency;
      Limits : Budget; Profile : access Timings := null) return Result
   is
      use type Portfolios.Configuration;
      N : constant Natural := Portfolios.Valuation_Count (Strategy);
      A : Portfolios.Configuration := Portfolios.Settings_Of (Strategy);
      B : constant Portfolios.Configuration := Portfolios.Settings_Of (Benchmark);
      Started : constant Time := Clock;
      Days : Natural := 0;
      Prior : Collection.Date := (others => ' ');
   begin
      A.Ceiling := B.Ceiling;
      if A /= B or else Strategy_Rate /= Benchmark_Rate or else N /= Portfolios.Valuation_Count (Benchmark) then
         raise Incompatible;
      end if;
      Admit (N, 1, Limits);
      for I in 1 .. N loop
         declare
            T : constant Minute_Timing := Portfolios.Valuation_At (Strategy, I).Timing;
         begin
            Check (T, Portfolios.Valuation_At (Benchmark, I).Timing);
            if I = 1 or else Prior /= T.Day then
               Days := Days + 1;
               Prior := T.Day;
            end if;
         end;
      end loop;
      Admit (N, Days, Limits);
      return Item : Result := (Performance.Analyze (Strategy, Strategy_Rate),
                               Performance.Analyze (Benchmark, Benchmark_Rate), others => <>) do
         Complete (Item, Started, Profile);
      end return;
   end Analyze;
end Market.Backtest.Intraday.Performance.Relative;

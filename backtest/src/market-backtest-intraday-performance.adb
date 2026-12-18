--  SPDX-License-Identifier: Apache-2.0
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Market.Backtest.Return_Math; use Market.Backtest.Return_Math;

package body Market.Backtest.Intraday.Performance is
   package Daily renames Backtest.Performance;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);
   use type Money.Amount, Ratio, Replay.Phase;

   type Rows is array (Positive range <>) of Point;
   type Storage (N, Days : Positive) is record
      Totals : Summary;
      Releases : Rows (1 .. N);
      Sessions : Rows (1 .. Days);
   end record;
   procedure Free is new Ada.Unchecked_Deallocation (Storage, Handle);

   overriding procedure Finalize (Item : in out Report) is
   begin
      Free (Item.Data);
   end Finalize;

   function Retained_Bytes (Item : Report) return Long_Long_Integer is
     (Long_Long_Integer (Item'Size + Item.Data.all'Size) / 8);
   function Summary_Of (Item : Report) return Summary is (Item.Data.Totals);
   function Release_At (Item : Report; Index : Positive) return Point is (Item.Data.Releases (Index));
   function Session_At (Item : Report; Index : Positive) return Point is
     (if Index <= Item.Data.Totals.Sessions.Count then Item.Data.Sessions (Index) else raise Constraint_Error);

   type Accumulator is record
      Peak : Location;
      Previous, First_Base, First_Change : Money.Amount;
      Total, Correction, Center, M2 : Ratio := 0.0;
   end record;

   --  Center on the first return. Near it, subtract the exact fractions
   --  before conversion to preserve even sub-ulp dispersion. Products here
   --  are bounded by two 37-digit coefficients, independent of history.
   function Offset (A, B, C, D : Money.Amount; Value : Ratio) return Ratio is
      package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
      package Exact is new Big.Signed_Conversions (Money.Amount);
      function Q (X : Money.Amount) return Big.Valid_Big_Integer renames Exact.To_Big_Integer;
      use type Big.Big_Integer;
      First : constant Ratio := Ratio (C) / Ratio (D);
   begin
      if A = C and (A = 0 or B = D) then
         return 0.0;
      elsif abs (Value - First) > 1.0E-5 * abs First then
         return Value - First;
      else
         return Ratio'Value (Big.To_String (Q (A) * Q (D) - Q (C) * Q (B))) / Ratio (B) / Ratio (D);
      end if;
   end Offset;

   procedure Accumulate (State : in out Accumulator; Stats : in out Statistics; Row : Point) is
      N : constant Positive := Stats.Defined + 1;
      X, Sum, Difference : Ratio;
   begin
      if not Row.Period_Return.Available then
         Stats.Undefined := Stats.Undefined + 1;
         return;
      end if;
      Stats.Defined := N;
      if N = 1 then
         State.First_Base := State.Previous;
         State.First_Change := Row.Change;
      end if;
      --  Neumaier compensated total for the mean, and shifted Welford
      --  recurrence for dispersion. Never subtract two raw second moments.
      X := Row.Period_Return.Value;
      Sum := State.Total + X;
      State.Correction := State.Correction +
        (if abs State.Total >= abs X then (State.Total - Sum) + X else (X - Sum) + State.Total);
      State.Total := Sum;
      X := Offset (Row.Change, State.Previous, State.First_Change, State.First_Base, X);
      Difference := X - State.Center;
      State.Center := State.Center + Difference / Ratio (N);
      State.M2 := State.M2 + Difference * (X - State.Center);
   end Accumulate;

   procedure Finish (State : Accumulator; Stats : in out Statistics; Initial : Money.Amount) is
      N : constant Positive := Stats.Count;
   begin
      Stats.Net_Profit := State.Previous - Initial;
      Stats.Total_Return := Daily.Period_Return (Initial, State.Previous).Value;
      if Stats.Undefined = 0 then
         Stats.Mean := (True, (State.Total + State.Correction) / Ratio (N));
         if N >= 2 then
            Stats.Deviation := (True, Math.Sqrt (State.M2 / Ratio (N - 1)));
            if Stats.Deviation.Value > 0.0 then
               Stats.Sharpe := (True, Stats.Mean.Value / Stats.Deviation.Value);
            end if;
         end if;
      end if;
   end Finish;

   procedure Push
     (State : in out Accumulator; Stats : in out Statistics; Current : Location;
      V : Observation; First : Positive; Any_Stale : Boolean; Row : out Point)
   is
      Worst : Drawdown renames Stats.Maximum_Drawdown;
      Loss : Money.Amount;
   begin
      Stats.Count := Stats.Count + 1;
      if V.Stale_Held > 0 then
         Stats.Stale_Valuations := Stats.Stale_Valuations + 1;
      end if;
      if Current.Equity > State.Peak.Equity then
         State.Peak := Current;
      end if;
      Loss := State.Peak.Equity - Current.Equity;
      Row := (First, Current.Evaluation - First + 1, Current, V.Stale_Held, V.Stale_Flat,
              Any_Stale, Current.Equity - State.Previous,
              Daily.Period_Return (State.Previous, Current.Equity), State.Peak, Loss,
              Ratio (Loss) / Ratio (State.Peak.Equity));
      --  Recovery belongs to the winning trough, not to the running peak.
      --  A strictly worse loss replaces the entire episode including recovery.
      if Greater (Loss, State.Peak.Equity, Worst.Loss, Worst.Peak.Equity) then
         Worst := (True, State.Peak, Current, Loss, Row.Drawdown_Fraction, False, Current);
      elsif Worst.Has_Loss and then not Worst.Recovered and then Current.Equity >= Worst.Peak.Equity then
         Worst.Recovered := True;
         Worst.Recovery := Current;
      end if;
      Accumulate (State, Stats, Row);
      State.Previous := Current.Equity;
   end Push;

   procedure Scan
     (Initial : Money.Amount; N : Positive; Digest : String; Rate : Frequency;
      Get : not null access function (Index : Positive) return Observation;
      Data : Handle; Result : out Summary)
   is
      V : Observation := Get (1);
      Base : constant Location := (0, V.Timing, V.Timing.Label, Initial);
      Empty : constant Drawdown := (False, Base, Base, 0, 0.0, False, Base);
      R, S : Accumulator := (Base, Initial, Initial, 0, others => <>);
      Current : Location := Base;
      Row : Point;
      First : Positive := 1;
      Stale : Boolean := False;
      Annualizer : constant Ratio := Math.Sqrt (Ratio (Rate));

      --  Flush the pending last evaluation only on a Day change or EOF.
      --  Neither the next release nor the source digest enters a prefix row.
      procedure Close_Group is
      begin
         if Result.Sessions.Count = Replay.Max_Sessions then
            raise Daily.Invalid_Series with "too many trading days";
         end if;
         Push (S, Result.Sessions, Current, V, First, Stale, Row);
         if Stale then
            Result.Sessions_With_Stale := Result.Sessions_With_Stale + 1;
         end if;
         if Data /= null then
            Data.Sessions (Result.Sessions.Count) := Row;
         end if;
      end Close_Group;
   begin
      Result := (Replay_Digest => Digest, Baseline => Base, Ending_Equity => Initial,
                 Releases | Sessions => (Maximum_Drawdown => Empty, others => <>),
                 Sessions_Per_Year => Rate, others => <>);
      for I in 1 .. N loop
         if I > 1 then
            declare
               Next : constant Observation := Get (I);
            begin
               if Next.Timing.Day /= V.Timing.Day then
                  Close_Group;
                  First := I;
                  Stale := False;
               end if;
               V := Next;
            end;
         end if;
         Current := (I, V.Timing, V.Timing.Available_At, V.Equity);
         Stale := Stale or V.Stale_Held > 0;
         Result.Stale_Held := Result.Stale_Held + V.Stale_Held;
         Result.Stale_Flat := Result.Stale_Flat + V.Stale_Flat;
         Push (R, Result.Releases, Current, V, I, V.Stale_Held > 0, Row);
         if Data /= null then
            Data.Releases (I) := Row;
         end if;
      end loop;
      Close_Group;
      Finish (R, Result.Releases, Initial);
      Finish (S, Result.Sessions, Initial);
      Result.Ending_Equity := Current.Equity;
      if Result.Sessions.Deviation.Available then
         Result.Annualized_Volatility := (True, Result.Sessions.Deviation.Value * Annualizer);
      end if;
      if Result.Sessions.Sharpe.Available then
         Result.Annualized_Sharpe := (True, Result.Sessions.Sharpe.Value * Annualizer);
      end if;
      Result.CAGR := Growth (Initial, Current.Equity, Ordinal (V.Timing.Day) - Ordinal (Base.Timing.Day));
   end Scan;

   procedure Read_Portfolio
     (Source : Portfolios.Result; Rate : Frequency; Data : Handle; Result : out Summary)
   is
      function Get (Index : Positive) return Observation is
         V : constant Portfolios.Valuation := Portfolios.Valuation_At (Source, Index);
      begin
         return (V.Timing, V.Account.Equity, V.Stale_Held, V.Stale_Flat);
      end Get;
   begin
      Scan (Portfolios.Initial_Balances (Source).Equity, Portfolios.Valuation_Count (Source),
            Portfolios.Replay_Digest (Source), Rate, Get'Access, Data, Result);
   end Read_Portfolio;

   function Summarize (Source : Portfolios.Result; Sessions_Per_Year : Frequency) return Summary is
   begin
      return Result : Summary do
         Read_Portfolio (Source, Sessions_Per_Year, null, Result);
      end return;
   end Summarize;

   function Analyze (Source : Portfolios.Result; Sessions_Per_Year : Frequency) return Report is
      N : constant Positive := Portfolios.Valuation_Count (Source);
   begin
      return Item : Report do
         Item.Data := new Storage (N, Positive'Min (N, Replay.Max_Sessions));
         Read_Portfolio (Source, Sessions_Per_Year, Item.Data, Item.Data.Totals);
      end return;
   end Analyze;

   function Analyze (Initial : Money.Amount; Items : Observations; Sessions_Per_Year : Frequency) return Report is
      function Get (Index : Positive) return Observation is
         J : constant Positive := Items'First + (Index - 1);
         V : Observation renames Items (J);
         T : Minute_Timing renames V.Timing;
      begin
         Bars.Validate_Timestamp (T.Day & "T00:00:00Z");
         Bars.Validate_Timestamp (T.Label);
         Bars.Validate_Timestamp (T.Available_At);
         if T.Stage /= Replay.Evaluation or else T.Available_At <= T.Label or else V.Equity < 0
           or else V.Stale_Held > Replay.Max_Series or else V.Stale_Flat > Replay.Max_Series - V.Stale_Held
         then
            raise Daily.Invalid_Series with "invalid evaluation";
         end if;
         if Index > 1 then
            declare
               Prior : Minute_Timing renames Items (J - 1).Timing;
            begin
               if T.Sequence - 1 /= Prior.Sequence or else T.Day < Prior.Day or else T.Label <= Prior.Label
                 or else T.Available_At <= Prior.Available_At
               then
                  raise Daily.Invalid_Series with "unordered evaluation";
               end if;
            end;
         end if;
         return V;
      exception
         when Bars.Invalid_Bar => raise Daily.Invalid_Series with "invalid clock";
      end Get;
   begin
      if Initial <= 0 or else Items'Length not in 1 .. Replay.Intraday.Max_Releases then
         raise Daily.Invalid_Series with "invalid capital or length";
      end if;
      return Item : Report do
         Item.Data := new Storage (Items'Length, Positive'Min (Items'Length, Replay.Max_Sessions));
         Scan (Initial, Items'Length, String'(1 .. 64 => ' '), Sessions_Per_Year,
               Get'Access, Item.Data, Item.Data.Totals);
      end return;
   end Analyze;
end Market.Backtest.Intraday.Performance;

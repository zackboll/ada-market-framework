--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with GNAT.SHA256;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Market.Backtest.Money;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Validation.Statistics.Intraday;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Intraday.Regimes.Analysis is
   use Daily;
   package IP renames Backtest.Intraday.Performance;
   package P renames Backtest.Intraday.Portfolios;
   package B renames Backtest.Intraday.Benchmarks;
   package S renames Statistics;
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   subtype Amount is Backtest.Money.Amount;
   subtype Real is Perf.Ratio;
   package Exact is new Big.Signed_Conversions (Amount);
   function Q (Value : Amount) return Sum renames Exact.To_Big_Integer;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   use type Big.Big_Integer, Real, Amount;
   Zero : constant Sum := Q (0);

   procedure Add (D : in out Distribution; M2 : in out Real; X : Real; Sign : Sum) is
      Diff : Real;
   begin
      D.Defined := D.Defined + 1;
      if Sign > Zero then
         D.Positive_Count := D.Positive_Count + 1;
      elsif Sign < Zero then
         D.Negative_Count := D.Negative_Count + 1;
      else
         D.Flat := D.Flat + 1;
      end if;
      if D.Defined = 1 then
         D.Mean := (True, X);
         D.Best := D.Mean;
         D.Worst := D.Mean;
      else
         Diff := X - D.Mean.Value;
         D.Mean.Value := D.Mean.Value + Diff / Real (D.Defined);
         M2 := M2 + Diff * (X - D.Mean.Value);
         D.Dispersion := (True, Math.Sqrt (M2 / Real (D.Defined - 1)));
         D.Best.Value := Real'Max (D.Best.Value, X);
         D.Worst.Value := Real'Min (D.Worst.Value, X);
      end if;
   end Add;

   --  Same shared clock as minute comparisons: local sequence, phase and
   --  interval numbers need not agree. No per-minute arrays are retained.
   procedure Admit
     (N, Warm : Natural; Clock : Timeline; Budget : Limits;
      Get : not null access function (I : Positive) return Backtest.Intraday.Minute_Timing)
   is
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
   begin
      if Warm > Budget.Source or else N > Budget.Source - Warm or else Count (Clock) > Budget.Evaluation
        or else Budget.Buckets < 7
      then
         raise Limit_Exceeded;
      end if;
      Frame (Hash, "market-minute-regime-clock-v1");
      for I in 1 .. N loop
         declare
            T : constant Backtest.Intraday.Minute_Timing := Get (I);
         begin
            Frame (Hash, T.Day);
            Frame (Hash, T.Label);
            Frame (Hash, T.Available_At);
         end;
      end loop;
      if GNAT.SHA256.Digest (Hash) /= Clock.Key.Clock_ID then
         raise Misaligned;
      end if;
   end Admit;

   function Build
     (Input : S.Source; Clock : Timeline; Budget : Limits; Net, Passive : Amount;
      Expected : IP.Drawdown; Final : P.Balances; Scenario : S.Digest;
      Account : access function (I : Positive) return P.Balances) return Report
   is
      E : constant S.Evidence := S.Source_Evidence (Input);
      Initial : constant Amount := S.At_Ordinal (Input, 1).Strategy.Before;
      Peak : Point := (0, Row (Clock, 1).Opening.Day, E.Funding, Row (Clock, 1).Label, Initial);
      Trough : Point := Peak;
      Depth : Amount := 0;
      Underwater : Natural := 0;
      Path, Decline : Counts := [others => 0];
      Previous : P.Balances;
      Fees, Slip, Realized, Excess : Sum := Zero;
      type Moments is record
         All_S, Paired_S, Paired_B, Active : Real := 0.0;
      end record;
      M2 : array (Regime) of Moments;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;

      procedure Finish (R : in out Report; Recovery : Point; Closed : Boolean) is
         D : Episode (Closed);
      begin
         D.Peak := Peak;
         D.Trough := Trough;
         D.Duration := Underwater;
         D.Loss := Depth;
         D.Magnitude := Real (Depth) / Real (Peak.Equity);
         D.Decline := Decline;
         if Closed then
            D.Recovery := Recovery;
         end if;
         R.Drawdowns.Append (D);
         --  Strict exact loss fractions preserve the first trough on ties.
         if R.Maximum = 0 or else Q (Depth) * Q (R.Drawdowns (R.Maximum).Peak.Equity) >
           Q (R.Drawdowns (R.Maximum).Loss) * Q (Peak.Equity)
         then
            R.Maximum := R.Drawdowns.Last_Index;
         end if;
         Underwater := 0;
         Depth := 0;
         Path := [others => 0];
      end Finish;

      procedure Step (R : in out Report; Now : Point) is
         High : Amount := Peak.Equity;
         Loss : Amount;
      begin
         Perf.Drawdown_Step (High, Now.Equity, Loss);
         if Loss = 0 then
            if Underwater > 0 then
               Finish (R, Now, True);
            end if;
            if High > Peak.Equity then
               Peak := Now;
            end if;
         else
            if Underwater = 0 and then R.Drawdowns.Last_Index >= Budget.Episodes then
               raise Limit_Exceeded with "underwater intervals";
            end if;
            Underwater := Underwater + 1;
            Path (Now.Label) := Path (Now.Label) + 1;
            if Loss > Depth then
               Depth := Loss;
               Trough := Now;
               Decline := Path;
            end if;
         end if;
      end Step;
   begin
      Frame (Hash, "market-minute-regime-attribution-v1");
      Frame (Hash, Identity (Clock));
      Frame (Hash, E.ID);
      Frame (Hash, E.Parent);
      if Scenario /= S.No_Origin then
         if (for some C of Scenario => C not in '0' .. '9' | 'a' .. 'f') then
            raise S.Invalid_Source with "invalid scenario digest";
         end if;
         Frame (Hash, Scenario);
      end if;
      return R : Report do
         R.Reference := Reference (Clock);
         R.Evidence := E;
         R.Scenario := Scenario;
         R.Parent := E.Parent;
         R.Calendar := Identity (Clock);
         R.Scheduled := E.Count;
         R.Paired := E.Paired;
         R.Net := Zero;
         R.Passive := Zero;
         R.Periods.Reserve_Capacity (Ada.Containers.Count_Type (E.Count));
         for C of R.By_Label loop
            C := (Profit | Benchmark | Excess | Realized | Commissions | Slippage => Zero, others => <>);
         end loop;
         for I in 1 .. E.Count loop
            declare
               G : constant S.Session_Evidence := S.Session_At (Input, I);
               O : constant S.Observation := S.At_Ordinal (Input, I);
               T : constant Classification := Row (Clock, I);
               C : Contribution renames R.By_Label (T.Label);
               M : Moments renames M2 (T.Label);
               A : S.Period_Return renames O.Strategy;
               Change : constant Sum := Q (A.After) - Q (A.Before);
            begin
               if O.Day /= T.Closing.Day or O.At_Time /= T.Closing.Available_At then
                  raise Misaligned;
               end if;
               R.Flat.Strategy (T.Label) := R.Flat.Strategy (T.Label) + G.Strategy.Stale_Flat;
               R.Flat.Benchmark (T.Label) := R.Flat.Benchmark (T.Label) + G.Benchmark.Stale_Flat;
               Frame (Hash, G.Strategy.Stale_Flat'Image);
               Frame (Hash, G.Benchmark.Stale_Flat'Image);
               Step (R, (I, O.Day, O.At_Time, T.Label, A.After));
               C.Scheduled := C.Scheduled + 1;
               C.Profit := C.Profit + Change;
               C.Stale := C.Stale + A.Stale_Marks;
               if A.Change.Available then
                  Add (C.Returns, M.All_S, A.Change.Value, Change);
               else
                  C.Undefined := C.Undefined + 1;
               end if;
               if O.Paired then
                  declare
                     Other : S.Period_Return renames O.Benchmark;
                     Gain : constant Sum := Q (Other.After) - Q (Other.Before);
                  begin
                     R.Periods.Append (Assignment'(True, T, G, A, Other));
                     C.Benchmark := C.Benchmark + Gain;
                     C.Benchmark_Stale := C.Benchmark_Stale + Other.Stale_Marks;
                     if A.Change.Available and Other.Change.Available then
                        declare
                           --  Subtract before rounding, as in Performance.Relative.
                           Num : constant Sum := Change * Q (Other.Before) - Gain * Q (A.Before);
                           Den : constant Sum := Q (A.Before) * Q (Other.Before);
                        begin
                           Add (C.Strategy_Paired, M.Paired_S, A.Change.Value, Change);
                           Add (C.Benchmark_Paired, M.Paired_B, Other.Change.Value, Gain);
                           Add (C.Active, M.Active, Real'Value (Big.To_String (Num)) / Real'Value (Big.To_String (Den)), Num);
                        end;
                     end if;
                  end;
               else
                  declare
                     Now : constant P.Balances := Account (G.Last_Evaluation);
                     Period : constant Assignment :=
                       (False, T, G, A, Q (Now.Realized) - Q (Previous.Realized),
                        Q (Now.Commissions) - Q (Previous.Commissions), Q (Now.Slippage) - Q (Previous.Slippage));
                  begin
                     R.Periods.Append (Period);
                     C.Realized := C.Realized + Period.Realized;
                     C.Commissions := C.Commissions + Period.Commissions;
                     C.Slippage := C.Slippage + Period.Slippage;
                     Frame (Hash, Big.To_String (Period.Realized));
                     Frame (Hash, Big.To_String (Period.Commissions));
                     Frame (Hash, Big.To_String (Period.Slippage));
                     Previous := Now;
                  end;
               end if;
            end;
         end loop;
         if Underwater > 0 then
            Finish (R, Peak, False);
         end if;
         for C of R.By_Label loop
            if R.Paired then
               C.Excess := C.Profit - C.Benchmark;
            end if;
            Fees := Fees + C.Commissions;
            Slip := Slip + C.Slippage;
            Realized := Realized + C.Realized;
            Excess := Excess + C.Excess;
            R.Net := R.Net + C.Profit;
            R.Passive := R.Passive + C.Benchmark;
            Frame (Hash, C.Scheduled'Image);
            Frame (Hash, C.Undefined'Image);
            Frame (Hash, C.Stale'Image);
            Frame (Hash, C.Benchmark_Stale'Image);
            Frame (Hash, Big.To_String (C.Profit));
            Frame (Hash, Big.To_String (C.Realized));
            Frame (Hash, Big.To_String (C.Commissions));
            Frame (Hash, Big.To_String (C.Slippage));
            Frame (Hash, Big.To_String (C.Benchmark));
            Frame (Hash, Big.To_String (C.Excess));
         end loop;
         if R.Net /= Q (Net) or R.Passive /= Q (Passive)
            or (R.Paired and Excess /= R.Net - R.Passive)
            or (not R.Paired and (Fees /= Q (Final.Commissions) or Slip /= Q (Final.Slippage)
                                 or Realized /= Q (Final.Realized)))
         then
            raise Program_Error with "regime reconciliation";
         end if;
         --  Compare the winning session episode with the original engine,
         --  including first-equal recovery. Never compare release drawdowns.
         if Expected.Has_Loss /= (R.Maximum > 0) then
            raise Program_Error with "session drawdown presence";
         elsif Expected.Has_Loss then
            declare
               D : constant Episode := R.Drawdowns.Element (R.Maximum);
               function Matches (A : Point; B : IP.Location) return Boolean is
                 (A.Equity = B.Equity and A.At_Time = B.At_Time and
                  (if A.Ordinal = 0 then B.Evaluation = 0
                   else R.Periods (A.Ordinal).Session.Last_Evaluation = B.Evaluation));
            begin
               if D.Loss /= Expected.Loss or else not Matches (D.Peak, Expected.Peak)
                 or else not Matches (D.Trough, Expected.Trough) or else D.Recovered /= Expected.Recovered
                 or else (D.Recovered and then not Matches (D.Recovery, Expected.Recovery))
               then
                  raise Program_Error with "session drawdown coordinates";
               end if;
            end;
         end if;
         R.ID := GNAT.SHA256.Digest (Hash);
      end return;
   end Build;

   function Attribute
     (Item : P.Result; Clock : Timeline; Budget : Limits; Rate : IP.Frequency;
      Origin : S.Digest := S.No_Origin; Scenario : S.Digest := S.No_Origin) return Report
   is
      N : constant Natural := P.Valuation_Count (Item);
      function Timing (I : Positive) return Backtest.Intraday.Minute_Timing is (P.Valuation_At (Item, I).Timing);
      function Account (I : Positive) return P.Balances is (P.Valuation_At (Item, I).Account);
   begin
      Admit (N, P.Release_Count (Item, Replay.Warm_Up), Clock, Budget, Timing'Access);
      return Build (S.Intraday.Capture (Item, Rate, S.Allow_Stale, Count (Clock), Origin), Clock, Budget,
                    P.Summary (Item).Net_Profit, 0, IP.Summarize (Item, Rate).Sessions.Maximum_Drawdown,
                    P.Summary (Item).Final, Scenario, Account'Access);
   end Attribute;

   function Attribute
     (Item : B.Result; Clock : Timeline; Budget : Limits; Origin : S.Digest := S.No_Origin; Scenario : S.Digest := S.No_Origin) return Report
   is
      Whole : constant IP.Relative.Comparison := B.Summary_Of (Item);
      function Timing (I : Positive) return Backtest.Intraday.Minute_Timing is
        (B.Release_At (Item, I).Strategy.Last.Timing);
   begin
      Admit (Whole.Releases.Count, 0, Clock, Budget, Timing'Access);
      return Build (S.Intraday.Capture (Item, S.Allow_Stale, Count (Clock), Origin), Clock, Budget,
                    Whole.Strategy.Sessions.Net_Profit, Whole.Benchmark.Sessions.Net_Profit,
                    Whole.Strategy.Sessions.Maximum_Drawdown, (others => <>), Scenario, null);
   end Attribute;
end Market.Validation.Intraday.Regimes.Analysis;

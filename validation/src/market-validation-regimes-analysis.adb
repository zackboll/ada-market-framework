--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;
with GNAT.SHA256;
with Market.Validation.Training; use Market.Validation.Training;

package body Market.Validation.Regimes.Analysis is
   package P renames Backtest.Portfolios;
   package B renames Backtest.Benchmarks;
   package S renames Statistics;
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   subtype Amount is Backtest.Money.Amount;
   subtype Real is Perf.Ratio;
   package Exact is new Big.Signed_Conversions (Amount);
   function Q (Value : Amount) return Sum renames Exact.To_Big_Integer;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Real);
   use type Big.Big_Integer, Real, Amount, Backtest.Session_Opening;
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

   procedure Admit (N, Source : Natural; Clock : Timeline; Budget : Limits) is
   begin
      if N /= Count (Clock) then
         raise Misaligned;
      elsif N > Budget.Evaluation or Source > Budget.Source or Budget.Buckets < 7 then
         raise Limit_Exceeded;
      end if;
   end Admit;

   function Build
     (Input : S.Source; Clock : Timeline; Budget : Limits; Net, Passive : Amount;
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
      Frame (Hash, "market-regime-attribution-v1");
      Frame (Hash, Identity (Clock));
      Frame (Hash, E.ID);
      Frame (Hash, E.Parent);
      return R : Report do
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
               O : constant S.Observation := S.At_Ordinal (Input, I);
               T : constant Classification := Row (Clock, I);
               C : Contribution renames R.By_Label (T.Label);
               M : Moments renames M2 (T.Label);
               A : S.Period_Return renames O.Strategy;
               Change : constant Sum := Q (A.After) - Q (A.Before);
            begin
               if O.Day /= T.Session.Day or O.At_Time /= T.Session.Eligible_UTC then
                  raise Misaligned;
               end if;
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
                     R.Periods.Append (Assignment'(True, T, A, Other));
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
                     Now : constant P.Balances := Account (I);
                     Period : constant Assignment :=
                       (False, T, A, Q (Now.Realized) - Q (Previous.Realized),
                        Q (Now.Commissions) - Q (Previous.Commissions), Q (Now.Slippage) - Q (Previous.Slippage));
                  begin
                     R.Periods.Append (Period);
                     C.Realized := C.Realized + Period.Realized;
                     C.Commissions := C.Commissions + Period.Commissions;
                     C.Slippage := C.Slippage + Period.Slippage;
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
         end loop;
         if R.Net /= Q (Net) or R.Passive /= Q (Passive) then
            raise Program_Error with "regime reconciliation";
         end if;
         R.ID := GNAT.SHA256.Digest (Hash);
      end return;
   end Build;

   function Attribute (Item : P.Result; Clock : Timeline; Budget : Limits) return Report is
      N : constant Natural := P.Release_Count (Item, Replay.Evaluation);
      Warm : constant Natural := P.Release_Count (Item, Replay.Warm_Up);
      function Account (I : Positive) return P.Balances is (P.Valuation_At (Item, I).Account);
   begin
      Admit (N, N + Warm, Clock, Budget);
      for I in 1 .. N loop
         if P.Session_At (Item, Warm + I).Opening /= Row (Clock, I).Opening then
            raise Misaligned;
         end if;
      end loop;
      return Build (S.Capture (Item, S.Allow_Stale, N), Clock, Budget,
                    P.Summary (Item).Metrics.Net_Profit, 0, Account'Access);
   end Attribute;

   function Attribute (Item : B.Result; Clock : Timeline; Budget : Limits) return Report is
      N : constant Natural := B.Scheduled_Count (Item);
      E : constant B.Evidence := B.Execution (Item);
   begin
      Admit (N, N, Clock, Budget);
      for I in 1 .. N loop
         if B.Opening_At (Item, I) /= Row (Clock, I).Opening then
            raise Misaligned;
         end if;
      end loop;
      return Build (S.Capture (Item, S.Allow_Stale, N), Clock, Budget,
                    E.Strategy_Report.Metrics.Net_Profit, E.Benchmark_Report.Metrics.Net_Profit, null);
   end Attribute;
end Market.Validation.Regimes.Analysis;

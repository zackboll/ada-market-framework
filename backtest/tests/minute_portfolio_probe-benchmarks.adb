--  SPDX-License-Identifier: Apache-2.0
--  Diagnostic output outside the financial stream. Large cases emit timings only.
separate (Minute_Portfolio_Probe)
procedure Benchmarks (Item : X.Result; Input : aliased M.Snapshot) is
   package P renames Market.Backtest.Intraday.Performance;
   package R renames P.Relative;
   Key : constant K.Series := M.Key_At (Input, 1);
   Spec : constant Passive.Definition :=
     (case Choice is
         when Passive.Cash => (Mode => Passive.Cash),
         when Passive.Fixed_Shares => (Passive.Fixed_Shares, Key, Size),
         when Passive.Allocated_Capital => (Passive.Allocated_Capital, Key, Allocation_Bps));
   Times : aliased Passive.Timings;
   Result : constant Passive.Result := Passive.Compare
     (Item, Input'Access, Spec, Settings, 250, 250, (100_000, 1_000_000, (100_000, 4096, 104_096)), Times'Access);
   Log : constant Passive.Evidence := Passive.Execution (Result);
   Stats : constant R.Comparison := Passive.Summary_Of (Result);
   function Opt (V : P.Metric) return String is (if V.Available then " " & V.Value'Image else " -");
   function Image (V : P.Point) return String is
     (Metadata (V.Last.Timing) & V.Last.Equity'Image & V.Stale_Held'Image & V.Stale_Flat'Image &
      " " & V.Any_Stale'Image & " " & V.Change'Image & Opt (V.Period_Return));
   procedure Print (V : R.View; Sessions : Boolean) is
      W : R.Episode renames V.Maximum_Drawdown;
   begin
      Put_Line ("@view" & V.Count'Image & V.Undefined'Image & V.Wins'Image & V.Losses'Image &
                V.Ties'Image & V.Winning_Streak'Image & V.Losing_Streak'Image & Opt (V.Mean) &
                Opt (V.Tracking_Error) & Opt (V.Information_Ratio) & Opt (W.Magnitude) &
                W.Peak'Image & W.Trough'Image & W.Recovery'Image);
      for J in 1 .. V.Count loop
         declare
            Row : constant R.Pair := (if Sessions then Passive.Session_At (Result, J)
                                       else Passive.Release_At (Result, J));
         begin
            Put_Line ("@pair" & Row.Strategy.First_Evaluation'Image & Row.Strategy.Count'Image &
                      Image (Row.Strategy) & Image (Row.Benchmark) & Row.Strategy_Wealth'Image &
                      Row.Benchmark_Wealth'Image & Opt (Row.Relative_Wealth) & Opt (Row.Cumulative_Return) &
                      Opt (Row.Active_Return) & Opt (Row.Drawdown));
         end;
      end loop;
   end Print;
begin
   pragma Assert (Log.Passive_Runs = 1);
   if Benchmark then
      Put_Line (Times.Admission'Image & Times.Execution'Image & Times.Analysis.Construction'Image &
                Times.Analysis.Analytics'Image & Times.Analysis.Identity'Image &
                Passive.Retained_Bytes (Result)'Image & Peak_KiB'Image & Stats.Releases.Count'Image &
                Stats.Sessions.Count'Image);
      return;
   end if;
   Put_Line ("@ids " & Log.Strategy_Trace & " " & Log.Benchmark_Trace & " " & Log.Benchmark_ID &
             " " & Stats.Identity & " " & Log.Comparison_ID);
   Put_Line ("@run" & Log.Passive_Runs'Image & Log.Account.Intentions'Image & Log.Account.Buys'Image &
             Log.Account.Cash_Deferrals'Image & Log.Account.Unresolved'Image & Log.Held'Image &
             Log.Account.Final.Cash'Image & Log.Account.Final.Commissions'Image & Log.Account.Final.Slippage'Image &
             (if Log.Desired.Present then Log.Desired.Origin.Sequence'Image & Log.Desired.Target'Image else " - -") &
             (if Log.Fill.Present then Log.Fill.Opening.Sequence'Image else " -"));
   Put_Line ("@totals " & Stats.Strategy.Releases.Net_Profit'Image & " " & Stats.Benchmark.Releases.Net_Profit'Image &
             " " & Stats.Excess_Profit'Image & " " & Stats.Excess_Return'Image & Opt (Stats.Terminal_Wealth) &
             Opt (Stats.Cumulative_Return) & Opt (Stats.Annualized_Tracking_Error) &
             Opt (Stats.Annualized_Information_Ratio));
   Print (Stats.Releases, False);
   Print (Stats.Sessions, True);
end Benchmarks;

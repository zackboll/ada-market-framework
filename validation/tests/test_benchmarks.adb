--  SPDX-License-Identifier: Apache-2.0
--  Offline synthetic qualification. Prints numerical evidence for oracle.py;
--  assertions fail nonzero for schedule, execution or availability defects.

with Ada.Calendar; use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Collection;
with Market.Replay;
with Market.Storage;
with Market.Strategies;
with Market.Validation.Statistics.Bootstrap;

procedure Test_Benchmarks is
   package BT renames Market.Backtest;
   package B renames BT.Benchmarks;
   package F renames BT.Performance;
   package R renames F.Relative;
   package M renames BT.Money;
   package P renames BT.Portfolios;
   package Replay renames Market.Replay;
   package S renames Market.Strategies;
   package Stats renames Market.Validation.Statistics;
   package Boot renames Stats.Bootstrap;
   use type M.Amount, F.Ratio, S.Target_Quantity;

   type Amounts is array (BT.Schedule_Index range <>) of M.Amount;
   Origin : constant Time := Ada.Calendar.Formatting.Time_Of (2024, 1, 1);
   Baseline : constant Market.Collection.Timestamp := "2024-01-01T14:30:00Z";

   function Series (Values : Amounts; Stale_At : Natural := 0) return F.Observations is
   begin
      return Items : F.Observations (Values'Range) do
         for I in Items'Range loop
            declare
               Day : constant Market.Collection.Date := Ada.Calendar.Formatting.Image
                 (Origin + Duration ((I - Values'First) * 86_400)) (1 .. 10);
            begin
               Items (I) := (Day, Day & "T21:00:00Z", Values (I), I = Stale_At);
            end;
         end loop;
      end return;
   end Series;

   procedure Emit (Name : String; Value : F.Ratio) is
   begin
      Put_Line (Name & " " & Value'Image);
   end Emit;

   procedure Emit (Name : String; Value : F.Metric) is
   begin
      pragma Assert (Value.Available, Name & " should be available");
      Emit (Name, Value.Value);
   end Emit;

   procedure Numbers is
      A : constant F.Observations := Series ([106, 104, 112, 111, 113], 2);
      E : constant F.Observations := Series ([110, 99, 121, 114, 120], 4);
      Item : constant R.Result := R.Analyze (100, 100, Baseline, A, E, 252, 252);
      T : constant R.Report := R.Summary_Of (Item);
   begin
      pragma Assert ((T.Strategy_Start = 100 and T.Benchmark_Start = 100 and T.Strategy_Final = 113
                     and T.Benchmark_Final = 120 and T.Strategy.Net_Profit = 13 and T.Benchmark.Net_Profit = 20)
                     and then T.Excess_PnL.Available and then T.Excess_PnL.Value = -7, "exact cash reconciliation");
      pragma Assert (T.Scheduled = 5 and T.Defined = 5 and T.Undefined = 0 and T.Benchmark_Wins = 3
                     and T.Strategy_Wins = 2 and T.Ties = 0 and T.Longest_Losing = 1 and T.Longest_Winning = 1,
                     "period diagnostics");
      pragma Assert (T.Positive_Benchmark = 3 and T.Negative_Benchmark = 2 and T.Zero_Benchmark = 0
                     and T.Either_Stale = 2 and T.Strategy.Stale_Valuations = 1 and T.Benchmark.Stale_Valuations = 1,
                     "capture and staleness counts");
      pragma Assert (R.Pair_At (Item, 2).Strategy_Stale and R.Pair_At (Item, 4).Benchmark_Stale);
      pragma Assert (R.Identity (Item) = R.Identity (R.Analyze (100, 100, Baseline, A, E, 252, 252)));
      pragma Assert (R.Identity (Item) /= R.Identity (R.Analyze (100, 100, Baseline, A, E, 12, 12)));
      pragma Assert (T.Drawdown.Available and then (T.Drawdown.Peak.Session = 2 and T.Drawdown.Trough.Session = 3
                     and T.Drawdown.Sessions_To_Trough = 1 and not T.Drawdown.Recovered), "relative peak/trough");
      Emit ("strategy-total", T.Strategy.Total_Return);
      Emit ("benchmark-total", T.Benchmark.Total_Return);
      Emit ("excess", T.Excess_Return);
      Emit ("terminal", T.Terminal_Wealth);
      Emit ("relative", T.Relative_Return);
      Emit ("strategy-cagr", T.Strategy.CAGR);
      Emit ("benchmark-cagr", T.Benchmark.CAGR);
      Emit ("cagr-difference", T.Excess_CAGR);
      Emit ("strategy-mean", T.Mean_Strategy);
      Emit ("benchmark-mean", T.Mean_Benchmark);
      Emit ("active-mean", T.Mean_Active);
      Emit ("strategy-variance", T.Strategy_Variance);
      Emit ("benchmark-variance", T.Benchmark_Variance);
      Emit ("active-variance", T.Active_Variance);
      Emit ("covariance", T.Covariance);
      Emit ("correlation", T.Correlation);
      Emit ("beta", T.Beta);
      Emit ("alpha", T.Alpha);
      Emit ("tracking", T.Tracking_Error);
      Emit ("information", T.Information_Ratio);
      Emit ("upside", T.Upside_Capture);
      Emit ("downside", T.Downside_Capture);
      Emit ("drawdown", T.Drawdown.Maximum);
      Emit ("current-drawdown", T.Drawdown.Current);
      for I in 1 .. 5 loop
         declare
            Row : constant R.Pair := R.Pair_At (Item, I);
            Key : constant String := Positive'Image (I) & " ";
         begin
            Emit ("strategy-return" & Key, Row.Strategy_Return);
            Emit ("benchmark-return" & Key, Row.Benchmark_Return);
            Emit ("active-return" & Key, Row.Active_Return);
            Emit ("strategy-wealth" & Key, Row.Strategy_Wealth);
            Emit ("benchmark-wealth" & Key, Row.Benchmark_Wealth);
            Emit ("relative-wealth" & Key, Row.Relative_Wealth);
         end;
      end loop;
   end Numbers;

   procedure Edge_Cases is
      function Summary (A, E : Amounts; AS0 : M.Amount := 100; BS0 : M.Amount := 100) return R.Report is
        (R.Summary_Of (R.Analyze (AS0, BS0, Baseline, Series (A), Series (E), 252, 252)));
      Same : constant R.Report := Summary ([110, 120, 122], [220, 240, 244], 100, 200);
      Bulk : constant M.Amount := 10 ** 35;
      Close : constant R.Report := Summary ([Bulk, Bulk + 1, Bulk], [Bulk, Bulk, Bulk], Bulk, Bulk);
      Small_Dispersion : constant R.Report := Summary
        ([Bulk / 2 + 1, Bulk / 4 + 3, Bulk / 8 + 1], [Bulk / 2, Bulk / 4, Bulk / 8], Bulk, Bulk);
      Constant_Return : constant R.Report := Summary ([70, 49], [140, 98], 100, 200);
      Constant_Strategy : constant R.Report := Summary ([70, 49], [125, 100]);
      Correlated : constant R.Report := Summary
        ([Bulk / 2, Bulk / 2 + 1, Bulk / 4], [Bulk / 2, Bulk / 2, Bulk / 4], Bulk, Bulk);
      Empty : constant R.Report := Summary ([], []);
      Single : constant R.Report := Summary ([0], [0]);
      Gap : constant R.Report := Summary ([110, 0, 120, 130], [100, 0, 100, 105]);
      Recover : constant R.Report := Summary ([100, 50, 100, 50], [100, 100, 100, 100]);
      Shifted : F.Observations := Series ([10, 20]);
      Original : constant F.Observations := Shifted;
      Result : R.Report;
   begin
      pragma Assert (Same.Ties = 3 and not Same.Excess_PnL.Available and Same.Beta.Value = 1.0
                     and Same.Tracking_Error.Value = 0.0 and not Same.Information_Ratio.Available);
      pragma Assert (Close.Strategy_Wins = 1 and Close.Benchmark_Wins = 1 and Close.Ties = 1
                     and Close.Tracking_Error.Value > 0.0 and not Close.Beta.Available
                     and not Close.Correlation.Available and not Close.Downside_Capture.Available);
      pragma Assert (Small_Dispersion.Tracking_Error.Available and then Small_Dispersion.Tracking_Error.Value > 0.0
                     and then Small_Dispersion.Tracking_Error.Value < 1.0E-31, "sub-mantissa active dispersion");
      pragma Assert (Constant_Return.Strategy_Variance.Value = 0.0 and Constant_Return.Benchmark_Variance.Value = 0.0
                     and Constant_Return.Tracking_Error.Value = 0.0 and not Constant_Return.Correlation.Available);
      pragma Assert (Constant_Strategy.Strategy_Variance.Value = 0.0 and Constant_Strategy.Beta.Value = 0.0
                     and not Constant_Strategy.Correlation.Available);
      pragma Assert (Correlated.Correlation.Value > 0.999999 and Correlated.Tracking_Error.Value > 0.0
                     and Correlated.Tracking_Error.Value < 1.0E-31);
      pragma Assert (Empty.Terminal_Wealth.Value = 1.0 and not Empty.Mean_Active.Available
                     and Empty.Drawdown.Maximum = 0.0 and Empty.Drawdown.Recovered);
      pragma Assert (Single.Defined = 1 and Single.Mean_Active.Value = 0.0 and not Single.Tracking_Error.Available
                     and not Single.Drawdown.Available and not Single.Terminal_Wealth.Available);
      pragma Assert (Gap.Undefined = 1 and Gap.Defined = 3 and Gap.Defined_Wealth = 3 and Gap.Terminal_Wealth.Available
                     and not Gap.Drawdown.Available and not Gap.Mean_Active.Available and not Gap.Upside_Capture.Available
                     and not Gap.Tracking_Error.Available and Gap.Longest_Winning = 1 and Gap.Ties = 1,
                     "undefined is not zero; recovery does not bridge gaps");
      pragma Assert (Recover.Drawdown.Peak.Session = 0 and Recover.Drawdown.Trough.Session = 2
                     and Recover.Drawdown.Recovered and Recover.Drawdown.Current = 0.5, "drawdown tie/recovery");
      Shifted (2).At_Time := Shifted (2).Day & "T21:00:01Z";
      begin
         Result := R.Summary_Of (R.Analyze (100, 100, Baseline, Original, Shifted, 252, 252));
         raise Program_Error with "timestamp mismatch accepted";
      exception
         when R.Incompatible_Series => null;
      end;
      begin
         Result := R.Summary_Of (R.Analyze (100, 100, Baseline, Original, Shifted (1 .. 1), 252, 252));
         raise Program_Error with "range mismatch accepted";
      exception
         when R.Incompatible_Series => null;
      end;
      Shifted (2) := Shifted (1);
      begin
         Result := R.Summary_Of (R.Analyze (100, 100, Baseline, Shifted, Shifted, 252, 252));
         raise Program_Error with "duplicate observation accepted";
      exception
         when F.Invalid_Series => null;
      end;
      Shifted := [Original (2), Original (1)];
      begin
         Result := R.Summary_Of (R.Analyze (100, 100, Baseline, Shifted, Shifted, 252, 252));
         raise Program_Error with "reversed observations accepted";
      exception
         when F.Invalid_Series => null;
      end;
      begin
         Result := Summary ([1], [1], 0, 1);
         raise Program_Error with "zero capital accepted";
      exception
         when F.Invalid_Series => null;
      end;
      begin
         Result := Summary ([1, -1], [1, 2], 1, 1);
         raise Program_Error with "negative equity accepted";
      exception
         when F.Invalid_Series => null;
      end;
      begin
         Result := R.Summary_Of (R.Analyze (100, 100, Baseline, Original, Original, 252, 12));
         raise Program_Error with "different annualization accepted";
      exception
         when R.Incompatible_Series => null;
      end;
   end Edge_Cases;

   procedure Execution is
      Input : aliased Replay.Snapshot;
      Schedule : BT.Execution_Schedule (1 .. 6);
      Data : constant Continuous_Data.Quotes :=
        [[(0.0, 0.0)], [(10.0, 10.0)], [(12.0, 12.0)], [(0.0, 0.0)], [(9.0, 10.0)], [(0.0, 0.0)]];
      Settings : constant P.Configuration := (M.Parse ("100"), 10.0, (M.Parse ("1"), 100),
                                              100, P.Cash_Constrained_Next_Open, 252);
      type Flat is new S.Strategy with null record;
      overriding procedure Start (Self : in out Flat) is null;
      overriding procedure Finish (Self : in out Flat; Outcome : S.Run_Outcome) is null;
      overriding procedure On_Release (Self : in out Flat; Batch : Replay.Batch; Decisions : in out S.Decision_Set);
      Calls : Natural := 0;
      overriding procedure On_Release (Self : in out Flat; Batch : Replay.Batch; Decisions : in out S.Decision_Set) is
      begin
         Calls := Calls + 1;
      end On_Release;
      Self : Flat;
      type Account_Flat is new P.Account_Strategy with null record;
      overriding procedure Start (Item : in out Account_Flat) is null;
      overriding procedure Finish (Item : in out Account_Flat; Outcome : S.Run_Outcome) is null;
      overriding procedure On_Account_Release
        (Item : in out Account_Flat; Batch : Replay.Batch; Account : P.Account_Snapshot;
         Decisions : in out S.Decision_Set) is null;
      Account_Self : Account_Flat;
      Passive_Input : aliased Replay.Snapshot;
      Other_Opens : BT.Execution_Schedule (1 .. 6);
   begin
      Continuous_Data.Generate (Input, Schedule, Data);
      Continuous_Data.Generate (Passive_Input, Other_Opens,
        [[(8.0, 8.0), (8.0, 8.0)], [(8.0, 8.0), (8.0, 8.0)], [(8.0, 8.0), (8.0, 8.0)],
         [(8.0, 8.0), (8.0, 8.0)], [(8.0, 8.0), (8.0, 8.0)], [(8.0, 8.0), (8.0, 8.0)]]);
      declare
         Ledger : constant P.Result := P.Run (Input'Access, Self, Schedule, Settings);
         Key : constant Market.Storage.Series := Replay.Key_At (Input, 1);
         Buy : constant B.Definition := (B.Fixed_Shares, Key, 9.0);
         Compare : constant B.Result := B.Compare (Ledger, Input'Access, Schedule, Buy, Settings, (6, 6, 6));
         T : constant B.Evidence := B.Execution (Compare);
         Cash : constant B.Result := B.Compare (Ledger, Input'Access, Schedule, (Mode => B.Cash), Settings, (6, 6, 6));
         Full : constant B.Result := B.Compare
           (Ledger, Input'Access, Schedule, (B.Allocated_Capital, Key, 10_000), Settings, (6, 6, 6));
         Allocated : constant B.Evidence := B.Execution (Full);
         Zero_Target : constant B.Evidence := B.Execution
           (B.Compare (Ledger, Input'Access, Schedule, (B.Fixed_Shares, Key, 0.0), Settings, (6, 6, 6)));
         Bad : P.Configuration := Settings;
         Opens : BT.Execution_Schedule := Schedule;
         Rejected : Boolean := False;
      begin
         declare
            Standalone : constant Stats.Source := Stats.Capture (Ledger, Stats.Reject_Stale, 6);
            Paired : constant Stats.Source := Stats.Capture (Compare, Stats.Allow_Stale, 6);
            V : constant Stats.Observation := Stats.At_Ordinal (Paired, 6);
            E : constant Boot.Result := Boot.Run (Paired,
              (0, 0, 0, Boot.Independent, 4, 6, 1, 123, 252, Stats.Allow_Stale, 0, False, [], [], []),
              (6, 4, 6, 24, 0, 0, 0, 84));
         begin
            pragma Assert (Stats.Source_Evidence (Standalone).Parent = T.Strategy_Trace and then
              Stats.At_Ordinal (Standalone, 1).Strategy.Before = Settings.Starting_Capital);
            pragma Assert (V.Paired and then V.Benchmark.Stale_Marks = 1 and then
              V.Benchmark.After = T.Benchmark_Report.Final.Equity and then Boot.Source_Of (E).Parent = T.Comparison_ID
              and then Boot.Source_Of (E).Benchmark_Stale > 0 and then Calls = 6);
         end;
         pragma Assert (Calls = 6 and T.Benchmark_Report.Buys = 1 and T.Benchmark_Report.Sells = 0
                        and T.Desired.Origin.Sequence = 2 and T.Held = 9.0 and T.Benchmark_Report.Cash_Deferrals = 1
                        and T.Benchmark_Report.Intentions = 1 and T.Benchmark_Report.Final.Cash = M.Parse ("16.3719")
                        and T.Benchmark_Report.Final.Commissions = M.Parse ("1.8181")
                        and T.Benchmark_Report.Final.Slippage = M.Parse ("0.81")
                        and T.Benchmark_Report.Final.Equity = M.Parse ("106.3719"), "exact passive execution");
         pragma Assert (Allocated.Held = 9.70493088 and Allocated.Desired.Target = Allocated.Held
                        and Allocated.Benchmark_Report.Cash_Deferrals = 1, "frozen exact cash budget");
         pragma Assert (Zero_Target.Desired.Present and then Zero_Target.Desired.Target = 0.0 and then
                        Zero_Target.Benchmark_Report.Final.Equity = Settings.Starting_Capital and then
                        Zero_Target.Benchmark_Report.Buys = 0);
         pragma Assert (R.Pair_At (B.Analytics (Compare), 6).Benchmark_Stale and then
                        B.Execution (Cash).Benchmark_Report.Final.Equity = Settings.Starting_Capital and then
                        B.Execution (Cash).Benchmark_Report.Intentions = 0);
         Bad.Starting_Capital := Bad.Starting_Capital + 1;
         begin
            declare
               Dummy : constant B.Result := B.Compare (Ledger, Input'Access, Schedule, Buy, Bad, (6, 6, 6));
            begin
               raise Program_Error with "starting capital mismatch accepted";
            end;
         exception
            when B.Incompatible_Portfolios => Rejected := True;
         end;
         pragma Assert (Rejected);
         begin
            declare
               Dummy : constant B.Result := B.Compare (Ledger, Input'Access, Schedule, Buy, Settings, (6, 5, 6));
            begin
               raise Program_Error with "slot-release ceiling exceeded";
            end;
         exception
            when B.Limit_Exceeded => null;
         end;
         Opens (1).Opens_At := Opens (1).Day & "T14:30:01Z";
         begin
            declare
               Dummy : constant B.Result := B.Compare (Ledger, Input'Access, Opens, Buy, Settings, (6, 6, 6));
            begin
               raise Program_Error with "opening schedule mismatch accepted";
            end;
         exception
            when B.Incompatible_Portfolios => null;
         end;
      end;
      declare
         Completed : constant P.Result := P.Run_With_Account (Input'Access, Account_Self, Schedule, Settings);
         Choice : constant B.Definition := (B.Fixed_Shares, Replay.Key_At (Passive_Input, 2), 10.0);
         Evidence : constant B.Evidence := B.Execution
           (B.Compare (Completed, Passive_Input'Access, Other_Opens, Choice, Settings, (6, 12, 6)));
         Source : constant Stats.Source := Stats.Capture (Completed, Stats.Reject_Stale, 6);
      begin
         pragma Assert (Evidence.Strategy_Replay /= Evidence.Benchmark_Replay and Evidence.Held = 10.0
                        and Evidence.Benchmark_Report.Final.Equity = M.Parse ("97.392"));
         pragma Assert (Stats.Source_Evidence (Source).Parent = Evidence.Strategy_Trace and then
           Stats.At_Ordinal (Source, 6).Strategy.After = Evidence.Strategy_Report.Final.Equity);
      end;
   end Execution;
begin
   Numbers;
   Edge_Cases;
   Execution;
end Test_Benchmarks;
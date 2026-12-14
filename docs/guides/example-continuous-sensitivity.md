# Continuous cost sensitivity example

Run `make demo-validation-continuous-sensitivity` from the repository root.
This invented two-fold example verifies marked balances and dates for three
cost scenarios. The $6 fee leaves less cash at replacement, so the account-aware
strategy requests two shares rather than three. The $95-fee scenario retires
an unresolved order and ends in cash, illustrating non-monotonic performance.
The fixed-share case retains its own cash deferrals. A matched cash benchmark
and an explicitly bounded bootstrap read completed evidence without active
strategy reruns. See the [continuous cost sensitivity guide](https://github.com/zackboll/ada-market-framework/blob/main/docs/continuous-cost-sensitivity.md).

```ada
--  SPDX-License-Identifier: Apache-2.0
--  Exercise the synthetic continuous cost oracle and post-processing. No
--  arguments; zero on success, unhandled assertion/exception on failure.
--  See docs/guides/example-continuous-sensitivity.md.

with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Continuous_Data;
with Market.Backtest.Benchmarks;
with Market.Backtest.Money;
with Market.Backtest.Performance.Relative;
with Market.Backtest.Portfolios;
with Market.Optimization.Analysis;
with Market.Optimization.Sweeps;
with Market.Replay;
with Market.Strategies;
with Market.Validation.Benchmarks;
with Market.Validation.Continuous.Sensitivity.Analysis;
with Market.Validation.Sensitivity;
with Market.Validation.Sensitivity.Runs;
with Market.Validation.Statistics.Bootstrap;
with Market.Validation.Statistics.Continuous;
with Market.Validation.Windows;

procedure Example_Continuous_Sensitivity is
   package B renames Market.Backtest;
   package M renames B.Money;
   package P renames B.Portfolios;
   package F renames B.Performance;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package O renames Market.Optimization;
   package A renames O.Analysis;
   package V renames Market.Validation;
   package W renames V.Windows;
   package Stats renames V.Statistics;
   package Bootstrap renames Stats.Bootstrap;
   use type M.Amount, S.Quantity, F.Ratio, R.Phase, R.Release, P.Balances;
   use type V.Sensitivity.Exact_Change;
   use type V.Sensitivity.Profitability;

   function Shape (N : Positive) return O.Extents is ([N]);
   function Field (N : Positive; Axis : Positive; Index : Natural) return String is
      pragma Unreferenced (N, Axis);
   begin
      return (if Index = 0 then "invented-rule" else Index'Image);
   end Field;
   function Decode (N : Positive; Index : O.Coordinates) return Positive is
      pragma Unreferenced (N);
   begin
      return Index (1);
   end Decode;
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Finance : P.Configuration) return Boolean is
      pragma Unreferenced (Item, Finance);
   begin
      return True;
   end Admit;
   package Sweep is new O.Sweeps (Positive, Positive, Shape, Field, Decode, Encode, Admit);
   package Continuous is new V.Continuous (Sweep);
   package Costs is new Continuous.Sensitivity;
   package Analysis is new Costs.Analysis;
   package Passive is new V.Benchmarks (Continuous);
   package Capture is new Stats.Continuous (Continuous, Passive);
   package Independent is new V.Sensitivity.Runs (Sweep);
   package Scenarios renames Costs.Scenarios;

   Settings : constant P.Configuration := (M.Parse ("100"), 10.0, (0, 0), 0, P.Cash_Constrained_Next_Open, 252);
   Definitions : constant Scenarios.Scenario_Set :=
     Scenarios.Grid ([M.Parse ("6"), 0, M.Parse ("95")], [0], [0], Baseline => 2, Limit => 3);
   Single : constant Scenarios.Scenario_Set := Scenarios.Create_Set ([Scenarios.At_Ordinal (Definitions, 2)], 1, 1);
   Provenance : constant Sweep.Provenance := (To_Unbounded_String ("invented-continuous-cost-rule"),
                                             To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Filters : constant A.Filters := [others => <>];
   Objectives : constant A.Objectives := [(A.Net_Profit, A.Maximize)];
   Bounds : constant Costs.Limits := (3, 4, 6, (2, 4, 10, 56, 48, 6, 72, 24));
   Geometry : constant W.Configuration := (W.Rolling, 1, 12, 4, 4, 4, 0, 2, W.Reject);
   Prices : constant Continuous_Data.Quotes :=
     [[(10.0, 10.0), (20.0, 20.0)], [(10.0, 10.0), (20.0, 20.0)],
      [(10.0, 15.0), (20.0, 20.0)], [(15.0, 16.0), (20.0, 20.0)],
      [(10.0, 10.0), (20.0, 20.0)], [(10.0, 24.0), (20.0, 20.0)],
      [(12.0, 20.0), (20.0, 20.0)], [(0.0, 0.0), (20.0, 20.0)],
      [(0.0, 0.0), (20.0, 20.0)],   [(20.0, 20.0), (20.0, 20.0)],
      [(10.0, 8.0), (25.0, 5.0)],  [(8.0, 9.0), (25.0, 15.0)]];
   Calendar : B.Execution_Schedule (1 .. 12);
   Fault : Boolean := False;
   Private_Failure : exception;

   protected Calls is
      procedure Construct;
      function Count return Natural;
   private
      Total : Natural := 0;
   end Calls;
   protected body Calls is
      procedure Construct is
      begin
         Total := Total + 1;
      end Construct;
      function Count return Natural is (Total);
   end Calls;

   procedure Check (Condition : Boolean; Why : String) is
   begin
      if not Condition then
         raise Program_Error with Why;
      end if;
   end Check;

   procedure Decide (Item : Positive; Batch : R.Batch; Decisions : in out S.Decision_Set;
                     Later_Buy : S.Target_Quantity) is
      Info : constant R.Release := R.Information (Batch);
      procedure Target (Slot : Positive; Shares : S.Target_Quantity) is
      begin
         S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot), Shares);
      end Target;
   begin
      if Item /= 1 or else Info.Stage = R.Warm_Up then
         return;
      end if;
      if Info.Day = Calendar (1).Day then
         Target (1, 1.0);
      elsif Info.Day = Calendar (5).Day or else Info.Day = Calendar (7).Day then
         Target (1, 4.0);
      elsif Info.Day = Calendar (9).Day then
         Target (2, Later_Buy);
      elsif Info.Day = Calendar (10).Day then
         Target (1, 2.0);
      end if;
   end Decide;

   type Fixed is limited new S.Strategy with record
      Item : Positive;
   end record;
   overriding procedure Start (Self : in out Fixed) is null;
   overriding procedure Finish (Self : in out Fixed; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release (Self : in out Fixed; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure On_Release (Self : in out Fixed; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      Decide (Self.Item, Batch, Decisions, 3.0);
   end On_Release;

   type Account_Rule is limited new P.Account_Strategy with record
      Item : Positive;
      Finance : P.Configuration;
   end record;
   overriding procedure Start (Self : in out Account_Rule) is null;
   overriding procedure Finish (Self : in out Account_Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Account_Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure On_Account_Release
     (Self : in out Account_Rule; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
      Info : constant R.Release := R.Information (Batch);
      Balance : constant P.Balances := P.Balances_Of (Account);
      Position : constant P.Position := P.Position_At (Account, 1);
   begin
      Check (P.Information (Account) = Info, "local account clock");
      if Info.Stage = R.Warm_Up then
         Check (Balance.Cash = M.Parse ("100") and Position.Shares = 0.0 and Position.Basis = 0,
                "isolated cash and basis during warm-up");
         return;
      end if;
      if Info.Day = Calendar (9).Day then
         if Fault and then Self.Finance.Commission.Fixed = M.Parse ("6") then
            raise Private_Failure with "private-callback-message";
         end if;
         Check (not Position.Unresolved.Present and not Position.Desired.Present, "retired targets before new callback");
         if Self.Finance.Commission.Fixed = M.Parse ("6") then
            Check (Balance.Cash = M.Parse ("54") and Position.Basis = M.Parse ("46") and Position.Mark.Stale,
                   "stress sees its own carried cash and basis");
         end if;
      end if;
      Decide (Self.Item, Batch, Decisions, (if Balance.Cash >= M.Parse ("60") then 3.0 else 2.0));
   end On_Account_Release;

   function Create_Fixed (Item : Positive; Finance : P.Configuration) return S.Strategy'Class is
   begin
      Check (Finance.Starting_Capital = Settings.Starting_Capital, "factory original funding");
      Calls.Construct;
      return Fixed'(S.Strategy with Item => Item);
   end Create_Fixed;

   function Create_Account (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Check (Finance.Starting_Capital = Settings.Starting_Capital, "factory original funding");
      Calls.Construct;
      return Account_Rule'(P.Account_Strategy with Item => Item, Finance => Finance);
   end Create_Account;

   function Run (Policy : O.Execution_Policy; Costs_Of : Scenarios.Scenario_Set; Limits : Costs.Limits;
                 Later_Close : Boolean := False) return Costs.Experiment is
      Input : R.Snapshot;
      Data : Continuous_Data.Quotes := Prices;
   begin
      if Later_Close then
         Data (12, 2).Close := 11.0;
      end if;
      Continuous_Data.Generate (Input, Calendar, Data);
      return Costs.Run_Account (Input, Calendar, Geometry, 2, Provenance, Settings, Costs_Of, Filters, Objectives,
                                Limits, Create_Account'Access, Policy);
   end Run;

   function Measure (Item : P.Report) return String is (M.Image (Item.Final.Equity));

   procedure Qualify (Experiment : Costs.Experiment) is
      Low : constant Costs.Outcome := Costs.At_Ordinal (Experiment, 2);
      Stress : constant Costs.Outcome := Costs.At_Ordinal (Experiment, 1);
      High : constant Costs.Outcome := Costs.At_Ordinal (Experiment, 3);
      Fold : constant Analysis.Fold_Comparison := Analysis.Compare_Fold (Experiment, 1, 2);
      Aligned : constant F.Relative.Result := Analysis.Align (Experiment, 1, 8);
      Self : constant F.Relative.Result := Analysis.Align (Experiment, 2, 8);
      Relative : constant Stats.Source := Analysis.Capture_Cost_Relative (Experiment, 1, Stats.Allow_Stale, 8);
      Robust : constant Analysis.Description := Analysis.Describe (Experiment);
      Rows : constant Analysis.Scenario_Rows.Outcomes := Analysis.Summaries (Experiment);
      Holding : constant Scenarios.Policy := Scenarios.Costs_Of (Low.Definition);
      package Grid renames Analysis.Robustness;
      Neighbors : constant Grid.Neighbors := Grid.Adjacent (Grid.Line (Rows, Grid.Fixed_Commission, Holding));
      Table : constant Grid.Cells := Grid.Table (Rows, Grid.Fixed_Commission, Grid.Adverse_Slippage, Holding);
      Base_Equity : constant array (1 .. 8) of Natural := [100, 156, 140, 140, 140, 140, 51, 83];
      Stress_Equity : constant array (1 .. 8) of Natural := [100, 150, 134, 134, 134, 128, 48, 70];
      procedure Inspect (Result : Continuous.Result) is
         Original : constant Continuous.Fold_Report := Continuous.Fold_At (Result, 1);
         Next : constant Continuous.Fold_Report := Continuous.Fold_At (Result, 2);
         procedure Ledger (Result : P.Result) is
         begin
            Check (P.Release_Count (Result, R.Warm_Up) = 0 and then P.Release_Count (Result, R.Evaluation) = 8,
                   "no warm-up valuations or duplicated sessions");
            Check (P.Position_At (Result, 1).Basis = M.Parse ("23") and P.Position_At (Result, 2).Shares = 2.0,
                   "weighted carried basis after partial sale and independently sized purchase");
         end Ledger;
      begin
         Check (Original.Selected.Ordinal = 1 and Next.Selected.Ordinal = 1 and
                  Fold.Parameter_ID = Next.Selected.Parameter_ID and Fold.Candidate = 1, "identical frozen parameters");
         Continuous.Visit_Portfolio (Result, Ledger'Access);
      end Inspect;
      procedure Inspect_Passive (Result : Continuous.Result) is
         Full : R.Snapshot;
         Before : constant Natural := Calls.Count;
      begin
         Continuous_Data.Generate (Full, Calendar, Prices);
         --  The passive replay covers evaluation only; its ledger never resets.
         declare
            Input : aliased constant R.Snapshot := R.Slice (Full, 5, 5, 12);
            Remaining : V.Sensitivity.Work_Count := 16;
            Matched : constant B.Benchmarks.Result := Analysis.Benchmark
              (Experiment, 1, Input'Access, Calendar (5 .. 12), (Mode => B.Benchmarks.Cash), (8, 16, 8), Remaining);
            Comparison : constant Passive.Result := Passive.Compare (Result, Input'Access, Calendar (5 .. 12),
              (Mode => B.Benchmarks.Cash), Stress.Settings, (8, 16, 10));
            Paired : constant Stats.Source := Capture.Capture (Comparison, Stats.Allow_Stale, 8);
            Source : constant Stats.Source := Analysis.Capture (Experiment, 1, Stats.Allow_Stale, 8);
            Config : constant Bootstrap.Configuration :=
              (0, 0, 0, Bootstrap.Circular_Block, 16, 8, 2, 271_828, 252, Stats.Allow_Stale, 0, False, [], [], []);
            Distribution : constant Bootstrap.Result := Bootstrap.Run (Source, Config, (8, 16, 8, 128, 0, 0, 0, 1024));
         begin
            Check (Remaining = 0 and B.Benchmarks.Scheduled_Count (Matched) = 8 and
                     Passive.Count (Comparison) = 2 and Stats.Source_Evidence (Paired).Paired and
                     Bootstrap.Historical (Distribution) (Bootstrap.Total_Return).Available, "benchmark and bootstrap");
            Check (Calls.Count = Before, "post-processing must not rerun strategies");
         end;
      end Inspect_Passive;
   begin
      Check (Costs.Baseline (Experiment) = 2 and Costs.Profile (Experiment).Training_Evaluations = 4 and
               Costs.Profile (Experiment).Ranking_Rows = 6, "one chronological baseline training campaign");
      Check (Low.Report.Final.Equity = M.Parse ("83") and Stress.Report.Final.Equity = M.Parse ("70") and
               High.Report.Final.Equity = M.Parse ("100"), "exact final equity and non-monotonic costs");
      Check (Stress.Report.Final = (Cash => M.Parse ("22"), Basis => M.Parse ("69"), Realized => M.Parse ("-9"),
               Unrealized => M.Parse ("-21"), Market_Value => M.Parse ("48"), Equity => M.Parse ("70"),
               Commissions => M.Parse ("18"), Slippage => 0, Buy_Notional => M.Parse ("80"), Sell_Notional => M.Parse ("20")),
             "cash, realized, unrealized, basis, fees and gross notionals");
      Check (High.Report.Cash_Deferrals > 0 and High.Cancellations = 1 and Low.Cancellations = 0 and
               Stress.Cancellations = 0, "scenario-specific deferrals and target retirement");
      Check (Fold.Observed.Entry_State.Account.Equity = M.Parse ("134") and
               Fold.Reference.Entry_State.Account.Equity = M.Parse ("140") and Fold.Observed.Stale = 1 and
               Fold.Observed.Executions.Missing_Openings = 1 and Fold.Profit = V.Sensitivity.Exact_Change (M.Parse ("-7")),
             "fold-specific carried entry, stale observation and incremental profit");
      Check (Stress.Change.Financial.Final_Equity = V.Sensitivity.Exact_Change (M.Parse ("-13")) and
               Analysis.Equity_Change (F.Relative.Pair_At (Aligned, 8)) = Stress.Change.Financial.Final_Equity and
               F.Relative.Summary_Of (Aligned).Drawdown.Available and Stats.Source_Evidence (Relative).Paired,
             "strict matched cost-relative financial evidence");
      for I in Base_Equity'Range loop
         declare
            Pair : constant F.Relative.Pair := F.Relative.Pair_At (Aligned, I);
         begin
            Check (Pair.Strategy_Equity = M.Amount (Stress_Equity (I)) * M.Parse ("1") and
                     Pair.Benchmark_Equity = M.Amount (Base_Equity (I)) * M.Parse ("1") and
                     Pair.Day = Calendar (I + 4).Day and
                     Pair.At_Time = Pair.Day & (if (I + 4) mod 4 = 0 then "T18:00:00Z" else "T21:00:00Z") and
                     Pair.Strategy_Stale = (I in 4 .. 5) and Pair.Benchmark_Stale = (I in 4 .. 5),
                   "session-by-session cash, marked holdings, and calendar oracle");
            Check (Analysis.Equity_Change (F.Relative.Pair_At (Self, I)) = 0, "baseline compares with itself");
         end;
      end loop;
      Check (Low.Report.Metrics.Maximum_Drawdown.Peak_At = Calendar (6).Day & "T21:00:00Z" and
               Low.Report.Metrics.Maximum_Drawdown.Trough_At = Calendar (11).Day & "T21:00:00Z" and
               Low.Report.Metrics.Maximum_Drawdown.Magnitude > 0.6 and
               not High.Report.Metrics.Sharpe.Available and Robust.Observed.Break_Even = 1,
             "cross-fold drawdown and optional metrics");
      Check (Neighbors'Length = 2 and then Neighbors (2).Transition and then
               Neighbors (2).After_Profit = V.Sensitivity.Break_Even and then Table'Length = 3,
             "observed grid navigation and profitability transitions");
      Costs.Visit (Experiment, 1, Inspect'Access);
      Costs.Visit (Experiment, 1, Inspect_Passive'Access);
      Put_Line ("Synthetic final equity: baseline " & Measure (Low.Report) & ", stressed " & Measure (Stress.Report) &
                ", highest cost " & Measure (High.Report));
   end Qualify;

   Result : constant Costs.Experiment := Run (O.Sequential, Definitions, Bounds);
begin
   Check (Calls.Count = 10, "four training factories plus six evaluation factories");
   Qualify (Result);
   declare
      Before : constant Natural := Calls.Count;
      Parallel : constant Costs.Experiment := Run (O.Parallel (2, 1_000), Definitions, Bounds);
      Only : constant Costs.Experiment := Run (O.Sequential, Single, Bounds);
      Altered : constant Costs.Experiment := Run (O.Sequential, Definitions, Bounds, Later_Close => True);
   begin
      Check (Costs.Identity (Parallel) = Costs.Identity (Result) and Costs.Schedule_ID (Only) = Costs.Schedule_ID (Result) and
               Costs.At_Ordinal (Only, 1).Trace = Costs.At_Ordinal (Result, 2).Trace and Calls.Count = Before + 26,
             "parallel/order identity and baseline reuse");
      Check (Costs.Schedule_ID (Altered) = Costs.Schedule_ID (Result) and
               Costs.At_Ordinal (Altered, 1).Trace /= Costs.At_Ordinal (Result, 1).Trace,
             "later evaluation data cannot change earlier selection");
   end;
   declare
      Input : R.Snapshot;
   begin
      Continuous_Data.Generate (Input, Calendar, Prices);
      declare
         Fixed_Result : constant Costs.Experiment := Costs.Run_Fixed (Input, Calendar, Geometry, 2,
           Provenance, Settings, Definitions, Filters, Objectives, Bounds, Create_Fixed'Access);
         Stress : constant Costs.Outcome := Costs.At_Ordinal (Fixed_Result, 1);
      begin
         Check (Stress.Report.Final.Equity = M.Parse ("86") and Stress.Report.Cash_Deferrals = 3 and
                  Stress.Report.Unresolved_Targets = 1, "fixed-share cash deferrals differ from account-aware sizing");
      end;

      declare
         --  Without warm-up, a one-fold continuous held-out portfolio has the
         --  same finance as an independently reset test of the frozen winner.
         Holdout : constant Continuous_Data.Quotes (1 .. 8, 1 .. 2) :=
           [for I in 1 .. 8 => [for J in 1 .. 2 => Prices (I, J)]];
         Opens : B.Execution_Schedule (1 .. 8);
         History : R.Snapshot;
         Slipped : constant Scenarios.Scenario_Set := Scenarios.Grid ([0], [0, 50], [0, 100], 1, 4);

         procedure Inspect_Winner (Run : Continuous.Result) is
            Pick : constant Continuous.Fold_Report := Continuous.Fold_At (Run, 1);
         begin
            Check (Pick.Selected.Ordinal = 1, "fixed holdout freezes original winning ordinal");
         end Inspect_Winner;
      begin
         Continuous_Data.Generate (History, Opens, Holdout);
         declare
            Scoped : aliased constant R.Snapshot := R.Slice (History, 5, 5, 8);
            Full : constant Costs.Experiment := Costs.Run_Fixed
              (History, Opens, (W.Fixed_Holdout, 1, 8, 4, 4, 1, 0, 0, W.Reject), 2, Provenance,
               Settings, Slipped, Filters, Objectives, (4, 2, 4, (1, 2, 6, 16, 32, 3, 48, 16)), Create_Fixed'Access);
            Reset : constant Independent.Result := Independent.Run_Fixed
              (Scoped'Access, Opens (5 .. 8), 1, Provenance, Settings, Slipped, (4, 0, 4, 32, 4), Create_Fixed'Access);
            Reset_Rows : constant Independent.Outcomes := Independent.Rows_Of (Reset);
            Actual : constant Costs.Outcome := Costs.At_Ordinal (Full, 4);
         begin
            Costs.Visit (Full, 4, Inspect_Winner'Access);
            for I in Reset_Rows'Range loop
               Check (Costs.At_Ordinal (Full, I).Report.Final = Reset_Rows (I).Report.Final,
                      "fixed holdout and independent sensitivity exact finance");
            end loop;
            Check (Actual.Report.Final.Commissions = M.Parse ("0.202") and Actual.Report.Final.Slippage = M.Parse ("0.4"),
                   "typed proportional commission and price-grid slippage oracle");
         end;
      end;
   end;
   declare
      Before : constant Natural := Calls.Count;
      Smaller : Costs.Limits := Bounds;
   begin
      Smaller.Combined.Financial_Records := Smaller.Combined.Financial_Records - 1;
      declare
         Rejected : constant Costs.Experiment := Run (O.Sequential, Definitions, Smaller);
      begin
         raise Program_Error with "retention limit accepted" & Costs.Count (Rejected)'Image;
      end;
   exception
      when V.Limit_Exceeded => Check (Calls.Count = Before, "preflight rejects before factory invocation");
   end;
   Fault := True;
   begin
      declare
         Failed : constant Costs.Experiment := Run (O.Sequential, Definitions, Bounds);
      begin
         raise Program_Error with "stress failure published" & Costs.Count (Failed)'Image;
      end;
   exception
      when E : Costs.Scenario_Failure =>
         declare
            Message : constant String := Ada.Exceptions.Exception_Message (E);
         begin
            Check (Ada.Strings.Fixed.Index (Message, "scenario=1 continuous fold=2") = 1 and then
                     Ada.Strings.Fixed.Index (Message, "private-callback-message") = 0, "sanitized scenario/fold diagnostic");
         end;
   end;
   Put_Line ("Synthetic fixed-share deferrals, account sizing, passive benchmark and bootstrap qualified");
end Example_Continuous_Sensitivity;
```

```text
Synthetic final equity: baseline 83.00000000, stressed 70.00000000, highest cost 100.00000000
Synthetic fixed-share deferrals, account sizing, passive benchmark and bootstrap qualified
```

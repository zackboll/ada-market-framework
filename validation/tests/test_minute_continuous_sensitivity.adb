--  SPDX-License-Identifier: Apache-2.0
--  VALIDATION-012: continuous intraday cost sensitivity. Synthetic data only.
--  The fixture reproduces the VALIDATION-011 Case A and Case B minute bars.
with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Integer_Text_IO;
with Ada.Strings.Fixed;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Test_Minute_Continuous_Sensitivity is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Perf renames Market.Backtest.Intraday.Performance;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package SC renames Market.Validation.Sensitivity.Scenarios;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount, Perf.Ratio, S.Quantity, P.Disposition, P.Configuration, Market.Bars.Price;
   use type Market.Validation.Sensitivity.Exact_Change;

   function USD (Cents : Integer) return Money.Amount is (Money.Amount (Cents) * (Money.Scale / 100));

   type Event is (Factories, Starts, Finishes, Failed, Built);
   type Counts is array (Event) of Natural;
   protected Monitor is
      procedure Reset;
      procedure Add (Kind : Event);
      function Snapshot return Counts;
   private
      Total : Counts := [others => 0];
   end Monitor;
   protected body Monitor is
      procedure Reset is
      begin
         Total := [others => 0];
      end Reset;
      procedure Add (Kind : Event) is
      begin
         Total (Kind) := Total (Kind) + 1;
      end Add;
      function Snapshot return Counts is (Total);
   end Monitor;

   --  Fixture switches, all default to VALIDATION-011 Case A.
   Account_Mode, Excluded : Boolean := False;
   type Variation is (Baseline, Last_Close, Last_Gap, Later_Price, Later_Gap);
   Change : Variation := Baseline;
   type Fault is (Normal, Construction, Startup, History, Processing, Feedback_Fault, Completion,
                  Later_Construction, Training_Fault);
   Injection : Fault := Normal;
   Fail_At : Natural := 0;
   Random_Mode : Boolean := False;
   Width_Mode : Positive := 1;

   function Date (D : Positive) return String is
     (if D < 10 then "2024-01-0" & D'Image (2 .. 2) else "2024-01-" & D'Image (2 .. 3));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));

   --  Generated scenario data: Prices (Day, Slot, Minute) in cents; 0 = missing.
   type Price_Table is array (1 .. 8, 1 .. 2, 30 .. 37) of Natural;
   Gen_Prices : Price_Table := [others => [others => [others => 0]]];
   Gen_Days : Positive := 6;
   Gen_Length : array (1 .. 8) of Positive := [others => 5];

   function Cents (Value : Natural) return Market.Bars.Price is (Market.Bars.Price (Value) / 100);

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      D : constant Positive := Positive'Value (First (9 .. 10));
      Sent : Natural := 0;
      type Prices is array (30 .. 34) of Market.Bars.Price;
      Opens, Closes : Prices := [others => 10.0];
      Symbol : constant String := To_String (Series.Symbol);
   begin
      if Random_Mode then
         for I in 30 .. 29 + Gen_Length (D) loop
            declare
               Slot : constant Positive := (if Symbol = "A" then 1 else 2);
               Value : constant Natural := Gen_Prices (D, Slot, I);
            begin
               if Value > 0 and Stamp (D, I) >= First and Stamp (D, I) <= Last then
                  Visit (Series, Market.Bars.Create (Symbol, Stamp (D, I), Cents (Value), Cents (Value),
                         Cents (Value), Cents (Value), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
                  Sent := Sent + 1;
                  exit when Sent = Limit;
               end if;
            end;
         end loop;
         return;
      end if;
      if not Account_Mode then
         if D = 3 then
            Opens := [others => 11.0];
            Closes := [11.0, 11.0, 11.0, 11.0, 12.10];
         else
            Closes (34) := 11.0;
         end if;
      elsif Symbol = "B" then
         Opens := [others => (if D = 3 then 5.0 else 100.0)];
         Closes := Opens;
      elsif D = 2 then
         Closes := [10.0, 10.0, 20.0, 18.0, 18.0];
      elsif D = 3 then
         Opens := [1.0, 12.0, 12.0, 12.0, 9.0];
         Closes := [1.0, 12.0, 12.0, 8.0, 9.0];
      end if;
      if Symbol = "A" and D = 3 then
         if Change = Last_Close then
            Closes (34) := (if Account_Mode then 7.0 else 9.0);
         elsif Change = Later_Price then
            Closes (32) := 14.0;
         end if;
      end if;
      for I in Opens'Range loop
         if not (Symbol = "A" and D = 3 and
                 ((Change = Last_Gap and I = 34) or (Change = Later_Gap and I = 32))) and
           not (Account_Mode and Symbol = "A" and D = 3 and I = 30) and Stamp (D, I) >= First and Stamp (D, I) <= Last
         then
            Visit (Series, Market.Bars.Create (Symbol, Stamp (D, I), Opens (I),
                   Market.Bars.Price'Max (Opens (I), Closes (I)), Market.Bars.Price'Min (Opens (I), Closes (I)),
                   Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;

   Gen_Lag : Natural := 0;
   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
      Days : constant Positive := (if Random_Mode then Gen_Days else 3);
      Keys : constant Market.Replay.Series_List :=
        (if Account_Mode or (Random_Mode and Width_Mode = 2) then [Key ("B"), Key ("A")] else [Key ("A")]);
      Final : constant Positive := (if Random_Mode then 29 + Gen_Length (Days) else 34);
   begin
      for D in 1 .. Days loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30),
                                   Stamp (D, (if Random_Mode then 30 + Gen_Length (D) else 35))));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (Days, Final), (if Random_Mode then Gen_Lag else 0),
                          Stamp (Days, (if Random_Mode then 55 else 35)), Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (Days), Spans), Keys, Read'Access);
      end return;
   end Fixture;

   --  Generated scenario targets: Targets (Day, Minute) shares or -1 for none;
   --  Gen_Aware switches to an account-aware rule that halves requests below cash.
   type Target_Table is array (1 .. 8, 30 .. 37) of Integer;
   Gen_Targets : Target_Table := [others => [others => -1]];
   Gen_Threshold : Natural := 0;

   function Shape (Size : Natural) return O.Extents is ([Size]);
   function Field (Size : Natural; Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "rule" else Index'Image);
   function Build (Size : Natural; Indices : O.Coordinates) return Positive is
   begin
      Monitor.Add (Built);
      return Indices (1);
   end Build;
   function Encode (Item : Positive) return String is (Item'Image);
   function Admit (Item : Positive; Settings : P.Configuration) return Boolean is (not Excluded);
   package Sweep is new O.Intraday_Sweeps (Positive, Natural, Shape, Field, Build, Encode, Admit);
   package Validation is new Market.Validation.Intraday.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Cost is new Live.Sensitivity;
   package Study is new Cost.Analysis;

   --  Callback observation log, to prove each scenario sees its own account.
   type Seen is record
      Scenario_Cash : Money.Amount := 0;
      Sized : S.Quantity := 0.0;
   end record;
   Last_Seen : Seen;
   Factory_Finance : P.Configuration;

   procedure Lifecycle_Start is
   begin
      Monitor.Add (Starts);
      if Injection = Startup and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret start";
      end if;
   end Lifecycle_Start;
   procedure Lifecycle_Finish (Outcome : S.Run_Outcome) is
      use type S.Run_Outcome;
   begin
      Monitor.Add (Finishes);
      if Outcome = S.Failed then
         Monitor.Add (Failed);
      elsif Injection = Completion and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret finish";
      end if;
   end Lifecycle_Finish;
   procedure Maybe_Fail (Clock : M.Release) is
   begin
      if Monitor.Snapshot (Factories) = Fail_At and then
        ((Injection = Processing and Clock.Stage = Market.Replay.Evaluation) or
         (Injection = History and Clock.Stage = Market.Replay.Warm_Up))
      then
         raise Program_Error with "secret release";
      end if;
   end Maybe_Fail;

   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Rule);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Lifecycle_Start;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Lifecycle_Finish (Outcome);
   end Finish;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant Natural := Natural'Value (Clock.Label (15 .. 16));
   begin
      Maybe_Fail (Clock);
      if not Self.Active or Clock.Stage /= Market.Replay.Evaluation or not M.Available (Batch, 1) then
         return;
      end if;
      if Random_Mode then
         declare
            T : constant Integer := Gen_Targets (Positive'Value (Clock.Day (9 .. 10)), Minute);
         begin
            if T >= 0 then
               S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), S.Quantity (T));
            end if;
         end;
      elsif Minute in 30 | 34 then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = 30 then 10.0 else 0.0));
      end if;
   end On_Release;

   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      Factory_Finance := Finance;
      if Injection = Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret factory";
      elsif Injection = Later_Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret later";
      elsif Injection = Training_Fault and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret training";
      end if;
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;

   --  VALIDATION-011 Case B planner; Sizing selects the Case C variant.
   Sizing : Boolean := False;
   type Planner is new P.Account_Strategy with record
      Active : Boolean := True;
   end record;
   overriding procedure Start (Self : in out Planner);
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Planner) is
   begin
      Lifecycle_Start;
   end Start;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome) is
   begin
      Lifecycle_Finish (Outcome);
   end Finish;
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set)
   is
      T : constant M.Release := M.Information (Batch);
      procedure Request (Slot : Positive; Shares : S.Target_Quantity) is
      begin
         S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      Maybe_Fail (T);
      if Injection = Feedback_Fault and Monitor.Snapshot (Factories) = Fail_At and T.Stage = Market.Replay.Evaluation then
         raise Program_Error with "secret feedback";
      end if;
      if Random_Mode then
         if Self.Active and T.Stage = Market.Replay.Evaluation and M.Available (Batch, 1) then
            declare
               Want : constant Integer := Gen_Targets (Positive'Value (T.Day (9 .. 10)),
                                                       Natural'Value (T.Label (15 .. 16)));
               Cash : constant Money.Amount := P.Balances_Of (Account).Cash;
            begin
               if Want >= 0 then
                  --  Cost-dependent sizing: halve purchases when cash is low.
                  Request (1, S.Quantity (if Cash < USD (Gen_Threshold) and Want > 0 then Want / 2 else Want));
               end if;
            end;
         end if;
         return;
      end if;
      if T.Stage = Market.Replay.Warm_Up then
         pragma Assert (P.Balances_Of (Account).Cash = USD (10000) and P.Position_At (Account, 1).Shares = 0.0,
                        "synthetic warm-up");
      elsif T.Day = Date (2) then
         if T.Label = Stamp (2, 30) then
            Request (1, 4.0);
         elsif T.Label = Stamp (2, 32) then
            Request (2, 1.0);
         elsif T.Label = Stamp (2, 34) then
            Request (1, 0.0);
         end if;
      elsif T.Label = Stamp (3, 30) then
         pragma Assert (P.Mark_At (Account, 1).Stale and not P.Cash_Deferred (Account, 2) and
                        not P.Position_At (Account, 2).Desired.Present, "clear refused origin");
      elsif T.Label = Stamp (3, 31) then
         Last_Seen.Scenario_Cash := P.Balances_Of (Account).Cash;
         pragma Assert (P.Settings_Of (Account) = Factory_Finance, "own scenario settings");
         if Sizing then
            Last_Seen.Sized := (if Last_Seen.Scenario_Cash >= USD (6000) then 3.0 else 2.0);
         else
            Last_Seen.Sized := 2.0;
         end if;
         Request (1, Last_Seen.Sized);
      end if;
   end On_Account_Release;

   function Account_Factory (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Monitor.Add (Factories);
      Factory_Finance := Finance;
      if Injection = Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret factory";
      end if;
      return Self : Planner do
         Self.Active := Item = 1;
      end return;
   end Account_Factory;

   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Sizing_Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("cash-sized-ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : constant Objectives (1 .. 1) := [(Final_Equity, Maximize)];
   Rules : constant Filters := [others => <>];
   Split : Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);

   function Policy (Fixed, Rate, Slip : Natural; Name : String := ""; Label : String := "") return SC.Scenario is
     (SC.Create (((USD (Fixed), Rate), Slip), Name, Label));

   Case_A_Costs : constant SC.Scenario_Set := SC.Create_Set
     ([Policy (100, 0, 0, Label => "fixed $1"), Policy (0, 0, 0, Label => "zero"), Policy (0, 0, 100, Label => "slip")],
      Baseline => 2, Limit => 3);

   function Run_A (Costs : SC.Scenario_Set := Case_A_Costs; Execution : O.Execution_Policy := O.Sequential;
                   Bounds : Cost.Limits := (others => <>); By : Objectives := Goals) return Cost.Experiment is
      Input : constant M.Snapshot := Fixture;
   begin
      return Cost.Run_Fixed (Input, Split, 2, Source, Config, 250, Rules, By, Costs, Create'Access, Bounds, Execution);
   end Run_A;

   V11_Rolling : constant String := "8d8ed29635093b4a0d31a22b57d2b8bb1dc5c7b265e7b431bfe0f9552239f38f";
   V11_Rolling_Trace : constant String := "99c980021bee604cca86c8c2a0be14331f52f13703b83881ba41024011b8a1e8";

   procedure Case_A is
      E : constant Cost.Experiment := Run_A;
      Base : constant Cost.Outcome := Cost.At_Ordinal (E, 2);
      Fee : constant Cost.Outcome := Cost.At_Ordinal (E, 1);
      Slip : constant Cost.Outcome := Cost.At_Ordinal (E, 3);
      procedure Expensive (X : Cost.Outcome; Name : String) is
      begin
         pragma Assert (X.Observed.Final_Equity = USD (10000) and X.Observed.Buys = 0 and X.Observed.Sells = 0 and
                        X.Observed.Commissions = 0 and X.Observed.Slippage = 0 and X.Observed.Cash_Deferrals = 6 and
                        X.Observed.Cancellations = 0 and X.Observed.Unresolved = 0, "expensive " & Name);
         pragma Assert (X.Change.Final_Equity = -Market.Validation.Sensitivity.Exact_Change (USD (2100)) and
                        X.Change.Cash_Deferrals = 6 and X.Change.Buys = -1 and X.Change.Cancellations = -1 and
                        X.Change.Unresolved = -1, "difference direction " & Name);
      end Expensive;
      procedure First_Attempt (Run : Live.Result) is
         procedure Ledger (L : P.Result) is
            First : constant P.Opening_Event := P.Event_At (L, 1);
         begin
            pragma Assert (First.Outcome = P.Insufficient_Cash and First.Sequence = 3 and
                           First.Execution_Price = 10.10 and First.Notional = USD (10100) and
                           First.Slippage = USD (100) and First.Cash_After = USD (10000), "adverse proposal");
         end Ledger;
      begin
         Live.Visit_Portfolio (Run, Ledger'Access);
         pragma Assert (Live.Fold_At (Run, 1).Winner.Ordinal = 1 and Live.Fold_At (Run, 2).Winner.Ordinal = 1,
                        "same winner");
      end First_Attempt;
   begin
      pragma Assert (Monitor.Snapshot (Factories) = 10 and Cost.Factory_Calls (E) = 10 and
                     Monitor.Snapshot (Starts) = 10 and Monitor.Snapshot (Finishes) = 10, "factory accounting");
      pragma Assert (Cost.Count (E) = 3 and Cost.Baseline (E) = 2 and Base.Is_Baseline and not Fee.Is_Baseline,
                     "baseline ordinal");
      pragma Assert (Base.Validation_ID = V11_Rolling and Base.Trace = V11_Rolling_Trace, "baseline identity");
      pragma Assert (Base.Observed.Final_Equity = USD (12100) and Base.Observed.Net_Profit = USD (2100) and
                     Base.Observed.Buys = 1 and Base.Observed.Sells = 0 and Base.Observed.Cash_Deferrals = 0 and
                     Base.Observed.Cancellations = 1 and Base.Observed.Unresolved = 1 and
                     abs (Base.Observed.Performance.Releases.Total_Return - 0.21) < 1.0E-12, "baseline wealth");
      pragma Assert (Base.Change.Final_Equity = 0 and Base.Change.Total_Return.Available and
                     Base.Change.Total_Return.Value = 0.0, "baseline self comparison");
      Expensive (Fee, "fixed");
      Expensive (Slip, "slippage");
      --  CAGR spans the trading dates of both views; one-date holdouts leave
      --  annualized Sharpe absent, so any difference must stay unavailable.
      pragma Assert ((Fee.Observed.Performance.Annualized_Sharpe.Available =
                        Fee.Change.Annualized_Sharpe.Available) and
                     (Base.Observed.Performance.Releases.Sharpe.Available or else
                      not Fee.Change.Release_Sharpe.Available), "unavailable metric");
      for I in 1 .. 3 loop
         declare
            procedure Lifecycle_Digest (Run : Live.Result) is
            begin
               for F in 1 .. Live.Count (Run) loop
                  pragma Assert (Live.Fold_At (Run, F).Entry_Stats.Releases = (F - 1) * 5 and
                                 Live.Fold_At (Run, F).Lifecycle_ID /= (1 .. 64 => ' '), "lifecycle digest");
               end loop;
            end Lifecycle_Digest;
         begin
            Cost.Visit (E, I, Lifecycle_Digest'Access);
         end;
      end loop;
      pragma Assert (Fee.Settings.Commission.Fixed = USD (100) and Slip.Settings.Slippage = 100 and
                     Base.Settings.Commission.Fixed = 0, "effective settings");
      Cost.Visit (E, 3, First_Attempt'Access);
      declare
         F : constant Cost.Fold_Comparison := Cost.Compare_Fold (E, 1, 1);
      begin
         pragma Assert (F.Candidate = 1 and F.Observed.Changes.Cash_Deferrals = 3 and F.Reference.Cancelled = 1 and
                        F.Profit = -Market.Validation.Sensitivity.Exact_Change (USD (1000)) and F.Cancelled = -1 and
                        F.Reference.Unresolved = 1 and F.Observed.Unresolved = 0 and F.Return_Change.Available,
                        "fold comparison");
      end;
      Put_Line ("case-a " & Cost.Schedule_ID (E) & " " & Cost.Identity (E));
      for I in 1 .. 3 loop
         declare
            X : constant Cost.Outcome := Cost.At_Ordinal (E, I);
            procedure Selections (Run : Live.Result) is
            begin
               for F in 1 .. Live.Count (Run) loop
                  declare
                     Row : constant Live.Fold := Live.Fold_At (Run, F);
                  begin
                     Put_Line ("case-a-fold" & F'Image & " " & Row.Training_ID & " " & Row.Selection_ID & " " &
                               Row.Winner.Parameter_ID & " " & Row.Winner.Configuration_ID);
                  end;
               end loop;
            end Selections;
         begin
            Put_Line ("case-a-scenario" & I'Image & " " & X.ID & " " & X.Trace & " " & X.Validation_ID);
            if I = 2 then
               Cost.Visit (E, 2, Selections'Access);
            end if;
         end;
      end loop;
   end Case_A;

   V11_Account : constant String := "28a4e58c5010e12f6ac30cd10087a6c1ee5c73e101d6bb98b17c528c2a6f5a67";

   function Run_B (Costs : SC.Scenario_Set; Version : Sweep.Provenance := Source) return Cost.Experiment is
      Input : constant M.Snapshot := Fixture;
   begin
      return Cost.Run_Account (Input, Split, 1, Version, Config, 250, Rules, Goals, Costs, Account_Factory'Access);
   end Run_B;

   procedure Case_B is
      E : constant Cost.Experiment := Run_B (SC.Create_Set ([Policy (100, 0, 100), Policy (0, 0, 0)], 1, 2));
      Base : constant Cost.Evidence := Cost.At_Ordinal (E, 1).Observed;
      Zero : constant Cost.Outcome := Cost.At_Ordinal (E, 2);
      procedure Ledger_Check (Run : Live.Result) is
         Curve : constant array (1 .. 10) of Integer :=
           [10000, 9860, 13860, 13060, 13060, 13060, 10660, 10536, 9736, 9936];
         procedure Ledger (L : P.Result) is
         begin
            for I in Curve'Range loop
               pragma Assert (P.Valuation_At (L, I).Account.Equity = USD (Curve (I)), "valuation" & I'Image);
            end loop;
         end Ledger;
      begin
         Live.Visit_Portfolio (Run, Ledger'Access);
         pragma Assert (Live.Fold_At (Run, 1).Closing.Equity = USD (13060) and Live.Fold_At (Run, 1).Cancelled = 2,
                        "first exit");
      end Ledger_Check;
      procedure Zero_Check (Run : Live.Result) is
         --  Independent zero-cost arithmetic: buy 4 A at $10 (cash 60), refuse
         --  B at $100, retire both targets, carry the $18 mark, then sell 2 A at
         --  $12 (cash 84, released basis 20, realized 4) and mark 2 at $9.
         Curve : constant array (1 .. 10) of Integer :=
           [10000, 10000, 14000, 13200, 13200, 13200, 10800, 10800, 10000, 10200];
         procedure Ledger (L : P.Result) is
         begin
            for I in Curve'Range loop
               pragma Assert (P.Valuation_At (L, I).Account.Equity = USD (Curve (I)), "zero valuation" & I'Image);
            end loop;
         end Ledger;
      begin
         Live.Visit_Portfolio (Run, Ledger'Access);
      end Zero_Check;
   begin
      pragma Assert (Cost.At_Ordinal (E, 1).Validation_ID = V11_Account, "account baseline identity");
      pragma Assert (Base.Final_Equity = USD (9936) and Base.Net_Profit = USD (-64) and Base.Cash = USD (8136) and
                     Base.Basis = USD (2070) and Base.Realized = USD (206) and Base.Unrealized = USD (-270) and
                     Base.Commissions = USD (200) and Base.Slippage = USD (64) and Base.Cancellations = 2 and
                     Base.Missing_Openings = 1, "case b baseline");
      pragma Assert (abs (Base.Performance.Releases.Maximum_Drawdown.Magnitude - 41.24 / 138.60) < 1.0E-12 and
                     abs (Base.Performance.Sessions.Maximum_Drawdown.Magnitude - 31.24 / 130.60) < 1.0E-12,
                     "case b drawdowns");
      pragma Assert (Zero.Observed.Cash = USD (8400) and Zero.Observed.Basis = USD (2000) and
                     Zero.Observed.Realized = USD (400) and Zero.Observed.Unrealized = USD (-200) and
                     Zero.Observed.Final_Equity = USD (10200) and Zero.Observed.Missing_Openings = 1 and
                     Zero.Change.Final_Equity = Market.Validation.Sensitivity.Exact_Change (USD (264)), "case b zero");
      --  Release drawdowns 40/140 (zero) versus 41.24/138.60 (baseline);
      --  session drawdowns 30/132 versus 31.24/130.60 (computed in exact fractions).
      pragma Assert (abs (Zero.Change.Release_Drawdown.Value - (40.0 / 140.0 - 41.24 / 138.60)) < 1.0E-12 and
                     abs (Zero.Change.Session_Drawdown.Value - (30.0 / 132.0 - 31.24 / 130.60)) < 1.0E-12,
                     "release drawdown change");
      Cost.Visit (E, 1, Ledger_Check'Access);
      Cost.Visit (E, 2, Zero_Check'Access);
      Put_Line ("case-b " & Cost.Identity (E));
   end Case_B;

   procedure Case_C is
      use type Study.Ordinals;
      E : Cost.Experiment renames Run_B
        (SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 100), Policy (600, 0, 0), Policy (9500, 0, 0)], 2, 4),
         Sizing_Source);
      type Row is record
         Exit_Equity, Cash, Basis, Realized, Unrealized, Equity, Fees : Integer;
         Deferrals, Cancelled, Unresolved : Natural;
      end record;
      Expect : constant array (1 .. 4) of Row :=
        [(13200, 7200, 3000, 200, -300, 9900, 0, 1, 2, 0),
         (13060, 8136, 2070, 206, -270, 9936, 200, 1, 2, 0),
         (12600, 7200, 2300, -500, -500, 9000, 1200, 1, 2, 0),
         (10000, 10000, 0, 0, 0, 10000, 0, 6, 1, 1)];
      Sized : constant array (1 .. 4) of S.Quantity := [3.0, 2.0, 2.0, 3.0];
   begin
      for I in Expect'Range loop
         declare
            X : constant Cost.Evidence := Cost.At_Ordinal (E, I).Observed;
            R : Row renames Expect (I);
            F : constant Cost.Fold_Comparison := Cost.Compare_Fold (E, I, 1);
         begin
            pragma Assert (F.Observed.Closing.Equity = USD (R.Exit_Equity) and X.Cash = USD (R.Cash) and
                           X.Basis = USD (R.Basis) and X.Realized = USD (R.Realized) and
                           X.Unrealized = USD (R.Unrealized) and X.Final_Equity = USD (R.Equity) and
                           X.Commissions = USD (R.Fees) and X.Cash_Deferrals = R.Deferrals and
                           X.Cancellations = R.Cancelled and X.Unresolved = R.Unresolved and
                           X.Missing_Openings = 1, "case c scenario" & I'Image);
            declare
               procedure Decision (Run : Live.Result) is
                  procedure Ledger (L : P.Result) is
                  begin
                     pragma Assert (P.Decision_At (L, 7, 1).Present and then
                                    P.Decision_At (L, 7, 1).Target = Sized (I), "cost-dependent sizing" & I'Image);
                  end Ledger;
               begin
                  Live.Visit_Portfolio (Run, Ledger'Access);
               end Decision;
            begin
               Cost.Visit (E, I, Decision'Access);
            end;
         end;
      end loop;
      --  Nonmonotonic: the $1 + 100 bps baseline ends above zero costs.
      pragma Assert (Cost.At_Ordinal (E, 1).Change.Final_Equity = -Market.Validation.Sensitivity.Exact_Change (USD (36)),
                     "higher costs improved equity");
      declare
         D : constant Study.Description := Study.Describe (E);
         Line : constant Study.Ordinals := Study.Line (E, Study.Fixed_Commission, ((0, 0), 0));
         Steps : constant Study.Neighbors := Study.Adjacent (E, Line);
         Grid : constant Study.Cells := Study.Table (E, Study.Fixed_Commission, Study.Adverse_Slippage, ((0, 0), 0));
         Pairs : constant Study.Relative.Result := Study.Align (E, 3, (100, 10, 200));
         Sum : constant Study.Relative.Comparison := Study.Relative.Summary_Of (Pairs);
      begin
         pragma Assert (D.Best = 4 and D.Worst = 3 and D.Above_Baseline = 1 and D.Below_Baseline = 2 and
                        D.Break_Even = 1 and D.Unprofitable = 3 and D.Transitions = 1, "description");
         pragma Assert (Line = [1, 3, 4] and Steps'Length = 2 and Steps (2).Transition and
                        Steps (2).Equity_Change = Market.Validation.Sensitivity.Exact_Change (USD (1000)), "line");
         pragma Assert (Grid'Length = 4, "table");
         pragma Assert (Sum.Releases.Count = 10 and Sum.Sessions.Count = 2 and
                        Study.Equity_Change (Study.Relative.Release_At (Pairs, 10)) =
                          -Market.Validation.Sensitivity.Exact_Change (USD (936)), "alignment");
      end;
      Put_Line ("case-c " & Cost.Identity (E));
   end Case_C;

   procedure Ranking_Reversal is
      By : constant Objectives := [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)];
      Expensive : constant SC.Scenario_Set := SC.Create_Set ([Policy (100, 0, 0)], 1, 1);
      Zero_First : constant SC.Scenario_Set := SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 0)], 1, 2);
      Independent : constant Cost.Experiment := Run_A (Expensive, By => By);
      Frozen : constant Cost.Experiment := Run_A (Zero_First, By => By);
      procedure Winner_Is (Run : Live.Result; Ordinal : Positive) is
      begin
         for F in 1 .. Live.Count (Run) loop
            pragma Assert (Live.Fold_At (Run, F).Winner.Ordinal = Ordinal, "ranking reversal");
         end loop;
      end Winner_Is;
      procedure Inactive (Run : Live.Result) is
      begin
         Winner_Is (Run, 2);
      end Inactive;
      procedure Active (Run : Live.Result) is
      begin
         Winner_Is (Run, 1);
      end Active;
   begin
      Cost.Visit (Independent, 1, Inactive'Access);
      Cost.Visit (Frozen, 1, Active'Access);
      Cost.Visit (Frozen, 2, Active'Access);
      pragma Assert (Cost.Compare_Fold (Frozen, 2, 2).Candidate = 1 and
                     Cost.At_Ordinal (Frozen, 2).Observed.Cash_Deferrals = 6, "frozen active candidate");
   end Ranking_Reversal;

   procedure Identities is
      use type Cost.Outcome, Cost.Evidence, Study.Ordinals;
      A1 : constant Cost.Experiment := Run_A;
      Labels : constant Cost.Experiment := Run_A (SC.Create_Set
        ([Policy (100, 0, 0, Label => "other"), Policy (0, 0, 0), Policy (0, 0, 100, Label => "x")], 2, 3));
      Reordered : constant Cost.Experiment := Run_A (SC.Create_Set
        ([Policy (0, 0, 100), Policy (100, 0, 0), Policy (0, 0, 0)], 3, 3));
      Moved : constant Cost.Experiment := Run_A (SC.Create_Set
        ([Policy (100, 0, 0), Policy (0, 0, 0), Policy (0, 0, 100)], 1, 3));
      Costlier : constant Cost.Experiment := Run_A (SC.Create_Set
        ([Policy (101, 0, 0), Policy (0, 0, 0), Policy (0, 0, 100)], 2, 3));
      Alone : constant Cost.Experiment := Run_A (SC.Create_Set ([Policy (0, 0, 0)], 1, 1));
   begin
      pragma Assert (Cost.Identity (A1) = Cost.Identity (Run_A), "repeat determinism");
      for W in 1 .. 5 loop
         declare
            Policy_W : constant O.Execution_Policy := (case W is
               when 1 | 2 | 4 => O.Parallel (W), when 3 => O.Parallel (32), when others => O.Parallel (4, 10));
            Other : constant Cost.Experiment := Run_A (Execution => Policy_W);
         begin
            pragma Assert (Cost.Identity (Other) = Cost.Identity (A1) and
                           Cost.Schedule_ID (Other) = Cost.Schedule_ID (A1), "worker equivalence");
         end;
      end loop;
      pragma Assert (Cost.Identity (Labels) = Cost.Identity (A1) and
                     SC.Label_Of (Cost.At_Ordinal (Labels, 1).Definition) = "other", "labels excluded");
      pragma Assert (Cost.Identity (Reordered) /= Cost.Identity (A1) and
                     Cost.At_Ordinal (Reordered, 1).ID = Cost.At_Ordinal (A1, 3).ID and
                     Cost.At_Ordinal (Reordered, 2).ID = Cost.At_Ordinal (A1, 1).ID and
                     Cost.At_Ordinal (Reordered, 1).Observed = Cost.At_Ordinal (A1, 3).Observed, "reordering");
      pragma Assert (Cost.Identity (Moved) /= Cost.Identity (A1) and
                     Cost.Schedule_ID (Moved) /= Cost.Schedule_ID (A1), "baseline designation");
      pragma Assert (Cost.Identity (Costlier) /= Cost.Identity (A1) and
                     Cost.At_Ordinal (Costlier, 1).ID /= Cost.At_Ordinal (A1, 1).ID and
                     Cost.At_Ordinal (Costlier, 3).ID = Cost.At_Ordinal (A1, 3).ID and
                     Cost.Schedule_ID (Costlier) = Cost.Schedule_ID (A1), "cost scope");
      pragma Assert (Cost.At_Ordinal (Alone, 1).Validation_ID = V11_Rolling and
                     Cost.Factory_Calls (Alone) = 6, "baseline-only");
   end Identities;

   --  Factory order: fold 1 training 1-2, baseline fold 1 live 3, fold 2
   --  training 4-5, baseline fold 2 live 6, scenario one live 7-8, scenario
   --  three live 9-10 (scenario two is the baseline).
   procedure Failures is
      type Probe is record
         Kind : Fault;
         At_Call : Natural;
         Expected : Unbounded_String;
      end record;
      function T (Text : String) return Unbounded_String renames To_Unbounded_String;
      Probes : constant array (Positive range <>) of Probe :=
        [(Training_Fault, 2, T ("scenario=2 phase=baseline training fold 1")),
         (Construction, 3, T ("scenario=2 phase=baseline fold 1 CONSTRUCTION")),
         (Startup, 3, T ("scenario=2 phase=baseline fold 1 STARTING")),
         (Processing, 3, T ("scenario=2 phase=baseline fold 1 EVALUATION")),
         (Completion, 3, T ("scenario=2 phase=baseline fold 1 FINISHING")),
         (Construction, 8, T ("scenario=1 phase=stress fold 2 CONSTRUCTION")),
         (Processing, 7, T ("scenario=1 phase=stress fold 1 EVALUATION")),
         (Later_Construction, 10, T ("scenario=3 phase=stress fold 2 CONSTRUCTION")),
         (Completion, 10, T ("scenario=3 phase=stress fold 2 FINISHING"))];
   begin
      for X of Probes loop
         Injection := X.Kind;
         Fail_At := X.At_Call;
         Monitor.Reset;
         begin
            declare
               E : constant Cost.Experiment := Run_A;
            begin
               raise Program_Error with "unexpected success " & X.Kind'Image;
            end;
         exception
            when Error : Cost.Scenario_Failure =>
               declare
                  Text : constant String := Ada.Exceptions.Exception_Message (Error);
               begin
                  pragma Assert (Ada.Strings.Fixed.Index (Text, "secret") = 0, "redacted failure");
                  pragma Assert (Text = To_String (X.Expected), "failure diagnostic: " & Text);
                  pragma Assert (Monitor.Snapshot (Finishes) = Monitor.Snapshot (Starts), "finish exactly once");
               end;
         end;
         Injection := Normal;
         Fail_At := 0;
         declare
            E : constant Cost.Experiment := Run_A;
         begin
            pragma Assert (Cost.Count (E) = 3, "reuse after failure");
         end;
      end loop;
      --  Warm-up and account feedback failures in account-aware stress runs.
      Account_Mode := True;
      Split.Warm_Up := 1;
      for Kind in History .. Feedback_Fault loop
         if Kind /= Processing then
            Injection := Kind;
            Fail_At := 6;
            Monitor.Reset;
            begin
               declare
                  E : constant Cost.Experiment := Run_B (SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 100)], 2, 2));
               begin
                  raise Program_Error with "unexpected account success";
               end;
            exception
               when Error : Cost.Scenario_Failure =>
                  pragma Assert (Ada.Exceptions.Exception_Message (Error) =
                                   "scenario=1 phase=stress fold 2 " & (if Kind = History then "WARMING" else "FEEDBACK"),
                                 "account failure: " & Ada.Exceptions.Exception_Message (Error));
            end;
         end if;
      end loop;
      Injection := Normal;
      Fail_At := 0;
      Split.Warm_Up := 0;
      Account_Mode := False;
      --  Baseline selection failure propagates unchanged; no experiment escapes.
      Excluded := True;
      Monitor.Reset;
      begin
         declare
            E : constant Cost.Experiment := Run_A;
         begin
            raise Program_Error;
         end;
      exception
         when Error : Live.Selection_Failure =>
            pragma Assert (Ada.Exceptions.Exception_Message (Error) = "all-excluded fold 1 training 1 .. 5 raw 2 excluded 2"
                           and Monitor.Snapshot (Factories) = 0, "selection failure");
      end;
      Excluded := False;
      --  Invalid ranking: rejected before any factory.
      Monitor.Reset;
      begin
         declare
            E : constant Cost.Experiment := Run_A (By => [Goals (1), Goals (1)]);
         begin
            raise Program_Error;
         end;
      exception
         when O.Intraday_Analysis.Invalid_Configuration =>
            pragma Assert (Monitor.Snapshot (Factories) = 0, "ranking before factory");
      end;
   end Failures;

   procedure Admission is
      E : constant Cost.Experiment := Run_A;
      Used : constant Cost.Statistics := Cost.Profile (E);
      Exact : Cost.Limits := (Scenario_Count => 3, Folds => Used.Folds, Candidates => Used.Candidates,
                              Lifecycles => Used.Lifecycles, Simulations => Used.Simulations,
                              Training => Used.Training, Warm_Up => Used.Warm_Up, Live => Used.Live,
                              Valuations => Used.Valuations, Records => Used.Records,
                              Retained_Rows => Used.Retained_Rows, Per_Fold => Used.Per_Fold);
      procedure Reject (Bounds : Cost.Limits) is
      begin
         Monitor.Reset;
         declare
            R : constant Cost.Experiment := Run_A (Bounds => Bounds);
         begin
            raise Program_Error with "missing rejection";
         end;
      exception
         when Market.Validation.Limit_Exceeded | SC.Invalid_Scenario =>
            pragma Assert (Monitor.Snapshot (Factories) = 0 and Monitor.Snapshot (Built) = 0, "before factory");
      end Reject;
   begin
      --  F=2, N=2, S=3, W=1; T=5+5 with 1 slot, H=0, L=5+5.
      pragma Assert (Used.Candidates = 4 and Used.Lifecycles = 6 and Used.Simulations = 10 and
                     Used.Training = 20 and Used.Warm_Up = 0 and Used.Live = 30 and Used.Valuations = 30 and
                     Used.Records = 3 * (2 * 10 + 5) and Used.Retained_Rows = 4 + 2 + 3 + 6, "reservation");
      pragma Assert (Used.Training_Bytes > 0 and Used.Financial_Bytes > 0, "retained bytes");
      declare
         R : constant Cost.Experiment := Run_A (Bounds => Exact);
      begin
         pragma Assert (Cost.Identity (R) = Cost.Identity (E), "exact limits");
      end;
      for I in 1 .. 13 loop
         declare
            B : Cost.Limits := Exact;
         begin
            case I is
               when 1 => B.Scenario_Count := 2;
               when 2 => B.Folds := 1;
               when 3 => B.Candidates := 3;
               when 4 => B.Lifecycles := 5;
               when 5 => B.Simulations := 9;
               when 6 => B.Training := 19;
               when 7 => B.Live := 29;
               when 8 => B.Valuations := 29;
               when 9 => B.Records := Exact.Records - 1;
               when 10 => B.Retained_Rows := Exact.Retained_Rows - 1;
               when 11 => B.Per_Fold.Evaluations := B.Per_Fold.Evaluations - 1;
               when 12 => B.Per_Fold.Retained_Rows := B.Per_Fold.Retained_Rows - 1;
               when 13 => B.Per_Fold.Slot_Releases := B.Per_Fold.Slot_Releases - 1;
            end case;
            Reject (B);
         end;
      end loop;
      --  Warm-up: one session before each live fold, charged per scenario.
      Split.Warm_Up := 1;
      declare
         Warm : constant Cost.Experiment := Run_A;
         Charge : constant Cost.Statistics := Cost.Profile (Warm);
         B : Cost.Limits := Exact;
      begin
         pragma Assert (Charge.Warm_Up = 3 * 10, "warm-up reservation");
         B.Warm_Up := Charge.Warm_Up;
         B.Per_Fold := Charge.Per_Fold;
         declare
            R : constant Cost.Experiment := Run_A (Bounds => B);
         begin
            null;
         end;
         B.Warm_Up := Charge.Warm_Up - 1;
         Reject (B);
      end;
      Split.Warm_Up := 0;
      --  Overflow-scale estimate rejects without allocation.
      begin
         declare
            R : constant Cost.Statistics := Cost.Reserve
              ((4096, 4096, 4096, 64, Long_Long_Integer'Last / 2, 1, 1), (others => <>));
         begin
            raise Program_Error with "overflow accepted";
         end;
      exception
         when Market.Validation.Limit_Exceeded => null;
      end;
   end Admission;

   --  Entry inspections expose released-prefix coverage only and no lifecycle
   --  digest; exits carry the completed slice digest. Drives the shared engine
   --  exactly as the sensitivity driver does for each scenario.
   procedure Entry_Inspections is
      Input : constant M.Snapshot := Fixture;
      Terms : constant P.Configuration := SC.Apply (Case_A_Costs, 1, Config);
      Seen_Entries, Seen_Exits : Natural := 0;
      procedure Prepare (Ordinal : Positive) is null;
      function Fixed (Ordinal : Positive) return S.Intraday.Strategy'Class is (Create (1, Terms));
      procedure Inspect (Ordinal, Slot : Positive; Entering : Boolean; Replay_ID : String; Totals : P.Boundary;
                         Holding : P.Position; Mark : P.Closing_Mark; Deferred : Boolean) is
      begin
         if Entering then
            Seen_Entries := Seen_Entries + 1;
            pragma Assert (Replay_ID'Length = 0 and Totals.Releases = (Ordinal - 1) * 5 and
                           Totals.Expected = Totals.Releases, "entry digest");
         else
            Seen_Exits := Seen_Exits + 1;
            pragma Assert (Replay_ID'Length = 64 and Totals.Releases = Ordinal * 5, "exit digest");
         end if;
      end Inspect;
      R : constant P.Result := P.Run_Segmented
        (Input, [(6, 6, 10), (11, 11, 15)], Terms, Prepare'Access, Fixed'Access, null, Inspect'Access);
   begin
      pragma Assert (Seen_Entries = 2 and Seen_Exits = 2 and P.Summary (R).Cash_Deferrals = 6, "inspections");
   end Entry_Inspections;

   --  Paired replay perturbations: identical observable prefix, later divergence.
   procedure Perturbations is
      Reference : constant Cost.Experiment := Run_A;
   begin
      for V in Last_Close .. Later_Gap loop
         Change := V;
         declare
            Other : constant Cost.Experiment := Run_A;
         begin
            --  The schedule identity binds the whole source digest, so it
            --  changes; every training slice and selection must not.
            pragma Assert (Cost.Schedule_ID (Other) /= Cost.Schedule_ID (Reference), "schedule binds replay");
            for F in 1 .. 2 loop
               pragma Assert (Cost.Compare_Fold (Other, 1, F).Selection_ID =
                                Cost.Compare_Fold (Reference, 1, F).Selection_ID and
                              Cost.Compare_Fold (Other, 1, F).Training_ID =
                                Cost.Compare_Fold (Reference, 1, F).Training_ID, "training locality");
            end loop;
            for I in 1 .. 3 loop
               declare
                  Before : constant Cost.Fold_Comparison := Cost.Compare_Fold (Reference, I, 1);
                  After : constant Cost.Fold_Comparison := Cost.Compare_Fold (Other, I, 1);
                  use type Market.Backtest.Intraday.Portfolios.Balances;
               begin
                  pragma Assert (Before.Observed.Closing = After.Observed.Closing and
                                 Before.Selection_ID = After.Selection_ID, "prefix evidence");
                  pragma Assert (Cost.At_Ordinal (Other, I).Trace /= Cost.At_Ordinal (Reference, I).Trace and
                                 Cost.At_Ordinal (Other, I).ID /= Cost.At_Ordinal (Reference, I).ID,
                                 "completed evidence");
               end;
            end loop;
            pragma Assert (Cost.Identity (Other) /= Cost.Identity (Reference), "experiment divergence");
         end;
      end loop;
      Change := Baseline;
   end Perturbations;

   --  One generated experiment per input line. Format (all integers):
   --  kind train test warm short lag aware width threshold minimum days
   --  scenarios baseline (fixed_cents rate slip)*  then per day:
   --  length (target price_A price_B)* ; output is one line of exact values.
   procedure Generated is
      function Get return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Get;
      Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Val (Get);
      Training : constant Session_Length := Session_Length (Get);
      Testing : constant Session_Length := Session_Length (Get);
      Warm : constant Session_Count := Session_Count (Get);
      Short : constant Incomplete_Policy := Incomplete_Policy'Val (Get);
      Aware : Boolean;
      Minimum : Integer;
      Total : Natural := 0;
      procedure Emit (Value : Money.Amount) is
      begin
         Put (" " & Value'Image);
      end Emit;
      procedure Emit (Value : Long_Long_Integer) is
      begin
         Put (" " & Value'Image);
      end Emit;
   begin
      Gen_Lag := Get;
      Aware := Get = 1;
      Width_Mode := Get;
      Gen_Threshold := Get;
      Minimum := Get;
      Gen_Days := Get;
      declare
         N : constant Positive := Get;
         Base : constant Positive := Get;
         Items : SC.Definitions (1 .. N);
      begin
         for I in Items'Range loop
            declare
               Fee : constant Natural := Get;
               Rate : constant Natural := Get;
               Slip : constant Natural := Get;
            begin
               Items (I) := SC.Create (((Money.Amount (Fee) * (Money.Scale / 100), Rate), Slip));
            end;
         end loop;
         for D in 1 .. Gen_Days loop
            Gen_Length (D) := Get;
            Total := Total + Gen_Length (D);
            for I in 30 .. 29 + Gen_Length (D) loop
               Gen_Targets (D, I) := Get;
               Gen_Prices (D, 1, I) := Get;
               Gen_Prices (D, 2, I) := Get;
            end loop;
         end loop;
         Split := (Kind, 1, Total, Training, Testing, Testing, 0, Warm, Short);
         declare
            Input : constant M.Snapshot := Fixture;
            Costs : constant SC.Scenario_Set := SC.Create_Set (Items, Base, N);
            Criteria : Filters := Rules;
            function Run return Cost.Experiment is
              (if Aware then Cost.Run_Account (Input, Split, 2, Source, Config, 250, Criteria, Goals, Costs,
                                              Account_Factory'Access)
               else Cost.Run_Fixed (Input, Split, 2, Source, Config, 250, Criteria, Goals, Costs, Create'Access));
         begin
            Criteria (Net_Profit) := (Maximize, (Monetary, Exact_Money (Minimum) * Money.Scale));
            declare
               E : constant Cost.Experiment := Run;
            begin
               Put (Cost.Folds (E)'Image);
               for F in 1 .. Cost.Folds (E) loop
                  Put (Cost.Compare_Fold (E, 1, F).Candidate'Image);
               end loop;
               for I in 1 .. N loop
                  declare
                     X : constant Cost.Outcome := Cost.At_Ordinal (E, I);
                     Ob : Cost.Evidence renames X.Observed;
                     procedure Journal (Run : Live.Result) is
                        procedure Ledger (L : P.Result) is
                        begin
                           for R in 1 .. P.Valuation_Count (L) loop
                              declare
                                 B : constant P.Balances := P.Valuation_At (L, R).Account;
                              begin
                                 Emit (B.Cash);
                                 Emit (B.Basis);
                                 Emit (B.Equity);
                              end;
                           end loop;
                           Put (P.Event_Count (L)'Image);
                           for K in 1 .. P.Event_Count (L) loop
                              declare
                                 Ev : constant P.Opening_Event := P.Event_At (L, K);
                              begin
                                 Put (Ev.Sequence'Image & Ev.Slot'Image & P.Disposition'Pos (Ev.Outcome)'Image);
                                 Emit (if Ev.Outcome = P.Missing_Opening then 0 else Ev.Notional);
                                 Emit (if Ev.Outcome = P.Filled then Ev.Commission else 0);
                              end;
                           end loop;
                        end Ledger;
                     begin
                        Live.Visit_Portfolio (Run, Ledger'Access);
                        for F in 1 .. Live.Count (Run) loop
                           Put (Live.Fold_At (Run, F).Cancelled'Image);
                        end loop;
                     end Journal;
                  begin
                     Emit (Ob.Final_Equity);
                     Emit (Ob.Cash);
                     Emit (Ob.Basis);
                     Emit (Ob.Realized);
                     Emit (Ob.Commissions);
                     Emit (Ob.Slippage);
                     Put (Ob.Buys'Image & Ob.Sells'Image & Ob.Cash_Deferrals'Image & Ob.Missing_Openings'Image &
                          Ob.Cancellations'Image & Ob.Unresolved'Image & Ob.Stale_Held'Image & Ob.Stale_Flat'Image);
                     pragma Assert (Ob.Unrealized = Ob.Final_Equity - Ob.Cash - Ob.Basis, "unrealized identity");
                     Emit (Long_Long_Integer (X.Change.Final_Equity));
                     Cost.Visit (E, I, Journal'Access);
                     Put (" " & Ob.Performance.Releases.Maximum_Drawdown.Magnitude'Image & " " &
                          Ob.Performance.Sessions.Maximum_Drawdown.Magnitude'Image);
                  end;
               end loop;
               New_Line;
            end;
         end;
      end;
   exception
      when Market.Validation.Invalid_Plan => Put_Line ("invalid");
      when Live.Selection_Failure => Put_Line ("selection");
   end Generated;

begin
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "generated" then
      Random_Mode := True;
      while not End_Of_File loop
         Generated;
         Skip_Line;
      end loop;
      return;
   end if;
   Monitor.Reset;
   Case_A;
   Ranking_Reversal;
   Identities;
   Admission;
   Perturbations;
   Entry_Inspections;
   Failures;
   Account_Mode := True;
   Case_B;
   Sizing := True;
   Case_C;
   Sizing := False;
   Account_Mode := False;
   Put_Line ("minute continuous sensitivity: all checks passed");
end Test_Minute_Continuous_Sensitivity;

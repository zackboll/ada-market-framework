--  SPDX-License-Identifier: Apache-2.0
--  VALIDATION-013: continuous intraday passive benchmarks. Synthetic data only.
--  The active fixture reproduces the VALIDATION-011/012 Case A and Case B minute
--  bars unchanged; symbol P is a passive-only instrument for Case C.
with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Integer_Text_IO;
with Ada.Strings.Fixed;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Continuous.Sensitivity.Analysis;
with Market.Validation.Intraday.Holdouts.Continuous.Benchmarks;
with Market.Backtest.Intraday.Benchmarks;
with Market.Backtest.Intraday.Performance.Relative;
with Market.Validation.Sensitivity;
with Market.Validation.Sensitivity.Scenarios;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Costs;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Test_Minute_Continuous_Benchmarks is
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
   --  Inert: no candidate of the fixed rule ever requests a target.
   --  Tiny: the VALIDATION-011 one-share-quantum prices of A.
   Inert, Tiny : Boolean := False;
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
   type Price_Table is array (1 .. 8, 1 .. 3, 30 .. 37) of Natural;
   Gen_Prices : Price_Table := [others => [others => [others => 0]]];
   Gen_Days : Positive := 6;
   Gen_Length : array (1 .. 8) of Positive := [others => 5];

   --  Supplemental campaign (generated-v2): fixed and account-aware rules
   --  trade every active instrument; all prices are in micro-dollars, so
   --  adverse slippage rounds off the cent grid.
   Gen_V2 : Boolean := False;
   function Cents (Value : Natural) return Market.Bars.Price is
     (if Gen_V2 then Market.Bars.Price (Value) / 1_000_000 else Market.Bars.Price (Value) / 100);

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
      --  Case C passive-only instrument P: closes $10 throughout; day 2
      --  openings 3 .. 5 at $11, day 3 opening 1 at $9, otherwise $10.
      --  Poisoned passive instrument X: a maximal close makes the slipped
      --  allocation reference price invalid during passive execution.
      if Symbol = "X" then
         for I in 30 .. 34 loop
            if Stamp (D, I) >= First and Stamp (D, I) <= Last then
               Visit (Series, Market.Bars.Create (Symbol, Stamp (D, I), 10.0, Market.Bars.Price'Last, 1.0,
                      Market.Bars.Price'Last, 1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end if;
         end loop;
         return;
      end if;
      if Symbol = "Q" then
         return;
      end if;
      if Symbol = "P" and not Random_Mode then
         for I in 30 .. 34 loop
            if Stamp (D, I) >= First and Stamp (D, I) <= Last then
               declare
                  Open : constant Market.Bars.Price :=
                    (if D = 2 and I >= 32 then 11.0 elsif D = 3 and I = 30 then 9.0 else 10.0);
               begin
                  Visit (Series, Market.Bars.Create (Symbol, Stamp (D, I), Open, Market.Bars.Price'Max (Open, 10.0),
                         Market.Bars.Price'Min (Open, 10.0), 10.0, 1.0, Series.Provider, Series.Feed,
                         Series.Adjustment));
                  Sent := Sent + 1;
                  exit when Sent = Limit;
               end;
            end if;
         end loop;
         return;
      end if;
      if Random_Mode then
         for I in 30 .. 29 + Gen_Length (D) loop
            declare
               Slot : constant Positive := (if Symbol = "A" then 1 elsif Symbol = "B" then 2 else 3);
               Value : constant Natural := Gen_Prices (D, Slot, I);
            begin
               if Value > 0 and Stamp (D, I) >= First and Stamp (D, I) <= Last then
                  declare
                     --  Passive-only P uses micro-dollars, so slipped prices leave the cent grid.
                     X : constant Market.Bars.Price :=
                       (if Slot = 3 then Market.Bars.Price (Value) / 1_000_000 else Cents (Value));
                  begin
                     Visit (Series, Market.Bars.Create (Symbol, Stamp (D, I), X, X, X, X, 1.0, Series.Provider,
                            Series.Feed, Series.Adjustment));
                  end;
                  Sent := Sent + 1;
                  exit when Sent = Limit;
               end if;
            end;
         end loop;
         return;
      end if;
      if Tiny then
         Opens := [others => 1.0];
         Closes := [others => (if D = 2 then 0.00000001 else 1.0)];
      elsif not Account_Mode then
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

   --  Passive replay over the same schedule as Fixture: evaluation from
   --  Evaluation_Day minute 30, with Warm_Days earlier days of warm-up.
   function Passive_Fixture
     (Keys : Market.Replay.Series_List; Evaluation_Day : Positive := 2; Warm_Days : Natural := 0;
      Lag : Natural := 0; Through : Natural := 0) return M.Snapshot
   is
      Spans : C.Interval_Lists.Vector;
      Days : constant Positive := (if Through > 0 then Through elsif Random_Mode then Gen_Days else 3);
      Final : constant Positive := (if Random_Mode then 29 + Gen_Length (Days) else 34);
   begin
      for D in 1 .. Days loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30),
                                   Stamp (D, (if Random_Mode then 30 + Gen_Length (D) else 35))));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (Evaluation_Day - Warm_Days, 30), Stamp (Evaluation_Day, 30), Stamp (Days, Final),
                          Lag, Stamp (Days, (if Random_Mode or Lag > 0 then 55 else 35)), Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (Days), Spans), Keys, Read'Access);
      end return;
   end Passive_Fixture;

   --  Generated scenario targets: Targets (Day, Minute) shares or -1 for none;
   --  Gen_Aware switches to an account-aware rule that halves requests below cash.
   type Target_Table is array (1 .. 8, 30 .. 37) of Integer;
   Gen_Targets : Target_Table := [others => [others => -1]];
   --  Second-instrument targets, used only by the supplemental campaign.
   Gen_Targets_B : Target_Table := [others => [others => -1]];
   Gen_Threshold : Natural := 0;
   function Generated_Target (Clock : M.Release; Slot : Positive) return Integer is
     (if Slot = 1 then Gen_Targets (Positive'Value (Clock.Day (9 .. 10)), Natural'Value (Clock.Label (15 .. 16)))
      else Gen_Targets_B (Positive'Value (Clock.Day (9 .. 10)), Natural'Value (Clock.Label (15 .. 16))));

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
   package Bench is new Live.Benchmarks;

   --  Concurrency audit. Training workers may run factories, Start, Finish
   --  and callbacks concurrently. They only read the fixture switches above
   --  and below, which the main task writes strictly between runs; Monitor
   --  is protected. Each strategy instance stores the financial settings its
   --  factory received, and callbacks use local variables only.
   --  Finance_Sized: the fixed rule buys 9 instead of 10 shares unless its
   --  own settings are cost-free, so decisions reveal which settings arrived.
   Finance_Sized : Boolean := False;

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
      --  Effective settings received by this instance's factory call.
      Finance : P.Configuration;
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
      if Gen_V2 then
         if Self.Active and Clock.Stage = Market.Replay.Evaluation then
            for Slot in 1 .. M.Series_Count (Batch) loop
               if Generated_Target (Clock, Slot) >= 0 and M.Available (Batch, Slot) then
                  S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot),
                                         S.Quantity (Generated_Target (Clock, Slot)));
               end if;
            end loop;
         end if;
         return;
      end if;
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
         declare
            Free : constant Boolean := Self.Finance.Commission.Fixed = 0 and Self.Finance.Commission.Rate = 0 and
              Self.Finance.Slippage = 0;
            Size : constant S.Quantity := (if Finance_Sized and not Free then 9.0 else 10.0);
         begin
            S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = 30 then Size else 0.0));
         end;
      end if;
   end On_Release;

   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      if Injection = Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret factory";
      elsif Injection = Later_Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret later";
      elsif Injection = Training_Fault and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret training";
      end if;
      return R : Rule do
         R.Active := Item = 1 and not Inert;
         R.Finance := Finance;
      end return;
   end Create;

   --  VALIDATION-011 Case B planner; Sizing selects the Case C variant.
   Sizing : Boolean := False;
   type Planner is new P.Account_Strategy with record
      Active : Boolean := True;
      --  Effective settings received by this instance's factory call.
      Finance : P.Configuration;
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
      if Random_Mode and Gen_V2 then
         --  Supplemental campaign: all instruments trade from one cash snapshot.
         if Self.Active and T.Stage = Market.Replay.Evaluation then
            declare
               Cash : constant Money.Amount := P.Balances_Of (Account).Cash;
            begin
               for Slot in 1 .. M.Series_Count (Batch) loop
                  declare
                     Want : constant Integer := Generated_Target (T, Slot);
                  begin
                     if Want >= 0 and M.Available (Batch, Slot) then
                        Request (Slot, S.Quantity (if Cash < USD (Gen_Threshold) and Want > 0 then Want / 2
                                                   else Want));
                     end if;
                  end;
               end loop;
            end;
         end if;
         return;
      elsif Random_Mode then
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
         declare
            Cash : constant Money.Amount := P.Balances_Of (Account).Cash;
         begin
            pragma Assert (P.Settings_Of (Account) = Self.Finance, "own scenario settings");
            Request (1, (if Sizing and then Cash >= USD (6000) then 3.0 else 2.0));
         end;
      end if;
   end On_Account_Release;

   function Account_Factory (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      Monitor.Add (Factories);
      if Injection = Construction and Monitor.Snapshot (Factories) = Fail_At then
         raise Program_Error with "secret factory";
      end if;
      return Self : Planner do
         Self.Active := Item = 1;
         Self.Finance := Finance;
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
   V11_Account : constant String := "28a4e58c5010e12f6ac30cd10087a6c1ee5c73e101d6bb98b17c528c2a6f5a67";
   package B renames Market.Backtest.Intraday.Benchmarks;
   package R renames Market.Backtest.Intraday.Performance.Relative;
   use type Bench.Work_Count, Bench.Exact_Change, Bench.Side;

   function Near (X, Y : Perf.Ratio) return Boolean is (abs (X - Y) < 1.0E-12);
   function Is_Near (X : Perf.Metric; Y : Perf.Ratio) return Boolean is (X.Available and then Near (X.Value, Y));
   function Ticks (Cents : Integer) return Bench.Exact_Change is (Bench.Exact_Change (USD (Cents)));

   --  Passive inputs. Monitored starts of the active strategy prove that
   --  Compare never constructs, starts or calls an active strategy.
   A_Only : constant Market.Replay.Series_List := [Key ("A")];
   Cash_Choice : constant B.Definition := (Mode => B.Cash);
   function Shares (Count : S.Target_Quantity; Name : String := "A") return B.Definition is
     ((B.Fixed_Shares, Key (Name), Count));
   Limits : constant Bench.Limits := (others => <>);

   function Run_Case_A (Execution : O.Execution_Policy := O.Sequential) return Live.Result is
      Input : constant M.Snapshot := Fixture;
   begin
      return Live.Run_Fixed (Input, Split, 2, Source, Config, 250, Rules, Goals, Create'Access,
                             Execution => Execution);
   end Run_Case_A;

   --  Activity counters that must not move during a comparison.
   function Frozen_Activity return Counts is (Monitor.Snapshot);

   procedure Check_Reconciled (X : Bench.Comparison; Name : String;
                               Capital : Money.Amount := Config.Starting_Capital) is
      Whole : constant R.Comparison := Bench.Summary_Of (X);
      A, Q, Reported : Bench.Exact_Change := 0;
      Covered : Natural := 0;
   begin
      for F in 1 .. Bench.Count (X) loop
         declare
            Row : constant Bench.Fold_Report := Bench.Fold_At (X, F);
         begin
            pragma Assert (Row.First_Evaluation = Covered + 1, "partition " & Name);
            pragma Assert (F = 1 or else Row.Active.Entry_Equity = Bench.Fold_At (X, F - 1).Active.Exit_Equity,
                           "carried active " & Name);
            pragma Assert (F = 1 or else Row.Passive.Entry_Equity = Bench.Fold_At (X, F - 1).Passive.Exit_Equity,
                           "carried passive " & Name);
            Covered := Row.Last_Evaluation;
            A := A + Bench.Exact_Change (Row.Active.Net_Profit);
            Q := Q + Bench.Exact_Change (Row.Passive.Net_Profit);
            pragma Assert (Row.Excess_Profit = Bench.Exact_Change (Row.Active.Exit_Equity - Row.Active.Entry_Equity) -
                             Bench.Exact_Change (Row.Passive.Exit_Equity - Row.Passive.Entry_Equity),
                           "reported fold excess " & Name);
            Reported := Reported + Row.Excess_Profit;
         end;
      end loop;
      pragma Assert (Reported = Bench.Exact_Change (Whole.Excess_Profit) and Reported = A - Q,
                     "reported excess sum " & Name);
      pragma Assert (Covered = Whole.Releases.Count and
                     A = Bench.Exact_Change (Whole.Strategy.Ending_Equity - Capital) and
                     Q = Bench.Exact_Change (Whole.Benchmark.Ending_Equity - Capital) and
                     A - Q = Bench.Exact_Change (Whole.Excess_Profit), "fold reconciliation " & Name);
   end Check_Reconciled;

   procedure Case_A is
      Run : constant Live.Result := Run_Case_A;
      Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Before : constant Counts := Frozen_Activity;
      Started : constant Bench.Work_Count := Bench.Passive_Executions;
      Portfolios : constant Long_Long_Integer := B.Portfolio_Starts;
      A1 : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Cash_Choice, Config, 250);
      A2 : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (10.0), Config, 250);
      A3 : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250);
      S1 : constant R.Comparison := Bench.Summary_Of (A1);
      S2 : constant R.Comparison := Bench.Summary_Of (A2);
      S3 : constant R.Comparison := Bench.Summary_Of (A3);
   begin
      pragma Assert (Frozen_Activity = Before and Bench.Passive_Executions = Started + 3,
                     "no active work, one passive run each");
      --  Counted inside the engine, where each passive portfolio starts.
      pragma Assert (B.Portfolio_Starts = Portfolios + 3, "3 comparisons started" &
                     Long_Long_Integer'Image (B.Portfolio_Starts - Portfolios) & " passive portfolios");
      pragma Assert (Live.Identity (Run) = V11_Rolling, "original validation");
      --  A1: cash.
      pragma Assert (S1.Benchmark.Ending_Equity = USD (10000) and S1.Excess_Profit = USD (2100) and
                     Near (S1.Excess_Return, 0.21) and Is_Near (S1.Terminal_Wealth, 1.21) and
                     Bench.Execution (A1).Account.Buys = 0 and Bench.Execution (A1).Account.Sells = 0 and
                     Bench.Execution (A1).Passive_Runs = 1, "a1 cash");
      pragma Assert (Bench.Fold_At (A1, 1).Excess_Profit = Ticks (1000) and
                     Bench.Fold_At (A1, 2).Excess_Profit = Ticks (1100) and
                     Is_Near (Bench.Fold_At (A1, 1).Active.Period_Return, 0.1) and
                     Is_Near (Bench.Fold_At (A1, 2).Active.Period_Return, 0.1) and
                     Bench.Fold_At (A1, 1).Active.Exit_Equity = USD (11000) and
                     Bench.Fold_At (A1, 2).Active.Exit_Equity = USD (12100), "a1 folds");
      --  A2: ten shares, identical equity paths.
      pragma Assert (S2.Benchmark.Ending_Equity = USD (12100) and Bench.Execution (A2).Account.Buys = 1 and
                     Bench.Execution (A2).Account.Sells = 0 and S2.Excess_Profit = 0 and
                     Is_Near (S2.Terminal_Wealth, 1.0) and
                     S2.Releases.Maximum_Drawdown.Magnitude.Available and
                     S2.Releases.Maximum_Drawdown.Magnitude.Value = 0.0 and
                     S2.Releases.Ties = 10 and S2.Sessions.Ties = 2 and S2.Releases.Wins = 0 and
                     Is_Near (S2.Releases.Tracking_Error, 0.0) and Is_Near (S2.Sessions.Tracking_Error, 0.0) and
                     not S2.Releases.Information_Ratio.Available and
                     not S2.Sessions.Information_Ratio.Available, "a2 equal paths");
      --  Active order evidence may differ despite equal equity paths.
      pragma Assert (Bench.Fold_At (A2, 1).Cancelled = 1 and Bench.Fold_At (A2, 1).Excess_Profit = 0 and
                     Bench.Fold_At (A2, 2).Excess_Profit = 0, "a2 folds");
      --  A3: five shares.
      pragma Assert (Bench.Execution (A3).Account.Final.Cash = USD (5000) and
                     Bench.Fold_At (A3, 1).Passive.Exit_Equity = USD (10500) and
                     Bench.Fold_At (A3, 2).Passive.Exit_Equity = USD (11050) and
                     S3.Benchmark.Ending_Equity - Config.Starting_Capital = USD (1050) and
                     S3.Excess_Profit = USD (1050) and Near (S3.Excess_Return, 0.105) and
                     Is_Near (S3.Terminal_Wealth, 242.0 / 221.0) and
                     Is_Near (S3.Cumulative_Return, 21.0 / 221.0), "a3 whole run");
      --  The minute-30 decisions publish at opening 2's label, so both sides
      --  first buy at opening 3.
      declare
         procedure Check_Active (L : P.Result) is
         begin
            pragma Assert ((for all J in 1 .. P.Event_Count (L) =>
                              (P.Event_At (L, J).Outcome = P.Filled) = (P.Event_At (L, J).Sequence = 3)),
                           "active acquisition opening");
         end Check_Active;
      begin
         Live.Visit_Portfolio (Run, Check_Active'Access);
         pragma Assert (Bench.Execution (A3).Fill.Present and then Bench.Execution (A3).Fill.Event.Sequence = 3,
                        "a3 acquisition opening");
      end;
      pragma Assert (Bench.Fold_At (A3, 1).Excess_Profit = Ticks (500) and
                     Bench.Fold_At (A3, 2).Excess_Profit = Ticks (550) and
                     Is_Near (Bench.Session_At (A3, 1).Active_Return, 1.0 / 20.0) and
                     Is_Near (Bench.Session_At (A3, 2).Active_Return, 1.0 / 21.0), "a3 folds and sessions");
      Check_Reconciled (A1, "a1");
      Check_Reconciled (A2, "a2");
      Check_Reconciled (A3, "a3");
      pragma Assert (Bench.Validation_ID (A1) = Live.Identity (Run) and
                     Bench.Identity (A1) /= Bench.Identity (A2) and
                     Bench.Fold_At (A1, 1).Selection_ID = Live.Fold_At (Run, 1).Selection_ID, "provenance");
      Put_Line ("case-a " & Bench.Identity (A1) & " " & Bench.Identity (A2) & " " & Bench.Identity (A3));
      --  Opaque upstream digests for the independent A3 reconstruction.
      Put_Line ("identity-head " & Bench.Validation_ID (A3) & " " & Bench.Schedule_ID (A3) & " " &
                Bench.Financial_ID (A3) & " " & Bench.Benchmark_ID (A3));
      for F in 1 .. 2 loop
         declare
            Row : constant Bench.Fold_Report := Bench.Fold_At (A3, F);
         begin
            Put_Line ("identity-fold" & F'Image & " " & Row.Training_ID & " " & Row.Selection_ID & " " &
                      Row.Parameter_ID & " " & Row.Configuration_ID & " " & Row.Lifecycle_ID);
         end;
      end loop;
   end Case_A;

   Costly : constant P.Configuration := (Config with delta Commission => (USD (100), 0), Slippage => 100);

   procedure Case_B is
      Input : constant M.Snapshot := Fixture;
      Run : constant Live.Result :=
        Live.Run_Account (Input, Split, 1, Source, Costly, 250, Rules, Goals, Account_Factory'Access);
      Passive_Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Before : constant Counts := Frozen_Activity;
      X : constant Bench.Comparison := Bench.Compare (Run, Passive_Input'Access, Shares (4.0), Costly, 250);
      W : constant R.Comparison := Bench.Summary_Of (X);
      Log : constant B.Evidence := Bench.Execution (X);
      Curve : constant array (1 .. 10) of Integer :=
        [10000, 9860, 13860, 13060, 13060, 13060, 10660, 10660, 9060, 9460];
      DD : R.Episode renames W.Releases.Maximum_Drawdown;
   begin
      pragma Assert (Frozen_Activity = Before and Live.Identity (Run) = V11_Account, "case b provenance");
      pragma Assert (W.Strategy.Ending_Equity = USD (9936) and Log.Account.Sells = 0 and
                     W.Benchmark.Ending_Equity = USD (9460) and Log.Account.Final.Cash = USD (5860), "case b passive");
      pragma Assert (Log.Fill.Present and then (Log.Fill.Event.Execution_Price = 10.10 and
                     Log.Fill.Event.Commission = USD (100) and Log.Fill.Event.Cash_After = USD (5860)), "case b fill");
      for I in Curve'Range loop
         pragma Assert (Bench.Release_At (X, I).Benchmark.Last.Equity = USD (Curve (I)), "case b curve" & I'Image);
      end loop;
      pragma Assert (W.Excess_Profit = USD (476) and Near (W.Excess_Return, 0.0476) and
                     Is_Near (W.Cumulative_Return, 119.0 / 2365.0) and
                     Bench.Fold_At (X, 1).Passive.Exit_Equity = USD (13060) and
                     Bench.Fold_At (X, 1).Excess_Profit = 0 and Bench.Fold_At (X, 2).Excess_Profit = Ticks (476),
                     "case b excess");
      pragma Assert (Is_Near (DD.Magnitude, 13015.0 / 575641.0) and DD.Peak = 9 and DD.Trough = 10 and
                     DD.Recovery = 0 and Is_Near (W.Sessions.Maximum_Drawdown.Magnitude, 0.0), "case b drawdown");
      --  The relative drawdown is not the difference of absolute drawdowns.
      pragma Assert (not Near (DD.Magnitude.Value, W.Benchmark.Releases.Maximum_Drawdown.Magnitude -
                                                    W.Strategy.Releases.Maximum_Drawdown.Magnitude), "relative");
      Check_Reconciled (X, "b");
      Put_Line ("case-b " & Bench.Identity (X));
   end Case_B;

   --  Case C: a pending passive acquisition crosses the active fold boundary.
   procedure Case_C is
      Run : constant Live.Result := Run_Case_A;
      Passive_Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P")]);
      Fixed : constant Bench.Comparison := Bench.Compare (Run, Passive_Input'Access, Shares (10.0, "P"), Config, 250);
      Sized : constant Bench.Comparison :=
        Bench.Compare (Run, Passive_Input'Access, (B.Allocated_Capital, Key ("P"), 10_000), Config, 250);
      procedure Check (X : Bench.Comparison) is
            W : constant R.Comparison := Bench.Summary_Of (X);
            Log : constant B.Evidence := Bench.Execution (X);
            F1 : constant Bench.Fold_Report := Bench.Fold_At (X, 1);
            F2 : constant Bench.Fold_Report := Bench.Fold_At (X, 2);
            DD : R.Episode renames W.Releases.Maximum_Drawdown;
      begin
            pragma Assert (F1.Passive.Cash_Deferrals = 3 and F1.Passive.Buys = 0 and F1.Passive_Decided and
                           not F1.Passive_Acquired and F1.Pending_At_Exit and F2.Pending_At_Entry and
                           F2.Passive_Acquired and not F2.Pending_At_Exit and F2.Passive.Cash_Deferrals = 0,
                           "case c boundary");
            pragma Assert (Log.Desired.Present and then Log.Desired.Origin.Sequence = 1 and then
                           Log.Fill.Present and then Log.Fill.Event.Pending.Origin.Sequence = 1 and then
                           Log.Fill.Event.Sequence = 6 and then Log.Fill.Event.Execution_Price = 9.0, "case c origin");
            pragma Assert (Log.Account.Final.Cash = USD (1000) and Log.Held = 10.0 and
                           F1.Passive.Exit_Equity = USD (10000) and F2.Passive.Exit_Equity = USD (11000) and
                           W.Strategy.Ending_Equity = USD (12100) and W.Excess_Profit = USD (1100) and
                           Is_Near (W.Terminal_Wealth, 1.1), "case c balances");
            pragma Assert (Is_Near (DD.Magnitude, 1.0 / 11.0) and DD.Peak = 5 and DD.Trough = 6 and
                           DD.Recovery = 10 and Is_Near (W.Sessions.Maximum_Drawdown.Magnitude, 0.0),
                           "case c drawdown");
            pragma Assert (Bench.Diagnostics_Of (X).Decision_Fold = 1 and
                           Bench.Diagnostics_Of (X).Acquisition_Fold = 2, "case c diagnostics");
            Check_Reconciled (X, "c");
      end Check;
   begin
      Check (Fixed);
      Check (Sized);
      pragma Assert (Bench.Identity (Fixed) /= Bench.Identity (Sized) and
                     Bench.Execution (Fixed).Benchmark_Trace = Bench.Execution (Sized).Benchmark_Trace,
                     "equivalent policies, distinct definitions");
      Put_Line ("case-c " & Bench.Identity (Fixed) & " " & Bench.Identity (Sized));
   end Case_C;

   --  The active side never requests a target, so only the passive decision
   --  can meet an opening at its own publication instant. P opens at $10 at
   --  opening 2 (equal time, ineligible) and at $11 at openings 3 .. 5.
   procedure Eligibility is
   begin
      Inert := True;
      declare
         Run : constant Live.Result := Run_Case_A;
         Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P")]);
         X : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (10.0, "P"), Config, 250);
         First : constant Bench.Fold_Report := Bench.Fold_At (X, 1);
      begin
         pragma Assert (Bench.Summary_Of (X).Strategy.Ending_Equity = Config.Starting_Capital and
                        First.Active.Buys = 0 and First.Active.Cash_Deferrals = 0, "inert active side");
         pragma Assert (First.Passive.Buys = 0, "passive equal-time opening is ineligible");
         pragma Assert (First.Passive.Cash_Deferrals = 3, "refused passive target is retried");
         Check_Reconciled (X, "eligibility");
      end;
      Inert := False;
   end Eligibility;

   type Path is array (1 .. 10) of Money.Amount;

   --  Passive equity of exactly zero through tick rounding, from real runs.
   --  $0.000001 (100 ticks) buys ten share quanta at $10. A $0.000001 close
   --  values them at 1e-5 ticks, which rounds to zero; nothing was sold.
   procedure Zero_Passive is
      --  Final_Only first reaches zero at the last observation, so no period
      --  has a zero prior equity and every return and moment stays defined.
      type Scenario is (Recovers, Terminal, Interior, Final_Only);
      High : constant := 10_000_000;
      Low : constant := 1;
      Terms : constant P.Configuration := (Config with delta Starting_Capital => 100, Ceiling => 1000.0);
      Expect : constant array (Scenario) of Path :=
        [Recovers => [100, 100, 100, 0, 0, 100, 100, 100, 100, 100],
         Terminal => [100, 100, 100, 0, 0, 0, 0, 0, 0, 0],
         Interior => [100, 100, 100, 0, 100, 100, 100, 100, 100, 100],
         Final_Only => [100, 100, 100, 100, 100, 100, 100, 100, 100, 0]];
      Undefined : constant array (Scenario) of Natural := [2, 6, 1, 0];
      --  First evaluation from which the running drawdown is unavailable.
      Gap : constant array (Scenario) of Positive := [4, 4, 4, 10];
   begin
      Random_Mode := True;
      Gen_Days := 3;
      Gen_Length := [others => 5];
      Gen_Targets := [others => [others => -1]];
      for Kind in Scenario loop
         for D in 1 .. 3 loop
            for I in 30 .. 34 loop
               Gen_Prices (D, 1, I) := 1000;
               Gen_Prices (D, 3, I) :=
                 (if (if Kind = Final_Only then D = 3 and I = 34
                      else (D = 2 and (I = 33 or (I = 34 and Kind /= Interior))) or (D = 3 and Kind = Terminal))
                  then Low else High);
            end loop;
         end loop;
         declare
            Name : constant String := " " & Kind'Image;
            Run : constant Live.Result :=
              Live.Run_Fixed (Fixture, Split, 2, Source, Terms, 250, Rules, Goals, Create'Access);
            Input : aliased constant M.Snapshot := Passive_Fixture ([Key ("P"), Key ("A")]);
            X : constant Bench.Comparison :=
              Bench.Compare (Run, Input'Access, (B.Allocated_Capital, Key ("P"), 10_000), Terms, 250);
            W : constant R.Comparison := Bench.Summary_Of (X);
            Log : constant B.Evidence := Bench.Execution (X);
            F1 : constant Bench.Fold_Report := Bench.Fold_At (X, 1);
            F2 : constant Bench.Fold_Report := Bench.Fold_At (X, 2);
         begin
            pragma Assert (Bench.Count (X) = 2 and then Log.Desired.Present and then
                           Log.Desired.Origin.Sequence = 1 and then Log.Fill.Present and then
                           (Log.Fill.Event.Sequence = 3 and Log.Fill.Event.Quantity = 0.0000001 and
                            Log.Fill.Event.Notional = 100 and Log.Fill.Event.Cash_After = 0), "zero passive fill" & Name);
            pragma Assert (Log.Account.Buys = 1 and Log.Account.Sells = 0 and Log.Account.Final.Cash = 0 and
                           Log.Held = 0.0000001, "zero passive holding" & Name);
            for I in Path'Range loop
               declare
                  Pair : constant R.Pair := Bench.Release_At (X, I);
               begin
                  pragma Assert (Pair.Strategy.Last.Equity = 100 and Pair.Benchmark.Last.Equity = Expect (Kind) (I),
                                 "zero passive path" & Name & I'Image);
                  pragma Assert (Pair.Relative_Wealth.Available = (Expect (Kind) (I) /= 0) and
                                 (not Pair.Relative_Wealth.Available or else Is_Near (Pair.Relative_Wealth, 1.0)) and
                                 Pair.Drawdown.Available = (I < Gap (Kind)),
                                 "zero passive relative wealth" & Name & I'Image);
               end;
            end loop;
            pragma Assert (F1.Passive.Exit_Equity = Expect (Kind) (5) and F2.Passive.Entry_Equity = Expect (Kind) (5) and
                           F2.Passive.Exit_Equity = Expect (Kind) (10), "zero passive fold balances" & Name);
            pragma Assert (Is_Near (F1.Active.Period_Return, 0.0) and Is_Near (F2.Active.Period_Return, 0.0) and
                           F1.Passive.Period_Return.Available and F1.Excess_Return.Available and
                           F2.Passive.Period_Return.Available = (Kind in Interior | Final_Only) and
                           F2.Excess_Return.Available = (Kind in Interior | Final_Only),
                           "zero passive fold returns" & Name);
            pragma Assert (W.Releases.Undefined = Undefined (Kind) and
                           W.Sessions.Undefined = (if Kind in Interior | Final_Only then 0 else 1),
                           "zero passive undefined" & Name);
            pragma Assert (W.Releases.Mean.Available = (Kind = Final_Only) and
                           W.Releases.Tracking_Error.Available = (Kind = Final_Only) and
                           W.Releases.Information_Ratio.Available = (Kind = Final_Only) and
                           W.Sessions.Mean.Available = (Kind in Interior | Final_Only) and
                           W.Sessions.Tracking_Error.Available = (Kind in Interior | Final_Only) and
                           W.Sessions.Information_Ratio.Available = (Kind = Final_Only),
                           "zero passive moments" & Name);
            pragma Assert (not W.Releases.Maximum_Drawdown.Magnitude.Available and
                           W.Sessions.Maximum_Drawdown.Magnitude.Available = (Kind = Interior) and
                           (Kind /= Interior or else Is_Near (W.Sessions.Maximum_Drawdown.Magnitude, 0.0)),
                           "zero passive drawdown" & Name);
            if Kind = Final_Only then
               --  One active return of 1 after zeros: n periods give a mean
               --  of 1/n and a sample variance of 1/n, for n = 10 and 2.
               pragma Assert (W.Releases.Count = 10 and W.Releases.Ties = 9 and W.Releases.Wins = 1 and
                              W.Releases.Losses = 0 and W.Sessions.Count = 2 and W.Sessions.Ties = 1 and
                              W.Sessions.Wins = 1 and W.Sessions.Losses = 0, "final zero outcomes");
               pragma Assert (Is_Near (Bench.Release_At (X, 10).Active_Return, 1.0) and
                              Is_Near (Bench.Session_At (X, 2).Active_Return, 1.0) and
                              Is_Near (F2.Passive.Period_Return, -1.0) and Is_Near (F2.Excess_Return, 1.0),
                              "final zero returns");
               pragma Assert (Is_Near (W.Releases.Mean, 0.1) and
                              Is_Near (W.Releases.Tracking_Error, 0.316227766016837933) and
                              Is_Near (W.Releases.Information_Ratio, 0.316227766016837933),
                              "final zero release moments");
               pragma Assert (Is_Near (W.Sessions.Mean, 0.5) and
                              Is_Near (W.Sessions.Tracking_Error, 0.707106781186547524) and
                              Is_Near (W.Sessions.Information_Ratio, 0.707106781186547524),
                              "final zero session moments");
            end if;
            pragma Assert ((if Kind in Terminal | Final_Only
                            then not W.Terminal_Wealth.Available and not W.Cumulative_Return.Available and
                              W.Strategy.Ending_Equity = 100 and W.Benchmark.Ending_Equity = 0 and
                              W.Excess_Profit = 100 and Near (W.Excess_Return, 1.0)
                            else Is_Near (W.Terminal_Wealth, 1.0) and Is_Near (W.Cumulative_Return, 0.0) and
                              W.Excess_Profit = 0 and Near (W.Excess_Return, 0.0)), "zero passive terminal" & Name);
            pragma Assert (F1.Excess_Profit = (if Kind in Interior | Final_Only then 0 else 100) and
                           F2.Excess_Profit =
                             (case Kind is when Recovers => -100, when Final_Only => 100, when others => 0),
                           "zero passive excess" & Name);
            Check_Reconciled (X, "zero passive" & Name, 100);
         end;
      end loop;
      Random_Mode := False;
   end Zero_Passive;

   --  VALIDATION-011's one-share-quantum prices with Fixed_Shares. Release 1
   --  still holds one tick of cash. Opening 2 ties with its publication and
   --  is ineligible. Opening 3 ties with release 2 and settles before it is
   --  valued, buying one quantum at $1. Day 2's one-tick closes round that
   --  quantum to zero; day 3's $1 closes restore one tick.
   procedure Zero_Fixed_Shares is
      Terms : constant P.Configuration := (Config with delta Starting_Capital => 1);
      Expect : constant Path := [1, 0, 0, 0, 0, 1, 1, 1, 1, 1];
   begin
      Inert := True;
      Tiny := True;
      declare
         Run : constant Live.Result :=
           Live.Run_Fixed (Fixture, Split, 1, Source, Terms, 250, Rules, Goals, Create'Access);
         Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         X : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (0.00000001), Terms, 250);
         W : constant R.Comparison := Bench.Summary_Of (X);
         Log : constant B.Evidence := Bench.Execution (X);
         F1 : constant Bench.Fold_Report := Bench.Fold_At (X, 1);
         F2 : constant Bench.Fold_Report := Bench.Fold_At (X, 2);
      begin
         for I in Path'Range loop
            pragma Assert (Bench.Release_At (X, I).Benchmark.Last.Equity = Expect (I) and
                           Bench.Release_At (X, I).Strategy.Last.Equity = 1, "one quantum path" & I'Image);
         end loop;
         pragma Assert (Log.Fill.Present and then
                        (Log.Fill.Event.Sequence = 3 and Log.Fill.Event.Notional = 1 and
                         Log.Fill.Event.Quantity = 0.00000001 and Log.Account.Sells = 0), "one quantum fill");
         pragma Assert (F1.Passive.Exit_Equity = 0 and F2.Passive.Entry_Equity = 0 and F2.Passive.Exit_Equity = 1 and
                        not F2.Passive.Period_Return.Available and not F2.Excess_Return.Available and
                        F2.Active.Period_Return.Available and F1.Excess_Profit = 1 and F2.Excess_Profit = -1,
                        "one quantum folds");
         pragma Assert (W.Releases.Undefined = 4 and W.Sessions.Undefined = 1 and Is_Near (W.Terminal_Wealth, 1.0) and
                        not W.Releases.Maximum_Drawdown.Magnitude.Available, "one quantum relative");
         Check_Reconciled (X, "one quantum", 1);
      end;
      Tiny := False;
      Inert := False;
   end Zero_Fixed_Shares;

   function Run_B (Costs : SC.Scenario_Set; Version : Sweep.Provenance := Source) return Cost.Experiment is
      Input : constant M.Snapshot := Fixture;
   begin
      return Cost.Run_Account (Input, Split, 2, Version, Config, 250, Rules, Goals, Costs, Account_Factory'Access);
   end Run_B;

   --  Case D: each completed cost scenario against a passive investment
   --  paying that scenario's own effective costs; no rerun of any scenario.
   procedure Case_D is
      E : Cost.Experiment renames Run_B
        (SC.Create_Set ([Policy (0, 0, 0), Policy (100, 0, 100), Policy (600, 0, 0), Policy (9500, 0, 0)], 2, 4),
         Sizing_Source);
      Passive_Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      type Row is record
         Active, Passive, Excess : Integer;
      end record;
      Expect : constant array (1 .. 4) of Row :=
        [(9900, 9600, 300), (9936, 9460, 476), (9000, 9000, 0), (10000, 10000, 0)];
      Calls : constant Cost.Work_Count := Cost.Factory_Calls (E);
      Before : constant Counts := Frozen_Activity;
      Identity : constant String := Cost.Identity (E);
   begin
      for I in Expect'Range loop
         declare
            Effective : constant P.Configuration := Cost.At_Ordinal (E, I).Settings;
            procedure Check (Run : Live.Result) is
               X : constant Bench.Comparison := Bench.Compare (Run, Passive_Input'Access, Shares (4.0), Effective, 250);
               W : constant R.Comparison := Bench.Summary_Of (X);
               Log : constant B.Evidence := Bench.Execution (X);
            begin
               pragma Assert (W.Strategy.Ending_Equity = USD (Expect (I).Active) and
                              W.Benchmark.Ending_Equity = USD (Expect (I).Passive) and
                              W.Excess_Profit = USD (Expect (I).Excess) and
                              Log.Benchmark_Settings = Effective and
                              Bench.Validation_ID (X) = Cost.At_Ordinal (E, I).Validation_ID, "case d" & I'Image);
               if I = 4 then
                  pragma Assert (Log.Unresolved.Present and then Log.Unresolved.Target = 4.0, "target preserved");
                  pragma Assert (Log.Account.Buys = 0 and Log.Account.Final.Commissions = 0 and
                                 Log.Account.Cash_Deferrals > 0, "unaffordable, no commission");
               end if;
               Check_Reconciled (X, "d");
               Put_Line ("case-d" & I'Image & " " & Bench.Identity (X));
            end Check;
         begin
            Cost.Visit (E, I, Check'Access);
         end;
      end loop;
      pragma Assert (Cost.Factory_Calls (E) = Calls and Frozen_Activity = Before and Cost.Identity (E) = Identity,
                     "no rerun of any scenario");
   end Case_D;

   type Shape_List is array (Positive range <>) of Bench.Shape;

   procedure Admission is
      Run : constant Live.Result := Run_Case_A;
      Input : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      X : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250);
      Used : constant Bench.Charge := Bench.Charge_Of (X);
      Exact : constant Bench.Limits := (Used.Scheduled, Used.Slots, Used.Evaluations, Used.Sessions, Used.Pairs,
                                        Used.Folds, Used.Report_Bytes);
      procedure Reject (Bounds : Bench.Limits; Reason : String;
                        Source : not null access constant M.Snapshot := Input'Access;
                        Choice : B.Definition := Shares (5.0); Terms : P.Configuration := Config;
                        Rate : Perf.Frequency := 250) is
         Started : constant Bench.Work_Count := Bench.Passive_Executions;
         Portfolios : constant Long_Long_Integer := B.Portfolio_Starts;
      begin
         declare
            Y : constant Bench.Comparison := Bench.Compare (Run, Source, Choice, Terms, Rate, Bounds);
         begin
            raise Program_Error with "accepted " & Reason;
         end;
      exception
         when Error : Market.Validation.Limit_Exceeded | R.Incompatible | B.Invalid_Definition |
                      Market.Backtest.Invalid_Configuration =>
            pragma Assert (Bench.Passive_Executions = Started, "zero passive starts " & Reason);
            pragma Assert (B.Portfolio_Starts = Portfolios, "zero passive portfolios " & Reason);
            pragma Assert (Ada.Exceptions.Exception_Message (Error) = Reason,
                           "rejection diagnostic: " & Ada.Exceptions.Exception_Message (Error));
      end Reject;
   begin
      --  F=2 folds, 10 passive releases x 1 slot, 10 evaluations, 2 sessions.
      pragma Assert (Used.Folds = 2 and Used.Scheduled = 10 and Used.Slots = 10 and Used.Evaluations = 10 and
                     Used.Sessions = 2 and Used.Pairs = 12 and Used.Report_Bytes = 2 * Bench.Report_Size,
                     "reservation");
      declare
         Y : constant Bench.Comparison := Bench.Compare (Run, Input'Access, Shares (5.0), Config, 250, Exact);
      begin
         pragma Assert (Bench.Identity (Y) = Bench.Identity (X), "exact limits");
      end;
      for I in 1 .. 7 loop
         declare
            L : Bench.Limits := Exact;
         begin
            case I is
               when 1 => L.Scheduled := L.Scheduled - 1;
                  Reject (L, "minute_benchmark_scheduled");
               when 2 => L.Slots := L.Slots - 1;
                  Reject (L, "minute_benchmark_slots");
               when 3 => L.Evaluations := L.Evaluations - 1;
                  Reject (L, "minute_benchmark_evaluations");
               when 4 => L.Sessions := L.Sessions - 1;
                  Reject (L, "minute_benchmark_sessions");
               when 5 => L.Pairs := L.Pairs - 1;
                  Reject (L, "minute_benchmark_pairs");
               when 6 => L.Folds := L.Folds - 1;
                  Reject (L, "minute_benchmark_folds");
               when others => L.Report_Bytes := L.Report_Bytes - 1;
                  Reject (L, "minute_benchmark_report_bytes");
            end case;
         end;
      end loop;
      --  Genuine overflow in multiplication and addition; controls just below.
      for Item of Shape_List'[(1, Bench.Work_Count'Last, 2, 1, 1), (Bench.Work_Count'Last, 1, 1, 1, 1),
                              (1, 1, 1, Bench.Work_Count'Last, 1)]
      loop
         begin
            declare
               C : constant Bench.Charge := Bench.Reserve (Item, (others => <>));
            begin
               raise Program_Error with "overflow accepted";
            end;
         exception
            when Error : Market.Validation.Limit_Exceeded =>
               pragma Assert (Ada.Exceptions.Exception_Message (Error) = "minute_benchmark_overflow", "overflow");
         end;
      end loop;
      for Item of Shape_List'[(1, Bench.Work_Count'Last, 1, 1, 1), (1, 1, 1, Bench.Work_Count'Last - 1, 1)] loop
         begin
            declare
               C : constant Bench.Charge := Bench.Reserve (Item, (others => <>));
            begin
               raise Program_Error with "ceiling accepted";
            end;
         exception
            when Error : Market.Validation.Limit_Exceeded =>
               pragma Assert (Ada.Exceptions.Exception_Message (Error) /= "minute_benchmark_overflow", "ceiling");
         end;
      end loop;
      --  Incompatible finance, frequency, keys and ceilings.
      Reject (Limits, "minute_benchmark_finance", Terms => (Config with delta Commission => (1, 0)));
      Reject (Limits, "minute_benchmark_finance", Terms => (Config with delta Slippage => 1));
      Reject (Limits, "minute_benchmark_finance", Terms => (Config with delta Starting_Capital => USD (10001)));
      Reject (Limits, "minute_benchmark_frequency", Rate => 252);
      Reject (Limits, "minute_benchmark_definition", Choice => Shares (11.0));
      Reject (Limits, "minute_benchmark_definition", Choice => Shares (1.0, "Z"));
      declare
         Wrong : Market.Storage.Series := Key ("A");
      begin
         Wrong.Asof := To_Unbounded_String (Date (2));
         Reject (Limits, "minute_benchmark_definition", Choice => (B.Fixed_Shares, Wrong, 1.0));
      end;
      --  A larger passive ceiling is a compatible difference. Opening 2 ties
      --  with the decision's availability and settles first, so openings
      --  3 .. 10 make eight unaffordable attempts.
      declare
         Y : constant Bench.Comparison :=
           Bench.Compare (Run, Input'Access, Shares (50.0), (Config with delta Ceiling => 50.0), 250);
      begin
         pragma Assert (Bench.Execution (Y).Account.Cash_Deferrals = 8 and Bench.Execution (Y).Unresolved.Present,
                        "unaffordable through EOF");
      end;
      --  Incompatible clocks: shorter, longer, lagged and shifted schedules.
      declare
         Short : aliased constant M.Snapshot := Passive_Fixture (A_Only, Evaluation_Day => 3);
         Long : aliased constant M.Snapshot := Passive_Fixture (A_Only, Evaluation_Day => 1);
         Lagged : aliased constant M.Snapshot := Passive_Fixture (A_Only, Lag => 1);
      begin
         Reject (Limits, "minute_benchmark_clock", Source => Short'Access);
         Reject (Limits, "minute_benchmark_clock", Source => Long'Access);
         Reject (Limits, "minute_benchmark_clock", Source => Lagged'Access);
      end;
      --  Invalid result indexes.
      begin
         declare
            Row : constant Bench.Fold_Report := Bench.Fold_At (X, 3);
         begin
            raise Program_Error with "fold index";
         end;
      exception
         when Constraint_Error => null;
      end;
      begin
         declare
            Pair : constant R.Pair := Bench.Session_At (X, 3);
         begin
            raise Program_Error with "session index";
         end;
      exception
         when Constraint_Error => null;
      end;
      begin
         declare
            Pair : constant R.Pair := Bench.Release_At (X, 11);
         begin
            raise Program_Error with "release index";
         end;
      exception
         when Constraint_Error => null;
      end;
      pragma Assert (Bench.Retained_Bytes (X) > Bench.Work_Count'Pos (Used.Report_Bytes) and
                     not Bench.Timings_Of (X).Measured, "storage");
      Put_Line ("admission ok");
   end Admission;

   --  Plans, universes, warm-up, fractional and zero sizing, failures,
   --  reuse and determinism, all through real simulations.
   procedure Edges is
      Wide : aliased constant M.Snapshot := Passive_Fixture ([Key ("P"), Key ("A"), Key ("B")]);
      Warm : aliased constant M.Snapshot := Passive_Fixture ([Key ("A")], Warm_Days => 1);
      Plain : aliased constant M.Snapshot := Passive_Fixture (A_Only);
      Reference : constant Live.Result := Run_Case_A;
      Base : constant Bench.Comparison := Bench.Compare (Reference, Plain'Access, Shares (5.0), Config, 250);
   begin
      --  Fixed-holdout (single fold) and expanding (multi-fold) plans.
      for Kind in Fixed_Holdout .. Expanding loop
         Split.Kind := Kind;
         declare
            Run : constant Live.Result := Run_Case_A;
            --  The passive clock must end where the active evaluation ends.
            function Last_Day return Positive is
               Day : Positive := 1;
               procedure Ledger (L : P.Result) is
               begin
                  Day := Positive'Value (P.Valuation_At (L, P.Valuation_Count (L)).Timing.Day (9 .. 10));
               end Ledger;
            begin
               Live.Visit_Portfolio (Run, Ledger'Access);
               return Day;
            end Last_Day;
            Last : constant Positive := Last_Day;
            Holdout : aliased constant M.Snapshot := Passive_Fixture (A_Only, Through => Last);
            X : constant Bench.Comparison := Bench.Compare (Run, Holdout'Access, Shares (5.0), Config, 250);
         begin
            if Last < 3 then
               begin
                  declare
                     Y : constant Bench.Comparison := Bench.Compare (Run, Plain'Access, Shares (5.0), Config, 250);
                  begin
                     raise Program_Error with "truncation accepted";
                  end;
               exception
                  when R.Incompatible => null;
               end;
            end if;
            pragma Assert (Bench.Count (X) = Live.Count (Run) and
                           (Kind /= Fixed_Holdout or else Bench.Count (X) = 1), "plan " & Kind'Image);
            Check_Reconciled (X, Kind'Image);
         end;
      end loop;
      Split.Kind := Rolling;
      --  Passive warm-up differs from the active one; universes differ.
      declare
         X : constant Bench.Comparison := Bench.Compare (Reference, Warm'Access, Shares (5.0), Config, 250);
         Y : constant Bench.Comparison := Bench.Compare (Reference, Wide'Access, Shares (5.0), Config, 250);
      begin
         pragma Assert (Bench.Diagnostics_Of (X).Warm_Up_Releases = 5 and
                        Bench.Summary_Of (X).Benchmark.Ending_Equity = Bench.Summary_Of (Base).Benchmark.Ending_Equity
                        and Bench.Fold_At (X, 1) .Passive = Bench.Fold_At (Base, 1).Passive, "warm-up excluded");
         pragma Assert (Bench.Execution (Y).Account.Final.Equity = Bench.Execution (Base).Account.Final.Equity and
                        Bench.Benchmark_ID (Y) /= Bench.Benchmark_ID (Base), "wider universe");
      end;
      --  Absent warm-up openings stay out of every fold and are reported apart.
      declare
         Absent : aliased constant M.Snapshot := Passive_Fixture ([Key ("A"), Key ("Q")], Warm_Days => 1);
         X : constant Bench.Comparison := Bench.Compare (Reference, Absent'Access, Shares (5.0), Config, 250);
      begin
         pragma Assert (Bench.Diagnostics_Of (X).Warm_Up_Missing = 5 and Bench.Fold_At (X, 1).Passive.Missing_Openings = 5
                        and Bench.Fold_At (X, 2).Passive.Missing_Openings = 5 and
                        Bench.Execution (X).Account.Missing_Openings = 15, "warm-up missing excluded");
      end;
      --  Fractional shares, zero allocation and a sub-share allocation.
      declare
         Frac : constant Bench.Comparison := Bench.Compare (Reference, Plain'Access, Shares (2.5), Config, 250);
         Zero : constant Bench.Comparison :=
           Bench.Compare (Reference, Plain'Access, (B.Allocated_Capital, Key ("A"), 0), Config, 250);
         Part : constant Bench.Comparison :=
           Bench.Compare (Reference, Plain'Access, (B.Allocated_Capital, Key ("A"), 3_333), Config, 250);
      begin
         pragma Assert (Bench.Execution (Frac).Held = 2.5 and
                        Bench.Summary_Of (Frac).Benchmark.Ending_Equity = USD (10525), "fractional");
         pragma Assert (Bench.Execution (Zero).Desired.Present and then Bench.Execution (Zero).Desired.Target = 0.0,
                        "zero allocation target");
         pragma Assert (Bench.Execution (Zero).Account.Buys = 0 and not Bench.Fold_At (Zero, 1).Pending_At_Exit,
                        "zero allocation");
         --  floor(33.33 / 10, 1e-8) = 3.333 shares.
         pragma Assert (Bench.Execution (Part).Held = 3.333, "allocated capital sizing");
      end;
      --  Missing first decision observation: the target waits for a present
      --  evaluation bar; a missing acquisition opening is not a fill.
      Change := Later_Gap;
      Account_Mode := False;
      declare
         Gapped : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         Run : constant Live.Result := Run_Case_A;
         X : constant Bench.Comparison := Bench.Compare (Run, Gapped'Access, Shares (5.0), Config, 250);
      begin
         pragma Assert (Bench.Execution (X).Account.Missing_Openings = 1 and
                        Bench.Fold_At (X, 2).Passive.Missing_Openings = 1 and
                        Bench.Fold_At (X, 2).Active.Missing_Openings = 1, "missing opening");
         Check_Reconciled (X, "gap");
      end;
      Change := Baseline;
      --  Failure during passive execution leaves no result and no partial
      --  evidence; the same validation is then reused successfully.
      declare
         Odd : constant P.Configuration := (Config with delta Slippage => 1);
         Run : constant Live.Result :=
           Live.Run_Fixed (Fixture, Split, 2, Source, Odd, 250, Rules, Goals, Create'Access);
         Bad : aliased constant M.Snapshot := Passive_Fixture ([Key ("X")]);
         Good : aliased constant M.Snapshot := Passive_Fixture (A_Only);
         Started : constant Bench.Work_Count := Bench.Passive_Executions;
         Portfolios : constant Long_Long_Integer := B.Portfolio_Starts;
      begin
         begin
            declare
               X : constant Bench.Comparison :=
                 Bench.Compare (Run, Bad'Access, (B.Allocated_Capital, Key ("X"), 10_000), Odd, 250);
            begin
               raise Program_Error with "poisoned passive accepted";
            end;
         exception
            when Market.Backtest.Costs.Invalid_Execution_Price => null;
         end;
         pragma Assert (Bench.Passive_Executions = Started + 1 and B.Portfolio_Starts = Portfolios + 1,
                        "failed run counted once");
         declare
            X : constant Bench.Comparison := Bench.Compare (Run, Good'Access, Shares (1.0), Odd, 250);
         begin
            pragma Assert (Bench.Execution (X).Passive_Runs = 1, "reuse after failure");
         end;
      end;
      --  An on-grid 1 bps slippage fills normally.
      declare
         Odd : constant P.Configuration := (Config with delta Slippage => 1);
         Run : constant Live.Result :=
           Live.Run_Fixed (Fixture, Split, 2, Source, Odd, 250, Rules, Goals, Create'Access);
         Bad : aliased constant M.Snapshot := Passive_Fixture ([Key ("P")]);
         Started : constant Bench.Work_Count := Bench.Passive_Executions;
      begin
         declare
            X : constant Bench.Comparison := Bench.Compare (Run, Bad'Access, Shares (1.0, "P"), Odd, 250);
         begin
            pragma Assert (Bench.Execution (X).Account.Buys = 1, "slipped price on grid");
         end;
         pragma Assert (Bench.Passive_Executions = Started + 1, "one start");
      end;
      --  Determinism: every execution policy yields identical comparisons.
      for W in 1 .. 6 loop
         declare
            Run : constant Live.Result := Run_Case_A
              (case W is when 1 => O.Sequential, when 2 => O.Parallel (1), when 3 => O.Parallel (2),
                         when 4 => O.Parallel (4), when 5 => O.Parallel (32), when others => O.Parallel (4, 10));
            Y : constant Bench.Comparison := Bench.Compare (Run, Plain'Access, Shares (5.0), Config, 250);
         begin
            pragma Assert (Bench.Identity (Y) = Bench.Identity (Base) and
                           Live.Identity (Run) = Live.Identity (Reference), "execution policy");
         end;
      end loop;
      --  Passive inputs never alter the completed active validation.
      pragma Assert (Live.Identity (Reference) = V11_Rolling and Live.Trace_ID (Reference) = V11_Rolling_Trace,
                     "active unchanged");
      Put_Line ("edges ok");
   end Edges;

   --  Generated-mode record: folds and winners; whole-run relative evidence;
   --  passive execution; per release equities and passive staleness; per
   --  fold attribution; diagnostics. Layout documented in the oracle.
   procedure Emit_Comparison (V : Live.Result; Choice : B.Definition; Terms : P.Configuration;
                              Passive_Warm, Passive_Lag : Natural) is
      function Day_Of (Last : Boolean) return Positive is
         Day : Positive := 1;
         procedure Ledger (L : P.Result) is
         begin
            Day := Positive'Value (P.Valuation_At (L, (if Last then P.Valuation_Count (L) else 1)).Timing.Day (9 .. 10));
         end Ledger;
      begin
         Live.Visit_Portfolio (V, Ledger'Access);
         return Day;
      end Day_Of;
      First_Day : constant Positive := Day_Of (False);
      Input : aliased constant M.Snapshot := Passive_Fixture
        ([Key ("P"), Key ("A")], First_Day, Natural'Min (Passive_Warm, First_Day - 1), Passive_Lag, Day_Of (True));
      procedure Int (Value : Long_Long_Integer) is
      begin
         Put (" " & Value'Image);
      end Int;
      procedure Num (Value : Natural) is
      begin
         Int (Long_Long_Integer (Value));
      end Num;
      procedure Cash (Value : Money.Amount) is
      begin
         Put (" " & Value'Image);
      end Cash;
      procedure Ratio (Value : Perf.Ratio) is
      begin
         Put (" " & Value'Image);
      end Ratio;
      procedure Metric (Value : Perf.Metric) is
      begin
         if Value.Available then
            Put (" 1");
            Ratio (Value.Value);
         else
            Put (" 0 0.0");
         end if;
      end Metric;
      procedure Shares (Value : S.Quantity) is
      begin
         Cash (Money.Amount'Integer_Value (Value));
      end Shares;
      procedure View (X : R.View) is
      begin
         Num (X.Count);
         Num (X.Undefined);
         Num (X.Wins);
         Num (X.Losses);
         Num (X.Ties);
         Num (X.Winning_Streak);
         Num (X.Losing_Streak);
         Metric (X.Maximum_Drawdown.Magnitude);
         Num (X.Maximum_Drawdown.Peak);
         Num (X.Maximum_Drawdown.Trough);
         Num (X.Maximum_Drawdown.Recovery);
      end View;
      procedure Side_Of (X : Bench.Side) is
      begin
         Cash (X.Entry_Equity);
         Cash (X.Exit_Equity);
         Cash (X.Net_Profit);
         Cash (X.Commissions);
         Cash (X.Slippage);
         Num (X.Buys);
         Num (X.Sells);
         Num (X.Cash_Deferrals);
         Num (X.Missing_Openings);
         Num (X.Stale_Held);
         Num (X.Stale_Flat);
         Metric (X.Period_Return);
      end Side_Of;
   begin
      declare
         X : constant Bench.Comparison := Bench.Compare (V, Input'Access, Choice, Terms, 250);
         W : constant R.Comparison := Bench.Summary_Of (X);
         Log : constant B.Evidence := Bench.Execution (X);
         D : constant Bench.Diagnostics := Bench.Diagnostics_Of (X);
      begin
         Num (Bench.Count (X));
         for F in 1 .. Bench.Count (X) loop
            Num (Bench.Fold_At (X, F).Candidate);
         end loop;
         Cash (W.Strategy.Ending_Equity);
         Cash (W.Benchmark.Ending_Equity);
         Cash (W.Excess_Profit);
         Ratio (W.Excess_Return);
         Metric (W.Terminal_Wealth);
         Metric (W.Cumulative_Return);
         View (W.Releases);
         View (W.Sessions);
         --  Passive execution.
         Num (Boolean'Pos (Log.Desired.Present));
         if Log.Desired.Present then
            Num (Log.Desired.Origin.Sequence);
            Shares (Log.Desired.Target);
         end if;
         Num (Boolean'Pos (Log.Fill.Present));
         if Log.Fill.Present then
            Num (Log.Fill.Event.Sequence);
            Num (Log.Fill.Event.Pending.Origin.Sequence);
            Shares (Log.Fill.Event.Quantity);
            Cash (Money.Amount'Integer_Value (Log.Fill.Event.Execution_Price));
            Cash (Log.Fill.Event.Notional);
            Cash (Log.Fill.Event.Commission);
            Cash (Log.Fill.Event.Slippage);
         end if;
         Num (Boolean'Pos (Log.Unresolved.Present));
         Shares (Log.Held);
         Cash (Log.Account.Final.Cash);
         Cash (Log.Account.Final.Commissions);
         Cash (Log.Account.Final.Slippage);
         Num (Log.Account.Buys);
         Num (Log.Account.Sells);
         Num (Log.Account.Cash_Deferrals);
         Num (Log.Account.Missing_Openings);
         Num (Log.Passive_Runs);
         --  Release pairs: active and passive equity, passive staleness.
         for I in 1 .. W.Releases.Count loop
            declare
               Pair : constant R.Pair := Bench.Release_At (X, I);
            begin
               Cash (Pair.Strategy.Last.Equity);
               Cash (Pair.Benchmark.Last.Equity);
               Num (Pair.Benchmark.Stale_Held);
               Num (Pair.Benchmark.Stale_Flat);
            end;
         end loop;
         for I in 1 .. W.Sessions.Count loop
            Num (Bench.Session_At (X, I).Strategy.Last.Evaluation);
         end loop;
         for F in 1 .. Bench.Count (X) loop
            declare
               Row : constant Bench.Fold_Report := Bench.Fold_At (X, F);
            begin
               Num (Row.First_Evaluation);
               Num (Row.Last_Evaluation);
               Num (Row.Sessions);
               Side_Of (Row.Active);
               Side_Of (Row.Passive);
               Int (Long_Long_Integer (Row.Excess_Profit));
               Metric (Row.Excess_Return);
               Num (Row.Cancelled);
               Num (Boolean'Pos (Row.Passive_Decided));
               Num (Boolean'Pos (Row.Passive_Acquired));
               Num (Boolean'Pos (Row.Pending_At_Entry));
               Num (Boolean'Pos (Row.Pending_At_Exit));
            end;
         end loop;
         Num (D.Warm_Up_Releases);
         Num (D.Warm_Up_Missing);
         Num (D.Decision_Fold);
         Num (D.Acquisition_Fold);
         --  Supplemental campaign: active fills per instrument.
         if Gen_V2 then
            declare
               Fills : array (1 .. Width_Mode) of Natural := [others => 0];
               procedure Ledger (L : P.Result) is
               begin
                  for J in 1 .. P.Event_Count (L) loop
                     if P.Event_At (L, J).Outcome = P.Filled then
                        Fills (P.Event_At (L, J).Slot) := Fills (P.Event_At (L, J).Slot) + 1;
                     end if;
                  end loop;
               end Ledger;
            begin
               Live.Visit_Portfolio (V, Ledger'Access);
               for Count of Fills loop
                  Num (Count);
               end loop;
            end;
         end if;
         New_Line;
      end;
   exception
      when R.Incompatible => Put_Line ("clock");
   end Emit_Comparison;

   --  One generated comparison per input line (all integers):
   --  kind train test warm short lag aware width threshold minimum days
   --  fixed_cents rate slip mode value passive_warm passive_lag capital_micro, then per
   --  day: length (target price_A price_B price_P)*. Mode 0 cash, 1 fixed
   --  shares, 2 allocated basis points. Output one line of exact values.
   --  generated-v2 rows are (target_A target_B price_A price_B price_P)
   --  with micro-dollar prices; records end with active fills per instrument.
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
      procedure Emit (Value : Bench.Exact_Change) is
      begin
         Put (" " & Value'Image);
      end Emit;
      procedure Emit (Value : Natural) is
      begin
         Put (" " & Value'Image);
      end Emit;
      procedure Emit (Value : Perf.Metric) is
      begin
         if Value.Available then
            Put (" 1 " & Value.Value'Image);
         else
            Put (" 0 0.0");
         end if;
      end Emit;
   begin
      Gen_Lag := Get;
      Aware := Get = 1;
      Width_Mode := Get;
      Gen_Threshold := Get;
      Minimum := Get;
      Gen_Days := Get;
      declare
         Fee : constant Natural := Get;
         Rate : constant Natural := Get;
         Slip : constant Natural := Get;
         Mode : constant Natural := Get;
         Value : constant Natural := Get;
         Passive_Warm : constant Natural := Get;
         Passive_Lag : constant Natural := Get;
         Capital : constant Natural := Get;
         Terms : constant P.Configuration :=
           (Config with delta Commission => (Money.Amount (Fee) * (Money.Scale / 100), Rate), Slippage => Slip,
                              Ceiling => 1000.0, Starting_Capital => Money.Amount (Capital) * 100);
         Choice : constant B.Definition :=
           (case Mode is when 0 => (Mode => B.Cash), when 1 => (B.Fixed_Shares, Key ("P"), S.Quantity (Value)),
                         when others => (B.Allocated_Capital, Key ("P"), Value));
      begin
         for D in 1 .. Gen_Days loop
            Gen_Length (D) := Get;
            Total := Total + Gen_Length (D);
            for I in 30 .. 29 + Gen_Length (D) loop
               Gen_Targets (D, I) := Get;
               if Gen_V2 then
                  Gen_Targets_B (D, I) := Get;
               end if;
               Gen_Prices (D, 1, I) := Get;
               Gen_Prices (D, 2, I) := Get;
               Gen_Prices (D, 3, I) := Get;
            end loop;
         end loop;
         Split := (Kind, 1, Total, Training, Testing, Testing, 0, Warm, Short);
         declare
            Input : constant M.Snapshot := Fixture;
            Criteria : Filters := Rules;
            function Run return Live.Result is
              (if Aware then Live.Run_Account (Input, Split, 2, Source, Terms, 250, Criteria, Goals,
                                               Account_Factory'Access)
               else Live.Run_Fixed (Input, Split, 2, Source, Terms, 250, Criteria, Goals, Create'Access));
         begin
            Criteria (Net_Profit) := (Maximize, (Monetary, Exact_Money (Minimum) * Money.Scale));
            declare
               V : constant Live.Result := Run;
            begin
               Emit_Comparison (V, Choice, Terms, Passive_Warm, Passive_Lag);
            end;
         end;
      end;
   exception
      when Market.Validation.Invalid_Plan => Put_Line ("invalid");
      when Live.Selection_Failure => Put_Line ("selection");
   end Generated;

   V11_Rolling_Check : constant Boolean := V11_Rolling'Length = 64;
begin
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) in "generated" | "generated-v2" then
      Random_Mode := True;
      Gen_V2 := Ada.Command_Line.Argument (1) = "generated-v2";
      while not End_Of_File loop
         Generated;
         Skip_Line;
      end loop;
      return;
   end if;
   pragma Assert (V11_Rolling_Check);
   Eligibility;
   Case_A;
   Admission;
   Edges;
   Zero_Passive;
   Zero_Fixed_Shares;
   Case_C;
   Account_Mode := True;
   Case_B;
   Sizing := True;
   Case_D;
   Sizing := False;
   Account_Mode := False;
   Put_Line ("minute continuous benchmarks: all checks passed");
end Test_Minute_Continuous_Benchmarks;

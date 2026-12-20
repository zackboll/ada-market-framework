--  SPDX-License-Identifier: Apache-2.0
--  Synthetic intraday walk-forward validation. No external data required.
with Ada.Command_Line;
with Ada.Containers.Indefinite_Vectors;
with Ada.Integer_Text_IO;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Intraday.Performance;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Walk_Forward;
with Market.Validation.Intraday.Holdouts.Continuous;
with Market.Validation.Windows;
with Market.Replay.Intraday;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Sweeps;
with Market.Optimization.Intraday_Analysis;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Strategies.Intraday;
with Market.Storage;
with Market.Bars;

procedure Test_Minute_Continuous is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   type Fault is (Normal, Empty, All_Excluded, Training_Factory, Construction, Startup,
                  History, Warm_Target, Processing, Bad_Target, Completion);
   Injection : Fault := Normal;
   Collision, Cold_Start, Stale_Observed, Fail_Feedback : Boolean := False;
   type Event is (Failed, Factories, Starts, Releases, Finishes, Built, Shapes, Reads);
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

   package Perf renames Market.Backtest.Intraday.Performance;
   use type Perf.Ratio;
   use type S.Run_Outcome, S.Quantity, P.Disposition, M.Release, Market.Bars.Price;
   function USD (Cents : Integer) return Money.Amount is (Money.Amount (Cents) * (Money.Scale / 100));
   Tiny, Mutate, Perturb, Late_Loss : Boolean := False;
   type Variation is (Baseline, Last_Close, Last_Gap, Later_Price, Later_Gap);
   Change : Variation := Baseline;
   Random_Mode : Boolean := False;
   type Values is array (30 .. 37) of Integer;
   type Day_Data is record
      Length : Positive;
      Prices, Targets : Values;
   end record;
   Data : array (1 .. 6) of Day_Data;
   Account_Mode : Boolean := False;
   Excluded : Boolean := False;
   function Date (D : Positive) return String is ("2024-01-0" & D'Image (2 .. 2));
   function Stamp (D, I : Positive) return Market.Collection.Timestamp is
     (Date (D) & "T14:" & I'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Date (1)));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      D : constant Positive := Positive'Value (First (9 .. 10));
      Sent : Natural := 0;
      type Prices is array (30 .. 34) of Market.Bars.Price;
      Opens, Closes : Prices := [others => 10.0];
   begin
      if Random_Mode then
         for I in 30 .. 29 + Data (D).Length loop
            if Data (D).Prices (I) > 0 and Stamp (D, I) >= First and Stamp (D, I) <= Last then
               declare
                  X : constant Market.Bars.Price := Market.Bars.Price (Data (D).Prices (I));
               begin
                  Visit (Series, Market.Bars.Create ("A", Stamp (D, I), X, X, X, X,
                         1.0, Series.Provider, Series.Feed, Series.Adjustment));
                  Sent := Sent + 1;
                  exit when Sent = Limit;
               end;
            end if;
         end loop;
         return;
      end if;
      if Tiny then
         Opens := [others => 1.0];
         Closes := [others => (if D = 2 then 0.00000001 else 1.0)];
      elsif not Account_Mode then
         if D = 3 then
            Opens := [others => 11.0];
            Closes := [11.0, 11.0, 11.0, 11.0, (if Perturb then 9.0 else 12.10)];
         else
            Closes (34) := (if Late_Loss and D = 2 then 9.0 else 11.0);
         end if;
      elsif Series.Symbol = "B" then
         Opens := [others => (if D = 3 then 5.0 else 100.0)];
         Closes := Opens;
      elsif D = 2 then
         Closes := [10.0, 10.0, 20.0, 18.0, 18.0];
      elsif D = 3 then
         Opens := [1.0, 12.0, 12.0, 12.0, 9.0];
         Closes := [1.0, 12.0, 12.0, 8.0, 9.0];
      end if;
      if Series.Symbol = "A" and D = 3 then
         if Change = Last_Close then
            Closes (34) := (if Account_Mode then 7.0 else 9.0);
         elsif Change = Later_Price then
            Closes (32) := 14.0;
         end if;
      end if;
      for I in Opens'Range loop
         if not (Series.Symbol = "A" and D = 3 and
                 ((Change = Last_Gap and I = 34) or (Change = Later_Gap and I = 32))) and
           not (Cold_Start and Series.Symbol = "A" and D = 2 and I = 30) and
           not (Collision and Series.Symbol = "A" and D = 2 and I > 30) and
           not (Account_Mode and Series.Symbol = "A" and D = 3 and I = 30) and Stamp (D, I) >= First and Stamp (D, I) <= Last then
            Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (D, I), Opens (I),
                   Market.Bars.Price'Max (Opens (I), Closes (I)), Market.Bars.Price'Min (Opens (I), Closes (I)),
                   Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read;

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
      Keys : constant Market.Replay.Series_List := (if Account_Mode then [Key ("B"), Key ("A")] else [Key ("A")]);
   begin
      for D in 1 .. 3 loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 35)));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (3, 34), 0, Stamp (3, 35), Market.Replay.Allow_Missing),
                  C.Create ("continuous", "UTC", Date (1), Date (3), Spans), Keys, Read'Access);
      end return;
   end Fixture;

   function Shape (Size : Natural) return O.Extents is
   begin
      Monitor.Add (Shapes);
      return [Size];
   end Shape;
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
   package Validation is new V.Holdouts (Sweep);
   package Live is new Validation.Continuous;
   package Walk is new Validation.Walk_Forward;

   --  Retain the public callback values, not a reference to the source.
   package Accounts is new Ada.Containers.Indefinite_Vectors (Positive, P.Account_Snapshot, P."=");
   type Observation is record
      Ordinal, Slot : Positive;
      Entering : Boolean;
      ID : Unbounded_String;
      Totals : P.Boundary;
      State : Live.State;
   end record;
   type Ordinals is array (1 .. 2) of Positive;
   type Observations is array (1 .. 8) of Observation;
   type Batches is array (1 .. 10) of M.Batch;
   type Proposals is array (1 .. 10, 1 .. 2) of Market.Backtest.Intraday.Target_Intent;
   type Log is record
      Calls, Prepared, Created, Visits, Begun, Completed : Natural := 0;
      Steps, Arguments : Ordinals;
      Views : Observations;
      Inputs : Batches;
      Feedback : Accounts.Vector;
      Decisions : Proposals;
      Digest : O.Digest;
   end record;
   Recording : Boolean := False;
   Journal_Log : Log;

   procedure Log_Start is
   begin
      if Recording then
         Journal_Log.Begun := Journal_Log.Begun + 1;
         pragma Assert (Journal_Log.Created = Journal_Log.Begun and
                        Journal_Log.Completed + 1 = Journal_Log.Begun, "start order");
      end if;
   end Log_Start;
   procedure Log_Finish (Outcome : S.Run_Outcome) is
   begin
      if Recording then
         Journal_Log.Completed := Journal_Log.Completed + 1;
         pragma Assert (Outcome = S.Completed and Journal_Log.Calls = 5 * Journal_Log.Completed, "finish order");
      end if;
   end Log_Finish;

   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Rule) is
   begin
      Log_Start;
      Monitor.Add (Starts);
      if Injection = Startup and Monitor.Snapshot (Factories) = 3 then
         raise Program_Error with "secret";
      end if;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Log_Finish (Outcome);
      Monitor.Add (Finishes);
      if Outcome = S.Failed then
         Monitor.Add (Failed);
         if Injection = Processing then
            raise Program_Error with "secret cleanup";
         end if;
      elsif Injection = Completion and Monitor.Snapshot (Factories) = 3 then
         raise Program_Error with "secret";
      end if;
   end Finish;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant String := Clock.Label (15 .. 16);
   begin
      if Recording then
         Journal_Log.Calls := Journal_Log.Calls + 1;
         Journal_Log.Inputs (Journal_Log.Calls) := Batch;
      end if;
      Monitor.Add (Releases);
      if Injection /= Normal and then Monitor.Snapshot (Factories) = 3 then
         if (Injection = Processing and Clock.Stage = Market.Replay.Evaluation) or
           (Injection = History and Clock.Stage = Market.Replay.Warm_Up)
         then
            raise Program_Error with "secret";
         elsif Injection = Warm_Target and Clock.Stage = Market.Replay.Warm_Up then
            S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 0.0);
         elsif Injection = Bad_Target and Clock.Stage = Market.Replay.Evaluation then
            S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 11.0);
         end if;
      end if;
      if Tiny and Clock.Stage = Market.Replay.Evaluation and Minute = "30" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 0.00000001);
      elsif Random_Mode and Self.Active and Clock.Stage = Market.Replay.Evaluation and M.Available (Batch, 1) then
         declare
            Target : constant Integer := Data (Positive'Value (Clock.Day (9 .. 10))).Targets (Positive'Value (Minute));
         begin
            if Target >= 0 then
               S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), S.Quantity (Target));
            end if;
         end;
      elsif not Tiny and not Random_Mode and Self.Active and Clock.Stage = Market.Replay.Evaluation
        and Minute in "30" | "34" and M.Available (Batch, 1)
      then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 10.0 else 0.0));
      end if;
   end On_Release;
   Source : Sweep.Provenance :=
     (To_Unbounded_String ("ownership"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : Objectives (1 .. 1) := [(Final_Equity, Maximize)];
   Rules : Filters := [others => <>];
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      if Mutate then
         Config.Starting_Capital := 1;
         Goals (1).Prefer := Minimize;
         Source := (others => To_Unbounded_String ("changed"));
         Rules (Net_Profit) := (Maximize, (Monetary, 1));
      end if;
      if Injection = Training_Factory or (Injection = Construction and Monitor.Snapshot (Factories) = 3) then
         raise Program_Error with "secret";
      end if;
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   Split : Configuration := (Rolling, 1, 15, 1, 1, 1, 0, 0, Reject);
   function Run (Policy : O.Execution_Policy := O.Sequential;
                 Limits : Live.Ceilings := (others => <>); Size : Natural := 2) return Live.Result is
      Input : constant M.Snapshot := Fixture;
   begin
      return Live.Run_Fixed (Input, Split, Size, Source, Config, 250, Rules, Goals, Create'Access, Limits, Policy);
   end Run;

   procedure Check_Boundary (First, Last : Live.Fold) is
      use type P.Balances;
      Gain : constant Money.Amount := USD (if Account_Mode then 3060 else 1000);
   begin
      pragma Assert (First.Entry_Stats.Final.Equity = USD (10000) and First.Entry_Stats.Releases = 0,
                     "initial prefix");
      pragma Assert (First.Exit_Stats.Net_Profit = Gain and Last.Entry_Stats.Net_Profit = Gain and
                     First.Exit_Stats.Final = Last.Entry_Stats.Final and First.Closing.Equity = USD (10000) + Gain,
                     "boundary profit");
      pragma Assert (First.Exit_Stats.Unresolved = (if Account_Mode then 2 else 1) and
                     Last.Entry_Stats.Unresolved = 0, "boundary pending");
   end Check_Boundary;

   procedure Check_A is
      R : constant Live.Result := Run;
      A : constant Live.Summary := Live.Describe (R);
      First : constant Live.Fold := Live.Fold_At (R, 1);
      Last : constant Live.Fold := Live.Fold_At (R, 2);
      procedure Inspect (Ledger : P.Result) is
      begin
         pragma Assert (P.Valuation_Count (Ledger) = 10 and P.Event_Count (Ledger) = 1, "one journal");
         pragma Assert (P.Event_At (Ledger, 1).Sequence = 3 and P.Event_At (Ledger, 1).Quantity = 10.0,
                        "strict opening");
         pragma Assert (P.Position_At (Ledger, 1).Unresolved.Target = 0.0, "EOF liquidation");
      end Inspect;
      procedure Stream (Bytes : String) is
      begin
         Put (Bytes);
      end Stream;
      procedure Compare (Evidence : Validation.Report) is
      begin
         pragma Assert (Evidence.Selection_ID = Last.Selection_ID, "same training");
         pragma Assert (Evidence.Result.Testing.Report.Final.Equity = USD (10000) and
                        Evidence.Result.Testing.Report.Cash_Deferrals = 3, "independent capital");
      end Compare;
   begin
      Check_Boundary (First, Last);
      pragma Assert (Monitor.Snapshot (Factories) = 6 and Monitor.Snapshot (Finishes) = 6, "no shadow tests");
      pragma Assert (Last.Winner.Result.Starting_Capital = USD (10000), "capital");
      pragma Assert (First.Winner.Ordinal = 1 and Last.Winner.Ordinal = 1, "same winner");
      pragma Assert (First.Closing.Equity = USD (11000) and Last.Opening.Basis = USD (10000)
                     and Last.Incoming (1).Holding.Shares = 10.0, "continuous ownership");
      pragma Assert (First.Outgoing (1).Holding.Unresolved.Target = 0.0 and Live.Cancelled_At (R, 1, 1)
                     and not Last.Incoming (1).Holding.Desired.Present, "retire sale");
      pragma Assert (A.Cancelled = 1 and A.Financial.Buys = 1 and A.Financial.Sells = 0, "no churn");
      pragma Assert (Last.Closing.Cash = 0 and Last.Closing.Equity = USD (12100) and
                     Last.Closing.Realized = 0 and Last.Closing.Unrealized = USD (2100), "final wealth");
      pragma Assert (abs (First.Period_Return.Value - 0.1) < 1.0E-12 and
                     abs (Last.Period_Return.Value - 0.1) < 1.0E-12 and
                     abs (A.Performance.Releases.Total_Return - 0.21) < 1.0E-12, "compounding");
      Live.Visit_Portfolio (R, Inspect'Access);
      declare
         Input : constant M.Snapshot := Fixture;
         Independent : constant Walk.Result := Walk.Run_Fixed
           (Input, Split, 2, Source, Config, 250, Rules, Goals, Create'Access);
      begin
         Walk.Visit (Independent, 2, Compare'Access);
      end;
      for Workers in 1 .. 5 loop
         declare
            Policy : constant O.Execution_Policy := (case Workers is
               when 1 | 2 | 4 => O.Parallel (Workers), when 3 => O.Parallel (32),
               when others => O.Parallel (4, 10));
            Other : constant Live.Result := Run (Policy, Live.Workload (R));
         begin
            pragma Assert (Live.Identity (Other) = Live.Identity (R) and Live.Trace_ID (Other) = Live.Trace_ID (R),
                           "worker equivalence");
         end;
      end loop;
      if Ada.Command_Line.Argument_Count = 1 then
         Live.Write_Trace (R, Stream'Access);
         New_Line;
      end if;
      Put_Line (Split.Kind'Image & " " & Live.Identity (R) & " " & Live.Trace_ID (R));
   end Check_A;
   procedure Case_A is
   begin
      Check_A;
   exception
      when Error : Market.Backtest.Execution_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Error) /= "boundary fold 2", "boundary");
         raise;
   end Case_A;
   type Planner is new P.Account_Strategy with null record;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Start (Self : in out Planner) is
   begin
      Log_Start;
   end Start;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome) is
   begin
      Log_Finish (Outcome);
   end Finish;
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : P.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set) is
      T : constant M.Release := M.Information (Batch);
      package Allocation renames Market.Backtest.Intraday.Allocation;
      procedure Request (Slot : Positive; Shares : S.Target_Quantity) is
      begin
         S.Intraday.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      if Recording then
         Journal_Log.Calls := Journal_Log.Calls + 1;
         Journal_Log.Inputs (Journal_Log.Calls) := Batch;
         Journal_Log.Feedback.Append (Account);
      end if;
      pragma Assert (P.Information (Account) = T, "callback clock");
      if Fail_Feedback and T.Day = Date (3) then
         raise Program_Error with "secret feedback";
      end if;
      if Cold_Start then
         if T.Stage = Market.Replay.Evaluation and T.Label = Stamp (2, 30) then
            Stale_Observed := not P.Mark_At (Account, 1).Present;
         end if;
         return;
      elsif Collision and T.Day = Date (2) then
         return;
      elsif T.Stage = Market.Replay.Warm_Up then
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
         Stale_Observed := P.Mark_At (Account, 1).Stale;
         if not Stale_Observed then
            return;
         end if;
         declare
            Plan : constant Allocation.Allocation_Plan := Allocation.Plan
              (Account, Batch, (6_000, 9_000, 1_000, 10.0), [(2, M.Key_At (Batch, 2), 2.0, 1)]);
         begin
            pragma Assert (Allocation.Instrument_Count (Plan) = 2 and P.Mark_At (Account, 1).Stale,
                           "stale allocation");
            pragma Assert (not P.Cash_Deferred (Account, 2) and not P.Position_At (Account, 2).Desired.Present,
                           "clear refused origin");
         end;
      elsif T.Label = Stamp (3, 31) then
         Request (1, 2.0);
      end if;
   end On_Account_Release;
   function Account_Factory (Item : Positive; Finance : P.Configuration) return P.Account_Strategy'Class is
   begin
      return Self : Planner do
         null;
      end return;
   end Account_Factory;

   procedure Check_B is
      Input : constant M.Snapshot := Fixture;
      R : constant Live.Result := Live.Run_Account
        (Input, Split, 1, Source, (USD (10000), 10.0, (USD (100), 0), 100, P.Cash_Constrained_Next_Eligible_Minute_Open),
         250, Rules, Goals, Account_Factory'Access);
      A : constant Live.Summary := Live.Describe (R);
      First : constant Live.Fold := Live.Fold_At (R, 1);
      Last : constant Live.Fold := Live.Fold_At (R, 2);
      DD : Perf.Drawdown renames A.Performance.Releases.Maximum_Drawdown;
      procedure Inspect (Ledger : P.Result) is
         Curve : constant array (1 .. 10) of Integer :=
           [10000, 9860, 13860, 13060, 13060, 13060, 10660, 10536, 9736, 9936];
         Buy, Refusal, Gap, Sale : P.Opening_Event;
      begin
         for I in Curve'Range loop
            pragma Assert (P.Valuation_At (Ledger, I).Account.Equity = USD (Curve (I)), "valuation" & I'Image);
         end loop;
         pragma Assert (P.Event_Count (Ledger) = 4, "event count");
         Buy := P.Event_At (Ledger, 1);
         Refusal := P.Event_At (Ledger, 2);
         Gap := P.Event_At (Ledger, 3);
         Sale := P.Event_At (Ledger, 4);
         pragma Assert (Buy.Sequence = 3 and Buy.Pending.Origin.Sequence = 1 and Buy.Outcome = P.Filled and
                        Buy.Execution_Price = 10.10 and Buy.Basis_After = USD (4140) and Buy.Cash_After = USD (5860), "buy");
         pragma Assert (Refusal.Sequence = 5 and Refusal.Pending.Origin.Sequence = 3 and Refusal.Slot = 2 and
                        Refusal.Outcome = P.Insufficient_Cash, "refused");
         pragma Assert (Gap.Sequence = 6 and Gap.Outcome = P.Missing_Opening and not Gap.Pending.Present,
                        "retired before gap");
         pragma Assert (Sale.Sequence = 9 and Sale.Pending.Origin.Sequence = 7 and Sale.Outcome = P.Filled and
                        Sale.Execution_Price = 11.88 and Sale.Notional = USD (2376) and Sale.Released_Basis = USD (2070)
                        and Sale.Realized = USD (206), "sale");
         pragma Assert (P.Mark_At (Ledger, 6, 1).Origin.Sequence = 5 and P.Mark_At (Ledger, 6, 1).Price = 18.0,
                        "carried mark");
      end Inspect;
   begin
      Live.Visit_Portfolio (R, Inspect'Access);
      Check_Boundary (First, Last);
      pragma Assert (First.Changes.Net_Profit = USD (3060) and Last.Changes.Net_Profit = USD (-3124), "fold profit");
      pragma Assert (First.Outgoing (2).Deferred and A.Cancelled = 2 and First.Cancelled = 2, "two cancellations");
      pragma Assert (Last.Closing.Cash = USD (8136) and Last.Closing.Basis = USD (2070) and
                     Last.Closing.Unrealized = USD (-270) and Last.Closing.Market_Value = USD (1800) and
                     Last.Outgoing (1).Holding.Shares = 2.0 and Last.Outgoing (2).Holding.Shares = 0.0, "remaining shares");
      pragma Assert (A.Financial.Final.Commissions = USD (200) and A.Financial.Final.Slippage = USD (64) and
                     A.Financial.Cash_Deferrals = 1 and A.Financial.Missing_Openings = 1, "costs and coverage");
      pragma Assert (DD.Peak.Evaluation = 3 and DD.Trough.Evaluation = 9 and
                     abs (DD.Magnitude - 41.24 / 138.60) < 1.0E-12, "cross-fold release drawdown");
      pragma Assert (abs (A.Performance.Sessions.Maximum_Drawdown.Magnitude - 31.24 / 130.60) < 1.0E-12,
                     "session drawdown");
      Put_Line ("account " & Live.Identity (R) & " " & Live.Trace_ID (R));
   end Check_B;
   procedure Case_B is
   begin
      Check_B;
   exception
      when Error : Market.Backtest.Execution_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Error) /= "boundary fold 2", "boundary");
         raise;
   end Case_B;
   procedure Admission is
      Base : constant Live.Result := Run;
      Exact : constant Live.Ceilings := Live.Workload (Base);
      Check : constant Live.Result := Run (O.Parallel (2, 10), Exact);
      procedure Reject_Run (Limits : Live.Ceilings; Policy : O.Execution_Policy := O.Sequential) is
      begin
         Monitor.Reset;
         declare
            R : constant Live.Result := Run (Policy, Limits);
         begin
            raise Program_Error with "missing rejection";
         end;
      exception
         when Market.Validation.Limit_Exceeded | O.Invalid_Execution_Policy =>
            pragma Assert (Monitor.Snapshot (Factories) = 0, "admission before factory");
      end Reject_Run;
      Sink_Error : exception;
      procedure Broken (Bytes : String) is
      begin
         raise Sink_Error;
      end Broken;
      Bytes_Written : Natural := 0;
      procedure Sink (Bytes : String) is
      begin
         Bytes_Written := Bytes_Written + Bytes'Length;
      end Sink;
   begin
      pragma Assert (Live.Identity (Check) = Live.Identity (Base), "exact capacity");
      pragma Assert (Exact.Folds = 2 and Exact.Training = 30 and Exact.Warm_Up = 10 and Exact.Live = 10 and
                     Exact.Records = 25 and Exact.Valuations = 10 and Exact.Slot_Releases = 50, "admission totals");
      for I in 1 .. 13 loop
         declare
            Cap : Live.Ceilings := Exact;
         begin
            case I is
               when 1 => Cap.Folds := Cap.Folds - 1;
               when 2 => Cap.Candidates := Cap.Candidates - 1;
               when 3 => Cap.Training := Cap.Training - 1;
               when 4 => Cap.Warm_Up := Cap.Warm_Up - 1;
               when 5 => Cap.Live := Cap.Live - 1;
               when 6 => Cap.Records := Cap.Records - 1;
               when 7 => Cap.Valuations := Cap.Valuations - 1;
               when 8 => Cap.Slot_Releases := Cap.Slot_Releases - 1;
               when 9 => Cap.Evaluations := Cap.Evaluations - 1;
               when 10 => Cap.Retained_Rows := Cap.Retained_Rows - 1;
               when 11 => Cap.Per_Fold.Evaluations := Cap.Per_Fold.Evaluations - 1;
               when 12 => Cap.Per_Fold.Retained_Rows := Cap.Per_Fold.Retained_Rows - 1;
               when 13 => Cap.Per_Fold.Slot_Releases := Cap.Per_Fold.Slot_Releases - 1;
            end case;
            Reject_Run (Cap);
         end;
      end loop;
      Reject_Run (Exact, O.Parallel (4, 9));
      begin
         Live.Write_Trace (Base, Broken'Access);
         raise Program_Error;
      exception
         when Sink_Error => null;
      end;
      Live.Write_Trace (Base, Sink'Access);
      pragma Assert (Bytes_Written > 100, "trace reuse");
   end Admission;

   procedure Failure_Checks is
   begin
      for Test in Empty .. Completion loop
         Injection := Test;
         Excluded := Test = All_Excluded;
         Monitor.Reset;
         begin
            declare
               R : constant Live.Result := Run
                 (Policy => (if Test = Training_Factory then O.Parallel (2) else O.Sequential),
                  Size => (if Test = Empty then 0 else 2));
            begin
               raise Program_Error with "unexpected success " & Test'Image;
            end;
         exception
            when Live.Selection_Failure =>
               pragma Assert (Test in Empty | All_Excluded, "selection category");
            when Error : Market.Backtest.Execution_Failure =>
               declare
                  Text : constant String := Ada.Exceptions.Exception_Message (Error);
               begin
                  pragma Assert (Ada.Strings.Fixed.Index (Text, "secret") = 0, "redacted failure");
                  pragma Assert (Monitor.Snapshot (Finishes) = Monitor.Snapshot (Starts), "finish exactly once");
                  if Test = Processing then
                     pragma Assert (Text = "fold 1 EVALUATION", "preserve failure");
                  end if;
                  if Test in Startup .. Bad_Target then
                     pragma Assert (Monitor.Snapshot (Failed) = 1, "failed cleanup");
                  end if;
               end;
         end;
         Excluded := False;
         Injection := Normal;
         declare
            R : constant Live.Result := Run (O.Parallel (2));
         begin
            pragma Assert (Live.Count (R) = 2, "recovery");
         end;
      end loop;
   end Failure_Checks;

   procedure Direct (Aware : Boolean) is
      use type M.Batch, P.Account_Snapshot, P.Balances, Live.State, Market.Backtest.Intraday.Target_Intent;
      Width : constant Positive := (if Aware then 2 else 1);
      Terms : constant P.Configuration := (if Aware then
        (USD (10000), 10.0, (USD (100), 0), 100, P.Cash_Constrained_Next_Eligible_Minute_Open) else Config);
      Plan : constant P.Segments := [(6, 6, 10), (11, 11, 15)];
      Reference : Log;
      J : Log renames Journal_Log;
      procedure Prepare (Ordinal : Positive) is
      begin
         J.Prepared := J.Prepared + 1;
         J.Steps (J.Prepared) := Ordinal;
      end Prepare;
      procedure Record_Factory (Ordinal : Positive) is
      begin
         J.Created := J.Created + 1;
         J.Arguments (J.Created) := Ordinal;
         pragma Assert (J.Visits = (Ordinal * 2 - 1) * Width and J.Calls = 5 * (Ordinal - 1), "factory order");
      end Record_Factory;
      function Fixed (Ordinal : Positive) return S.Intraday.Strategy'Class is
      begin
         Record_Factory (Ordinal);
         return Create (1, Terms);
      end Fixed;
      function Feedback (Ordinal : Positive) return P.Account_Strategy'Class is
      begin
         Record_Factory (Ordinal);
         return Account_Factory (1, Terms);
      end Feedback;
      procedure Inspect (Ordinal, Slot : Positive; Entering : Boolean; Replay_ID : String; Totals : P.Boundary;
                         Holding : P.Position; Mark : P.Closing_Mark; Deferred : Boolean) is
         Gain : constant Money.Amount := USD (if Aware then 3060 else 1000);
         State : constant Live.State := (Holding, Mark, Deferred);
      begin
         J.Visits := J.Visits + 1;
         J.Views (J.Visits) := (Ordinal, Slot, Entering, To_Unbounded_String (Replay_ID), Totals, State);
         pragma Assert (J.Completed = (if Entering then Ordinal - 1 else Ordinal), "inspection order");
         pragma Assert (Replay_ID'Length = (if Entering then 0 else 64), "exit digest only");
         pragma Assert (J.Calls = Totals.Releases and Totals.Expected = Width * J.Calls and
                        Totals.Present + Totals.Missing_Openings = Totals.Expected, "prefix coverage");
         if J.Calls = 0 then
            pragma Assert (Totals.Final.Equity = USD (10000) and Totals.Net_Profit = 0 and
                           Totals.Unresolved = 0 and not Mark.Present, "initial ledger");
         elsif J.Calls = 5 then
            pragma Assert (Totals.Final.Equity = USD (10000) + Gain and Totals.Net_Profit = Gain and
                           Totals.Present = 5 * Width, "direct profit");
            if Entering then
               declare
                  Prior : Observation renames J.Views (Width + Slot);
                  Expected : Live.State := Prior.State;
               begin
                  Expected.Holding.Desired := (Present => False);
                  Expected.Holding.Unresolved := (Present => False);
                  Expected.Deferred := False;
                  pragma Assert (Totals.Unresolved = 0 and State = Expected and Totals.Final = Prior.Totals.Final,
                                 "retired ledger");
               end;
            else
               pragma Assert (Totals.Unresolved = Width and then Holding.Unresolved.Present and then
                              Holding.Unresolved.Target = (if Slot = 1 then 0.0 else 1.0) and then
                              Deferred = (Slot = 2), "direct pending");
            end if;
         end if;
      end Inspect;
      procedure Exercise is
         Input : constant M.Snapshot := Fixture;
         Result : constant P.Result := P.Run_Segmented
           (Input, Plan, Terms, Prepare'Access, (if Aware then null else Fixed'Access),
            (if Aware then Feedback'Access else null), Inspect'Access);
         Final : constant P.Statistics := P.Summary (Result);
         Last : Observation renames J.Views (4 * Width);
         Start_Change : constant Positive := (if Change in Last_Close | Last_Gap then 10 else 8);
      begin
         J.Digest := P.Replay_Digest (Result);
         pragma Assert (J.Created = 2 and J.Prepared = 2 and J.Visits = 4 * Width and J.Calls = 10 and
                        J.Arguments = [1, 2] and J.Steps = [1, 2] and
                        Natural (J.Feedback.Length) = (if Aware then 10 else 0), "direct callbacks");
         pragma Assert (Last.Totals.Unresolved = Final.Unresolved and Final.Net_Profit = Last.Totals.Net_Profit and
                        Last.Totals.Present = Final.Coverage.Present and Final.Coverage.Expected = 10 * Width and
                        Final.Coverage.Missing = (if Aware then 1 else 0) + (if Change in Last_Gap | Later_Gap then 1 else 0),
                        "EOF totals");
         for I in J.Inputs'Range loop
            for K in 1 .. Width loop
               J.Decisions (I, K) := P.Decision_At (Result, I, K);
            end loop;
         end loop;
         if Change = Baseline then
            Reference := J;
         else
            pragma Assert (Reference.Arguments = J.Arguments and Reference.Steps = J.Steps and
                           Reference.Views (1 .. 3 * Width) = J.Views (1 .. 3 * Width), "prefix inspections");
            for I in 1 .. Start_Change - 1 loop
               pragma Assert (Reference.Inputs (I) = J.Inputs (I) and then
                              (not Aware or else Reference.Feedback (I) = J.Feedback (I)) and then
                              (for all K in 1 .. Width => Reference.Decisions (I, K) = J.Decisions (I, K)),
                              "callback prefix");
            end loop;
            pragma Assert (J.Inputs (Start_Change) /= Reference.Inputs (Start_Change) and then
                           (not Aware or else J.Feedback (Start_Change) /= Reference.Feedback (Start_Change)) and then
                           J.Digest /= Reference.Digest and then Last.ID /= Reference.Views (4 * Width).ID,
                           "completed evidence");
         end if;
      end Exercise;
   begin
      Account_Mode := Aware;
      Recording := True;
      for Variant in Variation loop
         Change := Variant;
         J.Calls := 0;
         J.Prepared := 0;
         J.Begun := 0;
         J.Completed := 0;
         J.Created := 0;
         J.Visits := 0;
         J.Feedback.Clear;
         Exercise;
      end loop;
      Change := Baseline;
      Recording := False;
      Account_Mode := False;
   end Direct;

   procedure Transition (Lag : Natural; Initial_Gap, Live_Gap : Boolean) is
      First_Open : constant String := (if Initial_Gap then "T00:01:00Z" else "T00:00:00Z");
      Next_Open : constant String := (if Live_Gap then "T00:01:00Z" else "T00:00:00Z");
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      procedure Empty_Read
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is null;
   begin
      Spans.Append (C.Interval'(Date (1), Date (1) & "T23:58:00Z", Date (2) & "T00:00:00Z"));
      Spans.Append (C.Interval'(Date (2), Date (2) & First_Open, Date (2) & (if Initial_Gap then "T00:02:00Z" else "T00:01:00Z")));
      Spans.Append (C.Interval'(Date (2), Date (2) & "T23:59:00Z", Date (3) & "T00:00:00Z"));
      Spans.Append (C.Interval'(Date (3), Date (3) & Next_Open, Date (3) & (if Live_Gap then "T00:02:00Z" else "T00:01:00Z")));
      M.Admit (Input, (Date (1) & "T23:58:00Z", Date (1) & "T23:58:00Z", Date (3) & Next_Open,
                       Lag, Date (3) & "T00:03:00Z", Market.Replay.Allow_Missing),
               C.Create ("ties", "UTC", Date (1), Date (3), Spans), [Key ("A")], Empty_Read'Access);
      for Kind in Fixed_Holdout .. Rolling loop
         Monitor.Reset;
         declare
            Valid : constant Boolean := (Lag = 0 or Initial_Gap) and (Kind = Fixed_Holdout or Live_Gap);
         begin
            declare
               R : constant Live.Result := Live.Run_Fixed
                 (Input, (Kind, 2, 5, 1, 1, (if Kind = Fixed_Holdout then Session_Length'Last else 1), 0, 0, Reject),
                  1, Source, Config, 250, Rules, Goals, Create'Access);
            begin
               pragma Assert (Valid and Live.Workload (R).Live = (if Kind = Fixed_Holdout then 2 else 3)
                              and Monitor.Snapshot (Factories) > 0, "admitted transition");
            end;
         exception
            when Market.Validation.Invalid_Plan =>
               pragma Assert (not Valid and Monitor.Snapshot (Factories) = 0, "unexpected transition rejection");
         end;
      end loop;
   end Transition;

   procedure Ranking_Checks is
      Input : constant M.Snapshot := Fixture;
      procedure Reject_Ranking (Criteria : Filters; By : Objectives) is
      begin
         Monitor.Reset;
         declare
            R : constant Live.Result := Live.Run_Fixed
              (Input, Split, 2, Source, Config, 250, Criteria, By, Create'Access);
         begin
            raise Program_Error with "invalid ranking accepted";
         end;
      exception
         when O.Intraday_Analysis.Invalid_Configuration =>
            pragma Assert (Monitor.Snapshot (Factories) = 0 and Monitor.Snapshot (Built) = 0, "ranking admission");
      end Reject_Ranking;
      Invalid : Filters := Rules;
   begin
      Reject_Ranking (Rules, []);
      Reject_Ranking (Rules, [Goals (1), Goals (1)]);
      Invalid (Final_Equity) := (Maximize, (Counter, 1));
      Reject_Ranking (Invalid, Goals);
   end Ranking_Checks;

   procedure Isolation is
      use type Live.Fold;
      Original : constant Live.Result := Run;
      Finance : constant P.Configuration := Config;
      Provenance : constant Sweep.Provenance := Source;
   begin
      Mutate := True;
      declare
         Changed : constant Live.Result := Run;
      begin
         pragma Assert (Live.Identity (Original) = Live.Identity (Changed), "captured common settings");
      end;
      Config := Finance;
      Goals (1).Prefer := Maximize;
      Source := Provenance;
      Rules := [others => <>];
      Mutate := False;
      Perturb := True;
      declare
         Changed : constant Live.Result := Run;
      begin
         pragma Assert (Live.Identity (Original) /= Live.Identity (Changed), "bind future");
         for I in 1 .. 2 loop
            pragma Assert (Live.Fold_At (Original, I).Selection_ID = Live.Fold_At (Changed, I).Selection_ID,
                           "training locality");
         end loop;
         pragma Assert (Live.Fold_At (Original, 1) = Live.Fold_At (Changed, 1), "fold locality");
      end;
      Perturb := False;
      --  The rolling second training day now loses; cash is below the
      --  positive profit floor too. There must be no fallback to fold one.
      Split.Kind := Rolling;
      Rules (Net_Profit) := (Maximize, (Monetary, 1));
      Late_Loss := True;
      begin
         declare
            R : constant Live.Result := Run;
         begin
            raise Program_Error;
         end;
      exception
         when Error : Live.Selection_Failure =>
            pragma Assert (Ada.Exceptions.Exception_Message (Error) =
              "no-eligible fold 2 training 6 .. 10 raw 2 excluded 0", "later selection failure");
      end;
      Split.Kind := Expanding;
      Late_Loss := False;
      Rules := [others => <>];
      --  One tick buys one share quantum at $1. A one-tick close rounds
      --  its market value to zero. The next day's $1 close restores it.
      Tiny := True;
      Config.Starting_Capital := 1;
      declare
         R : constant Live.Result := Run (Size => 1);
         Stats : constant Live.Summary := Live.Describe (R);
      begin
         pragma Assert (Live.Fold_At (R, 2).Opening.Equity = 0 and Stats.Financial.Final.Equity = 1 and
                        Stats.Return_Coverage = 1 and not Live.Fold_At (R, 2).Period_Return.Available,
                        "zero denominator recovery");
      end;
      Tiny := False;
      Config := Finance;
   end Isolation;

   procedure Generated is
      function Read_Int return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Read_Int;
      Kind : constant Market.Validation.Windows.Mode := Market.Validation.Windows.Mode'Val (Read_Int);
      Training : constant Session_Length := Session_Length (Read_Int);
      Testing : constant Session_Length := Session_Length (Read_Int);
      Step : constant Session_Length := Session_Length (Read_Int);
      Warm : constant Session_Count := Session_Count (Read_Int);
      Policy : constant Incomplete_Policy := Incomplete_Policy'Val (Read_Int);
      Lag : constant Natural := Read_Int;
      Fee : constant Natural := Read_Int;
      Slip : constant Natural := Read_Int;
      Minimum : constant Integer := Read_Int;
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      Length : Natural := 0;
      procedure Emit (Value : Money.Amount) is
      begin
         Put (" " & Value'Image);
      end Emit;
      Live_Index : array (1 .. 48) of Positive;
      procedure Journal (Ledger : P.Result) is
      begin
         for I in 1 .. P.Valuation_Count (Ledger) loop
            declare
               X : constant P.Balances := P.Valuation_At (Ledger, I).Account;
               Mark : constant P.Closing_Mark := P.Mark_At (Ledger, I, 1);
            begin
               Put (Live_Index (I)'Image);
               Emit (X.Cash);
               Emit (X.Basis);
               Emit (X.Realized);
               Emit (X.Unrealized);
               Emit (X.Equity);
               Emit (X.Commissions);
               Emit (X.Slippage);
               Emit (X.Buy_Notional);
               Emit (X.Sell_Notional);
               Emit (if Mark.Present then Money.Amount (Mark.Origin.Sequence) else 0);
            end;
         end loop;
         Put (P.Event_Count (Ledger)'Image);
         for I in 1 .. P.Event_Count (Ledger) loop
            declare
               E : constant P.Opening_Event := P.Event_At (Ledger, I);
            begin
               Put (E.Sequence'Image & P.Disposition'Pos (E.Outcome)'Image & Integer (E.After)'Image);
               Emit (if E.Pending.Present then Money.Amount (E.Pending.Origin.Sequence) else 0);
            end;
         end loop;
      end Journal;
   begin
      for D in Data'Range loop
         Data (D).Length := Read_Int;
         Length := Length + Data (D).Length;
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 30 + Data (D).Length)));
         for I in 30 .. 29 + Data (D).Length loop
            Data (D).Prices (I) := Read_Int;
            Data (D).Targets (I) := Read_Int;
         end loop;
      end loop;
      M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (6, 29 + Data (6).Length), Lag,
                       Stamp (6, 55), Market.Replay.Allow_Missing),
               C.Create ("generated", "UTC", Date (1), Date (6), Spans), [Key ("A")], Read'Access);
      Split := (Kind, 1, Length, Training, Testing, Step, 0, Warm, Policy);
      Config.Commission.Fixed := USD (Fee);
      Config.Slippage := Slip;
      Rules (Net_Profit) := (Maximize, (Monetary, Exact_Money (Minimum) * Money.Scale));
      declare
         R : constant Live.Result := Live.Run_Fixed (Input, Split, 2, Source, Config, 250, Rules, Goals, Create'Access);
         Stats : constant Live.Summary := Live.Describe (R);
      begin
         Put (Live.Count (R)'Image & Stats.Parameter_Changes'Image & Stats.Cancelled'Image);
         Emit (Stats.Financial.Net_Profit);
         for I in 1 .. Live.Count (R) loop
            declare
               F : constant Live.Fold := Live.Fold_At (R, I);
               W : V.Window renames F.Geometry.Bounds;
               X : Live.State renames F.Outgoing (1);
            begin
               Put (F.Geometry.First'Image & W.Training_Last'Image & W.Replay_First'Image & W.Holdout_First'Image &
                    W.Holdout_Last'Image & F.Winner.Ordinal'Image & Integer (X.Holding.Shares)'Image);
               Emit (F.Winner.Result.Report.Net_Profit);
               Emit (F.Changes.Net_Profit);
               Emit (if X.Holding.Unresolved.Present then Money.Amount (X.Holding.Unresolved.Origin.Sequence) else 0);
               Put (Boolean'Pos (X.Deferred)'Image);
            end;
         end loop;
         for I in 1 .. Live.Workload (R).Valuations loop
            Live_Index (I) := Live.Fold_Of (R, I);
         end loop;
         Live.Visit_Portfolio (R, Journal'Access);
         Put_Line (" " & Stats.Performance.Releases.Maximum_Drawdown.Magnitude'Image &
                   " " & Stats.Performance.Sessions.Maximum_Drawdown.Magnitude'Image);
      end;
   exception
      when Market.Validation.Invalid_Plan => Put_Line ("invalid");
      when Live.Selection_Failure => Put_Line ("selection");
   end Generated;
begin
   for Kind in Rolling .. Expanding loop
      Split.Kind := Kind;
      Monitor.Reset;
      Case_A;
   end loop;
   Isolation;
   Transition (0, False, False); --  initial equality, live equality
   Transition (1, False, True);  --  initial overlap
   Transition (1, True, False);  --  valid initial, live overlap
   Transition (1, True, True);   --  both strictly separated
   Ranking_Checks;
   Split.Warm_Up := 1;
   Admission;
   Failure_Checks;
   Split.Warm_Up := 0;
   Split.Kind := Rolling;
   Account_Mode := True;
   Fail_Feedback := True;
   begin
      Case_B;
      raise Program_Error;
   exception
      when Error : Market.Backtest.Execution_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Error) = "fold 2 FEEDBACK", "feedback failure");
   end;
   Fail_Feedback := False;
   Case_B;
   Split.Warm_Up := 1;
   Case_B;
   Collision := True;
   Split.Warm_Up := 0;
   declare
      Input : constant M.Snapshot := Fixture;
      R : constant Live.Result := Live.Run_Account
        (Input, Split, 1, Source, Config, 250, Rules, Goals, Account_Factory'Access);
   begin
      pragma Assert (Stale_Observed, "collision freshness");
      pragma Assert (Live.Fold_At (R, 2).Incoming (1).Mark.Origin.Sequence = 1, "local sequence collision");
   end;
   Collision := False;
   Cold_Start := True;
   Stale_Observed := False;
   declare
      Input : constant M.Snapshot := Fixture;
      R : constant Live.Result := Live.Run_Account
        (Input, (Fixed_Holdout, 1, 15, 1, 1, 1, 0, 1, Reject), 1, Source, Config, 250,
         Rules, Goals, Account_Factory'Access);
   begin
      pragma Assert (Stale_Observed, "no warm mark import");
   end;
   Cold_Start := False;
   Direct (False);
   Direct (True);
   Random_Mode := True;
   while not End_Of_File loop
      Generated;
      Skip_Line;
   end loop;
end Test_Minute_Continuous;

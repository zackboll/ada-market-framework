--  SPDX-License-Identifier: Apache-2.0
--  Run test_validation_minute without arguments (two marks), or with
--  benchmark for 200. Synthetic Case A/B from docs/intraday-validation.md.
--  Exit zero on parity; failures propagate.
with Market.Validation.Intraday.Holdouts;
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Money;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Validation_Minute is
   package V renames Market.Validation.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package IA renames O.Intraday_Analysis;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Perf renames Market.Backtest.Intraday.Performance;
   package Money renames Market.Backtest.Money;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   use IA;
   use type S.Run_Outcome, Money.Amount, Perf.Ratio, Market.Replay.Phase;
   Tomorrow : constant String := "2024-01-04";
   Mark : Market.Bars.Price := 8.0;
   Factory_Failure : exception;
   type Scenario is (Normal, Missing_End, Exclude_All, Late_Order, Bad_Warm, Bad_Callback, Change_Inputs);
   Mode : Scenario := Normal;
   Callback_Error : exception;
   Mutable_Rules : Filters := [others => <>];
   Mutable_Goals : Objectives := [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)];
   Mutable_Config : P.Configuration;
   Mutable_Policy : O.Execution_Policy := O.Sequential;
   Fail_Test : Boolean := False;
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));


   type Event is (Factories, Starts, Releases, Finishes, Failures, Built, Encoded, Admitted, Shapes, Fields, Reads);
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

   procedure Read_A
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (29 .. 35) of Market.Bars.Price;
      Opens : constant Prices := [10.0, 10.0, 1.0, 11.0, 0.0, 10.0, 9.0];
      Closes : constant Prices := [10.0, 10.0, 10.0, 11.0, 0.0, 12.0, 13.0];
      use Market.Bars;
      Sent : Natural := 0;
   begin
      Monitor.Add (Reads);
      if First (1 .. 10) = Tomorrow then
         for I in 29 .. 35 loop
            declare
               Label : constant Market.Collection.Timestamp := Tomorrow & Stamp (I) (11 .. 20);
               Close : constant Price := (if I = 35 then Mark else 9.0);
            begin
               if Label >= First and then Label <= Last and then not (Mode = Missing_End and I = 35) then
                  Visit (Series, Create ("A", Label, 9.0, 30.0, 1.0, Close, 1.0,
                         Series.Provider, Series.Feed, Series.Adjustment));
                  Sent := Sent + 1;
                  exit when Sent = Limit;
               end if;
            end;
         end loop;
         return;
      end if;
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               Q : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      Q, Price'Max (Q, Closes (I)), Price'Min (Q, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read_A;

   type Choice is record
      Shares, Signal : Positive;
   end record;
   type Sizes is array (Integer range <>) of Positive;
   function Shape (Values : Sizes) return O.Extents is
   begin
      Monitor.Add (Shapes);
      if Mode = Change_Inputs then
         Mutable_Config.Starting_Capital := Money.Scale;
         Mutable_Rules (CAGR) := (Maximize, (Approximate, 0.0));
         Mutable_Goals (1).Prefer := Minimize;
         Mutable_Policy := O.Parallel (2);
      end if;
      return [4 => Values'Length, 5 => 2];
   end Shape;
   function Field (Values : Sizes; Axis : Positive; Index : Natural) return String is
   begin
      Monitor.Add (Fields);
      return (if Index = 0 then (if Axis = 1 then "shares" else "signal")
              elsif Axis = 1 then Values (Values'First + Index - 1)'Image else Index'Image);
   end Field;
   function Build (Values : Sizes; Indices : O.Coordinates) return Choice is
   begin
      Monitor.Add (Built);
      return (Values (Values'First + Indices (1) - 1), Indices (2));
   end Build;
   function Encode (Item : Choice) return String is
   begin
      Monitor.Add (Encoded);
      return Item.Shares'Image & Item.Signal'Image;
   end Encode;
   function Admit (Item : Choice; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      Monitor.Add (Admitted);
      return Mode /= Exclude_All and Item /= (3, 2);
   end Admit;
   package Sweep is new O.Intraday_Sweeps (Choice, Sizes, Shape, Field, Build, Encode, Admit);
   package Fixed is new V.Holdouts (Sweep);

   type Rule is limited new S.Intraday.Strategy with record
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);

   overriding procedure Start (Self : in out Rule) is
   begin
      Monitor.Add (Starts);
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      Monitor.Add (Finishes);
      if Outcome = S.Failed then
         Monitor.Add (Failures);
      end if;
   end Finish;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
   begin
      Monitor.Add (Releases);
      if Mode = Bad_Callback and then M.Information (Batch).Day = Tomorrow then
         pragma Assert (Self.Pick = (10, 2));
         raise Callback_Error;
      elsif Mode = Bad_Warm and then Monitor.Snapshot (Factories) = 6 then
         pragma Assert (M.Information (Batch).Stage = Market.Replay.Warm_Up);
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 1.0);
      elsif Mode = Late_Order then
         if M.Information (Batch).Sequence = 7 and then M.Information (Batch).Day = Day then
            S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 1.0);
         end if;
      elsif M.Information (Batch).Sequence = Self.Pick.Signal + 1 and then
        M.Information (Batch).Stage = Market.Replay.Evaluation
      then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), S.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;
   function Create (Item : Choice; Finance : P.Configuration) return S.Intraday.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Monitor.Add (Factories);
      if Fail_Test and then Monitor.Snapshot (Factories) = 6 then
         raise Factory_Failure;
      end if;
      return R : Rule do
         R.Pick := Item;
      end return;
   end Create;

   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Values_A : constant Sizes (-2 .. 0) := [3, 6, 10];
   --  Case B: the OPTIMIZATION-004/005 account-aware allocation fixture
   --  (optimization/tests/test_sweep_allocation.adb), unchanged.
   package X renames P;
   package A renames Market.Backtest.Intraday.Allocation;

   procedure Read_B
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      type Prices is array (30 .. 39) of Market.Bars.Price;
      Opens : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 10.0, 0.0, 10.0, 10.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 0.0, 22.0, 22.0]);
      Closes : constant Prices :=
        (if Series.Symbol = "A" then [10.0, 11.0, 0.0, 12.0, 13.0, 12.0, 12.0, 13.0, 13.0, 13.0]
         else [20.0, 20.0, 21.0, 21.0, 22.0, 19.0, 18.0, 0.0, 22.0, 22.0]);
      use Market.Bars;
      Sent : Natural := 0;
   begin
      Monitor.Add (Reads);
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then First (11 .. 20) <= Stamp (I) (11 .. 20)
           and then Stamp (I) (11 .. 20) <= Last (11 .. 20)
         then
            Visit (Series, Market.Bars.Create (To_String (Series.Symbol), First (1 .. 10) & Stamp (I) (11 .. 20),
                   Opens (I), 30.0, 1.0, Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read_B;

   type Planner is new X.Account_Strategy with record
      First_Rank : A.Priority;
   end record;
   overriding procedure Start (Self : in out Planner);
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set);

   overriding procedure Start (Self : in out Planner) is
   begin
      Monitor.Add (Starts);
   end Start;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome) is
   begin
      Monitor.Add (Finishes);
   end Finish;
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set)
   is
      Limits : constant A.Configuration := (6_000, 9_000, 1_000, 10.0);
      State : constant A.Assessment := A.Assess (Account, Limits);
      B : constant A.Position_Risk := A.Risk_At (State, 2);
      procedure Consider (Requests : A.Request_List) is
         Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests);
      begin
         for J in 1 .. A.Instrument_Count (Plan) loop
            declare
               Row : constant A.Allocation_Row := A.Allocation_At (Plan, J);
            begin
               if Row.Publish.Present then
                  S.Intraday.Set_Target (Decisions, J, Row.Original.Mark.Key, Row.Publish.Shares);
               end if;
            end;
         end loop;
      end Consider;
      use type S.Quantity;
   begin
      Monitor.Add (Releases);
      if M.Information (Batch).Sequence = 1 then
         declare
            use type P.Balances;
         begin
            pragma Assert (P.Balances_Of (Account) = (Cash | Equity => 100 * Money.Scale, others => <>));
            for J in 1 .. 2 loop
               pragma Assert (P.Position_At (Account, J).Shares = 0.0 and
                              not P.Position_At (Account, J).Unresolved.Present);
               pragma Assert (P.Mark_At (Account, J).Present and then
                              P.Mark_At (Account, J).Origin.Label = M.Information (Batch).Label);
            end loop;
         end;
      end if;
      case A.Information (State).Sequence is
         when 2 => Consider ([(1, M.Key_At (Batch, 1), 6.0, Self.First_Rank), (2, B.Mark.Key, 3.0, 1)]);
         when 3 =>
            if B.Pending_Buy > 0.0 and then B.Cash_Deferred then
               Consider ([(2, B.Mark.Key, 2.0, 1)]);
            end if;
         when others => null;
      end case;
   end On_Account_Release;

   pragma Warnings (Off, "formal parameter * is not referenced");
   function Shape_B (Count : Positive) return O.Extents is ([Count]);
   function Field_B (Count, Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "priority" else Integer'Image (3 - Index));
   function Build_B (Count : Positive; Indices : O.Coordinates) return Positive is (3 - Indices (1));
   function Encode_B (Rank : Positive) return String is (Rank'Image);
   function Admit_B (Rank : Positive; Settings : X.Configuration) return Boolean is (True);
   pragma Warnings (On, "formal parameter * is not referenced");
   package Grid_B is new O.Intraday_Sweeps (Positive, Positive, Shape_B, Field_B, Build_B, Encode_B, Admit_B);
   package Account is new V.Holdouts (Grid_B);
   function Create_B (Rank : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Monitor.Add (Factories);
      return Self : Planner do
         Self.First_Rank := Rank;
      end return;
   end Create_B;

   Both : constant Objectives := [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)];
   Plain : constant Filters := [others => <>];
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2"));
   function Next (I : Positive) return Market.Collection.Timestamp is (Tomorrow & Stamp (I) (11 .. 20));
   function Fixture (Multi : Boolean := False) return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for K in 1 .. 2 loop
         declare
            D : constant String := (if K = 1 then Day else Tomorrow);
         begin
            Spans.Append (C.Interval'(D, D & Stamp (if Multi then 30 else 29) (11 .. 20),
                                  D & Stamp (if Multi then 40 else 36) (11 .. 20)));
         end;
      end loop;
      return Input : M.Snapshot do
         if Multi then
            M.Admit (Input, (Stamp (30), Stamp (31), Next (39), 60, Next (41), Market.Replay.Allow_Missing),
                     C.Create ("demo", "UTC", Day, Tomorrow, Spans), [Key ("B"), Key ("A")], Read_B'Access);
         else
            M.Admit (Input, (Stamp (29), Stamp (30), Next (35), 0, Next (36), Market.Replay.Allow_Missing),
                     C.Create ("demo", "UTC", Day, Tomorrow, Spans), [Key ("A")], Read_A'Access);
         end if;
      end return;
   end Fixture;

   function Run (Policy : O.Execution_Policy; Price : Market.Bars.Price;
                 Rules : Filters := Plain; By : Objectives := Both;
                 Cap : V.Budget := (7, 7, 49)) return Fixed.Report is
   begin
      Mark := Price;
      Monitor.Reset;
      declare
         Input : constant M.Snapshot := Fixture;
      begin
         return R : constant Fixed.Report := Fixed.Run_Fixed
           (Input, (1, 0, 0, 1), Values_A, Source, Config, 250, Rules, By, Create'Access, Cap, Policy)
         do
            declare
               N : constant Positive := (if R.Result.Eligible then 6 else 5);
               T : constant Counts := Monitor.Snapshot;
            begin
               pragma Assert (T (Factories) = N and T (Starts) = N and T (Finishes) = N
                              and T (Releases) = N * 7 and T (Built) = 6 and T (Admitted) = 6);
            end;
         end return;
      end;
   end Run;

   type Order is array (Positive range <>) of Positive;
   procedure Expect (Item : Selection; Expected : Order) is
   begin
      pragma Assert (Count (Item) = Expected'Length);
      pragma Assert (for all I in Expected'Range => Ordinal_At (Item, I) = Expected (I));
   end Expect;

   Ranked_Equity, Equal_Equity : Exact_Money;
   Account_Reference : Account.Report;
   Reference : constant Fixed.Report := Run (O.Sequential, 8.0);
   procedure Check (Policy : O.Execution_Policy; Workers, Multi : Natural) is
      Low : constant Fixed.Report := Run (Policy, 8.0);
      High : constant Fixed.Report := Run (Policy, 12.0);
      use type Sweep.Outcome, Sweep.Candidate, V.Window;
   begin
      pragma Assert (Low.Workers = Workers and High.Workers = Workers);
      pragma Assert (Low.Bounds = (2, 7, 8, 8, 14));
      pragma Assert (Low.Validation_ID = Reference.Validation_ID and Low.Result.Testing = Reference.Result.Testing);
      pragma Assert (High.Validation_ID /= Low.Validation_ID and High.Selection_ID = Reference.Selection_ID);
      pragma Assert (High.Ranking = Reference.Ranking and Low.Ranking = Reference.Ranking);
      pragma Assert (Low.Result.Winner = High.Result.Winner and High.Result.Winner = Reference.Result.Winner);
      pragma Assert (High.Result.Winner.Settings = (10, 2));
      pragma Assert (Low.Result.Testing.Report.Final.Equity = Money.Parse ("89") and
                     High.Result.Testing.Report.Final.Equity = Money.Parse ("129"));
      pragma Assert (Low.Result.Testing.Report.Final.Cash = Money.Parse ("9") and
                     Low.Result.Testing.Report.Buys = 1 and Low.Result.Testing.Report.Final.Commissions = Money.Scale);
      Monitor.Reset;
      declare
         Input : constant M.Snapshot := Fixture (True);
         R : constant Account.Report := Account.Run_Account
           (Input, (1, 0, 0, 1), 2, (To_Unbounded_String ("planner"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
            Config, 250, Plain, Both, Create_B'Access, (3, 3, 60), Policy);
      begin
         Expect (R.Ranking, [2, 1]);
         if Multi = 0 then
            Account_Reference := R;
         else
            declare
               use type Account.Evaluation;
            begin
               pragma Assert (R.Result = Account_Reference.Result and R.Ranking = Account_Reference.Ranking);
               pragma Assert (R.Selection_ID = Account_Reference.Selection_ID and
                              R.Validation_ID = Account_Reference.Validation_ID);
            end;
         end if;
         Ranked_Equity := Value_At (R.Ranking, 1, Final_Equity).Amount;
         Equal_Equity := Exact_Money (R.Result.Testing.Report.Final.Equity);
         pragma Assert (R.Workers = Multi and R.Result.Winner.Settings = 1);
         pragma Assert (Value_At (R.Ranking, 1, Final_Equity).Amount = 11_163_636_362);
         pragma Assert (Value_At (R.Ranking, 2, Final_Equity).Amount = 11_716_363_635);
         pragma Assert (R.Result.Testing.Report.Final.Equity = Money.Parse ("117.16363635"));
         pragma Assert (R.Result.Testing.Report.Final.Cash = Money.Parse ("15.45454550") and
                        R.Result.Testing.Report.Buys = 2);
         pragma Assert (Monitor.Snapshot (Factories) = 3 and Monitor.Snapshot (Releases) = 30);
      end;
   end Check;

   procedure Pairs is
      High : constant Fixed.Report := Run (O.Sequential, 12.0);
      None : constant Fixed.Report := Run (O.Sequential, 8.0, By => [(CAGR, Maximize)]);
      Before : constant Counts := Monitor.Snapshot;
      Low : constant Fixed.Comparison := Fixed.Compare (Reference);
      Up : constant Fixed.Comparison := Fixed.Compare (High);
      Empty : constant Fixed.Comparison := Fixed.Compare (None);
      use type Fixed.Comparison;
   begin
      pragma Assert (Low.Available and Low.Raw = 6 and Low.Completed = 5 and Low.Excluded = 1 and Low.Eligible = 5);
      pragma Assert (Low.Training_ID = Up.Training_ID and Low.Testing_ID /= Up.Testing_ID);
      pragma Assert (Low.Training_ID = Provenance_Of (Reference.Ranking).Replay_ID and
                     Low.Testing_ID = Reference.Result.Testing.Performance.Replay_Digest);
      pragma Assert (Low.Training_Profit = 3_900_000_000 and Low.Testing_Profit = -1_100_000_000 and
                     Low.Profit_Difference = 5_000_000_000 and Up.Training_Profit = Low.Training_Profit and
                     Up.Testing_Profit = 2_900_000_000 and Up.Profit_Difference = 1_000_000_000);
      pragma Assert (abs (Low.Returns.Training - 0.39) < 1.0E-15 and abs (Low.Returns.Testing + 0.11) < 1.0E-15);
      pragma Assert (abs (Low.Returns.Difference - 0.50) < 1.0E-15 and abs (Up.Returns.Difference - 0.10) < 1.0E-15);
      pragma Assert (Low.Release_Drawdown.Training = Value_At (Reference.Ranking, 6, Release_Maximum_Drawdown).Value
                     and Low.Session_Drawdown.Training = 0.0 and abs (Low.Session_Drawdown.Testing - 0.11) < 1.0E-15
                     and abs (Low.Release_Drawdown.Testing - 0.11) < 1.0E-15);
      pragma Assert (not Empty.Available and Empty.Completed = 5 and Empty.Eligible = 0);
      pragma Assert (Fixed.Compare (Reference) = Low and Monitor.Snapshot = Before);
   end Pairs;

   procedure Overnight (Lag : Natural) is
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      D : constant String := "2024-01-03";
      procedure Empty
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is null;
      use type V.Window;
   begin
      Spans.Append (C.Interval'(Day, Day & "T23:59:00Z", D & "T00:01:00Z"));
      Spans.Append (C.Interval'(D, D & "T00:01:00Z", D & "T00:03:00Z"));
      M.Admit (Input, (Day & "T23:59:00Z", Day & "T23:59:00Z", D & "T00:02:00Z", Lag,
                       D & "T00:04:00Z", Market.Replay.Allow_Missing),
               C.Create ("night", "UTC", Day, D, Spans), [Key ("A")], Empty'Access);
      pragma Assert (M.Scheduled (Input, 2).Day = Day and M.Scheduled (Input, 2).Label = D & "T00:00:00Z");
      pragma Assert (V.Plan (Input, (1, 0, 0, 1)) = (1, 2, 3, 3, 4) and Lag = 0);
   exception
      when Market.Validation.Invalid_Plan => pragma Assert (Lag = 1);
   end Overnight;

   procedure Isolation is
      Input : constant M.Snapshot := Fixture;
      function Trial (Warm : Natural := 0) return Fixed.Report is
        (Fixed.Run_Fixed (Input, (1, 0, Warm, 1), Values_A, Source, Config, 250, Plain, Both, Create'Access));
   begin
      Mutable_Config := Config;
      Mode := Change_Inputs;
      declare
         R : constant Fixed.Report := Fixed.Run_Fixed
           (Input, (1, 0, 0, 1), Values_A, Source, Mutable_Config, 250, Mutable_Rules, Mutable_Goals,
            Create'Access, Execution => Mutable_Policy);
      begin
         pragma Assert (R.Validation_ID = Reference.Validation_ID and R.Workers = 0);
      end;
      Mode := Missing_End;
      declare
         R : constant Fixed.Report := Run (O.Sequential, 8.0);
      begin
         pragma Assert (R.Selection_ID = Reference.Selection_ID and R.Ranking = Reference.Ranking and
                        R.Testing_ID /= Reference.Testing_ID and R.Result.Testing.Report.Final.Equity = 99 * Money.Scale);
      end;
      Mode := Exclude_All;
      Monitor.Reset;
      declare
         Stats : constant Fixed.Comparison := Fixed.Compare (Trial);
      begin
         pragma Assert (not Stats.Available and Stats.Raw = 6 and Stats.Excluded = 6 and Stats.Completed = 0
                        and Monitor.Snapshot (Factories) = 0);
      end;
      Mode := Late_Order;
      declare
         R : constant Fixed.Report := Trial;
      begin
         pragma Assert (R.Result.Winner.Result.Report.Unresolved = 1 and R.Result.Testing.Report.Unresolved = 0
                        and R.Result.Testing.Report.Buys = 0 and R.Result.Testing.Report.Sells = 0
                        and R.Result.Testing.Report.Final.Cash = Config.Starting_Capital and Fixed.Compare (R).Available);
      end;
      for Fault in Bad_Warm .. Bad_Callback loop
         Mode := Fault;
         Monitor.Reset;
         begin
            declare
               Bad : constant Fixed.Report := Trial (Boolean'Pos (Fault = Bad_Warm));
            begin
               raise Program_Error;
            end;
         exception
            when Callback_Error => pragma Assert (Fault = Bad_Callback);
            when S.Invalid_Decision => pragma Assert (Fault = Bad_Warm);
         end;
         pragma Assert (Monitor.Snapshot (Factories) = 6 and Monitor.Snapshot (Finishes) = 6
                        and Monitor.Snapshot (Failures) = 1);
      end loop;
      Mode := Normal;
      pragma Assert (Trial.Validation_ID = Reference.Validation_ID);
   end Isolation;

   procedure Windows is
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      use type V.Window, Market.Replay.Phase, M.Coverage;
      function Detached return M.Snapshot is
         Original : constant M.Snapshot := Fixture;
      begin
         return M.Slice (Original, 2, 3, 7);
      end Detached;
      Copy : constant M.Snapshot := Detached;
      procedure Invalid (Split : V.Request) is
      begin
         declare
            W : constant V.Window := V.Plan (Input, Split);
         begin
            raise Program_Error;
         end;
      exception
         when Market.Validation.Invalid_Plan => null;
      end Invalid;
   begin
      pragma Assert (M.Totals (Copy) = (6, 6, 5, 1) and M.By_Series (Copy, 1) = M.Totals (Copy));
      pragma Assert (M.Scheduled (Copy, 1).Label = Stamp (30) and M.Scheduled (Copy, 1).Sequence = 1);
      pragma Assert (M.Scheduled (Copy, 1).Stage = Market.Replay.Warm_Up and
                     M.Scheduled (Copy, 2).Stage = Market.Replay.Evaluation);
      pragma Assert (M.Digest (Copy) /= M.Digest (M.Slice (Copy, 1, 1, 6)));
      begin
         declare
            Bad : constant M.Snapshot := M.Slice (Copy, 2, 1, 6);
         begin
            raise Program_Error;
         end;
      exception
         when Market.Replay.Invalid_Request => null;
      end;
      --  Two intervals on day one, an entirely missing gap day, then seven releases.
      Spans.Append (C.Interval'(Day, Stamp (29), Stamp (33)));
      Spans.Append (C.Interval'(Day, Stamp (34), Stamp (36)));
      Spans.Append (C.Interval'("2024-01-03", "2024-01-03T14:29:00Z", "2024-01-03T14:31:00Z"));
      Spans.Append (C.Interval'(Tomorrow, Next (29), Next (36)));
      M.Admit (Input, (Stamp (29), Stamp (30), Next (35), 0, Next (36), Market.Replay.Allow_Missing),
               C.Create ("demo", "UTC", Day, Tomorrow, Spans), [Key ("A")], Read_A'Access);
      pragma Assert (V.Plan (Input, (1, 1, 1, 1)) = (2, 6, 7, 9, 15));
      pragma Assert (V.Plan (Input, (1, 1, 2, 1)) = (2, 6, 1, 9, 15));
      Invalid ((Positive'Last, 0, 0, 1));
      Invalid ((1, Natural'Last, 0, 1));
      Invalid ((1, 0, Natural'Last, 1));
      Invalid ((1, 0, 0, Positive'Last));
      declare
         Warm : constant Fixed.Report := Fixed.Run_Fixed
           (Input, (1, 1, 1, 1), Values_A, Source, Config, 250, Plain, Both, Create'Access, (7, 7, 45));
         Cold : constant Fixed.Report := Fixed.Run_Fixed
           (Input, (1, 1, 0, 1), Values_A, Source, Config, 250, Plain, Both, Create'Access, (7, 7, 43));
      begin
         pragma Assert (Warm.Selection_ID = Cold.Selection_ID and Warm.Validation_ID /= Cold.Validation_ID);
         pragma Assert (Warm.Result.Testing.Report.Coverage = (9, 9, 7, 2));
      end;
   end Windows;

   --  4096 * 561210 exceeds signed 32-bit range. Missing slots still cost
   --  work. No large grid or strategy should be materialized on rejection.
   procedure Large_Charge is
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      Keys : Market.Replay.Series_List (1 .. 30);
      Values : constant Sizes (1 .. 2048) := [others => 1];
      procedure Empty
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is null;
   begin
      for I in Keys'Range loop
         Keys (I) := Key ("S" & I'Image (2 .. I'Image'Last));
      end loop;
      for I in 10 .. 23 loop
         declare
            D : constant String := "2024-01-" & I'Image (2 .. 3);
         begin
            Spans.Append (C.Interval'(D, D & "T00:00:00Z", D & "T23:59:00Z"));
         end;
      end loop;
      M.Admit (Input, ("2024-01-10T00:00:00Z", "2024-01-10T00:00:00Z", "2024-01-23T23:58:00Z",
                       0, "2024-01-23T23:59:00Z", Market.Replay.Allow_Missing),
               C.Create ("demo", "UTC", "2024-01-10", "2024-01-23", Spans), Keys, Empty'Access);
      Monitor.Reset;
      declare
         Bad : constant Fixed.Report := Fixed.Run_Fixed
           (Input, (13, 0, 0, 1), Values, Source, Config, 250, Plain, Both, Create'Access);
      begin
         raise Program_Error;
      end;
   exception
      when Market.Validation.Limit_Exceeded => pragma Assert (Monitor.Snapshot (Built) = 0);
   end Large_Charge;

   procedure Empty_Grid is
      Input : constant M.Snapshot := Fixture;
      Values : constant Sizes (1 .. 0) := [];
      function Try (Slots : Natural) return Fixed.Report is
        (Fixed.Run_Fixed (Input, (1, 0, 0, 1), Values, Source, Config, 250, Plain, Both,
                          Create'Access, (1, 1, Slots), O.Parallel (32)));
   begin
      Monitor.Reset;
      pragma Assert (not Try (14).Result.Eligible and Monitor.Snapshot (Factories) = 0);
      begin
         declare
            Bad : constant Fixed.Report := Try (13);
         begin
            raise Program_Error;
         end;
      exception
         when Market.Validation.Limit_Exceeded => null;
      end;
   end Empty_Grid;

   procedure Reject (Cap : V.Budget) is
   begin
      declare
         Bad : constant Fixed.Report := Run (O.Sequential, 8.0, Cap => Cap);
      begin
         raise Program_Error;
      end;
   exception
      when Market.Validation.Limit_Exceeded => pragma Assert (Monitor.Snapshot (Factories) = 0);
   end Reject;
begin
   Expect (Reference.Ranking, [6, 5, 4, 3, 1]);
   pragma Assert (Reference.Selection_ID = "cce70e2420a1c93cdd7434033b5b6649beb86c954d2fa5a7302dcfec7261fd01",
                  "selection v2 evidence changed");
   Expect (Run (O.Sequential, 8.0, By => [(Final_Equity, Maximize)]).Ranking, [5, 6, 4, 3, 1]);
   Expect (Run (O.Sequential, 8.0, [Cash_Deferrals => (Minimize, (Counter, 0)), others => <>]).Ranking, [4, 3, 1]);
   pragma Assert (not Run (O.Sequential, 8.0, [CAGR => (Maximize, (Approximate, -1.0)), others => <>]).Result.Eligible);
   pragma Assert (abs (Value_At (Reference.Ranking, 3, Release_Maximum_Drawdown).Value - 0.07) < 1.0E-15);
   pragma Assert (Value_At (Reference.Ranking, 3, Session_Maximum_Drawdown).Value = 0.0);
   Isolation;
   Pairs;
   Overnight (0);
   Overnight (1);
   Windows;
   Empty_Grid;
   Large_Charge;
   pragma Assert (Reference.Selection_ID = Run (O.Sequential, 8.0, Cap => (others => <>)).Selection_ID);
   pragma Assert (Reference.Selection_ID /= Run
                  (O.Sequential, 8.0, By => [(Net_Profit, Maximize), (Cash_Deferrals, Minimize)]).Selection_ID);
   Reject ((6, 7, 49));
   Reject ((7, 6, 49));
   Reject ((7, 7, 48));
   Reject ((7, 7, 0));
   Fail_Test := True;
   begin
      declare
         Failed : constant Fixed.Report := Run (O.Parallel (2), 8.0);
      begin
         raise Constraint_Error;
      end;
   exception
      when Factory_Failure => pragma Assert (Monitor.Snapshot (Factories) = 6);
   end;
   Fail_Test := False;
   Check (O.Sequential, 0, 0);
   Check (O.Parallel (1), 1, 1);
   Check (O.Parallel (2), 2, 2);
   Check (O.Parallel (4), 4, 2);
   Check (O.Parallel (32), 5, 2);
   Check (O.Parallel (32, 20), 2, 1);
   for I in 1 .. 6 loop
      if I /= 2 then
         Ada.Text_IO.Put_Line (I'Image & Value_At (Reference.Ranking, I, Final_Equity).Amount'Image
                               & Value_At (Reference.Ranking, I, Cash_Deferrals).Number'Image);
      end if;
   end loop;
   Ada.Text_IO.Put_Line (Ranked_Equity'Image & Equal_Equity'Image);
   for I in 1 .. (if Ada.Command_Line.Argument_Count = 0 then 2 else 200) loop
      declare
         Price : constant Positive := (if I = 1 then 8 elsif I = 2 then 12 else 1 + I mod 30);
         R : constant Fixed.Report := Run (O.Sequential, Market.Bars.Price (Price));
      begin
         pragma Assert (R.Selection_ID = Reference.Selection_ID and R.Ranking = Reference.Ranking);
         Ada.Text_IO.Put_Line (Price'Image & R.Result.Testing.Report.Final.Equity'Image);
      end;
   end loop;
end Test_Validation_Minute;

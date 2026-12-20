--  SPDX-License-Identifier: Apache-2.0
--  Synthetic intraday walk-forward validation. No external data required.
with Ada.Integer_Text_IO;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Intraday.Performance;
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Market.Validation.Intraday.Holdouts.Walk_Forward;
with Market.Validation.Intraday.Windows;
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

procedure Test_Minute_Walk is
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package O renames Market.Optimization;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Money renames Market.Backtest.Money;
   package S renames Market.Strategies;
   package V renames Market.Validation.Intraday;
   use Market.Validation.Windows, O.Intraday_Analysis;
   use type Market.Replay.Phase, Money.Amount;
   type Event is (Factories, Starts, Releases, Finishes, Built, Shapes, Reads);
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
   Missing, Fail : Natural := 0;
   Drawdown_Fixture : Boolean := False;
   Bad_Order, Excluded, Mutate : Boolean := False;
   Failure : exception;
   Width : array (1 .. 6) of Positive := [others => 5];
   Changes : array (1 .. 6) of Integer := [6, 2, -5, 1, 3, -2];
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
   begin
      Monitor.Add (Reads);
      if D = Missing then
         return;
      end if;
      for I in 30 .. 29 + Width (D) loop
         if Stamp (D, I) >= First and then Stamp (D, I) <= Last then
            declare
               Price : constant Market.Bars.Price := Market.Bars.Price (10 + (if I = 34 then Changes (D) else 0));
            begin
               if Drawdown_Fixture and D = 2 and I = 32 then
                  Visit (Series, Market.Bars.Create ("A", Stamp (D, I), 10.0, 10.0, 8.0, 8.0,
                         1.0, Series.Provider, Series.Feed, Series.Adjustment));
               else
                  Visit (Series, Market.Bars.Create ("A", Stamp (D, I), Price, Price, Price, Price,
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               end if;
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   function Fixture return M.Snapshot is
      Spans : C.Interval_Lists.Vector;
   begin
      for D in Changes'Range loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 30 + Width (D))));
      end loop;
      return Input : M.Snapshot do
         M.Admit (Input, (Stamp (1, 30), Stamp (1, 30), Stamp (6, 29 + Width (6)),
                          0, Stamp (6, 30 + Width (6)), Market.Replay.Allow_Missing),
                  C.Create ("walk", "UTC", Date (1), Date (6), Spans), [Key ("A")], Read'Access);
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
   package Walk is new Validation.Walk_Forward;

   type Rule is limited new S.Intraday.Strategy with record
      Active : Boolean;
   end record;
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
   end Finish;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
      Clock : constant M.Release := M.Information (Batch);
      Minute : constant String := Clock.Label (15 .. 16);
   begin
      Monitor.Add (Releases);
      if Bad_Order and Clock.Stage = Market.Replay.Warm_Up then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), 1.0);
      end if;
      if Self.Active and M.Available (Batch, 1) and Clock.Stage = Market.Replay.Evaluation and Minute in "30" | "32" then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), (if Minute = "30" then 1.0 else 0.0));
      end if;
   end On_Release;
   Source : Sweep.Provenance :=
     (To_Unbounded_String ("round-trip"), To_Unbounded_String ("1"), To_Unbounded_String ("all"));
   Config : P.Configuration :=
     (100 * Money.Scale, 10.0, (0, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Goals : Objectives (1 .. 1) := [(Final_Equity, Maximize)];
   Rules : Filters := [others => <>];
   Limits : Walk.Ceilings;
   Policy : O.Execution_Policy := O.Sequential;
   function Create (Item : Positive; Finance : P.Configuration) return S.Intraday.Strategy'Class is
   begin
      Monitor.Add (Factories);
      if Fail /= 0 and then Monitor.Snapshot (Factories) = Fail then
         raise Failure;
      end if;
      if Mutate then
         Config.Starting_Capital := Money.Scale;
         Source := (others => To_Unbounded_String ("changed"));
         Limits.Folds := 0;
         Goals (1).Prefer := Minimize;
         Rules (Net_Profit) := (Maximize, (Monetary, 1));
         Policy := O.Parallel (1, 1);
      end if;
      return R : Rule do
         R.Active := Item = 1;
      end return;
   end Create;
   procedure Accounts is
      function Stamp (I : Positive) return Market.Collection.Timestamp is (Test_Minute_Walk.Stamp (1, I));
      package X renames P;
      package A renames Market.Backtest.Intraday.Allocation;

      procedure Read_B
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
      is
         type Prices is array (30 .. 39) of Market.Bars.Price;
         Opens : Prices :=
           (if Series.Symbol = "A" then [10.0, 10.0, 0.0, 10.0, 10.0, 12.0, 12.0, 13.0, 13.0, 13.0]
            else [20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 20.0, 0.0, 22.0, 22.0]);
         Closes : constant Prices :=
           (if Series.Symbol = "A" then [10.0, 11.0, 0.0, 12.0, 13.0, 12.0, 12.0, 13.0, 13.0, 13.0]
            else [20.0, 20.0, 21.0, 21.0, 22.0, 19.0, 18.0, 0.0, 22.0, 22.0]);
         use Market.Bars;
         Sent : Natural := 0;
      begin
         Monitor.Add (Reads);
         if Series.Symbol = "B" and First (1 .. 10) = Date (3) then
            Opens (34) := 35.0;
         end if;
         for I in Opens'Range loop
            if Opens (I) /= 0.0 and then First (11 .. 20) <= Stamp (I) (11 .. 20)
              and then Stamp (I) (11 .. 20) <= Last (11 .. 20)
            then
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), First (1 .. 10) & Stamp (I) (11 .. 20),
                      Opens (I), 35.0, 1.0, Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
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
      package Account_Walk is new Account.Walk_Forward;
      function Create_B (Rank : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
         pragma Unreferenced (Finance);
      begin
         Monitor.Add (Factories);
         return Self : Planner do
            Self.First_Rank := Rank;
         end return;
      end Create_B;

      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      procedure Inspect (Evidence : Account.Report) is
         R : P.Statistics renames Evidence.Result.Testing.Report;
      begin
         if Evidence.Bounds.Holdout_First = 11 then
            pragma Assert (R.Final.Equity = Money.Parse ("117.16363635"), "account reset");
         else
            pragma Assert (R.Cash_Deferrals > 0, "cash refusal");
         end if;
         pragma Assert (R.Missing_Openings = 2 and R.Stale_Held > 0 and R.Final.Commissions = 2 * Money.Scale);
      end Inspect;
   begin
      for D in 1 .. 3 loop
         Spans.Append (C.Interval'(Date (D), Stamp (D, 30), Stamp (D, 40)));
      end loop;
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (3, 39), 60, Stamp (3, 41), Market.Replay.Allow_Missing),
               C.Create ("demo", "UTC", Date (1), Date (3), Spans), [Key ("B"), Key ("A")], Read_B'Access);
      Monitor.Reset;
      declare
         R : constant Account_Walk.Result := Account_Walk.Run_Account
           (Input, (Rolling, 1, 30, 1, 1, 1, 0, 0, Reject), 2,
            (To_Unbounded_String ("planner"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
            (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open),
            250, [others => <>], [(Final_Equity, Maximize)], Create_B'Access, Execution => O.Parallel (2));
      begin
         pragma Assert (Monitor.Snapshot (Factories) = 6);
         for I in 1 .. 2 loop
            Account_Walk.Visit (R, I, Inspect'Access);
         end loop;
      end;
   end Accounts;
   Split : Configuration := (Rolling, 1, 30, 2, 1, 1, 0, 0, Reject);
   Size : Natural := 2;
   function Run return Walk.Result is
      Input : constant M.Snapshot := Fixture;
   begin
      return Walk.Run_Fixed (Input, Split, Size, Source, Config, 250, Rules, Goals, Create'Access, Limits, Policy);
   end Run;

   procedure Distinct_Clocks is
   begin
      Drawdown_Fixture := True;
      Changes (2) := 0;
      declare
         Input : constant M.Snapshot := Fixture;
         Held : aliased constant M.Snapshot := M.Slice (Input, 6, 6, 10);
         Active : S.Intraday.Strategy'Class := Create (1, Config);
         Trades : constant P.Result := P.Run (Held'Access, Active, Config);
         R : constant Walk.Result := Walk.Run_Fixed
           (Input, (Rolling, 1, 10, 1, 1, 1, 0, 0, Reject), 1, Source,
            Config, 250, Rules, Goals, Create'Access);
         Stats : constant Walk.Summary := Walk.Describe (R);
      begin
         for I in 1 .. 5 loop
            pragma Assert (P.Valuation_At (Trades, I).Account.Equity =
              (if I = 3 then 98 else 100) * Money.Scale, "intraday trough");
         end loop;
         pragma Assert (abs (Stats.Worst_Release_Drawdown.Value - 0.02) < 1.0E-12,
                        "release drawdown");
         pragma Assert (Stats.Worst_Session_Drawdown.Value = 0.0, "session drawdown");
      end;
      Changes (2) := 2;
      Drawdown_Fixture := False;
   end Distinct_Clocks;

   procedure Check is
      Input : aliased constant M.Snapshot := Fixture;
      Active : S.Intraday.Strategy'Class := Create (1, Config);
      Trades : constant P.Result := P.Run (Input'Access, Active, Config);
      Reference : constant Validation.Report := Validation.Run_Fixed
        (Input, (2, 0, 0, 1), 2, Source, Config, 250, Rules, Goals, Create'Access);
      Base : constant Walk.Result := Run;
      procedure Equivalent (Evidence : Validation.Report) is
         use type Validation.Evaluation;
      begin
         pragma Assert (Evidence.Selection_ID = Reference.Selection_ID and Evidence.Ranking = Reference.Ranking
                        and Evidence.Result = Reference.Result, "holdout parity");
      end Equivalent;
      procedure Verify (Kind : Market.Validation.Windows.Mode; Filter : Boolean := False) is
         type Dollars is array (1 .. 4) of Natural;
         Train : constant Dollars := (if Kind = Rolling then [108, 100, 100, 104] else [108, 103, 104, 107]);
         Test : constant Dollars := (if Kind = Rolling then [95, 100, 100, 98] else [95, 101, 103, 98]);
         J : Positive := 1;
         procedure Inspect (Evidence : Validation.Report) is
            Pair : constant Validation.Comparison := Validation.Compare (Evidence);
         begin
            pragma Assert (Pair.Raw = 2 and Pair.Completed = 2);
            pragma Assert (Pair.Available = (not Filter or J in 1 | 4), "eligibility");
            if Pair.Available then
               pragma Assert (Evidence.Result.Winner.Ordinal = (if Train (J) = 100 then 2 else 1), "winner");
               pragma Assert (Pair.Training_Profit = Exact_Money (Train (J) - 100) * Money.Scale, "train");
               pragma Assert (Pair.Testing_Profit = (Exact_Money (Test (J)) - 100) * Money.Scale, "funding");
            end if;
         end Inspect;
         procedure Near (Actual, Expected : Perf.Ratio) is
         begin
            pragma Assert (abs (Actual - Expected) < 1.0E-12, "aggregate");
         end Near;
      begin
         Monitor.Reset;
         Split.Kind := Kind;
         if Filter then
            Rules (Net_Profit) := (Maximize, (Monetary, Money.Scale));
         end if;
         declare
            R : constant Walk.Result := Run;
            Before : constant Counts := Monitor.Snapshot;
            Stats : constant Walk.Summary := Walk.Describe (R);
         begin
            pragma Assert (Stats.Scheduled = 4 and Stats.Evaluated = (if Filter then 2 else 4));
            pragma Assert (Walk.Workload (R) = (if Kind = Rolling then 100 else 160), "workload");
            pragma Assert (Before (Built) = 8 and Before (Shapes) > 0);
            pragma Assert (Before (Factories) = 8 + Stats.Evaluated and Before (Starts) = Before (Factories)
                           and Before (Finishes) = Before (Starts) and Before (Reads) = 6);
            for I in 1 .. 4 loop
               J := I;
               Walk.Visit (R, I, Inspect'Access);
            end loop;
            pragma Assert (Stats.Comparable_Pairs = (if Filter then 0 else 3), "adjacency");
            pragma Assert (Stats.Parameter_Changes = (if Filter or Kind = Expanding then 0 else 2));
            if not Filter then
               if Kind = Expanding then
                  pragma Assert (Walk.Identity (R) =
                    "06b2ef8ab1005847e5721b4677197f1b21fdd4ccf2c4ac979933fa8db6b7b9e1", "expanding golden");
               end if;
               Near (Stats.Mean_Return.Value, (if Kind = Rolling then -0.0175 else -0.0075));
               Near (Stats.Median_Return.Value, (if Kind = Rolling then -0.01 else -0.005));
               Near (Stats.Mean_Degradation.Value, (if Kind = Rolling then 0.0475 else 0.0625));
               Near (Stats.Profitable_Fraction.Value, (if Kind = Rolling then 0.0 else 0.5));
               Near (Stats.Worst_Release_Drawdown.Value, 0.05);
               Near (Stats.Worst_Session_Drawdown.Value, 0.05);
               pragma Assert (Stats.Distinct = (if Kind = Rolling then 2 else 1));
               pragma Assert (for all F of Stats.Selections => F.Folds = 4 / Stats.Distinct);
            end if;
            pragma Assert (Monitor.Snapshot = Before, "detached");
         end;
         Rules := [others => <>];
      end Verify;
      Expected_Workers : Natural := 0;
      procedure Match is
         R : constant Walk.Result := Run;
      begin
         pragma Assert (Walk.Identity (R) = Walk.Identity (Base), "policy parity");
         for I in 1 .. Walk.Count (R) loop
            declare
               procedure Inspect (Evidence : Validation.Report) is
               begin
                  pragma Assert (Evidence.Workers = Expected_Workers);
               end Inspect;
            begin
               Walk.Visit (R, I, Inspect'Access);
            end;
         end loop;
      end Match;
      procedure Reject_Run is
      begin
         Monitor.Reset;
         declare
            R : constant Walk.Result := Run;
         begin
            raise Program_Error with "unexpected acceptance";
         end;
      exception
         when Market.Validation.Limit_Exceeded | O.Invalid_Execution_Policy | Market.Validation.Invalid_Plan =>
            pragma Assert (Monitor.Snapshot (Factories) = 0, "preflight");
      end Reject_Run;
   begin
      pragma Assert (P.Event_Count (Trades) = 12 and P.Event_At (Trades, 1).Sequence = 3
                     and P.Event_At (Trades, 2).Sequence = 5, "strict openings");
      pragma Assert (Reference.Selection_ID = "a384c0069bf6513e1c7ae77bb0d4f9c0dda4b68a00dca3893ab3f2ec90c2a2ff", "selection v2");
      Walk.Visit (Base, 1, Equivalent'Access);
      Verify (Rolling);
      Verify (Expanding);
      Verify (Rolling, True);
      for W of O.Extents'(1, 2, 4, 32) loop
         Expected_Workers := Natural'Min (W, 2);
         Policy := O.Parallel (W);
         Match;
      end loop;
      Expected_Workers := 1;
      Policy := O.Parallel (4, 10);
      Limits := (4, 12, 12, 100, (3, 3, 25));
      Match;
      for I in 1 .. 8 loop
         case I is
            when 1 => Limits.Folds := 3;
            when 2 => Limits.Evaluations := 11;
            when 3 => Limits.Retained_Rows := 11;
            when 4 => Limits.Slot_Releases := 99;
            when 5 => Limits.Per_Fold.Evaluations := 2;
            when 6 => Limits.Per_Fold.Retained_Rows := 2;
            when 7 => Limits.Per_Fold.Slot_Releases := 24;
            when others => Policy := O.Parallel (4, 9);
         end case;
         Reject_Run;
         Limits := (4, 12, 12, 100, (3, 3, 25));
      end loop;
      Policy := O.Sequential;
      Limits := (others => <>);
      Split.Kind := Expanding;
      Policy := O.Parallel (4, 24);
      Reject_Run;
      Policy := O.Sequential;
      Limits.Slot_Releases := 159;
      Reject_Run;
      Limits := (others => <>);
      Split.Kind := Rolling;
      Split.Gap := Session_Count'Last;
      Reject_Run;
      Split.Gap := 0;
      Split.Warm_Up := 1;
      Bad_Order := True;
      begin
         Match;
         raise Program_Error;
      exception
         when S.Invalid_Decision => null;
      end;
      Bad_Order := False;
      Split.Warm_Up := 0;
      for I in 4 .. 6 loop
         Monitor.Reset;
         Fail := I;
         Policy := O.Parallel (1);
         begin
            Match;
            raise Program_Error;
         exception
            when Sweep.Candidate_Failure => pragma Assert (I < 6);
            when Failure => pragma Assert (I = 6);
         end;
         Fail := 0;
         Match;
      end loop;
      Policy := O.Sequential;
      for N in 0 .. 2 loop
         Size := N;
         Excluded := N = 1;
         Rules (Net_Profit) := (Maximize, (Monetary, 100 * Money.Scale));
         declare
            R : constant Walk.Result := Run;
            Stats : constant Walk.Summary := Walk.Describe (R);
         begin
            pragma Assert (Stats.Evaluated = 0 and not Stats.Mean_Return.Available and
                           not Stats.Profitable_Fraction.Available, "absence");
            pragma Assert (Walk.Workload (R) = (if N < 2 then 60 else 100));
         end;
      end loop;
      Rules := [others => <>];
      pragma Assert (Walk.Identity (Base) = "6c02759eaf6c7dc9edd960ba86fda1e5be91c71a47188514c75a279912314f74", "walk golden");
      Expected_Workers := 0;
      Mutate := True;
      Match;
   end Check;
   procedure Isolation is
      type Digests is array (1 .. 4) of O.Digest;
      type Evidence_Set is record
         Selection, Local, Parameter : Digests;
      end record;
      function Collect return Evidence_Set is
         R : constant Walk.Result := Run;
         Data : Evidence_Set := (others => [others => [others => '0']]);
         procedure Save (E : Validation.Report) is
            I : constant Positive := (E.Bounds.Holdout_First - 1) / 5 - 1;
         begin
            Data.Selection (I) := E.Selection_ID;
            Data.Local (I) := E.Validation_ID;
            Data.Parameter (I) := E.Result.Winner.Parameter_ID;
         end Save;
      begin
         for I in 1 .. Walk.Count (R) loop
            Walk.Visit (R, I, Save'Access);
         end loop;
         return Data;
      end Collect;
      Original : constant Evidence_Set := Collect;
      Changed : Evidence_Set;
   begin
      Changes (6) := 9;
      Changed := Collect;
      pragma Assert (Original.Selection = Changed.Selection and Original.Local (1 .. 3) = Changed.Local (1 .. 3)
                     and Original.Local (4) /= Changed.Local (4), "future");
      Missing := 6;
      Changed := Collect;
      pragma Assert (Original.Selection = Changed.Selection and Original.Local (1 .. 3) = Changed.Local (1 .. 3));
      Missing := 0;
      Changes (6) := -2;
      Changes (3) := 5;
      Changed := Collect;
      pragma Assert (Original.Selection (1) = Changed.Selection (1) and Original.Parameter (2) /= Changed.Parameter (2)
                     and Original.Local (4) = Changed.Local (4), "eviction");
      Split.Kind := Expanding;
      Changed := Collect;
      Changes (3) := -5;
      pragma Assert (Changed.Selection (4) /= Collect.Selection (4), "retention");
      Split.Kind := Fixed_Holdout;
      Split.Gap := 1;
      Changed := Collect;
      Changes (6) := 5;
      pragma Assert (Changed.Local (2) = Collect.Local (2), "unused suffix");
      Changes (6) := -2;
      Changes (3) := 3;
      pragma Assert (Changed.Local (2) = Collect.Local (2), "gap");
      Changes (3) := -5;
      Split := (Rolling, 1, 30, 2, 1, 1, 0, 0, Reject);
   end Isolation;

   procedure Clock_Check (Lag : C.Delay_Seconds) is
      Spans : C.Interval_Lists.Vector;
      Input : M.Snapshot;
      procedure Empty
        (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar)) is null;
   begin
      Spans.Append (C.Interval'(Date (1), Date (1) & "T23:56:00Z", Date (1) & "T23:57:00Z"));
      Spans.Append (C.Interval'(Date (1), Date (1) & "T23:59:00Z", Date (2) & "T00:02:00Z"));
      Spans.Append (C.Interval'(Date (2), Date (2) & "T00:02:00Z", Date (2) & "T00:04:00Z"));
      M.Admit (Input, (Date (1) & "T23:56:00Z", Date (2) & "T00:00:00Z", Date (2) & "T00:03:00Z",
                Lag, Date (2) & "T00:05:00Z", Market.Replay.Allow_Missing),
               C.Create ("overnight", "UTC", Date (1), Date (2), Spans), [Key ("A")], Empty'Access);
      declare
         Plan : constant V.Windows.Plan := V.Windows.Generate (Input, (Rolling, 1, 6, 1, 1, 1, 0, 1, Reject), 1);
         use type V.Window;
      begin
         pragma Assert (Lag = 0 and Plan (1).Bounds = (3, 4, 1, 5, 6), "availability");
      end;
   exception
      when Market.Validation.Invalid_Plan => pragma Assert (Lag > 0, "availability");
   end Clock_Check;

   --  One integer-only input line per independent Python case.
   procedure Generated is
      function Read_Int return Integer is
         Value : Integer;
      begin
         Ada.Integer_Text_IO.Get (Value);
         return Value;
      end Read_Int;
      Minimum : Integer;
      procedure Emit (E : Validation.Report) is
         Pair : constant Validation.Comparison := Validation.Compare (E);
      begin
         Put (E.Bounds.Training_Last'Image & E.Bounds.Replay_First'Image & E.Bounds.Holdout_First'Image &
              E.Bounds.Holdout_Last'Image & Pair.Eligible'Image);
         for J in 1 .. Pair.Eligible loop
            Put (Ordinal_At (E.Ranking, J)'Image);
         end loop;
         if Pair.Available then
            Put (Pair.Training_Profit'Image & " " & Pair.Testing_Profit'Image);
         end if;
      end Emit;
   begin
      Split.Kind := Market.Validation.Windows.Mode'Val (Read_Int);
      Split.Training := Session_Length (Read_Int);
      Split.Testing := Session_Length (Read_Int);
      Split.Step := Session_Length (Read_Int);
      Split.Gap := Session_Count (Read_Int);
      Split.Warm_Up := Session_Count (Read_Int);
      Split.Incomplete := Incomplete_Policy'Val (Read_Int);
      Minimum := Read_Int;
      for I in Changes'Range loop
         Changes (I) := Read_Int;
         Width (I) := Read_Int;
      end loop;
      Split.Last := Width (1);
      for I in 2 .. Width'Last loop
         Split.Last := Split.Last + Width (I);
      end loop;
      Rules (Net_Profit) := (Maximize, (Monetary, Exact_Money (Minimum) * Money.Scale));
      Monitor.Reset;
      declare
         R : constant Walk.Result := Run;
         Stats : constant Walk.Summary := Walk.Describe (R);
      begin
         Put (Stats.Scheduled'Image & Stats.Evaluated'Image & Stats.Profitable'Image & Stats.Comparable_Pairs'Image &
              Stats.Parameter_Changes'Image & Stats.Distinct'Image & Walk.Workload (R)'Image);
         for I in 1 .. Walk.Count (R) loop
            Put (Walk.Geometry (R, I).First'Image);
            Walk.Visit (R, I, Emit'Access);
         end loop;
         if Stats.Evaluated > 0 then
            Put (" " & Stats.Mean_Return.Value'Image & " " & Stats.Median_Return.Value'Image & " " & Stats.Mean_Degradation.Value'Image &
                 " " & Stats.Worst_Return.Value'Image & " " & Stats.Best_Return.Value'Image & " " & Stats.Profitable_Fraction.Value'Image);
         end if;
         New_Line;
      end;
   exception
      when Market.Validation.Invalid_Plan =>
         pragma Assert (Monitor.Snapshot (Factories) = 0);
         Put_Line ("invalid");
   end Generated;
begin
   Distinct_Clocks;
   Accounts;
   Clock_Check (0);
   Clock_Check (1);
   Isolation;
   Check;
   Mutate := False;
   Config.Starting_Capital := 100 * Money.Scale;
   Goals (1).Prefer := Maximize;
   Limits := (others => <>);
   Policy := O.Sequential;
   while not End_Of_File loop
      Generated;
      Skip_Line;
   end loop;
end Test_Minute_Walk;

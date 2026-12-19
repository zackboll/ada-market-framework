--  SPDX-License-Identifier: Apache-2.0

--  Run test_optimization_minute_analysis without arguments
--  (docs/intraday-optimization-analysis.md). Exercises the actual
--  OPTIMIZATION-004/005 Case A fixed-share and Case B account-aware sweeps
--  (invented prices) under sequential and Parallel (1/2/4/32) execution with
--  and without capture. Fabricated summaries are in a separate test. With
--  argument "dump" it also prints Case A rows for the Python oracle.
--  Exit 0 on success; failures propagate.
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Backtest.Intraday.Performance;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Intraday.Allocation;
with Market.Backtest.Money;
with Market.Collection.Intraday;
with Market.Optimization.Intraday_Analysis.From_Sweeps;
with Market.Optimization.Intraday_Sweeps;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;
with Minute_Analysis_Text;

procedure Test_Optimization_Minute_Analysis is
   package O renames Market.Optimization;
   package IA renames O.Intraday_Analysis;
   package P renames Market.Backtest.Intraday.Portfolios;
   package Perf renames Market.Backtest.Intraday.Performance;
   package Money renames Market.Backtest.Money;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   use IA;
   use type Money.Amount, Perf.Ratio;
   Dump : constant Boolean := Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "dump";
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));
   function Dollars (Text : String) return Exact_Money is (Exact_Money (Money.Parse (Text)));

   --  Callback counters. Any increase during analysis is a failure.
   Factories, Built, Encoded, Admitted, Shapes, Fields, Reads : Natural := 0;

   --  Case A: the OPTIMIZATION-004 six-candidate fixed-share grid.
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
      Reads := Reads + 1;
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
      Shapes := Shapes + 1;
      return [4 => Values'Length, 5 => 2];
   end Shape;
   function Field (Values : Sizes; Axis : Positive; Index : Natural) return String is
   begin
      Fields := Fields + 1;
      return (if Index = 0 then (if Axis = 1 then "shares" else "signal")
              elsif Axis = 1 then Values (Values'First + Index - 1)'Image else Index'Image);
   end Field;
   function Build (Values : Sizes; Indices : O.Coordinates) return Choice is
   begin
      Built := Built + 1;
      return (Values (Values'First + Indices (1) - 1), Indices (2));
   end Build;
   function Encode (Item : Choice) return String is
   begin
      Encoded := Encoded + 1;
      return Item.Shares'Image & Item.Signal'Image;
   end Encode;
   function Admit (Item : Choice; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      Admitted := Admitted + 1;
      return Item /= (3, 2);
   end Admit;
   package Sweep is new O.Intraday_Sweeps (Choice, Sizes, Shape, Field, Build, Encode, Admit);
   package Capture_A is new IA.From_Sweeps (Sweep);

   type Rule is limited new S.Intraday.Strategy with record
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Release
     (Self : in out Rule; Batch : M.Batch; Decisions : in out S.Intraday.Decision_Set) is
   begin
      if M.Information (Batch).Sequence = Self.Pick.Signal + 1 then
         S.Intraday.Set_Target (Decisions, 1, M.Key_At (Batch, 1), S.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;
   function Create (Item : Choice; Finance : P.Configuration) return S.Intraday.Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Factories := Factories + 1;
      return R : Rule do
         R.Pick := Item;
      end return;
   end Create;

   Config : constant P.Configuration :=
     (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, P.Cash_Constrained_Next_Eligible_Minute_Open);
   Values_A : constant Sizes (-2 .. 0) := [3, 6, 10];
   Replay_A : constant String := "a6b5f8cc0f0a97e1b4f364cf0a5a543a8928db0c6a380b12f7c40fa0dbc2c25f";
   Definition_A : constant String := "a9f94a87051e400010861232b04aab64e479b4622475954fb79056dde149c700";
   Result_A : constant String := "1750b733ff733b48fb05991c1aeaa7180bdcbe0a86a0f9d2d7e6e880bf9c8f03";

   --  Each call admits its own snapshot and returns analysis input only:
   --  the experiment, replay and axes finalize before the caller uses it.
   function Captured_A (Policy : O.Execution_Policy; Capture : Boolean; Workers : Natural) return Summary_Set is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
   begin
      Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (29), Stamp (36)));
      M.Admit (Input, (Stamp (29), Stamp (30), Stamp (35), 0, Stamp (36), Market.Replay.Allow_Missing),
               Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("A")], Read_A'Access);
      declare
         E : constant Sweep.Experiment := Sweep.Run_Fixed
           (Values_A, (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
            (6, 42), Input'Access, Config, 250, Create'Access, Policy, False, (Capture, 35));
         Before : constant array (1 .. 7) of Natural := [Factories, Built, Encoded, Admitted, Shapes, Fields, Reads];
      begin
         pragma Assert (Sweep.Worker_Statistics (E).Effective_Workers = Workers, "effective workers");
         pragma Assert (Sweep.Replay_ID (E) = Replay_A and Sweep.Definition_ID (E) = Definition_A
                        and Sweep.Result_ID (E) = Result_A, "Case A identities");
         pragma Assert ((Sweep.Capture_Bytes (E) > 0) = Capture, "capture policy");
         return Data : constant Summary_Set := Capture_A.Capture (E) do
            pragma Assert ([Factories, Built, Encoded, Admitted, Shapes, Fields, Reads] = Before,
                           "analysis invoked a sweep, strategy or replay callback");
            for N in 1 .. 6 loop
               declare
                  F : constant Filters := [others => <>];
                  A : constant Assessment := Evaluate (Data, F);
               begin
                  pragma Assert (Parameter_At (A, N) = Sweep.Parameter_At (E, N), "parameter identity");
                  pragma Assert (Configuration_At (A, N) = Sweep.Configuration_At (E, N), "configuration identity");
               end;
            end loop;
         end return;
      end;
   end Captured_A;

   type Ordinal_List is array (Positive range <>) of Positive;

   function Order_Of (Item : Selection) return Ordinal_List is
   begin
      return Result : Ordinal_List (1 .. IA.Count (Item)) do
         for I in Result'Range loop
            Result (I) := Ordinal_At (Item, I);
         end loop;
      end return;
   end Order_Of;

   procedure Expect (Item : Selection; Want : Ordinal_List; Reason : String) is
   begin
      pragma Assert (Order_Of (Item) = Want, Reason);
   end Expect;

   No_Filters : constant Filters := [others => <>];

   --  Independently established Case A expectations (docs/tasks/OPTIMIZATION-004.md).
   procedure Case_A (Data : Summary_Set) is
      Plain : constant Assessment := Evaluate (Data, No_Filters);
      Equity : constant array (1 .. 6) of Natural := [105, 0, 111, 117, 139, 139];
      Deferred : constant array (1 .. 6) of Natural := [0, 0, 0, 0, 2, 1];
   begin
      pragma Assert (Provenance_Of (Data) = (Result_A, Definition_A, Replay_A, 250), "provenance");
      pragma Assert (Origin (Plain) = Result_A and O.Count (Grid_Of (Plain)) = 6);
      pragma Assert (Axis_Field (Plain, 1, 0) = "shares" and Axis_Field (Plain, 1, 3) = " 10"
                     and Axis_Field (Plain, 2, 0) = "signal" and Axis_Field (Plain, 2, 2) = " 2", "axes");
      for N in 1 .. 6 loop
         if N = 2 then
            pragma Assert (Status_At (Plain, 2) = (Executed => False, others => <>), "exclusion");
            pragma Assert (for all Name in Metric_Name => Value_At (Plain, 2, Name).Kind = Absent);
            pragma Assert (Parameter_At (Plain, 2)'Length = 64 and Configuration_At (Plain, 2)'Length = 64);
         else
            pragma Assert (Eligible (Status_At (Plain, N)), "no filter restriction");
            pragma Assert (Value_At (Plain, N, Final_Equity) = (Monetary, Exact_Money (Equity (N)) * 100_000_000));
            pragma Assert (Value_At (Plain, N, Net_Profit) =
                           (Monetary, Exact_Money (Equity (N) - 100) * 100_000_000));
            pragma Assert (Value_At (Plain, N, Cash_Deferrals) = (Counter, Exact_Count (Deferred (N))),
                           "cash deferrals");
            pragma Assert (Value_At (Plain, N, CAGR).Kind = Absent, "single session");
            pragma Assert (Value_At (Plain, N, Session_Maximum_Drawdown) = (Approximate, 0.0), "session clock");
         end if;
      end loop;
      pragma Assert (abs (Value_At (Plain, 3, Release_Maximum_Drawdown).Value - 0.07) < 1.0E-15, "release clock");
      pragma Assert (Clock_Of (Release_Maximum_Drawdown) = Release_Clock
                     and Clock_Of (Session_Maximum_Drawdown) = Session_Clock);

      Expect (Rank (Plain, [(Final_Equity, Maximize)]), [5, 6, 4, 3, 1], "equity ranking");
      Expect (Rank (Plain, [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)]), [6, 5, 4, 3, 1],
              "equity then deferrals");
      Expect (Pareto (Plain, [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)]), [4, 6], "frontier");
      declare
         Alone : constant Selection := Rank (Plain, [(Final_Equity, Maximize)]);
         Both : constant Selection := Rank (Plain, [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)]);
      begin
         pragma Assert (Objectives_Equal (Alone, 5, 6) and not Objectives_Equal (Both, 5, 6), "tie semantics");
         pragma Assert (not Objectives_Equal (Alone, 2, 2), "excluded rows never compare equal");
      end;
   end Case_A;

   --  Filters, missing CAGR and the ordinal-3 neighborhood of Case A.
   procedure Case_A_Filters (Data : Summary_Set) is
      Plain : constant Assessment := Evaluate (Data, No_Filters);
      Cash_Free : constant Assessment := Evaluate
        (Data, [Cash_Deferrals => (Minimize, (Counter, 0)), others => <>]);
      Shallow : constant Assessment := Evaluate
        (Data, [Release_Maximum_Drawdown => (Minimize, (Approximate, 0.05)), others => <>]);
      Growth : constant Assessment := Evaluate (Data, [CAGR => (Maximize, (Approximate, -1.0)), others => <>]);
   begin
      Expect (Rank (Cash_Free, [(Final_Equity, Maximize)]), [4, 3, 1], "deferral filter");
      pragma Assert (Status_At (Cash_Free, 5).Rejected (Cash_Deferrals)
                     and Status_At (Cash_Free, 6).Rejected (Cash_Deferrals)
                     and not Status_At (Cash_Free, 2).Rejected (Cash_Deferrals));
      Expect (Rank (Shallow, [(Final_Equity, Maximize)]), [5, 6, 4, 1], "drawdown filter");
      pragma Assert (Status_At (Shallow, 3).Rejected (Release_Maximum_Drawdown)
                     and not Status_At (Shallow, 3).Rejected (Session_Maximum_Drawdown));
      pragma Assert (IA.Count (Rank (Growth, [(Final_Equity, Maximize)])) = 0, "missing CAGR");
      pragma Assert (for all N of Ordinal_List'[1, 3, 4, 5, 6] =>
                       Status_At (Growth, N).Missing_Filter (CAGR) and not Status_At (Growth, N).Rejected (CAGR));
      pragma Assert (IA.Count (Pareto (Plain, [(CAGR, Maximize), (Final_Equity, Maximize)])) = 0
                     and Status_At (Rank (Plain, [(CAGR, Maximize)]), 4).Missing_Objective (CAGR));
      declare
         Pair_1 : constant Neighbor_Pair := Neighbors (Plain, 3, 1, Final_Equity);
         Pair_2 : constant Neighbor_Pair := Neighbors (Plain, 3, 2, Final_Equity);
         Hood : constant Local_Statistics := Neighborhood
           (Plain, 3, (Final_Equity, Maximize), (Monetary, Dollars ("117")));
      begin
         pragma Assert (Pair_1.Before.Ordinal = 1 and Pair_1.After.Ordinal = 5, "shares neighbors");
         pragma Assert (Pair_2.Before.Ordinal = 0 and Pair_2.After.Ordinal = 4, "signal neighbors");
         pragma Assert (Hood.Potential = 3 and Hood.Executed = 3 and Hood.Eligible = 3 and Hood.Available = 3
                        and Hood.Usable = 3 and Hood.Meeting = 2, "coverage");
         pragma Assert (Hood.Minimum = (Monetary, Dollars ("105")) and Hood.Maximum = (Monetary, Dollars ("139")));
         pragma Assert (abs (Hood.Mean.Value * 3.0 - 36_100_000_000.0) < 1.0E-4, "mean 361/3");
         pragma Assert (Hood.Maximum_Adverse = (Monetary, 600_000_000) and Hood.Fraction_Meeting.Value = 2.0 / 3.0);
      end;
   end Case_A_Filters;

   --  Case B: the OPTIMIZATION-004/005 account-aware allocation fixture
   --  (optimization/tests/test_sweep_allocation.adb), unchanged.
   package X renames P;
   package A renames Market.Backtest.Intraday.Allocation;
   type Scenario is (Ranked, Equal, Refused, Missing);
   Current : Scenario;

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
      Reads := Reads + 1;
      if Series.Symbol = "B" and Current = Missing then
         Opens (34) := 0.0;
      elsif Series.Symbol = "B" and Current = Refused then
         Opens (34) := 25.0;
      end if;
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                   Opens (I), 30.0, 1.0, Closes (I), 1.0, Series.Provider, Series.Feed, Series.Adjustment));
            Sent := Sent + 1;
            exit when Sent = Limit;
         end if;
      end loop;
   end Read_B;

   type Planner is new X.Account_Strategy with record
      First_Rank : A.Priority;
   end record;
   overriding procedure Start (Self : in out Planner) is null;
   overriding procedure Finish (Self : in out Planner; Outcome : S.Run_Outcome) is null;
   overriding procedure On_Account_Release
     (Self : in out Planner; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out S.Intraday.Decision_Set);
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
   package Capture_B is new IA.From_Sweeps (Grid_B);
   function Create_B (Rank : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
      pragma Unreferenced (Finance);
   begin
      Factories := Factories + 1;
      return Self : Planner do
         Self.First_Rank := Rank;
      end return;
   end Create_B;

   --  Project one scenario and compare every exact value with the original
   --  outcome before the experiment finalizes.
   function Captured_B (Policy : O.Execution_Policy) return Summary_Set is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
      Count : constant Positive := (if Current = Ranked then 2 else 1);
   begin
      Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (39), 60, Stamp (41), Market.Replay.Allow_Missing),
               Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")],
               Read_B'Access);
      declare
         E : constant Grid_B.Experiment := Grid_B.Run_Account
           (Count, (To_Unbounded_String ("planner"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
            (2, 40), Input'Access, Config, 250, Create_B'Access, Policy);
         Before : constant Natural := Factories + Reads;
      begin
         return Data : constant Summary_Set := Capture_B.Capture (E) do
            pragma Assert (Factories + Reads = Before, "account analysis reran");
            declare
               Item : constant Assessment := Evaluate (Data, No_Filters);
            begin
               for N in 1 .. Count loop
                  declare
                     Row : constant Grid_B.Outcome := Grid_B.Outcome_At (E, N);
                  begin
                     pragma Assert (Value_At (Item, N, Final_Equity) = (Monetary, Exact_Money (Row.Report.Final.Equity)));
                     pragma Assert (Value_At (Item, N, Commissions) =
                                    (Monetary, Exact_Money (Row.Report.Final.Commissions)));
                     pragma Assert (Value_At (Item, N, Executed_Notional) =
                                    (Monetary, Exact_Money (Row.Report.Final.Buy_Notional)
                                                 + Exact_Money (Row.Report.Final.Sell_Notional)));
                     pragma Assert (Value_At (Item, N, Cash_Deferrals) =
                                    (Counter, Exact_Count (Row.Report.Cash_Deferrals)));
                     pragma Assert (Value_At (Item, N, Missing_Openings) =
                                    (Counter, Exact_Count (Row.Report.Missing_Openings)));
                     pragma Assert (Value_At (Item, N, Stale_Held_Observations) =
                                    (Counter, Exact_Count (Row.Performance.Stale_Held)));
                     pragma Assert (Configuration_At (Item, N) = Grid_B.Configuration_At (E, N));
                  end;
               end loop;
            end;
         end return;
      end;
   end Captured_B;

   procedure Case_B (Policy : O.Execution_Policy) is
      type Results is array (Scenario) of Exact_Money;
      Ending : constant Results :=
        [Ranked => Dollars ("111.63636362"), Equal => Dollars ("117.16363635"),
         Refused => Dollars ("109.63636362"), Missing => Dollars ("111.63636362")];
      Openings : array (Scenario) of Exact_Count := [others => 0];
      Deferrals : array (Scenario) of Exact_Count := [others => 0];
   begin
      for Mode in Scenario loop
         if Mode /= Equal then
            Current := Mode;
            declare
               Data : constant Summary_Set := Captured_B (Policy);
               Item : constant Assessment := Evaluate (Data, No_Filters);
            begin
               pragma Assert (Value_At (Item, 1, Final_Equity) = (Monetary, Ending (Mode)), Mode'Image);
               Openings (Mode) := Value_At (Item, 1, Missing_Openings).Number;
               Deferrals (Mode) := Value_At (Item, 1, Cash_Deferrals).Number;
               if Mode = Ranked then
                  --  Raw ordinal 2 has equal priorities (rank 1 for both instruments).
                  pragma Assert (Value_At (Item, 2, Final_Equity) = (Monetary, Ending (Equal)));
                  Expect (Rank (Item, [(Final_Equity, Maximize)]), [2, 1], "allocation ranking");
                  Expect (Rank (Item, [(Final_Equity, Minimize)]), [1, 2], "minimized allocation ranking");
                  Expect (Pareto (Item, [(Final_Equity, Maximize), (Commissions, Minimize)]),
                          (if Value_At (Item, 2, Commissions).Amount <= Value_At (Item, 1, Commissions).Amount
                           then [1 => 2] else [1, 2]), "allocation frontier");
                  declare
                     --  One quantum above ranked equity separates the rows exactly.
                     Above : constant Assessment := Evaluate
                       (Data, [Final_Equity => (Maximize, (Monetary, Ending (Ranked) + 1)), others => <>]);
                     At_Ranked : constant Assessment := Evaluate
                       (Data, [Final_Equity => (Maximize, (Monetary, Ending (Ranked))), others => <>]);
                  begin
                     Expect (Rank (Above, [(Final_Equity, Maximize)]), [1 => 2], "exact monetary threshold");
                     pragma Assert (Status_At (Above, 1).Rejected (Final_Equity));
                     Expect (Rank (At_Ranked, [(Final_Equity, Maximize)]), [2, 1], "inclusive threshold");
                  end;
               end if;
            end;
         end if;
      end loop;
      --  The missing-opening case keeps ranked equity but reports one more missing slot.
      pragma Assert (Openings (Missing) = Openings (Ranked) + 1, "missing opening diagnostic");
      pragma Assert (Deferrals (Refused) > Deferrals (Ranked), "refusal diagnostic");
   end Case_B;

   --  Complete row and decision equality between two captured experiments.
   procedure Same (Left, Right : Summary_Set; Reason : String) is
      L : constant Assessment := Evaluate (Left, No_Filters);
      R : constant Assessment := Evaluate (Right, No_Filters);
      By : constant Objectives := [(Final_Equity, Maximize), (Cash_Deferrals, Minimize)];
   begin
      pragma Assert (Provenance_Of (Left) = Provenance_Of (Right), Reason);
      for N in 1 .. O.Count (Grid_Of (L)) loop
         pragma Assert (Status_At (L, N) = Status_At (R, N), Reason);
         pragma Assert (Parameter_At (L, N) = Parameter_At (R, N)
                        and Configuration_At (L, N) = Configuration_At (R, N), Reason);
         for Name in Metric_Name loop
            pragma Assert (Value_At (L, N, Name) = Value_At (R, N, Name), Reason & " " & Name'Image);
         end loop;
      end loop;
      pragma Assert (Order_Of (Rank (L, By)) = Order_Of (Rank (R, By)), Reason);
      pragma Assert (Order_Of (Pareto (L, By)) = Order_Of (Pareto (R, By)), Reason);
   end Same;

   --  Machine-readable rows for the Python oracle (Case A, sequential).
   procedure Emit (Data : Summary_Set) is
      Item : constant Assessment := Evaluate (Data, No_Filters);
   begin
      for N in 1 .. O.Count (Grid_Of (Item)) loop
         Ada.Text_IO.Put ("row" & N'Image);
         for Name in Metric_Name loop
            declare
               V : constant Metric_Value := Value_At (Item, N, Name);
            begin
               Ada.Text_IO.Put (" " & Minute_Analysis_Text.Image (V));
            end;
         end loop;
         Ada.Text_IO.New_Line;
      end loop;
   end Emit;

   Reference : constant Summary_Set := Captured_A (O.Sequential, True, 0);
begin
   Case_A (Reference);
   Case_A_Filters (Reference);
   --  Policy and capture independence: identical rows, decisions and selections.
   Same (Reference, Captured_A (O.Sequential, False, 0), "sequential without capture");
   for Workers of Ordinal_List'[1, 2, 4, 32] loop
      for Capture in Boolean loop
         declare
            Parallel : constant Summary_Set := Captured_A (O.Parallel (Workers), Capture, Natural'Min (Workers, 5));
         begin
            Same (Reference, Parallel, "Parallel" & Workers'Image & " capture " & Capture'Image);
            Case_A (Parallel);
         end;
      end loop;
   end loop;
   --  Effective capacity: 14 slot-releases admit two concurrent runs of 7.
   Same (Reference, Captured_A (O.Parallel (32, 14), False, 2), "capacity-limited pool");
   Case_B (O.Sequential);
   for Workers of Ordinal_List'[1, 2, 4, 32] loop
      Case_B (O.Parallel (Workers));
   end loop;
   if Dump then
      Emit (Reference);
   end if;
   Ada.Text_IO.Put_Line ("minute analysis: Case A and Case B sequential/parallel/capture equivalence passed");
end Test_Optimization_Minute_Analysis;

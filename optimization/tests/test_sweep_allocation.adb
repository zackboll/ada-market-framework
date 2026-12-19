--  SPDX-License-Identifier: Apache-2.0
--  Run test_sweep_allocation without arguments (docs/intraday-allocation.md).
--  Four synthetic runs; exit zero on success, errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Ada.Exceptions;
with Ada.Synchronous_Barriers;
with Market.Bars;
with Market.Optimization.Intraday_Sweeps;
with Market.Backtest.Intraday.Performance;
with GNAT.SHA256;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Backtest.Intraday.Allocation;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Sweep_Allocation is
   package X renames Market.Backtest.Intraday.Portfolios;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package Money renames Market.Backtest.Money;
   package A renames Market.Backtest.Intraday.Allocation;
   use type Money.Amount, S.Quantity, S.Run_Outcome;
   use Ada.Text_IO;
   type Scenario is (Ranked, Equal, Refused, Missing);
   Current : Scenario;
   Failing, Concurrent : Boolean := False;
   Gate : Ada.Synchronous_Barriers.Synchronous_Barrier (4);
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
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
      if Series.Symbol = "B" and Current = Missing then
         Opens (34) := 0.0;
      elsif Series.Symbol = "B" and Current = Refused then
         Opens (34) := 25.0;
      end if;
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, 30.0, 1.0, Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Rule is new X.Account_Strategy with record
      First_Rank : A.Priority;
   end record;
   overriding procedure Start (Self : in out Rule) is null;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set);

   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
      pragma Unreferenced (Self);
   begin
      if Failing and Outcome = S.Failed then
         raise Program_Error with "secondary cleanup";
      end if;
      pragma Assert (Outcome = S.Completed);
   end Finish;

   overriding procedure On_Account_Release
     (Self : in out Rule; Batch : M.Batch; Account : X.Account_Snapshot; Decisions : in out I.Decision_Set)
   is
      Limits : constant A.Configuration := (6_000, 9_000, 1_000, 10.0);
      State : constant A.Assessment := A.Assess (Account, Limits);
      T : constant A.Totals := A.Summary (State);
      B : constant A.Position_Risk := A.Risk_At (State, 2);
      procedure Consider (Requests : A.Request_List) is
         Plan : constant A.Allocation_Plan := A.Plan (Account, Batch, Limits, Requests);
      begin
         for J in 1 .. A.Instrument_Count (Plan) loop
            declare
               Row : constant A.Allocation_Row := A.Allocation_At (Plan, J);
            begin
               if Row.Publish.Present then
                  Put_Line (To_String (Row.Original.Mark.Key.Symbol) & Row.Publish.Shares'Image &
                            " " & Row.Outcome'Image & " estimate " & Money.Image (Row.Estimated_Cost));
                  if Row.Reasons (A.Cash_Reserve_Limit) then
                     Put_Line ("Reserve constrains this request");
                  end if;
                  I.Set_Target (Decisions, J, Row.Original.Mark.Key, Row.Publish.Shares);
               end if;
            end;
         end loop;
         Put_Line ("Projected exposure " & Money.Image (A.Projected (Plan).Exposure));
      end Consider;
   begin
      if Failing and A.Information (State).Sequence = 3 then
         raise Constraint_Error with "private account failure";
      end if;
      case A.Information (State).Sequence is
         when 2 =>
            Consider ([(1, M.Key_At (Batch, 1), 6.0, Self.First_Rank), (2, B.Mark.Key, 3.0, 1)]);
         when 3 =>
            Put_Line ("Cash " & Money.Image (T.Cash) & " equity " & Money.Image (T.Equity));
            if B.Pending_Buy > 0.0 then
               Put_Line ("Pending B " & Money.Image (B.Pending_Cost) & " refused " & B.Cash_Deferred'Image);
               if B.Cash_Deferred then
                  pragma Assert (B.Committed_Breach and T.Outstanding.Cash_Breach);
                  Consider ([(2, B.Mark.Key, 2.0, 1)]);
                  pragma Assert (X.Cash_Deferred (Account, 2));
               end if;  --  No refusal: preserve the original instruction.
            end if;
         when others => null;
      end case;
   end On_Account_Release;

   package O renames Market.Optimization;
   package Perf renames Market.Backtest.Intraday.Performance;
   function Shape (Count : Positive) return O.Extents is ([Count]);
   function Field (Count, Axis : Positive; Index : Natural) return String is
     (if Index = 0 then "priority" else Integer'Image (3 - Index));
   function Build (Count : Positive; Indices : O.Coordinates) return Positive is (3 - Indices (1));
   function Encode (Rank : Positive) return String is (Rank'Image);
   function Admit (Rank : Positive; Settings : X.Configuration) return Boolean is (True);
   package Grid is new O.Intraday_Sweeps (Positive, Positive, Shape, Field, Build, Encode, Admit);
   --  External clients must still be able to supply complete pre-parallel aggregates.
   package Sweep renames Grid;
   Named : constant Sweep.Wall_Timings :=
     (Measured => False,
      Total => 0.0,
      Preflight => 0.0,
      Candidates_Per_Second => 0.0);
   Positional : constant Sweep.Wall_Timings :=
     (False, 0.0, 0.0, 0.0);
   protected Counter is
      procedure Add;
      procedure Reset;
      function Factories return Natural;
   private
      N : Natural := 0;
   end Counter;
   protected body Counter is
      procedure Add is begin N := N + 1; end Add;
      procedure Reset is begin N := 0; end Reset;
      function Factories return Natural is (N);
   end Counter;
   function Create (Rank : Positive; Finance : X.Configuration) return X.Account_Strategy'Class is
   begin
      Counter.Add;
      if Concurrent then
         declare
            Last : Boolean;
         begin
            Ada.Synchronous_Barriers.Wait_For_Release (Gate, Last);
         end;
      end if;
      return Self : Rule do
         Self.First_Rank := Rank;
      end return;
   end Create;

   procedure Exercise (Execution : O.Execution_Policy; Stress : Boolean := False) is
      Spans : Market.Collection.Intraday.Interval_Lists.Vector;
      Input : aliased M.Snapshot;
      Count : constant Positive := (if Current = Ranked then 2 else 1);
      Config : constant X.Configuration :=
        (100 * Money.Scale, 10.0, (Money.Scale, 0), 0, X.Cash_Constrained_Next_Eligible_Minute_Open);
      function Run return Grid.Experiment is
        (Grid.Run_Account
           (Count, (To_Unbounded_String ("planner"), To_Unbounded_String ("1"), To_Unbounded_String ("all")),
            (2, 40), Input'Access, Config, 250, Create'Access, Execution));
   begin
      Counter.Reset;
      Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
      M.Admit (Input, (Stamp (30), Stamp (31), Stamp (39), 60, Stamp (41), Market.Replay.Allow_Missing),
               Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
      if Stress then
         Failing := True;
         begin
            declare
               Bad : constant Grid.Experiment := Run;
            begin
               raise Program_Error with "account failure lost";
            end;
         exception
            when Fault : Grid.Candidate_Failure =>
               pragma Assert (Ada.Exceptions.Exception_Message (Fault) = "execution ordinal=1 cause=CONSTRAINT_ERROR");
         end;
         Failing := False;
         Counter.Reset;
      end if;
      declare
         E : constant Grid.Experiment := Run;
         use type X.Statistics, Perf.Summary, Sweep.Wall_Timings;
      begin
         pragma Assert (Named = Positional and Sweep.Execution_Statistics (E) = Named);
         pragma Assert (Counter.Factories = Count and Grid.Completed (E) = Count, "account dispatch");
         for N in 1 .. Count loop
            declare
               Instance : Rule;
               Row : constant Grid.Outcome := Grid.Outcome_At (E, N);
               Expected : constant Money.Amount := Money.Parse
                 (if N = 2 then "117.16363635" elsif Current = Refused then "109.63636362" else "111.63636362");
               Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
               procedure Feed (Chunk : String) is
               begin
                  GNAT.SHA256.Update (Hash, Chunk);
               end Feed;
            begin
               Instance.First_Rank := 3 - N;
               declare
                  Direct : constant X.Result := X.Run_With_Account (Input'Access, Instance, Config);
               begin
                  X.Write_Trace (Direct, Feed'Access);
                  pragma Assert (Row.Report.Final.Equity = Expected, "account dispatch");
                  pragma Assert (Row.Report = X.Summary (Direct) and Row.Trace = GNAT.SHA256.Digest (Hash));
                  pragma Assert (Row.Performance = Perf.Summarize (Direct, 250));
                  Put_Line ("equity " & Money.Image (Expected));
               end;
            end;
         end loop;
         if Stress then
            Concurrent := True;
            declare
               Passed : array (1 .. 2) of Boolean := [others => False];
            begin
               declare
                  task type Client (Index : Positive);
                  task body Client is
                     Copy : constant Grid.Experiment := Run;
                  begin
                     Passed (Index) := Grid.Result_ID (E) = Grid.Result_ID (Copy);
                  end Client;
                  First : Client (1);
                  Second : Client (2);
               begin
                  null;
               end;
               pragma Assert (Passed = [True, True] and Counter.Factories = 6, "concurrent experiments");
            end;
            Concurrent := False;
         end if;
      end;
   end Exercise;
begin
   for Mode in Scenario loop
      if Mode /= Equal then
         Current := Mode;
         Exercise (O.Sequential);
         Exercise (O.Parallel (2), Mode = Ranked);
      end if;
   end loop;
end Test_Sweep_Allocation;

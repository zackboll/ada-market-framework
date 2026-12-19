--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Finalization;
with Ada.Strings.Fixed;
with Ada.Task_Identification;
with Ada.Task_Termination;
with Interfaces.C;
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Optimization.Intraday_Sweeps;
with Market.Backtest.Intraday.Performance;
with Market.Collection.Intraday;
with Market.Backtest.Intraday.Portfolios;
with Market.Backtest.Money;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Test_Optimization_Minute_Parallel is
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
      type Prices is array (29 .. 35) of Market.Bars.Price;
      Opens : constant Prices := [10.0, 10.0, 1.0, 11.0, 0.0, 10.0, 9.0];
      Closes : constant Prices := [10.0, 10.0, 10.0, 11.0, 0.0, 12.0, 13.0];
      use Market.Bars;
      Sent : Natural := 0;
   begin
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, Price'Max (P, Closes (I)), Price'Min (P, Closes (I)), Closes (I),
                      1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   package TT renames Ada.Task_Termination;
   package TI renames Ada.Task_Identification;
   use type TI.Task_Id, Interfaces.C.int;
   Driver : constant TI.Task_Id := TI.Current_Task;
   procedure Arm (Control_Block, Thread : Interfaces.C.int := 0)
     with Import, Convention => C, External_Name => "arm_worker_fault";
   function Control_Blocks return Interfaces.C.int
     with Import, Convention => C, External_Name => "worker_control_blocks";
   function Threads return Interfaces.C.int
     with Import, Convention => C, External_Name => "worker_threads";
   Check_Control_Blocks : constant Boolean := Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "pinned";

   type Scenario is (Normal, Reverse_Order, Dual, Stop, Factory, Starting, Processing, Finishing,
                     Finalizing, Excluded, Large, Empty, Scalar);
   Mode : Scenario := Normal;
   Built : Natural;
   type Dispatch_Set is array (1 .. 4096) of Boolean;
   protected Meter is
      procedure Reset (N : Natural);
      procedure Arrive (Id : Positive);
      procedure Start;
      procedure Visit;
      procedure Finish;
      procedure Cleanup;
      entry Together;
      entry Third;
      entry Gone;
      procedure Terminated
        (Cause : TT.Cause_Of_Termination; T : TI.Task_Id; Event : Ada.Exceptions.Exception_Occurrence);
      function Created return Natural;
      function Exited return Natural;
      function Clean return Boolean;
   private
      Seen : Dispatch_Set := [others => False];
      Target, Factories, Starts, Visits, Ends, Drops, Exits : Natural := 0;
   end Meter;
   protected body Meter is
      procedure Reset (N : Natural) is
      begin
         Target := N;
         Seen := [others => False];
         Factories := 0;
         Starts := 0;
         Visits := 0;
         Ends := 0;
         Drops := 0;
         Exits := 0;
      end Reset;
      procedure Arrive (Id : Positive) is
      begin
         pragma Assert (not Seen (Id), "duplicate dispatch");
         Seen (Id) := True;
         Factories := Factories + 1;
      end Arrive;
      procedure Start is begin Starts := Starts + 1; end Start;
      procedure Visit is begin Visits := Visits + 1; end Visit;
      procedure Finish is begin Ends := Ends + 1; end Finish;
      procedure Cleanup is begin Drops := Drops + 1; end Cleanup;
      entry Together when Factories >= Target is begin null; end Together;
      entry Third when Factories >= 3 is begin null; end Third;
      entry Gone when Exits > 0 is begin null; end Gone;
      procedure Terminated
        (Cause : TT.Cause_Of_Termination; T : TI.Task_Id; Event : Ada.Exceptions.Exception_Occurrence) is
      begin
         Exits := Exits + 1;
      end Terminated;
      function Created return Natural is (Factories);
      function Exited return Natural is (Exits);
      function Clean return Boolean is
        (Factories = Starts and Starts = Ends and Ends = Drops and Visits = 7 * Starts);
   end Meter;
   type Guard is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Finalize (Self : in out Guard) is
   begin
      Meter.Cleanup;
      if Mode = Finalizing then
         raise Program_Error with "private";
      end if;
   end Finalize;
   type Choice is record
      Shares, Signal : Positive;
   end record;
   type Sizes is array (Integer range <>) of Positive;
   function Shape (Values : Sizes) return Market.Optimization.Extents is
     (case Mode is
         when Large => [4 => 4096, 5 .. 19 => 1],
         when Empty => [0, 2],
         when Scalar => [],
         when others => [4 => Values'Length, 5 => 2]);
   function Field (Values : Sizes; Axis : Positive; Index : Natural) return String is
     (if Mode = Large then (if Index = 0 then Axis'Image else Index'Image)
      elsif Index = 0 then (if Axis = 1 then "shares" else "signal")
      elsif Axis = 1 then Values (Values'First + Index - 1)'Image else Index'Image);
   function Build (Values : Sizes; Indices : Market.Optimization.Coordinates) return Choice is
   begin
      pragma Assert (TI.Current_Task = Driver);
      Built := Built + 1;
      return (if Mode = Large then (Indices (1), 1) elsif Mode = Scalar then (3, 1)
              else (Values (Values'First + Indices (1) - 1), Indices (2)));
   end Build;
   function Encode (Item : Choice) return String is (Item.Shares'Image & Item.Signal'Image);
   function Admit (Item : Choice; Settings : Market.Backtest.Intraday.Portfolios.Configuration)
                   return Boolean is (Mode /= Excluded and Item /= (3, 2));
   package Sweep is new Market.Optimization.Intraday_Sweeps
     (Choice, Sizes, Shape, Field, Build, Encode, Admit);

   package O renames Market.Optimization;
   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Life : Guard;
      Pick : Choice;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Meter.Start;
      if Mode = Starting then raise Constraint_Error with "private"; end if;
   end Start;
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      Meter.Visit;
      if Mode = Processing then raise Constraint_Error with "private"; end if;
      if Mode /= Large and then Market.Replay.Intraday.Information (Batch).Sequence = Self.Pick.Signal + 1 then
         Market.Strategies.Intraday.Set_Target
           (Decisions, 1, Market.Replay.Intraday.Key_At (Batch, 1), Market.Strategies.Quantity (Self.Pick.Shares));
      end if;
   end On_Release;
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
      use Market.Strategies;
   begin
      Meter.Finish;
      if Mode = Finishing then raise Constraint_Error with "private"; end if;
   end Finish;

   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased Market.Replay.Intraday.Snapshot;
   Values : constant Sizes (-2 .. 0) := [3, 6, 10];
   function Create (Item : Choice; Finance : Market.Backtest.Intraday.Portfolios.Configuration)
                    return Market.Strategies.Intraday.Strategy'Class is
   begin
      pragma Assert (Built = (case Mode is when Large => 4096, when Scalar => 1, when others => 6), "early factory");
      pragma Assert (Item /= (3, 2), "excluded factory");
      Meter.Arrive (if Mode = Large then Item.Shares else
                      (case Item.Shares is when 3 => 0, when 6 => 2, when others => 4) + Item.Signal);
      Meter.Together;
      if Mode = Reverse_Order and Item = (3, 1) and TI.Current_Task /= Driver then
         Meter.Third;
      elsif Mode in Dual | Stop then
         if Item = (3, 1) then
            Meter.Gone;
            if Mode = Dual then raise Constraint_Error with "private"; end if;
         elsif Item = (6, 1) then
            raise Program_Error with "private";
         end if;
      elsif Mode = Factory then
         raise Constraint_Error with "private";
      end if;
      return R : Rule do
         R.Pick := Item;
      end return;
   end Create;
   function Run (Policy : O.Execution_Policy; Cells : Natural := 35) return Sweep.Experiment is
   begin
      Built := 0;
      return Sweep.Run_Fixed
        (Values, (To_Unbounded_String ("once"), To_Unbounded_String ("1"), To_Unbounded_String ("omit-3-2")),
         (if Mode = Large then (4096, 4096 * 7) else (6, 42)), Input'Access,
         (Market.Backtest.Money.Parse ("100"), 10.0, (Market.Backtest.Money.Parse ("1"), 0), 0,
          Market.Backtest.Intraday.Portfolios.Cash_Constrained_Next_Eligible_Minute_Open),
         250, Create'Access, Policy, True, (Mode /= Large, Cells));
   end Run;
   procedure Check (Requested, Capacity, Expected : Positive; Kind : Scenario := Normal) is
   begin
      Mode := Kind;
      Arm;
      Meter.Reset (0);
      declare
         Reference : constant Sweep.Experiment := Run (O.Sequential);
         use type Sweep.Candidate, Market.Backtest.Intraday.Performance.Observation;
      begin
         pragma Assert (Sweep.Worker_Statistics (Reference).Effective_Workers = 0);
         pragma Assert (Threads = 0 and Meter.Clean, "caller task");
         Meter.Reset (Expected);
         declare
            E : constant Sweep.Experiment := Run (O.Parallel (Requested, Capacity));
         begin
            pragma Assert (Threads = Interfaces.C.int (Expected) and Meter.Exited = Expected, "worker count");
            pragma Assert (Sweep.Worker_Statistics (E).Effective_Workers = Expected, "effective count");
            pragma Assert (Meter.Clean and Meter.Created = (if Kind = Large then 4096 else 5), "dispatch");
            pragma Assert (Sweep.Definition_ID (Reference) = Sweep.Definition_ID (E), "policy identity");
            for I in 1 .. Sweep.Count (Reference) loop
               pragma Assert (Sweep.Candidate_At (E, I) = Sweep.Candidate_At (Reference, I), "ordered assembly");
               pragma Assert (Sweep.Mark_Count (E, I) = Sweep.Mark_Count (Reference, I), "capture");
               for J in 1 .. Sweep.Mark_Count (Reference, I) loop
                  pragma Assert (Sweep.Mark_At (E, I, J) = Sweep.Mark_At (Reference, I, J), "capture content");
               end loop;
            end loop;
            if Kind /= Large then
               pragma Assert (Sweep.Replay_ID (E) =
                 "a6b5f8cc0f0a97e1b4f364cf0a5a543a8928db0c6a380b12f7c40fa0dbc2c25f");
               pragma Assert (Sweep.Definition_ID (E) =
                 "a9f94a87051e400010861232b04aab64e479b4622475954fb79056dde149c700");
               pragma Assert (Sweep.Result_ID (E) = "1750b733ff733b48fb05991c1aeaa7180bdcbe0a86a0f9d2d7e6e880bf9c8f03", "ordered identity");
               for I in 1 .. 6 loop
                  pragma Assert (Sweep.Mark_Count (E, I) = (if I = 2 then 0 else 6), "capture");
               end loop;
            end if;
         end;
      end;
   end Check;
   procedure Reject (Kind : Scenario; Thread, Block : Interfaces.C.int := 0;
                     Capacity : Positive := 14; Cells : Natural := 35) is
      use Ada.Exceptions, Ada.Strings.Fixed;
      N : constant Positive := (if Kind in Factory .. Finalizing then 1 else 2);
   begin
      Mode := Kind;
      Arm (Block, Thread);
      Meter.Reset (N);
      begin
         declare
            E : constant Sweep.Experiment := Run (O.Parallel (N, Capacity), Cells);
         begin
            raise Program_Error with "missing failure";
         end;
      exception
         when O.Invalid_Execution_Policy => pragma Assert (Capacity = 6 and Threads = 0);
         when O.Limit_Exceeded => pragma Assert (Cells = 34 and Threads = 0);
         when F : Sweep.Worker_Startup_Failure =>
            pragma Assert (Thread + Block > 0 and Meter.Created = 0);
            if Block > 0 then
               pragma Assert (Control_Blocks = Block and Threads = 0 and Meter.Exited = 0);
               pragma Assert (Exception_Message (F) = "worker_startup cause=STORAGE_ERROR");
            else
               pragma Assert (Threads = 2 and Meter.Exited = 1);
               pragma Assert (Exception_Message (F) = "worker_startup cause=TASKING_ERROR");
            end if;
         when F : Sweep.Candidate_Failure =>
            pragma Assert (Index (Exception_Message (F), "TASKING_ERROR") = 0, "propagation");
            pragma Assert (Kind /= Normal and Meter.Exited = N and Index (Exception_Message (F), "private") = 0);
            pragma Assert (Meter.Created = N, "dispatch closed");
            pragma Assert (Index (Exception_Message (F), (if Kind = Stop then "ordinal=3" else "ordinal=1")) > 0,
                           "lowest failure");
      end;
      Check (2, 14, 2);
   end Reject;
begin
   TT.Set_Dependents_Fallback_Handler (Meter.Terminated'Unrestricted_Access);
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (29), Stamp (36)));
   Market.Replay.Intraday.Admit
     (Input, (Stamp (29), Stamp (30), Stamp (35), 0, Stamp (36), Market.Replay.Allow_Missing),
      Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("A")], Read'Access);
   --  Only disposable builds inject faults. Require exact, sanitized diagnostics
   --  after both workers have exited, then reuse this same admitted snapshot.
   if Ada.Command_Line.Argument_Count = 3 and then Ada.Command_Line.Argument (1) = "inject" then
      for I in 1 .. Positive'Value (Ada.Command_Line.Argument (2)) loop
         Arm;
         Meter.Reset (2);
         begin
            declare
               E : constant Sweep.Experiment := Run (O.Parallel (2));
            begin
               raise Program_Error with "missing injection";
            end;
         exception
            when F : Sweep.Candidate_Failure =>
               pragma Assert (Threads = 2 and Meter.Created >= 2 and Meter.Exited = 2);
               pragma Assert (Ada.Exceptions.Exception_Message (F) =
                 "execution ordinal=" & Ada.Command_Line.Argument (3) & " cause=CONSTRAINT_ERROR");
         end;
         Check (3, 21, 3);
      end loop;
      Ada.Text_IO.Put_Line ("injection recovered");
      return;
   end if;
   for J in 0 .. 5 loop
      Check (2 ** J, 35, Positive'Min (5, 2 ** J));
   end loop;
   Check (2, 14, 2, Reverse_Order);
   for C in 7 .. 21 loop
      Check (8, C, C / 7);
   end loop;
   Reject (Normal, Capacity => 6);
   Reject (Normal, Cells => 34);
   Reject (Normal, Thread => 1);
   Reject (Normal, Thread => 2);
   if Check_Control_Blocks then Reject (Normal, Block => 2); end if;
   for Kind in Dual .. Finalizing loop
      Reject (Kind);
   end loop;
   for Kind in Excluded .. Scalar loop
      if Kind /= Large then
         Mode := Kind;
         Arm;
         Meter.Reset (0);
         declare
            E : constant Sweep.Experiment := Run (O.Parallel (32));
         begin
            pragma Assert (Sweep.Worker_Statistics (E).Effective_Workers = Boolean'Pos (Kind = Scalar));
            pragma Assert (Threads = Boolean'Pos (Kind = Scalar) and Meter.Created = Meter.Exited);
         end;
      end if;
   end loop;
   Check (32, 224, 32, Large);
   Ada.Text_IO.Put_Line ("minute parallel passed");
end Test_Optimization_Minute_Parallel;

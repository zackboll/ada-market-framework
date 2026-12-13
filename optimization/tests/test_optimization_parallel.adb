--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Exceptions;
with Ada.Finalization;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Task_Identification;
with Ada.Task_Termination;
with Ada.Text_IO;
with Interfaces.C;
with Market.Backtest.Money;
with Market.Backtest.Portfolios;
with Market.Optimization.Sweeps;
with Market.Optimization.Analysis.From_Sweeps;
with Market.Replay;
with Market.Strategies;
with Optimization_Allocation;
with Optimization_Data;

procedure Test_Optimization_Parallel is
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package O renames Market.Optimization;
   package Analysis renames O.Analysis;
   package R renames Market.Replay;
   package S renames Market.Strategies;
   package TT renames Ada.Task_Termination;
   use type Ada.Task_Identification.Task_Id, Interfaces.C.int, S.Run_Outcome, R.Phase, BT.Money.Amount;

   procedure Arm (Control_Block, Thread : Interfaces.C.int := 0)
     with Import, Convention => C, External_Name => "arm_worker_fault";
   function Control_Blocks return Interfaces.C.int
     with Import, Convention => C, External_Name => "worker_control_blocks";
   function Threads return Interfaces.C.int
     with Import, Convention => C, External_Name => "worker_threads";
   Check_Control_Blocks : constant Boolean := Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = "pinned";

   Input : aliased R.Snapshot;
   Openings : BT.Execution_Schedule (5 .. 28);
   Reads : Natural;
   Cost : constant := 2 * 24;
   Finance : constant P.Configuration := Optimization_Data.Finance;
   Limits : constant O.Budget := (64, 64 * Cost);
   Driver : constant Ada.Task_Identification.Task_Id := Ada.Task_Identification.Current_Task;
   Fault, Later_Fault : exception;
   Secret : constant String := "synthetic-private-message-must-not-escape";
   type Scenario is (Normal, Rendezvous_All, Reverse_Completion, Fail_Build, Fail_Initialize, Fail_Factory,
                     Fail_Start, Fail_Release, Fail_Finish, Fail_Finalize, Two_Failures);
   Mode : Scenario;
   type Parameters is record
      ID : Positive;
      Text : Unbounded_String;
   end record;
   type Axes is record
      Size : Natural;
      Exclude_Even : Boolean := False;
      Exclude_All : Boolean := False;
   end record;
   Exclusions : Axes;

   function Number (Value : Natural) return String is (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));
   function Shape (Values : Axes) return O.Extents is ([Values.Size]);
   function Field (Values : Axes; Axis : Positive; Index : Natural) return String is
      pragma Unreferenced (Values, Axis);
   begin
      pragma Assert (Ada.Task_Identification.Current_Task = Driver);
      return (if Index = 0 then "position" else Number (Index));
   end Field;
   function Build (Values : Axes; At_Index : O.Coordinates) return Parameters is
      pragma Unreferenced (Values);
   begin
      pragma Assert (Ada.Task_Identification.Current_Task = Driver);
      if Mode = Fail_Build and then At_Index (1) = 3 then
         raise Fault with Secret;
      end if;
      return (At_Index (1), To_Unbounded_String (Number (At_Index (1))));
   end Build;
   function Canonical (Item : Parameters) return String is (To_String (Item.Text));
   function Admit (Item : Parameters; Settings : P.Configuration) return Boolean is
      pragma Unreferenced (Settings);
   begin
      pragma Assert (Ada.Task_Identification.Current_Task = Driver);
      return not Exclusions.Exclude_All and then (not Exclusions.Exclude_Even or else Item.ID mod 2 /= 0);
   end Admit;

   type Ordinal_Set is array (1 .. 64) of Boolean;
   protected Monitor is
      procedure Reset (Expected : Natural);
      procedure Construct;
      procedure Configure (ID : Positive);
      procedure Dispose;
      procedure Enter_Start;
      procedure Finish (Outcome : S.Run_Outcome);
      entry All_Workers;
      entry Third_Started;
      entry Worker_Exited;
      procedure Terminated
        (Cause : TT.Cause_Of_Termination; T : Ada.Task_Identification.Task_Id;
         Event : Ada.Exceptions.Exception_Occurrence);
      function Seen return Ordinal_Set;
      function Peak return Natural;
      function Live return Natural;
      function Exited return Natural;
      function Starts return Natural;
      function Finishes return Natural;
      function Failed return Natural;
   private
      Arrived : Ordinal_Set := (others => False);
      Active, Max_Active, Target, Started, Finished, Failures, Exits : Natural := 0;
   end Monitor;

   protected body Monitor is
      procedure Reset (Expected : Natural) is
      begin
         pragma Assert (Active = 0);
         Arrived := (others => False);
         Max_Active := 0;
         Target := Expected;
         Started := 0;
         Finished := 0;
         Failures := 0;
         Exits := 0;
      end Reset;
      procedure Construct is
      begin
         Active := Active + 1;
         Max_Active := Natural'Max (Max_Active, Active);
         pragma Assert (Active <= Target);
      end Construct;
      procedure Configure (ID : Positive) is
      begin
         pragma Assert (not Arrived (ID));
         Arrived (ID) := True;
      end Configure;
      procedure Dispose is
      begin
         Active := Active - 1;
      end Dispose;
      procedure Enter_Start is
      begin
         Started := Started + 1;
      end Enter_Start;
      procedure Finish (Outcome : S.Run_Outcome) is
      begin
         Finished := Finished + 1;
         if Outcome = S.Failed then
            Failures := Failures + 1;
         end if;
      end Finish;
      entry All_Workers when Started >= Target is
      begin
         null;
      end All_Workers;
      entry Third_Started when Arrived (3) is
      begin
         null;
      end Third_Started;
      entry Worker_Exited when Exits /= 0 is
      begin
         null;
      end Worker_Exited;
      procedure Terminated
        (Cause : TT.Cause_Of_Termination; T : Ada.Task_Identification.Task_Id;
         Event : Ada.Exceptions.Exception_Occurrence) is
         pragma Unreferenced (Cause, T, Event);
      begin
         Exits := Exits + 1;
      end Terminated;
      function Seen return Ordinal_Set is (Arrived);
      function Peak return Natural is (Max_Active);
      function Live return Natural is (Active);
      function Exited return Natural is (Exits);
      function Starts return Natural is (Started);
      function Finishes return Natural is (Finished);
      function Failed return Natural is (Failures);
   end Monitor;

   type Resource is new Ada.Finalization.Limited_Controlled with record
      ID : Natural := 0;
   end record;
   overriding procedure Initialize (Item : in out Resource);
   overriding procedure Finalize (Item : in out Resource);
   overriding procedure Initialize (Item : in out Resource) is
   begin
      if Mode = Fail_Initialize then
         raise Fault with Secret;
      end if;
      Monitor.Construct;
   end Initialize;
   overriding procedure Finalize (Item : in out Resource) is
   begin
      --  In this scenario every Initialize raises before acquiring anything;
      --  do not assume a partially initialized extended return's fields exist.
      if Mode /= Fail_Initialize then
         Monitor.Dispose;
      end if;
      if Mode = Fail_Finalize and then Item.ID = 1 then
         raise Fault with Secret;
      end if;
   end Finalize;

   type Instance is limited new S.Strategy with record
      Owned : Resource;
      ID : Positive;
      Releases : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Instance);
   overriding procedure On_Release (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Instance) is
   begin
      Monitor.Enter_Start;
      pragma Assert (Self.Releases = 0);
      case Mode is
         when Rendezvous_All => Monitor.All_Workers;
         when Reverse_Completion =>
            if Self.ID <= 2 then
               --  A claim does not imply the strategy was constructed. Make
               --  both instances live before ordinal 2 can complete.
               Monitor.All_Workers;
            end if;
            if Self.ID = 1 then
               Monitor.Third_Started; -- Ordinal 2 has already been published by the only other worker.
            end if;
         when Two_Failures =>
            Monitor.All_Workers;
            if Self.ID = 1 then
               Monitor.Worker_Exited; -- 2 has unwound, recorded failure and terminated.
               raise Fault with Secret;
            else
               raise Later_Fault with Secret;
            end if;
         when Fail_Start => raise Fault with Secret;
         when others => null;
      end case;
   end Start;
   overriding procedure On_Release (Self : in out Instance; Batch : R.Batch; Decisions : in out S.Decision_Set) is
      Info : constant R.Release := R.Information (Batch);
   begin
      Self.Releases := Self.Releases + 1;
      pragma Assert (Self.Releases = Info.Sequence);
      if Mode = Fail_Release and then Info.Sequence = 3 then
         raise Fault with Secret;
      end if;
      if Info.Stage = R.Evaluation then
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) then
               S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                             (if Info.Sequence mod 3 = 0 then 0.0 else S.Target_Quantity (Self.ID)));
            end if;
         end loop;
      end if;
   end On_Release;
   overriding procedure Finish (Self : in out Instance; Outcome : S.Run_Outcome) is
   begin
      Monitor.Finish (Outcome);
      pragma Assert (Outcome = S.Failed or else Self.Releases = Openings'Length);
      if Mode in Fail_Finish | Fail_Release then
         raise Later_Fault with Secret;
      end if;
   end Finish;

   package Sweep is new O.Sweeps (Parameters, Axes, Shape, Field, Build, Canonical, Admit);

   procedure Compare_Analysis (Left, Right : Analysis.Summary_Set) is
      use Analysis;
      Rules : constant Filters := (Stale_Valuations => (Minimize, (Counter, 7)), others => <>);
      By : constant Objectives := [(Sharpe, Maximize), (Net_Profit, Maximize), (Commissions, Minimize)];
      A : constant Assessment := Evaluate (Left, Rules);
      B : constant Assessment := Evaluate (Right, Rules);
      R1 : constant Selection := Rank (A, By);
      R2 : constant Selection := Rank (B, By);
      P1 : constant Selection := Pareto (A, By);
      P2 : constant Selection := Pareto (B, By);
   begin
      pragma Assert (Origin (A) = Origin (B) and Count (R1) = Count (R2) and Count (P1) = Count (P2));
      for I in 1 .. O.Count (Grid_Of (A)) loop
         pragma Assert (Status_At (R1, I) = Status_At (R2, I));
         pragma Assert (for all Name in Metric_Name => Value_At (A, I, Name) = Value_At (B, I, Name));
         pragma Assert (Neighborhood (A, I, (Net_Profit, Maximize), (Monetary, 0)) =
                        Neighborhood (B, I, (Net_Profit, Maximize), (Monetary, 0)));
      end loop;
      pragma Assert (for all I in 1 .. Count (R1) => Ordinal_At (R1, I) = Ordinal_At (R2, I));
      pragma Assert (for all I in 1 .. Count (P1) => Ordinal_At (P1, I) = Ordinal_At (P2, I));
   end Compare_Analysis;
   use type Sweep.Candidate;
   Source : constant Sweep.Provenance :=
     (To_Unbounded_String ("parallel-test"), To_Unbounded_String ("1"), To_Unbounded_String ("test-rule-v1"));
   function Create (Item : Parameters; Settings : P.Configuration) return S.Strategy'Class is
      pragma Unreferenced (Settings);
   begin
      pragma Assert (To_String (Item.Text) = Number (Item.ID));
      return Self : Instance do
         Monitor.Configure (Item.ID);
         Self.Owned.ID := Item.ID;
         Self.ID := Item.ID;
         if Mode = Fail_Factory then
            raise Fault with Secret;
         end if;
      end return;
   end Create;

   procedure Prepare (Values : Axes; Kind : Scenario; Effective : Natural) is
   begin
      Mode := Kind;
      Exclusions := Values;
      Monitor.Reset (Effective);
      Arm;
   end Prepare;

   procedure Compare (Values : Axes; Workers, Effective : Natural; Kind : Scenario := Normal;
                      Capacity : Positive := O.Max_Concurrent_Workload) is
   begin
      Prepare (Values, Normal, 1);
      declare
         Seq : constant Sweep.Experiment := Sweep.Run_Fixed
           (Values, Source, Limits, Input'Access, Openings, Finance, Create'Access);
      begin
         pragma Assert (Control_Blocks = 0 and then Threads = 0 and then Monitor.Live = 0);
         Prepare (Values, Kind, Effective);
         declare
            Par : constant Sweep.Experiment := Sweep.Run_Fixed
              (Values, Source, Limits, Input'Access, Openings, Finance, Create'Access,
               O.Parallel (Workers, Capacity), Measure => Kind /= Normal);
            Stats : constant Sweep.Wall_Timings := Sweep.Execution_Statistics (Par);
            Seen : constant Ordinal_Set := Monitor.Seen;
            package Projection is new Analysis.From_Sweeps (Sweep);
            Starts : constant Natural := Monitor.Starts;
            Finishes : constant Natural := Monitor.Finishes;
         begin
            pragma Assert (Sweep.Result_ID (Seq) = Sweep.Result_ID (Par) and then
                           Sweep.Definition_ID (Seq) = Sweep.Definition_ID (Par) and then
                           Sweep.Replay_ID (Seq) = Sweep.Replay_ID (Par) and then
                           Sweep.Opening_ID (Seq) = Sweep.Opening_ID (Par) and then
                           Sweep.Completed (Seq) = Sweep.Completed (Par) and then Sweep.Count (Par) = Values.Size);
            Compare_Analysis (Projection.Capture (Seq), Projection.Capture (Par));
            pragma Assert (Monitor.Starts = Starts and Monitor.Finishes = Finishes and Monitor.Seen = Seen);
            for Ordinal in 1 .. Values.Size loop
               declare
                  Row : constant Sweep.Candidate := Sweep.Candidate_At (Par, Ordinal);
               begin
                  pragma Assert (Row.Ordinal = Ordinal and then Row = Sweep.Candidate_At (Seq, Ordinal));
                  pragma Assert (Seen (Ordinal) = Row.Result.Executed and then
                    Seen (Ordinal) = (not Values.Exclude_All and then (not Values.Exclude_Even or else Ordinal mod 2 /= 0)));
               end;
            end loop;
            pragma Assert (Stats.Effective_Workers = Effective and then Threads = Interfaces.C.int (Effective)
                           and then Monitor.Exited = Effective);
            pragma Assert (if Check_Control_Blocks then Control_Blocks = Interfaces.C.int (Effective));
            pragma Assert (Monitor.Live = 0 and then Monitor.Peak <= Effective);
            pragma Assert (if Kind in Rendezvous_All | Reverse_Completion then Monitor.Peak = Effective);
            pragma Assert (if Stats.Measured then Stats.Total >= Stats.Preflight and then
              Stats.Worker_Startup >= 0.0 and then Stats.Worker_Shutdown >= 0.0 and then Stats.Candidates_Per_Second > 0.0
              else Stats.Total = 0.0 and then Sweep.Profile (Par).Trace_Hashing = 0.0);
         end;
      end;
   end Compare;

   procedure Expect_Failure (Kind : Scenario; Expected : String; Starts, Finishes, Failed : Natural) is
      Workers : constant Positive := (if Kind = Two_Failures then 2 else 1);
   begin
      Prepare ((8, False, False), Kind, Workers);
      declare
         E : constant Sweep.Experiment := Sweep.Run_Fixed
           (Exclusions, Source, Limits, Input'Access, Openings, Finance, Create'Access, O.Parallel (Workers));
      begin
         raise Program_Error with Sweep.Result_ID (E);
      end;
   exception
      when Event : Sweep.Candidate_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Event) = Expected,
                        Kind'Image & ": expected " & Expected & "; got " & Ada.Exceptions.Exception_Message (Event));
         pragma Assert (Monitor.Live = 0 and then Monitor.Exited = (if Kind = Fail_Build then 0 else Workers));
         pragma Assert (Monitor.Starts = Starts and then Monitor.Finishes = Finishes and then Monitor.Failed = Failed);
         pragma Assert (Threads = (if Kind = Fail_Build then 0 else Interfaces.C.int (Workers)));
         pragma Assert (not Monitor.Seen (3) and then (if Kind /= Two_Failures then not Monitor.Seen (2)));
   end Expect_Failure;

   procedure Startup_Fault (Control_Block, Thread : Interfaces.C.int; Cause : String) is
   begin
      Prepare ((8, False, False), Normal, 0);
      Arm (Control_Block, Thread);
      declare
         E : constant Sweep.Experiment := Sweep.Run_Fixed
           (Exclusions, Source, Limits, Input'Access, Openings, Finance, Create'Access, O.Parallel (3));
      begin
         raise Program_Error with Sweep.Result_ID (E);
      end;
   exception
      when Event : Sweep.Worker_Startup_Failure =>
         pragma Assert (Ada.Exceptions.Exception_Message (Event) = "worker_startup cause=" & Cause);
         pragma Assert (Monitor.Peak = 0 and then Monitor.Starts = 0 and then Monitor.Live = 0);
         if Control_Block /= 0 then
            pragma Assert (Control_Blocks = Control_Block and then Threads = 0 and then Monitor.Exited = 0);
         else
            pragma Assert (Threads = 3 and then Monitor.Exited = 2);
         end if;
   end Startup_Fault;

   procedure Bad_Policy (Workers, Capacity : Integer) is
   begin
      declare
         Policy : constant O.Execution_Policy := O.Parallel (Workers, Capacity);
         E : constant Sweep.Experiment := Sweep.Run_Fixed
           (Exclusions, Source, Limits, Input'Access, Openings, Finance, Create'Access, Policy);
      begin
         raise Program_Error with Sweep.Result_ID (E);
      end;
   exception
      when O.Invalid_Execution_Policy => pragma Assert (Control_Blocks = 0 and then Threads = 0 and then Monitor.Peak = 0);
   end Bad_Policy;

   Fault_Name : constant String := Ada.Exceptions.Exception_Name (Fault'Identity);
   Later_Name : constant String := Ada.Exceptions.Exception_Name (Later_Fault'Identity);
   Execution_Error : constant String := "execution ordinal=1 cause=";
begin
   TT.Set_Dependents_Fallback_Handler (Monitor.Terminated'Unrestricted_Access);
   Optimization_Data.Generate (Input, Openings, 2, Reads, Missing => True);
   Prepare ((8, False, False), Normal, 0);
   Bad_Policy (0, Cost);
   Bad_Policy (-1, Cost);
   Bad_Policy (O.Max_Workers + 1, Cost);
   Bad_Policy (1, 0);
   Bad_Policy (1, O.Max_Concurrent_Workload + 1);
   Bad_Policy (1, Cost - 1);
   Compare ((0, False, False), 32, 0, Capacity => 1);
   Compare ((8, False, True), 32, 0, Capacity => 1);
   Compare ((1, False, False), 32, 1);
   Compare ((16, True, False), 1, 1);
   Compare ((6, True, False), 16, 3, Rendezvous_All);
   Compare ((42, False, False), 32, 32, Rendezvous_All);
   Compare ((8, False, False), 2, 2, Reverse_Completion);
   Compare ((20, False, False), 16, 2, Rendezvous_All, Capacity => 2 * Cost);

   Expect_Failure (Fail_Build, "build ordinal=3 cause=" & Fault_Name, 0, 0, 0);
   Expect_Failure (Fail_Initialize, Execution_Error & Fault_Name, 0, 0, 0);
   Expect_Failure (Fail_Factory, Execution_Error & Fault_Name, 0, 0, 0);
   Expect_Failure (Fail_Start, Execution_Error & Fault_Name, 1, 1, 1);
   Expect_Failure (Fail_Release, Execution_Error & Fault_Name, 1, 1, 1);
   Expect_Failure (Fail_Finish, Execution_Error & Later_Name, 1, 1, 0);
   --  Ada converts an exception propagated by controlled finalization to Program_Error.
   Expect_Failure (Fail_Finalize, Execution_Error & "PROGRAM_ERROR", 1, 1, 0);
   Expect_Failure (Two_Failures, Execution_Error & Fault_Name, 2, 2, 2);
   if Check_Control_Blocks then
      Startup_Fault (2, 0, "STORAGE_ERROR");
   end if;
   Startup_Fault (0, 2, "TASKING_ERROR");
   Compare ((8, True, False), 4, 4, Rendezvous_All);

   declare
      package Demo renames Optimization_Allocation;
      package A renames Demo.Sweep;
      package Projection is new Analysis.From_Sweeps (A);
      use type A.Candidate;
      Values : constant Demo.Axes := (1, 1, 2, 2, [2], [4], [2_000, 4_000], [0, 9_000], 5_000, 9_000);
      Provenance : constant A.Provenance := (Source.Strategy, Source.Version, Source.Policy);
      Seq : constant A.Experiment := Demo.Run (Values, Provenance, Limits, Input'Access, Openings, Finance);
      --  Tight funding and a distinct open make at least one close-sized
      --  target remain outstanding in the unchanged portfolio engine.
      Tight : constant P.Configuration := (Finance with delta Starting_Capital => Finance.Starting_Capital / 20);
      Pending : constant A.Experiment := Demo.Run (Values, Provenance, Limits, Input'Access, Openings, Tight);
      Pending_Par : constant A.Experiment := Demo.Run
        (Values, Provenance, Limits, Input'Access, Openings, Tight, Execution => O.Parallel (4));
      Observed_Pending : Boolean := False;
   begin
      pragma Assert (A.Result_ID (Pending) = A.Result_ID (Pending_Par));
      Compare_Analysis (Projection.Capture (Pending), Projection.Capture (Pending_Par));
      for Ordinal in 1 .. A.Count (Pending) loop
         declare
            Row : constant A.Candidate := A.Candidate_At (Pending, Ordinal);
         begin
            pragma Assert (Row = A.Candidate_At (Pending_Par, Ordinal));
            Observed_Pending := Observed_Pending or else Row.Result.Report.Cash_Deferrals > 0 or else
              Row.Result.Report.Unresolved_Targets > 0;
         end;
      end loop;
      pragma Assert (Observed_Pending);
      for Workers in 1 .. 4 loop
         declare
            Par : constant A.Experiment := Demo.Run
              (Values, Provenance, Limits, Input'Access, Openings, Finance, Execution => O.Parallel (Workers));
         begin
            pragma Assert (A.Result_ID (Par) = A.Result_ID (Seq) and then A.Definition_ID (Par) = A.Definition_ID (Seq));
            Compare_Analysis (Projection.Capture (Seq), Projection.Capture (Par));
            for Ordinal in 1 .. A.Count (Seq) loop
               pragma Assert (A.Candidate_At (Par, Ordinal) = A.Candidate_At (Seq, Ordinal));
            end loop;
            pragma Assert (A.Candidate_At (Par, 1).Result.Report.Buys > 0 and then
                           A.Candidate_At (Par, 1).Result.Trace /= A.Candidate_At (Par, 2).Result.Trace);
         end;
      end loop;
   end;
   TT.Set_Dependents_Fallback_Handler (null);
   pragma Assert (Reads = 2 and then Monitor.Live = 0);
   Ada.Text_IO.Put_Line ("parallel qualification passed");
end Test_Optimization_Parallel;
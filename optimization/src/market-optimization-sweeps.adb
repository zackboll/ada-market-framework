--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Ordered_Sets;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with System;

package body Market.Optimization.Sweeps is
   package P renames Backtest.Portfolios;
   package H renames GNAT.SHA256;
   function Encode (Item : Parameters; Ordinal : Natural) return String;
   function Encode_Parameter_ID (Text : String) return Digest;
   use Ada.Real_Time;
   use Ada.Strings.Unbounded;

   --  Digests already used, for duplicate detection.
   package Seen is new Ada.Containers.Ordered_Sets (Digest);

   function Trim (Value : String) return String is
     (Ada.Strings.Fixed.Trim (Value, Ada.Strings.Left));

   --  Adds one length-prefixed field ("<length>:<bytes>"), so concatenated fields
   --  cannot be confused. The digests built from frames are listed in
   --  docs/optimization.md.
   procedure Frame (Hash : in out H.Context; Value : String) is
   begin
      H.Update (Hash, Trim (Value'Length'Image) & ":" & Value);
   end Frame;

   --  Returns Value if it is valid canonical text: 1 .. Max_Text printable ASCII
   --  characters.
   function Checked (Value : String) return String is
   begin
      if Value'Length not in 1 .. Max_Text or else
        (for some Ch of Value => Ch not in ' ' .. '~')
      then
         raise Invalid_Definition with "invalid_canonical_text";
      end if;
      return Value;
   end Checked;

   --  Tests the length before converting, so an overlong value is not copied.
   function Checked (Value : Unbounded_String) return String is
   begin
      if Length (Value) not in 1 .. Max_Text then
         raise Invalid_Definition with "invalid_canonical_text";
      end if;
      return Checked (To_String (Value));
   end Checked;

   --  Adds Value to Set, raising Invalid_Definition with Reason if present.
   procedure Insert_Unique (Set : in out Seen.Set; Value : Digest; Reason : String) is
      Position : Seen.Cursor;
      Inserted : Boolean;
   begin
      Set.Insert (Value, Position, Inserted);
      if not Inserted then
         raise Invalid_Definition with Reason;
      end if;
   end Insert_Unique;

   --  Identity of the opening schedule: each opening's day and time, in order.
   function Schedule_Digest (Schedule : Backtest.Execution_Schedule) return Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-opening-schedule-v1");
      Frame (Hash, Trim (Schedule'Length'Image));
      for Opening of Schedule loop
         Frame (Hash, Opening.Day);
         Frame (Hash, Opening.Opens_At);
      end loop;
      return H.Digest (Hash);
   end Schedule_Digest;

   --  Starts the hash of every setting shared by all candidates: provenance
   --  (without the policy, which enters the definition), mode, model, engine
   --  versions, analytics convention, capital, ceiling, costs and annualization.
   --  Returns the context, not a digest; the caller finishes it.
   function Assumptions
     (Source : Provenance; Settings : P.Configuration; With_Account : Boolean) return H.Context
   is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, Checked (Source.Strategy));
      Frame (Hash, Checked (Source.Version));
      Frame (Hash, (if With_Account then "account" else "fixed"));
      Frame (Hash, (case Settings.Model is when P.Cash_Constrained_Next_Open => "cash-constrained-next-open"));
      Frame (Hash, Trim (P.Execution_Version'Image));
      Frame (Hash, Trim (P.Accounting_Version'Image));
      Frame (Hash, "scheduled-sample-returns-zero-risk-free-act365-v1");
      Frame (Hash, Trim (Settings.Starting_Capital'Image));
      Frame (Hash, Trim (Settings.Ceiling'Image));
      Frame (Hash, Trim (Settings.Commission.Fixed'Image));
      Frame (Hash, Trim (Settings.Commission.Rate'Image));
      Frame (Hash, Trim (Settings.Slippage'Image));
      Frame (Hash, Trim (Settings.Periods'Image));
      return Hash;
   end Assumptions;

   --  Converts a callback or run failure into Candidate_Failure. The message keeps
   --  only the exception name, not the caller's possibly private message.
   procedure Fail (Stage : String; Ordinal : Natural; Fault : Ada.Exceptions.Exception_Occurrence)
     with No_Return;

   procedure Fail (Stage : String; Ordinal : Natural; Fault : Ada.Exceptions.Exception_Occurrence) is
   begin
      raise Candidate_Failure with Stage & " ordinal=" & Trim (Ordinal'Image) &
        " cause=" & Ada.Exceptions.Exception_Name (Fault);
   end Fail;

   --  Validate the raw shape before computing a candidate count or starting a sweep.
   function Checked_Grid (Values : Axes) return Grid is
      function Read_Shape return Extents is
      begin
         return Shape (Values);
      exception
         when Fault : others => Fail ("shape", 0, Fault);
      end Read_Shape;
   begin
      return Create_Grid (Read_Shape);
   end Checked_Grid;

   function Candidate_Count (Values : Axes) return Natural is
     (Count (Checked_Grid (Values)));

   --  Ordinals of the admitted candidates, ascending, in the first Ready elements.
   type Work_List is array (Positive range <>) of Positive;
   --  Result of one candidate in parallel mode. Each worker writes only the slots of
   --  the ordinals it claimed, and the caller reads them only after the join.
   --  @field Result Executed outcome.
   --  @field Timing Per-candidate timings.
   --  @field Cleaned_At Time the candidate's cleanup finished (if measured).
   --  @field Completed The worker finished this candidate.
   type Completion is record
      Result : Outcome;
      Timing : Timings;
      Cleaned_At : Time := Time_First;
      Completed : Boolean := False;
   end record;
   --  Completion of each ordinal.
   type Completions is array (Positive range <>) of Completion;
   --  Heap storage for the completions, freed on every exit of Run_Parallel.
   type Completion_Buffer is access Completions;
   --  Releases the completions.
   procedure Free is new Ada.Unchecked_Deallocation (Completions, Completion_Buffer);

   --  Adds one candidate's timings to the sums.
   procedure Accumulate (Into : in out Timings; From : Timings) is
   begin
      Into.Simulation := Into.Simulation + From.Simulation;
      Into.Trace_Hashing := Into.Trace_Hashing + From.Trace_Hashing;
      Into.Summary := Into.Summary + From.Summary;
   end Accumulate;

   --  The common engine of the run functions. Order of work:
   --  1. Preflight on the caller task: shape and grid limits, the workload budget,
   --     the configuration, the shared assumptions, the definition (replay,
   --     schedule, policy, budget, axes with duplicate checks), then each
   --     candidate's parameters, canonical text, identities and admission. Only
   --     admitted candidates must have distinct configurations. No strategy runs
   --     before the definition identity is complete.
   --  2. The policy check, then sequential or parallel execution of the admitted
   --     ordinals.
   --  3. The completed identity over all rows in ordinal order, whatever the
   --     execution order.
   --  Any failure propagates; finalization of the return object discards the
   --  partial experiment.
   --  Use an anonymous access formal so adapters can borrow their local
   --  dispatch function without extending its accessibility.
   function Execute
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
       Settings : P.Configuration; Execution : Execution_Policy; Measure, With_Account : Boolean; Capture : Capture_Policy;
      Run_One : not null access function
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result)
      return Experiment
   is
       function Stamp return Time is (if Measure then Clock else Time_First);
       Started_At : constant Time := Stamp;

      function Read_Axis (Axis : Positive; Index : Natural) return String is
      begin
         return Axis_Field (Values, Axis, Index);
      exception
         when Fault : others => Fail ("axis", 0, Fault);
      end Read_Axis;


      function Build_Row (Shape : Grid; Ordinal : Positive) return Parameters is
      begin
         return Build (Values, At_Ordinal (Shape, Ordinal));
      exception
         when Fault : others => Fail ("build", Ordinal, Fault);
      end Build_Row;

      function Accepted (Item : Parameters; Ordinal : Positive) return Boolean is
      begin
         return Admit (Item, Settings);
      exception
         when Fault : others => Fail ("validation", Ordinal, Fault);
      end Accepted;

      Shape : constant Grid := Checked_Grid (Values);
      Cost : constant Positive := Positive'Max (1, Replay.Series_Count (Input.all) * Replay.Release_Count (Input.all));

      function Checked_Size return Natural is
         Size : constant Natural := Count (Shape);
      begin
         if Size > Limits.Candidates or else Size > Limits.Slot_Releases / Cost then
            raise Limit_Exceeded with "experiment_budget";
         end if;
         return Size;
      end Checked_Size;

      Size : constant Natural := Checked_Size;
      Definition, Results : H.Context := H.Initial_Context;
      Finance : Digest;
       Work : Work_List (1 .. Size);
       Ready : Natural := 0;

       --  Runs one candidate and computes its trace digest, report and execution
       --  identity. Measured laps split the time into simulation, trace hashing and
       --  summary.
       procedure Execute_Row
         (Row : Candidate; Replay_Hash, Opening_Hash : Digest;
          Result : out Outcome; Timing : in out Timings; Curve : access Curves.Vector := null) is
          Started : Time := Stamp;
         Trace_Hash, Run_Hash : H.Context := H.Initial_Context;
         Trace : Digest;

         procedure Feed_Trace (Bytes : String) is
         begin
            H.Update (Trace_Hash, Bytes);
         end Feed_Trace;

         procedure Lap (Total : in out Duration) is
         begin
            if Measure then
               declare
                  Now : constant Time := Clock;
               begin
                  Total := Total + To_Duration (Now - Started);
                  Started := Now;
               end;
            end if;
         end Lap;
      begin
         --  Enclose elaboration and finalization of the per-run result in
         --  the candidate handler, not just statements after elaboration.
         declare
            Run : constant P.Result := Run_One (Row.Settings, Input, Schedule, Settings);
         begin
             Lap (Timing.Simulation);
            P.Write_Trace (Run, Feed_Trace'Access);
            Trace := H.Digest (Trace_Hash);
             Lap (Timing.Trace_Hashing);
            Frame (Run_Hash, "market-optimization-execution-v1");
            Frame (Run_Hash, Row.Configuration_ID);
             Frame (Run_Hash, Replay_Hash);
             Frame (Run_Hash, Opening_Hash);
            Frame (Run_Hash, Trace);
             Result := (True, P.Summary (Run), Settings.Starting_Capital, Trace, H.Digest (Run_Hash));
             --  This is the only point where the original ledger is still live.
             if Curve /= null then
                for I in 1 .. P.Release_Count (Run, Replay.Evaluation) loop
                   declare
                      V : constant P.Valuation := P.Valuation_At (Run, I);
                   begin
                      Curve.Append (Mark'(V.Sequence, P.Session_At (Run, V.Sequence).Opening,
                                          V.At_Time, V.Account.Equity, V.Stale_Holdings));
                   end;
                end loop;
             end if;
             Lap (Timing.Summary);
         end;
      end Execute_Row;

       --  Runs the admitted ordinals in order on the caller task; the first failure
       --  stops the run.
       procedure Run_Sequential (Item : in out Experiment) is
       begin
          for Ordinal of Work (1 .. Ready) loop
             declare
                Row : Rows.Reference_Type := Item.Data.Reference (Ordinal);
                Outcome_Of_Row : Outcome;
             begin
                if Capture.Enabled then
                   declare
                      Curve : Histories.Reference_Type := Item.Evidence.Reference (Ordinal);
                   begin
                      Execute_Row (Row, Item.Replay_Hash, Item.Opening_Hash, Outcome_Of_Row, Item.Timing, Curve.Element);
                   end;
                else
                   Execute_Row (Row, Item.Replay_Hash, Item.Opening_Hash, Outcome_Of_Row, Item.Timing);
                end if;
                Row.Result := Outcome_Of_Row;
             exception
                when Fault : others => Fail ("execution", Ordinal, Fault);
             end;
          end loop;
       end Run_Sequential;

       --  Runs the admitted ordinals on Workers tasks; see "Native parallel execution" in
       --  docs/optimization.md for the protocol. Results go to Run_Data and are copied
       --  into the rows in ordinal order after the join, so the experiment does not
       --  depend on scheduling.
       procedure Run_Parallel (Item : in out Experiment; Workers : Positive) is
          use Ada.Exceptions;
          Start_Pool : constant Time := Stamp;
          Run_Data : Completion_Buffer;

          --  Gate, ascending claims and the lowest failed ordinal. Once a failure is
          --  recorded no new ordinal is handed out.
          protected Dispatch is
             entry Await_Start (Proceed : out Boolean);
             procedure Release_Work (Proceed : Boolean);
             procedure Claim (Ordinal : out Natural);
             procedure Failed (Ordinal : Natural; Cause : Exception_Id);
             procedure Failure (Ordinal : out Natural; Cause : out Exception_Id);
          private
             Released, Cancelled : Boolean := False;
             Next : Positive := 1;
             First_Failed : Natural := Natural'Last;
             First_Cause : Exception_Id := Null_Id;
          end Dispatch;

          protected body Dispatch is
             entry Await_Start (Proceed : out Boolean) when Released is
             begin
                Proceed := not Cancelled;
             end Await_Start;

             procedure Release_Work (Proceed : Boolean) is
             begin
                Cancelled := not Proceed;
                Released := True;
             end Release_Work;

             procedure Claim (Ordinal : out Natural) is
             begin
                if First_Cause /= Null_Id or else Next > Ready then
                   Ordinal := 0;
                else
                   Ordinal := Work (Next);
                   Next := Next + 1;
                end if;
             end Claim;

             procedure Failed (Ordinal : Natural; Cause : Exception_Id) is
             begin
                if Ordinal < First_Failed then
                   First_Failed := Ordinal;
                   First_Cause := Cause;
                end if;
             end Failed;

             procedure Failure (Ordinal : out Natural; Cause : out Exception_Id) is
             begin
                Ordinal := First_Failed;
                Cause := First_Cause;
             end Failure;
          end Dispatch;

          --  Each worker requests a 2 MiB primary stack (see docs/optimization.md).
          task type Worker with Storage_Size => 2 * 1_024 * 1_024;

          task body Worker is
             Ordinal : Natural := 0;
             Proceed : Boolean;
          begin
             Dispatch.Await_Start (Proceed);
             if Proceed then
                loop
                   Dispatch.Claim (Ordinal);
                   exit when Ordinal = 0;
                   declare
                      --  Element reads/copies without taking a tamper-counted
                      --  vector reference. No worker ever changes Item.Data.
                      Row : constant Candidate := Item.Data.Element (Ordinal);
                      Done : Completion renames Run_Data (Ordinal);
                   begin
                      Execute_Row (Row, Item.Replay_Hash, Item.Opening_Hash, Done.Result, Done.Timing);
                   end;
                   Run_Data (Ordinal).Cleaned_At := Stamp;
                   Run_Data (Ordinal).Completed := True;
                end loop;
             end if;
          exception
             when Fault : others => Dispatch.Failed (Ordinal, Exception_Identity (Fault));
          end Worker;

          Ordinal : Natural;
          Cause : Exception_Id;
          Last_Cleanup : Time := Time_First;
          Joined_At : Time;
       begin
          Run_Data := new Completions (1 .. Size);
          begin
             declare
                Pool : array (1 .. Workers) of Worker;
             begin
                --  The block's tasks have all activated before this statement.
                if Measure then
                   Item.Wall.Worker_Startup := To_Duration (Stamp - Start_Pool);
                end if;
                Dispatch.Release_Work (True);
             exception
                when others =>
                   --  An activation failure reaches this handler inside the
                   --  tasks' master. Release siblings before its implicit join.
                   Dispatch.Release_Work (False);
                   raise;
             end; --  Join all workers before reading their disjoint result slots.
          exception
             when Fault : others =>
                --  Creation can fail elaborating Pool before activation, when
                --  the inner handler is not yet in scope. Ada cleans up those
                --  unactivated tasks on exit from the declaration's master.
                raise Worker_Startup_Failure with "worker_startup cause=" & Exception_Name (Fault);
          end;
          Joined_At := Stamp;

          Dispatch.Failure (Ordinal, Cause);
          if Cause /= Null_Id then
             raise Candidate_Failure with (if Ordinal = 0 then "worker" else "execution") &
               " ordinal=" & Trim (Ordinal'Image) & " cause=" & Exception_Name (Cause);
          end if;

          for Ordinal of Work (1 .. Ready) loop
             declare
                Row : Rows.Reference_Type := Item.Data.Reference (Ordinal);
                Done : Completion renames Run_Data (Ordinal);
             begin
                if not Done.Completed then
                   --  Fail closed if a worker terminated without publishing,
                   --  e.g. a caller task used an unsupported abort operation.
                   raise Candidate_Failure with "execution ordinal=" & Trim (Ordinal'Image) &
                     " cause=" & Exception_Name (Tasking_Error'Identity);
                end if;
                Row.Result := Done.Result;
                Accumulate (Item.Timing, Done.Timing);
                if Measure and then Done.Cleaned_At > Last_Cleanup then
                   Last_Cleanup := Done.Cleaned_At;
                end if;
             end;
          end loop;
          if Measure then
             Item.Wall.Worker_Shutdown := To_Duration (Joined_At - Last_Cleanup);
          end if;
          Free (Run_Data);
       exception
          when others =>
             Free (Run_Data);
             raise;
       end Run_Parallel;
   begin
      P.Check_Configuration (Input.all, Schedule, Settings);
      Finance := Assumption_Identity (Source, Settings, With_Account);

      return Item : Experiment do
         Item.Geometry := Shape;
         Item.Replay_Hash := Replay.Digest (Input.all);
         Item.Opening_Hash := Schedule_Digest (Schedule);
         Item.Timing.Measured := Measure;
          Item.Wall.Measured := Measure;
         Frame (Definition, "market-optimization-definition-v1");
         Frame (Definition, Finance);
         Frame (Definition, Item.Replay_Hash);
         Frame (Definition, Item.Opening_Hash);
         Frame (Definition, Checked (Source.Policy));
         Item.Source := Source;
         Frame (Definition, Trim (Limits.Candidates'Image));
         Frame (Definition, Trim (Limits.Slot_Releases'Image));
         declare
            Axis_Lengths : constant Extents := Shape_Of (Shape);
            Names : Seen.Set;
         begin
            Frame (Definition, Trim (Axis_Lengths'Length'Image));
            for Axis in Axis_Lengths'Range loop
               declare
                  Name : constant String := Checked (Read_Axis (Axis, 0));
                  Axis_Values : Seen.Set;
               begin
                  Insert_Unique (Names, H.Digest (Name), "duplicate_axis_name");
                  Frame (Definition, Name);
                  Frame (Definition, Trim (Axis_Lengths (Axis)'Image));
                  Item.Metadata (Axis).Reserve_Capacity (Ada.Containers.Count_Type (Axis_Lengths (Axis) + 1));
                  Item.Metadata (Axis).Append (To_Unbounded_String (Name));
                  for Index in 1 .. Axis_Lengths (Axis) loop
                     declare
                        Value : constant String := Checked (Read_Axis (Axis, Index));
                     begin
                        Insert_Unique (Axis_Values, H.Digest (Value), "duplicate_axis_value");
                        Frame (Definition, Value);
                        Item.Metadata (Axis).Append (To_Unbounded_String (Value));
                     end;
                  end loop;
               end;
            end loop;
         end;

         Frame (Definition, Trim (Size'Image));
         Item.Data.Reserve_Capacity (Ada.Containers.Count_Type (Size));
         declare
            Configurations : Seen.Set;
         begin
            for Ordinal in 1 .. Size loop
               declare
                  Params : constant Parameters := Build_Row (Shape, Ordinal);
                  Param_ID : constant Digest := Encode_Parameter_ID (Encode (Params, Ordinal));
                  Config_Hash : H.Context := H.Initial_Context;
                  Config_ID : Digest;
                   Admitted : Boolean;
               begin
                  Frame (Config_Hash, "market-optimization-configuration-v1");
                  Frame (Config_Hash, Finance);
                  Frame (Config_Hash, Param_ID);
                  Config_ID := H.Digest (Config_Hash);
                   Admitted := Accepted (Params, Ordinal);
                   if Admitted then
                     Insert_Unique (Configurations, Config_ID, "duplicate_configuration ordinal=" & Trim (Ordinal'Image));
                      Ready := Ready + 1;
                      Work (Ready) := Ordinal;
                  end if;
                  Frame (Definition, Config_ID);
                   Frame (Definition, (if Admitted then "admitted" else "excluded"));
                  Item.Data.Append (Candidate'(Ordinal, Params, Param_ID, Config_ID, (Executed => False)));
               end;
            end loop;
         end;

         Item.Definition := H.Digest (Definition);
         Item.Finance := Settings;
         if Capture.Enabled then
            if Execution.Workers /= 0 then
               raise Invalid_Execution_Policy with "sequential capture required";
            elsif Ready > 0 and then Schedule'Length > Capture.Max_Cells / Ready then
               raise Limit_Exceeded with "equity evidence cells";
            end if;
            Item.Evidence.Set_Length (Item.Data.Length);
         end if;
          if Ready /= 0 then
             Check_Capacity (Execution, Cost);
          end if;
          if Measure then
             Item.Wall.Preflight := To_Duration (Stamp - Started_At);
          end if;
          if Ready /= 0 then
             if Execution.Workers = 0 then
                Item.Wall.Effective_Workers := 1;
                Run_Sequential (Item);
             else
                Item.Wall.Effective_Workers := Natural'Min (Ready, Natural'Min (Execution.Workers, Execution.Capacity / Cost));
                Run_Parallel (Item, Item.Wall.Effective_Workers);
             end if;
          end if;
          Item.Executed := Ready;
         Frame (Results, "market-optimization-completed-v1");
         Frame (Results, Item.Definition);
          for Row of Item.Data loop
             if Row.Result.Executed then
                Frame (Results, "executed");
                Frame (Results, Row.Result.Identity);
                Frame (Results, Row.Result.Trace);
            else
               Frame (Results, "excluded");
            end if;
         end loop;
         Item.Identity := H.Digest (Results);
          if Measure then
             Item.Wall.Total := To_Duration (Stamp - Started_At);
             if Item.Wall.Total > 0.0 then
                Item.Wall.Candidates_Per_Second := Long_Float (Ready) / Long_Float (Item.Wall.Total);
             end if;
          end if;
      end return;
   end Execute;

   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
       Measure : Boolean := False) return Experiment is
     (Run_Fixed (Values, Source, Limits, Input, Schedule, Settings, Create, Sequential, Measure));

   function Run_Fixed
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return Strategies.Strategy'Class;
      Execution : Execution_Policy;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment
   is
      function Run_One
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result
      is
         Self : Strategies.Strategy'Class := Create (Item, Finance);
      begin
         return P.Run (Replay_Input, Self, Openings, Finance);
      end Run_One;
   begin
       return Execute (Values, Source, Limits, Input, Schedule, Settings, Execution, Measure, False, Capture, Run_One'Access);
   end Run_Fixed;

   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
       Measure : Boolean := False) return Experiment is
     (Run_Account (Values, Source, Limits, Input, Schedule, Settings, Create, Sequential, Measure));

   function Run_Account
     (Values : Axes; Source : Provenance; Limits : Budget;
      Input : not null access constant Replay.Snapshot; Schedule : Backtest.Execution_Schedule;
      Settings : P.Configuration;
      Create : not null access function (Item : Parameters; Finance : P.Configuration) return P.Account_Strategy'Class;
      Execution : Execution_Policy;
      Measure : Boolean := False; Capture : Capture_Policy := (others => <>)) return Experiment
   is
      function Run_One
        (Item : Parameters; Replay_Input : not null access constant Replay.Snapshot;
         Openings : Backtest.Execution_Schedule; Finance : P.Configuration) return P.Result
      is
         Self : P.Account_Strategy'Class := Create (Item, Finance);
      begin
         return P.Run_With_Account (Replay_Input, Self, Openings, Finance);
      end Run_One;
   begin
       return Execute (Values, Source, Limits, Input, Schedule, Settings, Execution, Measure, True, Capture, Run_One'Access);
   end Run_Account;

   function Finance_Of (Item : Experiment) return P.Configuration is (Item.Finance);

   function Mark_Count (Item : Experiment; Ordinal : Positive) return Natural is
     (if Ordinal > Count (Item) then raise Constraint_Error
      elsif Item.Evidence.Is_Empty then 0 else Natural (Item.Evidence (Ordinal).Length));

   function Mark_At (Item : Experiment; Ordinal, Index : Positive) return Mark is
     (Item.Evidence (Ordinal).Element (Index));

   function Count (Item : Experiment) return Natural is (Natural (Item.Data.Length));
   function Completed (Item : Experiment) return Natural is (Item.Executed);
   function Candidate_At (Item : Experiment; Ordinal : Positive) return Candidate is (Item.Data.Element (Ordinal));
   function Parameter_At (Item : Experiment; Ordinal : Positive) return Digest is
     (Item.Data (Ordinal).Parameter_ID);
   function Configuration_At (Item : Experiment; Ordinal : Positive) return Digest is
     (Item.Data (Ordinal).Configuration_ID);
   function Grid_Of (Item : Experiment) return Grid is (Item.Geometry);

   function Axis_Field_At (Item : Experiment; Axis : Positive; Index : Natural) return String is
     (To_String (Item.Metadata (Axis).Element (Index)));

   function Outcome_At (Item : Experiment; Ordinal : Positive) return Outcome is
      Row : constant Rows.Constant_Reference_Type := Item.Data.Constant_Reference (Ordinal);
   begin
      return Row.Result;
   end Outcome_At;
   function Declared_Source (Item : Experiment) return Provenance is (Item.Source);
   function Replay_ID (Item : Experiment) return Digest is (Item.Replay_Hash);
   function Opening_ID (Item : Experiment) return Digest is (Item.Opening_Hash);
   function Definition_ID (Item : Experiment) return Digest is (Item.Definition);
   function Result_ID (Item : Experiment) return Digest is (Item.Identity);
   function Profile (Item : Experiment) return Timings is (Item.Timing);
   function Execution_Statistics (Item : Experiment) return Wall_Timings is (Item.Wall);
   --  Count times the size of one row rounded up to whole storage units.
   function Summary_Bytes (Item : Experiment) return Long_Long_Integer is
     (Long_Long_Integer (Count (Item)) * ((Candidate'Object_Size + System.Storage_Unit - 1) / System.Storage_Unit));

   function Assumption_Identity
     (Source : Provenance; Settings : P.Configuration; With_Account : Boolean) return Digest is
     (H.Digest (Assumptions (Source, Settings, With_Account)));

   function Encode (Item : Parameters; Ordinal : Natural) return String is
   begin
      return Canonical (Item);
   exception
      when Fault : others => Fail ("canonical", Ordinal, Fault);
   end Encode;

   function Encode_Parameter_ID (Text : String) return Digest is
      Hash : H.Context := H.Initial_Context;
   begin
      Frame (Hash, "market-optimization-parameters-v1");
      Frame (Hash, Checked (Text));
      return H.Digest (Hash);
   end Encode_Parameter_ID;

   function Parameter_Identity (Item : Parameters) return Digest is
     (Encode_Parameter_ID (Encode (Item, 0)));
end Market.Optimization.Sweeps;
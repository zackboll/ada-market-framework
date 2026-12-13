--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Real_Time; use Ada.Real_Time;
with Market.Bars;
with Market.Data_Access.Client;
with Market.Data_Access.Exports;
with Market.Data_Access.Storage_Import;
with Market.Storage.SQLite;
with Sparrow;

package body Market.Data_Access.Coordinator is
   --  Concurrency: every protected operation only updates in-memory state
   --  and returns at once. Service exchanges, exports, SQLite work and
   --  pacing delays happen in `Work` and its helpers, between `Take` and
   --  `Finish` (or the `Record_*` and `End_Batch` calls of a batch), never
   --  inside the protected object, so HTTP handlers are not blocked by I/O.
   --  Replies are decoded into copies and stored only after every check
   --  passed, so a malformed reply never leaves a half-updated job.
   use Protocol;
   use type J.Kind, J.Node_Count, Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   function Field (Doc : J.Document; Name : Sparrow.UTF8_String) return String is
      Node : constant J.Node_Count := J.Member (Doc, J.Root, Name);
   begin
      if J.Kind_Of (Doc, Node) /= J.String_Kind then
         raise Invalid_Message;
      end if;
      return String (J.Value (Doc, Node));
   end Field;

   function Flag (Doc : J.Document; Name : Sparrow.UTF8_String) return Boolean is
      Node : constant J.Node_Count := J.Member (Doc, J.Root, Name);
   begin
      if J.Kind_Of (Doc, Node) not in J.True_Kind | J.False_Kind then
         raise Invalid_Message;
      end if;
      return J.Boolean_Value (Doc, Node);
   end Flag;

   procedure Parse (Doc : in out J.Document; Text : String; Version : String; Fields : Natural) is
      Buffer : constant String (1 .. Text'Length) := Text;
      Valid : Boolean;
   begin
      J.Parse (Doc, Buffer, Valid);
      Check_Object (Doc);
      if Integer_Field (Doc, Version) /= 1 or else
        (Fields > 0 and then J.Child_Count (Doc, J.Root) /= Fields)
      then
         raise Invalid_Message;
      end if;
   end Parse;

   function Identifier (Doc : J.Document) return String is
      ID : constant String := Field (Doc, "submission_id");
   begin
      if ID'Length not in 1 .. 64 or else
        (for some Ch of ID => Ch not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_')
      then
         raise Invalid_Message;
      end if;
      return ID;
   end Identifier;

   function Decode_Scope (Text : String; Multi_Year : Boolean) return Submission is
      use type Ada.Calendar.Time;
      Doc : J.Document (32, Max_Request);
      List, Node : J.Node_Count;
      Item : Submission;
      function Date (Name : Sparrow.UTF8_String) return String is
         Text : constant String := Field (Doc, Name);
      begin
         if Text'Length /= 10 then
            raise Invalid_Message;
         end if;
         declare
            Value : constant String (1 .. 10) := Text;
         begin
            Bars.Validate_Timestamp (Value & "T00:00:00Z");
            if Value (1 .. 4) < "1901" or else Value (1 .. 4) > "2399" then
               raise Invalid_Message;
            end if;
            return Value;
         end;
      end Date;
      function Day (Value : Unbounded_String) return Ada.Calendar.Time is
        (Ada.Calendar.Formatting.Value (To_String (Value) & " 00:00:00", Time_Zone => 0));
   begin
      if Text'Length not in 1 .. Max_Request then
         raise Invalid_Message;
      end if;
      Parse (Doc, Text, "schema_version", 6);
      Item.ID := To_Unbounded_String (Identifier (Doc));
      Item.Request.First := To_Unbounded_String (Date ("start"));
      Item.Request.Last := To_Unbounded_String (Date ("end"));
      Item.Request.Asof := To_Unbounded_String (Date ("asof"));
      if Item.Request.Last < Item.Request.First or else
         (not Multi_Year and then Day (Item.Request.Last) - Day (Item.Request.First) >= Duration (Max_Days) * 86_400)
      then
         raise Invalid_Message;
      end if;
      List := J.Member (Doc, J.Root, "symbols");
      if J.Kind_Of (Doc, List) /= J.Array_Kind or else J.Child_Count (Doc, List) not in 1 .. Max_Symbols then
         raise Invalid_Message;
      end if;
      Node := J.First_Child (Doc, List);
      while Node /= J.No_Node loop
         declare
            Symbol : constant String := String (J.Value (Doc, Node));
         begin
            if J.Kind_Of (Doc, Node) /= J.String_Kind or else Item.Request.Symbols.Contains (Symbol) then
               raise Invalid_Message;
            end if;
            Bars.Validate_Symbol (Symbol);
            Item.Request.Symbols.Append (Symbol);
         end;
         Node := J.Next_Sibling (Doc, Node);
      end loop;
      --  Identity is the canonical encoding, not the request text, so a
      --  retry with other member order or spacing is the same submission.
      Item.Canonical := To_Unbounded_String (Encode (Item.Request));
      return Item;
   exception
      when Bars.Invalid_Bar | Ada.Calendar.Time_Error | Constraint_Error => raise Invalid_Message;
   end Decode_Scope;

   function Decode_Submission (Text : String) return Submission is (Decode_Scope (Text, False));
   function Decode_Plan_Request (Text : String) return Submission is (Decode_Scope (Text, True));

   function Reference_From (Doc : J.Document) return Reference is
      Op : Long_Long_Integer;
   begin
      Op := Integer_Field (Doc, "operation");
      if Op not in 0 .. Long_Long_Integer (Natural'Last) then
         raise Invalid_Message;
      end if;
      return (To_Unbounded_String (Identifier (Doc)), Natural (Op));
   end Reference_From;

   function Decode_Reference (Text : String) return Reference is
      Doc : J.Document (8, Max_Request);
   begin
      Parse (Doc, Text, "schema_version", 3);
      return Reference_From (Doc);
   end Decode_Reference;

   function Decode_Batch (Text : String) return Batch_Reference is
      Doc : J.Document (8, Max_Request);
      First, Last : Long_Long_Integer;
   begin
      Parse (Doc, Text, "schema_version", 5);
      First := Integer_Field (Doc, "batch_first");
      Last := Integer_Field (Doc, "batch_last");
      if First not in 1 .. Planning.Max_Windows or else Last not in First .. Planning.Max_Windows then
         raise Invalid_Message;
      end if;
      return (Reference_From (Doc), Positive (First), Positive (Last));
   end Decode_Batch;

   function Decode_Job_Reference (Text : String) return String is
      Doc : J.Document (8, Max_Request);
   begin
      if Text'Length not in 1 .. Max_Request then
         raise Invalid_Message;
      end if;
      Parse (Doc, Text, "schema_version", 2);
      return Identifier (Doc);
   end Decode_Job_Reference;

   function Elapsed (Started : Time) return Natural is
     (Natural (To_Duration (Clock - Started) * 1_000));

   function Active (State : Sync_Phase) return Boolean is
     (State in Planning_Queued | Building | Batch_Queued | Rechecking | Fetching | Exporting | Writing | Retry_Queued);

   protected body Coordinator is
      procedure Configure (Seconds : Seconds_Limit; Attempts : Attempt_Limit) is
      begin
         Time_Limit := Seconds;
         Work_Limit := Attempts;
      end Configure;

      function Attempt_Budget (Windows : Natural) return Natural is (Natural'Min (Work_Limit, Windows * Max_Attempts));
      function Time_Budget return Seconds_Limit is (Time_Limit);

      procedure Submit (Item : Submission; Result : out Decision) is
      begin
         if Halt then
            Result := Stopping;
            return;
         end if;
         --  Consult the ledger before occupancy, so a client that retries
         --  an admitted submission (for example after a lost response)
         --  learns its fate instead of being told the terminal is busy.
         for I in 1 .. Records.Used loop
            if Records.Items (I).ID = Item.ID then
               Result := (if Records.Items (I).Canonical /= Item.Canonical then Identifier_Conflict
                          elsif I = Current_Slot then Duplicate else Retired);
               return;
            end if;
         end loop;
         if Data.Current.State /= Idle or else Data.Probing or else Sync.State /= No_Plan then
            Result := Occupied;
         elsif Records.Used = Admission_Capacity then
            Result := Capacity;
         else
            Records.Used := Records.Used + 1;
            Current_Slot := Records.Used;
            Records.Items (Current_Slot) := Item;
            Data.Current := (ID => Item.ID, State => Accepted, Requested => Natural (Item.Request.Symbols.Length),
                             others => <>);
            Started := Clock;
            Result := Admitted;
         end if;
      end Submit;

      procedure Import_Current (ID : String; Result : out Decision) is
      begin
         if Halt then
            Result := Stopping;
         elsif Data.Current.ID /= ID then
            Result := Wrong_Job;
         elsif Data.Probing then
            Result := Occupied;
         elsif Data.Current.State in Import_Accepted | Importing | Import_Completed then
            Result := Duplicate;
         elsif Data.Current.State not in Collection_Completed | Awaiting_Export_Authorization | Import_Failed then
            Result := Wrong_Phase;
         else
            Data.Current.State := Import_Accepted;
            Data.Current.Category := Null_Unbounded_String;
            Started := Clock;
            Result := Admitted;
         end if;
      end Import_Current;

      procedure Acknowledge (ID : String; Result : out Decision) is
      begin
         if Data.Current.ID /= ID then
            Result := Wrong_Job;
         elsif Data.Current.State in Idle | Accepted | Collecting | Import_Accepted | Importing then
            Result := Wrong_Phase;
         else
            Data.Current := (others => <>);
            Current_Slot := 0;
            Run := Null_Unbounded_String;
            Result := Admitted;
         end if;
      end Acknowledge;

      procedure Check_Service (Result : out Decision) is
      begin
         if Halt then
            Result := Stopping;
         elsif Data.Probing or else Active (Sync.State) or else
           Data.Current.State in Accepted | Collecting | Import_Accepted | Importing
         then
            Result := Occupied;
         else
            Data.Probing := True;
            Result := Admitted;
         end if;
      end Check_Service;

      procedure Plan (Item : Submission; First, Last : Planning.Date; Result : out Decision) is
      begin
         if Halt then
            Result := Stopping;
            return;
         end if;
         for I in 1 .. Sync_Records.Used loop
            if Sync_Records.Items (I).ID = Item.ID then
               Result := (if Sync_Records.Items (I).Canonical /= Item.Canonical then Identifier_Conflict
                          elsif Sync.ID = Item.ID then Duplicate else Retired);
               return;
            end if;
         end loop;
         if Sync.State /= No_Plan or else Data.Current.State /= Idle or else Data.Probing then
            Result := Occupied;
         elsif Sync_Records.Used = Admission_Capacity then
            Result := Capacity;
         elsif Item.Request.First < First or else Item.Request.Last > Last then
            Result := Outside_Calendar;
         else
            Sync_Records.Used := Sync_Records.Used + 1;
            Sync_Records.Items (Sync_Records.Used) := Item;
            Sync := (ID => Item.ID, Scope => Item.Request, State => Planning_Queued, others => <>);
            Sync_Started := Clock;
            Result := Admitted;
         end if;
      end Plan;

      procedure Execute (Ref : Batch_Reference; Result : out Decision) is
      begin
         if Halt then Result := Stopping;
         elsif Sync.State = No_Plan or else Ref.Operation.ID /= Sync.ID then Result := Wrong_Job;
         elsif Ref.Operation.Operation = Sync.Operation and then Last_Action = Run_Batch then
            Result := (if Ref.First = Last_Batch_First and then Ref.Last = Last_Batch_Last then Duplicate
                       else Identifier_Conflict);
         elsif Ref.Operation.Operation /= Sync.Operation + 1 or else
           Ref.First /= Sync.Batch_First or else Ref.Last /= Sync.Batch_Last then Result := Wrong_Job;
         elsif Sync.State not in Review | More_Batches then Result := Wrong_Phase;
         elsif Data.Probing then Result := Occupied;
         else
            Sync.Operation := Ref.Operation.Operation;
            Last_Action := Run_Batch;
            Last_Batch_First := Ref.First;
            Last_Batch_Last := Ref.Last;
            Sync.State := Batch_Queued;
            Sync.Stop_Requested := False;
            Sync.Batch_Attempts := 0;
            Reserved_Attempts := 0;
            Sync_Started := Clock;
            Sync_Deadline := Sync_Started + Seconds (Time_Limit);
            Result := Admitted;
         end if;
      end Execute;

      procedure Stop_Batch (Ref : Reference; Result : out Decision) is
      begin
         if Sync.State = No_Plan or else Ref.ID /= Sync.ID or else Ref.Operation /= Sync.Operation then
            Result := Wrong_Job;
         elsif Sync.Stop_Requested then Result := Duplicate;
         elsif not Active (Sync.State) or else Sync.State in Planning_Queued | Building then Result := Wrong_Phase;
         else
            Sync.Stop_Requested := True;
            Result := Admitted;
         end if;
      end Stop_Batch;

      procedure Retry_Import (Ref : Reference; Result : out Decision) is
      begin
         if Halt then Result := Stopping;
         elsif Sync.State = No_Plan or else Ref.ID /= Sync.ID then Result := Wrong_Job;
         elsif Ref.Operation = Sync.Operation and then Last_Action = Retry_Sync_Import then Result := Duplicate;
         elsif Ref.Operation /= Sync.Operation + 1 or else Ref.Operation > Admission_Capacity then Result := Wrong_Job;
         elsif Active (Sync.State) or else not Sync.Can_Import then Result := Wrong_Phase;
         elsif Data.Probing then Result := Occupied;
         else
            Sync.Operation := Ref.Operation;
            Last_Action := Retry_Sync_Import;
            Sync.Stop_Requested := False;
            Sync.State := Retry_Queued;
            Sync.Category := Null_Unbounded_String;
            Sync_Started := Clock;
            Sync_Deadline := Sync_Started + Seconds (Time_Limit);
            Result := Admitted;
         end if;
      end Retry_Import;

      procedure Retire_Plan (Ref : Reference; Result : out Decision) is
      begin
         if Sync.State = No_Plan or else Ref.ID /= Sync.ID or else Ref.Operation /= Sync.Operation then
            Result := Wrong_Job;
         elsif Active (Sync.State) then Result := Wrong_Phase;
         else
            Sync := (others => <>);
            Planned.Clear;
            Sync_Run := Null_Unbounded_String;
            Collected := (others => <>);
            Last_Action := Stop;
            Stale_Coverage := False;
            Prior_Window_Gaps := 0;
            Result := Admitted;
         end if;
      end Retire_Plan;

      function Synchronization return Sync_View is
         Copy : Sync_View := Sync;
      begin
         if Active (Copy.State) then Copy.Elapsed_MS := Elapsed (Sync_Started); end if;
         return Copy;
      end Synchronization;

      function Windows (ID : String; Offset : Natural) return Window_Page is
         Page : Window_Page;
      begin
         if Sync.State /= No_Plan and then Sync.ID = ID then
            Page.ID := Sync.ID;
            Page.Total := Sync.Windows;
            if Offset < Page.Total then
               for I in Offset + 1 .. Natural'Min (Page.Total, Offset + Page_Size) loop
                  Page.Items.Append (Planned (I));
               end loop;
            end if;
         end if;
         return Page;
      end Windows;

      --  Remaining_Gaps starts at the plan's missing count. Every session
      --  of a planned window was missing at planning time, so a window
      --  contributes its length (`Prior_Window_Gaps`) until a recheck
      --  replaces that contribution with the count actually found.
      procedure Publish_Plan (Result : in out Planning.Plan; At_UTC : Planning.Timestamp; Category : String) is
      begin
         Sync.Snapshot_UTC := At_UTC;
         Sync.Totals := Result.Totals;
         Sync.By_Series.Move (Result.By_Series);
         Planned.Move (Result.Windows);
         Sync.Windows := Natural (Planned.Length);
         Sync.Remaining_Gaps := Sync.Totals.Missing;
         Sync.Elapsed_MS := Elapsed (Sync_Started);
         Sync.Category := To_Unbounded_String (Category);
         Sync.Gaps_Known := Category = "";
         if Category /= "" then Sync.State := Planning_Failed;
         elsif Sync.Windows = 0 then Sync.State := Completed;
         else
            Sync.Current_Window := 1;
            Sync.Batch_First := 1;
            Sync.Batch_Last := Natural'Min (Sync.Windows, Batch_Windows);
            Prior_Window_Gaps := Planned (1).Last - Planned (1).First + 1;
            Sync.State := Review;
         end if;
      end Publish_Plan;

      function Next_Window return Planning.Window is (Planned (Sync.Current_Window));

      --  Budgets are enforced only when a stage starts; a running
      --  collection, export or import is never interrupted, so a batch can
      --  end up to one stage after its deadline (a collection is bounded by
      --  the service's own deadline). A fetch is admitted only if the
      --  attempts already used plus `Max_Attempts` for this collection fit
      --  the attempt budget, so the budget holds even if every collection
      --  needs the maximum.
      procedure Admit_Stage (Stage : Sync_Phase; Server_Stopping : not null access function return Boolean;
                             Admitted : out Boolean) is
      begin
         Admitted := False;
         if Halt or else Server_Stopping.all or else Sync.Stop_Requested then
            End_Batch (Operator_Stopped);
         elsif Clock >= Sync_Deadline or else
           (Stage = Fetching and then
            Sync.Batch_Attempts + Reserved_Attempts + Max_Attempts >
              Attempt_Budget (Sync.Batch_Last - Sync.Batch_First + 1))
         then
            End_Batch (Budget_Exhausted);
         else
            Sync.State := Stage;
            if Stage = Fetching then Reserved_Attempts := Max_Attempts; end if;
            Admitted := True;
         end if;
      end Admit_Stage;

      procedure Record_Collection (Result : Job; Run_ID : Unbounded_String) is
      begin
         Sync.Attempts := Sync.Attempts + Result.Attempts;
         Sync.Batch_Attempts := Sync.Batch_Attempts + Result.Attempts;
         Reserved_Attempts := 0;
         Sync_Run := Run_ID;
         Collected := Result;
         Sync.Can_Import := Length (Run_ID) /= 0;
      end Record_Collection;

      procedure Record_Recheck (Gaps : Natural) is
      begin
         Sync.Remaining_Gaps := Sync.Remaining_Gaps - Prior_Window_Gaps + Gaps;
         Prior_Window_Gaps := Gaps;
      end Record_Recheck;

      procedure Record_Import (New_Bars : Natural) is
      begin
         Sync.New_Bars := Sync.New_Bars + New_Bars;
         Sync.Completed_Windows := Sync.Completed_Windows + 1;
         Sync.Can_Import := False;
         Sync_Run := Null_Unbounded_String;
         Stale_Coverage := True;
         Sync.Gaps_Known := False;
      end Record_Import;

      procedure Record_Window (Gaps : Natural; Skipped : Boolean) is
      begin
         Record_Recheck (Gaps);
         Stale_Coverage := False;
         Sync.Gaps_Known := True;
         if Skipped then Sync.Skipped := Sync.Skipped + 1; end if;
         Sync.Current_Window := Sync.Current_Window + 1;
         if Sync.Current_Window <= Sync.Windows then
            Prior_Window_Gaps := Planned (Sync.Current_Window).Last - Planned (Sync.Current_Window).First + 1;
         end if;
      end Record_Window;

      procedure End_Batch (State : Sync_Phase; Category : String := "") is
      begin
         Sync.Elapsed_MS := Elapsed (Sync_Started);
         Sync.Category := To_Unbounded_String (Category);
         Sync.State := State;
         if State = Coverage_Unknown or else Stale_Coverage then Sync.Gaps_Known := False; end if;
         if State = More_Batches then
            Sync.Batch_First := Sync.Current_Window;
            Sync.Batch_Last := Natural'Min (Sync.Windows, Sync.Current_Window + Batch_Windows - 1);
         end if;
      end End_Batch;

      function View return Snapshot is
         Copy : Snapshot := Data;
      begin
         if Copy.Current.State in Accepted | Collecting | Import_Accepted | Importing then
            Copy.Current.Elapsed_MS := Elapsed (Started);
         end if;
         return Copy;
      end View;

      procedure Shutdown is
      begin
         Halt := True;
      end Shutdown;

      --  Order: an admitted collection or import is handed out even during
      --  shutdown, because the client was told it was accepted; probes and
      --  plan work are dropped once halting. At most one kind of work can be
      --  pending, because admission excludes the others, so the order only
      --  matters at shutdown.
      entry Take (Item : out Work_Item)
        when Halt or Data.Probing or Data.Current.State in Accepted | Import_Accepted or
          Sync.State in Planning_Queued | Batch_Queued | Retry_Queued
      is
      begin
         if Data.Current.State = Accepted then
            Data.Current.State := Collecting;
            Item := (Collect, Records.Items (Current_Slot), Data.Current, Run, others => <>);
         elsif Data.Current.State = Import_Accepted then
            Data.Current.State := Importing;
            Item := (Import_Data, Records.Items (Current_Slot), Data.Current, Run, others => <>);
         elsif not Halt and then Data.Probing then
            Item := (Kind => Probe, others => <>);
         elsif not Halt and then Sync.State = Planning_Queued then
            Sync.State := Building;
            Item := (Kind => Plan_Sync, Input => Sync_Records.Items (Sync_Records.Used), others => <>);
         elsif not Halt and then Sync.State in Batch_Queued | Retry_Queued then
            Item := (Kind => (if Sync.State = Batch_Queued then Run_Batch else Retry_Sync_Import),
                     Current => Collected, Run_ID => Sync_Run, Sync_UTC => Sync.Snapshot_UTC,
                     Batch_Last => Sync.Batch_Last, others => <>);
         else
            Item := (Kind => Stop, others => <>);
         end if;
      end Take;

      procedure Finish (Item : Work_Item; Next : Job; Run_ID : Unbounded_String;
                        Service : Service_State := Unchecked; Policy : Export_State := Unchecked) is
      begin
         if Item.Kind = Probe then
            Data.Probing := False;
         else
            Data.Current := Next;
            Data.Current.Elapsed_MS := Elapsed (Started);
            Run := Run_ID;
         end if;
         if Service /= Unchecked then
            Data.Service := Service;
         end if;
         if Policy /= Unchecked or else Item.Kind = Probe then
            Data.Export_Policy := Policy;
         end if;
      end Finish;
   end Coordinator;

   procedure Check_Envelope (Doc : in out J.Document; Text : String) is
   begin
      Parse (Doc, Text, "v", 0);
      if Integer_Field (Doc, "request_id") <= 0 then
         raise Invalid_Message;
      end if;
   end Check_Envelope;

   --  Accepts only the reply shapes the service defines: a completed run
   --  with consistent counts, or a failure with a known category. Anything
   --  else raises `Invalid_Message`, which callers treat as an unknown
   --  outcome, because the service may still have published a run.
   procedure Collect_Once (Request : Protocol.Request; Path : String; Result : in out Job;
                           Run_ID : out Unbounded_String; Service : out Service_State) is
      Reply : constant String := Client.Exchange (Request, Path);
      Doc : J.Document (24, 2_048);
      function Count (Name : String; Max : Natural) return Natural is
         N : constant Long_Long_Integer := Integer_Field (Doc, Name);
      begin
         if N not in 0 .. Long_Long_Integer (Max) then
            raise Invalid_Message;
         end if;
         return Natural (N);
      end Count;
      Copy : Job := Result;
      procedure Summary is
      begin
         if Count ("requested_symbols", Max_Symbols) /= Copy.Requested then
            raise Invalid_Message;
         end if;
         Copy.Received := Count ("received_symbols", Max_Symbols);
         Copy.Missing := Count ("missing_symbols", Max_Symbols);
         Copy.Observations := Count ("observations", Max_Bars);
         Copy.Attempts := Count ("http_attempts", Max_Attempts);
         if Copy.Received + Copy.Missing /= Copy.Requested or else Copy.Received > Copy.Observations or else
           Integer_Field (Doc, "elapsed_ms") < 0
         then
            raise Invalid_Message;
         end if;
      end Summary;
   begin
      Check_Envelope (Doc, Reply);
      if Flag (Doc, "ok") then
         declare
            ID : constant String := Field (Doc, "run_id");
         begin
            Summary;
            if Field (Doc, "disposition") /= "completed" or else J.Child_Count (Doc, J.Root) /= 11 or else
              not Valid_Run_ID (ID) or else Copy.Observations = 0 or else Copy.Received = 0 or else Copy.Attempts = 0
            then
               raise Invalid_Message;
            end if;
            Run_ID := To_Unbounded_String (ID);
            Copy.State := Collection_Completed;
            Service := Available;
         end;
      else
         declare
            Category : constant String := Field (Doc, "category");
         begin
            if Field (Doc, "disposition") /= "failed" or else
              Category not in "invalid_request" | "request_timeout" | "busy" | "rate_limited" |
                "rate_unavailable" | "archive_capacity" | "archive_unavailable" | "work_limit" |
                "collection_failed" | "credentials_or_unsafe_request" | "deadline" | "worker_unavailable" |
                "worker_failed" | "archive_or_worker_failed"
            then
               raise Invalid_Message;
            end if;
            case J.Child_Count (Doc, J.Root) is
               when 5 => null;
               when 11 => Summary;
               when others => raise Invalid_Message;
            end case;
            Copy.State := Collection_Failed;
            Copy.Category := To_Unbounded_String (Category);
            Service := (if Category = "busy" then Busy else Available);
         end;
      end if;
      Result := Copy;
   end Collect_Once;

   --  The exported dataset must match the collection it came from (as-of
   --  date, bar count, the symbols that returned bars) and lie inside the
   --  requested dates; a batch also checks every label against its window.
   --  All checks finish before `Before_Write` asks for write admission, and
   --  only then is the database opened for writing.
   procedure Import_Once (Req : Protocol.Request; Run_ID : Unbounded_String;
                          Socket_Path, Database_Path : String; Result : in out Job;
                          Service : in out Service_State; Policy : in out Export_State;
                          Check_Label : access procedure (Stamp : Planning.Timestamp) := null;
                          Before_Write : access function return Boolean := null) is
      ID : constant String := To_String (Run_ID);
      Reply : constant String := Client.Exchange ((Export_Dataset, Run_ID), Socket_Path);
      Dataset : constant Exports.Dataset := Exports.Decode (Reply, ID);
      Source : constant Exports.Acquisition := Exports.Source (Dataset);
      Seen : Strings.Vector;
      First : constant String := To_String (Req.First) & "T00:00:00Z";
      Last : constant String := To_String (Req.Last) & "T23:59:59Z";
   begin
      Service := Available;
      Policy := Enabled;
      if Source.Asof /= Req.Asof or else Source.Observations /= Result.Observations then
         raise Invalid_Message;
      end if;
      --  Decode already checks the fixed provider/profile, both digests and every CSV value.
      for Row of Exports.Rows (Dataset) loop
         declare
            Name : constant String := Bars.Symbol (Row);
            Stamp : constant String := Bars.Timestamp (Row);
         begin
            if not Req.Symbols.Contains (Name) or else Stamp < First or else Stamp > Last then
               raise Invalid_Message;
            end if;
            if Check_Label /= null then Check_Label (Stamp); end if;
            if not Seen.Contains (Name) then
               Seen.Append (Name);
            end if;
         end;
      end loop;
      if Natural (Seen.Length) /= Result.Received then
         raise Invalid_Message;
      end if;
      if Before_Write /= null and then not Before_Write.all then return; end if;
      declare
         DB : Storage.SQLite.Connection;
      begin
         Storage.SQLite.Open (DB, Database_Path, Storage.Read_Write);
         declare
            Imported : constant Storage.Import_Result := Storage_Import.Import_Dataset (DB, Dataset);
            use type Storage.Import_Disposition;
         begin
            Result.State := Import_Completed;
            Result.New_Bars := Natural (Imported.New_Bars);
            Result.Already_Imported := Imported.Disposition = Storage.Already_Imported;
         end;
      end;
   end Import_Once;

   procedure Import_Checked (Req : Protocol.Request; Run_ID : Unbounded_String;
                             Socket_Path, Database_Path : String; Result : in out Job;
                             Service : in out Service_State; Policy : in out Export_State;
                             Check_Label : access procedure (Stamp : Planning.Timestamp) := null;
                             Before_Write : access function return Boolean := null) is
      procedure Failure (Category : String) is
      begin
         Result.State := Import_Failed;
         Result.Category := To_Unbounded_String (Category);
      end Failure;
   begin
      Import_Once (Req, Run_ID, Socket_Path, Database_Path, Result, Service, Policy, Check_Label, Before_Write);
   exception
      when Exports.Export_Denied =>
         Result.State := Awaiting_Export_Authorization;
         Result.Category := To_Unbounded_String ("export_disabled");
         Service := Available;
         Policy := Disabled;
      when Exports.Service_Busy => Service := Busy; Failure ("busy");
      when Client.Unavailable => Service := Unavailable; Failure ("service_unavailable");
      when Exports.Unsupported_Export => Failure ("unsupported_export");
      when Exports.Export_Failed => Failure ("export_failed");
      when Invalid_Message => Failure ("invalid_export");
      when Storage.Busy => Failure ("database_busy");
      when Storage.Conflict => Failure ("observation_conflict");
      when Storage.Unsafe_Path | Storage.Invalid_Database | Storage.Database_Failure => Failure ("database_failure");
      when others => Failure ("import_failure");
   end Import_Checked;

   function UTC_Now return Planning.Timestamp is
      Image : constant String := Ada.Calendar.Formatting.Image (Ada.Calendar.Clock, Time_Zone => 0);
   begin
      return Image (1 .. 10) & 'T' & Image (12 .. 19) & 'Z';
   end UTC_Now;

   procedure Build_Plan (This : in out Coordinator; Item : Work_Item; Calendar : Planning.Session_Calendar;
                         Database_Path : String) is
      At_UTC : constant Planning.Timestamp := UTC_Now;
      Result : Planning.Plan;
      Targets : Planning.Series_Lists.Vector;
      procedure Build is
         DB : Storage.SQLite.Connection;
      begin
         Storage.SQLite.Open (DB, Database_Path, Storage.Read_Only);
         Result := Planning.Build (DB, Calendar, Targets, To_String (Item.Input.Request.First),
           To_String (Item.Input.Request.Last), At_UTC, (Max_Symbols, Planning.Max_Windows, Max_Bars),
           Days_Per_Window => Max_Days);
      end Build;
   begin
      for Name of Item.Input.Request.Symbols loop
         Targets.Append (Storage.Series'(Bars.Alpaca, To_Unbounded_String (Name), Bars.SIP, Bars.Raw,
           To_Unbounded_String ("1Day"), To_Unbounded_String ("USD"), Item.Input.Request.Asof));
      end loop;
      Build;
      This.Publish_Plan (Result, At_UTC, "");
   exception
      when Storage.Busy => This.Publish_Plan (Result, At_UTC, "database_busy");
      when Planning.Limit_Exceeded => This.Publish_Plan (Result, At_UTC, "planning_limit");
      when others => This.Publish_Plan (Result, At_UTC, "planning_failure");
   end Build_Plan;

   --  Processes the confirmed windows in order. For each window: wait until
   --  one second after the previous collection, recheck its coverage (skip
   --  it if complete), collect it, export and validate the run, import it,
   --  and recheck again. Every stage first passes `Admit_Stage`; any stop,
   --  budget end or failure ends the batch with a state that says how far
   --  it got. An import-only retry starts at the export of the retained run.
   procedure Execute_Batch (This : in out Coordinator; Item : Work_Item; Calendar : Planning.Session_Calendar;
                            Socket_Path, Database_Path : String;
                            Server_Stopping : not null access function return Boolean) is
      Import_Only : constant Boolean := Item.Kind = Retry_Sync_Import;
      Window : Planning.Window;
      function Admit (Stage : Sync_Phase) return Boolean is
         Granted : Boolean;
      begin
         This.Admit_Stage (Stage, Server_Stopping, Granted);
         return Granted;
      end Admit;
      function Before_Write return Boolean is (Admit (Writing));
      procedure Check_Label (Stamp : Planning.Timestamp) is
      begin
         if not Planning.Includes (Calendar, Window, Stamp, Item.Sync_UTC) then raise Invalid_Message; end if;
      end Check_Label;
      function Recheck (Gaps : out Natural) return Boolean is
         DB : Storage.SQLite.Connection;
      begin
         if not Admit (Rechecking) then return False; end if;
         Storage.SQLite.Open (DB, Database_Path, Storage.Read_Only);
         Gaps := Planning.Count_Missing (DB, Calendar, Window);
         return True;
      exception
         when Storage.Busy => This.End_Batch (Coverage_Unknown, "database_busy"); return False;
         when others => This.End_Batch (Coverage_Unknown, "coverage_recheck_failed"); return False;
      end Recheck;
      Gaps : Natural;
      Next_Collection : Time := Time_First;
   begin
      for Index in This.Synchronization.Current_Window .. Item.Batch_Last loop
         Window := This.Next_Window;
         declare
            Request : Protocol.Request (Collect) :=
              (Collect, Strings.Empty_Vector, To_Unbounded_String (Planning.Session_At (Calendar, Window.First).Day),
               To_Unbounded_String (Planning.Session_At (Calendar, Window.Last).Day), Window.Key.Asof);
            Result : Job := (if Import_Only then Item.Current else (Requested => 1, others => <>));
            Run_ID : Unbounded_String := Item.Run_ID;
            Service : Service_State := Unchecked;
            Policy : Export_State := Unchecked;
         begin
            Request.Symbols.Append (To_String (Window.Key.Symbol));
            if not Import_Only then
               --  Pace before the recheck, so the coverage check does not go
               --  stale while waiting for the next collection admission.
               delay until Next_Collection;
               if not Recheck (Gaps) then return; end if;
               if Gaps = 0 then
                  This.Record_Window (0, Skipped => True);
                  goto Next_Window;
               end if;
               This.Record_Recheck (Gaps);
               if not Admit (Fetching) then return; end if;
               begin
                  Collect_Once (Request, Socket_Path, Result, Run_ID, Service);
               exception
                  when others =>
                     This.End_Batch (Outcome_Unknown, "unverified_collection_response");
                     return;
               end;
               Next_Collection := Clock + Seconds (1);
               This.Record_Collection (Result, Run_ID);
               if Result.State /= Collection_Completed then
                  This.End_Batch (Service_Rejected, To_String (Result.Category));
                  return;
               end if;
            end if;

            if not Admit (Exporting) then return; end if;
            Import_Checked (Request, Run_ID, Socket_Path, Database_Path, Result, Service, Policy,
                            Check_Label'Access, Before_Write'Access);
            case Result.State is
               when Awaiting_Export_Authorization => This.End_Batch (Export_Required, "export_disabled"); return;
               when Import_Failed => This.End_Batch (Import_Error, To_String (Result.Category)); return;
               when Import_Completed =>
                  This.Record_Import (Result.New_Bars);
                  if not Recheck (Gaps) then return; end if;
                  This.Record_Window (Gaps, Skipped => False);
               when others => return; --  Write admission was declined after export validation.
            end case;
            if Import_Only then exit; end if;
         end;
         <<Next_Window>>
         null;
      end loop;
      declare
         View : constant Sync_View := This.Synchronization;
      begin
         This.End_Batch (if View.Current_Window <= View.Windows then More_Batches
                         elsif View.Remaining_Gaps = 0 then Completed else Unresolved_Gaps);
      end;
   exception
      when others => This.End_Batch (Coverage_Unknown, "synchronization_failure");
   end Execute_Batch;

   procedure Work (This : in out Coordinator; Socket_Path, Database_Path : String;
                   Calendar : Planning.Calendars.Snapshot;
                   Server_Stopping : not null access function return Boolean) is
      Item : Work_Item;
   begin
      loop
         This.Take (Item);
         exit when Item.Kind = Stop;
         case Item.Kind is
            when Plan_Sync => Build_Plan (This, Item, Calendar.Calendar, Database_Path);
            when Run_Batch | Retry_Sync_Import =>
               Execute_Batch (This, Item, Calendar.Calendar, Socket_Path, Database_Path, Server_Stopping);
            when others =>
         declare
            Result : Job := Item.Current;
            Run_ID : Unbounded_String := Item.Run_ID;
            Service : Service_State := Unchecked;
            Policy : Export_State := Unchecked;
         begin
            case Item.Kind is
               when Probe =>
                  declare
                     Doc : J.Document (12, 512);
                  begin
                     Check_Envelope (Doc, Client.Exchange ((Op => Status), Socket_Path));
                     if not Flag (Doc, "ok") or else Field (Doc, "disposition") /= "ready" or else
                       J.Child_Count (Doc, J.Root) /= 6
                     then
                        raise Invalid_Message;
                     end if;
                     Service := (if Flag (Doc, "busy") then Busy else Available);
                     Policy := (if Flag (Doc, "export_enabled") then Enabled else Disabled);
                  exception
                     when others => Service := Unavailable;
                  end;
               when Collect =>
                  begin
                     Collect_Once (Item.Input.Request, Socket_Path, Result, Run_ID, Service);
                  exception
                     when others =>
                        --  The unchanged client cannot prove no send/admission occurred.
                        Result.State := Collection_Outcome_Unknown;
                        Result.Category := To_Unbounded_String ("unverified_collection_response");
                        Service := Unavailable;
                  end;
               when Import_Data =>
                  Import_Checked (Item.Input.Request, Item.Run_ID, Socket_Path, Database_Path, Result, Service, Policy);
               when others => raise Program_Error;
            end case;
            This.Finish (Item, Result, Run_ID, Service, Policy);
         end;
         end case;
      end loop;
   end Work;
end Market.Data_Access.Coordinator;
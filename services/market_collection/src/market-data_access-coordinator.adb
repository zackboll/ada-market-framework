--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Real_Time; use Ada.Real_Time;
with Market.Bars;
with Market.Data_Access.Client;
with Market.Data_Access.Exports;
with Market.Data_Access.Storage_Import;
with Market.Storage.SQLite;
with Sparrow;

package body Market.Data_Access.Coordinator is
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

   function Decode_Submission (Text : String) return Submission is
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
         Day (Item.Request.Last) - Day (Item.Request.First) >= Duration (Max_Days) * 86_400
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
      Item.Canonical := To_Unbounded_String (Encode (Item.Request));
      return Item;
   exception
      when Bars.Invalid_Bar | Ada.Calendar.Time_Error | Constraint_Error => raise Invalid_Message;
   end Decode_Submission;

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

   protected body Coordinator is
      procedure Submit (Item : Submission; Result : out Decision) is
      begin
         if Halt then
            Result := Stopping;
            return;
         end if;
         for I in 1 .. Records.Used loop
            if Records.Items (I).ID = Item.ID then
               Result := (if Records.Items (I).Canonical /= Item.Canonical then Identifier_Conflict
                          elsif I = Current_Slot then Duplicate else Retired);
               return;
            end if;
         end loop;
         if Data.Current.State /= Idle or else Data.Probing then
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
         elsif Data.Probing or else Data.Current.State in Accepted | Collecting | Import_Accepted | Importing then
            Result := Occupied;
         else
            Data.Probing := True;
            Result := Admitted;
         end if;
      end Check_Service;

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

      entry Take (Item : out Work_Item)
        when Halt or Data.Probing or Data.Current.State in Accepted | Import_Accepted
      is
      begin
         if Data.Current.State = Accepted then
            Data.Current.State := Collecting;
            Item := (Collect, Records.Items (Current_Slot), Data.Current, Run);
         elsif Data.Current.State = Import_Accepted then
            Data.Current.State := Importing;
            Item := (Import_Data, Records.Items (Current_Slot), Data.Current, Run);
         elsif not Halt and then Data.Probing then
            Item := (Kind => Probe, others => <>);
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

   procedure Import_Once (Item : Work_Item; Socket_Path, Database_Path : String; Result : in out Job;
                          Service : in out Service_State; Policy : in out Export_State) is
      ID : constant String := To_String (Item.Run_ID);
      Req : Protocol.Request renames Item.Input.Request;
      Reply : constant String := Client.Exchange ((Export_Dataset, Item.Run_ID), Socket_Path);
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
            if not Seen.Contains (Name) then
               Seen.Append (Name);
            end if;
         end;
      end loop;
      if Natural (Seen.Length) /= Result.Received then
         raise Invalid_Message;
      end if;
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

   procedure Work (This : in out Coordinator; Socket_Path, Database_Path : String) is
      Item : Work_Item;
   begin
      loop
         This.Take (Item);
         exit when Item.Kind = Stop;
         declare
            Result : Job := Item.Current;
            Run_ID : Unbounded_String := Item.Run_ID;
            Service : Service_State := Unchecked;
            Policy : Export_State := Unchecked;
            procedure Failure (Category : String) is
            begin
               Result.State := Import_Failed;
               Result.Category := To_Unbounded_String (Category);
            end Failure;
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
                  --  This block owns stage-specific status values even on exceptions.
                  begin
                     Import_Once (Item, Socket_Path, Database_Path, Result, Service, Policy);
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
                     when Storage.Unsafe_Path | Storage.Invalid_Database | Storage.Database_Failure =>
                        Failure ("database_failure");
                     when others => Failure ("import_failure");
                  end;
               when Stop => null;
            end case;
            This.Finish (Item, Result, Run_ID, Service, Policy);
         end;
      end loop;
   end Work;
end Market.Data_Access.Coordinator;
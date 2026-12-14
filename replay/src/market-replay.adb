--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;

package body Market.Replay is
   function Content_Digest (Data : Snapshot_Data) return String;
   use type Storage.Series;
   use type Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   procedure Free is new Ada.Unchecked_Deallocation (Snapshot_Data, Snapshot_Pointer);

   overriding procedure Finalize (Input : in out Snapshot) is
   begin
      Free (Input.Data);
   end Finalize;

   --  None of these validated fields can contain NUL. This compares tuples
   --  (including when one field is a prefix of another), not enum positions.
   function Sort_Key (Key : Storage.Series) return String is
     (Bars.Image (Key.Provider) & ASCII.NUL & To_String (Key.Symbol) & ASCII.NUL &
      Bars.Image (Key.Feed) & ASCII.NUL & Bars.Image (Key.Adjustment) & ASCII.NUL &
      To_String (Key.Timeframe) & ASCII.NUL & To_String (Key.Currency) & ASCII.NUL & To_String (Key.Asof));

   procedure Admit
     (Target : in out Snapshot; Request : Scope; Calendar : Collection.Session_Calendar;
      Keys : Series_List;
      Read : not null access procedure
        (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar));
      Limits : Bounds := (others => <>))
   is
      First_Label : constant Collection.Timestamp := Request.Replay_Start & "T00:00:00Z";
      Last_Label : constant Collection.Timestamp := Request.Replay_End & "T23:59:59Z";
      First_Session : Positive := 1;
      Scheduled : Natural := 0;
      Total : Natural := 0;
      Seen_In_Batch : array (1 .. Max_Sessions) of Natural := (others => 0);
      Candidate : Snapshot_Pointer;

      --  Reads one series and merges its bars, which must arrive in
      --  strictly increasing time order, with the scheduled sessions in one
      --  linear pass. Each bar must sit exactly on a scheduled session
      --  label, so distinct bars occupy distinct sessions, and a count equal
      --  to `Scheduled` proves complete coverage. Read is asked for one bar
      --  more than the remaining budget, so an oversized series raises
      --  `Limit_Exceeded` instead of being cut short.
      procedure Capture (Slot : Positive) is
         Key : Storage.Series renames Candidate.Keys (Slot);
         Position : Positive := 1;
         Prior : Collection.Timestamp := (others => ' ');
         Count : Natural := 0;
         Budget : constant Natural := Natural'Min (Limits.Per_Series, Limits.Observations - Total);

         procedure Visit (Actual : Storage.Series; Item : Bars.Bar) is
            Label : constant Collection.Timestamp := Bars.Timestamp (Item);
         begin
            if Count = Budget then
               raise Limit_Exceeded with "observation_limit";
            end if;
            if Actual /= Key or else Bars.Symbol (Item) /= To_String (Key.Symbol) or else
              Bars.Source (Item) /= Key.Provider or else Bars.Feed (Item) /= Key.Feed or else
              Bars.Adjustment (Item) /= Key.Adjustment or else Label <= Prior or else
              Label < First_Label or else Label > Last_Label
            then
               raise Invalid_Observation with "invalid_replay_stream";
            end if;
            --  Bar construction already enforces canonical UTC. Merge each
            --  ordered stream with the schedule; never silently skip a row.
            while Position <= Scheduled and then
              Collection.Session_At (Calendar, First_Session + Position - 1).Label_UTC < Label
            loop
               Position := Position + 1;
            end loop;
            if Position > Scheduled or else
              Collection.Session_At (Calendar, First_Session + Position - 1).Label_UTC /= Label
            then
               raise Invalid_Observation with "off_calendar_observation";
            end if;
            if Seen_In_Batch (Position) = Limits.Events_Per_Batch then
               raise Limit_Exceeded with "batch_limit";
            end if;
            Candidate.Observations.Append (Item);
            Count := Count + 1;
            Total := Total + 1;
            Seen_In_Batch (Position) := Seen_In_Batch (Position) + 1;
            Candidate.Slots (Position, Slot) := Total;
            Prior := Label;
         end Visit;
      begin
         Read (Key, First_Label, Last_Label, Budget + 1, Visit'Access);
         if Request.Missing = Require_Complete and then Count /= Scheduled then
            raise Incomplete_Coverage with "missing_expected_observation";
         end if;
      end Capture;
   begin
      if Target.Data /= null then
         raise Already_Admitted;
      end if;
      Bars.Validate_Timestamp (First_Label);
      Bars.Validate_Timestamp (Request.Evaluation_Start & "T00:00:00Z");
      Bars.Validate_Timestamp (Last_Label);
      Bars.Validate_Timestamp (Request.Availability_Cutoff);
      if Keys'Length = 0 or else Request.Replay_Start > Request.Evaluation_Start or else
        Request.Evaluation_Start > Request.Replay_End or else
        Request.Replay_Start < Collection.First_Date (Calendar) or else
        Request.Replay_End > Collection.Last_Date (Calendar)
      then
         raise Invalid_Request with "invalid_replay_scope";
      end if;
      if Keys'Length > Limits.Series or else Collection.Session_Count (Calendar) > Limits.Sessions then
         raise Limit_Exceeded with "request_limit";
      end if;
      --  The schedule is the calendar's sessions from Replay_Start through
      --  Replay_End. Every one of them must be released by the availability
      --  cutoff, so a replay never schedules a session whose data could
      --  still change after the snapshot was taken.
      for I in 1 .. Collection.Session_Count (Calendar) loop
         declare
            Item : constant Collection.Session := Collection.Session_At (Calendar, I);
         begin
            if Item.Day < Request.Replay_Start then
               First_Session := I + 1;
            elsif Item.Day > Request.Replay_End then
               exit;
            else
               if Item.Eligible_UTC > Request.Availability_Cutoff then
                  raise Invalid_Request with "release_after_cutoff";
               end if;
               Scheduled := Scheduled + 1;
            end if;
         end;
      end loop;

      for Key of Keys loop
         if Length (Key.Symbol) > 32 or else Length (Key.Timeframe) /= 4 or else
           Length (Key.Currency) /= 3 or else Length (Key.Asof) /= 10 or else Key.Timeframe /= "1Day"
         then
            raise Invalid_Request with "invalid_daily_series";
         end if;
         Storage.Validate (Key);
      end loop;
      Candidate := new Snapshot_Data (Keys'Length, Scheduled);
      Candidate.Request := Request;
      Candidate.Calendar := Calendar;
      Candidate.First_Session := First_Session;
      Candidate.Keys := Keys;
      for I in 2 .. Candidate.Keys'Last loop
         declare
            Item : constant Storage.Series := Candidate.Keys (I);
            Order : constant String := Sort_Key (Item);
            J : Positive := I;
         begin
            while J > 1 and then Sort_Key (Candidate.Keys (J - 1)) > Order loop
               Candidate.Keys (J) := Candidate.Keys (J - 1);
               J := J - 1;
            end loop;
            Candidate.Keys (J) := Item;
            if J > 1 and then Candidate.Keys (J - 1) = Item then
               raise Invalid_Request with "duplicate_series";
            end if;
         end;
      end loop;
      Candidate.Observations.Reserve_Capacity (Ada.Containers.Count_Type
        (Natural'Min (Limits.Observations, Keys'Length * Natural'Min (Scheduled, Limits.Per_Series))));
      for Slot in Candidate.Keys'Range loop
         Capture (Slot);
      end loop;
      Candidate.Digest := Content_Digest (Candidate.all);
      Target.Data := Candidate;
   exception
      when Bars.Invalid_Bar | Storage.Invalid_Input =>
         Free (Candidate);
         raise Invalid_Request with "invalid_replay_request";
      when others =>
         Free (Candidate);
         raise;
   end Admit;

   function Content_Digest (Data : Snapshot_Data) return String is
      use GNAT.SHA256;
      Hash : Context := Initial_Context;
      procedure Field (Value : String) is
      begin
         Update (Hash, Ada.Strings.Fixed.Trim (Value'Length'Image, Ada.Strings.Left) & ":" & Value);
      end Field;
      procedure Number (Value : Natural) is
      begin
         Field (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));
      end Number;
   begin
      declare
         Calendar : Collection.Session_Calendar renames Data.Calendar;
      begin
         Field ("market-replay-v1");
         Field (Data.Request.Replay_Start);
         Field (Data.Request.Evaluation_Start);
         Field (Data.Request.Replay_End);
         Field (Data.Request.Availability_Cutoff);
         Field (if Data.Request.Missing = Require_Complete then "complete" else "allow-missing");
         Field (Collection.Identity (Calendar));
         Field (Collection.Timezone (Calendar));
         Field (Collection.First_Date (Calendar));
         Field (Collection.Last_Date (Calendar));
         Field (Collection.Exact_Byte_Digest (Calendar));
         Number (Collection.Session_Count (Calendar));
         for I in 1 .. Collection.Session_Count (Calendar) loop
            declare
               Item : constant Collection.Session := Collection.Session_At (Calendar, I);
            begin
               Field (Item.Day);
               Field (Item.Label_UTC);
               Field (Item.Eligible_UTC);
            end;
         end loop;
         Number (Data.Key_Count);
         for Key of Data.Keys loop
            Field (Bars.Image (Key.Provider));
            Field (To_String (Key.Symbol));
            Field (Bars.Image (Key.Feed));
            Field (Bars.Image (Key.Adjustment));
            Field (To_String (Key.Timeframe));
            Field (To_String (Key.Currency));
            Field (To_String (Key.Asof));
         end loop;
         Number (Data.Scheduled);
         for Position in 1 .. Data.Scheduled loop
            for Slot in Data.Keys'Range loop
               declare
                  Index : constant Natural := Data.Slots (Position, Slot);
               begin
                  Field (if Index = 0 then "" else Bars.To_CSV (Data.Observations.Element (Index)));
               end;
            end loop;
         end loop;
      end;
      return GNAT.SHA256.Digest (Hash);
   end Content_Digest;

   function Admitted (Input : Snapshot) return not null access constant Snapshot_Data is
   begin
      if Input.Data = null then
         raise Not_Admitted;
      end if;
      return Input.Data;
   end Admitted;

   function Digest (Input : Snapshot) return String is (Admitted (Input).Digest);

   function Series_Count (Input : Snapshot) return Positive is (Admitted (Input).Key_Count);

   function Key_At (Input : Snapshot; Slot : Positive) return Storage.Series is
     (Admitted (Input).Keys (Slot));

   function Release_Count (Input : Snapshot) return Natural is (Admitted (Input).Scheduled);

   function Scheduled_Session (Input : Snapshot; Sequence : Positive) return Collection.Session is
      Data : Snapshot_Data renames Admitted (Input).all;
   begin
      if Sequence > Data.Scheduled then
         raise Constraint_Error with "invalid_scheduled_release";
      end if;
      return Collection.Session_At (Data.Calendar, Data.First_Session + Sequence - 1);
   end Scheduled_Session;

   function Scheduled_Phase (Input : Snapshot; Sequence : Positive) return Phase is
      Item : constant Collection.Session := Scheduled_Session (Input, Sequence);
   begin
      return (if Item.Day < Input.Data.Request.Evaluation_Start then Warm_Up else Evaluation);
   end Scheduled_Phase;

   procedure Visit_Observation
     (Input : Snapshot; Sequence, Slot : Positive; Visit : not null access procedure (Item : Bars.Bar))
   is
      Data : Snapshot_Data renames Admitted (Input).all;
      Index : constant Natural := Data.Slots (Sequence, Slot);
   begin
      if Index /= 0 then
         Visit (Data.Observations.Element (Index));
      end if;
   end Visit_Observation;

   function Slice (Input : Snapshot; First, Evaluation_First, Last : Positive) return Snapshot is
      Source : Snapshot_Data renames Admitted (Input).all;
      Sessions : Collection.Session_Lists.Vector;
   begin
      if First > Evaluation_First or else Evaluation_First > Last or else Last > Source.Scheduled then
         raise Invalid_Request with "invalid_replay_slice";
      end if;
      for Sequence in First .. Last loop
         Sessions.Append (Scheduled_Session (Input, Sequence));
      end loop;
      declare
         From_Day : constant Collection.Date := Sessions.First_Element.Day;
         Through_Day : constant Collection.Date := Sessions.Last_Element.Day;
         Calendar : constant Collection.Session_Calendar := Collection.Create_Calendar
           (Collection.Identity (Source.Calendar), Collection.Timezone (Source.Calendar),
            From_Day, Through_Day, Sessions, Max_Sessions);
      begin
         return Result : Snapshot do
            Result.Data := new Snapshot_Data (Source.Key_Count, Last - First + 1);
            declare
               Data : Snapshot_Data renames Result.Data.all;
            begin
               Data.Keys := Source.Keys;
               Data.Calendar := Calendar;
               Data.First_Session := 1;
               Data.Request := (From_Day, Scheduled_Session (Input, Evaluation_First).Day,
                                Through_Day, Sessions.Last_Element.Eligible_UTC, Source.Request.Missing);
               for Sequence in First .. Last loop
                  for Slot in Source.Keys'Range loop
                     declare
                        Index : constant Natural := Source.Slots (Sequence, Slot);
                     begin
                        if Index /= 0 then
                           Data.Observations.Append (Source.Observations.Element (Index));
                           Data.Slots (Sequence - First + 1, Slot) := Data.Observations.Last_Index;
                        end if;
                     end;
                  end loop;
               end loop;
               Data.Digest := Content_Digest (Data);
            end;
         end return;
      end;
   end Slice;

   function Initialize (Input : not null access constant Snapshot) return Session is
   begin
      if Input.Data = null then
         raise Not_Admitted;
      end if;
      return (Input => Input, Position => 0);
   end Initialize;

   procedure Reset (Run : in out Session) is
   begin
      Run.Position := 0;
   end Reset;

   function Has_Next (Run : Session) return Boolean is (Run.Position < Run.Input.Data.Scheduled);

   function Clock (Data : Snapshot_Data; Position : Positive) return Release is
      Item : constant Collection.Session := Collection.Session_At (Data.Calendar, Data.First_Session + Position - 1);
   begin
      return (True, Position, Item.Day, Item.Eligible_UTC,
              (if Item.Day < Data.Request.Evaluation_Start then Warm_Up else Evaluation));
   end Clock;

   function Current (Run : Session) return Release is
     (if Run.Position = 0 then (Occurred => False) else Clock (Run.Input.Data.all, Run.Position));

   procedure Advance (Run : in out Session; Result : out Batch) is
      Data : Snapshot_Data renames Run.Input.Data.all;
      Position : constant Positive := Run.Position + 1;
   begin
      if not Has_Next (Run) then
         raise End_Of_Replay;
      end if;
      Result.Info := (Occurred => False);
      Result.Count := 0;
      Result.Observations.Clear;
      for Slot in Data.Keys'Range loop
         declare
            Index : constant Natural := Data.Slots (Position, Slot);
         begin
            Result.Keys (Slot) := Data.Keys (Slot);
            if Index /= 0 then
               Result.Observations.Append (Data.Observations.Element (Index));
               Result.Slots (Slot) := Result.Observations.Last_Index;
            else
               Result.Slots (Slot) := 0;
            end if;
         end;
      end loop;
      Result.Info := Clock (Data, Position);
      Result.Count := Data.Key_Count;
      Run.Position := Position;
   end Advance;

   function Information (Item : Batch) return Release is (Item.Info);
   function Series_Count (Item : Batch) return Natural is (Item.Count);

   procedure Check_Slot (Item : Batch; Slot : Positive) is
   begin
      if Slot > Item.Count then
         raise Constraint_Error with "invalid_release_slot";
      end if;
   end Check_Slot;

   function Key_At (Item : Batch; Slot : Positive) return Storage.Series is
   begin
      Check_Slot (Item, Slot);
      return Item.Keys (Slot);
   end Key_At;

   function Available (Item : Batch; Slot : Positive) return Boolean is
   begin
      Check_Slot (Item, Slot);
      return Item.Slots (Slot) /= 0;
   end Available;

   function Observation (Item : Batch; Slot : Positive) return Bars.Bar is
   begin
      if not Available (Item, Slot) then
         raise Absent_Observation;
      end if;
      return Item.Observations.Element (Item.Slots (Slot));
   end Observation;
end Market.Replay;
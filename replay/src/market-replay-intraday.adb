--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar.Formatting;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;

package body Market.Replay.Intraday is
   package C renames Collection.Intraday;
   subtype Stamp is Collection.Timestamp;
   use Ada.Calendar;
   use type Storage.Series, Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   procedure Free is new Ada.Unchecked_Deallocation (Data_Set, Owner);
   overriding procedure Finalize (Input : in out Snapshot) is
   begin
      Free (Input.Data);
   end Finalize;

   procedure Payload
     (Data : Data_Set; Field : not null access procedure (Text : String); Is_Slice : Boolean)
   is
      function Decimal (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
   begin
      Field (Decimal (Data.Width));
      for Key of Data.Keys loop
         Field (Bars.Image (Key.Provider));
         Field (To_String (Key.Symbol));
         Field (Bars.Image (Key.Feed));
         Field (Bars.Image (Key.Adjustment));
         Field (To_String (Key.Timeframe));
         Field (To_String (Key.Currency));
         Field (To_String (Key.Asof));
      end loop;
      Field (Decimal (Data.Length));
      for R of Data.Clock loop
         Field (Decimal (R.Sequence));
         Field (Decimal (R.Interval_Index));
         if Is_Slice then
            Field (R.Day);
            Field (R.Stage'Image);
         end if;
         Field (R.Label);
         Field (R.Available_At);
         for Slot in Data.Keys'Range loop
            declare
               Index : constant Natural := Data.Slots (R.Sequence, Slot);
            begin
               Field (if Index = 0 then "" else Bars.To_CSV (Data.Rows.Element (Index)));
            end;
         end loop;
      end loop;
   end Payload;

   function Content_Digest (Data : Data_Set; Request : Scope; Calendar : C.Schedule) return String is
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      function Decimal (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
      procedure Field (Text : String) is
      begin
         GNAT.SHA256.Update (Hash, Decimal (Text'Length) & ":" & Text);
      end Field;
   begin
      Field ("market-replay-minute-v1");
      Field (Request.First);
      Field (Request.Evaluation_Start);
      Field (Request.Last);
      Field (Decimal (Request.Lag));
      Field (Request.Availability_Cutoff);
      Field (if Request.Missing = Require_Complete then "complete" else "allow-missing");
      Field (C.Identity (Calendar));
      Field (C.Timezone (Calendar));
      Field (C.First_Date (Calendar));
      Field (C.Last_Date (Calendar));
      Field (C.Exact_Byte_Digest (Calendar));
      Field (Decimal (C.Interval_Count (Calendar)));
      for I in 1 .. C.Interval_Count (Calendar) loop
         declare
            Span : constant C.Interval := C.Interval_At (Calendar, I);
         begin
            Field (Span.Day);
            Field (Span.Open_UTC);
            Field (Span.Close_UTC);
         end;
      end loop;
      Payload (Data, Field'Access, False);
      return GNAT.SHA256.Digest (Hash);
   end Content_Digest;

   --  Convert only validated timestamps. Never subtract dates across gaps:
   --  each difference below is bounded by one authorized interval (24h).
   function UTC (T : Stamp) return Time is
     (Formatting.Value (T (1 .. 10) & ' ' & T (12 .. 19), Time_Zone => 0));

   function Label_Of (T : Time) return Stamp is
      S : constant String := Formatting.Image (T, Time_Zone => 0);
   begin
      return S (1 .. 10) & 'T' & S (12 .. 19) & 'Z';
   end Label_Of;

   procedure Admit
     (Target : in out Snapshot; Request : Scope; Calendar : Collection.Intraday.Schedule;
      Keys : Series_List;
      Read : not null access procedure
        (Key : Storage.Series; First, Last : Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : Storage.Series; Item : Bars.Bar));
      Limits : Bounds := (others => <>))
   is
      Candidate : Snapshot;
      Data : Owner renames Candidate.Data;
      Ordered : Series_List (1 .. Max_Series);
      Scheduled : Natural := 0;

      procedure Prepare is
         Start, Finish : Time;
         First_OK, Evaluation_OK, Last_OK : Boolean := False;
         procedure Validate (T : Stamp) is
         begin
            Bars.Validate_Timestamp (T);
            if T (1 .. 4) < "1901" or else T (1 .. 4) > "2399" then
               raise Invalid_Request;
            end if;
         end Validate;

         --  First pass sizes the data set; the second records the exact
         --  clock, including the original (not clipped) interval ordinal.
         procedure Walk (Populate : Boolean) is
            Position : Natural := 0;
         begin
            for I in 1 .. C.Interval_Count (Calendar) loop
               declare
                  Span : constant C.Interval := C.Interval_At (Calendar, I);
                  function Includes (T : Stamp) return Boolean is
                    (Span.Open_UTC <= T and then T < Span.Close_UTC);
               begin
                  First_OK := First_OK or else Includes (Request.First);
                  Evaluation_OK := Evaluation_OK or else Includes (Request.Evaluation_Start);
                  Last_OK := Last_OK or else Includes (Request.Last);
                  if Span.Open_UTC <= Request.Last and then Request.First < Span.Close_UTC then
                     declare
                        A : constant Time := (if Span.Open_UTC < Request.First then Start else UTC (Span.Open_UTC));
                        B : constant Time := (if Span.Close_UTC > Request.Last then Finish else UTC (Span.Close_UTC) - 60.0);
                        N : constant Positive := 1 + Integer (B - A) / 60;
                     begin
                        if N > Limits.Releases - Position then
                           raise Limit_Exceeded with "release_limit";
                        end if;
                        if Populate then
                           for Offset in 0 .. N - 1 loop
                              declare
                                 Label : constant Stamp := Label_Of (A + Duration (Offset * 60));
                                 Seq : constant Positive := Position + Offset + 1;
                              begin
                                 Data.Clock (Seq) := (True, Seq, Span.Day, I, Label, C.Release_At (Label, Request.Lag),
                                   (if Label < Request.Evaluation_Start then Warm_Up else Evaluation));
                              end;
                           end loop;
                        end if;
                        Position := Position + N;
                     end;
                  end if;
               end;
            end loop;
            Scheduled := Position;
         end Walk;
      begin
         Validate (Request.First);
         Validate (Request.Evaluation_Start);
         Validate (Request.Last);
         Validate (Request.Availability_Cutoff);
         if Keys'Length = 0 or else Request.First > Request.Evaluation_Start or else
           Request.Evaluation_Start > Request.Last or else Request.First (18 .. 19) /= "00" or else
           Request.Evaluation_Start (18 .. 19) /= "00" or else Request.Last (18 .. 19) /= "00"
         then
            raise Invalid_Request with "invalid_minute_scope";
         end if;
         if Keys'Length > Limits.Series or else C.Interval_Count (Calendar) > Limits.Intervals then
            raise Limit_Exceeded with "request_limit";
         end if;
         for I in Keys'Range loop
            declare
               Key : Storage.Series renames Keys (I);
               J : Positive := I - Keys'First + 1;
            begin
               if Length (Key.Symbol) > 32 or else Key.Timeframe /= "1Min" or else
                 Length (Key.Currency) /= 3 or else Length (Key.Asof) /= 10
               then
                  raise Invalid_Request with "invalid_minute_key";
               end if;
               Storage.Validate (Key);
               while J > 1 and then Sort_Key (Ordered (J - 1)) > Sort_Key (Key) loop
                  Ordered (J) := Ordered (J - 1);
                  J := J - 1;
               end loop;
               if J > 1 and then Ordered (J - 1) = Key then
                  raise Invalid_Request with "duplicate_series";
               end if;
               Ordered (J) := Key;
            end;
         end loop;
         Start := UTC (Request.First);
         Finish := UTC (Request.Last);
         Walk (False);
         if not (First_OK and Evaluation_OK and Last_OK) then
            raise Invalid_Request with "unscheduled_label";
         end if;
         --  The same nonnegative shift applies to every increasing label.
         if C.Release_At (Request.Last, Request.Lag) > Request.Availability_Cutoff then
            raise Invalid_Request with "release_after_cutoff";
         end if;
         if Scheduled > Limits.Slots / Keys'Length then
            raise Limit_Exceeded with "slot_limit";
         end if;
         Data := new Data_Set (Keys'Length, Scheduled);
         Data.Keys := Ordered (1 .. Keys'Length);
         Walk (True);
      exception
         when Bars.Invalid_Bar | Storage.Invalid_Input | Collection.Invalid_Input | Time_Error =>
            raise Invalid_Request with "invalid_minute_request";
      end Prepare;

      procedure Capture (Slot, First, Last : Positive) is
         Key : Storage.Series renames Data.Keys (Slot);
         Span : constant C.Interval := C.Interval_At (Calendar, Data.Clock (First).Interval_Index);
         --  The first clock label is max (Request.First, Span.Open_UTC),
         --  since both are whole minutes. The read also covers the seconds
         --  after the final label of an internal interval, up to its close.
         Resume : Stamp := Data.Clock (First).Label;
         Stop : constant Stamp :=
           (if Request.Last < Span.Close_UTC then Request.Last else Label_Of (UTC (Span.Close_UTC) - 1.0));
         Last_Row : Stamp := Resume;
         Position : Positive := First;
         Seen : Natural;
         procedure Visit (Actual : Storage.Series; Item : Bars.Bar) is
            Label : constant Stamp := Bars.Timestamp (Item);
         begin
            if Seen = Limits.Page_Size or else Actual /= Key or else Bars.Symbol (Item) /= To_String (Key.Symbol)
              or else Bars.Source (Item) /= Key.Provider or else Bars.Feed (Item) /= Key.Feed
              or else Bars.Adjustment (Item) /= Key.Adjustment or else Label < Resume or else Label > Stop
            then
               raise Invalid_Observation with "invalid_minute_stream";
            end if;
            while Position <= Last and then Data.Clock (Position).Label < Label loop
               Position := Position + 1;
            end loop;
            if Position > Last or else Data.Clock (Position).Label /= Label then
               raise Invalid_Observation with "off_grid_or_repeated";
            end if;
            if Data.Rows.Last_Index = Limits.Observations then
               raise Limit_Exceeded with "observation_limit";
            end if;
            Data.Rows.Append (Item);
            Data.Slots (Position, Slot) := Data.Rows.Last_Index;
            Data.Present (Slot) := Data.Present (Slot) + 1;
            Seen := Seen + 1;
            Last_Row := Label;
            Position := Position + 1;
         end Visit;
      begin
         loop
            Seen := 0;
            Read (Key, Resume, Stop, Limits.Page_Size, Visit'Access);
            exit when Seen < Limits.Page_Size or else Last_Row = Stop;
            --  A full page advances strictly within the validated bounds.
            --  Even with no slots left, the suffix may contain an invalid row.
            Resume := Label_Of (UTC (Last_Row) + 1.0);
         end loop;
      end Capture;
   begin
      if Target.Data /= null then
         raise Already_Admitted;
      end if;
      Prepare;
      for Slot in Data.Keys'Range loop
         declare
            First : Positive := 1;
         begin
            for Last in Data.Clock'Range loop
               if Last = Scheduled or else Data.Clock (Last + 1).Interval_Index /= Data.Clock (Last).Interval_Index then
                  Capture (Slot, First, Last);
                  First := Last + 1;
               end if;
            end loop;
         end;
         if Request.Missing = Require_Complete and then Data.Present (Slot) /= Scheduled then
            raise Incomplete_Coverage;
         end if;
      end loop;
      Data.Hash := Content_Digest (Data.all, Request, Calendar);
      --  The controlled candidate frees everything if any prior step fails.
      Target.Data := Data;
      Candidate.Data := null;
   end Admit;

   function Admitted (Input : Snapshot) return not null access constant Data_Set is
   begin
      if Input.Data = null then
         raise Not_Admitted;
      end if;
      return Input.Data;
   end Admitted;

   function Scheduled (Input : Snapshot; Sequence : Positive) return Release is
     (Admitted (Input).Clock (Sequence));

   function Slice (Input : Snapshot; First, Evaluation_First, Last : Positive) return Snapshot is
      Source : Data_Set renames Admitted (Input).all;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      procedure Field (Text : String) is
      begin
         GNAT.SHA256.Update (Hash, Ada.Strings.Fixed.Trim (Text'Length'Image, Ada.Strings.Left) & ":" & Text);
      end Field;
   begin
      if First > Evaluation_First or else Evaluation_First > Last or else Last > Source.Length then
         raise Invalid_Request;
      end if;
      return Result : Snapshot do
         Result.Data := new Data_Set (Source.Width, Last - First + 1);
         declare
            D : Data_Set renames Result.Data.all;
         begin
            D.Keys := Source.Keys;
            for I in First .. Last loop
               declare
                  J : constant Positive := I - First + 1;
               begin
                  D.Clock (J) := Source.Clock (I);
                  D.Clock (J).Sequence := J;
                  D.Clock (J).Stage := (if I < Evaluation_First then Warm_Up else Evaluation);
                  for K in D.Keys'Range loop
                     if Source.Slots (I, K) /= 0 then
                        D.Rows.Append (Source.Rows.Element (Source.Slots (I, K)));
                        D.Slots (J, K) := D.Rows.Last_Index;
                        D.Present (K) := D.Present (K) + 1;
                     end if;
                  end loop;
               end;
            end loop;
            Field ("market-replay-minute-slice-v1");
            Payload (D, Field'Access, True);
            D.Hash := GNAT.SHA256.Digest (Hash);
         end;
      end return;
   end Slice;

   function Digest (Input : Snapshot) return String is (Admitted (Input).Hash);
   function Series_Count (Input : Snapshot) return Positive is (Admitted (Input).Width);
   function Key_At (Input : Snapshot; Slot : Positive) return Storage.Series is (Admitted (Input).Keys (Slot));
   function Totals (Input : Snapshot) return Coverage is
      Data : Data_Set renames Admitted (Input).all;
      N : constant Positive := Data.Length * Data.Width;
   begin
      return (Data.Length, N, Data.Rows.Last_Index, N - Data.Rows.Last_Index);
   end Totals;
   function By_Series (Input : Snapshot; Slot : Positive) return Coverage is
      Data : Data_Set renames Admitted (Input).all;
   begin
      return (Data.Length, Data.Length, Data.Present (Slot), Data.Length - Data.Present (Slot));
   end By_Series;

   function Initialize (Input : not null access constant Snapshot) return Session is
   begin
      if Input.Data = null then
         raise Not_Admitted;
      end if;
      return (Input, 0);
   end Initialize;
   procedure Reset (Run : in out Session) is
   begin
      Run.Position := 0;
   end Reset;
   function Has_Next (Run : Session) return Boolean is (Run.Position < Run.Input.Data.Length);
   function Current (Run : Session) return Release is
     (if Run.Position = 0 then (Occurred => False) else Run.Input.Data.Clock (Run.Position));

   procedure Advance (Run : in out Session; Result : out Batch) is
      Data : Data_Set renames Run.Input.Data.all;
      Seq : constant Positive := Run.Position + 1;
      Payload : Replay.Batch renames Result.Payload;
   begin
      if not Has_Next (Run) then
         raise End_Of_Replay;
      end if;
      Result.Info := (Occurred => False);
      Payload.Count := 0;
      Payload.Observations.Clear;
      for Slot in Data.Keys'Range loop
         declare
            Index : constant Natural := Data.Slots (Seq, Slot);
         begin
            Payload.Keys (Slot) := Data.Keys (Slot);
            Payload.Slots (Slot) := 0;
            if Index /= 0 then
               Payload.Observations.Append (Data.Rows.Element (Index));
               Payload.Slots (Slot) := Payload.Observations.Last_Index;
            end if;
         end;
      end loop;
      Payload.Count := Data.Width;
      Result.Info := Data.Clock (Seq);
      Run.Position := Seq;
   end Advance;
   function Information (Item : Batch) return Release is (Item.Info);
   function Series_Count (Item : Batch) return Natural is (Replay.Series_Count (Item.Payload));
   function Key_At (Item : Batch; Slot : Positive) return Storage.Series is (Replay.Key_At (Item.Payload, Slot));
   function Available (Item : Batch; Slot : Positive) return Boolean is (Replay.Available (Item.Payload, Slot));
   function Observation (Item : Batch; Slot : Positive) return Bars.Bar is (Replay.Observation (Item.Payload, Slot));

   --  Payload capacity beyond Count is scratch, not part of a release.
   function "=" (Left, Right : Batch) return Boolean is
      use type Bars.Bar;
   begin
      return Left.Info = Right.Info and then Series_Count (Left) = Series_Count (Right) and then
        (for all I in 1 .. Series_Count (Left) =>
           Key_At (Left, I) = Key_At (Right, I) and then Available (Left, I) = Available (Right, I) and then
           (not Available (Left, I) or else Observation (Left, I) = Observation (Right, I)));
   end "=";
end Market.Replay.Intraday;

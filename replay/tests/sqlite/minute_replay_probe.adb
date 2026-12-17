--  SPDX-License-Identifier: Apache-2.0

--  External consumer for test_minute_replay.py: DATABASE FIXTURE MODE.
--  See docs/replay.md. Emit exact batches or benchmark counts; failures propagate.
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday.Calendars;
with Market.Fixtures;
with Market.Replay.Intraday.SQLite;
with Market.Storage;

procedure Minute_Replay_Probe is
   package R renames Market.Replay;
   package M renames Market.Replay.Intraday;
   package C renames Market.Collection.Intraday;
   package B renames Market.Bars;
   package S renames Market.Storage;
   use type S.Series, M.Release, B.Bar, M.Batch;
   Mode : constant String := Argument (3);
   File : File_Type;
   function Line return String is (Get_Line (File));
   function Number return Natural is (Natural'Value (Line));
   function Image (N : Natural) return String is (N'Image (2 .. N'Image'Last));
   procedure Show (Counts : M.Coverage) is
   begin
      Put_Line (Image (Counts.Releases) & Counts.Expected'Image & Counts.Present'Image & Counts.Missing'Image);
   end Show;
begin
   Open (File, In_File, Argument (2));
   declare
      Calendar : constant C.Schedule := C.Calendars.Decode (Line, Market.Collection.Max_Sessions, C.Max_Intervals);
      Request : M.Scope;
      Limits : M.Bounds;
      Keys : R.Series_List (1 .. Number);
      Rows : array (Keys'Range) of Market.Fixtures.Bar_Vectors.Vector;
      Input : aliased M.Snapshot;
      Started, Captured, Iterated, Rewound : Time;
      Calls : Natural := 0;
      Grid_Only : Boolean := False;
      Cancelled : exception;

      procedure Read
        (Key : S.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : S.Series; Item : B.Bar))
      is
         Seen : Natural := 0;
         Actual : S.Series := Key;
      begin
         Calls := Calls + 1;
         if Mode = "wrong-key" then
            Actual.Asof := To_Unbounded_String ("2000-01-01");
         end if;
         for I in Keys'Range loop
            if Key = Keys (I) then
               for Row of Rows (I) loop
                  if Mode = "unfiltered" or else
                    (B.Timestamp (Row) >= First and then B.Timestamp (Row) <= Last and then
                     (not Grid_Only or else B.Timestamp (Row) (18 .. 19) = "00"))
                  then
                     Visit (Actual, Row);
                     if Mode = "cancel" then
                        raise Cancelled;
                     end if;
                     Seen := Seen + 1;
                     exit when Seen = Limit and then Mode /= "overpage";
                  end if;
               end loop;
            end if;
         end loop;
      end Read;

      procedure Check_Empty is
      begin
         Put (M.Digest (Input));
         raise Program_Error;
      exception
         when R.Not_Admitted => null;
      end Check_Empty;

      procedure Print (Batch : M.Batch) is
         Info : constant M.Release := M.Information (Batch);
      begin
         Put (Image (Info.Sequence) & " " & Info.Day & Info.Interval_Index'Image & " " & Info.Label &
              " " & Info.Available_At & " " & Info.Stage'Image);
         for Slot in 1 .. M.Series_Count (Batch) loop
            pragma Assert (M.Key_At (Batch, Slot) = M.Key_At (Input, Slot));
            if M.Available (Batch, Slot) then
               Put ("|" & B.To_CSV (M.Observation (Batch, Slot)));
            else
               Put ("|-");
               begin
                  Put (B.To_CSV (M.Observation (Batch, Slot)));
                  raise Program_Error;
               exception
                  when R.Absent_Observation => null;
               end;
            end if;
         end loop;
         New_Line;
      end Print;
   begin
      Request.First := Line;
      Request.Evaluation_Start := Line;
      Request.Last := Line;
      Request.Lag := Number;
      Request.Availability_Cutoff := Line;
      if Line = "allow-missing" then
         Request.Missing := R.Allow_Missing;
      end if;
      Limits.Series := Number;
      Limits.Intervals := Number;
      Limits.Releases := Number;
      Limits.Slots := Number;
      Limits.Observations := Number;
      Limits.Page_Size := Number;
      for I in Keys'Range loop
         Keys (I).Provider := B.Parse_Source (Line);
         Keys (I).Symbol := To_Unbounded_String (Line);
         Keys (I).Feed := B.Parse_Feed (Line);
         Keys (I).Adjustment := B.Parse_Adjustment (Line);
         Keys (I).Timeframe := To_Unbounded_String (Line);
         Keys (I).Currency := To_Unbounded_String (Line);
         Keys (I).Asof := To_Unbounded_String (Line);
         for J in 1 .. Number loop
            Rows (I).Append (B.Parse_CSV_Row (Line));
         end loop;
      end loop;
      Close (File);
      Started := Clock;
      begin
         if Mode in "db" | "pause" | "bench" | "db-reuse" then
            M.SQLite.Capture (Input, Argument (1), Request, Calendar, Keys, Limits);
         else
            M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
         end if;
         if Mode in "db-reuse" | "memory-reuse" then
            raise Program_Error with "expected late rejection";
         end if;
      exception
         when R.Invalid_Request =>
            pragma Assert (Calls = 0);
            raise;
         when Cancelled =>
            Check_Empty;
            M.SQLite.Capture (Input, Argument (1), Request, Calendar, Keys, Limits);
            Put_Line ("reused");
         when R.Invalid_Observation =>
            if Mode not in "db-reuse" | "memory-reuse" then
               raise;
            end if;
            Check_Empty;
            --  Retry into the very same target with just the valid bars.
            Grid_Only := True;
            M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
            Put_Line ("reused");
      end;
      Captured := Clock;
      if Mode = "pause" then
         Put_Line ("captured");
         Flush;
         Skip_Line;
      end if;
      if Mode /= "bench" then
         for V of Rows loop
            V.Clear;
         end loop;
         begin
            M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
            raise Program_Error;
         exception
            when R.Already_Admitted => null;
         end;
         Put_Line (M.Digest (Input));
         Show (M.Totals (Input));
         for I in 1 .. M.Series_Count (Input) loop
            declare
               K : constant S.Series := M.Key_At (Input, I);
            begin
               Put (B.Image (K.Provider) & " " & To_String (K.Symbol) & " " & B.Image (K.Feed) & " " &
                    B.Image (K.Adjustment) & " " & To_String (K.Timeframe) & " " & To_String (K.Currency) &
                    " " & To_String (K.Asof) & " ");
               Show (M.By_Series (Input, I));
            end;
         end loop;
      end if;
      declare
         Run : M.Session := M.Initialize (Input'Access);
         Other : M.Session := M.Initialize (Input'Access);
         Batch, Retained, Copy : M.Batch;
         N, Present : Natural := 0;
      begin
         pragma Assert (not M.Current (Run).Occurred and M.Series_Count (Batch) = 0);
         while M.Has_Next (Run) loop
            M.Advance (Run, Batch);
            N := N + 1;
            if Mode = "bench" then
               for Slot in 1 .. M.Series_Count (Batch) loop
                  if M.Available (Batch, Slot) then
                     Present := Present + 1;
                  end if;
               end loop;
            else
               if N = 1 then
                  Retained := Batch;
               end if;
               Print (Batch);
               pragma Assert (M.Information (Batch) = M.Current (Run));
            end if;
         end loop;
         Iterated := Clock;
         if Mode /= "bench" then
            begin
               M.Advance (Run, Copy);
               raise Program_Error;
            exception
               when R.End_Of_Replay => pragma Assert (M.Current (Run) = M.Information (Batch));
            end;
            begin
               Put (M.Available (Batch, Keys'Length + 1)'Image);
               raise Program_Error;
            exception
               when Constraint_Error => null;
            end;
         end if;
         M.Reset (Run);
         Rewound := Clock;
         pragma Assert (not M.Current (Other).Occurred and not M.Current (Run).Occurred);
         if Mode = "bench" then
            pragma Assert (Present = M.Totals (Input).Present and N = M.Totals (Input).Releases);
            Put_Line (N'Image & Present'Image & To_Duration (Captured - Started)'Image &
                      To_Duration (Iterated - Captured)'Image & To_Duration (Rewound - Iterated)'Image);
         else
            M.Advance (Other, Copy);
            pragma Assert (Retained = Copy);
            M.Advance (Run, Batch);
            pragma Assert (Batch = Copy);
            for I in Keys'Range loop
               pragma Assert (M.Key_At (Retained, I) = M.Key_At (Copy, I));
               pragma Assert (M.Available (Retained, I) = M.Available (Copy, I));
               pragma Assert (M.Available (Batch, I) = M.Available (Copy, I));
               if M.Available (Copy, I) then
                  pragma Assert (M.Observation (Retained, I) = M.Observation (Copy, I));
                  pragma Assert (M.Observation (Batch, I) = M.Observation (Copy, I));
               end if;
            end loop;
         end if;
      end;
   end;
end Minute_Replay_Probe;

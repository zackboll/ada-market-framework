--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;
with Ada.Command_Line;
with Ada.Environment_Variables;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Collection.Calendars;
with Market.Fixtures;
with Market.Indicators.SMA;
with Market.Indicators.EMA;
with Market.Indicators.RSI;
with Market.Storage.SQLite;
with Market.Replay.SQLite;
with Replay_Test_Data; use Replay_Test_Data;

procedure Test_Replay_SQLite is
   package CLI renames Ada.Command_Line;
   package I renames Market.Indicators;
   DB_Path : constant String := CLI.Argument (1);
   Calendar : constant C.Session_Calendar := C.Calendars.Read_Private (CLI.Argument (2)).Calendar;
   Mode : constant String := CLI.Argument (3);
   Base : constant R.Scope := Settings (Calendar);
   Request : constant R.Scope := (Base with delta Missing => R.Allow_Missing);
   Standard : constant R.Series_List := Keys (2);
   Long_Test : constant Boolean := Mode = "bench";
   Targets : R.Series_List :=
     (if Long_Test then Keys (Positive'Value (CLI.Argument (4)))
      elsif Mode = "small" or else Mode = "slow" then (Standard (2), Standard (1), Standard (1), Standard (1))
      else Standard);
   Input : aliased R.Snapshot;
   Started : Time;
   Shifted : constant Boolean := Ada.Environment_Variables.Exists ("REPLAY_CLOCK_SHIFT");
   Wall_Start : Ada.Calendar.Time;

   procedure Report (Name : String) is
   begin
      Put_Line (Name & Duration'Image (To_Duration (Clock - Started)));
   end Report;

   procedure Deliver (With_Indicators : Boolean) is
      Run : R.Session := R.Initialize (Input'Access);
      Batch : R.Batch;
      SMA : array (Targets'Range) of I.SMA.State;
      EMA : array (Targets'Range) of I.EMA.State;
      RSI : array (Targets'Range) of I.RSI.State;
      Rows : Natural := 0;
   begin
      if With_Indicators then
         for Slot in Targets'Range loop
            I.SMA.Initialize (SMA (Slot), 20);
            I.EMA.Initialize (EMA (Slot), 50);
            I.RSI.Initialize (RSI (Slot), 14);
         end loop;
      end if;
      Started := Clock;
      while R.Has_Next (Run) loop
         R.Advance (Run, Batch);
         if not Long_Test then
            Put_Line ("release" & R.Information (Batch).Sequence'Image & " " & R.Information (Batch).Available_At);
         end if;
         for Slot in 1 .. R.Series_Count (Batch) loop
            if R.Available (Batch, Slot) then
               Rows := Rows + 1;
               if With_Indicators then
                  I.SMA.Update (SMA (Slot), R.Observation (Batch, Slot));
                  I.EMA.Update (EMA (Slot), R.Observation (Batch, Slot));
                  I.RSI.Update (RSI (Slot), R.Observation (Batch, Slot));
               elsif not Long_Test then
                  declare
                     Key : constant S.Series := R.Key_At (Batch, Slot);
                  begin
                     Put_Line (To_String (Key.Currency) & " " & To_String (Key.Asof) & " " &
                               B.To_CSV (R.Observation (Batch, Slot)));
                  end;
               end if;
            end if;
         end loop;
         if Mode = "slow" then
            delay 0.01;
         end if;
      end loop;
      if Long_Test then
         pragma Assert (Rows = Targets'Length * C.Session_Count (Calendar));
         Report (if With_Indicators then "delivery+indicators" else "delivery");
      end if;
   end Deliver;

   procedure Query_Only is
      Rows : Natural := 0;
      procedure Work (Reader : S.Bounded_Reader'Class) is
         procedure Count_Row (Item : B.Bar) is
            pragma Unreferenced (Item);
         begin
            Rows := Rows + 1;
         end Count_Row;
      begin
         for Key of Targets loop
            S.Query (Reader, Key, Request.Replay_Start & "T00:00:00Z", Request.Replay_End & "T23:59:59Z",
                     R.Max_Sessions + 1, Count_Row'Access);
         end loop;
      end Work;
   begin
      Started := Clock;
      S.SQLite.With_Read_Snapshot (DB_Path, Work'Access);
      Report ("sqlite read/decode only");
      pragma Assert (Rows = Targets'Length * C.Session_Count (Calendar));
   end Query_Only;

   procedure Validate_Only is
      Rows : Market.Fixtures.Bar_Vectors.Vector;
      Generated : R.Snapshot;
      procedure Read
        (Key : S.Series; First, Last : C.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : S.Series; Item : B.Bar))
      is
         use type S.Series;
         Per_Key : constant Natural := C.Session_Count (Calendar);
      begin
         pragma Assert (First (1 .. 10) = Request.Replay_Start and Last (1 .. 10) = Request.Replay_End);
         for Slot in Targets'Range loop
            if Targets (Slot) = Key then
               for N in 1 .. Natural'Min (Limit, Per_Key) loop
                  Visit (Key, Rows.Element ((Slot - Targets'First) * Per_Key + N));
               end loop;
               return;
            end if;
         end loop;
         raise Program_Error with "unknown benchmark key";
      end Read;
   begin
      for Key of Targets loop
         for N in 1 .. C.Session_Count (Calendar) loop
            Rows.Append (Bar (Key, C.Session_At (Calendar, N).Label_UTC, N));
         end loop;
      end loop;
      Started := Clock;
      R.Admit (Generated, Request, Calendar, Targets, Read'Access);
      Report ("in-memory validation+copy (prebuilt rows)");
      pragma Assert (R.Digest (Input) = R.Digest (Generated));
   end Validate_Only;
begin
   if Mode = "small" or else Mode = "slow" then
      Targets (1).Asof := To_Unbounded_String ("2024-02-01");
      Targets (3).Currency := To_Unbounded_String ("CAD");
      Targets (4).Provider := B.Alpaca;
      Targets (4).Feed := B.IEX;
      Targets (4).Adjustment := B.Split;
   end if;
   if Shifted then
      Wall_Start := Ada.Calendar.Clock;
   end if;
   Started := Clock;
   begin
      R.SQLite.Capture (Input, DB_Path, Request, Calendar, Targets,
                        (Per_Series => (if Mode = "overflow" then 1 else R.Max_Sessions), others => <>));
   exception
      when S.Busy | S.Invalid_Database | R.Invalid_Observation | R.Limit_Exceeded =>
         begin
            declare
               Run : R.Session := R.Initialize (Input'Access);
            begin
               raise Program_Error with "published failed capture";
            end;
         exception
            when R.Not_Admitted => null;
         end;
         raise;
   end;
   if Shifted then
      --  Qualify the test injection itself, not just the unchanged output.
      declare
         use type Ada.Calendar.Time;
      begin
         pragma Assert (Wall_Start - Ada.Calendar.Clock > 190_000_000.0);
      end;
   end if;

   if Long_Test then
      Report ("sqlite capture+validation");
      Query_Only;
      Validate_Only;
      Started := Clock;
      declare
         Hash : constant String := R.Digest (Input);
      begin
         Report ("digest");
         Put_Line ("sha256 " & Hash);
      end;
      Deliver (False);
      Deliver (True);
   else
      if Mode = "pause" then
         Put_Line ("captured");
         Flush;
         pragma Assert (Get_Line = "go");
      end if;
      Put_Line ("digest " & R.Digest (Input));
      Deliver (False);
   end if;
end Test_Replay_SQLite;
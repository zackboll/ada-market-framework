--  SPDX-License-Identifier: Apache-2.0
--  Run with DATABASE FIXTURE memory|db|bench (docs/intraday-strategies.md).
--  Emit callback, decision and byte evidence or streaming timings. Errors propagate.
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday.Calendars;
with Market.Fixtures;
with Market.Indicators.SMA;
with Market.Replay.Intraday.SQLite;
with Market.Storage;
with Market.Strategies.Intraday.Runner;

procedure Minute_Strategy_Probe is
   package B renames Market.Bars;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package R renames I.Runner;
   package C renames Market.Collection.Intraday;
   package SMA renames Market.Indicators.SMA;
   package K renames Market.Storage;
   use type Market.Replay.Phase, S.Run_Outcome, K.Series, Market.Indicators.Value;
   Mode : constant String := Argument (3);
   File : File_Type;
   function Line return String is (Get_Line (File));
   function Number return Natural is (Natural'Value (Line));
   function Metadata (Info : M.Release) return String is
     (Info.Sequence'Image & " " & Info.Day & Info.Interval_Index'Image & " " & Info.Label &
      " " & Info.Available_At & " " & Info.Stage'Image);
   function Identity (Key : K.Series) return String is
     (B.Image (Key.Provider) & " " & To_String (Key.Symbol) & " " & B.Image (Key.Feed) & " " &
      B.Image (Key.Adjustment) & " " & To_String (Key.Timeframe) & " " & To_String (Key.Currency) &
      " " & To_String (Key.Asof));

   type Work is (Replay, Dispatch, Average, Decide, Encode, Verify);
   type States is array (1 .. Market.Replay.Max_Series) of SMA.State;
   type Rule is limited new I.Strategy with record
      Job : Work;
      Means : States;
      Calls, Starts, Finishes : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
      if Self.Job >= Average then
         for State of Self.Means loop
            SMA.Initialize (State, 2);
         end loop;
      end if;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed);
      Self.Finishes := Self.Finishes + 1;
   end Finish;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is
   begin
      Self.Calls := Self.Calls + 1;
      if Self.Job = Dispatch then
         return;
      end if;
      if Self.Job = Verify then
         Put_Line ("C" & Metadata (M.Information (Batch)));
      end if;
      for J in 1 .. M.Series_Count (Batch) loop
         if Self.Job = Verify then
            Put_Line ("K " & Identity (M.Key_At (Batch, J)) & " " &
                      (if M.Available (Batch, J) then B.To_CSV (M.Observation (Batch, J)) else "-"));
         end if;
         if M.Available (Batch, J) then
            SMA.Update (Self.Means (J), M.Observation (Batch, J));
         end if;
      end loop;
      if Self.Job = Average or else M.Information (Batch).Stage = Market.Replay.Warm_Up then
         return;
      end if;
      for J in reverse 1 .. M.Series_Count (Batch) loop
         if M.Available (Batch, J) and then SMA.Is_Ready (Self.Means (J)) then
            declare
               Close : constant Market.Indicators.Value := Market.Indicators.Value (B.Close_Price (M.Observation (Batch, J)));
               Mean : constant Market.Indicators.Value := SMA.Current (Self.Means (J)).Amount;
            begin
               if Close /= Mean then
                  I.Set_Target (Decisions, J, M.Key_At (Batch, J), (if Close > Mean then 1.25000001 else 0.0));
               end if;
            end;
         end if;
      end loop;
   end On_Release;

   --  Linux process high-water mark includes snapshot allocation and admission.
   function Peak_KiB return Natural is
      Status : File_Type;
   begin
      Open (Status, In_File, "/proc/self/status");
      loop
         declare
            Row : constant String := Get_Line (Status);
         begin
            if Row'Length >= 6 and then Row (1 .. 6) = "VmHWM:" then
               Close (Status);
               return Natural'Value (Row (8 .. Row'Last - 3));
            end if;
         end;
      end loop;
   end Peak_KiB;

   procedure Execute (Input : aliased in M.Snapshot; Job : Work) is
      Cursor : M.Session := M.Initialize (Input'Access);
      Self : Rule;
      Count, Bytes, Publications : Natural := 0;
      Started : Time;
      procedure Consume (Batch : R.Decision_Batch) is
      begin
         Publications := Publications + 1;
         Count := Count + R.Intention_Count (Batch);
         if Job = Verify then
            Put_Line ("D" & Metadata (R.Information (Batch)) & R.Intention_Count (Batch)'Image);
            for J in 1 .. R.Intention_Count (Batch) loop
               declare
                  Item : constant R.Intention := R.Intention_At (Batch, J);
               begin
                  Put_Line ("T " & Identity (Item.Key) & Item.Target'Image);
               end;
            end loop;
            Put_Line ("B " & R.Canonical_Image (Batch));
         elsif Job = Encode then
            Bytes := Bytes + R.Canonical_Image (Batch)'Length;
         end if;
      end Consume;
   begin
      Self.Job := Job;
      Started := Clock;
      if Job = Replay then
         declare
            Batch : M.Batch;
         begin
            while M.Has_Next (Cursor) loop
               M.Advance (Cursor, Batch);
               Self.Calls := Self.Calls + 1;
            end loop;
         end;
      else
         R.Run (Self, Cursor, 1.25000001, Consume'Access);
         pragma Assert (Self.Starts = 1 and Self.Finishes = 1);
      end if;
      declare
         Elapsed : constant Duration := To_Duration (Clock - Started);
      begin
         pragma Assert (Self.Calls = M.Totals (Input).Releases);
         if Job /= Verify then
            pragma Assert (Job = Replay or Publications = Self.Calls);
            Put_Line (Job'Image & Elapsed'Image & Self.Calls'Image & Count'Image & Bytes'Image & Peak_KiB'Image);
         end if;
      end;
   end Execute;
begin
   Open (File, In_File, Argument (2));
   declare
      Calendar : constant C.Schedule := C.Calendars.Decode (Line, Market.Collection.Max_Sessions, C.Max_Intervals);
      Request : M.Scope;
      Limits : M.Bounds;
      Keys : Market.Replay.Series_List (1 .. Number);
      Rows : array (Keys'Range) of Market.Fixtures.Bar_Vectors.Vector;
      Input : aliased M.Snapshot;
      Started : Time;
      procedure Read
        (Key : K.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
         Visit : not null access procedure (Actual : K.Series; Item : B.Bar))
      is
         Sent : Natural := 0;
      begin
         for J in Keys'Range loop
            if Keys (J) = Key then
               for Row of Rows (J) loop
                  if B.Timestamp (Row) >= First and then B.Timestamp (Row) <= Last then
                     Visit (Key, Row);
                     Sent := Sent + 1;
                     exit when Sent = Limit;
                  end if;
               end loop;
            end if;
         end loop;
      end Read;
   begin
      Request.First := Line;
      Request.Evaluation_Start := Line;
      Request.Last := Line;
      Request.Lag := Number;
      Request.Availability_Cutoff := Line;
      if Line = "allow-missing" then
         Request.Missing := Market.Replay.Allow_Missing;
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
      if Mode = "memory" then
         M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
      else
         M.SQLite.Capture (Input, Argument (1), Request, Calendar, Keys, Limits);
      end if;
      if Mode = "bench" then
         Put_Line ("ADMIT" & To_Duration (Clock - Started)'Image & Peak_KiB'Image);
         for Job in Replay .. Encode loop
            Execute (Input, Job);
         end loop;
      else
         Put_Line ("admitted");
         if Mode = "db" then
            --  The parent releases us only after observing the SQLite close.
            Flush;
            Skip_Line;
         end if;
         Execute (Input, Verify);
      end if;
   end;
end Minute_Strategy_Probe;

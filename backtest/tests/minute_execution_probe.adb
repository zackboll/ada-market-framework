--  SPDX-License-Identifier: Apache-2.0
--  Run with DATABASE FIXTURE memory|db|bench (docs/intraday-backtest.md).
--  Emit callback, decision and byte evidence or streaming timings. Errors propagate.
with Ada.Command_Line; use Ada.Command_Line;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday.Calendars;
with Market.Fixtures;
with Market.Backtest.Intraday;
with GNAT.SHA256;
with Market.Replay.Intraday.SQLite;
with Market.Storage;
with Market.Strategies.Intraday.Runner;

procedure Minute_Execution_Probe is
   package B renames Market.Bars;
   package M renames Market.Replay.Intraday;
   package S renames Market.Strategies;
   package I renames S.Intraday;
   package R renames I.Runner;
   package C renames Market.Collection.Intraday;
   package X renames Market.Backtest.Intraday;
   package K renames Market.Storage;
   use type S.Run_Outcome, K.Series, S.Quantity, Market.Backtest.Opening_Disposition;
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

   Benchmark : constant Boolean := Mode = "bench";
   Ceiling : S.Target_Quantity;
   --  Small oracle scenarios supply explicit scripts; large benchmarks
   --  generate alternating targets online without allocating a script.
   Script : array (1 .. 64, 1 .. Market.Replay.Max_Series) of S.Quantity;
   Forward, Slow : Boolean;
   type Rule is limited new I.Strategy with record
      Began : Time;
      Calls, Starts, Finishes : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome);
   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Began := Clock;
      Self.Starts := Self.Starts + 1;
   end Start;
   overriding procedure Finish (Self : in out Rule; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed);
      Self.Finishes := Self.Finishes + 1;
   end Finish;
   overriding procedure On_Release (Self : in out Rule; Batch : M.Batch; Decisions : in out I.Decision_Set) is
      N : constant Positive := M.Information (Batch).Sequence;
      Width : constant Positive := M.Series_Count (Batch);
   begin
      Self.Calls := Self.Calls + 1;
      if Slow then
         delay 0.001;
      end if;
      if not Benchmark then
         Put_Line ("C" & Metadata (M.Information (Batch)));
         for J in 1 .. Width loop
            Put_Line ("K " & Identity (M.Key_At (Batch, J)) & " " &
                      (if M.Available (Batch, J) then B.To_CSV (M.Observation (Batch, J)) else "-"));
         end loop;
      end if;
      for J in 1 .. Width loop
         declare
            Slot : constant Positive := (if Forward then J else Width + 1 - J);
            Target : constant S.Quantity :=
              (if not Benchmark then Script (N, Slot)
               elsif not M.Available (Batch, Slot) then -1.0
               elsif Ceiling = 0.0 or else (Self.Calls / 20 + N) mod 2 = 0 then 0.0 else Ceiling);
         begin
            if Target >= 0.0 then
               I.Set_Target (Decisions, Slot, M.Key_At (Batch, Slot), Target);
            end if;
         end;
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

   procedure Execute (Input : aliased M.Snapshot) is
      Cursor : M.Session := M.Initialize (Input'Access);
      Plain, Sim : Rule;
      Started : Time;
      Runner_Time : Duration := 0.0;
      Bytes, Fills, Count : Natural := 0;
      Hash : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      procedure Consume (Batch : R.Decision_Batch) is
      begin
         Count := Count + R.Intention_Count (Batch);
      end Consume;
      procedure Write (Chunk : String) is
      begin
         Bytes := Bytes + Chunk'Length;
         if not Benchmark then
            Put (Chunk);
            GNAT.SHA256.Update (Hash, Chunk);
         end if;
      end Write;
   begin
      if Benchmark then
         Started := Clock;
         R.Run (Plain, Cursor, Ceiling, Consume'Access);
         Runner_Time := To_Duration (Clock - Started);
      end if;
      Started := Clock;
      declare
         Item : constant X.Result := X.Run (Input'Access, Sim, Ceiling, X.Next_Eligible_Minute_Open);
         Elapsed : constant Duration := To_Duration (Clock - Started);
         Encoding : Time;
      begin
         pragma Assert (Sim.Calls = M.Totals (Input).Releases and Sim.Starts = 1 and Sim.Finishes = 1);
         Encoding := Clock;
         X.Write_Trace (Item, Write'Access);
         if Benchmark then
            pragma Assert (X.Event_Count (Item) = M.Totals (Input).Missing or else Count > 0);
            declare
               Serialization : constant Duration := To_Duration (Clock - Encoding);
            begin
               for J in 1 .. X.Event_Count (Item) loop
                  if X.Event_At (Item, J).Disposition = Market.Backtest.Filled then
                     Fills := Fills + 1;
                  end if;
               end loop;
               Put_Line (Runner_Time'Image & To_Duration (Sim.Began - Started)'Image & Elapsed'Image &
                         Serialization'Image & Fills'Image & Bytes'Image & Peak_KiB'Image & Count'Image);
            end;
         else
            New_Line;
            Put_Line (GNAT.SHA256.Digest (Hash));
            for N in 1 .. Sim.Calls loop
               Put_Line ("M" & Metadata (X.Minute_At (Item, N)));
               for J in 1 .. X.Instrument_Count (Item) loop
                  declare
                     D : constant X.Target_Intent := X.Decision_At (Item, N, J);
                  begin
                     if D.Present then
                        Put_Line ("D" & D.Origin.Sequence'Image & J'Image & D.Target'Image);
                     end if;
                  end;
               end loop;
            end loop;
            for J in 1 .. X.Event_Count (Item) loop
               declare
                  E : constant X.Opening_Event := X.Event_At (Item, J);
                  T : constant X.Minute_Timing := X.Minute_At (Item, E.Minute_Sequence);
               begin
                  pragma Assert (E.Key = M.Key_At (Input, E.Slot) and T.Label = E.Opens_At
                                 and T.Interval_Index = E.Interval_Index and T.Day = E.Day);
                  if E.Disposition = Market.Backtest.Filled then
                     pragma Assert (E.Opens_At > E.Origin.Available_At and E.Quantity > 0.0
                                    and E.After = E.Desired and E.Quantity = abs (E.Before - E.After));
                  end if;
               end;
            end loop;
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
      Ceiling := S.Quantity'Value (Line);
      Forward := Number = 1;
      Slow := Number = 1;
      if not Benchmark then
         for N in 1 .. Number loop
            for J in Keys'Range loop
               Script (N, J) := S.Quantity'Value (Line);
            end loop;
         end loop;
      end if;
      Close (File);
      Started := Clock;
      if Mode = "memory" then
         M.Admit (Input, Request, Calendar, Keys, Read'Access, Limits);
      else
         M.SQLite.Capture (Input, Argument (1), Request, Calendar, Keys, Limits);
      end if;
      if Benchmark then
         Put (To_Duration (Clock - Started)'Image);
      else
         Put_Line ("admitted");
         if Mode = "db" then
            Flush;
            Skip_Line;
         end if;
      end if;
      Execute (Input);
   end;
end Minute_Execution_Probe;

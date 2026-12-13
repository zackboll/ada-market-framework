--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with Market.Backtest;
with Market.Backtest.Costs;
with Market.Backtest.Money;
with Market.Backtest.Performance;
with Market.Backtest.Portfolios;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Benchmark_Backtest is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package S renames Market.Strategies;
   package BT renames Market.Backtest;
   package P renames BT.Portfolios;
   package F renames BT.Performance;
   package M renames BT.Money;
   package T renames BT.Costs;
   package Runner renames S.Runner;
   use Ada.Real_Time;
   use type S.Run_Outcome, M.Amount, D.B.Price, S.Quantity;

   Keys : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   Days : constant Positive := Positive'Value (Ada.Command_Line.Argument (2));
   Mode : constant String := Ada.Command_Line.Argument (3);
   Calendar : constant D.C.Session_Calendar := D.Schedule (Days);
   Schedule : BT.Execution_Schedule (1 .. Days);
   Input : aliased R.Snapshot;

   type Probe is limited new S.Strategy with record
      Batches : Natural := 0;
      Started, Finished : Time;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Started := Clock;
      Self.Batches := 0;
   end Start;

   overriding procedure On_Release (Self : in out Probe; Batch : R.Batch; Decisions : in out S.Decision_Set) is
   begin
      Self.Batches := Self.Batches + 1;
      for Slot in 1 .. R.Series_Count (Batch) loop
         S.Set_Target (Decisions, Slot, R.Key_At (Batch, Slot),
                       (if Mode /= "flat" and then Self.Batches mod 2 = 1 then 100.12345678 else 0.0));
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
   begin
      pragma Assert (Outcome = S.Completed and Self.Batches = Days);
      Self.Finished := Clock;
   end Finish;

   procedure Consume (Batch : Runner.Decision_Batch) is
   begin
      pragma Assert (Runner.Intention_Count (Batch) = Keys);
   end Consume;

   --  Separate full-grid kernel probes supplement end-to-end timing. They are
   --  not additive: they exclude replay, logs and mixed execution/marks.
   procedure Kernels (Item : P.Result; Settings : P.Configuration) is
      Observations : F.Observations (1 .. Days);
      Anchor : constant D.C.Timestamp := Schedule (1).Opens_At;
      Mark : constant D.B.Price := 37.12345678;
      Shares : constant S.Target_Quantity := 100.12345678;
      Checksum : M.Amount := 0;
      At_Time : Time;
   begin
      At_Time := Clock;
      for I in 1 .. P.Event_Count (Item) loop
         declare
            Event : constant P.Opening_Event := P.Event_At (Item, I);
            Price : constant D.B.Price := T.Execution_Price (Event.Open_Price, Event.Direction, Settings.Slippage);
         begin
            Checksum := Checksum + T.Fee (Settings.Commission, M.Notional (Price, Event.Quantity));
         end;
      end loop;
      Ada.Text_IO.Put_Line ("execution pricing and fee probe (includes event access) seconds=" &
                            To_Duration (Clock - At_Time)'Image & " checksum=" & Checksum'Image);
      At_Time := Clock;
      for I in 1 .. P.Event_Count (Item) loop
         declare
            Event : constant P.Opening_Event := P.Event_At (Item, I);
         begin
            Checksum := Checksum + M.Released_Basis (Event.Basis_After, Event.Quantity / 2, Event.Quantity);
         end;
      end loop;
      Ada.Text_IO.Put_Line ("partial basis allocation probe (includes event access) seconds=" &
                            To_Duration (Clock - At_Time)'Image & " checksum=" & Checksum'Image);
      At_Time := Clock;
      for I in 1 .. Days loop
         for Slot in 1 .. Keys loop
            --  Vary both inputs to prevent folding this into a constant.
            Checksum := Checksum + M.Notional (Mark + D.B.Price (I), Shares + S.Quantity (Slot));
         end loop;
      end loop;
      Ada.Text_IO.Put_Line ("mark valuation kernel probe seconds=" & To_Duration (Clock - At_Time)'Image &
                            " checksum=" & Checksum'Image);
      for I in Observations'Range loop
         declare
            Value : constant P.Valuation := P.Valuation_At (Item, I);
         begin
            Observations (I) := (Value.Day, Value.At_Time, Value.Account.Equity, Value.Stale_Holdings /= 0);
         end;
      end loop;
      At_Time := Clock;
      declare
         Stats : constant F.Summary := F.Analyze (Settings.Starting_Capital, Anchor, Observations, Settings.Periods);
      begin
         Ada.Text_IO.Put_Line ("performance summary probe seconds=" & To_Duration (Clock - At_Time)'Image &
                               " net=" & M.Image (Stats.Net_Profit));
      end;
   end Kernels;

   Self : Probe;
   Bytes : Natural := 0;
   procedure Count (Chunk : String) is
   begin
      Bytes := Bytes + Chunk'Length;
   end Count;

   procedure Report (Label : String; From : Time) is
   begin
      Ada.Text_IO.Put_Line (Label & " seconds=" & To_Duration (Clock - From)'Image);
   end Report;

   Started : Time := Clock;
begin
   for I in Schedule'Range loop
      declare
         Day : constant D.C.Date := D.C.Session_At (Calendar, I).Day;
      begin
         Schedule (I) := (Day, Day & "T14:30:00Z");
      end;
   end loop;
   Report ("opening schedule construction", Started);
   Started := Clock;
   D.Generate (Input, D.Settings (Calendar), Calendar, D.Keys (Keys));
   Report ("snapshot admission", Started);
   if Mode = "runner" then
      declare
         Cursor : R.Session := R.Initialize (Input'Access);
      begin
         Started := Clock;
         declare
            Digest : constant String := R.Digest (Input);
         begin
            pragma Assert (Digest'Length = 64);
            Report ("replay digest", Started);
         end;
         Started := Clock;
         Runner.Run (Self, Cursor, 100.12345678, Consume'Access);
         Report ("runner with validated decisions", Started);
      end;
   elsif Mode = "portfolio" then
      declare
         Settings : constant P.Configuration :=
           (M.Parse ("10000000000"), 100.12345678, (M.Parse ("1"), 10), 15, P.Cash_Constrained_Next_Open, 252);
         Run : constant P.Result := P.Run (Input'Access, Self, Schedule, Settings);
         Stats : constant P.Report := P.Summary (Run);
      begin
         Ada.Text_IO.Put_Line ("portfolio validation, allocation and replay digest seconds=" &
                               To_Duration (Self.Started - Started)'Image);
         Ada.Text_IO.Put_Line ("runner and execution, ledger, marks and summary seconds=" &
                               To_Duration (Self.Finished - Self.Started)'Image);
         pragma Assert (Stats.Buys + Stats.Sells = Keys * (Days - 1) and Stats.Cash_Deferrals = 0);
         Started := Clock;
         P.Write_Trace (Run, Count'Access);
         Report ("trace encoding (counting sink)", Started);
         Ada.Text_IO.Put_Line ("fills=" & P.Event_Count (Run)'Image & " trace bytes=" & Bytes'Image);
         Kernels (Run, Settings);
      end;
   else
      Started := Clock;
      declare
         Run : constant BT.Result := BT.Run (Input'Access, Self, Schedule, 100.12345678, BT.Next_Session_Open);
         Fills : constant Natural := BT.Event_Count (Run);
      begin
         Ada.Text_IO.Put_Line ("backtest validation, allocation and replay digest seconds=" &
                               To_Duration (Self.Started - Started)'Image);
         Ada.Text_IO.Put_Line ("runner and reconciliation (including any fill recording) seconds=" &
                               To_Duration (Self.Finished - Self.Started)'Image);
         pragma Assert (Fills = (if Mode = "flat" then 0 else Keys * (Days - 1)));
         Started := Clock;
         BT.Write_Trace (Run, Count'Access);
         Report ("trace encoding (counting sink)", Started);
         Ada.Text_IO.Put_Line ("fills=" & Fills'Image & " trace bytes=" & Bytes'Image);
      end;
   end if;
end Benchmark_Backtest;
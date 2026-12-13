--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with GNAT.SHA256;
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

   type Account_Probe is limited new P.Account_Strategy with record
      Work : Probe;
      Bytes : Natural := 0;
      Checksum : M.Amount := 0;
   end record;
   overriding procedure Start (Self : in out Account_Probe);
   overriding procedure On_Account_Release
     (Self : in out Account_Probe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Account_Probe; Outcome : S.Run_Outcome);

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

   overriding procedure Start (Self : in out Account_Probe) is
   begin
      Self.Bytes := 0;
      Self.Checksum := 0;
      Start (Self.Work);
   end Start;

   overriding procedure On_Account_Release
     (Self : in out Account_Probe; Batch : R.Batch; Account : P.Account_Snapshot; Decisions : in out S.Decision_Set)
   is
   begin
      Self.Bytes := Account'Size / 8;
      Self.Checksum := Self.Checksum + P.Balances_Of (Account).Equity;
      for Slot in 1 .. P.Instrument_Count (Account) loop
         Self.Checksum := Self.Checksum + P.Position_At (Account, Slot).Market_Value;
      end loop;
      On_Release (Self.Work, Batch, Decisions);
   end On_Account_Release;

   overriding procedure Finish (Self : in out Account_Probe; Outcome : S.Run_Outcome) is
   begin
      Finish (Self.Work, Outcome);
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
   With_Account : Account_Probe;
   Bytes : Natural := 0;
   Digest : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
   procedure Count (Chunk : String) is
   begin
      Bytes := Bytes + Chunk'Length;
   end Count;

   procedure Hash (Chunk : String) is
   begin
      Count (Chunk);
      GNAT.SHA256.Update (Digest, Chunk);
   end Hash;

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
   elsif Mode = "portfolio" or else Mode = "account" then
      declare
         Settings : constant P.Configuration :=
           (M.Parse ("10000000000"), 100.12345678, (M.Parse ("1"), 10), 15, P.Cash_Constrained_Next_Open, 252);
         Run : constant P.Result :=
           (if Mode = "account" then P.Run_With_Account (Input'Access, With_Account, Schedule, Settings)
            else P.Run (Input'Access, Self, Schedule, Settings));
         Stats : constant P.Report := P.Summary (Run);
         Run_Start : constant Time := (if Mode = "account" then With_Account.Work.Started else Self.Started);
         Run_End : constant Time := (if Mode = "account" then With_Account.Work.Finished else Self.Finished);
      begin
         Ada.Text_IO.Put_Line ("portfolio validation, allocation and replay digest seconds=" &
                                To_Duration (Run_Start - Started)'Image);
         Ada.Text_IO.Put_Line ("runner and execution, ledger, marks and summary seconds=" &
                                To_Duration (Run_End - Run_Start)'Image);
         pragma Assert (Stats.Buys + Stats.Sells = Keys * (Days - 1) and Stats.Cash_Deferrals = 0);
         Started := Clock;
         P.Write_Trace (Run, Hash'Access);
         Report ("trace encoding (counting and hashing sink)", Started);
         Ada.Text_IO.Put_Line ("fills=" & P.Event_Count (Run)'Image & " trace bytes=" & Bytes'Image &
                               " sha256=" & GNAT.SHA256.Digest (Digest));
         if Mode = "account" then
             Ada.Text_IO.Put_Line ("snapshot inline bytes=" & With_Account.Bytes'Image &
                                   " equity and position value checksum=" & With_Account.Checksum'Image);
         end if;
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
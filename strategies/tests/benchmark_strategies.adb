--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Real_Time;
with Ada.Text_IO;
with Market.Indicators.EMA;
with Market.Indicators.SMA;
with Market.Strategies.Runner;
with Replay_Test_Data;

procedure Benchmark_Strategies is
   package D renames Replay_Test_Data;
   package R renames D.R;
   package I renames Market.Indicators;
   package S renames Market.Strategies;
   package Runner renames S.Runner;
   use type Ada.Real_Time.Time, I.Value, S.Quantity;

   type Workload is (Replay_Only, Dispatch, Indicators, Decisions);
   Mode : constant Workload := Workload'Value (Ada.Command_Line.Argument (1));
   Keys : constant Positive := Positive'Value (Ada.Command_Line.Argument (2));
   Days : constant Positive := Positive'Value (Ada.Command_Line.Argument (3));
   Calendar : constant D.C.Session_Calendar := D.Schedule (Days);
   Input    : aliased R.Snapshot;

   type SMA_States is array (1 .. Keys) of I.SMA.State;
   type EMA_States is array (1 .. Keys) of I.EMA.State;

   type Probe is limited new S.Strategy with record
      Seen, Batches : Natural := 0;
      SMA : SMA_States;
      EMA : EMA_States;
   end record;
   overriding procedure Start (Self : in out Probe);
   overriding procedure On_Release
     (Self : in out Probe; Batch : R.Batch; Output : in out S.Decision_Set);
   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome);

   overriding procedure Start (Self : in out Probe) is
   begin
      Self.Seen := 0;
      Self.Batches := 0;
      if Mode in Indicators | Decisions then
         for Slot in 1 .. Keys loop
            I.SMA.Initialize (Self.SMA (Slot), 20);
            I.EMA.Initialize (Self.EMA (Slot), 50);
         end loop;
      end if;
   end Start;

   overriding procedure On_Release
     (Self : in out Probe; Batch : R.Batch; Output : in out S.Decision_Set)
   is
   begin
      Self.Batches := Self.Batches + 1;
      for Slot in 1 .. R.Series_Count (Batch) loop
         if R.Available (Batch, Slot) then
            Self.Seen := Self.Seen + 1;
            if Mode in Indicators | Decisions then
               declare
                  Item : constant D.B.Bar := R.Observation (Batch, Slot);
               begin
                  I.SMA.Update (Self.SMA (Slot), Item);
                  I.EMA.Update (Self.EMA (Slot), Item);
               end;
            end if;
         end if;
      end loop;
      if Mode = Decisions then
         for Slot in 1 .. R.Series_Count (Batch) loop
            declare
               Fast : constant I.Sample := I.SMA.Current (Self.SMA (Slot));
               Slow : constant I.Sample := I.EMA.Current (Self.EMA (Slot));
            begin
               S.Set_Target (Output, Slot, R.Key_At (Batch, Slot),
                             (if Fast.Ready and then Slow.Ready and then Fast.Amount > Slow.Amount
                              then 100.12345678 else 0.0));
            end;
         end loop;
      end if;
   end On_Release;

   overriding procedure Finish (Self : in out Probe; Outcome : S.Run_Outcome) is
      use type S.Run_Outcome;
   begin
      if Outcome = S.Completed and then Mode in Indicators | Decisions then
         for Slot in 1 .. Keys loop
            pragma Assert (I.SMA.Is_Ready (Self.SMA (Slot)) and I.EMA.Is_Ready (Self.EMA (Slot)));
         end loop;
      end if;
   end Finish;

   Consumer_Calls, Delivered, Nonzero : Natural := 0;
   procedure Consume (Batch : Runner.Decision_Batch) is
   begin
      Consumer_Calls := Consumer_Calls + 1;
      pragma Assert (Runner.Information (Batch).Sequence = Consumer_Calls);
      for Index in 1 .. Runner.Intention_Count (Batch) loop
         Delivered := Delivered + 1;
         if Runner.Intention_At (Batch, Index).Target /= 0.0 then
            Nonzero := Nonzero + 1;
         end if;
      end loop;
   end Consume;

   Self : Probe;
begin
   D.Generate (Input, D.Settings (Calendar), Calendar, D.Keys (Keys));
   declare
      Session : R.Session := R.Initialize (Input'Access);
      Started : constant Ada.Real_Time.Time := Ada.Real_Time.Clock;
      Elapsed : Duration;
   begin
      if Mode = Replay_Only then
         declare
            Batch : R.Batch;
         begin
            while R.Has_Next (Session) loop
               R.Advance (Session, Batch);
               Self.Batches := Self.Batches + 1;
               for Slot in 1 .. R.Series_Count (Batch) loop
                  if R.Available (Batch, Slot) then
                     Self.Seen := Self.Seen + 1;
                  end if;
               end loop;
            end loop;
         end;
      else
         Runner.Run (Self, Session, 100.12345678, Consume'Access);
      end if;
      Elapsed := Ada.Real_Time.To_Duration (Ada.Real_Time.Clock - Started);
      pragma Assert (Self.Seen = Keys * Days and Self.Batches = Days);
      pragma Assert (Consumer_Calls = (if Mode = Replay_Only then 0 else Days));
      pragma Assert (Delivered = (if Mode = Decisions then Keys * Days else 0));
      pragma Assert (Mode /= Decisions or else Nonzero in 1 .. Delivered - 1);
      Ada.Text_IO.Put_Line (Mode'Image & " seconds=" & Elapsed'Image &
                            " delivered=" & Delivered'Image & " nonzero=" & Nonzero'Image);
   end;
end Benchmark_Strategies;

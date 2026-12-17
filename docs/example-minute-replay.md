# Completed minute replay example

Run `make test-examples` to compile and check this standalone consumer of
[minute replay](replay.md). The first and third labels have observations.
Only those two bars update the two-sample moving average; the missing middle
minute still produces a release. The warm-up sample survives the start of
evaluation. No database, provider or wall clock is involved.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_replay without arguments. See docs/replay.md.
--  Replay invented minutes into a two-bar SMA. Exit 0 or propagate errors.

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Indicators.SMA;
with Market.Replay.Intraday;
with Market.Storage;

procedure Example_Minute_Replay is
   Day : constant String := "2024-01-02";
   function Label (Minute : String) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute & ":00Z");
   Key_A : constant Market.Storage.Series :=
     (Market.Bars.Synthetic, To_Unbounded_String ("A"), Market.Bars.Synthetic_Feed, Market.Bars.Raw,
      To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"), To_Unbounded_String (Day));
   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased Market.Replay.Intraday.Snapshot;
   Mean : Market.Indicators.SMA.State;

   procedure Read
     (Key : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      Sent : Natural := 0;
   begin
      for N in 30 .. 32 loop
         declare
            Stamp : constant String := Label (N'Image (2 .. 3));
         begin
            if N /= 31 and then Stamp >= First and then Stamp <= Last and then Sent < Limit then
               Visit (Key, Market.Bars.Create ("A", Stamp, 30.0, 32.0, 30.0, Market.Bars.Price (N), 1.0,
                                              Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));
               Sent := Sent + 1;
            end if;
         end;
      end loop;
   end Read;
begin
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Label ("30"), Label ("33")));
   Market.Replay.Intraday.Admit
     (Input, (Label ("30"), Label ("32"), Label ("32"), 120, Label ("35"), Market.Replay.Allow_Missing),
      Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key_A], Read'Access);
   Market.Indicators.SMA.Initialize (Mean, Period => 2);
   declare
      Run : Market.Replay.Intraday.Session := Market.Replay.Intraday.Initialize (Input'Access);
      Batch : Market.Replay.Intraday.Batch;
   begin
      while Market.Replay.Intraday.Has_Next (Run) loop
         Market.Replay.Intraday.Advance (Run, Batch);
         Ada.Text_IO.Put (Market.Replay.Intraday.Information (Batch).Available_At);
         if Market.Replay.Intraday.Available (Batch, 1) then
            Market.Indicators.SMA.Update (Mean, Market.Replay.Intraday.Observation (Batch, 1));
            Ada.Text_IO.Put_Line (if Market.Indicators.SMA.Is_Ready (Mean) then " ready" else " warming");
         else
            Ada.Text_IO.Put_Line (" missing");
         end if;
      end loop;
   end;
end Example_Minute_Replay;
```

Expected output:

```text
2024-01-02T14:33:00Z warming
2024-01-02T14:34:00Z missing
2024-01-02T14:35:00Z ready
```

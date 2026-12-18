# Delayed minute execution example

Run `make demo-backtest-minute` or `make test-external-backtest-minute`.
This [minute simulation](intraday-backtest.md) uses synthetic A and B,
submits B first and keeps the final unreconciled targets. Only these two
missing openings are known to have a pending target; in general check
`Pending.Present` before reading its other fields.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_backtest without arguments (docs/intraday-backtest.md).
--  Invented prices only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Backtest.Intraday;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday;

procedure Example_Minute_Backtest is
   Day : constant String := "2024-01-02";
   function Stamp (Minute : Positive) return Market.Collection.Timestamp is
     (Day & "T14:" & Minute'Image (2 .. 3) & ":00Z");
   function Key (Name : String) return Market.Storage.Series is
     (Market.Bars.Synthetic, To_Unbounded_String (Name), Market.Bars.Synthetic_Feed,
      Market.Bars.Raw, To_Unbounded_String ("1Min"), To_Unbounded_String ("USD"),
      To_Unbounded_String (Day));

   procedure Read
     (Series : Market.Storage.Series; First, Last : Market.Collection.Timestamp; Limit : Positive;
      Visit : not null access procedure (Actual : Market.Storage.Series; Item : Market.Bars.Bar))
   is
      --  Zero marks a gap in this fixture only; never send it as a bar.
      type Prices is array (30 .. 39) of Market.Bars.Price;
      Opens : constant Prices :=
        (if Series.Symbol = "A" then [100.0, 101.0, 102.0, 103.0, 104.0, 105.12345678, 106.0, 107.0, 0.0, 109.0]
         else [200.0, 201.0, 202.0, 203.0, 204.0, 0.0, 206.0, 207.0, 208.0, 209.0]);
      use Market.Bars;
      Sent : Natural := 0;
   begin
      for I in Opens'Range loop
         if Opens (I) /= 0.0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Opens (I);
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, P, P, P, 1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Starts, Calls, Warm, Finishes : Natural := 0;
   end record;
   overriding procedure Start (Self : in out Rule);
   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set);
   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome);

   overriding procedure Start (Self : in out Rule) is
   begin
      Self.Starts := Self.Starts + 1;
      Self.Calls := 0;
      Self.Warm := 0;
   end Start;

   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
      use Market.Replay;
      procedure Request (Slot : Positive; Shares : Market.Strategies.Quantity) is
      begin
         Market.Strategies.Intraday.Set_Target
           (Decisions, Slot, Market.Replay.Intraday.Key_At (Batch, Slot), Shares);
      end Request;
   begin
      Self.Calls := Self.Calls + 1;
      if Market.Replay.Intraday.Information (Batch).Stage = Market.Replay.Warm_Up then
         Self.Warm := Self.Warm + 1;
         return;
      end if;
      --  Submit B before A. No request means keep the previous target.
      case Market.Replay.Intraday.Information (Batch).Sequence is
         when 2 => Request (2, 1.0); Request (1, 2.00000001);
         when 3 => Request (2, 0.0); Request (1, 5.0);
         when 4 => Request (2, 3.0); Request (1, 5.0);
         when 5 => Request (1, 0.0);
         when 7 => Request (2, 0.0);
         when 10 => Request (1, 1.25000001);
         when others => null;
      end case;
   end On_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
      use Market.Strategies;
   begin
      pragma Assert (Outcome = Market.Strategies.Completed);
      Self.Finishes := Self.Finishes + 1;
   end Finish;

   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased Market.Replay.Intraday.Snapshot;
   Instance : Rule;
begin
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
   Market.Replay.Intraday.Admit
     (Input, (Stamp (30), Stamp (31), Stamp (39), 120, Stamp (42), Market.Replay.Allow_Missing),
      Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
   declare
      Result : constant Market.Backtest.Intraday.Result := Market.Backtest.Intraday.Run
        (Input'Access, Instance, 10.0, Market.Backtest.Intraday.Next_Eligible_Minute_Open);
      Totals : constant Market.Replay.Intraday.Coverage := Market.Replay.Intraday.Totals (Input);
      Targets, Buys, Sells, Missing : Natural := 0;
      use Market.Backtest, Market.Strategies;
   begin
      pragma Assert (Instance.Starts = 1 and Instance.Finishes = 1 and Instance.Calls = 10 and Instance.Warm = 1);
      pragma Assert (Totals.Expected = 20 and Totals.Present = 18 and Totals.Missing = 2);
      pragma Assert (Market.Backtest.Intraday.Release_Count (Result, Market.Replay.Evaluation) = 9);
      for I in 1 .. Totals.Releases loop
         for J in 1 .. 2 loop
            if Market.Backtest.Intraday.Decision_At (Result, I, J).Present then
               Targets := Targets + 1;
            end if;
         end loop;
      end loop;
      pragma Assert (Targets = 9 and Market.Backtest.Intraday.Event_Count (Result) = 6);
      for I in 1 .. Market.Backtest.Intraday.Event_Count (Result) loop
         declare
            Event : constant Market.Backtest.Intraday.Opening_Event := Market.Backtest.Intraday.Event_At (Result, I);
         begin
            Ada.Text_IO.Put (Event.Opens_At & " " & To_String (Event.Key.Symbol));
            if Event.Disposition = Market.Backtest.Filled then
               pragma Assert (Event.Origin.Available_At < Event.Opens_At);
               if Event.Direction = Market.Backtest.Buy then
                  Buys := Buys + 1;
               else
                  Sells := Sells + 1;
               end if;
               Ada.Text_IO.Put_Line (" " & Event.Direction'Image & Event.Quantity'Image & " at" & Event.Price'Image
                                     & " from " & Event.Origin.Label);
            else
               Missing := Missing + 1;
               Ada.Text_IO.Put_Line (" missing, target" & Event.Pending.Target'Image
                                     & " from " & Event.Pending.Origin.Label);
            end if;
         end;
      end loop;
      pragma Assert (Buys = 3 and Sells = 1 and Missing = 2);
      for J in 1 .. Market.Backtest.Intraday.Instrument_Count (Result) loop
         declare
            Position : constant Market.Backtest.Intraday.Simulated_Position :=
              Market.Backtest.Intraday.Position_At (Result, J);
            Pending : constant Market.Backtest.Intraday.Pending_Target := Market.Backtest.Intraday.Unfulfilled (Position);
         begin
            pragma Assert (Pending.Present and Position.Final = (if J = 1 then 0.0 else 3.0));
            pragma Assert (Pending.Target = (if J = 1 then 1.25000001 else 0.0));
            Ada.Text_IO.Put_Line (To_String (Position.Key.Symbol) & " held" & Position.Final'Image
                                  & " pending" & Pending.Target'Image & " available " & Pending.Origin.Available_At);
         end;
      end loop;
   end;
end Example_Minute_Backtest;
```

Expected output:

```text
2024-01-02T14:35:00Z A BUY 2.00000001 at 105.12345678 from 2024-01-02T14:31:00Z
2024-01-02T14:35:00Z B missing, target 1.00000000 from 2024-01-02T14:31:00Z
2024-01-02T14:36:00Z A BUY 2.99999999 at 106.00000000 from 2024-01-02T14:32:00Z
2024-01-02T14:37:00Z B BUY 3.00000000 at 207.00000000 from 2024-01-02T14:33:00Z
2024-01-02T14:38:00Z A missing, target 0.00000000 from 2024-01-02T14:34:00Z
2024-01-02T14:39:00Z A SELL 5.00000000 at 109.00000000 from 2024-01-02T14:34:00Z
A held 0.00000000 pending 1.25000001 available 2024-01-02T14:42:00Z
B held 3.00000000 pending 0.00000000 available 2024-01-02T14:39:00Z
```

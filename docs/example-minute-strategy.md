# Completed minute strategy example

Run `make test-examples` or `make test-external-strategies-minute`.
This [minute strategy](intraday-strategies.md) maintains separate two-close
averages for invented A and B. It processes seven labels in the half-open
14:30–14:40 UTC interval, ending at 14:36 inclusive. The first three warm up
the windows. The 120-second delay follows completion. Missing bars do not
update state. Above the mean requests 1.25000001 shares; below requests zero.
Equality or unreadiness omits a target. At 14:34 both keys are missing; at
14:35 A equals its mean and B is absent. Both releases publish empty batches.
Changing only B's last close from 22 to 14 changes only its last target, to zero.

```ada
--  SPDX-License-Identifier: Apache-2.0

--  Run example_minute_strategy without arguments (docs/intraday-strategies.md).
--  Invented closes only. Exit 0 on success; errors propagate.
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Collection.Intraday;
with Market.Indicators.SMA;
with Market.Replay.Intraday;
with Market.Storage;
with Market.Strategies.Intraday.Runner;

procedure Example_Minute_Strategy is
   use type Market.Replay.Phase, Market.Indicators.Value, Market.Strategies.Run_Outcome;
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
      type Prices is array (30 .. 36) of Natural;
      Closes : constant Prices := (if Series.Symbol = "A" then [10, 0, 12, 14, 0, 14, 12]
                                   else [20, 0, 18, 16, 0, 0, 22]);
      Sent : Natural := 0;
   begin
      for I in Closes'Range loop
         if Closes (I) /= 0 and then Stamp (I) >= First and then Stamp (I) <= Last then
            declare
               P : constant Market.Bars.Price := Market.Bars.Price (Closes (I));
            begin
               Visit (Series, Market.Bars.Create (To_String (Series.Symbol), Stamp (I),
                      P, P, P, P, 1.0, Series.Provider, Series.Feed, Series.Adjustment));
               Sent := Sent + 1;
               exit when Sent = Limit;
            end;
         end if;
      end loop;
   end Read;

   type Windows is array (1 .. 2) of Market.Indicators.SMA.State;
   type Rule is limited new Market.Strategies.Intraday.Strategy with record
      Means : Windows;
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
      for Mean of Self.Means loop
         Market.Indicators.SMA.Initialize (Mean, Period => 2);
      end loop;
   end Start;

   overriding procedure On_Release
     (Self : in out Rule; Batch : Market.Replay.Intraday.Batch;
      Decisions : in out Market.Strategies.Intraday.Decision_Set) is
   begin
      Self.Calls := Self.Calls + 1;
      for I in Self.Means'Range loop
         if Market.Replay.Intraday.Available (Batch, I) then
            Market.Indicators.SMA.Update (Self.Means (I), Market.Replay.Intraday.Observation (Batch, I));
         end if;
      end loop;
      if Market.Replay.Intraday.Information (Batch).Stage = Market.Replay.Warm_Up then
         Self.Warm := Self.Warm + 1;
         return;
      end if;
      --  Decide only after updating the whole cross-section. Submit B first.
      for I in reverse Self.Means'Range loop
         if Market.Replay.Intraday.Available (Batch, I) and then Market.Indicators.SMA.Is_Ready (Self.Means (I)) then
            declare
               Close : constant Market.Indicators.Value := Market.Indicators.Value
                 (Market.Bars.Close_Price (Market.Replay.Intraday.Observation (Batch, I)));
               Mean : constant Market.Indicators.Value := Market.Indicators.SMA.Current (Self.Means (I)).Amount;
            begin
               if Close /= Mean then
                  Market.Strategies.Intraday.Set_Target
                    (Decisions, I, Market.Replay.Intraday.Key_At (Batch, I),
                     (if Close > Mean then 1.25000001 else 0.0));
               end if;
            end;
         end if;
      end loop;
   end On_Release;

   overriding procedure Finish (Self : in out Rule; Outcome : Market.Strategies.Run_Outcome) is
   begin
      Self.Finishes := Self.Finishes + 1;
      pragma Assert (Outcome = Market.Strategies.Completed);
   end Finish;

   Publications, Empty, Targets : Natural := 0;
   procedure Show (Batch : Market.Strategies.Intraday.Runner.Decision_Batch) is
      Info : constant Market.Replay.Intraday.Release := Market.Strategies.Intraday.Runner.Information (Batch);
      Count : constant Natural := Market.Strategies.Intraday.Runner.Intention_Count (Batch);
   begin
      Publications := Publications + 1;
      Targets := Targets + Count;
      Ada.Text_IO.Put (Info.Available_At & " source " & Info.Label);
      if Count = 0 then
         Empty := Empty + 1;
         Ada.Text_IO.Put (" no targets");
      end if;
      for I in 1 .. Count loop
         declare
            Item : constant Market.Strategies.Intraday.Runner.Intention :=
              Market.Strategies.Intraday.Runner.Intention_At (Batch, I);
         begin
            Ada.Text_IO.Put (" " & To_String (Item.Key.Symbol) & Item.Target'Image);
         end;
      end loop;
      Ada.Text_IO.New_Line;
   end Show;

   Spans : Market.Collection.Intraday.Interval_Lists.Vector;
   Input : aliased Market.Replay.Intraday.Snapshot;
   Instance : Rule;
begin
   Spans.Append (Market.Collection.Intraday.Interval'(Day, Stamp (30), Stamp (40)));
   Market.Replay.Intraday.Admit
     (Input, (Stamp (30), Stamp (33), Stamp (36), 120, Stamp (39), Market.Replay.Allow_Missing),
      Market.Collection.Intraday.Create ("demo", "UTC", Day, Day, Spans), [Key ("B"), Key ("A")], Read'Access);
   declare
      Session : Market.Replay.Intraday.Session := Market.Replay.Intraday.Initialize (Input'Access);
   begin
      Market.Strategies.Intraday.Runner.Run (Instance, Session, 1.25000001, Show'Access);
   end;
   pragma Assert (Instance.Starts = 1 and Instance.Finishes = 1 and Instance.Calls = 7 and Instance.Warm = 3);
   pragma Assert (Publications = 4 and Empty = 2 and Targets = 4);
end Example_Minute_Strategy;
```

Expected output:

```text
2024-01-02T14:36:00Z source 2024-01-02T14:33:00Z A 1.25000001 B 0.00000000
2024-01-02T14:37:00Z source 2024-01-02T14:34:00Z no targets
2024-01-02T14:38:00Z source 2024-01-02T14:35:00Z no targets
2024-01-02T14:39:00Z source 2024-01-02T14:36:00Z A 0.00000000 B 1.25000001
```

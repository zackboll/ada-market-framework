--  SPDX-License-Identifier: Apache-2.0

--  Feeds six invented daily bars to a 3-bar simple moving average, a 3-bar
--  exponential moving average and a 3-period RSI, and prints each reading
--  once its indicator is ready. Then shows a rejected update and a reset.

with Ada.Text_IO;
with Market.Bars;
with Market.Indicators.EMA;
with Market.Indicators.RSI;
with Market.Indicators.SMA;

procedure Example_Indicators is
   package B renames Market.Bars;
   package I renames Market.Indicators;
   package Value_IO is new Ada.Text_IO.Float_IO (I.Value);

   Times : constant array (1 .. 6) of I.Timestamp :=
     ["2024-01-02T21:00:00Z", "2024-01-03T21:00:00Z", "2024-01-04T21:00:00Z",
      "2024-01-05T21:00:00Z", "2024-01-08T21:00:00Z", "2024-01-09T21:00:00Z"];
   Closes : constant array (Times'Range) of B.Price :=
     [100.0, 102.0, 101.0, 104.0, 103.0, 106.0];

   Average  : I.SMA.State;
   Smoothed : I.EMA.State;
   Strength : I.RSI.State;

   function Daily_Bar (Day : Positive) return B.Bar is
     (B.Create ("EXAMPLE", Times (Day), Closes (Day), Closes (Day), Closes (Day),
                Closes (Day), 1_000.0, B.Synthetic, B.Synthetic_Feed, B.Raw));

   procedure Show (Name : String; Reading : I.Sample) is
   begin
      Ada.Text_IO.Put ("  " & Name & ": ");
      if Reading.Ready then
         Value_IO.Put (Reading.Amount, Fore => 1, Aft => 4, Exp => 0);
         Ada.Text_IO.New_Line;
      else
         Ada.Text_IO.Put_Line ("not ready");
      end if;
   end Show;
begin
   I.SMA.Initialize (Average, Period => 3);
   I.EMA.Initialize (Smoothed, Period => 3);
   I.RSI.Initialize (Strength, Period => 3);
   for Day in Times'Range loop
      I.SMA.Update (Average, Daily_Bar (Day));
      I.EMA.Update (Smoothed, Daily_Bar (Day));
      I.RSI.Update (Strength, Daily_Bar (Day));
      Ada.Text_IO.Put_Line (Times (Day) & " close" & B.Price'Image (Closes (Day)));
      Show ("SMA(3)", I.SMA.Current (Average));
      Show ("EMA(3)", I.EMA.Current (Smoothed));
      Show ("RSI(3)", I.RSI.Current (Strength));
   end loop;

   --  A stream accepts only strictly later bars; a rejected bar leaves the
   --  state unchanged.
   begin
      I.SMA.Update (Average, Daily_Bar (1));
      Ada.Text_IO.Put_Line ("unexpected: older bar accepted");
   exception
      when I.Invalid_Stream =>
         Ada.Text_IO.Put_Line ("older bar rejected with Invalid_Stream");
   end;
   Show ("SMA(3) after the rejection", I.SMA.Current (Average));

   --  Reset keeps the period and starts a new warm-up.
   I.SMA.Reset (Average);
   Show ("SMA(3) after Reset", I.SMA.Current (Average));
end Example_Indicators;

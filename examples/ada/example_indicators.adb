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
   package Value_IO is new Ada.Text_IO.Float_IO (Market.Indicators.Value);

   Times : constant array (1 .. 6) of Market.Indicators.Timestamp :=
     ["2024-01-02T21:00:00Z", "2024-01-03T21:00:00Z", "2024-01-04T21:00:00Z",
      "2024-01-05T21:00:00Z", "2024-01-08T21:00:00Z", "2024-01-09T21:00:00Z"];
   Closes : constant array (Times'Range) of Market.Bars.Price :=
     [100.0, 102.0, 101.0, 104.0, 103.0, 106.0];

   Average  : Market.Indicators.SMA.State;
   Smoothed : Market.Indicators.EMA.State;
   Strength : Market.Indicators.RSI.State;

   function Daily_Bar (Day : Positive) return Market.Bars.Bar is
     (Market.Bars.Create
        ("EXAMPLE", Times (Day), Closes (Day), Closes (Day), Closes (Day), Closes (Day),
         1_000.0, Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));

   procedure Show (Name : String; Reading : Market.Indicators.Sample) is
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
   Market.Indicators.SMA.Initialize (Average, Period => 3);
   Market.Indicators.EMA.Initialize (Smoothed, Period => 3);
   Market.Indicators.RSI.Initialize (Strength, Period => 3);
   for Day in Times'Range loop
      Market.Indicators.SMA.Update (Average, Daily_Bar (Day));
      Market.Indicators.EMA.Update (Smoothed, Daily_Bar (Day));
      Market.Indicators.RSI.Update (Strength, Daily_Bar (Day));
      Ada.Text_IO.Put_Line
        (Times (Day) & " close" & Market.Bars.Price'Image (Closes (Day)));
      Show ("SMA(3)", Market.Indicators.SMA.Current (Average));
      Show ("EMA(3)", Market.Indicators.EMA.Current (Smoothed));
      Show ("RSI(3)", Market.Indicators.RSI.Current (Strength));
   end loop;

   --  A stream accepts only strictly later bars; a rejected bar leaves the
   --  state unchanged.
   begin
      Market.Indicators.SMA.Update (Average, Daily_Bar (1));
      Ada.Text_IO.Put_Line ("unexpected: older bar accepted");
   exception
      when Market.Indicators.Invalid_Stream =>
         Ada.Text_IO.Put_Line ("older bar rejected with Invalid_Stream");
   end;
   Show ("SMA(3) after the rejection", Market.Indicators.SMA.Current (Average));

   --  Reset keeps the period and starts a new warm-up.
   Market.Indicators.SMA.Reset (Average);
   Show ("SMA(3) after Reset", Market.Indicators.SMA.Current (Average));
end Example_Indicators;

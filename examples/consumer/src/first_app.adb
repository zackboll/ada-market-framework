--  SPDX-License-Identifier: Apache-2.0

--  First program outside the framework: average the closes of three invented
--  bars, then let a rejected bar show how errors arrive.

with Ada.Text_IO; use Ada.Text_IO;
with Market.Bars;
with Market.Indicators.SMA;

procedure First_App is
   use Market.Bars;

   function Day (Number : Positive; Close : Price) return Bar is
     (Create
        (Symbol       => "DEMO",
         Timestamp    => "2024-01-0" & Integer'Image (Number) (2) & "T00:00:00Z",
         Opening      => Close,
         High         => Close + 0.50,
         Low          => Close - 0.50,
         Closing      => Close,
         Trade_Volume => 100.0,
         Source       => Synthetic,
         Feed         => Synthetic_Feed,
         Adjustment   => Raw));

   Average : Market.Indicators.SMA.State;
begin
   Market.Indicators.SMA.Initialize (Average, Period => 3);
   for Number in 1 .. 3 loop
      Market.Indicators.SMA.Update (Average, Day (Number, Price (10 * Number)));
      Put_Line ("day" & Number'Image & ", average ready: "
                & Market.Indicators.SMA.Is_Ready (Average)'Image);
   end loop;
   Put_Line ("average close:"
             & Integer (Market.Indicators.SMA.Current (Average).Amount)'Image);

   Market.Indicators.SMA.Update (Average, Day (4, 0.25));
exception
   when Invalid_Bar =>
      Put_Line ("a bar with a negative low was rejected");
end First_App;

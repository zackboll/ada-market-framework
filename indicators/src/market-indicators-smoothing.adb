--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.Smoothing is
   procedure Add (Sum : in out Accumulator; Term : Value) is
      Adjusted : constant Value := Term - Sum.Roundoff;
      Total    : constant Value := Finite (Sum.Total + Adjusted);
   begin
      Sum.Roundoff := (Total - Sum.Total) - Adjusted;
      Sum.Total := Total;
   end Add;

   procedure Push
     (Mean : in out Mean_State; Period : Period_Type; Weight, Input : Value)
   is
   begin
      if Period = 1 then
         Mean := (1, (Finite (Input), 0.0));
      elsif Mean.Count < Period then
         Add (Mean.Sum, Input);
         Mean.Count := Mean.Count + 1;
         if Mean.Count = Period then
            Mean.Sum :=
              (Finite (Mean.Sum.Total / Value (Period)), 0.0);
         end if;
      else
         --  Equivalent to the weighted-average recurrence. Feed the previous
         --  rounding residual into both the difference and the compensated add.
         Add (Mean.Sum, Weight * ((Input - Mean.Sum.Total) + Mean.Sum.Roundoff));
      end if;
   end Push;
end Market.Indicators.Smoothing;
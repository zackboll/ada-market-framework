--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;

package body Market.Backtest.Return_Math is
   use Backtest.Performance;
   use type Money.Amount;
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Ratio);

   --  Proleptic Gregorian day number, counting 0001-01-01 as 1. Analyze
   --  uses 0 as "no observation yet" and takes differences as the ACT/365
   --  day count of CAGR.
   function Ordinal (Day : Collection.Date) return Natural is
      Prior : constant array (1 .. 12) of Natural := (0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334);
   begin
      Bars.Validate_Timestamp (Day & "T00:00:00Z");
      declare
         Year : constant Positive := Positive'Value (Day (1 .. 4));
         Y : constant Natural := Year - 1;
         Month : constant Positive := Positive'Value (Day (6 .. 7));
         Leap : constant Boolean := Year mod 4 = 0 and then (Year mod 100 /= 0 or else Year mod 400 = 0);
      begin
         return 365 * Y + Y / 4 - Y / 100 + Y / 400 + Prior (Month) + Natural'Value (Day (9 .. 10)) +
           (if Month > 2 and then Leap then 1 else 0);
      end;
   end Ordinal;

   --  Compare nonnegative rational numbers exactly without cross products.
   --  Each continued-fraction step reverses the ordering of reciprocals.
   function Greater (A, B, C, D : Money.Amount) return Boolean is
      A1 : Money.Amount := A;
      B1 : Money.Amount := B;
      C1 : Money.Amount := C;
      D1 : Money.Amount := D;
      Reverse_Order : Boolean := False;
   begin
      loop
         if A1 / B1 /= C1 / D1 then
            return (if Reverse_Order then A1 / B1 < C1 / D1 else A1 / B1 > C1 / D1);
         end if;
         declare
            Left : constant Money.Amount := A1 rem B1;
            Right : constant Money.Amount := C1 rem D1;
         begin
            if Left = 0 or else Right = 0 then
               return (if Reverse_Order then Left = 0 and Right /= 0 else Left /= 0 and Right = 0);
            end if;
            A1 := B1;
            B1 := Left;
            C1 := D1;
            D1 := Right;
         end;
         Reverse_Order := not Reverse_Order;
      end loop;
   end Greater;

   function Growth (Initial, Final : Money.Amount; Days : Natural) return Metric is
      Change : constant Ratio := Ratio (Final - Initial) / Ratio (Initial);
      Exponent : Ratio;
   begin
      if Days = 0 then
         return (Available => False);
      elsif Final = 0 then
         return (True, -1.0);
      end if;
      --  Taylor terms avoid cancellation near one, including a single tick
      --  difference on a large capital base. Else log the positive ratio
      --  directly (Change can round to -1 even when Final is positive).
      Exponent := 365.0 / Ratio (Days) *
        (if abs Change < 1.0E-8 then Change * (1.0 - Change * (0.5 - Change / 3.0))
         else Math.Log (Ratio (Final) / Ratio (Initial)));
      if Exponent >= Math.Log (Ratio'Last) then
         return (Available => False);
      elsif Exponent <= Math.Log (Ratio'Model_Small) then
         return (True, -1.0);
      elsif abs Exponent < 1.0E-8 then
         return (True, Exponent * (1.0 + Exponent * (0.5 + Exponent / 6.0)));
      else
         return (True, Math.Exp (Exponent) - 1.0);
      end if;
   end Growth;
end Market.Backtest.Return_Math;

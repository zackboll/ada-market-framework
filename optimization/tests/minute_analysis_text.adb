--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;

package body Minute_Analysis_Text is
   subtype Ratio is Market.Backtest.Intraday.Performance.Ratio;
   package IA renames Market.Optimization.Intraday_Analysis;
   use type Ratio;

   function Trim (Item : String) return String is (Ada.Strings.Fixed.Trim (Item, Ada.Strings.Both));

   Bits : constant := Ratio'Machine_Mantissa;

   --  X = Fraction * 2**Exponent with Fraction in [0.5, 1). Scaling the
   --  fraction by the full machine mantissa gives an exact integer, held in
   --  128 bits because an extended significand can use all 64 bits.
   function Image (Value : Ratio) return String is
   begin
      if Value = 0.0 then
         return "0:0";
      end if;
      declare
         Mantissa : constant Long_Long_Long_Integer :=
           Long_Long_Long_Integer (Ratio'Scaling (Ratio'Fraction (Value), Bits));
      begin
         return Trim (Mantissa'Image) & ":" & Trim (Integer'Image (Ratio'Exponent (Value) - Bits));
      end;
   end Image;

   Zero : Ratio := 0.0 with Volatile;

   function Value (Text : String) return Ratio is
   begin
      if Text = "nan" then
         return Zero / Zero;
      elsif Text = "inf" then
         return 1.0 / Zero;
      elsif Text = "-inf" then
         return -1.0 / Zero;
      end if;
      declare
         Colon : constant Natural := Ada.Strings.Fixed.Index (Text, ":");
      begin
         return Ratio'Scaling (Ratio (Long_Long_Long_Integer'Value (Text (Text'First .. Colon - 1))),
                               Integer'Value (Text (Colon + 1 .. Text'Last)));
      end;
   end Value;

   function Image (Item : IA.Metric_Value) return String is
     (case Item.Kind is
         when IA.Absent => "-",
         when IA.Monetary => Trim (Item.Amount'Image),
         when IA.Counter => Trim (Item.Number'Image),
         when IA.Approximate => Image (Item.Value));

   function Image (Item : Market.Backtest.Intraday.Performance.Metric) return String is
     (if Item.Available then Image (Item.Value) else "-");
begin
   --  Defeat static folding of the nonfinite test tokens.
   Zero := 0.0;
end Minute_Analysis_Text;

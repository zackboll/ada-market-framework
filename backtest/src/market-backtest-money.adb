--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;

package body Market.Backtest.Money is
   use type Bars.Price, Strategies.Quantity;

   function Parse (Text : String) return Amount is
      Coefficient : Amount := 0;
      Int_Digits, Fraction_Digits : Natural := 0;
      Point : Boolean := False;
      Negative : constant Boolean := Text'Length > 0 and then Text (Text'First) = '-';
   begin
      if Text'Length not in 1 .. 39 then
         raise Invalid_Amount with "money_length";
      end if;
      for I in Text'Range loop
         if Negative and then I = Text'First then
            null;
         elsif Text (I) in '0' .. '9' then
            if Point then
               Fraction_Digits := Fraction_Digits + 1;
            else
               Int_Digits := Int_Digits + 1;
            end if;
            Coefficient := Coefficient * 10 + (Character'Pos (Text (I)) - Character'Pos ('0'));
         elsif Text (I) = '.' and then not Point and then Int_Digits > 0 then
            Point := True;
         else
            raise Invalid_Amount with "money_syntax";
         end if;
      end loop;
      if Int_Digits = 0 or else (Point and then Fraction_Digits not in 1 .. 8) then
         raise Invalid_Amount with "money_digits";
      end if;
      for I in Fraction_Digits + 1 .. 8 loop
         Coefficient := Coefficient * 10;
      end loop;
      return (if Negative then -Coefficient else Coefficient);
   exception
      when Constraint_Error =>
         raise Invalid_Amount with "money_range";
   end Parse;

   function Image (Value : Amount) return String is
      Magnitude : constant Amount := abs Value;
      Whole : constant String := Ada.Strings.Fixed.Trim (Amount'Image (Magnitude / Scale), Ada.Strings.Left);
      Fraction : constant String := Ada.Strings.Fixed.Trim (Amount'Image (Magnitude rem Scale), Ada.Strings.Left);
   begin
      return (if Value < 0 then "-" else "") & Whole & "." & (1 .. 8 - Fraction'Length => '0') & Fraction;
   end Image;

   --  Round Quotient + Remainder / Divisor to nearest, ties to even, for
   --  0 <= Remainder < Divisor; callers pass nonnegative prices,
   --  quantities and basis. Comparing Remainder with Divisor - Remainder,
   --  rather than 2 * Remainder with Divisor, cannot overflow for any
   --  Divisor in Amount.
   function Round (Quotient, Remainder, Divisor : Amount) return Amount is
     (if Remainder > Divisor - Remainder or else
         (Remainder = Divisor - Remainder and then Quotient rem 2 = 1)
      then Quotient + 1 else Quotient);

   function Notional (Price : Bars.Price; Quantity : Strategies.Target_Quantity) return Amount is
      Product : constant Amount := Amount'Integer_Value (Price) * Amount'Integer_Value (Quantity);
   begin
      if Price < 0.0 then
         raise Constraint_Error with "negative_price";
      end if;
      return Round (Product / Scale, Product rem Scale, Scale);
   end Notional;

   function Released_Basis (Basis : Amount; Sold, Held : Strategies.Target_Quantity) return Amount is
      Numerator : constant Amount := Amount'Integer_Value (Sold);
      Denominator : constant Amount := Amount'Integer_Value (Held);
   begin
      if Basis < 0 or else Held = 0.0 or else Sold > Held then
         raise Constraint_Error with "invalid_basis_allocation";
      elsif Sold = Held then
         return Basis;
      end if;
      --  Split Basis before multiplying. The first product cannot exceed
      --  Basis; the second uses at most two 18-digit share coefficients.
      declare
         Whole : constant Amount := (Basis / Denominator) * Numerator;
         Part : constant Amount := (Basis rem Denominator) * Numerator;
      begin
         return Round (Whole + Part / Denominator, Part rem Denominator, Denominator);
      end;
   end Released_Basis;
end Market.Backtest.Money;
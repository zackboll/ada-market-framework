--  SPDX-License-Identifier: Apache-2.0

with Ada.Numerics.Generic_Elementary_Functions;

package body Market.Indicators.Bollinger is
   package Math is new Ada.Numerics.Generic_Elementary_Functions (Value);
   use type Rolling.Window_Sum;

   procedure Initialize (Self : in out State; Period : Integer; Multiplier : Value) is
      N : constant Period_Type := Checked_Period (Period);
   begin
      if not Is_Finite (Multiplier) or else Multiplier <= 0.0 then
         raise Invalid_Parameter with "Bollinger multiplier must be positive and finite";
      end if;
      Rolling.Configure (Self.Closes, N);
      Self.K := Multiplier;
      Self.Stream := Empty_Stream;
      Self.Result := (Ready => False);
   end Initialize;

   function Bands_After_Push
     (Self : State; X : Price_Units; Sum : Rolling.Window_Sum; Time : Timestamp)
      return Reading
   is
      N : constant Rolling.Window_Sum := Rolling.Window_Sum (Rolling.Capacity (Self.Closes));
      --  Center in exact price units around the integer part of the mean.
      --  Only then subtract the small fractional remainder in floating point.
      Center : constant Price_Units := Price_Units (Sum / N);
      Fraction : constant Value := Value (Sum rem N) / Value (N);
      Squared : constant Value := Rolling.Squared_Offsets_After_Push (Self.Closes, X, Center, Fraction);
      Middle : constant Value := Finite (Value (Sum) / (Value (N) * Units_Per_Price));
      Stddev : constant Value := Finite (Math.Sqrt (Finite (Squared) / Value (N))
                                         / Units_Per_Price);
      Width : constant Value := Finite (Self.K * Stddev);
   begin
      return (True, Time, Middle, Finite (Middle + Width), Finite (Middle - Width), Stddev);
   exception
      when Constraint_Error =>
         raise Numerical_Error with "Bollinger calculation exceeded numerical range";
   end Bands_After_Push;

   procedure Update (Self : in out State; Item : Bars.Bar) is
      Stream : constant Stream_State := Next_Stream (Self.Stream, Item);
      X : constant Price_Units := Units (Bars.Close_Price (Item));
      Sum : constant Rolling.Window_Sum := Rolling.Sum_After_Push (Self.Closes, X);
   begin
      if Rolling.Count_After_Push (Self.Closes) = Rolling.Capacity (Self.Closes) then
         Self.Result := Bands_After_Push (Self, X, Sum, Stream.Last_Time);
      end if;
      Rolling.Push (Self.Closes, X, Sum);
      Self.Stream := Stream;
   end Update;

   function Current (Self : State) return Reading is (Self.Result);
   function Is_Ready (Self : State) return Boolean is (Self.Result.Ready);

   procedure Reset (Self : in out State) is
   begin
      Require_Initialized (Self.Stream);
      Rolling.Clear (Self.Closes);
      Self.Stream := Empty_Stream;
      Self.Result := (Ready => False);
   end Reset;
end Market.Indicators.Bollinger;
--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;

package Market.Indicators is
   --  Approximate derived values, not exact prices or storage values.
   type Value is new Long_Long_Float;
   pragma Compile_Time_Error
     (Value'Machine_Radix /= 2 or else Value'Machine_Mantissa < 53,
      "market indicators require at least binary64 precision");

   Max_Period : constant := 4_096;
   subtype Period_Type is Positive range 1 .. Max_Period;
   subtype Timestamp is String (1 .. 20);

   type Sample (Ready : Boolean := False) is record
      case Ready is
         when True =>
            At_Time : Timestamp;
            Amount  : Value;
         when False => null;
      end case;
   end record;

   Invalid_Parameter : exception;
   Not_Initialized   : exception;
   Invalid_Stream    : exception;
   Numerical_Error   : exception;

   --  The child packages own noncopyable state. Initialize before Update or
   --  Reset; Current on a default, reset or warming-up state is not ready.
   --  Serialize access to each state; independent states share no mutable data.
private
   type Stream_State is record
      Configured  : Boolean := False;
      Name_Length : Natural range 0 .. 32 := 0;
      Name        : String (1 .. 32) := (others => ' ');
      Source      : Bars.Data_Source := Bars.Synthetic;
      Feed        : Bars.Data_Feed := Bars.Synthetic_Feed;
      Adjustment  : Bars.Price_Adjustment := Bars.Raw;
      Last_Time   : Timestamp := (others => ' ');
   end record;

   function Empty_Stream return Stream_State is
     ((Configured => True, others => <>));
   procedure Require_Initialized (Stream : Stream_State);
   function Next_Stream
     (Stream : Stream_State; Item : Bars.Bar) return Stream_State;

   function Checked_Period (Period : Integer) return Period_Type;
   function Is_Finite (X : Value) return Boolean;
   function Finite (X : Value) return Value;

   --  All valid bars have positive prices, so differences fit the same
   --  signed decimal range. Transfer the exact coefficient before converting.
   type Price_Units is range -(10 ** 18 - 1) .. 10 ** 18 - 1;
   Units_Per_Price : constant := 100_000_000.0;
   pragma Compile_Time_Error
     (Bars.Price'Small /= 1.0 / Units_Per_Price, "price grid changed");
   function Units (X : Bars.Price) return Price_Units is
     (Price_Units'Integer_Value (X));
   function To_Value (X : Bars.Price) return Value is
     (Value (Units (X)) / Units_Per_Price);
end Market.Indicators;
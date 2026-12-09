--  SPDX-License-Identifier: Apache-2.0

package body Market.Storage.SQLite.Exact is
   use type Interfaces.Integer_64;
   pragma Compile_Time_Error
     (Bars.Price'Small /= 0.00000001 or else Bars.Volume'Small /= 0.00000001,
      "SQLite v1 requires an eight-place decimal scale");

   --  These GNAT attributes convert the integer coefficient of a fixed-point
   --  value (units of Small), not its rounded mathematical value.
   function Scaled (Value : Bars.Price) return Interfaces.Integer_64 is
     (Interfaces.Integer_64'Integer_Value (Value));
   function Scaled (Value : Bars.Volume) return Interfaces.Integer_64 is
     (Interfaces.Integer_64'Integer_Value (Value));

   function Price (Value : Interfaces.Integer_64) return Bars.Price is
     (if Value in -Maximum .. Maximum then Bars.Price'Fixed_Value (Value)
      else raise Invalid_Database with "price_out_of_range");
   function Volume (Value : Interfaces.Integer_64) return Bars.Volume is
     (if Value in -Maximum .. Maximum then Bars.Volume'Fixed_Value (Value)
      else raise Invalid_Database with "volume_out_of_range");
end Market.Storage.SQLite.Exact;
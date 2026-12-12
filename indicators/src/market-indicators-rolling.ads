--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;

private package Market.Indicators.Rolling is
   --  Maximum sum is 4096 * (10**18 - 1), beyond 64 bits. GNAT on the
   --  qualified 64-bit targets supports this signed wide integer type.
   type Window_Sum is range -(Max_Period * (10 ** 18 - 1)) ..
                              Max_Period * (10 ** 18 - 1);
   type Window is new Ada.Finalization.Limited_Controlled with private;

   procedure Configure (Self : in out Window; Period : Period_Type);
   procedure Clear (Self : in out Window);
   function Count_After_Push (Self : Window) return Period_Type;
   function Capacity (Self : Window) return Period_Type;
   function Sum_After_Push (Self : Window; X : Price_Units) return Window_Sum;
   function Squared_Offsets_After_Push
     (Self : Window; X, Center : Price_Units; Fraction : Value) return Value;
   procedure Push (Self : in out Window; X : Price_Units; Sum : Window_Sum);

private
   type Buffer is array (Period_Type range <>) of Price_Units
     with Component_Size => 64;
   type Buffer_Access is access Buffer;
   type Window is new Ada.Finalization.Limited_Controlled with record
      Data  : Buffer_Access;
      Count : Natural range 0 .. Max_Period := 0;
      Slot  : Period_Type := 1;
      Sum   : Window_Sum := 0;
   end record;
   overriding procedure Finalize (Self : in out Window);
end Market.Indicators.Rolling;
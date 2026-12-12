--  SPDX-License-Identifier: Apache-2.0

private package Market.Indicators.Smoothing is
   type Accumulator is record
      Total      : Value := 0.0;
      Roundoff   : Value := 0.0;
   end record;
   procedure Add (Sum : in out Accumulator; Term : Value);

   type Mean_State is record
      Count : Natural range 0 .. Max_Period := 0;
      Sum   : Accumulator;
   end record;

   function EMA_Weight (Period : Period_Type) return Value is
     (2.0 / Value (Period + 1));
   function Wilder_Weight (Period : Period_Type) return Value is
     (1.0 / Value (Period));

   --  Sum until seeded, then retain only the compensated current mean.
   procedure Push
     (Mean : in out Mean_State; Period : Period_Type; Weight, Input : Value);
end Market.Indicators.Smoothing;
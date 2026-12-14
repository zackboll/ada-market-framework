--  SPDX-License-Identifier: Apache-2.0

private package Market.Indicators.Smoothing is
   --  Exponential smoothing shared by `EMA`, `MACD`, `RSI` and `ATR`. A mean
   --  is seeded with the simple average of its first Period inputs, then
   --  follows `mean := mean + Weight * (input - mean)`. Both phases use
   --  compensated (Kahan) summation, so rounding errors do not build up
   --  over long streams.
   --
   --  Callers push into a copy of their state and store it only after every
   --  step of the update succeeded, so a `Numerical_Error` leaves the
   --  indicator unchanged. The compensation relies on each floating-point
   --  operation being rounded as written; compiler options that reassociate
   --  floating-point arithmetic would defeat it.

   --  Compensated sum.
   --  @field Total Current sum, or the mean once seeded.
   --  @field Roundoff Rounding error of the last addition, with the sign
   --    convention of Kahan summation: the exact value is about
   --    `Total - Roundoff`.
   type Accumulator is record
      Total      : Value := 0.0;
      Roundoff   : Value := 0.0;
   end record;

   --  Adds Term with Kahan compensation.
   --  @param Sum Accumulator to update.
   --  @param Term Value to add.
   --  @exception Numerical_Error The new total is not finite; Sum is
   --    unchanged.
   procedure Add (Sum : in out Accumulator; Term : Value);

   --  State of one smoothed mean. The default value is empty.
   --  @field Count Inputs summed so far while seeding; equals the period
   --    once seeded, which is when the mean is ready.
   --  @field Sum The running sum while seeding, then the mean in
   --    `Sum.Total`.
   type Mean_State is record
      Count : Natural range 0 .. Max_Period := 0;
      Sum   : Accumulator;
   end record;

   --  Weight of the standard exponential moving average.
   --  @param Period Smoothing period.
   --  @return `2 / (Period + 1)`.
   function EMA_Weight (Period : Period_Type) return Value is
     (2.0 / Value (Period + 1));

   --  Weight of Wilder's smoothing (RSI and ATR).
   --  @param Period Smoothing period.
   --  @return `1 / Period`.
   function Wilder_Weight (Period : Period_Type) return Value is
     (1.0 / Value (Period));

   --  Sum until seeded, then retain only the compensated current mean.
   --  With a period of 1 the mean is simply the latest input. When the
   --  Period-th input arrives, the mean becomes the compensated sum divided
   --  by Period and the residual is dropped. Afterwards the update adds the
   --  previous residual back into the difference, so that it is measured
   --  from the compensated mean rather than the rounded one.
   --  @param Mean State to update.
   --  @param Period Seeding length; the same on every call.
   --  @param Weight Smoothing weight for Period.
   --  @param Input Next input.
   --  @exception Numerical_Error A result is not finite. Mean may then
   --    be partly updated, which is why callers push into a copy.
   procedure Push
     (Mean : in out Mean_State; Period : Period_Type; Weight, Input : Value);
end Market.Indicators.Smoothing;
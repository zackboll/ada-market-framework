--  SPDX-License-Identifier: Apache-2.0

with Ada.Finalization;

private package Market.Indicators.Rolling is
   --  Fixed-capacity ring of recent closes, in exact price units, with their
   --  exact integer sum, shared by `SMA` and `Bollinger`. Keeping the sum as
   --  an integer of price units means that adding the newest close and
   --  removing the oldest never accumulates floating-point drift, however
   --  long the stream.
   --
   --  The `*_After_Push` functions describe the window as it would be after
   --  `Push`, without changing it. Indicators compute and check their new
   --  reading first and call `Push` last, so an exception (an invalid bar
   --  or a numerical error) leaves the window, and the indicator,
   --  unchanged.

   --  Exact sum of up to `Max_Period` closes in price units.
   --  Maximum sum is 4096 * (10**18 - 1), beyond 64 bits. GNAT on the
   --  qualified 64-bit targets supports this signed wide integer type.
   type Window_Sum is range -(Max_Period * (10 ** 18 - 1)) ..
                              Max_Period * (10 ** 18 - 1);

   --  A ring of the most recent closes. It owns its buffer, which `Configure`
   --  allocates and finalization frees; it cannot be copied. The other
   --  operations except `Clear` require a configured window.
   type Window is new Ada.Finalization.Limited_Controlled with private;

   --  Allocates a buffer of Period closes, frees any previous one, and
   --  empties the window. On `Storage_Error` the window is unchanged.
   --  @param Self Window to configure.
   --  @param Period Capacity.
   procedure Configure (Self : in out Window; Period : Period_Type);

   --  Empties the window, keeping its buffer and capacity.
   --  @param Self Window to empty.
   procedure Clear (Self : in out Window);

   --  Counts the closes after one more push.
   --  @param Self Window.
   --  @return The number of closes the window would hold after one more
   --    `Push`, at most its capacity; a full window means the indicator is
   --    ready.
   function Count_After_Push (Self : Window) return Period_Type;

   --  Gives the window size.
   --  @param Self Window.
   --  @return The configured period.
   function Capacity (Self : Window) return Period_Type;

   --  Computes the sum after one more push.
   --  @param Self Window.
   --  @param X Next close in price units.
   --  @return The exact sum after pushing X: the current sum plus X, less
   --    the oldest close if the window is full.
   function Sum_After_Push (Self : Window; X : Price_Units) return Window_Sum;

   --  Sum of squared deviations for the population variance of a full
   --  window after pushing X, read in place without changing the ring.
   --  The caller passes the mean split as `Center + Fraction` (integer
   --  units and remainder): subtracting the large integer part exactly
   --  before any floating-point arithmetic avoids the cancellation of
   --  squaring raw prices. Valid only when `Count_After_Push` equals the
   --  capacity.
   --  @param Self Window.
   --  @param X Next close in price units; it replaces the oldest close.
   --  @param Center Integer part of the mean, in price units.
   --  @param Fraction Remaining part of the mean, in price units.
   --  @return The sum of `(close - Center - Fraction) ** 2`, in squared
   --    price units.
   function Squared_Offsets_After_Push
     (Self : Window; X, Center : Price_Units; Fraction : Value) return Value;

   --  Commits X, replacing the oldest close when the window is full.
   --  @param Self Window.
   --  @param X Next close in price units.
   --  @param Sum The value `Sum_After_Push (Self, X)` returned; passing it
   --    avoids recomputing the sum.
   procedure Push (Self : in out Window; X : Price_Units; Sum : Window_Sum);

private
   --  Ring storage, indexed from 1.
   type Buffer is array (Period_Type range <>) of Price_Units
     with Component_Size => 64;

   --  Owning pointer to a ring.
   type Buffer_Access is access Buffer;

   --  @field Data Ring of `Capacity` closes; null until configured.
   --  @field Count Closes held, 0 to the capacity.
   --  @field Slot Where the next close goes: the oldest close once full.
   --  @field Sum Exact sum of the held closes.
   type Window is new Ada.Finalization.Limited_Controlled with record
      Data  : Buffer_Access;
      Count : Natural range 0 .. Max_Period := 0;
      Slot  : Period_Type := 1;
      Sum   : Window_Sum := 0;
   end record;

   --  Frees the buffer.
   --  @param Self Window being finalized.
   overriding procedure Finalize (Self : in out Window);
end Market.Indicators.Rolling;
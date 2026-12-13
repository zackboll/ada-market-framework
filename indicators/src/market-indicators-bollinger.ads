--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Rolling;

package Market.Indicators.Bollinger is
   --  Bollinger Bands over the closes of the last `N` bars: a middle band,
   --  the standard deviation of those closes, and upper and lower bands `K`
   --  standard deviations away from the middle.
   --
   --  The middle band equals the `SMA` result for the same period. The
   --  deviation uses the population variance, dividing by `N` rather than
   --  `N - 1`; implementations that use the sample variance give wider
   --  bands. The first reading is ready at the `N`-th bar. With `N = 1` the
   --  deviation is zero and all three bands equal the close.
   --
   --  The closes are held exactly, as `Market.Bars.Price` ticks, in a ring
   --  with an exact integer sum. Deviations are taken from the exact integer
   --  part of the mean before its fractional part is subtracted in floating
   --  point. This avoids the cancellation of computing the variance as
   --  `mean (x ** 2) - mean (x) ** 2`, and the deviation is exactly zero
   --  when all closes in the window are equal.
   --
   --  Memory is `O(N)`: 8 bytes per entry, allocated by `Initialize` and
   --  released when the state is finalized. Updates allocate nothing; they
   --  take constant time during warm-up and `O(N)` time once ready, because
   --  each reading scans the window. The life cycle, series rules,
   --  exceptions and thread safety shared by all indicators are described in
   --  `Market.Indicators`.

   --  Bands state for one series: the period, the multiplier, the last `N`
   --  closes and the latest reading. It is limited and cannot be copied;
   --  the caller declares and owns it. A default state is not initialized
   --  and not ready.
   type State is limited private;
   --  Bands after the latest update: either not ready, or four values for
   --  the window ending at one bar. A reading is an ordinary value; copying
   --  it does not refer back to the state. The default value is not ready.
   --  @field Ready True from the `N`-th bar after `Initialize` or `Reset`.
   --    The other components exist only then; reading them from a reading
   --    that is not ready raises `Constraint_Error` (a discriminant check).
   --  @field Middle Mean of the `N` closes in the window, in price units;
   --    equal to the `SMA` result.
   --  @field Upper `Middle + K * Standard_Deviation`, in price units.
   --  @field Lower `Middle - K * Standard_Deviation`, in price units; it can
   --    be negative.
   --  @field Standard_Deviation Population standard deviation (divisor `N`)
   --    of the closes in the window, in price units; exactly zero when they
   --    are all equal.
   type Reading (Ready : Boolean := False) is record
      case Ready is
         when True =>
            --  Timestamp of the bar that completed the window, as given by
            --  `Market.Bars.Timestamp`.
            At_Time : Timestamp;
            Middle, Upper, Lower, Standard_Deviation : Value;
         when False => null;
      end case;
   end record;

   --  Configures Self with a new period and multiplier and clears its
   --  closes, reading and series binding. Self may be a default state or
   --  one in use. A new ring of `Period` entries replaces the previous one;
   --  if that allocation fails, `Storage_Error` propagates and Self is
   --  unchanged.
   --  @param Self State to configure.
   --  @param Period Number of closes `N` in the window, 1 .. `Max_Period`.
   --  @param Multiplier Band distance `K` in standard deviations, for
   --    example 2.0. It must be positive and finite; there is no default.
   --  @exception Invalid_Parameter Period is outside 1 .. `Max_Period`, or
   --    Multiplier is not positive and finite; Self is unchanged.
   procedure Initialize (Self : in out State; Period : Integer; Multiplier : Value);
   --  Adds the close of Item to the window, dropping the oldest close once
   --  `N` are held. From the `N`-th bar on, recomputes all four values for
   --  the window, labeled with the timestamp of Item. If an exception is
   --  raised, Self is unchanged: the window, reading and series binding
   --  keep their previous values.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series; only its close is used.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   --  @exception Numerical_Error A value is not finite, for example when a
   --    very large multiplier makes the band width exceed the range of
   --    `Value`.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest bands and standard deviation.
   --  @param Self State to read; any state, including a default one.
   --  @return The reading for the window ending at the latest accepted bar.
   --    Not ready before the `N`-th bar after `Initialize` or `Reset`.
   function Current (Self : State) return Reading;
   --  Reports whether `Current` has values.
   --  @param Self State to read; any state.
   --  @return True once `N` bars have been accepted since the last
   --    `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Clears the closes, reading and series binding but keeps the period,
   --  the multiplier and the ring, so the next bar may start another
   --  series. Afterwards Self behaves as after `Initialize` with the same
   --  parameters.
   --  @param Self State to clear.
   --  @exception Not_Initialized Self was never initialized; it is
   --    unchanged.
   procedure Reset (Self : in out State);
private
   --  `Update` evaluates everything that can fail before it assigns a field,
   --  so a failed update leaves the state unchanged.
   --  @field Stream Series binding and last accepted timestamp.
   --  @field Closes Ring of the last `N` closes in price ticks, with their
   --    exact sum; its capacity is the period.
   --  @field K Band multiplier; positive and finite once initialized.
   --  @field Result Latest reading; not ready during warm-up.
   type State is limited record
      Stream : Stream_State;
      Closes : Rolling.Window;
      K      : Value := 1.0;
      Result : Reading;
   end record;
end Market.Indicators.Bollinger;
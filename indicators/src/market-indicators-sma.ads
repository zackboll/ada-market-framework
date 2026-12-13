--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Rolling;

package Market.Indicators.SMA is
   --  Simple moving average: the arithmetic mean of the closing prices of
   --  the last `N` accepted bars, where `N` is the period.
   --
   --  The first result is ready at the `N`-th bar, and every later bar
   --  replaces it. The closes are held exactly, as `Market.Bars.Price`
   --  ticks of 1e-8, in a ring of `N` entries with an exact integer sum;
   --  only the final division is rounded to `Value`. With `N = 1` the
   --  average is the latest close.
   --
   --  Memory is `O(N)`: 8 bytes per entry, allocated by `Initialize` and
   --  released when the state is finalized. Each update takes constant time
   --  and allocates nothing. The life cycle, series rules, exceptions and
   --  thread safety shared by all indicators are described in
   --  `Market.Indicators`.

   --  Moving-average state for one series: the period, the last `N` closes
   --  and the latest result. It is limited and cannot be copied; the caller
   --  declares and owns it. A default state is not initialized and not
   --  ready.
   type State is limited private;

   --  Configures Self with a new period and clears its closes, result and
   --  series binding. Self may be a default state or one in use. A new ring
   --  of `Period` entries replaces the previous one; if that allocation
   --  fails, `Storage_Error` propagates and Self is unchanged.
   --  @param Self State to configure.
   --  @param Period Number of closes averaged, 1 .. `Max_Period`.
   --  @exception Invalid_Parameter Period is outside 1 .. `Max_Period`;
   --    Self is unchanged.
   procedure Initialize (Self : in out State; Period : Integer);
   --  Adds the close of Item to the window, dropping the oldest close once
   --  `N` are held. From the `N`-th bar on, sets the result to the mean of
   --  the window, labeled with the timestamp of Item. If an exception is
   --  raised, Self is unchanged.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest moving average.
   --  @param Self State to read; any state, including a default one.
   --  @return The mean of the `N` closes up to and including the latest
   --    accepted bar, labeled with that bar's timestamp. Not ready before
   --    the `N`-th bar after `Initialize` or `Reset`.
   function Current (Self : State) return Sample;
   --  Reports whether `Current` has a value.
   --  @param Self State to read; any state.
   --  @return True once `N` bars have been accepted since the last
   --    `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Clears the closes, result and series binding but keeps the period and
   --  the ring, so the next bar may start another series. Afterwards Self
   --  behaves as after `Initialize` with the same period.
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
   --  @field Result Latest average; not ready during warm-up.
   type State is limited record
      Stream : Stream_State;
      Closes : Rolling.Window;
      Result : Sample;
   end record;
end Market.Indicators.SMA;
--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.RSI is
   --  Wilder's relative strength index with period `N`: the share of recent
   --  price movement that was upward, in points from 0 to 100.
   --
   --  Each bar after the first splits the change `d` from the previous close
   --  into a gain `max (d, 0)` and a loss `max (-d, 0)`, computed exactly in
   --  `Market.Bars.Price`. The average gain and average loss are each seeded
   --  with the mean of the first `N` changes, then updated as
   --  `(previous * (N - 1) + current) / N` (Wilder smoothing, weight
   --  `1 / N`). The index is `100 * gain / (gain + loss)`, which equals the
   --  usual `100 - 100 / (1 + gain / loss)`: 100 when only gains remain, 0
   --  when only losses remain and 50 when both averages are zero.
   --
   --  The first bar has no change, so the first result is ready at bar
   --  `N + 1`. With `N = 1` the index is 0, 50 or 100 from the latest change
   --  alone. After warm-up with `N > 1`, a bar with an unchanged close
   --  republishes the previous index with the new timestamp: both averages
   --  shrink by the same factor, so the ratio is mathematically unchanged.
   --  The averages still decay; after a very long run of unchanged closes
   --  they can underflow, and the next change then loses the contribution of
   --  the older history.
   --
   --  The state has a fixed size and each update takes constant time. The
   --  life cycle, series rules, exceptions and thread safety shared by all
   --  indicators are described in `Market.Indicators`.

   --  Relative-strength state for one series: the period, the previous
   --  close, the gain and loss averages, the latest result and the series
   --  binding. It is limited and cannot be copied; the caller declares and
   --  owns it. A default state is not initialized and not ready.
   type State is limited private;

   --  Configures Self with a new period and clears its averages, previous
   --  close, result and series binding. Self may be a default state or one
   --  in use.
   --  @param Self State to configure.
   --  @param Period Number of price changes `N` in the seed and the
   --    smoothing, 1 .. `Max_Period`.
   --  @exception Invalid_Parameter Period is outside 1 .. `Max_Period`;
   --    Self is unchanged.
   procedure Initialize (Self : in out State; Period : Integer);
   --  Adds the change from the previous close to the close of Item to the
   --  gain and loss averages and, once `N` changes have been seen, sets the
   --  result. The first bar of a series only records its close. If an
   --  exception is raised, Self is unchanged.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series; only its close is used.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   --  @exception Numerical_Error The index is not finite or lies outside
   --    0 .. 100, a safeguard against rounding error.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest relative strength index.
   --  @param Self State to read; any state, including a default one.
   --  @return The index in points, 0 .. 100, after the latest accepted bar
   --    and labeled with that bar's timestamp. Not ready before bar `N + 1`
   --    after `Initialize` or `Reset`.
   function Current (Self : State) return Sample;
   --  Reports whether `Current` has a value.
   --  @param Self State to read; any state.
   --  @return True once `N + 1` bars (`N` changes) have been accepted since
   --    the last `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Clears the averages, previous close, result and series binding but
   --  keeps the period, so the next bar may start another series.
   --  Afterwards Self behaves as after `Initialize` with the same period.
   --  @param Self State to clear.
   --  @exception Not_Initialized Self was never initialized; it is
   --    unchanged.
   procedure Reset (Self : in out State);
private
   --  `Update` evaluates everything that can fail before it assigns a field,
   --  so a failed update leaves the state unchanged.
   --  @field Stream Series binding and last accepted timestamp.
   --  @field Period Period `N`.
   --  @field Weight `1 / N` (Wilder), computed once by `Initialize`.
   --  @field Previous_Close Close of the last accepted bar; unused before
   --    the first bar.
   --  @field Gain Seed sum, then average, of the gains.
   --  @field Loss Seed sum, then average, of the losses.
   --  @field Result Latest index; republished unchanged for an unchanged
   --    close once ready with `N > 1`.
   type State is limited record
      Stream : Stream_State;
      Period : Period_Type := 1;
      Weight : Value := 1.0;
      Previous_Close : Bars.Price := 0.0;
      Gain, Loss : Smoothing.Mean_State;
      Result : Sample;
   end record;
end Market.Indicators.RSI;
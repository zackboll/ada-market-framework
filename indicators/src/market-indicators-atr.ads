--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.ATR is
   --  Wilder's average true range with period `N`, a measure of price
   --  volatility in price units.
   --
   --  The true range of the first bar after `Initialize` or `Reset` is its
   --  high minus its low. For each later bar it is the largest of high minus
   --  low, `abs (high - previous close)` and `abs (low - previous close)`,
   --  so gaps between bars count. True ranges are computed exactly in
   --  `Market.Bars.Price` before conversion to `Value`.
   --
   --  The average is seeded with the arithmetic mean of the first `N` true
   --  ranges, so the first result is ready at the `N`-th bar. Each later
   --  true range `tr` then updates it as `(previous * (N - 1) + tr) / N`
   --  (Wilder smoothing, weight `1 / N`). With `N = 1` the result is the
   --  latest true range. The recurrence uses compensated summation.
   --
   --  The state has a fixed size and each update takes constant time. The
   --  life cycle, series rules, exceptions and thread safety shared by all
   --  indicators are described in `Market.Indicators`.

   --  Average-true-range state for one series: the period, the previous
   --  close, the seed sum or current average, and the series binding. It is
   --  limited and cannot be copied; the caller declares and owns it. A
   --  default state is not initialized and not ready.
   type State is limited private;

   --  Configures Self with a new period and clears its average, previous
   --  close and series binding. Self may be a default state or one in use.
   --  @param Self State to configure.
   --  @param Period Period `N` of the average, 1 .. `Max_Period`.
   --  @exception Invalid_Parameter Period is outside 1 .. `Max_Period`;
   --    Self is unchanged.
   procedure Initialize (Self : in out State; Period : Integer);
   --  Computes the true range of Item against the previous close, adds it
   --  to the seed or the average, and records the close of Item for the
   --  next bar. If an exception is raised, Self is unchanged.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series; its high, low and close
   --    are used.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest average true range.
   --  @param Self State to read; any state, including a default one.
   --  @return The average after the latest accepted bar, in price units and
   --    labeled with that bar's timestamp. Not ready before the `N`-th bar
   --    after `Initialize` or `Reset`.
   function Current (Self : State) return Sample;
   --  Reports whether `Current` has a value.
   --  @param Self State to read; any state.
   --  @return True once `N` bars have been accepted since the last
   --    `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Clears the average, previous close and series binding but keeps the
   --  period, so the next bar may start another series; its true range is
   --  again high minus low. Afterwards Self behaves as after `Initialize`
   --  with the same period.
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
   --  @field Mean Seed sum of true ranges until `N` are counted, then the
   --    average.
   type State is limited record
      Stream : Stream_State;
      Period : Period_Type := 1;
      Weight : Value := 1.0;
      Previous_Close : Bars.Price := 0.0;
      Mean : Smoothing.Mean_State;
   end record;
end Market.Indicators.ATR;
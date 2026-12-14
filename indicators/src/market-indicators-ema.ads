--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.EMA is
   --  Exponential moving average of closing prices with period `N` and
   --  weight `a = 2 / (N + 1)`.
   --
   --  The average is seeded with the arithmetic mean of the first `N`
   --  closes, so the first result is ready at the `N`-th bar. Each later
   --  close `x` then updates it as `a * x + (1 - a) * previous`. With
   --  `N = 1` the average is the latest close. Implementations that seed
   --  with the first close instead give different values for many bars
   --  after warm-up.
   --
   --  Closes are converted to `Value` as they arrive. The seed sum and the
   --  recurrence use compensated summation to limit accumulated rounding
   --  error. The state has a fixed size and each update takes constant time.
   --  The life cycle, series rules, exceptions and thread safety shared by
   --  all indicators are described in `Market.Indicators`.

   --  Exponential-average state for one series: the period, the seed sum or
   --  current average, and the series binding. It is limited and cannot be
   --  copied; the caller declares and owns it. A default state is not
   --  initialized and not ready.
   type State is limited private;

   --  Configures Self with a new period and clears its average and series
   --  binding. Self may be a default state or one in use.
   --  @param Self State to configure.
   --  @param Period Period `N` of the average, 1 .. `Max_Period`; it sets
   --    the weight `2 / (N + 1)` and the length of the seed.
   --  @exception Invalid_Parameter Period is outside 1 .. `Max_Period`;
   --    Self is unchanged.
   procedure Initialize (Self : in out State; Period : Integer);
   --  Adds the close of Item. Before the `N`-th bar the close joins the
   --  seed; at the `N`-th bar the average becomes the mean of the seed;
   --  afterwards the close updates the average with weight `2 / (N + 1)`.
   --  If an exception is raised, Self is unchanged.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest exponential moving average.
   --  @param Self State to read; any state, including a default one.
   --  @return The average after the latest accepted bar, labeled with that
   --    bar's timestamp. Not ready before the `N`-th bar after `Initialize`
   --    or `Reset`.
   function Current (Self : State) return Sample;
   --  Reports whether `Current` has a value.
   --  @param Self State to read; any state.
   --  @return True once `N` bars have been accepted since the last
   --    `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Clears the average and series binding but keeps the period, so the
   --  next bar may start another series. Afterwards Self behaves as after
   --  `Initialize` with the same period.
   --  @param Self State to clear.
   --  @exception Not_Initialized Self was never initialized; it is
   --    unchanged.
   procedure Reset (Self : in out State);
private
   --  `Update` evaluates everything that can fail before it assigns a field,
   --  so a failed update leaves the state unchanged.
   --  @field Stream Series binding and last accepted timestamp.
   --  @field Period Period `N`.
   --  @field Weight `2 / (N + 1)`, computed once by `Initialize`.
   --  @field Mean Seed sum until `N` closes are counted, then the average;
   --    ready when its count reaches `N`.
   type State is limited record
      Stream : Stream_State;
      Period : Period_Type := 1;
      Weight : Value := 1.0;
      Mean   : Smoothing.Mean_State;
   end record;
end Market.Indicators.EMA;
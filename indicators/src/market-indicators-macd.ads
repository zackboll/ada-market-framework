--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.MACD is
   --  Moving average convergence/divergence: the difference between a fast
   --  and a slow exponential moving average of closes (the line), an
   --  exponential average of the line (the signal), and the line minus the
   --  signal (the histogram). All three are price differences.
   --
   --  Both close averages behave as `EMA`: weight `2 / (N + 1)` and a seed
   --  equal to the mean of their first `N` closes, both starting at the
   --  first bar of the series. The line is ready at bar `Slow_Period`. The
   --  signal is an exponential average with period `Signal_Period` over the
   --  line values, starting with the first line value and seeded with the
   --  mean of the first `Signal_Period` of them. The signal and histogram
   --  are therefore ready at bar `Slow_Period + Signal_Period - 1`. With
   --  `Signal_Period = 1` the signal equals the line and the histogram is
   --  zero.
   --
   --  Each close is first reduced by the first close of the series, exactly
   --  in `Market.Bars.Price`, and then converted to `Value`. The offset
   --  cancels in the line and keeps small differences between nearly equal
   --  averages of high prices. The state has a fixed size and each update
   --  takes constant time. The life cycle, series rules, exceptions and
   --  thread safety shared by all indicators are described in
   --  `Market.Indicators`.

   --  MACD state for one series: the three periods, the three averages, the
   --  first close, the latest result and the series binding. It is limited
   --  and cannot be copied; the caller declares and owns it. A default
   --  state is not initialized and not ready.
   type State is limited private;
   --  Results after the latest update, as three samples with separate
   --  readiness. When ready, all three are labeled with the same bar. A
   --  reading is an ordinary value; copying it does not refer back to the
   --  state. In the default value nothing is ready.
   --  @field Line Fast close average minus slow close average; ready from
   --    bar `Slow_Period`.
   --  @field Signal Exponential average of the line with period
   --    `Signal_Period`; ready from bar `Slow_Period + Signal_Period - 1`.
   --  @field Histogram `Line` minus `Signal`; ready together with `Signal`.
   type Reading is record
      Line, Signal, Histogram : Sample;
   end record;

   --  Configures Self with new periods and clears its averages, result and
   --  series binding. Self may be a default state or one in use. There are
   --  no default periods; 12, 26 and 9 are a common choice.
   --  @param Self State to configure.
   --  @param Fast_Period Period of the fast close average, 1 .. `Max_Period`
   --    and less than Slow_Period.
   --  @param Slow_Period Period of the slow close average, 2 ..
   --    `Max_Period`.
   --  @param Signal_Period Period of the signal average over the line,
   --    1 .. `Max_Period`.
   --  @exception Invalid_Parameter A period is outside 1 .. `Max_Period`,
   --    or Fast_Period is not less than Slow_Period; Self is unchanged.
   procedure Initialize
     (Self : in out State; Fast_Period, Slow_Period, Signal_Period : Integer);
   --  Adds the close of Item to both close averages. Once the slow average
   --  is ready, computes the line and adds it to the signal average; once
   --  that is ready, also computes the signal and histogram. The result is
   --  replaced at every update. If an exception is raised, Self is
   --  unchanged.
   --  @param Self Initialized state.
   --  @param Item Next completed bar of the series; only its close is used.
   --  @exception Not_Initialized Self was never initialized.
   --  @exception Invalid_Stream Item belongs to another series or is not
   --    later than the previous accepted bar.
   procedure Update (Self : in out State; Item : Bars.Bar);
   --  Latest line, signal and histogram.
   --  @param Self State to read; any state, including a default one.
   --  @return The three samples after the latest accepted bar, each ready
   --    or not as described for `Reading`.
   function Current (Self : State) return Reading;
   --  Reports whether the line is ready. The signal and histogram may still
   --  be warming up; `Signal_Ready` reports on them.
   --  @param Self State to read; any state.
   --  @return True once `Slow_Period` bars have been accepted since the
   --    last `Initialize` or `Reset`.
   function Is_Ready (Self : State) return Boolean;
   --  Reports whether the signal and histogram are ready. When it returns
   --  True, `Is_Ready` does too.
   --  @param Self State to read; any state.
   --  @return True once `Slow_Period + Signal_Period - 1` bars have been
   --    accepted since the last `Initialize` or `Reset`.
   function Signal_Ready (Self : State) return Boolean;
   --  Clears the averages, first close, result and series binding but keeps
   --  the periods, so the next bar may start another series. Afterwards
   --  Self behaves as after `Initialize` with the same periods.
   --  @param Self State to clear.
   --  @exception Not_Initialized Self was never initialized; it is
   --    unchanged.
   procedure Reset (Self : in out State);
private
   --  `Update` evaluates everything that can fail before it assigns a field,
   --  so a failed update leaves the state unchanged.
   --  @field Stream Series binding and last accepted timestamp.
   --  @field Fast_N Fast period.
   --  @field Slow_N Slow period.
   --  @field Signal_N Signal period.
   --  @field Fast_Weight `2 / (Fast_N + 1)`.
   --  @field Slow_Weight `2 / (Slow_N + 1)`.
   --  @field Signal_Weight `2 / (Signal_N + 1)`.
   --  @field Origin First close of the series, subtracted from every close;
   --    0.0 before the first bar.
   --  @field Fast Fast average of the offset closes.
   --  @field Slow Slow average of the offset closes.
   --  @field Signal Average of the line values.
   --  @field Result Latest line, signal and histogram.
   type State is limited record
      Stream : Stream_State;
      Fast_N, Slow_N, Signal_N : Period_Type := 1;
      Fast_Weight, Slow_Weight, Signal_Weight : Value := 1.0;
      Origin : Bars.Price := 0.0;
      Fast, Slow, Signal : Smoothing.Mean_State;
      Result : Reading;
   end record;
end Market.Indicators.MACD;
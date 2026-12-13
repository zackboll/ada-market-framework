--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;

package Market.Indicators is
   --  Streaming technical indicators over validated daily or intraday bars,
   --  with no provider, storage or network dependency. This package declares
   --  the shared value, sample and exception types; each child computes one
   --  indicator: `SMA`, `EMA`, `RSI`, `MACD`, `Bollinger` and `ATR`.
   --
   --  Every child declares a limited private `State` that the caller
   --  declares and owns; it cannot be copied. Its life cycle is the same in
   --  every child:
   --
   --  1. `Initialize` sets the parameters and clears any history. It may be
   --     called again at any time to reconfigure a state.
   --  2. `Update` adds one bar. The first bar after `Initialize` or `Reset`
   --     binds the series: its symbol, source, feed and adjustment. Later
   --     bars must have the same four values and a strictly later timestamp,
   --     or `Invalid_Stream` is raised.
   --  3. `Current` returns the latest result, which is ready once the
   --     warm-up of the indicator is complete; `Is_Ready` tells whether it is.
   --  4. `Reset` clears the history and the series binding but keeps the
   --     parameters.
   --
   --  A rejected `Initialize` or `Update` leaves the state as it was: no
   --  result is published and the series does not advance. `Update` and
   --  `Reset` on a state that was never initialized raise `Not_Initialized`;
   --  `Current` and `Is_Ready` on such a state report "not ready".
   --
   --  Periods count accepted bars, not calendar intervals: gaps in time are
   --  not filled and do not reset anything. The caller decides which bars
   --  form one series (one timeframe and currency, which `Market.Bars.Bar`
   --  does not record) and when a bar is complete. Updates use only the bar
   --  given and earlier bars, never later ones.
   --
   --  Separate states share no mutable data and may be used by different
   --  tasks. Serialize all calls on one state, including `Current` and
   --  `Is_Ready`. Formulas, warm-up rules and measured accuracy are in
   --  `docs/indicators.md` and `docs/tasks/INDICATOR-001.md`.

   --  Approximate indicator result, such as an average price, a band or an
   --  RSI in points. It is a binary floating-point type derived from
   --  `Long_Long_Float`; compilation fails unless it is binary with at least
   --  a 53-bit significand. The qualified GNAT x86-64 toolchains provide a
   --  64-bit significand (80-bit extended precision).
   --
   --  Values are not exact: they carry rounding error, unlike the decimal
   --  `Market.Bars.Price` they are computed from. Do not store or exchange
   --  them as exact prices or quantities. Results are always finite; a
   --  calculation that would not be raises `Numerical_Error`.
   type Value is new Long_Long_Float;
   pragma Compile_Time_Error
     (Value'Machine_Radix /= 2 or else Value'Machine_Mantissa < 53,
      "market indicators require at least binary64 precision");

   --  Largest period accepted by any indicator: 4096 bars. It bounds the
   --  memory of the windowed indicators (`SMA`, `Bollinger`) and the warm-up
   --  of every indicator.
   Max_Period : constant := 4_096;
   --  Number of bars in an indicator period, 1 to `Max_Period`. `Initialize`
   --  takes `Integer` periods and raises `Invalid_Parameter` for values
   --  outside this range instead of failing a range check.
   subtype Period_Type is Positive range 1 .. Max_Period;
   --  UTC timestamp of a bar in the form `YYYY-MM-DDTHH:MM:SSZ`, indexed
   --  1 .. 20, as returned by `Market.Bars.Timestamp`.
   subtype Timestamp is String (1 .. 20);

   --  Result of a single-valued indicator after the latest update: either
   --  not ready, or a value labeled with the bar that produced it. A sample
   --  is an ordinary value; copying it does not refer back to the state.
   --  The default value is not ready.
   --  @field Ready True once the indicator has completed its warm-up.
   --    `At_Time` and `Amount` exist only then; reading them from a sample
   --    that is not ready raises `Constraint_Error` (a discriminant check).
   type Sample (Ready : Boolean := False) is record
      case Ready is
         when True =>
            --  Timestamp of the bar whose `Update` produced `Amount`, as
            --  given by `Market.Bars.Timestamp`. It labels that bar's
            --  interval, not the time the value was computed or became
            --  available.
            At_Time : Timestamp;
            --  Indicator value in the indicator's own unit: a price for
            --  `SMA`, `EMA` and `ATR`, a price difference for the `MACD`
            --  samples, and points from 0 to 100 for `RSI`. Zero is a valid
            --  value.
            Amount  : Value;
         when False => null;
      end case;
   end record;

   --  Raised by `Initialize` for an invalid parameter: a period outside
   --  1 .. `Max_Period`, a MACD fast period not below the slow period, or a
   --  Bollinger multiplier that is not positive and finite. The state keeps
   --  its previous configuration, history and result.
   Invalid_Parameter : exception;
   --  Raised by `Update` and `Reset` on a state that `Initialize` has never
   --  configured. The state is unchanged.
   Not_Initialized   : exception;
   --  Raised by `Update` for a bar of another series (a different symbol,
   --  source, feed or adjustment than the first bar after `Initialize` or
   --  `Reset`) or with a timestamp that is not later than the previous
   --  accepted bar. Duplicates and late corrections are therefore rejected.
   --  The bar is not used and the state is unchanged.
   Invalid_Stream    : exception;
   --  Raised by `Update` when a result would not be finite or, for RSI,
   --  would fall outside 0 .. 100. Bollinger raises it when a very large
   --  multiplier makes a band exceed the range of `Value`; the RSI check is
   --  a safeguard against rounding error. The other indicators average or
   --  subtract valid prices, so their values stay far inside that range.
   --  The bar is not used and the state is unchanged.
   Numerical_Error   : exception;

private
   --  Identity and ordering of the bars an indicator has accepted. Every
   --  indicator validates a bar with `Next_Stream` before changing anything
   --  and stores the result only after its own update succeeded.
   --  @field Configured Set by `Initialize`; False in a default object, so
   --    operations can raise `Not_Initialized`.
   --  @field Name_Length Length of the symbol; 0 until the first bar.
   --  @field Name Symbol of the first bar (Market.Bars allows 1 to 32
   --    characters).
   --  @field Source Data source of the first bar.
   --  @field Feed Feed of the first bar.
   --  @field Adjustment Price adjustment of the first bar.
   --  @field Last_Time Timestamp of the last accepted bar; blank before the
   --    first, which sorts before every valid timestamp.
   type Stream_State is record
      Configured  : Boolean := False;
      Name_Length : Natural range 0 .. 32 := 0;
      Name        : String (1 .. 32) := (others => ' ');
      Source      : Bars.Data_Source := Bars.Synthetic;
      Feed        : Bars.Data_Feed := Bars.Synthetic_Feed;
      Adjustment  : Bars.Price_Adjustment := Bars.Raw;
      Last_Time   : Timestamp := (others => ' ');
   end record;

   --  Starts a stream; `Initialize` and `Reset` use it.
   --  @return A configured stream that has accepted no bar.
   function Empty_Stream return Stream_State is
     ((Configured => True, others => <>));

   --  Rejects a default, unconfigured stream.
   --  @param Stream Stream to check.
   --  @exception Not_Initialized Stream was never configured.
   procedure Require_Initialized (Stream : Stream_State);

   --  Validates Item against the stream without changing it. The first bar
   --  fixes the identity; later bars must match it and have a strictly
   --  later timestamp. Timestamps compare as text, which orders the
   --  fixed-width UTC format of `Market.Bars` chronologically.
   --  @param Stream Current stream.
   --  @param Item Next bar.
   --  @return The stream after accepting Item.
   --  @exception Not_Initialized Stream was never configured.
   --  @exception Invalid_Stream The symbol, source, feed or adjustment
   --    differs from the first bar, or the timestamp does not increase.
   function Next_Stream
     (Stream : Stream_State; Item : Bars.Bar) return Stream_State;

   --  Validates a period passed to `Initialize`.
   --  @param Period Requested period.
   --  @return Period as a `Period_Type`.
   --  @exception Invalid_Parameter Period is outside 1 to `Max_Period`.
   function Checked_Period (Period : Integer) return Period_Type;

   --  `Value` is unconstrained, and GNAT does not check floating-point
   --  overflow by default, so arithmetic can yield infinities or NaN
   --  instead of raising; these functions detect them (a NaN fails both
   --  comparisons).
   --  @param X Value to check.
   --  @return True if X is neither infinite nor NaN.
   function Is_Finite (X : Value) return Boolean;

   --  Passes a finite result through.
   --  @param X Value to check.
   --  @return X.
   --  @exception Numerical_Error X is infinite or NaN.
   function Finite (X : Value) return Value;

   --  All valid bars have positive prices, so differences fit the same
   --  signed decimal range. Transfer the exact coefficient before converting.
   --  A price as an integer count of 1e-8 units, for exact sums.
   type Price_Units is range -(10 ** 18 - 1) .. 10 ** 18 - 1;

   --  Price units per currency unit; the compile-time check below fails if
   --  the `Market.Bars.Price` grid changes.
   Units_Per_Price : constant := 100_000_000.0;
   pragma Compile_Time_Error
     (Bars.Price'Small /= 1.0 / Units_Per_Price, "price grid changed");

   --  Converts a price to price units exactly.
   --  @param X Price.
   --  @return Its exact coefficient on the 1e-8 grid.
   function Units (X : Bars.Price) return Price_Units is
     (Price_Units'Integer_Value (X));

   --  Converts through the exact integer coefficient instead of converting
   --  the fixed-point value directly.
   --  @param X Price or price difference.
   --  @return X as a `Value`.
   function To_Value (X : Bars.Price) return Value is
     (Value (Units (X)) / Units_Per_Price);
end Market.Indicators;
--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Vectors;
with Market.Fixtures;
with Market.Indicators;
with Market.Storage;

package Market.Analysis is
   --  Bounded daily indicator analysis for the history server: reads one
   --  stored `1Day` series through a `Market.Storage.Bounded_Reader`, replays
   --  every bar from the calculation start through the configured
   --  `Market.Indicators` states, and keeps the samples of the display range.
   --  Bars before the display start only warm up the states.
   --
   --  Internal to the history and collection terminal compositions (served as
   --  `/api/v1/history/analysis`, see `docs/historical-api.md`); not a
   --  supported library interface. Each call is independent and keeps no
   --  state between calls.

   --  Most bars read in one evaluation, warm-up and display together.
   Max_History : constant := 16_384;

   --  Most bars in the display range.
   Max_Display : constant := 1_000;

   --  Most indicator configurations in one evaluation.
   Max_Instances : constant := 8;

   --  `History_Limit`: more than `Max_History` bars lie between the
   --  calculation start and the display end. `Display_Limit`: more than
   --  `Max_Display` bars lie in the display range. When both apply,
   --  `History_Limit` is raised.
   History_Limit, Display_Limit : exception;

   --  Indicator kinds, each computed by the `Market.Indicators` child of
   --  the same name.
   --  @enum SMA Simple moving average of closes (one column).
   --  @enum EMA Exponential moving average of closes (one column).
   --  @enum Bollinger Bollinger bands (four columns).
   --  @enum RSI Relative strength index (one column).
   --  @enum MACD Moving average convergence/divergence (three columns).
   --  @enum ATR Average true range (one column).
   type Kind is (SMA, EMA, Bollinger, RSI, MACD, ATR);

   --  One indicator and its parameters. Periods are checked again by the
   --  indicator's `Initialize` during `Evaluate`.
   --  @field Method The indicator.
   --  @field Fast MACD fast period; must be below Slow.
   --  @field Slow MACD slow period.
   --  @field Signal MACD signal period.
   --  @field Period Period of every other kind.
   --  @field Multiplier Bollinger band width in standard deviations.
   type Configuration (Method : Kind := SMA) is record
      case Method is
         when MACD => Fast, Slow, Signal : Indicators.Period_Type;
         when others =>
            Period : Indicators.Period_Type;
            case Method is
               when Bollinger => Multiplier : Indicators.Value;
               when others => null;
            end case;
      end case;
   end record;

   --  The indicators of one evaluation, in output column order.
   type Settings is array (Positive range <>) of Configuration;

   --  Checks a combination of indicators: 1 to `Max_Instances` of them; at
   --  most four moving averages (SMA and EMA together), no two with the
   --  same method and period; at most one each of Bollinger, RSI, MACD and
   --  ATR; and a MACD fast period below its slow period.
   --  @param Options Indicators to check.
   --  @exception Invalid_Parameter (`Market.Indicators.Invalid_Parameter`)
   --    A rule is broken.
   procedure Validate (Options : Settings);

   --  Columns follow configuration order. Bollinger uses middle, upper,
   --  lower, standard deviation; MACD uses line, signal, histogram.
   --  Thirteen columns fit the largest valid combination; unused columns,
   --  and the four Bollinger columns before its first reading, are left
   --  not ready.
   type Samples is array (1 .. 13) of Indicators.Sample;

   --  Rows of samples, one per displayed bar.
   package Sample_Rows is new Ada.Containers.Vectors (Positive, Samples);

   --  Result of one evaluation.
   --  @field First_Timestamp Timestamp of the first bar read, warm-up
   --    included; empty when no bar was read.
   --  @field Preceding Number of bars read before the display start.
   --  @field Full_Stored_Prefix True when the calculation started at the
   --    first stored bar (no Calculate_From was given).
   --  @field Display The bars of the display range, in timestamp order.
   --  @field Rows The samples after each displayed bar, parallel to
   --    Display.
   type Snapshot is record
      First_Timestamp : Storage.Text;
      Preceding : Natural := 0;
      Full_Stored_Prefix : Boolean := True;
      Display : Fixtures.Bar_Vectors.Vector;
      Rows : Sample_Rows.Vector;
   end record;

   --  Evaluates the indicators over one daily series. The bars from the
   --  calculation start through End_At are read in a single bounded query,
   --  held in memory, and then replayed in timestamp order through fresh
   --  indicator states; only bars from Start_At on are displayed. The read,
   --  and with it the reader's snapshot, ends before the replay starts.
   --  @param Reader Read interface of the store.
   --  @param Key Series to read; its timeframe must be `1Day`.
   --  @param Start_At First displayed timestamp, inclusive.
   --  @param End_At Last displayed timestamp, inclusive.
   --  @param Options Indicators to compute (see `Validate`).
   --  @param Calculate_From First timestamp read for warm-up, inclusive;
   --    empty to start at the first stored bar.
   --  @return The displayed bars, their samples and the warm-up counts.
   --  @exception Invalid_Parameter (`Market.Indicators.Invalid_Parameter`)
   --    Options are invalid.
   --  @exception Invalid_Input (`Market.Storage.Invalid_Input`) Key or a
   --    range is invalid, Calculate_From is later than Start_At, or the
   --    timeframe is not `1Day`.
   --  @exception History_Limit Too many bars to read.
   --  @exception Display_Limit Too many bars to display.
   function Evaluate
     (Reader : Storage.Bounded_Reader'Class; Key : Storage.Series;
      Start_At, End_At : String; Options : Settings; Calculate_From : String := "") return Snapshot;
end Market.Analysis;
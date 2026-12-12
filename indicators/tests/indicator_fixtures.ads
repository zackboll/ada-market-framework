--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;
with Market.Indicators;
with Market.Indicators.ATR;
with Market.Indicators.Bollinger;
with Market.Indicators.EMA;
with Market.Indicators.MACD;
with Market.Indicators.RSI;
with Market.Indicators.SMA;

package Indicator_Fixtures is
   package B renames Market.Bars;
   package I renames Market.Indicators;
   package SMA renames I.SMA;
   package EMA renames I.EMA;
   package RSI renames I.RSI;
   package MACD renames I.MACD;
   package Bands renames I.Bollinger;
   package ATR renames I.ATR;

   type Configuration is record
      SMA_N, EMA_N, RSI_N, Fast_N, Slow_N, Signal_N, Bands_N, ATR_N : I.Period_Type;
   end record;
   Representative : constant Configuration := (20, 20, 14, 12, 26, 9, 20, 14);
   Maximum : constant Configuration := (4_096, 4_096, 4_096, 4_095, 4_096, 4_096, 4_096, 4_096);

   type Suite is limited record
      S : SMA.State;
      E : EMA.State;
      R : RSI.State;
      M : MACD.State;
      W : Bands.State;
      A : ATR.State;
   end record;

   type Snapshot is record
      S, E, R, A : I.Sample;
      M : MACD.Reading;
      W : Bands.Reading;
   end record;

   procedure Initialize (Self : in out Suite; Config : Configuration; K : I.Value := 2.0);
   procedure Update (Self : in out Suite; Item : B.Bar);
   procedure Reset (Self : in out Suite);
   function Current (Self : Suite) return Snapshot;

   function Observation
     (Second : Natural; Close : B.Price; Symbol : String := "INVENTED";
      Source : B.Data_Source := B.Synthetic; Feed : B.Data_Feed := B.Synthetic_Feed;
      Adjustment : B.Price_Adjustment := B.Raw; Spread : B.Price := 0.0) return B.Bar;
end Indicator_Fixtures;
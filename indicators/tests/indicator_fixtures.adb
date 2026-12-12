--  SPDX-License-Identifier: Apache-2.0

package body Indicator_Fixtures is
   use type B.Price;

   procedure Initialize (Self : in out Suite; Config : Configuration; K : I.Value := 2.0) is
   begin
      SMA.Initialize (Self.S, Config.SMA_N);
      EMA.Initialize (Self.E, Config.EMA_N);
      RSI.Initialize (Self.R, Config.RSI_N);
      MACD.Initialize (Self.M, Config.Fast_N, Config.Slow_N, Config.Signal_N);
      Bands.Initialize (Self.W, Config.Bands_N, K);
      ATR.Initialize (Self.A, Config.ATR_N);
   end Initialize;

   procedure Update (Self : in out Suite; Item : B.Bar) is
   begin
      SMA.Update (Self.S, Item);
      EMA.Update (Self.E, Item);
      RSI.Update (Self.R, Item);
      MACD.Update (Self.M, Item);
      Bands.Update (Self.W, Item);
      ATR.Update (Self.A, Item);
   end Update;

   procedure Reset (Self : in out Suite) is
   begin
      SMA.Reset (Self.S);
      EMA.Reset (Self.E);
      RSI.Reset (Self.R);
      MACD.Reset (Self.M);
      Bands.Reset (Self.W);
      ATR.Reset (Self.A);
   end Reset;

   function Current (Self : Suite) return Snapshot is
     (SMA.Current (Self.S), EMA.Current (Self.E), RSI.Current (Self.R),
      ATR.Current (Self.A), MACD.Current (Self.M), Bands.Current (Self.W));

   function Two (N : Natural) return String is
     (Character'Val (Character'Pos ('0') + N / 10) &
      Character'Val (Character'Pos ('0') + N mod 10));

   function Observation
     (Second : Natural; Close : B.Price; Symbol : String := "INVENTED";
      Source : B.Data_Source := B.Synthetic; Feed : B.Data_Feed := B.Synthetic_Feed;
      Adjustment : B.Price_Adjustment := B.Raw; Spread : B.Price := 0.0) return B.Bar
   is
      Time : constant String := "2000-01-" & Two (1 + Second / 86_400) & "T"
        & Two ((Second / 3_600) mod 24) & ":" & Two ((Second / 60) mod 60)
        & ":" & Two (Second mod 60) & "Z";
   begin
      return B.Create (Symbol, Time, Close, Close + Spread, Close - Spread, Close,
                       0.0, Source, Feed, Adjustment);
   end Observation;
end Indicator_Fixtures;
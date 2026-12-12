--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.MACD is
   use type Bars.Price;

   procedure Initialize
     (Self : in out State; Fast_Period, Slow_Period, Signal_Period : Integer)
   is
      F : constant Period_Type := Checked_Period (Fast_Period);
      S : constant Period_Type := Checked_Period (Slow_Period);
      G : constant Period_Type := Checked_Period (Signal_Period);
   begin
      if F >= S then
         raise Invalid_Parameter with "MACD fast period must be smaller than slow";
      end if;
      Self.Fast_N := F;
      Self.Slow_N := S;
      Self.Signal_N := G;
      Self.Fast_Weight := Smoothing.EMA_Weight (F);
      Self.Slow_Weight := Smoothing.EMA_Weight (S);
      Self.Signal_Weight := Smoothing.EMA_Weight (G);
      Self.Stream := Empty_Stream;
      Reset (Self);
   end Initialize;

   procedure Update (Self : in out State; Item : Bars.Bar) is
      Stream : constant Stream_State := Next_Stream (Self.Stream, Item);
      Close : constant Bars.Price := Bars.Close_Price (Item);
      Origin : constant Bars.Price :=
        (if Self.Stream.Name_Length = 0 then Close else Self.Origin);
      --  Both close EMAs are translation invariant up to the same offset,
      --  which cancels from the line. Center before converting to avoid loss
      --  of small differences on nearly constant, high-price streams.
      X : constant Value := To_Value (Close - Origin);
      Fast : Smoothing.Mean_State := Self.Fast;
      Slow : Smoothing.Mean_State := Self.Slow;
      Signal : Smoothing.Mean_State := Self.Signal;
      Result : Reading := (others => <>);
   begin
      Smoothing.Push (Fast, Self.Fast_N, Self.Fast_Weight, X);
      Smoothing.Push (Slow, Self.Slow_N, Self.Slow_Weight, X);
      if Slow.Count = Self.Slow_N then
         declare
            Line : constant Value := Finite (Fast.Sum.Total - Slow.Sum.Total);
         begin
            Result.Line := (True, Stream.Last_Time, Line);
            Smoothing.Push (Signal, Self.Signal_N, Self.Signal_Weight, Line);
            if Signal.Count = Self.Signal_N then
               Result.Signal := (True, Stream.Last_Time, Signal.Sum.Total);
               Result.Histogram :=
                 (True, Stream.Last_Time, Finite (Line - Signal.Sum.Total));
            end if;
         end;
      end if;
      Self.Fast := Fast;
      Self.Slow := Slow;
      Self.Signal := Signal;
      Self.Result := Result;
      Self.Origin := Origin;
      Self.Stream := Stream;
   end Update;

   function Current (Self : State) return Reading is (Self.Result);
   function Is_Ready (Self : State) return Boolean is (Self.Result.Line.Ready);
   function Signal_Ready (Self : State) return Boolean is (Self.Result.Signal.Ready);

   procedure Reset (Self : in out State) is
   begin
      Require_Initialized (Self.Stream);
      Self.Stream := Empty_Stream;
      Self.Origin := 0.0;
      Self.Fast := (others => <>);
      Self.Slow := (others => <>);
      Self.Signal := (others => <>);
      Self.Result := (others => <>);
   end Reset;
end Market.Indicators.MACD;
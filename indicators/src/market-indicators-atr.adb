--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.ATR is
   use type Bars.Price;

   procedure Initialize (Self : in out State; Period : Integer) is
      N : constant Period_Type := Checked_Period (Period);
   begin
      Self.Period := N;
      Self.Weight := Smoothing.Wilder_Weight (N);
      Self.Stream := Empty_Stream;
      Reset (Self);
   end Initialize;

   procedure Update (Self : in out State; Item : Bars.Bar) is
      Stream : constant Stream_State := Next_Stream (Self.Stream, Item);
      H : constant Bars.Price := Bars.High_Price (Item);
      L : constant Bars.Price := Bars.Low_Price (Item);
      R : Bars.Price := H - L;
      Mean : Smoothing.Mean_State := Self.Mean;
   begin
      if Self.Stream.Name_Length /= 0 then
         R := Bars.Price'Max (R, abs (H - Self.Previous_Close));
         R := Bars.Price'Max (R, abs (L - Self.Previous_Close));
      end if;
      Smoothing.Push (Mean, Self.Period, Self.Weight, To_Value (R));
      Self.Mean := Mean;
      Self.Previous_Close := Bars.Close_Price (Item);
      Self.Stream := Stream;
   end Update;

   function Is_Ready (Self : State) return Boolean is (Self.Mean.Count = Self.Period);
   function Current (Self : State) return Sample is
     (if Is_Ready (Self) then (True, Self.Stream.Last_Time, Self.Mean.Sum.Total)
      else (Ready => False));

   procedure Reset (Self : in out State) is
   begin
      Require_Initialized (Self.Stream);
      Self.Mean := (others => <>);
      Self.Previous_Close := 0.0;
      Self.Stream := Empty_Stream;
   end Reset;
end Market.Indicators.ATR;
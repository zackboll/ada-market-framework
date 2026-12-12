--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.EMA is
   procedure Initialize (Self : in out State; Period : Integer) is
      N : constant Period_Type := Checked_Period (Period);
   begin
      Self.Period := N;
      Self.Weight := Smoothing.EMA_Weight (N);
      Self.Stream := Empty_Stream;
      Reset (Self);
   end Initialize;

   procedure Update (Self : in out State; Item : Bars.Bar) is
      Stream : constant Stream_State := Next_Stream (Self.Stream, Item);
      Mean : Smoothing.Mean_State := Self.Mean;
   begin
      Smoothing.Push (Mean, Self.Period, Self.Weight, To_Value (Bars.Close_Price (Item)));
      Self.Mean := Mean;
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
      Self.Stream := Empty_Stream;
   end Reset;
end Market.Indicators.EMA;
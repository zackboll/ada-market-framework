--  SPDX-License-Identifier: Apache-2.0

package body Market.Indicators.RSI is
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
      Close : constant Bars.Price := Bars.Close_Price (Item);
      Flat : constant Boolean := Close = Self.Previous_Close;
      Gain : Smoothing.Mean_State := Self.Gain;
      Loss : Smoothing.Mean_State := Self.Loss;
   begin
      if Self.Stream.Name_Length /= 0 then
         declare
            Change : constant Value := To_Value (Close - Self.Previous_Close);
         begin
            Smoothing.Push (Gain, Self.Period, Self.Weight, Value'Max (Change, 0.0));
            Smoothing.Push (Loss, Self.Period, Self.Weight, Value'Max (-Change, 0.0));
         end;
         if Gain.Count = Self.Period then
            declare
               G : constant Value := Gain.Sum.Total;
               L : constant Value := Loss.Sum.Total;
               --  After seeding, a zero change scales both means equally for
               --  N > 1. Preserve the ratio across even a very long flat tail
               --  while still decaying the means for the next nonzero change.
               R : constant Value := Finite
                 (if Flat and then Self.Period > 1 and then Self.Result.Ready
                  then Self.Result.Amount
                  elsif G = 0.0 and L = 0.0 then 50.0 else (G / (G + L)) * 100.0);
            begin
               if R not in 0.0 .. 100.0 then
                  raise Numerical_Error with "RSI outside mathematical range";
               end if;
               Self.Result := (True, Stream.Last_Time, R);
            end;
         end if;
      end if;
      Self.Gain := Gain;
      Self.Loss := Loss;
      Self.Previous_Close := Close;
      Self.Stream := Stream;
   end Update;

   function Current (Self : State) return Sample is (Self.Result);
   function Is_Ready (Self : State) return Boolean is (Self.Result.Ready);

   procedure Reset (Self : in out State) is
   begin
      Require_Initialized (Self.Stream);
      Self.Stream := Empty_Stream;
      Self.Previous_Close := 0.0;
      Self.Gain := (others => <>);
      Self.Loss := (others => <>);
      Self.Result := (Ready => False);
   end Reset;
end Market.Indicators.RSI;
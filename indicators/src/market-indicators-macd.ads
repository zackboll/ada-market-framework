--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.MACD is
   type State is limited private;
   type Reading is record
      Line, Signal, Histogram : Sample;
   end record;

   procedure Initialize
     (Self : in out State; Fast_Period, Slow_Period, Signal_Period : Integer);
   procedure Update (Self : in out State; Item : Bars.Bar);
   function Current (Self : State) return Reading;
   --  Is_Ready means the line is ready; Signal_Ready covers signal/histogram.
   function Is_Ready (Self : State) return Boolean;
   function Signal_Ready (Self : State) return Boolean;
   procedure Reset (Self : in out State);
private
   type State is limited record
      Stream : Stream_State;
      Fast_N, Slow_N, Signal_N : Period_Type := 1;
      Fast_Weight, Slow_Weight, Signal_Weight : Value := 1.0;
      Origin : Bars.Price := 0.0;
      Fast, Slow, Signal : Smoothing.Mean_State;
      Result : Reading;
   end record;
end Market.Indicators.MACD;
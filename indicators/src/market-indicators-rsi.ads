--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Smoothing;

package Market.Indicators.RSI is
   type State is limited private;
   procedure Initialize (Self : in out State; Period : Integer);
   procedure Update (Self : in out State; Item : Bars.Bar);
   function Current (Self : State) return Sample;
   function Is_Ready (Self : State) return Boolean;
   procedure Reset (Self : in out State);
private
   type State is limited record
      Stream : Stream_State;
      Period : Period_Type := 1;
      Weight : Value := 1.0;
      Previous_Close : Bars.Price := 0.0;
      Gain, Loss : Smoothing.Mean_State;
      Result : Sample;
   end record;
end Market.Indicators.RSI;
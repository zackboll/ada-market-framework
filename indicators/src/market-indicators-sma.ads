--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Rolling;

package Market.Indicators.SMA is
   type State is limited private;
   procedure Initialize (Self : in out State; Period : Integer);
   procedure Update (Self : in out State; Item : Bars.Bar);
   function Current (Self : State) return Sample;
   function Is_Ready (Self : State) return Boolean;
   procedure Reset (Self : in out State);
private
   type State is limited record
      Stream : Stream_State;
      Closes : Rolling.Window;
      Result : Sample;
   end record;
end Market.Indicators.SMA;
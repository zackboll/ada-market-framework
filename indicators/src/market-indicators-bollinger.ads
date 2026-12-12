--  SPDX-License-Identifier: Apache-2.0

private with Market.Indicators.Rolling;

package Market.Indicators.Bollinger is
   type State is limited private;
   type Reading (Ready : Boolean := False) is record
      case Ready is
         when True =>
            At_Time : Timestamp;
            Middle, Upper, Lower, Standard_Deviation : Value;
         when False => null;
      end case;
   end record;

   procedure Initialize (Self : in out State; Period : Integer; Multiplier : Value);
   procedure Update (Self : in out State; Item : Bars.Bar);
   function Current (Self : State) return Reading;
   function Is_Ready (Self : State) return Boolean;
   procedure Reset (Self : in out State);
private
   type State is limited record
      Stream : Stream_State;
      Closes : Rolling.Window;
      K      : Value := 1.0;
      Result : Reading;
   end record;
end Market.Indicators.Bollinger;
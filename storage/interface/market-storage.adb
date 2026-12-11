--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Market.Storage is
   use type Bars.Data_Source, Bars.Data_Feed;

   procedure Validate (Key : Series) is
      Frame : constant String := To_String (Key.Timeframe);
      Currency : constant String := To_String (Key.Currency);
      Asof : constant String := To_String (Key.Asof);
   begin
      Bars.Validate_Symbol (To_String (Key.Symbol));
      if Frame'Length not in 1 .. 16 or else
        (for some Ch of Frame => Ch not in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9') or else
        Currency'Length /= 3 or else (for some Ch of Currency => Ch not in 'A' .. 'Z') or else
        Asof'Length /= 10 or else
        not ((Key.Provider = Bars.Alpaca and then Key.Feed in Bars.SIP | Bars.IEX) or else
             (Key.Provider = Bars.Synthetic and then Key.Feed = Bars.Synthetic_Feed))
      then
         raise Invalid_Input with "invalid_series";
      end if;
      Bars.Validate_Timestamp (Asof & "T00:00:00Z");
   exception
      when Bars.Invalid_Bar => raise Invalid_Input with "invalid_series";
   end Validate;

   procedure Validate_Range (Start_At, End_At : String) is
   begin
      Bars.Validate_Timestamp (Start_At);
      Bars.Validate_Timestamp (End_At);
      if Start_At > End_At then
         raise Invalid_Input with "invalid_timestamp_range";
      end if;
   exception
      when Bars.Invalid_Bar => raise Invalid_Input with "invalid_timestamp_range";
   end Validate_Range;
end Market.Storage;
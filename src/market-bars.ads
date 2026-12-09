--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Strings.Unbounded;

package Market.Bars is
   --  Eight decimal places preserve fractional prices and share volumes.
   --  Parsing rejects additional fractional places rather than rounding them.
   type Price is delta 0.00000001 digits 18
     range -9_999_999_999.99999999 .. 9_999_999_999.99999999;
   type Volume is delta 0.00000001 digits 18
     range -9_999_999_999.99999999 .. 9_999_999_999.99999999;

   type Data_Source is (Synthetic, Alpaca);
   type Data_Feed is (Synthetic_Feed, IEX, SIP);
   type Price_Adjustment is (Raw, Split, Dividend, All_Adjustments);

   Invalid_Bar : exception;

   CSV_Header : constant String :=
     "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment";

   --  Clients must initialize a bar with Create or Parse_CSV_Row. Unknown
   --  discriminants prevent a default-initialized, unvalidated value.
   type Bar (<>) is private;

   --  Timestamp is exactly YYYY-MM-DDTHH:MM:SSZ, in UTC, with a valid
   --  Gregorian date and no fractional seconds or leap-second notation.
   --  Symbols start with A-Z and contain at most 32 A-Z, 0-9, '.', '-'.
   --  Prices must be positive. Volume must be nonnegative. The high/low
   --  must contain both the opening and closing prices.
   procedure Validate_Symbol (Text : String);
   procedure Validate_Timestamp (Text : String);

   function Create
     (Symbol        : String;
      Timestamp     : String;
      Opening       : Price;
      High          : Price;
      Low           : Price;
      Closing       : Price;
      Trade_Volume  : Volume;
      Source        : Data_Source;
      Feed          : Data_Feed;
      Adjustment    : Price_Adjustment) return Bar;

   --  This is a small, deliberately unquoted interchange format for the
   --  bootstrap fixtures. It is not a parser for arbitrary provider CSV.
   --  Exactly ten nonempty fields are required. Decimal numbers have at
   --  most eight fractional digits; exponent notation is not accepted.
   function Parse_CSV_Row (Line : String) return Bar;
   function To_CSV (Item : Bar) return String;

   function Symbol (Item : Bar) return String;
   function Timestamp (Item : Bar) return String;
   function Open_Price (Item : Bar) return Price;
   function High_Price (Item : Bar) return Price;
   function Low_Price (Item : Bar) return Price;
   function Close_Price (Item : Bar) return Price;
   function Trade_Volume (Item : Bar) return Volume;
   function Source (Item : Bar) return Data_Source;
   function Feed (Item : Bar) return Data_Feed;
   function Adjustment (Item : Bar) return Price_Adjustment;

   function Image (Item : Data_Source) return String;
   function Image (Item : Data_Feed) return String;
   function Image (Item : Price_Adjustment) return String;
   function Parse_Source (Text : String) return Data_Source;
   function Parse_Feed (Text : String) return Data_Feed;
   function Parse_Adjustment (Text : String) return Price_Adjustment;

private
   type Bar is record
      Stored_Symbol     : Ada.Strings.Unbounded.Unbounded_String;
      Stored_Timestamp  : String (1 .. 20);
      Stored_Open       : Price;
      Stored_High       : Price;
      Stored_Low        : Price;
      Stored_Close      : Price;
      Stored_Volume     : Volume;
      Stored_Source     : Data_Source;
      Stored_Feed       : Data_Feed;
      Stored_Adjustment : Price_Adjustment;
   end record;
end Market.Bars;

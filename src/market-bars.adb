--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Strings.Fixed;
with Ada.Text_IO;

package body Market.Bars is
   use Ada.Strings.Unbounded;

   function Trim (Text : String) return String is
     (Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both));

   procedure Require (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Invalid_Bar with Message;
      end if;
   end Require;

   procedure Validate_Symbol (Text : String) is
   begin
      Require (Text'Length in 1 .. 32, "symbol length must be 1..32");
      Require (Text (Text'First) in 'A' .. 'Z',
               "symbol must start with an uppercase letter");
      for C of Text loop
         Require (C in 'A' .. 'Z' | '0' .. '9' | '.' | '-',
                  "symbol contains an unsupported character");
      end loop;
   end Validate_Symbol;

   procedure Validate_Timestamp (Text : String) is
      T : constant String := Text;
      Days_Per_Month : constant array (1 .. 12) of Positive :=
        (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
      Year, Month, Day, Hour, Minute, Second, Days : Natural;
   begin
      Require (T'Length = 20, "timestamp must be YYYY-MM-DDTHH:MM:SSZ");
      declare
         --  Normalize string bounds before indexing fields.
         S : constant String (1 .. 20) := T;
      begin
         for I in S'Range loop
            case I is
               when 5 | 8 => Require (S (I) = '-', "invalid date separator");
               when 11    => Require (S (I) = 'T', "timestamp needs T separator");
               when 14 | 17 => Require (S (I) = ':', "invalid time separator");
               when 20    => Require (S (I) = 'Z', "timestamp must be UTC (Z)");
               when others =>
                  Require (S (I) in '0' .. '9', "timestamp contains a non-digit");
            end case;
         end loop;
         Year := Natural'Value (S (1 .. 4));
         Month := Natural'Value (S (6 .. 7));
         Day := Natural'Value (S (9 .. 10));
         Hour := Natural'Value (S (12 .. 13));
         Minute := Natural'Value (S (15 .. 16));
         Second := Natural'Value (S (18 .. 19));
      end;
      Require (Year in 1 .. 9999, "year must be 0001..9999");
      Require (Month in 1 .. 12, "invalid month");
      Days := Days_Per_Month (Month);
      if Month = 2 and then
        (Year mod 400 = 0 or else (Year mod 4 = 0 and then Year mod 100 /= 0))
      then
         Days := 29;
      end if;
      Require (Day in 1 .. Days, "invalid day for month");
      Require (Hour <= 23 and then Minute <= 59 and then Second <= 59,
               "invalid time of day");
   end Validate_Timestamp;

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
      Adjustment    : Price_Adjustment) return Bar
   is
   begin
      Validate_Symbol (Symbol);
      Validate_Timestamp (Timestamp);
      Require (Opening > 0.0 and then High > 0.0 and then
                 Low > 0.0 and then Closing > 0.0,
               "OHLC prices must be positive");
      Require (Low <= High and then Opening in Low .. High and then
                 Closing in Low .. High,
               "OHLC prices are outside the low/high range");
      Require (Trade_Volume >= 0.0, "volume must be nonnegative");
      Require ((Source = Synthetic and then Feed = Synthetic_Feed) or else
                 (Source = Alpaca and then Feed in IEX | SIP),
               "source/feed combination is inconsistent");
      return
        (Stored_Symbol     => To_Unbounded_String (Symbol),
         Stored_Timestamp  => Timestamp,
         Stored_Open       => Opening,
         Stored_High       => High,
         Stored_Low        => Low,
         Stored_Close      => Closing,
         Stored_Volume     => Trade_Volume,
         Stored_Source     => Source,
         Stored_Feed       => Feed,
         Stored_Adjustment => Adjustment);
   end Create;

   --  Admit only plain decimals: digits, at most one point and at most eight
   --  fractional digits. 'Value alone would also accept signs, spaces,
   --  underscores, exponents and based literals, and more fractional digits
   --  than the eight-place Price and Volume types hold; with this check an
   --  accepted text converts exactly or raises Constraint_Error.
   procedure Validate_Decimal (Text : String; Name : String) is
      Point_Seen : Boolean := False;
      Fractional_Digits : Natural := 0;
   begin
      Require (Text'Length > 0, Name & " is missing");
      Require (Text (Text'First) in '0' .. '9',
               Name & " must be a nonnegative decimal number");
      for C of Text loop
         if C = '.' then
            Require (not Point_Seen, Name & " has multiple decimal points");
            Point_Seen := True;
         else
            Require (C in '0' .. '9', Name & " contains a non-decimal character");
            if Point_Seen then
               Fractional_Digits := Fractional_Digits + 1;
            end if;
         end if;
      end loop;
      Require (not Point_Seen or else Fractional_Digits > 0,
               Name & " has no digits after the decimal point");
      Require (Fractional_Digits <= 8, Name & " exceeds eight decimal places");
   end Validate_Decimal;

   function Parse_Price (Text : String; Name : String) return Price is
   begin
      Validate_Decimal (Text, Name);
      return Price'Value (Text);
   exception
      when Constraint_Error =>
         raise Invalid_Bar with Name & " exceeds the supported price range";
   end Parse_Price;

   function Parse_Volume (Text : String) return Volume is
   begin
      Validate_Decimal (Text, "volume");
      return Volume'Value (Text);
   exception
      when Constraint_Error =>
         raise Invalid_Bar with "volume exceeds the supported volume range";
   end Parse_Volume;

   function Parse_Source (Text : String) return Data_Source is
   begin
      if Text = "synthetic" then
         return Synthetic;
      elsif Text = "alpaca" then
         return Alpaca;
      end if;
      raise Invalid_Bar with "unsupported source: " & Text;
   end Parse_Source;

   function Parse_Feed (Text : String) return Data_Feed is
   begin
      if Text = "synthetic" then
         return Synthetic_Feed;
      elsif Text = "iex" then
         return IEX;
      elsif Text = "sip" then
         return SIP;
      end if;
      raise Invalid_Bar with "unsupported feed: " & Text;
   end Parse_Feed;

   function Parse_Adjustment (Text : String) return Price_Adjustment is
   begin
      if Text = "raw" then
         return Raw;
      elsif Text = "split" then
         return Split;
      elsif Text = "dividend" then
         return Dividend;
      elsif Text = "all" then
         return All_Adjustments;
      end if;
      raise Invalid_Bar with "unsupported adjustment: " & Text;
   end Parse_Adjustment;

   function Parse_CSV_Row (Line : String) return Bar is
      Fields : array (1 .. 10) of Unbounded_String;
      Field_Number : Positive := 1;
   begin
      for C of Line loop
         if C = ',' then
            Require (Field_Number < Fields'Last, "CSV row has too many fields");
            Field_Number := Field_Number + 1;
         else
            Require (C /= '"' and then C /= ASCII.CR and then C /= ASCII.LF,
                     "quoted or multiline CSV fields are not supported");
            Append (Fields (Field_Number), C);
         end if;
      end loop;
      Require (Field_Number = Fields'Last, "CSV row must have ten fields");
      for F of Fields loop
         F := To_Unbounded_String (Trim (To_String (F)));
         Require (Length (F) > 0, "CSV row has an empty field");
      end loop;
      return Create
        (Symbol       => To_String (Fields (1)),
         Timestamp    => To_String (Fields (2)),
         Opening      => Parse_Price (To_String (Fields (3)), "open"),
         High         => Parse_Price (To_String (Fields (4)), "high"),
         Low          => Parse_Price (To_String (Fields (5)), "low"),
         Closing      => Parse_Price (To_String (Fields (6)), "close"),
         Trade_Volume => Parse_Volume (To_String (Fields (7))),
         Source       => Parse_Source (To_String (Fields (8))),
         Feed         => Parse_Feed (To_String (Fields (9))),
         Adjustment   => Parse_Adjustment (To_String (Fields (10))));
   end Parse_CSV_Row;

   function Decimal_Image (Item : Price) return String is
      package IO is new Ada.Text_IO.Decimal_IO (Price);
      Buffer : String (1 .. 40);
   begin
      IO.Put (To => Buffer, Item => Item, Aft => 8, Exp => 0);
      return Trim (Buffer);
   end Decimal_Image;

   function Decimal_Image (Item : Volume) return String is
      package IO is new Ada.Text_IO.Decimal_IO (Volume);
      Buffer : String (1 .. 40);
   begin
      IO.Put (To => Buffer, Item => Item, Aft => 8, Exp => 0);
      return Trim (Buffer);
   end Decimal_Image;

   function To_CSV (Item : Bar) return String is
     (Symbol (Item) & "," & Timestamp (Item) & "," &
      Decimal_Image (Item.Stored_Open) & "," &
      Decimal_Image (Item.Stored_High) & "," &
      Decimal_Image (Item.Stored_Low) & "," &
      Decimal_Image (Item.Stored_Close) & "," &
      Decimal_Image (Item.Stored_Volume) & "," &
      Image (Item.Stored_Source) & "," & Image (Item.Stored_Feed) & "," &
      Image (Item.Stored_Adjustment));

   function Symbol (Item : Bar) return String is
     (To_String (Item.Stored_Symbol));
   function Timestamp (Item : Bar) return String is (Item.Stored_Timestamp);
   function Open_Price (Item : Bar) return Price is (Item.Stored_Open);
   function High_Price (Item : Bar) return Price is (Item.Stored_High);
   function Low_Price (Item : Bar) return Price is (Item.Stored_Low);
   function Close_Price (Item : Bar) return Price is (Item.Stored_Close);
   function Trade_Volume (Item : Bar) return Volume is (Item.Stored_Volume);
   function Source (Item : Bar) return Data_Source is (Item.Stored_Source);
   function Feed (Item : Bar) return Data_Feed is (Item.Stored_Feed);
   function Adjustment (Item : Bar) return Price_Adjustment is
     (Item.Stored_Adjustment);

   function Image (Item : Data_Source) return String is
     (case Item is when Synthetic => "synthetic", when Alpaca => "alpaca");
   function Image (Item : Data_Feed) return String is
     (case Item is when Synthetic_Feed => "synthetic",
        when IEX => "iex", when SIP => "sip");
   function Image (Item : Price_Adjustment) return String is
     (case Item is when Raw => "raw", when Split => "split",
        when Dividend => "dividend", when All_Adjustments => "all");
end Market.Bars;

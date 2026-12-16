--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Alpaca.JSON;
with Alpaca.Times;
with Market.Bars;

package body Alpaca.Pages is
   use Alpaca.JSON;
   use type J.Kind;
   use type Node;
   use type Market.Bars.Price;

   function Price (Text : String) return Market.Bars.Price is
      --  Sparrow already checked number syntax. Interpret a decimal lexeme
      --  exactly, including exponent notation, before entering fixed point.
      Digits_Only : String (1 .. Text'Length);
      Count, Fraction, Pos : Natural := 0;
      Exponent : Integer := 0;
      Point : Boolean := False;
      Negative_Exponent : Boolean := False;
   begin
      Require (Text (Text'First) /= '-', "price must be positive");
      Pos := Text'First;
      while Pos <= Text'Last and then Text (Pos) not in 'e' | 'E' loop
         if Text (Pos) = '.' then
            Point := True;
         else
            Count := Count + 1;
            Digits_Only (Count) := Text (Pos);
            if Point then
               Fraction := Fraction + 1;
            end if;
         end if;
         Pos := Pos + 1;
      end loop;
      if Pos <= Text'Last then
         Pos := Pos + 1;
         if Text (Pos) in '+' | '-' then
            Negative_Exponent := Text (Pos) = '-';
            Pos := Pos + 1;
         end if;
         for I in Pos .. Text'Last loop
            --  Beyond this, no significand can compensate for the exponent.
            Exponent := Integer'Min (Text'Length + 32,
              10 * Exponent + Character'Pos (Text (I)) - Character'Pos ('0'));
         end loop;
         if Negative_Exponent then
            Exponent := -Exponent;
         end if;
      end if;
      declare
         Left : Positive := 1;
         Right : Natural := Count;
         Scale : Integer := Exponent - Fraction;
         Places : Integer;
      begin
         while Left <= Right and then Digits_Only (Left) = '0' loop
            Left := Left + 1;
         end loop;
         Require (Left <= Right, "price must be positive");
         while Digits_Only (Right) = '0' loop
            Right := Right - 1;
            Scale := Scale + 1;
         end loop;
         Places := Right - Left + 1 + Scale;
         Require (Scale >= -8, "price exceeds eight decimal places");
         Require (Places <= 10, "price exceeds the supported range");
         declare
            --  Ada slices keep their bounds. Rebase after leading zeros:
            --  Places counts digits from the first significant digit, not
            --  from the start of Digits_Only. The checks above bound the
            --  length to ten integer plus eight fractional digits.
            Significant : constant String (1 .. Right - Left + 1) :=
              Digits_Only (Left .. Right);
            use Ada.Strings.Fixed;
         begin
            if Scale >= 0 then
               return Market.Bars.Price'Value (Significant & Scale * '0');
            elsif Places <= 0 then
               return Market.Bars.Price'Value ("0." & (-Places) * '0' & Significant);
            else
               return Market.Bars.Price'Value
                 (Significant (1 .. Places) & '.' & Significant (Places + 1 .. Significant'Last));
            end if;
         end;
      end;
   exception
      when Constraint_Error => raise Error with "price exceeds the supported range";
   end Price;

   procedure Decode
     (Body_Text : String; Config : Requests.Request; Rows : in out Symbol_Bars.Map;
      Total : in out Natural; Next_Token : out Unbounded_String; Has_Currency : out Boolean)
   is
      Caps : constant Requests.Limits := Requests.Bounds (Config);
      function Checked_Length return Positive is
      begin
         Require (Body_Text'Length <= Caps.Response_Bytes, "response byte limit exceeded");
         return Positive'Max (1, Body_Text'Length);
      end Checked_Length;
      --  Allocate the byte-bounded parser workspace on the heap, not the stack.
      type Doc_Access is access Document;
      procedure Free is new Ada.Unchecked_Deallocation (Document, Doc_Access);
      Bytes : constant Positive := Checked_Length;
      Pointer : Doc_Access := null;
   begin
      Pointer := new Document (Nodes_For (Bytes), Bytes);
      Decode_Document : declare
         Doc : Document renames Pointer.all;
         Bars_Node, Token, Currency, Group, Row : Node;
         Page_Count : Natural := 0;
      begin
         JSON.Parse (Doc, Body_Text);
         Require (Kind (Doc, J.Root) = J.Object_Kind, "response must be an object");
         Bars_Node := Field (Doc, J.Root, "bars");
         Token := Field (Doc, J.Root, "next_page_token");
         Currency := Field (Doc, J.Root, "currency");
         Require (Kind (Doc, Bars_Node) = J.Object_Kind, "response bars must be a symbol object");
         Require (Token /= J.No_Node, "response is missing next_page_token");
         Next_Token := Null_Unbounded_String;
         if Kind (Doc, Token) /= J.Null_Kind then
            Next_Token := To_Unbounded_String (Text (Doc, Token));
            Require (Length (Next_Token) > 0, "empty continuation token");
         end if;
         Has_Currency := Currency /= J.No_Node;
         if Has_Currency then
            Require (Text (Doc, Currency) = "USD", "response currency is not USD");
         end if;
         Group := First (Doc, Bars_Node);
         while Group /= J.No_Node loop
            declare
               Symbol : constant String := Name (Doc, Group);
               Position : constant Symbol_Bars.Cursor := Rows.Find (Symbol);
            begin
               Require (Symbol_Bars.Has_Element (Position), "response contains an unrequested symbol");
               Require (Kind (Doc, Group) = J.Array_Kind, "symbol bars must be an array");
               declare
                  Series : Symbol_Bars.Reference_Type := Rows.Reference (Position);
               begin
                  Row := First (Doc, Group);
                  while Row /= J.No_Node loop
                     Require (Kind (Doc, Row) = J.Object_Kind, "bar must be an object");
                     Require (Total < Caps.Bars, "run bar limit exceeded");
                     Require (Page_Count < Requests.Page_Limit (Config), "page bar limit exceeded");
                     declare
                        function Field_Price (Key : String) return Market.Bars.Price is
                          (Price (Number (Doc, Field (Doc, Row, Key))));
                         Stamp : constant Times.Timestamp := Requests.Normalize_Label
                           (Requests.Timeframe (Config), Text (Doc, Field (Doc, Row, "t")));
                        Volume : constant Long_Long_Integer := Integer_64 (Doc, Field (Doc, Row, "v"));
                        Trades : constant Long_Long_Integer := Integer_64 (Doc, Field (Doc, Row, "n"));
                        VWAP : constant Market.Bars.Price := Field_Price ("vw");
                        pragma Unreferenced (VWAP);
                     begin
                        Require (Volume in 0 .. 9_999_999_999, "volume exceeds the supported range");
                        Require (Trades >= 0, "trade count must be nonnegative");
                        Require (Stamp >= Requests.Start_At (Config) and then
                                 Stamp <= Requests.End_At (Config), "bar timestamp outside request window");
                        Require (Series.Is_Empty or else Stamp > Market.Bars.Timestamp (Series.Last_Element),
                                 "duplicate or non-increasing bar timestamp");
                        Series.Append (Market.Bars.Create
                          (Symbol, Stamp, Field_Price ("o"), Field_Price ("h"), Field_Price ("l"),
                           Field_Price ("c"), Market.Bars.Volume (Volume), Market.Bars.Alpaca,
                           Market.Bars.SIP, Market.Bars.Raw));
                     end;
                     Page_Count := Page_Count + 1;
                     Total := Total + 1;
                     Row := Next (Doc, Row);
                  end loop;
               end;
            end;
            Group := Next (Doc, Group);
         end loop;
      end Decode_Document;
      Free (Pointer);
   exception
      when Market.Bars.Invalid_Bar =>
         Free (Pointer);
         raise Error with "bar violates core OHLC or field validation";
      when others =>
         Free (Pointer);
         raise;
   end Decode;
end Alpaca.Pages;
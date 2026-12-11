--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Fixed;
with Sparrow.Encoding;

package body Market.Web.Queries is
   procedure Read
     (Query : String; Visit : not null access procedure (Name, Value : String))
   is
      procedure Read_Pair (Pair : String) is
         Equals : constant Natural := Ada.Strings.Fixed.Index (Pair, "=");
      begin
         if Equals = 0 or else Equals = Pair'First or else Equals = Pair'Last then
            raise Invalid_Query;
         end if;
         declare
            Encoded : constant String := Pair (Equals + 1 .. Pair'Last);
            Decoded : String (1 .. Encoded'Length);
            Last : Natural;
            Valid : Boolean;
         begin
            Sparrow.Encoding.Percent_Decode (Encoded, Decoded, Last, Valid, Plus_Is_Space => True);
            if not Valid or else Last = 0 then
               raise Invalid_Query;
            end if;
            Visit (Pair (Pair'First .. Equals - 1), Decoded (1 .. Last));
         end;
      end Read_Pair;

      First : Positive := Query'First;
   begin
      for I in Query'Range loop
         if Query (I) = '&' then
            Read_Pair (Query (First .. I - 1));
            First := I + 1;
         end if;
      end loop;
      Read_Pair (Query (First .. Query'Last));
   end Read;

   function Limit_Value (Value : String; Maximum : Positive) return Positive is
      Result : Natural := 0;
   begin
      if Value = "" or else Value (Value'First) = '0' then
         raise Invalid_Query;
      end if;
      for Ch of Value loop
         if Ch not in '0' .. '9' or else Result > Natural'Last / 10 - 1 then
            raise Invalid_Query;
         end if;
         Result := Result * 10 + Character'Pos (Ch) - Character'Pos ('0');
         if Result > Maximum then
            raise Invalid_Query;
         end if;
      end loop;
      return Result;
   end Limit_Value;
end Market.Web.Queries;
--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Strings.Fixed;
with Ada.Text_IO;

package body Market.Fixtures is
   use Ada.Strings.Unbounded;
   use type Ada.Exceptions.Exception_Id;
   use type Market.Bars.Data_Source;
   use type Market.Bars.Data_Feed;
   use type Market.Bars.Price_Adjustment;

   package Timestamp_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type => String, Element_Type => String,
      Hash => Ada.Strings.Hash, Equivalent_Keys => "=");

   function Without_CR (Line : String) return String is
   begin
      if Line'Length > 0 and then Line (Line'Last) = ASCII.CR then
         return Line (Line'First .. Line'Last - 1);
      end if;
      return Line;
   end Without_CR;

   procedure Read_Rows
     (Path      : String;
      More      : not null access function return Boolean;
      Line      : not null access function return String;
      Canonical : Boolean;
      Max_Rows, Max_Symbols : Positive;
      Keep_Rows : Boolean;
      Rows      : out Bar_Vectors.Vector;
      Result    : out Summary)
   is
      Line_Number : Natural := 0;
      Last_Seen : Timestamp_Maps.Map;

      procedure Fail (Message : String) is
      begin
         raise Invalid_Fixture with
           Path & ":" & Ada.Strings.Fixed.Trim
             (Natural'Image (Line_Number), Ada.Strings.Both) & ": " & Message;
      end Fail;
   begin
      Rows.Clear;
      Result := (others => <>);
      if not More.all then
         Fail ("empty file");
      end if;
      Line_Number := 1;
      if Line.all /= Market.Bars.CSV_Header then
         Fail ("unexpected CSV header");
      end if;

      while More.all loop
         if Result.Count = Max_Rows then
            Fail ("too many rows");
         end if;
         Line_Number := Line_Number + 1;
         begin
            --  The handler must enclose elaboration of Item: parsing can
            --  fail before the inner block reaches its begin statement.
            declare
                Text : constant String := Line.all;
                Item : constant Market.Bars.Bar := Market.Bars.Parse_CSV_Row (Text);
               Symbol : constant String := Market.Bars.Symbol (Item);
               Timestamp : constant String := Market.Bars.Timestamp (Item);
            begin
                if Canonical and then Text /= Market.Bars.To_CSV (Item) then
                   Fail ("noncanonical row");
                end if;
                if Last_Seen.Contains (Symbol) then
                   if Timestamp <= Last_Seen.Element (Symbol) then
                      Fail ("duplicate or non-increasing timestamp");
                   end if;
                elsif Natural (Last_Seen.Length) = Max_Symbols then
                   Fail ("too many symbols");
               end if;
               Last_Seen.Include (Symbol, Timestamp);

               if Result.Count = 0 then
                  Result.Source := Market.Bars.Source (Item);
                  Result.Feed := Market.Bars.Feed (Item);
                  Result.Adjustment := Market.Bars.Adjustment (Item);
                  Result.First_Timestamp := To_Unbounded_String (Timestamp);
                  Result.Last_Timestamp := To_Unbounded_String (Timestamp);
               else
                  if Result.Source /= Market.Bars.Source (Item) or else
                    Result.Feed /= Market.Bars.Feed (Item) or else
                    Result.Adjustment /= Market.Bars.Adjustment (Item)
                  then
                     Fail ("source, feed and adjustment must be consistent");
                  end if;
                  if Timestamp < To_String (Result.First_Timestamp) then
                     Result.First_Timestamp := To_Unbounded_String (Timestamp);
                  end if;
                  if Timestamp > To_String (Result.Last_Timestamp) then
                     Result.Last_Timestamp := To_Unbounded_String (Timestamp);
                  end if;
               end if;
               Result.Count := Result.Count + 1;
               if Keep_Rows then
                  Rows.Append (Item);
               end if;
            end;
         exception
            when E : Market.Bars.Invalid_Bar =>
                Fail (if Canonical then "invalid bar" else Ada.Exceptions.Exception_Message (E));
         end;
      end loop;
      if Result.Count = 0 then
         Fail ("fixture has no bars");
      end if;
      Result.Symbol_Count := Natural (Last_Seen.Length);
   end Read_Rows;

   procedure Read_File
     (Path : String; Keep_Rows : Boolean; Rows : out Bar_Vectors.Vector; Result : out Summary) is
      File : Ada.Text_IO.File_Type;
      function More return Boolean is (not Ada.Text_IO.End_Of_File (File));
      function Line return String is (Without_CR (Ada.Text_IO.Get_Line (File)));
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      Read_Rows (Path, More'Access, Line'Access, False, Positive'Last, Positive'Last, Keep_Rows, Rows, Result);
      Ada.Text_IO.Close (File);
   exception
      when E : others =>
         if Ada.Text_IO.Is_Open (File) then
            Ada.Text_IO.Close (File);
         end if;
         if Ada.Exceptions.Exception_Identity (E) = Invalid_Fixture'Identity then
            raise;
         end if;
         raise Invalid_Fixture with Path & ": " & Ada.Exceptions.Exception_Message (E);
   end Read_File;

   procedure Parse
     (Content : String; Max_Rows, Max_Symbols : Positive;
      Rows : out Bar_Vectors.Vector; Result : out Summary) is
      Offset : Positive := Content'First;
      function More return Boolean is (Offset <= Content'Last);
      function Line return String is
         --  Bound the scan and the slice before calling the shared row parser.
         Last : constant Positive := Offset + Natural'Min (256, Content'Last - Offset);
         Stop : constant Natural := Ada.Strings.Fixed.Index (Content (Offset .. Last), (1 => ASCII.LF));
      begin
         if Stop <= Offset then
            raise Invalid_Fixture with "invalid canonical CSV line";
         end if;
         return Text : constant String := Content (Offset .. Stop - 1) do
            Offset := Stop + 1;
         end return;
      end Line;
   begin
      Read_Rows ("CSV", More'Access, Line'Access, True, Max_Rows, Max_Symbols, True, Rows, Result);
   end Parse;

   function Load (Path : String) return Bar_Vectors.Vector is
      Rows : Bar_Vectors.Vector;
      Result : Summary;
   begin
      Read_File (Path, True, Rows, Result);
      return Rows;
   end Load;

   function Inspect (Path : String) return Summary is
      Rows : Bar_Vectors.Vector;
      Result : Summary;
   begin
      Read_File (Path, False, Rows, Result);
      return Result;
   end Inspect;
end Market.Fixtures;

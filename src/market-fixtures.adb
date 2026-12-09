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

   procedure Read_File
     (Path      : String;
      Keep_Rows : Boolean;
      Rows      : out Bar_Vectors.Vector;
      Result    : out Summary)
   is
      File : Ada.Text_IO.File_Type;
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
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Path);
      if Ada.Text_IO.End_Of_File (File) then
         Fail ("empty file");
      end if;
      Line_Number := 1;
      if Without_CR (Ada.Text_IO.Get_Line (File)) /= Market.Bars.CSV_Header then
         Fail ("unexpected CSV header");
      end if;

      while not Ada.Text_IO.End_Of_File (File) loop
         Line_Number := Line_Number + 1;
         begin
            --  The handler must enclose elaboration of Item: parsing can
            --  fail before the inner block reaches its begin statement.
            declare
               Item : constant Market.Bars.Bar :=
                 Market.Bars.Parse_CSV_Row (Without_CR (Ada.Text_IO.Get_Line (File)));
               Symbol : constant String := Market.Bars.Symbol (Item);
               Timestamp : constant String := Market.Bars.Timestamp (Item);
            begin
               if Last_Seen.Contains (Symbol) and then
                 Timestamp <= Last_Seen.Element (Symbol)
               then
                  Fail ("duplicate or non-increasing timestamp for " & Symbol);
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
               Fail (Ada.Exceptions.Exception_Message (E));
         end;
      end loop;
      if Result.Count = 0 then
         Fail ("fixture has no bars");
      end if;
      Result.Symbol_Count := Natural (Last_Seen.Length);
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

--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Command_Line;
with Ada.Containers;
with Ada.Exceptions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;

procedure Test_Market is
   use Ada.Strings.Unbounded;
   use type Ada.Containers.Count_Type;
   use type Market.Bars.Bar;
   use type Market.Bars.Price;
   use type Market.Bars.Volume;
   use type Market.Bars.Data_Source;
   use type Market.Bars.Data_Feed;
   use type Market.Bars.Price_Adjustment;

   Fixture_Directory : constant String :=
     (if Ada.Command_Line.Argument_Count = 0 then "tests/fixtures"
      else Ada.Command_Line.Argument (1));
   Checks : Natural := 0;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Program_Error with Message;
      end if;
      Checks := Checks + 1;
   end Check;

   procedure Reject_Fixture
     (Name : String; Expected_Diagnostic : String := "")
   is
      Rejected : Boolean := False;
      Diagnostic : Unbounded_String;
   begin
      begin
         declare
            Result : constant Market.Fixtures.Summary :=
              Market.Fixtures.Inspect (Fixture_Directory & "/" & Name);
            pragma Unreferenced (Result);
         begin
            null;
         end;
      exception
         when E : Market.Fixtures.Invalid_Fixture =>
            Rejected := True;
            Diagnostic := To_Unbounded_String
              (Ada.Exceptions.Exception_Message (E));
      end;
      Check (Rejected, "accepted invalid fixture: " & Name);
      if Expected_Diagnostic /= "" then
         Check (To_String (Diagnostic) = Expected_Diagnostic,
                "wrong fixture diagnostic: " & To_String (Diagnostic));
      end if;
   end Reject_Fixture;

   procedure Reject_Row (Text : String; Reason : String) is
      Rejected : Boolean := False;
   begin
      begin
         declare
            Item : constant Market.Bars.Bar := Market.Bars.Parse_CSV_Row (Text);
            pragma Unreferenced (Item);
         begin
            null;
         end;
      exception
         when Market.Bars.Invalid_Bar => Rejected := True;
      end;
      Check (Rejected, "accepted invalid row: " & Reason);
   end Reject_Row;

begin
   declare
      Path : constant String := Fixture_Directory & "/synthetic_bars.csv";
      Summary : constant Market.Fixtures.Summary := Market.Fixtures.Inspect (Path);
      Rows : constant Market.Fixtures.Bar_Vectors.Vector := Market.Fixtures.Load (Path);
      Again : constant Market.Fixtures.Bar_Vectors.Vector := Market.Fixtures.Load (Path);
   begin
      Check (Summary.Count = 4, "wrong row count");
      Check (Summary.Symbol_Count = 2, "wrong symbol count");
      Check (To_String (Summary.First_Timestamp) = "2026-01-05T14:30:00Z",
             "wrong first timestamp");
      Check (To_String (Summary.Last_Timestamp) = "2026-01-05T14:31:00Z",
             "wrong last timestamp");
      Check (Summary.Source = Market.Bars.Synthetic and then
               Summary.Feed = Market.Bars.Synthetic_Feed and then
               Summary.Adjustment = Market.Bars.Raw,
             "synthetic provenance lost");
      Check (Rows.Length = 4, "load differs from inspection");
      Check (Market.Bars.Open_Price (Rows.First_Element) = 100.12345678,
             "eight-place price precision lost");
      Check (Market.Bars.Trade_Volume (Rows.First_Element) = 1234.56789012,
             "fractional volume precision lost");
      Check (Market.Bars.Trade_Volume (Rows.Last_Element) = 0.0,
             "valid zero-volume bar rejected or changed");
      for I in Rows.First_Index .. Rows.Last_Index loop
         Check (Rows (I) = Again (I), "loading is not deterministic");
         Check (Market.Bars.Parse_CSV_Row (Market.Bars.To_CSV (Rows (I))) = Rows (I),
                "CSV round trip changed a bar");
      end loop;
   end;

   declare
      Item : constant Market.Bars.Bar := Market.Bars.Parse_CSV_Row
        ("BRK.B,2024-02-29T00:00:00Z,0.00000001,9999999999.99999999," &
         "0.00000001,9999999999.99999999,9999999999.99999999,alpaca,sip,all");
   begin
      Check (Market.Bars.Open_Price (Item) = 0.00000001, "smallest price changed");
      Check (Market.Bars.High_Price (Item) = 9_999_999_999.99999999,
             "largest supported price changed");
      Check (Market.Bars.Parse_CSV_Row (Market.Bars.To_CSV (Item)) = Item,
             "boundary price/volume round trip failed");
      Check (Market.Bars.Source (Item) = Market.Bars.Alpaca and then
               Market.Bars.Feed (Item) = Market.Bars.SIP and then
               Market.Bars.Adjustment (Item) = Market.Bars.All_Adjustments,
             "Alpaca provenance parsing failed");
   end;

   Reject_Fixture ("invalid_ohlc.csv");
   Reject_Fixture ("negative_volume.csv");
   Reject_Fixture ("duplicate_timestamp.csv");
   Reject_Fixture ("nonmonotonic_timestamp.csv");
   Reject_Fixture
     ("missing_field.csv",
      Fixture_Directory & "/missing_field.csv:2: CSV row has an empty field");
   Reject_Fixture ("mixed_feed.csv");
   Reject_Fixture ("invalid_date.csv");
   Reject_Fixture ("excess_precision.csv");
   Reject_Fixture ("header_only.csv");
   Reject_Fixture ("does_not_exist.csv");

   Reject_Row ("TESTA,2026-01-05T14:30:00Z,100,101,99,100,1000,synthetic,synthetic",
               "missing column");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,100,101,99,100,1000,synthetic,synthetic,raw,extra",
               "extra column");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,0,101,99,100,1000,synthetic,synthetic,raw",
               "zero price");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,NaN,101,99,100,1000,synthetic,synthetic,raw",
               "nonfinite price");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,1e2,101,99,100,1000,synthetic,synthetic,raw",
               "exponent notation");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,10000000000,10000000000,99,100,1000,synthetic,synthetic,raw",
               "out-of-range price");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,100,101,99,100,1000,synthetic,sip,raw",
               "source/feed mismatch");
   Reject_Row ("TESTA,2026-01-05T14:30:00Z,100,101,99,100,1000,alpaca,sip,unknown",
               "unknown adjustment");
   Reject_Row ("TESTA,2026-01-05T14:30:00+00:00,100,101,99,100,1000,synthetic,synthetic,raw",
               "noncanonical timestamp");
   Reject_Row ("TESTA,2026-01-05T24:30:00Z,100,101,99,100,1000,synthetic,synthetic,raw",
               "invalid hour");
   Reject_Row ("testa,2026-01-05T14:30:00Z,100,101,99,100,1000,synthetic,synthetic,raw",
               "lowercase symbol");

   Ada.Text_IO.Put_Line ("PASS:" & Natural'Image (Checks) & " market checks");
exception
   when E : others =>
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error,
                            "FAIL: " & Ada.Exceptions.Exception_Information (E));
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Test_Market;

--  SPDX-License-Identifier: Apache-2.0

--  Creates two invented series and queries them in a read-only connection.
--  Usage: example_intraday_storage DATABASE
--  Use a new file in a private directory outside any Git checkout.
--  See docs/intraday-market-data.md. Exit 0 on success; errors propagate.

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Market.Bars;
with Market.Fixtures;
with Market.Storage.SQLite;

procedure Example_Intraday_Storage is
   Path : constant String := Ada.Command_Line.Argument (1);
   Label : constant String := "2024-01-02T05:00:00Z";
   DB : Market.Storage.SQLite.Connection;

   function Key (Timeframe : String) return Market.Storage.Series is
     (Provider => Market.Bars.Synthetic, Symbol => To_Unbounded_String ("SYNTHA"),
      Feed => Market.Bars.Synthetic_Feed, Adjustment => Market.Bars.Raw,
      Timeframe => To_Unbounded_String (Timeframe), Currency => To_Unbounded_String ("USD"),
      Asof => To_Unbounded_String ("2024-01-02"));

   procedure Seed (Timeframe : String; Close : Market.Bars.Price) is
      Rows : Market.Fixtures.Bar_Vectors.Vector;
      Metadata : constant Market.Storage.Dataset_Metadata :=
        (Market.Bars.Synthetic, To_Unbounded_String ("invented-" & Timeframe),
         To_Unbounded_String ("example"), To_Unbounded_String ("example"), 1,
         To_Unbounded_String ("2024-01-03T00:00:00Z"), To_Unbounded_String ("2024-01-03T00:00:00Z"),
         1, 1, To_Unbounded_String ("{""invented_timeframe"":""" & Timeframe & """}"));
   begin
      Rows.Append (Market.Bars.Create ("SYNTHA", Label, Close, Close, Close, Close, 10.0,
                                      Market.Bars.Synthetic, Market.Bars.Synthetic_Feed, Market.Bars.Raw));
      declare
         use type Market.Storage.Count;
         Result : constant Market.Storage.Import_Result :=
           DB.Import_Dataset (Metadata, Market.Bars.Synthetic_Feed, Market.Bars.Raw, Timeframe,
                              "USD", "2024-01-02", Rows);
      begin
         pragma Assert (Result.New_Bars = 1);
      end;
   end Seed;

   procedure Show (Item : Market.Bars.Bar) is
   begin
      Ada.Text_IO.Put_Line (Market.Bars.Timestamp (Item) & " close" &
                            Market.Bars.Price'Image (Market.Bars.Close_Price (Item)));
   end Show;
begin
   --  Only the invented demonstration seeds storage directly. For real
   --  collector archives use the offline market-storage import verifier.
   DB.Open (Path, Market.Storage.Initialize);
   Seed ("1Day", 42.12500001);
   Seed ("1Min", 41.31250002);
   DB.Close;
   DB.Open (Path, Market.Storage.Read_Only);
   Ada.Text_IO.Put_Line ("1Day:");
   DB.Query (Key ("1Day"), Label, Label, Show'Access);
   Ada.Text_IO.Put_Line ("1Min:");
   DB.Query (Key ("1Min"), Label, Label, Show'Access);
   DB.Close;
end Example_Intraday_Storage;

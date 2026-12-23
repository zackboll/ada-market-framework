--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Interfaces;
with Market.Bars; use Market.Bars;
with Market.Fixtures;
with Market.Storage; use Market.Storage;
with Market.Storage.SQLite;

procedure Test_Storage is
   use type Interfaces.Integer_64;
   function U (S : String) return Unbounded_String renames To_Unbounded_String;
   DB : SQLite.Connection;
   Path : constant String := Ada.Command_Line.Argument (1);
   First : constant String := "2024-01-02T05:00:00Z";
   Last : constant String := "2024-01-03T05:00:00Z";
   Default_Key : constant Series := (Alpaca, U ("SYNTHA"), SIP, Raw, U ("1Day"), U ("USD"), U ("2024-01-03"));
   Keys : constant array (Positive range <>) of Series :=
     [Default_Key, (Default_Key with delta Provider => Synthetic, Feed => Synthetic_Feed),
      (Default_Key with delta Feed => IEX), (Default_Key with delta Adjustment => Split),
      (Default_Key with delta Timeframe => U ("1Hour")), (Default_Key with delta Currency => U ("CAD")),
      (Default_Key with delta Asof => U ("2024-01-04"))];
   Seen_Bars, Seen_Series, Seen_Symbols, Seen_Datasets : Natural := 0;
   Stop_Iteration : exception;

   function Invent (Key : Series; Stamp : String) return Bar is
     (Create (To_String (Key.Symbol), Stamp, 0.00000001, Price'Last, 0.00000001, 123.45678912,
              (if Key = Default_Key and then Stamp = First then 0.0
               elsif Key.Provider = Synthetic then Volume'Last else 12.34567891),
              Key.Provider, Key.Feed, Key.Adjustment));

   function Manifest (Key_Number : Positive) return String is
     ("{""invented_case"":" & Natural'Image (Key_Number) & "}" & ASCII.LF);

   procedure Symbol_Visitor (Symbol : String) is
   begin
      pragma Assert (Symbol = "SYNTHA");
      Seen_Symbols := Seen_Symbols + 1;
   end Symbol_Visitor;

   procedure Series_Visitor (Key : Series) is
   begin
      pragma Assert ((for some Known of Keys => Known = Key));
      Seen_Series := Seen_Series + 1;
   end Series_Visitor;

   procedure Dataset_Visitor (Item : Dataset_Provenance) is
   begin
      pragma Assert (Item.Metadata.Manifest = Manifest (1) and Item.Metadata.Rows = 2);
      pragma Assert (Item.Metadata.Run_ID = "run-same00" and then Item.Metadata.Provider = Alpaca);
      Seen_Datasets := Seen_Datasets + 1;
   end Dataset_Visitor;

   procedure Stop (Item : Bar) is
      pragma Unreferenced (Item);
   begin
      raise Stop_Iteration;
   end Stop;

   procedure Check_Collector_Provenance (Symbol, Digest : String) is
      Key : constant Series := (Alpaca, U (Symbol), SIP, Raw, U ("1Day"), U ("USD"), U ("2024-07-02"));
      Summer : constant String := "2024-07-02T04:00:00Z";

      procedure Check_Manifest (Item : Dataset_Provenance) is
         Bytes : constant String := To_String (Item.Metadata.Manifest);
      begin
         pragma Assert (Bytes'Length > 32_768 and then GNAT.SHA256.Digest (Bytes) = Digest);
         pragma Assert (Item.SHA256 = Digest and then Item.Metadata.Pages = 20 and then Item.Metadata.Rows = 200);
         Seen_Datasets := Seen_Datasets + 1;
      end Check_Manifest;
   begin
      DB.Open (Path, Read_Only);
      DB.Provenance (Key, First, Check_Manifest'Access);
      pragma Assert (Seen_Datasets = 1);
      DB.Provenance (Key, Summer, Check_Manifest'Access);
      pragma Assert (Seen_Datasets = 2);
      DB.Close;
   end Check_Collector_Provenance;

   --  The caller stored 07:00:30 and an impossible time, 25:00, between the
   --  labels of Default_Key. No import can do the latter; another writer can.
   procedure Check_Interior_Label is
      Half_Minute : constant String := "2024-01-02T07:00:30Z";

      procedure Reject (Limit : Positive; Position : Window_Position; Label : String) is
         Ignored : Series_Window;
      begin
         Ignored := DB.Window (Default_Key, Limit, Position, Label);
         raise Program_Error with "invalid interior label accepted";
      exception
         when Invalid_Database => null;
      end Reject;
   begin
      DB.Open (Path, Read_Only);
      Reject (5, Latest_Bars, "");
      Reject (5, Bars_Before, "2024-01-04T00:00:00Z");
      Reject (5, Bars_After, "2024-01-01T00:00:00Z");
      --  Windows that do not select the defect remain usable.
      pragma Assert (DB.Window (Default_Key, 1).Selected = (1, U (Last), U (Last)));
      --  Whole minutes are a rule of one timeframe, not of the reader.
      pragma Assert (DB.Window (Default_Key, 5, Bars_Before, "2024-01-02T08:00:00Z").Selected =
        (2, U (First), U (Half_Minute)));
      DB.Close;
   end Check_Interior_Label;
begin
   if Ada.Command_Line.Argument_Count = 2 then
      Check_Interior_Label;
      return;
   elsif Ada.Command_Line.Argument_Count = 3 then
      Check_Collector_Provenance (Ada.Command_Line.Argument (2), Ada.Command_Line.Argument (3));
      return;
   end if;
   DB.Open (Path, Initialize);
   pragma Assert (DB.Summary = (0, 0, 0, 0));
   pragma Assert (DB.Availability (Default_Key, 1_000) = (others => <>));
   for I in Keys'Range loop
      declare
         Key : Series renames Keys (I);
         Rows : Market.Fixtures.Bar_Vectors.Vector;
      begin
         Rows.Append (Invent (Key, Last));
         if I = Keys'First then
            Rows.Append (Invent (Key, First)); --  Deliberately out of query order
         end if;
         declare
            Metadata : constant Dataset_Metadata :=
              (Key.Provider, U ("run-same00"), U ("test-parser"), U ("test-build"), 1,
               U (First), U (Last), 1, Positive (Rows.Length), U (Manifest (I)));
            Result : constant Import_Result := DB.Import_Dataset
              (Metadata, Key.Feed, Key.Adjustment, To_String (Key.Timeframe), To_String (Key.Currency),
               To_String (Key.Asof), Rows);
         begin
            pragma Assert (Result = (Imported, Market.Storage.Count (Rows.Length)));
         end;
      end;
   end loop;
   DB.Close;
   DB.Open (Path, Read_Only);
   pragma Assert (DB.Summary = (7, 8, 7, 1));
   for Key of Keys loop
      declare
         Expected : constant Boolean := Key = Default_Key;
         procedure Check (Item : Bar) is
         begin
            pragma Assert (Item = Invent (Key, (if Expected and Seen_Bars = 0 then First else Last)));
            Seen_Bars := Seen_Bars + 1;
         end Check;
      begin
         Seen_Bars := 0;
         DB.Query (Key, First, Last, Check'Access);
         pragma Assert (Seen_Bars = (if Expected then 2 else 1));
         pragma Assert (DB.Statistics (Key, First, Last) =
           (Market.Storage.Count (Seen_Bars), U (if Expected then First else Last), U (Last)));
         pragma Assert (DB.Availability (Key, 1_000) =
           (DB.Statistics (Key, First, Last), U (if Expected then "2024-01-02T00:00:00Z" else "2024-01-03T00:00:00Z"),
            U ("2024-01-03T23:59:59Z")));
      end;
   end loop;
   pragma Assert (DB.Availability (Default_Key, 1).Suggested_Start = U ("2024-01-03T00:00:00Z"));
   declare
      Whole : constant Bar_Statistics := DB.Statistics (Default_Key, First, Last);
      Early : constant Bar_Statistics := (1, U (First), U (First));
      Late : constant Bar_Statistics := (1, U (Last), U (Last));
      None : constant Bar_Statistics := (others => <>);

      procedure Reject (Position : Window_Position; Label : String) is
         Ignored : Series_Window;
      begin
         Ignored := DB.Window (Default_Key, 1, Position, Label);
         raise Program_Error with "invalid window label accepted";
      exception
         when Invalid_Input => null;
      end Reject;

      Seen_Labels : Natural := 0;

      procedure Label_Visitor (Stamp : String) is
      begin
         pragma Assert (Stamp in First | Last);
         Seen_Labels := Seen_Labels + (if Stamp = First then 1 else 10);
      end Label_Visitor;

      procedure Stop_Label (Stamp : String) is
         pragma Unreferenced (Stamp);
      begin
         raise Stop_Iteration;
      end Stop_Label;
   begin
      pragma Assert (DB.Window (Default_Key, 2, Visit => Label_Visitor'Access) = (Whole, Whole));
      pragma Assert (Seen_Labels = 11);
      pragma Assert (DB.Window (Default_Key, 1, Visit => Label_Visitor'Access).Selected = Late);
      pragma Assert (Seen_Labels = 21);
      --  Nothing is selected, so nothing is visited.
      pragma Assert (DB.Window (Default_Key, 5, Bars_After, Last, Stop_Label'Access) = (Whole, None));
      declare
         Ignored : Series_Window;
      begin
         Ignored := DB.Window (Default_Key, 2, Visit => Stop_Label'Access);
         raise Program_Error with "label callback exception swallowed";
      exception
         when Stop_Iteration => null;
      end;
      pragma Assert (DB.Window (Default_Key, 1) = (Whole, Late));
      pragma Assert (DB.Window (Default_Key, 5, Bars_Before, Last) = (Whole, Early));
      pragma Assert (DB.Window (Default_Key, 5, Bars_Before, First) = (Whole, None));
      pragma Assert (DB.Window (Default_Key, 5, Bars_After, First) = (Whole, Late));
      pragma Assert (DB.Window (Default_Key, 5, Bars_After, Last) = (Whole, None));
      pragma Assert (DB.Window (Default_Key, 1, Bars_After, "0001-01-01T00:00:00Z") = (Whole, Early));
      pragma Assert (DB.Window (Default_Key, 1, Bars_Before, "9999-12-31T23:59:59Z") = (Whole, Late));
      Reject (Latest_Bars, First);
      Reject (Bars_Before, "");
      Reject (Bars_After, "2024-02-30T00:00:00Z");
   end;
   pragma Assert (DB.Statistics (Keys (2), First, First).Rows = 0);
   DB.Query (Keys (2), First, First, Stop'Access); --  Must not invoke callback
   DB.List_Series (Series_Visitor'Access);
   DB.List_Symbols (Symbol_Visitor'Access);
   DB.Provenance (Default_Key, Last, Dataset_Visitor'Access);
   pragma Assert (Seen_Symbols = 1 and Seen_Series = 7 and Seen_Datasets = 1);
   begin
      DB.Query (Default_Key, First, Last, Stop'Access);
      raise Program_Error with "callback exception swallowed";
   exception
      when Stop_Iteration => null;
   end;
   begin
      DB.Query (Default_Key, Last, First, Stop'Access);
      raise Program_Error with "invalid range accepted";
   exception
      when Invalid_Input => null;
   end;
   DB.Close;
   DB.Close;
   Ada.Text_IO.Put_Line ("Ada storage API checks passed");
end Test_Storage;
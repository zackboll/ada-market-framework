--  SPDX-License-Identifier: Apache-2.0

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Alpaca.Storage_Import;
with Interfaces;
with Market.Bars;
with Market.Data_Access;
with Market.Data_Access.Client;
with Market.Data_Access.Exports;
with Market.Data_Access.Protocol;
with Market.Data_Access.Storage_Import;
with Market.Storage; use Market.Storage;
with Market.Storage.SQLite;

--  `market-storage` (`gpr/market_storage_cli.gpr`): command-line access to
--  the SQLite bar database. See `docs/storage.md` and `docs/data-access.md`.
--
--  Commands: `init` (creates the schema), `summary`, `series`, `import` (an
--  exported run directory), `import-export` (asks the local market-data
--  service to export a run, then imports it) and `query` (one series in a
--  time range; counts and timestamp ranges by default, the normalized
--  values with `--csv`). `--help` prints the full usage.
--
--  Exit status: 0 success; 1 database or dataset error; 2 invalid
--  arguments; 3 conflicting observation; 4 database or service busy;
--  for `import-export` also 5 service unavailable, 6 export disabled,
--  7 invalid export, 8 unsupported export contract and 9 export
--  unavailable. Standard error carries one fixed category.
procedure Market_Storage_CLI is
   package Bars renames Market.Bars;
   package Adapter renames Alpaca.Storage_Import;
   package Local renames Market.Data_Access;
   package Exports renames Local.Exports;
   subtype Count is Market.Storage.Count;
   use type Interfaces.Integer_64;

   Syntax_Error : exception;
   type Option is (DB_Path, Dataset, Provider, Symbol, Feed, Adjustment, Timeframe, Currency, Asof,
                   Start_At, End_At, CSV, Run_ID, Socket);
   Names : constant array (Option) of Unbounded_String :=
     [To_Unbounded_String ("--db"), To_Unbounded_String ("--dataset"), To_Unbounded_String ("--provider"),
      To_Unbounded_String ("--symbol"), To_Unbounded_String ("--feed"), To_Unbounded_String ("--adjustment"),
      To_Unbounded_String ("--timeframe"), To_Unbounded_String ("--currency"), To_Unbounded_String ("--asof"),
      To_Unbounded_String ("--start"), To_Unbounded_String ("--end"), To_Unbounded_String ("--csv"),
      To_Unbounded_String ("--run-id"), To_Unbounded_String ("--socket")];
   Values : array (Option) of Unbounded_String;
   Present : array (Option) of Boolean := [others => False];
   DB : SQLite.Connection;

   function Arg (Key : Option) return String is (To_String (Values (Key)));
   function Image (N : Count) return String is
     (Ada.Strings.Fixed.Trim (Count'Image (N), Ada.Strings.Both));

   procedure Help is
   begin
      Put_Line ("Usage: market-storage init|summary|series --db DATABASE");
      Put_Line ("       market-storage import --db DATABASE --dataset RUN_DIRECTORY");
      Put_Line ("       market-storage import-export --db DATABASE --run-id RUN_ID [--socket PATH]");
      Put_Line ("       market-storage query --db DATABASE --provider PROVIDER --symbol SYMBOL");
      Put_Line ("         --feed FEED --adjustment MODE --timeframe FRAME --currency CURRENCY");
      Put_Line ("         --asof YYYY-MM-DD --start UTC_TIMESTAMP --end UTC_TIMESTAMP [--csv]");
      Put_Line ("Queries default to counts and timestamp ranges. --csv prints private normalized values.");
      Put_Line ("Exit status: 0 success; 1 database/dataset error; 2 invalid arguments; 3 conflict; 4 busy.");
      Put_Line ("Import-export also uses 5 service unavailable; 6 export disabled; 7 invalid export;");
      Put_Line ("  8 incompatible service/export version; 9 run or export worker unavailable.");
   end Help;

   procedure Fail (Category : String; Status : Exit_Status) is
   begin
      Put_Line (Standard_Error, "market-storage: " & Category);
      Set_Exit_Status (Status);
   end Fail;

   function Parse_Option (Name : String) return Option is
   begin
      for Key in Option loop
         if Names (Key) = Name then
            return Key;
         end if;
      end loop;
      raise Syntax_Error;
   end Parse_Option;

   procedure Parse_Options (Command : String) is
      I : Positive := 2;
   begin
      while I <= Argument_Count loop
         declare
            Key : constant Option := Parse_Option (Argument (I));
         begin
            if Present (Key) then
               raise Syntax_Error;
            end if;
            Present (Key) := True;
            I := I + 1;
            if Key /= CSV then
               if I > Argument_Count or else Argument (I) = "" or else
                 Ada.Strings.Fixed.Index (Argument (I), "--") = Argument (I)'First
               then
                  raise Syntax_Error;
               end if;
               Values (Key) := To_Unbounded_String (Argument (I));
               I := I + 1;
            end if;
         end;
      end loop;
      for Key in Option loop
         if Key not in CSV | Socket and then Present (Key) /=
           (Key = DB_Path or else (Command = "import" and then Key = Dataset) or else
            (Command = "import-export" and then Key = Run_ID) or else
            (Command = "query" and then Key in Provider .. End_At))
         then
            raise Syntax_Error;
         end if;
      end loop;
      if Present (CSV) and then Command /= "query" then
         raise Syntax_Error;
      end if;
      if Present (Socket) and then Command /= "import-export" then
         raise Syntax_Error;
      end if;
   end Parse_Options;

   procedure Run_Export_Import is
      Path : constant String := (if Present (Socket) then Arg (Socket) else Local.Default_Socket);
   begin
      if not Local.Protocol.Valid_Run_ID (Arg (Run_ID)) or else Path'Length not in 2 .. 107 or else
        Path (Path'First) /= '/'
      then
         raise Syntax_Error;
      end if;
      declare
         Reply : constant String := Local.Client.Exchange ((Local.Protocol.Export_Dataset, Values (Run_ID)), Path);
         Dataset : constant Exports.Dataset := Exports.Decode (Reply, Arg (Run_ID));
         Result : Import_Result;
      begin
         DB.Open (Arg (DB_Path), Read_Write);
         Result := Local.Storage_Import.Import_Dataset (DB, Dataset);
         DB.Close;
         Put_Line ("disposition=" & (if Result.Disposition = Imported then "imported" else "already_imported") &
                   " bars=" & Image (Count (Exports.Source (Dataset).Observations)) &
                   " new_bars=" & Image (Result.New_Bars));
      end;
   end Run_Export_Import;

   procedure Print_Series (Item : Series) is
   begin
      Put_Line (Bars.Image (Item.Provider) & "," & To_String (Item.Symbol) & "," & Bars.Image (Item.Feed) & "," &
                Bars.Image (Item.Adjustment) & "," & To_String (Item.Timeframe) & "," &
                To_String (Item.Currency) & "," & To_String (Item.Asof));
   end Print_Series;

   procedure Print_Bar (Item : Bars.Bar) is
   begin
      Put_Line (Bars.To_CSV (Item));
   end Print_Bar;

   procedure Run_Query is
      Key : constant Series :=
        (Bars.Parse_Source (Arg (Provider)), Values (Symbol), Bars.Parse_Feed (Arg (Feed)),
         Bars.Parse_Adjustment (Arg (Adjustment)), Values (Timeframe), Values (Currency), Values (Asof));
   begin
      if Present (CSV) then
         --  Emit the header only after the query accepts the inputs, including
         --  for an empty result. Query uses its own read snapshot.
         declare
            Header_Pending : Boolean := True;
            procedure Emit (Item : Bars.Bar) is
            begin
               if Header_Pending then
                  Put_Line (Bars.CSV_Header);
                  Header_Pending := False;
               end if;
               Print_Bar (Item);
            end Emit;
         begin
            DB.Query (Key, Arg (Start_At), Arg (End_At), Emit'Access);
            if Header_Pending then
               Put_Line (Bars.CSV_Header);
            end if;
         end;
      else
         declare
            Stats : constant Bar_Statistics := DB.Statistics (Key, Arg (Start_At), Arg (End_At));
         begin
            Put_Line ("bars=" & Image (Stats.Rows));
            if Stats.Rows > 0 then
               Put_Line ("first_timestamp=" & To_String (Stats.First_Timestamp));
               Put_Line ("last_timestamp=" & To_String (Stats.Last_Timestamp));
            end if;
         end;
      end if;
   end Run_Query;
begin
   if Argument_Count = 1 and then Argument (1) in "--help" | "help" then
      Help;
      return;
   elsif Argument_Count = 0 then
      raise Syntax_Error;
   end if;
   declare
      Command : constant String := Argument (1);
   begin
       if Command not in "init" | "import" | "import-export" | "summary" | "series" | "query" then
         raise Syntax_Error;
      end if;
      Parse_Options (Command);
       if Command = "import-export" then
          Run_Export_Import;
          return;
       end if;
      DB.Open (Arg (DB_Path), (if Command = "init" then Initialize
                               elsif Command = "import" then Read_Write else Read_Only));
      if Command = "init" then
         Put_Line ("schema_version=1");
      elsif Command = "import" then
         declare
            Result : constant Adapter.Result := Adapter.Import_Run (DB, Arg (Dataset));
         begin
            Put_Line ("disposition=" & (if not Result.Has_Observations then "no_observations"
                      elsif Result.Storage.Disposition = Imported then "imported" else "already_imported") &
                      " bars=" & Image (Count (Result.Rows)) & " pages=" & Image (Count (Result.Pages)) &
                      " new_bars=" & Image (if Result.Has_Observations then Result.Storage.New_Bars else 0) &
                      " missing_symbols=" & Image (Count (Result.Missing_Symbols)));
         end;
      elsif Command = "summary" then
         declare
            Stats : constant Database_Summary := DB.Summary;
         begin
            Put_Line ("datasets=" & Image (Stats.Datasets) & " bars=" & Image (Stats.Rows) &
                      " series=" & Image (Stats.Series_Count) & " symbols=" & Image (Stats.Symbols));
         end;
      elsif Command = "series" then
         Put_Line ("provider,symbol,feed,adjustment,timeframe,currency,asof");
         DB.List_Series (Print_Series'Access);
      else
         Run_Query;
      end if;
      DB.Close;
   end;
exception
   when Syntax_Error | Invalid_Input | Bars.Invalid_Bar => Fail ("invalid_arguments (see --help)", 2);
   when Conflict => Fail ("conflicting_observation", 3);
   when Busy => Fail ("database_busy", 4);
   when Exports.Service_Busy => Fail ("service_busy", 4);
   when Local.Client.Unavailable => Fail ("service_unavailable", 5);
   when Exports.Export_Denied => Fail ("export_disabled", 6);
   when Local.Invalid_Message => Fail ("invalid_export", 7);
   when Exports.Unsupported_Export => Fail ("unsupported_export_contract (service upgrade may be required)", 8);
   when Exports.Export_Failed => Fail ("export_unavailable", 9);
   when Unsafe_Path => Fail ("unsafe_database_path", 1);
   when Invalid_Database => Fail ("invalid_or_unsupported_database", 1);
   when Database_Failure => Fail ("database_operation_failed", 1);
   when E : Adapter.Invalid_Dataset => Fail (Ada.Exceptions.Exception_Message (E), 1);
   when others => Fail ("unexpected_storage_failure", 1);
end Market_Storage_CLI;
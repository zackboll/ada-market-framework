--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Market.Storage.SQLite.Exact;
with Market.Storage.SQLite.Files;
with Market.Storage.SQLite.Schema;

package body Market.Storage.SQLite is
   package S renames Sparrow.Sqlite;
   subtype Int64 is Interfaces.Integer_64;
   subtype Statement is S.Statement;
   use type Int64;
   use type Ada.Containers.Count_Type;
   use type Bars.Data_Source, Bars.Data_Feed, Bars.Price_Adjustment;

   procedure Free is new Ada.Unchecked_Deallocation (S.Database, Database_Owner);

   procedure Reraise_SQLite (Occurrence : Ada.Exceptions.Exception_Occurrence) with No_Return;
   procedure Reraise_SQLite (Occurrence : Ada.Exceptions.Exception_Occurrence) is
      Message : constant String := Ada.Exceptions.Exception_Message (Occurrence);
      --  Sparrow 1.0.0 does not expose primary result codes for non-constraint
      --  failures. Match only whole, known SQLite diagnostics after its prefix;
      --  do not forward any dependency error text to callers.
      Colon : constant Natural := Ada.Strings.Fixed.Index (Message, ": ");
      Detail : constant String := (if Colon > 0 then Message (Colon + 2 .. Message'Last) else "");
   begin
      if Detail in "database is locked" | "database table is locked" | "database schema is locked" then
         raise Busy with "database_busy";
      elsif Detail in "file is not a database" | "database disk image is malformed" then
         raise Invalid_Database with "invalid_database";
      else
         raise Database_Failure with "sqlite_operation_failed";
      end if;
   end Reraise_SQLite;

   function Prepare (DB : Connection; SQL : String) return Statement is
   begin
      if DB.Handle = null then
         raise Invalid_Input with "database_not_open";
      end if;
      return Stmt : Statement do
         S.Prepare (DB.Handle.all, Stmt, SQL);
      end return;
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Prepare;

   function Next (Stmt : in out Statement) return Boolean is
   begin
      return S.Next_Row (Stmt);
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Next;

   procedure Execute (Stmt : in out Statement) is
   begin
      if Next (Stmt) then
         raise Invalid_Database with "unexpected_sqlite_result";
      end if;
   end Execute;

   procedure Execute (DB : Connection; SQL : String) is
      Stmt : Statement := Prepare (DB, SQL);
   begin
      Execute (Stmt);
   end Execute;

   procedure Bind (Stmt : in out Statement; Slot : Positive; Value : String) is
   begin
      S.Bind (Stmt, Slot, Sparrow.UTF8_String (Value));
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Bind;

   procedure Bind (Stmt : in out Statement; Slot : Positive; Value : Int64) is
   begin
      S.Bind (Stmt, Slot, Long_Long_Integer (Value));
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Bind;

   procedure Reset (Stmt : in out Statement) is
   begin
      S.Reset (Stmt);
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Reset;

   --  All integer reads are from exact STRICT columns or integer expressions.
   --  Sparrow numbers columns from 1; use zero-based offsets in this body.
   function Integer_At (Stmt : Statement; Slot : Natural) return Int64 is
     (Int64 (S.Integer_Value (Stmt, Slot + 1)));

   function Text_At (Stmt : Statement; Slot : Natural) return String is
      Value : constant String := String (S.Text (Stmt, Slot + 1));
   begin
      if S.Is_Null (Stmt, Slot + 1) or else (for some Ch of Value => Ch = ASCII.NUL) then
         raise Invalid_Database with "invalid_stored_text";
      end if;
      return Value;
   exception
      when S.Database_Error => raise Invalid_Database with "invalid_stored_text";
   end Text_At;

   --  The schema fixes only the length of a stored timestamp.
   function Stamp_At (Stmt : Statement; Slot : Natural) return String is
      Stamp : constant String := Text_At (Stmt, Slot);
   begin
      Bars.Validate_Timestamp (Stamp);
      return Stamp;
   exception
      when Bars.Invalid_Bar => raise Invalid_Database with "invalid_stored_timestamp";
   end Stamp_At;

   procedure Bind_Manifest (Stmt : in out Statement; Slot : Positive; Value : String) is
   begin
      S.Bind_Blob (Stmt, Slot, Value);
   exception
      when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
   end Bind_Manifest;

   function Blob_At (Stmt : Statement; Slot : Natural) return String is
      Value : constant String := S.Bytes (Stmt, Slot + 1);
   begin
      if Value'Length not in 1 .. 1_048_576 then
         raise Invalid_Database with "invalid_manifest_size";
      end if;
      return Value;
   end Blob_At;

   function Scalar (DB : Connection; SQL : String) return Int64 is
      Stmt : Statement := Prepare (DB, SQL);
   begin
      if not Next (Stmt) then
         raise Invalid_Database with "missing_sqlite_result";
      end if;
      return Integer_At (Stmt, 0);
   end Scalar;

   procedure Validate_Schema (DB : Connection) is
      Seen : array (Schema.Objects'Range) of Boolean := [others => False];
   begin
      if Scalar (DB, "PRAGMA application_id") /= Schema.Application_ID or else
        Scalar (DB, "PRAGMA user_version") /= Schema.Version
      then
         raise Invalid_Database with "unsupported_schema";
      end if;
      declare
         Mode : Statement := Prepare (DB, "PRAGMA journal_mode");
         Objects : Statement := Prepare
           (DB, "SELECT sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite!_%' ESCAPE '!'");
      begin
         if not Next (Mode) or else Text_At (Mode, 0) /= "delete" then
            raise Invalid_Database with "unsupported_journal_mode";
         end if;
         while Next (Objects) loop
            declare
               SQL : constant String := Text_At (Objects, 0);
               Matched : Boolean := False;
            begin
               for I in Schema.Objects'Range loop
                  if SQL = Schema.Objects (I).all and then not Seen (I) then
                     Seen (I) := True;
                     Matched := True;
                     exit;
                  end if;
               end loop;
               if not Matched then
                  raise Invalid_Database with "unexpected_schema_object";
               end if;
            end;
         end loop;
         if (for some Present of Seen => not Present) then
            raise Invalid_Database with "missing_schema_object";
         end if;
      end;
   end Validate_Schema;

   overriding procedure Open (DB : in out Connection; Path : String; Mode : Open_Mode) is
      Created : Boolean;

      --  Connection settings, each verified rather than assumed: SQLite
      --  3.37 or later (`STRICT` tables), no write-ahead log (the file
      --  checks reject WAL files), `trusted_schema` off so views, triggers
      --  and `CHECK` constraints of a crafted file cannot use functions or
      --  virtual tables SQLite does not consider safe, enforced foreign
      --  keys, temporary data in memory rather than in temporary files,
      --  and a 250 ms busy timeout before `Busy` is reported.
      procedure Connect (Resolved : String; Mode : S.Open_Mode) is
      begin
         DB.Handle := new S.Database;
         S.Open (DB.Handle.all, Resolved,
                 (Mode => Mode, Busy_Timeout => 250, Write_Ahead_Log => False, Foreign_Keys => True));
         if Scalar (DB, "SELECT" &
             " CAST(substr(sqlite_version(),1,instr(sqlite_version(),'.')-1) AS INTEGER)*1000" &
             "+CAST(substr(sqlite_version(),instr(sqlite_version(),'.')+1) AS INTEGER)") < 3037
         then
            raise Database_Failure with "sqlite_3_37_required";
         end if;
         Execute (DB, "PRAGMA trusted_schema=OFF");
         Execute (DB, "PRAGMA foreign_keys=ON");
         Execute (DB, "PRAGMA temp_store=MEMORY");
         if Scalar (DB, "PRAGMA foreign_keys") /= 1 then
            raise Database_Failure with "foreign_keys_unavailable";
         end if;
         if Scalar (DB, "PRAGMA busy_timeout") /= 250 then
            raise Database_Failure with "busy_timeout_unavailable";
         end if;
      exception
         when E : S.Database_Error | S.Constraint_Violation => Reraise_SQLite (E);
      end Connect;
   begin
      if DB.Handle /= null then
         raise Invalid_Input with "database_already_open";
      end if;
      declare
         Resolved : constant String := Files.Prepare (Path, Create => Mode = Initialize, Created => Created);
      begin
         if Created then
            Connect (Resolved, S.Read_Write);
            Execute (DB, "PRAGMA synchronous=FULL");
            Execute (DB, "BEGIN IMMEDIATE");
            for SQL of Schema.Objects loop
               Execute (DB, SQL.all);
            end loop;
            Execute (DB, "PRAGMA application_id=1296782419");
            Execute (DB, "PRAGMA user_version=1");
            Validate_Schema (DB);
            Execute (DB, "COMMIT");
         else
            --  Inspect existing databases read-only before opening a writer.
            --  Never initialize or recover an unrelated database.
            Connect (Resolved, S.Read_Only);
            Validate_Schema (DB);
            --  The writer reconnects and validates again, because the file
            --  may have changed between the two connections.
            if Mode /= Read_Only then
               Close (DB);
               Connect (Resolved, S.Read_Write);
               Execute (DB, "PRAGMA synchronous=FULL");
               Validate_Schema (DB);
            end if;
         end if;
         DB.Writable := Mode /= Read_Only;
      exception
         when others =>
            Finalize (DB); --  also rolls back any uncommitted schema changes
            raise;
      end;
   end Open;

   overriding procedure Close (DB : in out Connection) is
   begin
      Free (DB.Handle); --  Sparrow finalizes its owning database component.
      DB.Writable := False;
   end Close;

   overriding procedure Finalize (DB : in out Connection) is
   begin
      Close (DB);
   end Finalize;

   procedure With_Read_Snapshot
     (Path : String; Work : not null access procedure (Reader : Bounded_Reader'Class))
   is
      DB : Connection;
   begin
      Open (DB, Path, Read_Only);
      Execute (DB, "BEGIN DEFERRED");
      Work (DB);
      Execute (DB, "COMMIT");
      --  Finalization closes the handle, implicitly rolling back on failure.
      --  In particular a raising row visitor unwinds its statement first.
   end With_Read_Snapshot;

   procedure Bind_Key (Stmt : in out Statement; Key : Series) is
   begin
      Bind (Stmt, 1, Bars.Image (Key.Provider));
      Bind (Stmt, 2, To_String (Key.Symbol));
      Bind (Stmt, 3, Bars.Image (Key.Feed));
      Bind (Stmt, 4, Bars.Image (Key.Adjustment));
      Bind (Stmt, 5, To_String (Key.Timeframe));
      Bind (Stmt, 6, To_String (Key.Currency));
      Bind (Stmt, 7, To_String (Key.Asof));
   end Bind_Key;

   function Read_Key (Stmt : Statement) return Series is
      Key : constant Series :=
        (Bars.Parse_Source (Text_At (Stmt, 0)), To_Unbounded_String (Text_At (Stmt, 1)),
         Bars.Parse_Feed (Text_At (Stmt, 2)), Bars.Parse_Adjustment (Text_At (Stmt, 3)),
         To_Unbounded_String (Text_At (Stmt, 4)), To_Unbounded_String (Text_At (Stmt, 5)),
         To_Unbounded_String (Text_At (Stmt, 6)));
   begin
      Validate (Key);
      return Key;
   exception
      when Bars.Invalid_Bar | Invalid_Input => raise Invalid_Database with "invalid_stored_series";
   end Read_Key;

   overriding procedure List_Series
     (DB : Connection; Visit : not null access procedure (Item : Series))
   is
      Stmt : Statement := Prepare
        (DB, "SELECT DISTINCT " & Schema.Series_Fields & " FROM bars ORDER BY " & Schema.Series_Fields);
   begin
      while Next (Stmt) loop
         Visit (Read_Key (Stmt));
      end loop;
   end List_Series;

   overriding procedure List_Symbols
     (DB : Connection; Visit : not null access procedure (Symbol : String))
   is
      Stmt : Statement := Prepare (DB, "SELECT DISTINCT symbol FROM bars ORDER BY symbol");
   begin
      while Next (Stmt) loop
         Visit (Text_At (Stmt, 0));
      end loop;
   end List_Symbols;

   overriding procedure List_Symbols
     (DB : Connection; After : String; Limit : Positive;
      Visit : not null access procedure (Symbol : String))
   is
      Stmt : Statement := Prepare
        (DB, "SELECT DISTINCT symbol FROM bars WHERE symbol>?1 ORDER BY symbol LIMIT ?2");
   begin
      if After /= "" then
         Bars.Validate_Symbol (After);
      end if;
      Bind (Stmt, 1, After);
      Bind (Stmt, 2, Int64 (Limit));
      while Next (Stmt) loop
         declare
            Symbol : constant String := Text_At (Stmt, 0);
         begin
            Bars.Validate_Symbol (Symbol);
            Visit (Symbol);
         end;
      end loop;
   end List_Symbols;

   overriding procedure List_Series
     (DB : Connection; Symbol : String; After : access constant Series;
      Limit : Positive; Visit : not null access procedure (Item : Series))
   is
      --  The provider set is exhaustive under the v1 CHECK constraint. With
      --  it, SQLite can seek (provider,symbol) in the existing observation
      --  index and produce DISTINCT ordered keys without a temp sort.
      Stmt : Statement := Prepare
        (DB, "SELECT DISTINCT " & Schema.Series_Fields &
         " FROM bars WHERE provider IN ('alpaca','synthetic') AND symbol=?1" &
         (if After = null then "" else
            " AND (provider,feed,adjustment,timeframe,currency,asof)>(?3,?4,?5,?6,?7,?8)") &
         " ORDER BY " & Schema.Series_Fields & " LIMIT ?2");
   begin
      Bars.Validate_Symbol (Symbol);
      Bind (Stmt, 1, Symbol);
      Bind (Stmt, 2, Int64 (Limit));
      if After /= null then
         Validate (After.all);
         if After.Symbol /= To_Unbounded_String (Symbol) then
            raise Invalid_Input with "cursor_symbol_mismatch";
         end if;
         Bind (Stmt, 3, Bars.Image (After.Provider));
         Bind (Stmt, 4, Bars.Image (After.Feed));
         Bind (Stmt, 5, Bars.Image (After.Adjustment));
         Bind (Stmt, 6, To_String (After.Timeframe));
         Bind (Stmt, 7, To_String (After.Currency));
         Bind (Stmt, 8, To_String (After.Asof));
      end if;
      while Next (Stmt) loop
         Visit (Read_Key (Stmt));
      end loop;
   end List_Series;

   overriding function Summary (DB : Connection) return Database_Summary is
      Stmt : Statement := Prepare
        (DB, "SELECT (SELECT count(*) FROM datasets),(SELECT count(*) FROM bars)," &
         "(SELECT count(*) FROM (SELECT DISTINCT " & Schema.Series_Fields & " FROM bars))," &
         "(SELECT count(DISTINCT symbol) FROM bars)");
   begin
      if not Next (Stmt) then
         raise Invalid_Database with "missing_summary";
      end if;
      return (Integer_At (Stmt, 0), Integer_At (Stmt, 1), Integer_At (Stmt, 2), Integer_At (Stmt, 3));
   end Summary;

   Range_Predicate : constant String := Schema.Series_Predicate & " AND timestamp BETWEEN ?8 AND ?9";

   procedure Bind_Range (Stmt : in out Statement; Key : Series; Start_At, End_At : String) is
   begin
      Validate (Key);
      Validate_Range (Start_At, End_At);
      Bind_Key (Stmt, Key);
      Bind (Stmt, 8, Start_At);
      Bind (Stmt, 9, End_At);
   end Bind_Range;

   overriding procedure Query_Timestamps
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Stamp : String))
   is
      Stmt : Statement := Prepare
        (DB, "SELECT timestamp FROM bars WHERE " & Range_Predicate & " ORDER BY timestamp LIMIT ?10");
   begin
      Bind_Range (Stmt, Key, Start_At, End_At);
      Bind (Stmt, 10, Int64 (Limit));
      while Next (Stmt) loop
         Visit (Stamp_At (Stmt, 0));
      end loop;
   end Query_Timestamps;

   procedure Query_Rows
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Natural;
      Visit : not null access procedure (Item : Bars.Bar))
   is
      Stmt : Statement := Prepare
        (DB, "SELECT timestamp,open,high,low,close,volume FROM bars WHERE " & Range_Predicate &
         " ORDER BY timestamp" & (if Limit = 0 then "" else " LIMIT ?10"));

      function Read_Bar return Bars.Bar is
      begin
         return Bars.Create
           (To_String (Key.Symbol), Text_At (Stmt, 0), Exact.Price (Integer_At (Stmt, 1)),
            Exact.Price (Integer_At (Stmt, 2)), Exact.Price (Integer_At (Stmt, 3)),
            Exact.Price (Integer_At (Stmt, 4)), Exact.Volume (Integer_At (Stmt, 5)),
            Key.Provider, Key.Feed, Key.Adjustment);
      exception
         when Bars.Invalid_Bar => raise Invalid_Database with "invalid_stored_bar";
      end Read_Bar;
   begin
      Bind_Range (Stmt, Key, Start_At, End_At);
      if Limit /= 0 then
         Bind (Stmt, 10, Int64 (Limit));
      end if;
      while Next (Stmt) loop
         Visit (Read_Bar);
      end loop;
   end Query_Rows;

   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String;
      Visit : not null access procedure (Item : Bars.Bar)) is
   begin
      Query_Rows (DB, Key, Start_At, End_At, 0, Visit);
   end Query;

   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : Bars.Bar)) is
   begin
      Query_Rows (DB, Key, Start_At, End_At, Limit, Visit);
   end Query;

   Statistics_Select : constant String := "SELECT count(*),min(timestamp),max(timestamp)";

   function Read_Statistics (Stmt : in out Statement) return Bar_Statistics is
   begin
      if not Next (Stmt) then
         raise Invalid_Database with "missing_statistics";
      end if;
      if Integer_At (Stmt, 0) = 0 then
         return (others => <>);
      end if;
      return (Integer_At (Stmt, 0), To_Unbounded_String (Text_At (Stmt, 1)),
              To_Unbounded_String (Text_At (Stmt, 2)));
   end Read_Statistics;

   overriding function Statistics (DB : Connection; Key : Series; Start_At, End_At : String)
      return Bar_Statistics
   is
      Stmt : Statement := Prepare (DB, Statistics_Select & " FROM bars WHERE " & Range_Predicate);
   begin
      Bind_Range (Stmt, Key, Start_At, End_At);
      return Read_Statistics (Stmt);
   end Statistics;

   overriding function Availability (DB : Connection; Key : Series; Limit : Positive)
      return Series_Availability
   is
      Selected_Bars : constant String := " FROM bars WHERE " & Schema.Series_Predicate;
      --  On overflow, find the first excluded observation with a reverse
      --  index scan, then seek past its entire UTC day. All three reads are
      --  part of one statement, including when an external writer commits.
      Stmt : Statement := Prepare
        (DB, Statistics_Select & ",CASE WHEN count(*)<=?8 THEN min(timestamp) ELSE " &
         "(SELECT timestamp" & Selected_Bars & " AND timestamp>(SELECT substr(timestamp,1,10)||'T23:59:59Z'" &
         Selected_Bars & " ORDER BY timestamp DESC LIMIT 1 OFFSET ?8) ORDER BY timestamp LIMIT 1) END" & Selected_Bars);
      Result : Series_Availability;
   begin
      Validate (Key);
      Bind_Key (Stmt, Key);
      Bind (Stmt, 8, Int64 (Limit));
      Result.Stored := Read_Statistics (Stmt);
      if Result.Stored.Rows /= 0 then
         declare
            First : constant String := To_String (Result.Stored.First_Timestamp);
            Last : constant String := To_String (Result.Stored.Last_Timestamp);
         begin
            Validate_Range (First, Last);
            if not S.Is_Null (Stmt, 4) then
               declare
                  Start : constant String := Text_At (Stmt, 3);
               begin
                  Validate_Range (Start, Last);
                  if Start < First then
                     raise Invalid_Database with "invalid_suggested_start";
                  end if;
                  Result.Suggested_Start := To_Unbounded_String (Start (Start'First .. Start'First + 9) & "T00:00:00Z");
                  Result.Suggested_End := To_Unbounded_String (Last (Last'First .. Last'First + 9) & "T23:59:59Z");
               end;
            end if;
         exception
            when Invalid_Input => raise Invalid_Database with "invalid_stored_timestamp";
         end;
      end if;
      return Result;
   end Availability;

   overriding function Window
     (DB : Connection; Key : Series; Limit : Positive;
      Position : Window_Position := Latest_Bars; Label : String := "";
      Visit : access procedure (Stamp : String) := null) return Series_Window
   is
      Selected_Bars : constant String := "bars WHERE " & Schema.Series_Predicate;
      --  One row per selected bar, or one row with a null label if there is
      --  none; every row repeats the totals, which SQLite computes once. The
      --  inner LIMIT stops the ordered index seek after Limit entries, in
      --  descending order when the nearest bars are the latest ones. Both
      --  parts belong to one statement and hence to one snapshot, which
      --  lasts until the last label has been read.
      Stmt : Statement := Prepare
        (DB, "SELECT whole.n,whole.lo,whole.hi,part.timestamp FROM " &
         "(SELECT count(*) AS n,min(timestamp) AS lo,max(timestamp) AS hi FROM " & Selected_Bars & ") AS whole " &
         "LEFT JOIN (SELECT timestamp FROM " & Selected_Bars &
         (case Position is
             when Latest_Bars => " ORDER BY timestamp DESC",
             when Bars_Before => " AND timestamp<?9 ORDER BY timestamp DESC",
             when Bars_After  => " AND timestamp>?9 ORDER BY timestamp") & " LIMIT ?8) AS part ON 1");
      Result : Series_Window;
      --  Extent of the labels read so far. Every canonical timestamp lies
      --  between these initial values.
      First : String (1 .. 20) := [others => Character'Last];
      Last : String (1 .. 20) := [others => Character'First];
   begin
      Validate (Key);
      if Position /= Latest_Bars then
         Validate_Range (Label, Label);
      elsif Label /= "" then
         raise Invalid_Input with "invalid_timestamp_range";
      end if;
      Bind_Key (Stmt, Key);
      Bind (Stmt, 8, Int64 (Limit));
      if Position /= Latest_Bars then
         Bind (Stmt, 9, Label);
      end if;
      if not Next (Stmt) then
         raise Invalid_Database with "missing_statistics";
      end if;
      if Integer_At (Stmt, 0) /= 0 then
         Result.Stored := (Integer_At (Stmt, 0), To_Unbounded_String (Stamp_At (Stmt, 1)),
                           To_Unbounded_String (Stamp_At (Stmt, 2)));
      end if;
      --  Check every selected label, not only the outer two: a defect between
      --  them would otherwise be offered as a usable range. The outer query
      --  promises no row order, so the extent does not depend on one.
      while not S.Is_Null (Stmt, 4) loop
         declare
            Stamp : constant String (1 .. 20) := Stamp_At (Stmt, 3);
         begin
            if Stamp < First then
               First := Stamp;
            end if;
            if Stamp > Last then
               Last := Stamp;
            end if;
            Result.Selected.Rows := Result.Selected.Rows + 1;
            if Visit /= null then
               Visit (Stamp);
            end if;
         end;
         exit when not Next (Stmt);
      end loop;
      if Result.Selected.Rows /= 0 then
         Result.Selected.First_Timestamp := To_Unbounded_String (First);
         Result.Selected.Last_Timestamp := To_Unbounded_String (Last);
      end if;
      return Result;
   end Window;

   overriding procedure Provenance
     (DB : Connection; Key : Series; Timestamp : String;
      Visit : not null access procedure (Item : Dataset_Provenance))
   is
      Stmt : Statement := Prepare
        (DB, "SELECT " & Schema.Dataset_Fields & " FROM datasets WHERE digest IN " &
         "(SELECT digest FROM dataset_bars WHERE bar_id=" &
         "(SELECT id FROM bars WHERE " & Schema.Series_Predicate & " AND timestamp=?8)) ORDER BY digest");

      function Read_Dataset return Dataset_Provenance is
      begin
         return (Text_At (Stmt, 0),
           (Bars.Parse_Source (Text_At (Stmt, 1)), To_Unbounded_String (Text_At (Stmt, 2)),
            To_Unbounded_String (Text_At (Stmt, 3)), To_Unbounded_String (Text_At (Stmt, 4)),
            Positive (Integer_At (Stmt, 5)), To_Unbounded_String (Text_At (Stmt, 6)),
            To_Unbounded_String (Text_At (Stmt, 7)), Positive (Integer_At (Stmt, 8)),
            Positive (Integer_At (Stmt, 9)), To_Unbounded_String (Blob_At (Stmt, 10))));
      exception
         when Constraint_Error | Bars.Invalid_Bar => raise Invalid_Database with "invalid_stored_provenance";
      end Read_Dataset;
   begin
      Validate (Key);
      Validate_Range (Timestamp, Timestamp);
      Bind_Key (Stmt, Key);
      Bind (Stmt, 8, Timestamp);
      while Next (Stmt) loop
         Visit (Read_Dataset);
      end loop;
   end Provenance;

   --  One `BEGIN IMMEDIATE` transaction per dataset. Taking the write lock
   --  at the start lets the busy timeout apply there, instead of failing
   --  later when a read transaction tries to upgrade. The dataset row is
   --  inserted first: if its manifest digest already exists, nothing else
   --  is written and the result is `Already_Imported`. Each bar is
   --  inserted unless its series and timestamp exist, then read back and
   --  compared exactly; a different stored value raises `Conflict`, and
   --  the whole dataset is rolled back. Bars shared with earlier datasets
   --  are stored once and linked through `dataset_bars`.
   overriding function Import_Dataset
     (DB : in out Connection; Metadata : Dataset_Metadata;
      Feed : Bars.Data_Feed; Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : String; Rows : Fixtures.Bar_Vectors.Vector)
      return Import_Result
   is
      Key : Series := (Metadata.Provider, To_Unbounded_String ("A"), Feed, Adjustment,
                       To_Unbounded_String (Timeframe), To_Unbounded_String (Currency),
                       To_Unbounded_String (Asof));
      Started : constant String := To_String (Metadata.Started_At);
      Retrieved : constant String := To_String (Metadata.Retrieved_At);
      New_Bars : Count := 0;

      function Initial_Dataset (Digest, Manifest : String) return Boolean is
         Stmt : Statement := Prepare
           (DB, "INSERT INTO datasets(" & Schema.Dataset_Fields & ") VALUES" &
            "(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11) ON CONFLICT(digest) DO NOTHING");
      begin
         Bind (Stmt, 1, Digest);
         Bind (Stmt, 2, Bars.Image (Metadata.Provider));
         Bind (Stmt, 3, To_String (Metadata.Run_ID));
         Bind (Stmt, 4, To_String (Metadata.Parser));
         Bind (Stmt, 5, To_String (Metadata.Build));
         Bind (Stmt, 6, Int64 (Metadata.Schema_Version));
         Bind (Stmt, 7, Started);
         Bind (Stmt, 8, Retrieved);
         Bind (Stmt, 9, Int64 (Metadata.Pages));
         Bind (Stmt, 10, Int64 (Metadata.Rows));
         Bind_Manifest (Stmt, 11, Manifest);
         Execute (Stmt);
         return S.Changes (DB.Handle.all) = 1;
      end Initial_Dataset;

      procedure Store_Bars (Digest : String) is
         Insert_Bar : Statement := Prepare
           (DB, "INSERT INTO bars(" & Schema.Series_Fields & ",timestamp,open,high,low,close,volume) " &
            "VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13) ON CONFLICT(" &
            Schema.Series_Fields & ",timestamp) DO NOTHING");
         Find_Bar : Statement := Prepare
           (DB, "SELECT id,open,high,low,close,volume FROM bars WHERE " & Schema.Series_Predicate & " AND timestamp=?8");
         Associate : Statement := Prepare (DB, "INSERT INTO dataset_bars VALUES(?1,?2)");
      begin
         for Item of Rows loop
            declare
               Values : constant array (Natural range 0 .. 4) of Int64 :=
                 [Exact.Scaled (Bars.Open_Price (Item)), Exact.Scaled (Bars.High_Price (Item)),
                  Exact.Scaled (Bars.Low_Price (Item)), Exact.Scaled (Bars.Close_Price (Item)),
                  Exact.Scaled (Bars.Trade_Volume (Item))];
               Stamp : constant String := Bars.Timestamp (Item);
            begin
               if Bars.Source (Item) /= Key.Provider or else Bars.Feed (Item) /= Key.Feed or else
                 Bars.Adjustment (Item) /= Key.Adjustment
               then
                  raise Invalid_Input with "inconsistent_bar_provenance";
               end if;
               Key.Symbol := To_Unbounded_String (Bars.Symbol (Item));
               Bind_Key (Insert_Bar, Key);
               Bind (Insert_Bar, 8, Stamp);
               for I in Values'Range loop
                  Bind (Insert_Bar, 9 + I, Values (I));
               end loop;
               Execute (Insert_Bar);
               New_Bars := New_Bars + Int64 (S.Changes (DB.Handle.all));
               Reset (Insert_Bar);

               Bind_Key (Find_Bar, Key);
               Bind (Find_Bar, 8, Stamp);
               if not Next (Find_Bar) then
                  raise Invalid_Database with "missing_observation";
               end if;
               for I in Values'Range loop
                  if Integer_At (Find_Bar, 1 + I) /= Values (I) then
                     raise Conflict with "conflicting_observation";
                  end if;
               end loop;
               Bind (Associate, 1, Digest);
               Bind (Associate, 2, Integer_At (Find_Bar, 0));
               Reset (Find_Bar);
               Execute (Associate);
               Reset (Associate);
            end;
         end loop;
      end Store_Bars;
   begin
      if not DB.Writable then
         raise Invalid_Input with "database_not_writable";
      end if;
      Validate (Key);
      Validate_Range (Started, Retrieved);
      if Rows.Length /= Ada.Containers.Count_Type (Metadata.Rows) or else
        Length (Metadata.Manifest) not in 1 .. 1_048_576 or else
        Length (Metadata.Run_ID) not in 1 .. 256 or else
        Length (Metadata.Parser) not in 1 .. 256 or else Length (Metadata.Build) not in 1 .. 256
      then
         raise Invalid_Input with "invalid_dataset_metadata";
      end if;
      declare
         Manifest : constant String := To_String (Metadata.Manifest);
         Digest : constant String := GNAT.SHA256.Digest (Manifest);
      begin
         Execute (DB, "BEGIN IMMEDIATE");
         begin
            if not Initial_Dataset (Digest, Manifest) then
               Execute (DB, "ROLLBACK");
               return (Already_Imported, 0);
            end if;
            Store_Bars (Digest);
            Execute (DB, "COMMIT");
            return (Imported, New_Bars);
         exception
            when others =>
               begin
                  Execute (DB, "ROLLBACK");
               exception
                  when others =>
                     --  No active statements remain. Closing discards the
                     --  transaction if an explicit rollback could not run.
                     Finalize (DB);
               end;
               raise;
         end;
      end;
   end Import_Dataset;
end Market.Storage.SQLite;
--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
private with Sparrow.Sqlite;

package Market.Storage.SQLite is
   --  SQLite backend of `Market.Storage`: `Connection` implements the
   --  `Database`, `Timestamp_Reader`, `Bounded_Reader` and `Window_Reader`
   --  interfaces on a schema v1 database file, through the Sparrow 1.0.0 SQLite binding (`sparrow_sqlite`,
   --  pinned in `alire.toml`). The shared contract of every operation, the
   --  callback rules and the exceptions are documented in `Market.Storage`;
   --  its statements marked "SQLite" apply here. The comments below add
   --  what this backend checks and how it reads and writes. The guide is
   --  `docs/storage.md`.
   --
   --  - Database file: the private file policy of `docs/storage.md` (an
   --    existing owner-only `0700` directory outside every Git checkout, an
   --    owner-only regular file with one link, no final symbolic link, no
   --    WAL or unsafe journal side files).
   --  - Schema v1: application ID `0x4D4B5453` (`MKTS`), user version 1,
   --    exactly the v1 tables and indexes, and the DELETE journal mode; WAL
   --    is not supported. Opening a connection requires SQLite 3.37 or
   --    later and enables foreign keys, `trusted_schema=OFF` and a 250 ms
   --    busy timeout. A lock that is not acquired in time raises `Busy`;
   --    nothing is retried.
   --  - Exact values: prices and volumes are stored as integers in units
   --    of 10^-8, the scale of `Market.Bars.Price` and `Market.Bars.Volume`,
   --    so they read back exactly. A stored value outside
   --    -999,999,999,999,999,999 .. 999,999,999,999,999,999 raises
   --    `Invalid_Database`.
   --  - Snapshots: outside `With_Read_Snapshot`, each read operation runs
   --    one statement in autocommit mode and reads its own snapshot;
   --    separate reads may see different committed states.
   --  - Messages: the exceptions raised here carry short codes such as
   --    `database_busy`, `unsupported_schema` or `conflicting_observation`;
   --    SQLite and Sparrow diagnostics and paths are never forwarded.
   --
   --  A connection must not be used by several tasks at once; use one
   --  connection per task.

   --  Connection to one SQLite v1 database file. It is limited and
   --  controlled: declare it, call `Open`, and call `Close` or let
   --  finalization close it. Operations other than `Open` and `Close` on a
   --  closed connection raise `Invalid_Input` (`database_not_open`, or
   --  `database_not_writable` from `Import_Dataset`).
   type Connection is limited new Database and Bounded_Reader and Timestamp_Reader
     and Window_Reader with private;

   --  Streams canonical labels from the covering series index in ascending
   --  order. Releases the statement even when the callback raises.
   --  @param DB Open, exclusively borrowed connection.
   --  @param Key Complete series key.
   --  @param Start_At First permitted UTC timestamp, inclusive.
   --  @param End_At Last permitted UTC timestamp, inclusive.
   --  @param Limit Maximum number of rows.
   --  @param Visit Synchronous non-reentrant visitor of borrowed Stamp.
   --  @exception Invalid_Input Closed DB or invalid key or range.
   --  @exception Invalid_Database Invalid timestamp in storage.
   --  @exception Busy SQLite lock timeout.
   --  @exception Database_Failure Query failed.
   overriding procedure Query_Timestamps
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Stamp : String));

   --  Initialize reserves a new private file or validates an existing v1
   --  database. Other modes require a pre-existing database. All modes check
   --  the filesystem policy and the schema. Finalization also closes DB.
   --  A new file is created exclusively with owner-only permissions, and
   --  schema v1 is written in one transaction. An existing file is first
   --  checked read-only (header, schema and journal mode) and only then
   --  reopened for writing in `Read_Write` and `Initialize` modes, with
   --  `synchronous=FULL`. If a concurrent creator reserves the file first,
   --  it is validated as an existing database, never initialized again.
   --  @param DB Connection to open; it must be closed.
   --  @param Path Database file path, under the private file policy.
   --  @param Mode `Read_Only` and `Read_Write` require an existing database;
   --  `Initialize` creates one when the file is missing.
   --  @exception Invalid_Input DB is already open (`database_already_open`);
   --  it stays open.
   --  @exception Unsafe_Path Path breaks the private file policy.
   --  @exception Invalid_Database The file is not a v1 database, uses
   --  another journal mode, or is corrupt.
   --  @exception Database_Failure The file is missing in `Read_Only` or
   --  `Read_Write` mode, SQLite is older than 3.37, a required setting
   --  cannot be enabled, or SQLite fails otherwise.
   --  @exception Busy A lock was not acquired within 250 ms.
   overriding procedure Open (DB : in out Connection; Path : String; Mode : Open_Mode);
   --  Closes DB and releases its SQLite handle; an uncommitted transaction
   --  is rolled back. Closing a closed connection does nothing.
   --  @param DB Connection to close.
   overriding procedure Close (DB : in out Connection);

   --  Own one admitted read-only connection and one deferred read transaction
   --  for Work. All statements must finish inside Work. Use only the supplied
   --  bounded reader; do not retain it. Scope exit closes even on failure.
   --  The database at Path is opened as with `Open` in `Read_Only` mode.
   --  Every read that Work makes sees one snapshot, taken at its first
   --  read: in DELETE journal mode the shared lock is then held until Work
   --  returns, so another writer can prepare changes but cannot commit
   --  them. `Market.Replay.SQLite.Capture` reads all its series this way.
   --  @param Path Database file path, under the private file policy.
   --  @param Work Called once with the open reader; an exception it raises
   --  ends the transaction, closes the connection and propagates.
   --  @exception Unsafe_Path Path breaks the private file policy.
   --  @exception Invalid_Database The file is not a valid v1 database.
   --  @exception Database_Failure The file is missing or SQLite fails.
   --  @exception Busy A lock was not acquired within 250 ms.
   procedure With_Read_Snapshot
     (Path : String; Work : not null access procedure (Reader : Bounded_Reader'Class));
   --  Stores a verified dataset atomically, as specified for
   --  `Market.Storage.Import_Dataset`. Checks, in this order: DB is open for
   --  writing; the series identity without its symbol (`Validate`); that
   --  `Started_At` and `Retrieved_At` are canonical timestamps and
   --  `Retrieved_At` is not the earlier; that `Rows` has
   --  exactly `Metadata.Rows` elements; and that the manifest has 1 byte to
   --  1 MiB and the run ID, parser and build 1 to 256 characters each. Then
   --  one `BEGIN IMMEDIATE` transaction inserts the dataset, unless its
   --  manifest digest is already stored, and each row in order: a new bar
   --  is inserted, an identical stored bar is reused, and the row is
   --  associated with the dataset. Any failure rolls the whole import back.
   --  @param DB Connection opened in `Read_Write` or `Initialize` mode.
   --  @param Metadata Dataset description; the SHA-256 of `Manifest` is the
   --  dataset identity.
   --  @param Feed Feed of every row.
   --  @param Adjustment Price adjustment of every row.
   --  @param Timeframe Timeframe of every row's series.
   --  @param Currency Currency of every row's series.
   --  @param Asof Symbol-mapping date of every row's series.
   --  @param Rows Validated bars; each row's symbol selects its series.
   --  @return `(Already_Imported, 0)` when the digest was stored, otherwise
   --  `Imported` with the number of bars that were not stored before.
   --  @exception Invalid_Input DB is not writable (`database_not_writable`),
   --  the identity or metadata is invalid (`invalid_series`,
   --  `invalid_timestamp_range`, `invalid_dataset_metadata`), or a row's
   --  source, feed or adjustment differs (`inconsistent_bar_provenance`).
   --  @exception Conflict A row differs from the stored bar, or from an
   --  earlier row, with the same series and timestamp
   --  (`conflicting_observation`); nothing is stored.
   --  @exception Database_Failure SQLite fails, or Rows contains the same
   --  bar twice (`sqlite_operation_failed`); nothing is stored.
   --  @exception Busy The write lock was not acquired within 250 ms.
   overriding function Import_Dataset
     (DB : in out Connection; Metadata : Dataset_Metadata;
      Feed : Bars.Data_Feed; Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : String; Rows : Fixtures.Bar_Vectors.Vector)
      return Import_Result;
   --  Visits every distinct stored series identity once, in ascending
   --  order of the text forms of provider, symbol, feed, adjustment,
   --  timeframe, currency and asof.
   --  @param DB Open connection.
   --  @param Visit Called once per series.
   --  @exception Invalid_Database A stored identity is invalid
   --  (`invalid_stored_series`).
   overriding procedure List_Series
     (DB : Connection; Visit : not null access procedure (Item : Series));
   --  Visits every distinct stored symbol once, in ascending bytewise
   --  order, without checking it against the symbol rules.
   --  @param DB Open connection.
   --  @param Visit Called once per symbol.
   overriding procedure List_Symbols
     (DB : Connection; Visit : not null access procedure (Symbol : String));
   --  Counts datasets, stored bars, distinct series and distinct symbols in
   --  one statement.
   --  @param DB Open connection.
   --  @return The four counts; all zero for an empty database.
   overriding function Summary (DB : Connection) return Database_Summary;
   --  Visits the bars of Key from Start_At through End_At in ascending
   --  timestamp order. Each bar is rebuilt with `Market.Bars.Create` from
   --  the exact stored integers and Key's symbol, provider, feed and
   --  adjustment.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @param Visit Called once per bar.
   --  @exception Invalid_Input Key or the range is invalid.
   --  @exception Invalid_Database A stored bar is invalid or out of range.
   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String;
      Visit : not null access procedure (Item : Bars.Bar));
   --  Counts the bars that `Query` selects for the same arguments and
   --  returns their first and last timestamps, without reading prices.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @return The count and the first and last timestamps; the default
   --  value when no bar matches.
   --  @exception Invalid_Input Key or the range is invalid.
   overriding function Statistics (DB : Connection; Key : Series; Start_At, End_At : String)
      return Bar_Statistics;
   --  Visits every dataset associated with the bar of Key at Timestamp, in
   --  ascending digest order, with its exact stored manifest.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Timestamp Exact canonical timestamp of the bar.
   --  @param Visit Called once per dataset; never called when no such bar
   --  is stored.
   --  @exception Invalid_Input Key or Timestamp is invalid.
   --  @exception Invalid_Database A stored dataset record is invalid.
   overriding procedure Provenance
     (DB : Connection; Key : Series; Timestamp : String;
      Visit : not null access procedure (Item : Dataset_Provenance));

   --  Visits at most Limit distinct stored symbols that sort after After,
   --  in ascending bytewise order. Each visited symbol is checked with
   --  `Market.Bars.Validate_Symbol` first.
   --  @param DB Open connection.
   --  @param After Exclusive cursor: empty to start at the beginning,
   --  otherwise a valid symbol, stored or not.
   --  @param Limit Maximum number of symbols visited.
   --  @param Visit Called once per symbol.
   --  @exception Invalid_Bar (`Market.Bars.Invalid_Bar`) After is nonempty
   --  and not a valid symbol, or a stored symbol is invalid.
   overriding procedure List_Symbols
     (DB : Connection; After : String; Limit : Positive;
      Visit : not null access procedure (Symbol : String));
   --  Visits at most Limit distinct stored series of Symbol that sort after
   --  the After cursor, ordered by the text forms of provider, feed,
   --  adjustment, timeframe, currency and asof.
   --  @param DB Open connection.
   --  @param Symbol Valid symbol whose series are listed.
   --  @param After Exclusive cursor: null to start at the beginning, or a
   --  valid identity (`Validate`) with this Symbol, stored or not.
   --  @param Limit Maximum number of series visited.
   --  @param Visit Called once per series.
   --  @exception Invalid_Bar (`Market.Bars.Invalid_Bar`) Symbol is not a
   --  valid symbol.
   --  @exception Invalid_Input After is invalid (`invalid_series`) or names
   --  another symbol (`cursor_symbol_mismatch`).
   --  @exception Invalid_Database A stored identity is invalid.
   overriding procedure List_Series
     (DB : Connection; Symbol : String; After : access constant Series;
      Limit : Positive; Visit : not null access procedure (Item : Series));
   --  Visits the first Limit bars that the unbounded `Query` selects for
   --  the same Key and range, in ascending timestamp order.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @param Limit Maximum number of bars visited.
   --  @param Visit Called once per bar.
   --  @exception Invalid_Input Key or the range is invalid.
   --  @exception Invalid_Database A stored bar is invalid or out of range.
   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : Bars.Bar));
   --  Reports statistics for all bars of Key and suggests the longest
   --  recent range of whole UTC days, ending on the last stored day, that
   --  holds at most Limit bars. One statement computes both, so they come
   --  from one snapshot even while another connection commits. No prices
   --  are read.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Limit Maximum number of bars in the suggested range.
   --  @return `Stored` for the whole series; `Suggested_Start` is the first
   --  day's `T00:00:00Z` and `Suggested_End` the last stored day's
   --  `T23:59:59Z`, both empty when the series is empty or its last day
   --  alone holds more than Limit bars.
   --  @exception Invalid_Input Key is invalid.
   --  @exception Invalid_Database A stored timestamp is invalid.
   overriding function Availability (DB : Connection; Key : Series; Limit : Positive)
      return Series_Availability;
   --  Describes all bars of Key and at most Limit bars next to Label. One
   --  statement reads both from the covering series index, so they come
   --  from one snapshot even while another connection commits. The selected
   --  bars are found by an index seek bounded by Limit, and SQLite holds at
   --  most their Limit labels in memory; the total count scans the index
   --  entries of the series. No prices are read. The first and last stored
   --  timestamps and every selected one are checked to be canonical; whether
   --  they suit the timeframe is left to Visit. Other stored timestamps are
   --  counted without a check.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Limit Maximum number of bars selected.
   --  @param Position Side of Label to select from, or `Latest_Bars`.
   --  @param Label Exclusive canonical UTC timestamp, stored or not; empty
   --  exactly for `Latest_Bars`.
   --  @param Visit Called once per selected bar with its borrowed, checked
   --  timestamp, in no particular order, while the statement and its
   --  snapshot are open; null for no calls. The statement is released even
   --  when the callback raises.
   --  @return The whole series and the selected bars; default values when
   --  there are none.
   --  @exception Invalid_Input Key is invalid (`invalid_series`) or Label
   --  does not suit Position (`invalid_timestamp_range`).
   --  @exception Invalid_Database The first, the last or a selected stored
   --  timestamp is invalid (`invalid_stored_timestamp`).
   overriding function Window
     (DB : Connection; Key : Series; Limit : Positive;
      Position : Window_Position := Latest_Bars; Label : String := "";
      Visit : access procedure (Stamp : String) := null) return Series_Window;

private
   --  Owning pointer to Sparrow's database object, which closes the SQLite
   --  handle when it is finalized.
   type Database_Owner is access Sparrow.Sqlite.Database;

   --  @field Handle Open database, or null when closed.
   --  @field Writable The connection was opened for writing.
   type Connection is limited new Ada.Finalization.Limited_Controlled and Database and Bounded_Reader
     and Timestamp_Reader and Window_Reader with record
      Handle : Database_Owner;
      Writable : Boolean := False;
   end record;

   --  Closes the connection like `Close`; SQLite rolls back a transaction
   --  that is still open. `Open` and `With_Read_Snapshot` rely on this when
   --  an exception propagates, and `Import_Dataset` when its explicit
   --  `ROLLBACK` fails.
   --  @param DB Connection being finalized.
   overriding procedure Finalize (DB : in out Connection);
end Market.Storage.SQLite;

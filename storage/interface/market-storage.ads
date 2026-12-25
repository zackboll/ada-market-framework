--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Interfaces;
with Market.Bars;
with Market.Fixtures;

package Market.Storage is
   --  Backend-independent contract for storing validated bars together with
   --  the provenance of the datasets they came from, and for reading them
   --  back. It declares the series identity, the records exchanged with a
   --  store, the exceptions, and four limited interfaces:
   --
   --  - `Database`: open and close a store, import a verified dataset, list
   --    series and symbols, query bars, and report statistics and
   --    provenance.
   --  - `Bounded_Reader`: an optional, separate read interface whose
   --    operations return at most `Limit` ordered results and resume after
   --    an exclusive cursor.
   --  - `Timestamp_Reader`: an optional interface that streams the stored
   --    timestamps of a series without reading prices.
   --  - `Window_Reader`: an optional interface that describes a series and at
   --    most `Limit` of its bars, the latest or those next to a timestamp,
   --    without reading prices.
   --
   --  The package stores nothing itself; its only operations are the
   --  validators `Validate` and `Validate_Range`. The SQLite backend,
   --  `Market.Storage.SQLite.Connection` in the `market_storage` project,
   --  implements all four interfaces (see `docs/storage.md`). These comments
   --  state what the interfaces require of every backend; statements marked
   --  "SQLite" describe that backend only.
   --
   --  Operations with a `Visit` callback share these rules:
   --
   --  - `Visit` runs synchronously, once per result, before the operation
   --    returns. An empty result calls it zero times and is not an error.
   --  - An exception raised by `Visit` stops the iteration and propagates
   --    to the caller.
   --  - `Visit` must not call back into the same connection, and one
   --    connection must not be used by several tasks at once. Use separate
   --    connections for concurrent work.
   --
   --  Reads that take a `Key` select exactly one series, identified by all
   --  seven `Series` components; they never merge series that differ in any
   --  of them. A symbol alone is not a stable instrument identifier.
   --  Timestamps are canonical UTC text, `YYYY-MM-DDTHH:MM:SSZ`, and ranges
   --  include both ends.

   --  Variable-length text in the records exchanged with a store. Where a
   --  component allows it, empty text means "absent".
   subtype Text is Ada.Strings.Unbounded.Unbounded_String;
   --  Number of stored datasets, bars, series or symbols: a nonnegative
   --  64-bit integer.
   subtype Count is Interfaces.Integer_64 range 0 .. Interfaces.Integer_64'Last;

   --  Errors reported by storage operations. This one declaration names all
   --  six:
   --
   --  - `Invalid_Input`: an invalid argument or call, such as a series or
   --    range rejected by `Validate` or `Validate_Range`, or dataset
   --    metadata and rows that do not agree. SQLite also raises it for a
   --    connection that is not open, already open, or not open for writing.
   --  - `Unsafe_Path`: (SQLite) the database location breaks the private
   --    file policy in `docs/storage.md`, for example a symbolic link as the
   --    last path component or a location inside a Git checkout.
   --  - `Invalid_Database`: the file is not a supported database or holds
   --    invalid data (SQLite: another schema or version, an unsupported
   --    journal mode, an unrelated or corrupt file).
   --  - `Database_Failure`: any other failure of the store (SQLite: a missing
   --    database outside `Initialize` mode, SQLite older than 3.37, a
   --    required connection setting that cannot be enabled, or another
   --    SQLite error).
   --  - `Busy`: (SQLite) a lock was not acquired within the 250 ms busy
   --    timeout. The operation is not retried.
   --  - `Conflict`: an import contains a bar whose prices or volume differ
   --    from the stored bar of the same series and timestamp or, in SQLite,
   --    from an earlier row of the same import.
   --
   --  Messages from this package and the SQLite backend are short codes,
   --  such as `invalid_series`, and contain no paths or data.
   Invalid_Input, Unsafe_Path, Invalid_Database, Database_Failure, Busy, Conflict : exception;

   --  How `Open` treats the store.
   type Open_Mode is (
      --  Open an existing store for reading only; `Import_Dataset` is
      --  refused.
      Read_Only,
      --  Open an existing store for reading and importing.
      Read_Write,
      --  Create the store if it does not exist, otherwise open and check the
      --  existing one; reading and importing are allowed.
      Initialize);
   --  Connection to one store, implemented by each backend (SQLite:
   --  `Market.Storage.SQLite.Connection`). The caller declares and owns the
   --  object; it cannot be copied. Call `Open` before any other operation
   --  and `Close` when done. Callbacks and tasking follow the package
   --  description. SQLite: each operation reads its own snapshot, and every
   --  operation other than `Open` and `Close` raises `Invalid_Input` on a
   --  connection that is not open.
   type Database is limited interface;
   --  Opens the store at Path in Mode. SQLite: Path must satisfy the
   --  private file policy; `Initialize` either reserves a new owner-only
   --  file and creates schema v1 in it or validates an existing database,
   --  while the other modes require an existing one. Every mode checks the
   --  schema, and an existing database is inspected read-only before a
   --  writer is opened. If opening fails, the connection is left closed.
   --  @param DB Connection to open; it must not be open already.
   --  @param Path Location of the store; for SQLite, a file path.
   --  @param Mode Whether to create the store, and whether to allow imports.
   --  @exception Invalid_Input (SQLite) DB is already open; it stays open.
   --  @exception Unsafe_Path (SQLite) Path breaks the private file policy.
   --  @exception Invalid_Database The file is not a supported database.
   --  @exception Database_Failure The store cannot be opened, for example
   --    (SQLite) a missing file in `Read_Only` or `Read_Write` mode.
   --  @exception Busy (SQLite) A lock was not acquired in time.
   procedure Open (DB : in out Database; Path : String; Mode : Open_Mode) is abstract;
   --  Closes the connection and releases its resources. SQLite: closing a
   --  closed connection does nothing, an uncommitted transaction is rolled
   --  back, and finalizing the object also closes it.
   --  @param DB Connection to close.
   procedure Close (DB : in out Database) is abstract;

   --  Identity of one bar series. Every component is part of the key;
   --  `Validate` checks them all.
   --  @field Timeframe Bar interval as the provider names it: 1 to 16 ASCII
   --    letters and digits, for example `1Day`.
   --  @field Currency Price currency: three uppercase ASCII letters, for
   --    example `USD`.
   --  @field Asof Symbol-mapping date of the request, `YYYY-MM-DD`. It is
   --    neither a bar time nor a retrieval time.
   type Series is record
      --  Data source of the bars.
      Provider   : Bars.Data_Source;
      --  Instrument symbol, under the `Market.Bars` symbol rules.
      Symbol     : Text;
      --  Feed of the bars: `IEX` or `SIP` with `Alpaca`, `Synthetic_Feed`
      --  with `Synthetic`.
      Feed       : Bars.Data_Feed;
      --  Price adjustment of the bars; every value is accepted.
      Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : Text;
   end record;

   --  Checks that Key is a well-formed series identity: a valid symbol
   --  (`Market.Bars.Validate_Symbol`); `Alpaca` with feed `IEX` or `SIP`,
   --  or `Synthetic` with `Synthetic_Feed`; a timeframe of 1 to 16 ASCII
   --  letters and digits; a currency of three uppercase ASCII letters; and
   --  an `Asof` that is a valid date in `YYYY-MM-DD` form. The adjustment is
   --  not checked, and no store is consulted.
   --  @param Key Series identity to check.
   --  @exception Invalid_Input A check fails (message `invalid_series`).
   procedure Validate (Key : Series);
   --  Checks a range of bar timestamps: both bounds are canonical UTC
   --  timestamps (`Market.Bars.Validate_Timestamp`), and Start_At is not
   --  later than End_At. Equal bounds select one instant.
   --  @param Start_At First timestamp of the range, inclusive.
   --  @param End_At Last timestamp of the range, inclusive.
   --  @exception Invalid_Input A bound is invalid or Start_At is later than
   --    End_At (message `invalid_timestamp_range`).
   procedure Validate_Range (Start_At, End_At : String);

   --  Optional capability for streaming label coverage without decoding
   --  prices. Implementations need not derive from Database. Serialize
   --  access and do not reenter the reader from the visitor.
   type Timestamp_Reader is limited interface;

   --  Visits distinct labels in increasing order, stopping at Limit or EOF.
   --  @param DB Open reader, borrowed for this call.
   --  @param Key Full series identity.
   --  @param Start_At Inclusive canonical UTC lower bound.
   --  @param End_At Inclusive canonical UTC upper bound.
   --  @param Limit Maximum rows to read.
   --  @param Visit Synchronous callback; Stamp is borrowed canonical UTC.
   --  Callback exceptions propagate and stop iteration.
   --  @exception Invalid_Input Invalid key or range.
   --  @exception Invalid_Database A stored timestamp is not canonical.
   procedure Query_Timestamps
     (DB : Timestamp_Reader; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Stamp : String)) is abstract;

   --  Number and extent of the bars of one series in a range. The default
   --  value describes no bars.
   --  @field First_Timestamp Earliest timestamp counted; empty when `Rows`
   --    is 0.
   --  @field Last_Timestamp Latest timestamp counted; empty when `Rows` is
   --    0.
   type Bar_Statistics is record
      --  Number of bars counted.
      Rows : Count := 0;
      First_Timestamp, Last_Timestamp : Text;
   end record;

   --  Result of `Availability`: statistics for a whole series and a
   --  suggested recent range of whole UTC days.
   --  @field Suggested_Start First second of the suggested range's first
   --    day, `YYYY-MM-DDT00:00:00Z`; empty when no range fits.
   --  @field Suggested_End Last second of the last stored day,
   --    `YYYY-MM-DDT23:59:59Z`; empty exactly when `Suggested_Start` is.
   type Series_Availability is record
      --  Number, first and last timestamp of all bars of the series.
      Stored : Bar_Statistics;
      Suggested_Start, Suggested_End : Text;
   end record;

   --  Optional bounded read interface, separate from `Database`; a backend
   --  may implement either or both (SQLite implements both). Each operation
   --  visits at most `Limit` results in ascending bytewise (ASCII) key
   --  order, bars in timestamp order, all from one statement snapshot.
   --  Asking for one more result than needed detects whether more exist,
   --  without a count. The limit bounds the results, not the work: a read
   --  may scan many stored entries. Callbacks follow the package
   --  description.
   type Bounded_Reader is limited interface;
   --  Visits the distinct stored symbols that sort after After, in
   --  ascending order, at most Limit of them.
   --  @param DB Reader to use.
   --  @param After Exclusive cursor: the last symbol already seen, or empty
   --    to start at the beginning. It need not be stored. SQLite: a
   --    nonempty value must be a valid symbol.
   --  @param Limit Maximum number of symbols visited.
   --  @param Visit Called once per symbol.
   --  @exception Invalid_Bar (SQLite; `Market.Bars.Invalid_Bar`) After is
   --    nonempty and not a valid symbol.
   procedure List_Symbols
     (DB : Bounded_Reader; After : String; Limit : Positive;
      Visit : not null access procedure (Symbol : String)) is abstract;
   --  Visits the distinct stored series of Symbol that sort after the
   --  After cursor, in ascending key order, at most Limit of them. SQLite
   --  orders by the text forms of provider, feed, adjustment, timeframe,
   --  currency and asof, in that order.
   --  @param DB Reader to use.
   --  @param Symbol Symbol whose series are listed.
   --  @param After Exclusive cursor: null to start at the beginning, or the
   --    last series already seen. It need not be stored, but it must be a
   --    valid identity (`Validate`) with this Symbol.
   --  @param Limit Maximum number of series visited.
   --  @param Visit Called once per series.
   --  @exception Invalid_Input After is invalid or names another symbol.
   --  @exception Invalid_Bar (SQLite; `Market.Bars.Invalid_Bar`) Symbol is
   --    not a valid symbol.
   procedure List_Series
     (DB : Bounded_Reader; Symbol : String; After : access constant Series;
      Limit : Positive; Visit : not null access procedure (Item : Series)) is abstract;
   --  Visits the bars of Key in Start_At .. End_At in ascending timestamp
   --  order, at most Limit of them: the first Limit bars that the
   --  `Database` operation `Query` selects for the same arguments.
   --  @param DB Reader to use.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @param Limit Maximum number of bars visited.
   --  @param Visit Called once per bar.
   --  @exception Invalid_Input Key or the range is invalid (`Validate`,
   --    `Validate_Range`).
   procedure Query
     (DB : Bounded_Reader; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : Bars.Bar)) is abstract;

   --  Reports exact statistics for the whole series and suggests a recent
   --  range: whole UTC days ending on the last stored day, starting as early
   --  as possible while the range holds at most Limit bars. Both parts come
   --  from one read snapshot. Counting may scan every stored bar of the
   --  series. SQLite reads no prices.
   --  @param DB Reader to use.
   --  @param Key Full series identity.
   --  @param Limit Maximum number of bars in the suggested range.
   --  @return `Stored` describes the entire series, unlike `Statistics`,
   --    which takes a range. The suggested bounds are empty when the series
   --    is empty or its last day alone holds more than Limit bars.
   --  @exception Invalid_Input Key is invalid.
   function Availability (DB : Bounded_Reader; Key : Series; Limit : Positive)
      return Series_Availability is abstract;

   --  Which bars of a series `Window` selects, relative to a label.
   type Window_Position is (
      --  The last bars of the series; no label is used.
      Latest_Bars,
      --  The bars nearest to the label among those strictly earlier.
      Bars_Before,
      --  The bars nearest to the label among those strictly later.
      Bars_After);

   --  Result of `Window`: two descriptions from one read snapshot.
   type Series_Window is record
      --  Number, first and last timestamp of all bars of the series.
      Stored : Bar_Statistics;
      --  Number, first and last timestamp of the selected bars; the default
      --  value when no bar lies on the requested side of the label. The two
      --  timestamps are an inclusive range for `Query` that holds exactly
      --  these bars in this snapshot.
      Selected : Bar_Statistics;
   end record;

   --  Optional capability for paging through a series by observation count
   --  instead of whole days, so that a day with more bars than the limit is
   --  still reachable. Implementations need not derive from `Database`.
   --  Serialize access to one reader.
   type Window_Reader is limited interface;

   --  Describes the whole series and at most Limit neighbouring bars next to
   --  a label. No bars are returned and no prices are read. Counting may
   --  scan every stored bar of the series, but not into memory. Every
   --  selected timestamp is checked to be canonical. A caller that expects
   --  more of a timeframe, such as whole minutes, checks it in Visit, which
   --  sees the same snapshot as the result.
   --  @param DB Reader to use.
   --  @param Key Full series identity.
   --  @param Limit Maximum number of bars selected.
   --  @param Position Side of Label to select from, or `Latest_Bars`.
   --  @param Label Exclusive canonical UTC timestamp for `Bars_Before` and
   --    `Bars_After`; it need not be stored. Must be empty for `Latest_Bars`.
   --  @param Visit Synchronous callback, once per selected bar in no
   --    particular order; Stamp is its borrowed canonical UTC timestamp.
   --    Null for no calls. A callback exception propagates, and there is no
   --    result.
   --  @return The whole series and the selected bars.
   --  @exception Invalid_Input Key is invalid, or Label is not a canonical
   --    timestamp or not empty as Position requires.
   --  @exception Invalid_Database A selected stored timestamp, or the first
   --    or last of the series, is not canonical.
   function Window
     (DB : Window_Reader; Key : Series; Limit : Positive;
      Position : Window_Position := Latest_Bars; Label : String := "";
      Visit : access procedure (Stamp : String) := null) return Series_Window is abstract;

   --  Store-wide counts returned by `Summary`.
   --  @field Datasets Number of imported datasets (distinct manifest
   --    digests).
   --  @field Rows Number of stored bars; a bar imported by several datasets
   --    counts once.
   --  @field Series_Count Number of distinct series identities.
   --  @field Symbols Number of distinct symbols.
   type Database_Summary is record
      Datasets, Rows, Series_Count, Symbols : Count;
   end record;

   --  Description of one acquired dataset, passed to `Import_Dataset` and
   --  returned by `Provenance`. Adapters fill it from a validated source,
   --  such as an Alpaca run archive or a normalized export.
   --  @field Run_ID Collector run identifier; short run IDs are not unique.
   --    SQLite: 1 to 256 characters.
   --  @field Parser Name of the parser or format that produced `Manifest`.
   --    SQLite: 1 to 256 characters.
   --  @field Build Collector build that acquired the data. SQLite: 1 to 256
   --    characters.
   --  @field Started_At Canonical UTC time at which the acquisition
   --    started.
   --  @field Retrieved_At Canonical UTC time at which the data was
   --    retrieved; SQLite requires it to be no earlier than `Started_At`.
   --    It is not the time a bar became available.
   --  @field Pages Number of provider response pages received.
   --  @field Rows Number of bars in the dataset. SQLite: `Import_Dataset`
   --    requires exactly this many rows.
   type Dataset_Metadata is record
      --  Data source of every bar in the dataset.
      Provider : Bars.Data_Source;
      Run_ID, Parser, Build : Text;
      --  Version of the format of `Manifest`.
      Schema_Version : Positive;
      Started_At, Retrieved_At : Text;
      Pages, Rows : Positive;
      --  Exact adapter provenance document bytes, hashed for dataset identity.
      --  Original archive adapters retain the original manifest; normalized
      --  export uses its own identified format, not an archive manifest.
      --  Adapters must validate provenance and rows before Import_Dataset.
      --  SQLite: 1 byte to 1 MiB.
      Manifest : Text;
   end record;

   --  One dataset associated with a stored bar, as visited by `Provenance`.
   type Dataset_Provenance is record
      --  Dataset identity: the SHA-256 of `Metadata.Manifest` as 64
      --  hexadecimal digits (lowercase in SQLite).
      SHA256 : String (1 .. 64);
      --  Metadata stored at import, including the exact manifest.
      Metadata : Dataset_Metadata;
   end record;

   --  Outcome of `Import_Dataset`.
   type Import_Disposition is (
      --  The dataset was new; it and its bars are now stored.
      Imported,
      --  A dataset with the same manifest digest was already stored;
      --  nothing changed.
      Already_Imported);
   --  Result of `Import_Dataset`.
   type Import_Result is record
      --  Whether the dataset was new.
      Disposition : Import_Disposition;
      --  Number of bars that were not stored before: 0 for
      --  `Already_Imported`, and also 0 for `Imported` when every bar was
      --  already stored by another dataset.
      New_Bars : Count;
   end record;

   --  Stores a verified dataset and its bars as one atomic change: either
   --  all of it is stored or none of it. The dataset's identity is the
   --  SHA-256 of `Metadata.Manifest`; if that digest is already stored,
   --  nothing is written and the rows are not compared. Otherwise bars
   --  identical to stored ones are reused, new bars are added, and every
   --  bar is associated with the dataset. A bar whose prices or volume
   --  differ from the stored bar of the same series and timestamp raises
   --  `Conflict` and rolls back the whole import; nothing is replaced.
   --
   --  The caller must pass rows from a verified dataset (use an adapter
   --  first) that have unique (symbol, timestamp) pairs and agree with
   --  `Metadata.Provider`, Feed and Adjustment. SQLite rejects rows whose
   --  source, feed or adjustment differ, but does not verify the dataset.
   --
   --  SQLite: requires a connection opened for writing; validates the
   --  series identity and metadata before writing; runs in one `BEGIN
   --  IMMEDIATE` transaction with `synchronous=FULL`.
   --  @param DB Connection opened for writing.
   --  @param Metadata Description of the dataset; its `Manifest` determines
   --    the identity.
   --  @param Feed Feed of every row.
   --  @param Adjustment Price adjustment of every row.
   --  @param Timeframe Timeframe of the series of every row (see `Series`).
   --  @param Currency Currency of the series of every row.
   --  @param Asof Symbol-mapping date of the series of every row.
   --  @param Rows Validated bars; each row's symbol selects its series.
   --  @return The disposition and the number of bars not stored before.
   --  @exception Invalid_Input The series identity or metadata is invalid,
   --    or (SQLite) a row's source, feed or adjustment differs or DB is not
   --    open for writing.
   --  @exception Conflict A row differs from a stored bar or, in SQLite,
   --    from an earlier row; nothing was stored.
   --  @exception Database_Failure (SQLite) The store fails, or Rows repeats
   --    an identical bar.
   --  @exception Busy (SQLite) The write lock was not acquired in time.
   function Import_Dataset
     (DB : in out Database; Metadata : Dataset_Metadata;
      Feed : Bars.Data_Feed; Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : String; Rows : Fixtures.Bar_Vectors.Vector)
      return Import_Result is abstract;

   --  Visits every stored series identity once. The interface does not fix
   --  the order; SQLite visits them in ascending key order.
   --  @param DB Open connection.
   --  @param Visit Called once per series.
   --  @exception Invalid_Database A stored series identity is invalid.
   procedure List_Series
     (DB : Database; Visit : not null access procedure (Item : Series)) is abstract;
   --  Visits every distinct stored symbol once. The interface does not fix
   --  the order; SQLite visits them in ascending order.
   --  @param DB Open connection.
   --  @param Visit Called once per symbol.
   procedure List_Symbols
     (DB : Database; Visit : not null access procedure (Symbol : String)) is abstract;
   --  Counts the datasets, bars, series and symbols in the store.
   --  @param DB Open connection.
   --  @return Store-wide counts; all zero for an empty store.
   function Summary (DB : Database) return Database_Summary is abstract;

   --  Visits the bars of exactly one series whose timestamps lie in
   --  Start_At .. End_At, both inclusive. The interface does not fix the
   --  order; SQLite visits them in ascending timestamp order and rebuilds
   --  each bar through `Market.Bars.Create`, so its symbol, source, feed and
   --  adjustment are those of Key.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @param Visit Called once per bar.
   --  @exception Invalid_Input Key or the range is invalid (`Validate`,
   --    `Validate_Range`).
   --  @exception Invalid_Database A stored bar is invalid.
   procedure Query
     (DB : Database; Key : Series; Start_At, End_At : String;
      Visit : not null access procedure (Item : Bars.Bar)) is abstract;
   --  Counts the bars that `Query` selects for the same arguments.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Start_At First timestamp, inclusive.
   --  @param End_At Last timestamp, inclusive.
   --  @return The number of bars and their first and last timestamps;
   --    `Rows` is 0 and the timestamps are empty when no bar matches.
   --  @exception Invalid_Input Key or the range is invalid.
   function Statistics (DB : Database; Key : Series; Start_At, End_At : String)
      return Bar_Statistics is abstract;
   --  Visits every dataset associated with the bar of Key at Timestamp,
   --  with its exact stored manifest. Nothing is visited when no such bar is
   --  stored. SQLite visits the datasets in ascending digest order.
   --  @param DB Open connection.
   --  @param Key Full series identity.
   --  @param Timestamp Exact timestamp of the bar.
   --  @param Visit Called once per dataset.
   --  @exception Invalid_Input Key or Timestamp is invalid.
   procedure Provenance
     (DB : Database; Key : Series; Timestamp : String;
      Visit : not null access procedure (Item : Dataset_Provenance)) is abstract;
end Market.Storage;
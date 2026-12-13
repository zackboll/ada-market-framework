--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Schema is
   --  Schema version 1 of the SQLite backend: the exact `CREATE` statements
   --  and the column lists that queries share. `Open` creates a new
   --  database with exactly these statements and accepts an existing one
   --  only if its `application_id`, `user_version`, journal mode and the
   --  text of every schema object match exactly. Any edit to a statement,
   --  even whitespace, therefore makes existing databases unsupported: a
   --  schema change needs a new `Version` and an explicit migration.
   --
   --  The `CHECK` constraints repeat the `Market.Bars` and dataset rules so
   --  that the database itself rejects rows another writer could insert.
   --  `UNIQUE` on the series and timestamp lets an import find a bar that
   --  is already stored and compare it instead of adding a duplicate.

   --  `PRAGMA application_id` of a market database (the bytes `MKTS`).
   --  `Open` writes the same value as a literal when it creates a
   --  database; the validation inside that transaction would reject a
   --  mismatch.
   Application_ID : constant := 16#4D_4B_54_53#; --  MKTS

   --  `PRAGMA user_version` of this schema.
   Version : constant := 1;

   --  Columns that identify a series, in key order.
   Series_Fields : constant String := "provider,symbol,feed,adjustment,timeframe,currency,asof";
   --  Matches one series, with parameters ?1 to ?7 in the order of
   --  `Series_Fields`.
   Series_Predicate : constant String :=
     "provider=?1 AND symbol=?2 AND feed=?3 AND adjustment=?4 AND timeframe=?5 AND currency=?6 AND asof=?7";
   --  Columns of the `datasets` table, in insertion order.
   Dataset_Fields : constant String :=
     "digest,provider,run_id,parser,build,manifest_schema,started_at,retrieved_at,page_count,row_count,manifest";
   --  `Exact.Maximum` as SQL text, for the range checks.
   Max_Value : constant String := "999999999999999999";

   --  One row per imported dataset, keyed by the SHA-256 digest of its
   --  manifest, which is stored (at most 1 MiB) as provenance.
   Datasets : aliased constant String :=
     "CREATE TABLE datasets(" &
     "digest TEXT PRIMARY KEY CHECK(length(digest)=64 AND digest NOT GLOB '*[^0-9a-f]*')," &
     "provider TEXT NOT NULL CHECK(length(provider)>0)," &
     "run_id TEXT NOT NULL CHECK(length(run_id)>0)," &
     "parser TEXT NOT NULL CHECK(length(parser)>0),build TEXT NOT NULL CHECK(length(build)>0)," &
     "manifest_schema INTEGER NOT NULL CHECK(manifest_schema>0)," &
     "started_at TEXT NOT NULL CHECK(length(started_at)=20)," &
     "retrieved_at TEXT NOT NULL CHECK(length(retrieved_at)=20 AND retrieved_at>=started_at)," &
     "page_count INTEGER NOT NULL CHECK(page_count>0),row_count INTEGER NOT NULL CHECK(row_count>0)," &
     "manifest BLOB NOT NULL CHECK(length(manifest) BETWEEN 1 AND 1048576)) STRICT";
   --  One row per distinct observation (series and timestamp); prices
   --  and volume are `Exact` coefficients.
   Observations : aliased constant String :=
     "CREATE TABLE bars(" &
     "id INTEGER PRIMARY KEY,provider TEXT NOT NULL, symbol TEXT NOT NULL CHECK(length(symbol) BETWEEN 1 AND 32)," &
     "feed TEXT NOT NULL,adjustment TEXT NOT NULL CHECK(adjustment IN ('raw','split','dividend','all'))," &
     "timeframe TEXT NOT NULL CHECK(length(timeframe) BETWEEN 1 AND 16)," &
     "currency TEXT NOT NULL CHECK(currency GLOB '[A-Z][A-Z][A-Z]')," &
     "asof TEXT NOT NULL CHECK(length(asof)=10),timestamp TEXT NOT NULL CHECK(length(timestamp)=20)," &
     "open INTEGER NOT NULL CHECK(open BETWEEN 1 AND " & Max_Value & ")," &
     "high INTEGER NOT NULL CHECK(high BETWEEN 1 AND " & Max_Value & ")," &
     "low INTEGER NOT NULL CHECK(low BETWEEN 1 AND " & Max_Value & ")," &
     "close INTEGER NOT NULL CHECK(close BETWEEN 1 AND " & Max_Value & ")," &
     "volume INTEGER NOT NULL CHECK(volume BETWEEN 0 AND " & Max_Value & ")," &
     "CHECK(low<=high AND open BETWEEN low AND high AND close BETWEEN low AND high)," &
     "CHECK((provider='alpaca' AND feed IN ('sip','iex')) OR (provider='synthetic' AND feed='synthetic'))," &
     "UNIQUE(" & Series_Fields & ",timestamp)) STRICT";
   --  Which datasets contained which bars; a bar shared by several
   --  datasets is stored once.
   Associations : aliased constant String :=
     "CREATE TABLE dataset_bars(" &
     "digest TEXT NOT NULL REFERENCES datasets(digest)," &
     "bar_id INTEGER NOT NULL REFERENCES bars(id)," &
     "PRIMARY KEY(digest,bar_id)) STRICT, WITHOUT ROWID";
   --  Finds the datasets of a bar.
   By_Bar : aliased constant String := "CREATE INDEX dataset_bars_by_bar ON dataset_bars(bar_id,digest)";
   --  Finds the bars of a symbol.
   By_Symbol : aliased constant String := "CREATE INDEX bars_by_symbol ON bars(symbol)";

   --  Reference to one statement.
   type SQL_Text is access constant String;

   --  Every schema object, in creation order; validation expects each
   --  exactly once and nothing else.
   Objects : constant array (Positive range <>) of SQL_Text :=
     [Datasets'Access, Observations'Access, Associations'Access, By_Bar'Access, By_Symbol'Access];
end Market.Storage.SQLite.Schema;
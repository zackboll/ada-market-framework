--  SPDX-License-Identifier: Apache-2.0

private package Market.Storage.SQLite.Schema is
   Application_ID : constant := 16#4D_4B_54_53#; --  MKTS
   Version : constant := 1;

   Series_Fields : constant String := "provider,symbol,feed,adjustment,timeframe,currency,asof";
   Series_Predicate : constant String :=
     "provider=?1 AND symbol=?2 AND feed=?3 AND adjustment=?4 AND timeframe=?5 AND currency=?6 AND asof=?7";
   Dataset_Fields : constant String :=
     "digest,provider,run_id,parser,build,manifest_schema,started_at,retrieved_at,page_count,row_count,manifest";
   Max_Value : constant String := "999999999999999999";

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
   Associations : aliased constant String :=
     "CREATE TABLE dataset_bars(" &
     "digest TEXT NOT NULL REFERENCES datasets(digest)," &
     "bar_id INTEGER NOT NULL REFERENCES bars(id)," &
     "PRIMARY KEY(digest,bar_id)) STRICT, WITHOUT ROWID";
   By_Bar : aliased constant String := "CREATE INDEX dataset_bars_by_bar ON dataset_bars(bar_id,digest)";
   By_Symbol : aliased constant String := "CREATE INDEX bars_by_symbol ON bars(symbol)";

   type SQL_Text is access constant String;
   Objects : constant array (Positive range <>) of SQL_Text :=
     [Datasets'Access, Observations'Access, Associations'Access, By_Bar'Access, By_Symbol'Access];
end Market.Storage.SQLite.Schema;
--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Interfaces;
with Market.Bars;
with Market.Fixtures;

package Market.Storage is
   subtype Text is Ada.Strings.Unbounded.Unbounded_String;
   subtype Count is Interfaces.Integer_64 range 0 .. Interfaces.Integer_64'Last;

   Invalid_Input, Unsafe_Path, Invalid_Database, Database_Failure, Busy, Conflict : exception;

   type Open_Mode is (Read_Only, Read_Write, Initialize);
   type Database is limited interface;
   procedure Open (DB : in out Database; Path : String; Mode : Open_Mode) is abstract;
   procedure Close (DB : in out Database) is abstract;

   type Series is record
      Provider   : Bars.Data_Source;
      Symbol     : Text;
      Feed       : Bars.Data_Feed;
      Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : Text;
   end record;

   procedure Validate (Key : Series);
   procedure Validate_Range (Start_At, End_At : String);

   type Bar_Statistics is record
      Rows : Count := 0;
      First_Timestamp, Last_Timestamp : Text; --  Empty if Rows = 0
   end record;

   type Series_Availability is record
      Stored : Bar_Statistics;
      Suggested_Start, Suggested_End : Text; --  Both empty if no range fits.
   end record;

   --  Optional bounded read capability, independent of the write interface.
   --  Each operation visits at most Limit results, in binary/ASCII key order
   --  (timestamp order for bars), from one statement snapshot. A caller can
   --  request one extra row to detect continuation/overflow without a count.
   --  Same synchronous, non-reentrant callback contract as Database below.
   type Bounded_Reader is limited interface;
   procedure List_Symbols
     (DB : Bounded_Reader; After : String; Limit : Positive;
      Visit : not null access procedure (Symbol : String)) is abstract;
   --  An empty After starts at the beginning. Series After, when supplied,
   --  must be a complete, valid identity for Symbol. Cursors are exclusive
   --  boundaries and need not still exist.
   procedure List_Series
     (DB : Bounded_Reader; Symbol : String; After : access constant Series;
      Limit : Positive; Visit : not null access procedure (Item : Series)) is abstract;
   procedure Query
     (DB : Bounded_Reader; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : Bars.Bar)) is abstract;

   --  Exact full-key statistics and a recent inclusive range of whole UTC
   --  dates ending on the last stored day, with at most Limit observations.
   --  One read snapshot. Counting may scan the full selected index range.
   function Availability (DB : Bounded_Reader; Key : Series; Limit : Positive)
      return Series_Availability is abstract;

   type Database_Summary is record
      Datasets, Rows, Series_Count, Symbols : Count;
   end record;

   type Dataset_Metadata is record
      Provider : Bars.Data_Source;
      Run_ID, Parser, Build : Text;
      Schema_Version : Positive;
      Started_At, Retrieved_At : Text;
      Pages, Rows : Positive;
      --  Exact adapter provenance document bytes, hashed for dataset identity.
      --  Original archive adapters retain the original manifest; normalized
      --  export uses its own identified format, not an archive manifest.
      --  Adapters must validate provenance and rows before Import_Dataset.
      Manifest : Text;
   end record;

   type Dataset_Provenance is record
      SHA256 : String (1 .. 64);
      Metadata : Dataset_Metadata;
   end record;

   type Import_Disposition is (Imported, Already_Imported);
   type Import_Result is record
      Disposition : Import_Disposition;
      New_Bars : Count;
   end record;

   --  Backends must make the whole import atomic. Observations must come from
   --  a verified dataset, have unique (symbol, timestamp) pairs and agree
   --  with the provider, feed and adjustment. A conflict rolls back the run.
   function Import_Dataset
     (DB : in out Database; Metadata : Dataset_Metadata;
      Feed : Bars.Data_Feed; Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : String; Rows : Fixtures.Bar_Vectors.Vector)
      return Import_Result is abstract;

   --  Callbacks run synchronously, one item at a time. Do not use the same
   --  connection concurrently or reenter it from a callback. An exception
   --  from a callback stops iteration and propagates to the caller.
   procedure List_Series
     (DB : Database; Visit : not null access procedure (Item : Series)) is abstract;
   procedure List_Symbols
     (DB : Database; Visit : not null access procedure (Symbol : String)) is abstract;
   function Summary (DB : Database) return Database_Summary is abstract;

   --  Both ends are inclusive canonical UTC timestamps. Series selection is
   --  explicit. An empty result invokes no callbacks and is not an error.
   procedure Query
     (DB : Database; Key : Series; Start_At, End_At : String;
      Visit : not null access procedure (Item : Bars.Bar)) is abstract;
   function Statistics (DB : Database; Key : Series; Start_At, End_At : String)
      return Bar_Statistics is abstract;
   procedure Provenance
     (DB : Database; Key : Series; Timestamp : String;
      Visit : not null access procedure (Item : Dataset_Provenance)) is abstract;
end Market.Storage;
--  SPDX-License-Identifier: Apache-2.0

private with Ada.Finalization;
private with Sparrow.Sqlite;

package Market.Storage.SQLite is
   type Connection is limited new Database and Bounded_Reader with private;

   --  Initialize reserves a new private file or validates an existing v1
   --  database. Other modes require a pre-existing database. All modes check
   --  the filesystem policy and the schema. Finalization also closes DB.
   overriding procedure Open (DB : in out Connection; Path : String; Mode : Open_Mode);
   overriding procedure Close (DB : in out Connection);

   --  Own one admitted read-only connection and one deferred read transaction
   --  for Work. All statements must finish inside Work. Use only the supplied
   --  bounded reader; do not retain it. Scope exit closes even on failure.
   procedure With_Read_Snapshot
     (Path : String; Work : not null access procedure (Reader : Bounded_Reader'Class));
   overriding function Import_Dataset
     (DB : in out Connection; Metadata : Dataset_Metadata;
      Feed : Bars.Data_Feed; Adjustment : Bars.Price_Adjustment;
      Timeframe, Currency, Asof : String; Rows : Fixtures.Bar_Vectors.Vector)
      return Import_Result;
   overriding procedure List_Series
     (DB : Connection; Visit : not null access procedure (Item : Series));
   overriding procedure List_Symbols
     (DB : Connection; Visit : not null access procedure (Symbol : String));
   overriding function Summary (DB : Connection) return Database_Summary;
   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String;
      Visit : not null access procedure (Item : Bars.Bar));
   overriding function Statistics (DB : Connection; Key : Series; Start_At, End_At : String)
      return Bar_Statistics;
   overriding procedure Provenance
     (DB : Connection; Key : Series; Timestamp : String;
      Visit : not null access procedure (Item : Dataset_Provenance));

   overriding procedure List_Symbols
     (DB : Connection; After : String; Limit : Positive;
      Visit : not null access procedure (Symbol : String));
   overriding procedure List_Series
     (DB : Connection; Symbol : String; After : access constant Series;
      Limit : Positive; Visit : not null access procedure (Item : Series));
   overriding procedure Query
     (DB : Connection; Key : Series; Start_At, End_At : String; Limit : Positive;
      Visit : not null access procedure (Item : Bars.Bar));
   overriding function Availability (DB : Connection; Key : Series; Limit : Positive)
      return Series_Availability;

private
   type Database_Owner is access Sparrow.Sqlite.Database;
   type Connection is limited new Ada.Finalization.Limited_Controlled and Database and Bounded_Reader with record
      Handle : Database_Owner;
      Writable : Boolean := False;
   end record;
   overriding procedure Finalize (DB : in out Connection);
end Market.Storage.SQLite;
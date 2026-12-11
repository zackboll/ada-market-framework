--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Market.Bars;

package Market.Fixtures is
   use type Market.Bars.Bar;

   package Bar_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type => Positive, Element_Type => Market.Bars.Bar);

   Invalid_Fixture : exception;

   type Summary is record
      Count           : Natural := 0;
      Symbol_Count    : Natural := 0;
      First_Timestamp : Ada.Strings.Unbounded.Unbounded_String;
      Last_Timestamp  : Ada.Strings.Unbounded.Unbounded_String;
      Source          : Market.Bars.Data_Source := Market.Bars.Synthetic;
      Feed            : Market.Bars.Data_Feed := Market.Bars.Synthetic_Feed;
      Adjustment      : Market.Bars.Price_Adjustment := Market.Bars.Raw;
   end record;

   --  A file has the exact Market.Bars.CSV_Header followed by one or more
   --  unquoted rows. Source/feed/adjustment must agree across every row.
   --  Timestamps must strictly increase within each symbol. Symbols may
   --  be interleaved; First/Last_Timestamp are the dataset-wide extrema.
   --  This validates ordering, not calendar completeness or market hours.
   --  File, schema and bar errors are reported as Invalid_Fixture with
   --  path and, for row errors, the line number.
   function Load (Path : String) return Bar_Vectors.Vector;
   function Inspect (Path : String) return Summary;

   --  In-memory canonical CSV (To_CSV rows, LF including the final newline).
   --  The caller bounds Content; rows and distinct symbols are also bounded
   --  before they are stored. Diagnostics do not include input bytes.
   procedure Parse
     (Content : String; Max_Rows, Max_Symbols : Positive;
      Rows : out Bar_Vectors.Vector; Result : out Summary);
end Market.Fixtures;

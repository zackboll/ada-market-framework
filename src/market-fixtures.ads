--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Market.Bars;

package Market.Fixtures is
   --  Reads, checks and summarizes small datasets of bars in the CSV format
   --  of `Market.Bars`: from a file (`Load`, `Inspect`) or from canonical
   --  text in memory (`Parse`).
   --
   --  A dataset is the line `Market.Bars.CSV_Header` followed by one or
   --  more rows, each accepted by `Market.Bars.Parse_CSV_Row`. All rows must
   --  have the same source, feed and adjustment. Within each symbol,
   --  timestamps must strictly increase, so a symbol cannot have two bars
   --  with the same timestamp. Rows of different symbols may be interleaved
   --  in any order.
   --
   --  These checks establish validity and per-symbol order only. They do
   --  not detect missing sessions or intervals, check market hours or a
   --  calendar, infer or compare timeframes, or compare timestamps across
   --  symbols.
   --
   --  Operations keep no state between calls. Every rejection raises
   --  `Invalid_Fixture`.

   use type Market.Bars.Bar;

   --  Vectors of bars indexed from 1, as returned by `Load` and filled by
   --  `Parse`. `Indefinite_Vectors` is needed because `Market.Bars.Bar` is
   --  an indefinite type. These operations keep the row order of the input;
   --  the vectors they deliver are new values owned by the caller, and
   --  copying a vector copies its bars.
   package Bar_Vectors is new Ada.Containers.Indefinite_Vectors
     (Index_Type => Positive, Element_Type => Market.Bars.Bar);

   --  Raised by `Load`, `Inspect` and `Parse` when they reject a dataset or
   --  cannot read it. For a rejected line the message is `path:line:
   --  reason`. The path is the file path, or `CSV` for `Parse`. The line is
   --  the 1-based physical line number: 0 for empty input and 1 for the
   --  header. Each operation describes its other message forms.
   Invalid_Fixture : exception;

   --  Totals, timestamp extent and common provenance of an accepted dataset,
   --  as returned by `Inspect` and `Parse`.
   --
   --  A default-initialized `Summary` describes no dataset: `Count` is 0 and
   --  the timestamps are empty. Its provenance defaults (`Synthetic`,
   --  `Synthetic_Feed`, `Raw`) are also the provenance of a real synthetic,
   --  unadjusted dataset, so test `Count > 0` to tell them apart.
   type Summary is record
      --  Number of bars, that is, rows after the header; at least 1 for an
      --  accepted dataset.
      Count           : Natural := 0;
      --  Number of distinct symbols; at least 1 for an accepted dataset.
      Symbol_Count    : Natural := 0;
      --  Earliest timestamp of any row, in `YYYY-MM-DDTHH:MM:SSZ` form. It
      --  need not be the timestamp of the first row.
      First_Timestamp : Ada.Strings.Unbounded.Unbounded_String;
      --  Latest timestamp of any row, in `YYYY-MM-DDTHH:MM:SSZ` form. It need
      --  not be the timestamp of the last row.
      Last_Timestamp  : Ada.Strings.Unbounded.Unbounded_String;
      --  Source of every row.
      Source          : Market.Bars.Data_Source := Market.Bars.Synthetic;
      --  Feed of every row.
      Feed            : Market.Bars.Data_Feed := Market.Bars.Synthetic_Feed;
      --  Price adjustment of every row.
      Adjustment      : Market.Bars.Price_Adjustment := Market.Bars.Raw;
   end record;

   --  Reads and checks the dataset file at Path and returns all of its bars.
   --
   --  The file is opened for reading with `Ada.Text_IO`; no path or
   --  permission policy is applied. Lines end with LF. One CR before the LF
   --  is removed, so CRLF files are accepted, and the last line needs no
   --  terminator. Rows go through `Market.Bars.Parse_CSV_Row`, so spaces
   --  around fields and non-canonical numbers such as `100.5` are accepted.
   --  `Ada.Text_IO` ignores one empty line at the end of the file; any other
   --  empty line is rejected. A byte order mark makes the header invalid.
   --
   --  The file is closed before the function returns or raises. Rows,
   --  symbols and line length are not limited, and every bar is kept in
   --  memory, so this is meant for small datasets.
   --  @param Path File name, as passed to `Ada.Text_IO.Open`.
   --  @return Every bar, in file order.
   --  @exception Invalid_Fixture The file is empty, its header is not
   --    `Market.Bars.CSV_Header`, it has no rows, a row is invalid, the
   --    provenance changes, or a symbol's timestamps do not strictly
   --    increase. The message is `path:line: reason`, and a row's reason
   --    is the `Market.Bars.Invalid_Bar` message, which can include input
   --    text. Any other exception raised during the call, such as the one
   --    for a missing file, becomes `Invalid_Fixture` with the message
   --    `path: original message`.
   function Load (Path : String) return Bar_Vectors.Vector;
   --  Reads and checks the dataset file at Path like `Load`, with the same
   --  file handling and rules, and returns its summary instead of its bars.
   --
   --  Bars are not kept: besides the current line, memory holds the last
   --  timestamp of each distinct symbol, so it grows with the number of
   --  symbols, not rows.
   --  @param Path File name, as passed to `Ada.Text_IO.Open`.
   --  @return The summary of the accepted dataset.
   --  @exception Invalid_Fixture As for `Load`, with the same messages.
   function Inspect (Path : String) return Summary;

   --  Checks canonical dataset text in memory within caller-chosen bounds,
   --  and returns its bars and summary.
   --
   --  The rules for a file apply, with stricter ones: every line, including
   --  the last, ends with one LF and contains no CR; no line is empty or
   --  longer than 256 characters; and every row equals `Market.Bars.To_CSV`
   --  of the bar it parses to. The line limit is checked before a row is
   --  parsed. It never rejects a canonical row, which has at most 182
   --  characters. `Invalid_Fixture` messages never include input text.
   --
   --  Parse is not transactional. It first clears Rows and resets Result to
   --  its default value, then appends each accepted row and updates Result.
   --  If it raises, Rows holds the rows accepted before the failure, and
   --  Result holds their partial summary with `Symbol_Count` still 0;
   --  discard both.
   --  @param Content Complete dataset text. Its length is not limited here,
   --    so the caller must bound it. It is not retained.
   --  @param Max_Rows Largest accepted number of rows after the header.
   --  @param Max_Symbols Largest accepted number of distinct symbols.
   --  @param Rows Receives every bar in input order; previous contents are
   --    discarded.
   --  @param Result Receives the summary of the accepted dataset.
   --  @exception Invalid_Fixture Content breaks a rule of the format, has
   --    more than Max_Rows rows or more than Max_Symbols symbols. The
   --    message is `CSV:line: reason` with a fixed reason, such as
   --    `invalid bar` for a row that `Market.Bars.Parse_CSV_Row` rejects.
   --    An unterminated, empty or too long line is reported as `invalid
   --    canonical CSV line`, without a position.
   procedure Parse
     (Content : String; Max_Rows, Max_Symbols : Positive;
      Rows : out Bar_Vectors.Vector; Result : out Summary);
end Market.Fixtures;

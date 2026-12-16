--  SPDX-License-Identifier: Apache-2.0

with Ada.Strings.Unbounded;
with Alpaca.Times;

package Alpaca.Requests is
   --  Request files: the JSON configuration of one collection, and the
   --  query strings built from it. A request file (see
   --  `examples/alpaca-request.json`) is a JSON object with exactly the
   --  members `schema_version`, `provider` (`alpaca`), `endpoint`
   --  (`Endpoint`), `request` and `bounds`. `request` has exactly
   --  `symbols`, `timeframe` (`1Day` in schema 1 or `1Min` in schema 2),
   --  `start`, `end`, `feed` (`sip`),
   --  `adjustment` (`raw`), `asof`, `currency` (`USD`), `sort` (`asc`) and
   --  `limit`; `bounds` has exactly the seven members described for
   --  `Limits`. Unknown fields and duplicate keys are rejected. The format has no credential
   --  fields.

   --  Supported historical stock-bar profiles. The version fixes the
   --  timeframe as well as the interpretation of its timestamps.
   type Bar_Timeframe is (
      --  Schema 1: Alpaca's exchange-local day label represented in UTC.
      One_Day,
      --  Schema 2: UTC label at the start of a whole-minute interval.
      One_Minute);

   --  A validated request; it also keeps the exact file text.
   type Request is private;
   --  Decodes and validates a request file. Besides the fixed values above:
   --  1 to 100 distinct symbols of 1 to 32 characters, an uppercase letter
   --  followed by uppercase letters, digits, `.` or `-`; `start` and `end`
   --  are RFC 3339 timestamps (`Alpaca.Times.Normalize`) with `start` not
   --  later; `asof` is a valid `YYYY-MM-DD` date; `limit` is 1 to 10,000.
   --  Minute boundaries must be whole-minute labels with representable
   --  interval ends. Both bounds are inclusive labels, not completion times.
   --  @param Text Complete file contents: 1 to `Max_Request_Bytes` bytes.
   --  @return The request, keeping Text as its provenance.
   --  @exception Error Text is not a valid request for its schema version.
   function Parse (Text : String) return Request;
   --  Reads a request file and decodes it with `Parse`.
   --  @param Path Request file path.
   --  @return The request.
   --  @exception Error The file cannot be read, is empty or larger than
   --  `Max_Request_Bytes`, or is not a valid request.
   function Load (Path : String) return Request;

   --  Inspects the admitted profile, not unvalidated request text.
   --  @param Config Validated request.
   --  @return Its typed timeframe.
   function Timeframe (Config : Request) return Bar_Timeframe;

   --  Maps a timeframe to the canonical provider and storage spelling.
   --  @param Profile Supported timeframe.
   --  @return `1Day` or `1Min`.
   function Timeframe_Image (Profile : Bar_Timeframe) return String;

   --  Maps a profile to its request and archive schema version.
   --  @param Profile Supported timeframe.
   --  @return 1 for One_Day, 2 for One_Minute.
   function Schema_Version (Profile : Bar_Timeframe) return Positive;

   --  Validates a request boundary or response label without shifting it.
   --  @param Profile Timeframe that governs the validation.
   --  @param Text RFC 3339 input as accepted by `Alpaca.Times.Normalize`.
   --  @return The label in canonical UTC.
   --  @exception Error Invalid timestamp, or a minute label not aligned to
   --  a whole minute or without a representable end.
   function Normalize_Label (Profile : Bar_Timeframe; Text : String) return Times.Timestamp;

   --  Enforces collection admission at the beginning of a run. Daily
   --  requests retain their existing behavior. Completion does not assert
   --  that the provider published a bar at that time.
   --  @param Config Validated request.
   --  @param Started Canonical UTC start time of the acquisition.
   --  @exception Error The last requested minute ends after Started.
   procedure Check_Completed (Config : Request; Started : Times.Timestamp);

   --  Per-run collection limits from a request's `bounds` member.
   --  @field Pages `max_pages`: most response pages, 1 to `Max_Pages`.
   --  @field Bars `max_bars`: most bars in the run, 1 to 10,000.
   --  @field Response_Bytes `max_response_bytes_per_page`: most bytes in one
   --  response body, 1 to `Max_Page_Bytes`.
   --  @field Attempts `max_attempts_per_page`: most attempts for one page,
   --  1 to 3.
   --  @field Timeout_Seconds `request_timeout_seconds`: limit of one
   --  attempt, 1 to 10.
   --  @field Run_Seconds `run_timeout_seconds`: limit of the whole run, 1 to
   --  120.
   type Limits is record
      Pages, Bars, Response_Bytes, Attempts, Timeout_Seconds, Run_Seconds : Positive;
      --  `min_request_interval_milliseconds`: least time between the starts
      --  of two attempts, 0 to 120,000.
      Interval_MS : Natural;
   end record;
   --  Largest request file, in bytes.
   Max_Request_Bytes : constant := 16_384;
   --  Most symbols in one request.
   Max_Symbols : constant := 100;
   --  Longest symbol, in characters.
   Max_Symbol_Length : constant := 32;
   --  Largest `max_pages` bound.
   Max_Pages : constant := 20;
   --  Largest `max_response_bytes_per_page` bound: 1 MiB.
   Max_Page_Bytes : constant := 1_048_576;
   --  The run limits of Config.
   --  @param Config Validated request.
   --  @return Its `bounds`.
   function Bounds (Config : Request) return Limits;
   --  The requested symbols, in file order.
   --  @param Config Validated request.
   --  @return One to `Max_Symbols` distinct symbols.
   function Symbols (Config : Request) return Strings.Vector;
   --  First instant of the request window.
   --  @param Config Validated request.
   --  @return `start`, normalized to UTC.
   function Start_At (Config : Request) return Times.Timestamp;
   --  Last instant of the request window, inclusive.
   --  @param Config Validated request.
   --  @return `end`, normalized to UTC.
   function End_At (Config : Request) return Times.Timestamp;
   --  Symbol-mapping date sent as `asof`.
   --  @param Config Validated request.
   --  @return The date, `YYYY-MM-DD`.
   function Mapping_Date (Config : Request) return String;
   --  Most bars in one response page, sent as `limit`.
   --  @param Config Validated request.
   --  @return 1 to 10,000.
   function Page_Limit (Config : Request) return Positive;
   --  The exact request file text, recorded in the run manifest.
   --  @param Config Validated request.
   --  @return The bytes that `Parse` received.
   function Provenance (Config : Request) return String;
   --  Query string for one page: the fixed parameters, the symbols joined
   --  with commas and the timestamps (as written for daily, UTC for minute), all
   --  percent-encoded outside `A-Z a-z 0-9 - _ . ~`.
   --  @param Config Validated request.
   --  @param Token Continuation token from the previous page, or empty for
   --  the first page; it is sent as `page_token`.
   --  @return The query, without the leading `?`.
   function Query (Config : Request; Token : String) return String;

private
   use Ada.Strings.Unbounded;
   --  Built only by `Parse` (or `Load`), which validates every field.
   --  @field Selected Symbols, in file order and without repeats.
   --  @field Profile Admitted timeframe, which determines the schema version.
   --  @field First Normalized `start`; not later than Last.
   --  @field Last Normalized `end`.
   --  @field Mapping The `asof` date (`YYYY-MM-DD`) of the symbol mapping.
   --  @field Caps Collection limits from the file's `bounds`.
   --  @field Limit Bars per page.
   --  @field Original The request file text, kept as provenance.
   --  @field Parameters Query string of the first page, without a page
   --    token.
   type Request is record
      Selected : Strings.Vector;
      Profile : Bar_Timeframe;
      First, Last : Times.Timestamp;
      Mapping : String (1 .. 10);
      Caps : Limits;
      Limit : Positive;
      Original, Parameters : Unbounded_String;
   end record;
end Alpaca.Requests;
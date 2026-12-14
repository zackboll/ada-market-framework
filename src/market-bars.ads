--  SPDX-License-Identifier: Apache-2.0

pragma Ada_2022;

with Ada.Strings.Unbounded;

package Market.Bars is
   --  Validated OHLCV bars, their exact decimal values and provenance, and
   --  the canonical one-line CSV form of a bar.
   --
   --  A `Bar` records the open, high, low and close prices and the traded
   --  volume of one interval of one symbol. It is labeled by a UTC timestamp
   --  and carries the provenance its producer reports: source, feed and
   --  price adjustment. `Create` and `Parse_CSV_Row` check every value of
   --  the bars they return.
   --
   --  This package validates, converts and formats values. It retrieves no
   --  data and adjusts no prices: `Data_Source`, `Data_Feed` and
   --  `Price_Adjustment` record what the producer of a bar states.
   --
   --  A bar does not record its interval length (timeframe), currency,
   --  trade count, volume-weighted average price or the time it became
   --  available. Its timestamp labels the interval; which instant of the
   --  interval it names is defined by the producer. Datasets record the
   --  timeframe and currency separately (for example `Market.Storage`).
   --
   --  Operations keep no state between calls. Callers that share one object
   --  between tasks must synchronize access to it.

   --  Price on an exact decimal grid of 0.00000001: eight fractional digits
   --  and 18 decimal digits in all, in the currency of the series, which a
   --  bar does not record.
   --
   --  Every multiple of 0.00000001 from -9_999_999_999.99999999 to
   --  9_999_999_999.99999999 is representable, including zero and negative
   --  values, but a bar accepts only positive prices (see `Create`).
   --  `Parse_CSV_Row` rejects text with more than eight fractional digits or
   --  a value outside this range instead of rounding or saturating it. Ada
   --  conversions from other numeric types to `Price` in client code
   --  truncate toward zero (Ada RM 4.6); this package performs none.
   type Price is delta 0.00000001 digits 18
     range -9_999_999_999.99999999 .. 9_999_999_999.99999999;
   --  Quantity traded during an interval, in the unit the source reports.
   --  It has the same exact grid of 0.00000001, so fractional quantities
   --  are kept exactly, and the same range as `Price`.
   --
   --  Negative values are representable, but a bar accepts only zero or
   --  more (see `Create`). `Parse_CSV_Row` rejects text with more than
   --  eight fractional digits or a value outside the range instead of
   --  rounding or saturating it.
   type Volume is delta 0.00000001 digits 18
     range -9_999_999_999.99999999 .. 9_999_999_999.99999999;

   --  Who produced a bar's values, as stated by the producer. `Create`
   --  requires a matching `Data_Feed`. `Image` and `Parse_Source` convert
   --  to and from the CSV text.
   type Data_Source is (
      --  Invented values, such as test fixtures and demonstrations; not
      --  market observations. Valid only with `Synthetic_Feed`. CSV text:
      --  `synthetic`.
      Synthetic,
      --  Values reported by the Alpaca market data API. Valid only with
      --  `IEX` or `SIP`. CSV text: `alpaca`.
      Alpaca);
   --  Market data feed that a bar's values came from, as stated by the
   --  producer. `Create` accepts only the pairs given for each literal.
   --  `Image` and `Parse_Feed` convert to and from the CSV text.
   type Data_Feed is (
      --  The feed of `Synthetic` data; it denotes no market feed. Valid only
      --  with `Synthetic`. CSV text: `synthetic`, the same text as the
      --  `Synthetic` source.
      Synthetic_Feed,
      --  Alpaca's `iex` feed, which Alpaca documents as Investors Exchange
      --  (IEX) data: one exchange, unlike `SIP`. Valid only with `Alpaca`.
      --  CSV text: `iex`.
      IEX,
      --  Alpaca's `sip` feed, which Alpaca documents as covering all US
      --  exchanges. Valid only with `Alpaca`. CSV text: `sip`.
      SIP);
   --  Corporate-action adjustment that the source states it applied before
   --  delivering a bar. This package never adjusts values, and `Create`
   --  accepts every adjustment with every source. Each literal corresponds
   --  to one value of Alpaca's `adjustment` request parameter; Alpaca's
   --  `spin-off` value has none. `Image` and `Parse_Adjustment` convert to
   --  and from the CSV text.
   type Price_Adjustment is (
      --  No adjustment (Alpaca: `raw`). CSV text: `raw`.
      Raw,
      --  Adjusted for stock splits; Alpaca adjusts price and volume for
      --  forward and reverse splits. CSV text: `split`.
      Split,
      --  Adjusted for dividends; Alpaca adjusts price for cash dividends.
      --  CSV text: `dividend`.
      Dividend,
      --  All adjustments the source applies; Alpaca documents `all` as
      --  split, dividend and spin-off adjustments. CSV text: `all`.
      All_Adjustments);

   --  Raised when text or values break a rule of this package: by
   --  `Validate_Symbol`, `Validate_Timestamp`, `Create`, `Parse_CSV_Row`,
   --  `Parse_Source`, `Parse_Feed` and `Parse_Adjustment`. The message
   --  describes one failed rule in English and, for an unsupported source,
   --  feed or adjustment, includes the rejected text.
   Invalid_Bar : exception;

   --  Header line of the bar CSV format, without a line terminator. It lists
   --  the ten fields in the order in which `Parse_CSV_Row` reads them and
   --  `To_CSV` writes them. `Market.Fixtures` requires it as the first line
   --  of a dataset.
   CSV_Header : constant String :=
     "symbol,timestamp,open,high,low,close,volume,source,feed,adjustment";

   --  One validated OHLCV bar: symbol, UTC timestamp label, open, high, low
   --  and close prices, traded volume, source, feed and adjustment. A bar
   --  returned by `Create` or `Parse_CSV_Row`, and every copy of one,
   --  satisfies the checks of `Create`.
   --
   --  The unknown discriminants forbid default initialization, so a bar is
   --  obtained from `Create`, from `Parse_CSV_Row` or by copying another bar.
   --  The representation is private and there are no modifying operations;
   --  a variable changes only by assignment of a whole bar. Assignment copies
   --  every field, including the symbol text, so copies are independent.
   --  Predefined `=` is true when all ten fields are equal.
   --
   --  The predefined stream attributes (`Bar'Read`, `Bar'Input`) are not
   --  validated: they can produce a bar that breaks these rules, and such a
   --  bar's `To_CSV` text is then rejected by `Parse_CSV_Row`. Do not use
   --  them to construct bars.
   type Bar (<>) is private;

   --  Checks that Text is a symbol that a bar accepts: 1 to 32 characters,
   --  the first an ASCII uppercase letter `A` to `Z` and the others
   --  uppercase letters, digits `0` to `9`, `.` or `-` (for example
   --  `BRK.B`). Lowercase letters, spaces and all other characters are
   --  rejected; nothing is trimmed or converted. The symbol is not checked
   --  against any exchange or provider listing.
   --  @param Text Candidate symbol.
   --  @exception Invalid_Bar Text breaks one of these rules.
   procedure Validate_Symbol (Text : String);
   --  Checks that Text is a canonical UTC timestamp `YYYY-MM-DDTHH:MM:SSZ`:
   --  exactly 20 characters with an uppercase `T` and `Z`, a date from
   --  0001-01-01 to 9999-12-31 in the proleptic Gregorian calendar (leap
   --  years every 4 years except centuries not divisible by 400), an hour
   --  from 00 to 23, and minutes and seconds from 00 to 59. Fractional
   --  seconds, a leap second 60, offsets such as `+00:00` and other
   --  separators are rejected.
   --
   --  Every field has a fixed width, so comparing two valid timestamps as
   --  strings orders them in time.
   --  @param Text Candidate timestamp; its index bounds may be any range.
   --  @exception Invalid_Bar Text breaks one of these rules.
   procedure Validate_Timestamp (Text : String);

   --  Returns a bar holding exactly the given values after checking them.
   --  The checks run in this order, and the first that fails raises
   --  `Invalid_Bar`: `Validate_Symbol (Symbol)`; `Validate_Timestamp
   --  (Timestamp)`; all four prices greater than zero; `Low <= High` with
   --  `Opening` and `Closing` both in `Low .. High`; `Trade_Volume >= 0.0`;
   --  and the source and feed pair (`Synthetic` with `Synthetic_Feed`, or
   --  `Alpaca` with `IEX` or `SIP`). `Adjustment` is not checked. No value is
   --  rounded, adjusted or otherwise changed.
   --  @param Symbol Instrument symbol (see `Validate_Symbol`); copied.
   --  @param Timestamp UTC label of the interval (see `Validate_Timestamp`);
   --    copied. Its index bounds may be any range.
   --  @param Opening Opening price of the interval.
   --  @param High Highest price of the interval.
   --  @param Low Lowest price of the interval.
   --  @param Closing Closing price of the interval.
   --  @param Trade_Volume Quantity traded during the interval.
   --  @param Source Producer of the values.
   --  @param Feed Feed the values came from.
   --  @param Adjustment Adjustment the source states it applied.
   --  @return The validated bar.
   --  @exception Invalid_Bar A check fails; the message describes it.
   function Create
     (Symbol        : String;
      Timestamp     : String;
      Opening       : Price;
      High          : Price;
      Low           : Price;
      Closing       : Price;
      Trade_Volume  : Volume;
      Source        : Data_Source;
      Feed          : Data_Feed;
      Adjustment    : Price_Adjustment) return Bar;

   --  Parses one row of the bar CSV format and validates it with `Create`.
   --  The format is a small, deliberately unquoted interchange format for
   --  normalized bars, not a parser for arbitrary or provider CSV.
   --
   --  The row has exactly ten fields in `CSV_Header` order, separated by
   --  commas; every comma separates fields, so no value can contain one.
   --  Double quotes, CR and LF are rejected anywhere in Line. Spaces around
   --  a field are ignored (tabs are not), and no field may be empty.
   --
   --  Prices and volume are unsigned decimals: one or more digits,
   --  optionally followed by `.` and one to eight digits. Leading zeros are
   --  accepted. Signs, exponents, digit separators, a leading or trailing
   --  `.` and more than eight fractional digits are rejected, so a number is
   --  either converted exactly or rejected, never rounded. Values above
   --  9_999_999_999.99999999 are rejected. Source, feed and adjustment must
   --  be the exact lowercase texts accepted by `Parse_Source`, `Parse_Feed`
   --  and `Parse_Adjustment`. The header line itself is rejected.
   --  @param Line One row without its line terminator.
   --  @return The bar. Its `To_CSV` text is the canonical form of Line and
   --    equals Line only if Line is already canonical.
   --  @exception Invalid_Bar Line breaks a format rule or a check of
   --    `Create`. When several fields are invalid, which one the message
   --    describes is not specified.
   function Parse_CSV_Row (Line : String) return Bar;
   --  Formats Item as the canonical row of the bar CSV format, without a
   --  line terminator: the fields in `CSV_Header` order without spaces; each
   --  price and the volume with exactly eight fractional digits, no sign and
   --  no leading zeros (for example `0.50000000` and `100.00000000`); then
   --  the `Image` texts of the source, feed and adjustment.
   --
   --  For every bar obtained from `Create` or `Parse_CSV_Row`,
   --  `Parse_CSV_Row (To_CSV (Item)) = Item`. The longest canonical row has
   --  182 characters.
   --  @param Item Bar to format.
   --  @return The canonical row.
   function To_CSV (Item : Bar) return String;

   --  Instrument symbol of a bar.
   --  @param Item Bar to read.
   --  @return The symbol as given to `Create`: 1 to 32 characters, indexed
   --    from 1.
   function Symbol (Item : Bar) return String;
   --  UTC label of a bar's interval.
   --  @param Item Bar to read.
   --  @return The timestamp in `YYYY-MM-DDTHH:MM:SSZ` form, indexed
   --    1 .. 20.
   function Timestamp (Item : Bar) return String;
   --  Opening price of a bar's interval.
   --  @param Item Bar to read.
   --  @return The opening price: positive, from `Low_Price` to `High_Price`.
   function Open_Price (Item : Bar) return Price;
   --  Highest price of a bar's interval.
   --  @param Item Bar to read.
   --  @return The high price: positive and at least every other price of
   --    the bar.
   function High_Price (Item : Bar) return Price;
   --  Lowest price of a bar's interval.
   --  @param Item Bar to read.
   --  @return The low price: positive and at most every other price of the
   --    bar.
   function Low_Price (Item : Bar) return Price;
   --  Closing price of a bar's interval.
   --  @param Item Bar to read.
   --  @return The closing price: positive, from `Low_Price` to `High_Price`.
   function Close_Price (Item : Bar) return Price;
   --  Quantity traded during a bar's interval.
   --  @param Item Bar to read.
   --  @return The volume: zero or more.
   function Trade_Volume (Item : Bar) return Volume;
   --  Stated producer of a bar's values.
   --  @param Item Bar to read.
   --  @return The source.
   function Source (Item : Bar) return Data_Source;
   --  Stated feed of a bar's values.
   --  @param Item Bar to read.
   --  @return The feed: `Synthetic_Feed` for a `Synthetic` bar, otherwise
   --    `IEX` or `SIP`.
   function Feed (Item : Bar) return Data_Feed;
   --  Stated price adjustment of a bar's values.
   --  @param Item Bar to read.
   --  @return The adjustment.
   function Adjustment (Item : Bar) return Price_Adjustment;

   --  CSV text of a source, as written in the `source` field.
   --  @param Item Source to convert.
   --  @return `synthetic` or `alpaca`.
   function Image (Item : Data_Source) return String;
   --  CSV text of a feed, as written in the `feed` field.
   --  @param Item Feed to convert.
   --  @return `synthetic` for `Synthetic_Feed`, `iex` or `sip`.
   function Image (Item : Data_Feed) return String;
   --  CSV text of an adjustment, as written in the `adjustment` field.
   --  @param Item Adjustment to convert.
   --  @return `raw`, `split`, `dividend`, or `all` for `All_Adjustments`.
   function Image (Item : Price_Adjustment) return String;
   --  Converts the CSV text of a source; the inverse of `Image`. The match
   --  is exact and case-sensitive, and spaces are not removed.
   --  @param Text `synthetic` or `alpaca`.
   --  @return The source named by Text.
   --  @exception Invalid_Bar Text is any other string; the message
   --    includes Text.
   function Parse_Source (Text : String) return Data_Source;
   --  Converts the CSV text of a feed; the inverse of `Image`. The match is
   --  exact and case-sensitive, and spaces are not removed.
   --  @param Text `synthetic` (for `Synthetic_Feed`), `iex` or `sip`.
   --  @return The feed named by Text.
   --  @exception Invalid_Bar Text is any other string; the message
   --    includes Text.
   function Parse_Feed (Text : String) return Data_Feed;
   --  Converts the CSV text of an adjustment; the inverse of `Image`. The
   --  match is exact and case-sensitive, and spaces are not removed.
   --  @param Text `raw`, `split`, `dividend` or `all` (for
   --    `All_Adjustments`).
   --  @return The adjustment named by Text.
   --  @exception Invalid_Bar Text is any other string; the message
   --    includes Text.
   function Parse_Adjustment (Text : String) return Price_Adjustment;

private
   --  The `Stored_` prefix keeps the components distinct from the accessors
   --  (`Symbol`, `Timestamp`, `Source` and so on). Every field was checked
   --  by `Create` or `Parse_CSV_Row`.
   --  @field Stored_Symbol Symbol.
   --  @field Stored_Timestamp UTC timestamp label, `YYYY-MM-DDTHH:MM:SSZ`.
   --  @field Stored_Open Opening price.
   --  @field Stored_High Highest price.
   --  @field Stored_Low Lowest price.
   --  @field Stored_Close Closing price.
   --  @field Stored_Volume Traded volume.
   --  @field Stored_Source Data source.
   --  @field Stored_Feed Feed.
   --  @field Stored_Adjustment Price adjustment.
   type Bar is record
      Stored_Symbol     : Ada.Strings.Unbounded.Unbounded_String;
      Stored_Timestamp  : String (1 .. 20);
      Stored_Open       : Price;
      Stored_High       : Price;
      Stored_Low        : Price;
      Stored_Close      : Price;
      Stored_Volume     : Volume;
      Stored_Source     : Data_Source;
      Stored_Feed       : Data_Feed;
      Stored_Adjustment : Price_Adjustment;
   end record;
end Market.Bars;

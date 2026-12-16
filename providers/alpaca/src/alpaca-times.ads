--  SPDX-License-Identifier: Apache-2.0

with Ada.Calendar;

package Alpaca.Times is
   --  Timestamp conversion for Alpaca requests and responses, and the retry
   --  wait derived from HTTP rate-limit hints. Results are in UTC.

   --  Canonical UTC timestamp, `YYYY-MM-DDTHH:MM:SSZ`.
   subtype Timestamp is String (1 .. 20);
   --  Converts an RFC 3339 timestamp to canonical UTC. Accepted:
   --  `YYYY-MM-DDTHH:MM:SS`, an optional fraction made only of zeros, then
   --  `Z` or an offset `+HH:MM` or `-HH:MM`; `T` and `Z` may be lowercase.
   --  The date must exist within the range of `Ada.Calendar`.
   --  @param Text RFC 3339 timestamp.
   --  @return The same instant in UTC.
   --  @exception Error Text is malformed, has a nonzero fraction or names
   --  an invalid date or time.
   function Normalize (Text : String) return Timestamp;

   --  Calculates the exclusive end of a one-minute interval in UTC. This
   --  is modeled completion, not provider publication or correction time.
   --  @param Label_Text Canonical UTC label of the first instant, at :00 seconds.
   --  @return The next whole minute, in canonical UTC.
   --  @exception Error Label_Text is invalid, noncanonical or not minute
   --  aligned, or the exclusive end is outside `Ada.Calendar`'s range.
   function Minute_End (Label_Text : Timestamp) return Timestamp;
   --  Formats Value in UTC, without fractions of a second.
   --  @param Value Time to format.
   --  @return The canonical UTC timestamp.
   function UTC_Image (Value : Ada.Calendar.Time) return Timestamp;

   --  Return the greater valid hint's wait (or zero). Invalid hints are
   --  ignored; distant valid hints saturate above any supported run budget.
   --  `Retry-After` is either delay seconds or an HTTP date (IMF-fixdate,
   --  RFC 850 or asctime form, with a weekday that matches the date); the
   --  reset is Unix epoch seconds. Waits are capped at 121 seconds, longer
   --  than any run budget (at most 120 seconds).
   --  @param Retry_After Value of the `Retry-After` header, or empty.
   --  @param Rate_Reset Value of the `X-RateLimit-Reset` header, or empty.
   --  @param Now Current wall-clock time.
   --  @return Seconds to wait, from 0.0 to 121.0.
   function Retry_Wait
     (Retry_After, Rate_Reset : String; Now : Ada.Calendar.Time) return Duration;
end Alpaca.Times;
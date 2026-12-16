--  SPDX-License-Identifier: Apache-2.0

package Market.Collection.Intraday.Calendars is
   --  Strict provider-independent v2 decoder. Each call owns and releases
   --  its parser workspace; independent callers share no mutable state.

   --  Maximum exact JSON input length, in bytes.
   Max_Bytes : constant := 2 * 1_024 * 1_024;
   --  Validates every date and interval, including unselected sessions.
   --  @param Bytes Complete UTF-8 calendar JSON, borrowed for this call.
   --  @param Session_Limit Maximum session records, through Max_Sessions.
   --  @param Interval_Limit Maximum total intervals, through Max_Intervals.
   --  @return Owned schedule with exact input SHA-256.
   --  @exception Invalid_Input Bad JSON, schema, calendar or bounds.
   function Decode (Bytes : String; Session_Limit, Interval_Limit : Positive) return Schedule;
end Market.Collection.Intraday.Calendars;

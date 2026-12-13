--  SPDX-License-Identifier: Apache-2.0

private package Market.Web.Queries is
   --  Strict query-string reading shared by the routes that take a query.

   --  The query is malformed or a value is out of range; routes answer
   --  `400 invalid_query`.
   Invalid_Query : exception;

   --  Visit exact raw names and decoded, nonempty form values. Routes own
   --  the field allowlist, repetition rules and semantic validation.
   --  Pairs are separated by `&`; values are percent-decoded with `+` as a
   --  space. Names are not decoded.
   --  @param Query Raw query string, without the `?`.
   --  @param Visit Called once per pair, in order.
   --  @exception Invalid_Query The query is empty, a pair is empty or has
   --    no name or value, or a value is not valid percent-encoding.
   procedure Read
     (Query : String; Visit : not null access procedure (Name, Value : String));

   --  Parses a `limit` value.
   --  @param Value Decimal digits without a sign or leading zero.
   --  @param Maximum Largest accepted value.
   --  @return The value, 1 to Maximum.
   --  @exception Invalid_Query Value is not such a number or exceeds
   --    Maximum.
   function Limit_Value (Value : String; Maximum : Positive) return Positive;
end Market.Web.Queries;
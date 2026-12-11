--  SPDX-License-Identifier: Apache-2.0

private package Market.Web.Queries is
   Invalid_Query : exception;

   --  Visit exact raw names and decoded, nonempty form values. Routes own
   --  the field allowlist, repetition rules and semantic validation.
   procedure Read
     (Query : String; Visit : not null access procedure (Name, Value : String));
   function Limit_Value (Value : String; Maximum : Positive) return Positive;
end Market.Web.Queries;
--  SPDX-License-Identifier: Apache-2.0

package Market.Reference.Intraday is
   --  Minute versions of the four reference rules, for
   --  `Market.Strategies.Intraday`. They keep the parameters and decision
   --  rules of the daily packages. State is kept per canonical series slot and
   --  never resets at midnight, a break or a session boundary; a missing
   --  observation changes nothing. Qualification strategies, not investment
   --  benchmarks.

   --  Version of the four minute rules and their initialization, independent
   --  of the daily `Market.Reference.Implementation_Version`.
   Implementation_Version : constant := 1;
end Market.Reference.Intraday;

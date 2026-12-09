--  SPDX-License-Identifier: Apache-2.0

with Market.Bars;

package body Market.Web.Demo is
   function Rows return Market.Fixtures.Bar_Vectors.Vector is
      use Market.Bars;
      Result : Market.Fixtures.Bar_Vectors.Vector;
   begin
      Result.Append (Create (Symbol, "2024-01-02T05:00:00Z",
        125.50, 127.00, 124.75, 126.25, 1_234_567.0, Synthetic, Synthetic_Feed, Raw));
      Result.Append (Create (Symbol, "2024-01-03T05:00:00Z",
        126.12345678, 129.00, 125.01, 127.50, 0.00000001, Synthetic, Synthetic_Feed, Raw));
      Result.Append (Create (Symbol, "2024-01-04T05:00:00Z",
        127.50, 130.00, 127.00, 128.50, 9_999_999_999.99999999, Synthetic, Synthetic_Feed, Raw));
      Result.Append (Create (Symbol, "2024-01-05T05:00:00Z",
        128.50, 131.00, 126.25, 130.50, 0.0, Synthetic, Synthetic_Feed, Raw));
      return Result;
   end Rows;
end Market.Web.Demo;
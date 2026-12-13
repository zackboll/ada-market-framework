--  SPDX-License-Identifier: Apache-2.0

with Market.Fixtures;

private package Market.Web.Demo is
   --  The four invented bars of the demo page and `/api/v1/demo/bars`.

   --  Symbol of the demo fixture.
   Symbol : constant String := "SYNTHA";

   --  Builds the four synthetic, raw bars of 2024-01-02 to 2024-01-05,
   --  which include a zero, the smallest positive and a very large volume.
   --  @return The bars in ascending timestamp order.
   function Rows return Market.Fixtures.Bar_Vectors.Vector;
end Market.Web.Demo;
--  SPDX-License-Identifier: Apache-2.0

with Market.Fixtures;

private package Market.Web.Chart_Data is
   --  Invented daily bars for the chart terminal, generated in code. They
   --  are not market data and do not follow an exchange calendar.

   --  Symbol of the chart fixture.
   Symbol : constant String := "SYNTHD";

   --  Number of fixture bars, also the largest chart-data `limit`.
   Max_Rows : constant := 252;

   --  Builds the fixture: 252 synthetic, raw bars from 2024-01-02, five
   --  labels and then two skipped dates, at 05:00Z in winter months and
   --  04:00Z from April through October. They include the smallest
   --  positive and the largest representable volume.
   --  @return The bars in ascending timestamp order.
   function Rows return Market.Fixtures.Bar_Vectors.Vector;
end Market.Web.Chart_Data;
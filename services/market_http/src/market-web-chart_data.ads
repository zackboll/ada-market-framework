--  SPDX-License-Identifier: Apache-2.0

with Market.Fixtures;

private package Market.Web.Chart_Data is
   Symbol : constant String := "SYNTHD";
   Max_Rows : constant := 252;
   function Rows return Market.Fixtures.Bar_Vectors.Vector;
end Market.Web.Chart_Data;
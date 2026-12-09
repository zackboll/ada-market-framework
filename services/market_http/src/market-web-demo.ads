--  SPDX-License-Identifier: Apache-2.0

with Market.Fixtures;

private package Market.Web.Demo is
   Symbol : constant String := "SYNTHA";
   function Rows return Market.Fixtures.Bar_Vectors.Vector;
end Market.Web.Demo;
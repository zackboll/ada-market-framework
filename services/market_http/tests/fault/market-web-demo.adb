--  SPDX-License-Identifier: Apache-2.0

package body Market.Web.Demo is
   function Rows return Market.Fixtures.Bar_Vectors.Vector is
     (raise Program_Error with "synthetic-fault-marker /private/debug/example");
end Market.Web.Demo;
--  SPDX-License-Identifier: Apache-2.0

with Research_Config;

package Research_Report is
   --  Bounded summaries or canonical trace on standard output.
   type Format is (Readable, JSON, Trace);
   procedure Write
     (Item : Research_Config.P.Result; Settings : Research_Config.Configuration; Mode : Format);
end Research_Report;
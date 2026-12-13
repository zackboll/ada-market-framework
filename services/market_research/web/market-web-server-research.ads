--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.Research is
   --  Standalone local research composition. Call once on the main task.
   --  Both absolute paths must satisfy the trusted private-file policy.
   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081);
end Market.Web.Server.Research;
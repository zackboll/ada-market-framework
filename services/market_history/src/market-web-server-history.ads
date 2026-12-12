--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.History is
   function Program_Name return String;
   --  Dedicated process entry point. Both paths must be absolute, private,
   --  outside Git, and trusted/stable. Startup_Failure reports no details.
   procedure Run (Database_Path, Token_Path : String; Port : Listening_Port := Default_Port);
end Market.Web.Server.History;
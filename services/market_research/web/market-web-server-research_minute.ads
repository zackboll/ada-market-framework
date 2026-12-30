--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.Research_Minute is
   --  The minute mode of `market-backtest-terminal`: the shared research
   --  coordination (`Research_Host`) over `Research_Config.Minute` settings
   --  and `Research_Results.Minute` results, with version 2 documents.
   --  Internal to that executable. See `docs/research-api.md`.

   --  Standalone local composition. Call once on the main task. Both paths
   --  must satisfy the private-file policy, as must the calendar that the
   --  configuration names. The approved range may exceed the size of one
   --  run; such a selection cannot be submitted. Returns after SIGINT or
   --  SIGTERM, once an accepted run has finished.
   --  @param Config_Path Minute research configuration.
   --  @param Token_Path Bearer token file.
   --  @param Port Listening port on 127.0.0.1.
   --  @exception Startup_Failure Startup or the server failed; every
   --    exception is reported this way, without details.
   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081);
end Market.Web.Server.Research_Minute;

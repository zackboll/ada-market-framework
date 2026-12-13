--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server.Research is
   --  The research terminal composition of `market-backtest-terminal`
   --  (`gpr/market_backtest_terminal.gpr`, an application project): health,
   --  `/research` and the `/api/v1/research/` routes for one approved
   --  configuration. Internal to that executable; not a supported library
   --  interface. See `docs/research-api.md` and `docs/research-terminal.md`.
   --
   --  Every research route requires the bearer token. Handlers run on the
   --  reactor and never block: one research task captures, simulates,
   --  hashes and projects a run (`Research_Results`), handing work and
   --  results over through a `Research_Jobs.Slot`. Only one run is
   --  retained; it must be acknowledged before another starts.

   --  Standalone local research composition. Call once on the main task.
   --  Both absolute paths must satisfy the trusted private-file policy.
   --  Startup reads the configuration and its calendar, checks the
   --  schedule, reads the token, draws a random instance identifier and
   --  opens the database read-only once. Returns after SIGINT or SIGTERM,
   --  once the research task has finished any accepted run.
   --  @param Config_Path Approved research configuration
   --    (`Research_Config.Read_Private`).
   --  @param Token_Path Bearer token file.
   --  @param Port Listening port on 127.0.0.1.
   --  @exception Startup_Failure Startup or the server failed; every
   --    exception is reported this way, without details.
   procedure Run (Config_Path, Token_Path : String; Port : Listening_Port := 8081);
end Market.Web.Server.Research;
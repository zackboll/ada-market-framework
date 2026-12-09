--  SPDX-License-Identifier: Apache-2.0

package Market.Web.Server is
   type Listening_Port is range 1 .. 65_535;
   Default_Port : constant Listening_Port := 8080;
   Startup_Failure : exception;

   --  Owns the one process-wide HTTP server and its termination handlers.
   --  Binds only 127.0.0.1; blocks until shutdown and releases the listener.
   --  Invoke once, on the main task, in the standalone server process.
   procedure Run (Port : Listening_Port := Default_Port);
end Market.Web.Server;
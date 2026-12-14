--  SPDX-License-Identifier: Apache-2.0

--  The listener process of `market-data-service`. Internal to the
--  service; not a supported library interface. The trust model and
--  lifecycle are described in `docs/data-access.md`.
package Market.Data_Access.Service is

   --  Runs the listener until SIGTERM or SIGINT.
   --
   --  Startup loads the configuration; requires the state and socket
   --  directories to be outside any Git worktree and the state directory
   --  and archives to be private; takes the state lock (inherited by
   --  workers) and the socket lock; discards leftover staging; runs a
   --  `--check` worker that must load the credential files within
   --  3 seconds; replaces a stale socket; and listens on a Unix socket
   --  with mode 0660. The listener never loads credential values.
   --
   --  It then serves one connection at a time, with at most one worker. A
   --  `status` request is answered directly; `collect` and the exports are
   --  admitted only if no worker is running and, for exports, export is
   --  enabled. A collect request is first turned into a provider request
   --  (`Policy.Provider_Request`) and checked against the attempt limit
   --  and archive capacity. The admitted job is staged in `Policy.Work`
   --  and run by a `--worker` child; the client's connection is kept for
   --  the reply. A completed collection is moved into the archives with a
   --  no-replace rename. A worker past the job deadline is killed and
   --  reported as `deadline`. Refusals and failures are `failed` replies
   --  with a category, such as `busy`, `rate_limited`, `archive_capacity`
   --  or `worker_failed`.
   --
   --  On stop, the worker is killed and reaped, staging is discarded, and
   --  the socket and locks are released.
   --  @param Config_Path Configuration file (see `Policy.Load`).
   --  @exception Invalid_Message The configuration or startup check
   --    failed. Other exceptions, from startup, an unexpected socket error
   --    or a failed wait for the worker, also propagate after cleanup.
   procedure Run (Config_Path : String);
end Market.Data_Access.Service;
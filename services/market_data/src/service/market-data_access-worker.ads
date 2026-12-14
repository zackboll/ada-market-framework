--  SPDX-License-Identifier: Apache-2.0

with Market.Data_Access.Policy;

--  The short-lived worker process of `market-data-service`, the only
--  part that loads credentials or contacts the provider. Internal to the
--  service; not a supported library interface. Credentials come from the
--  files `alpaca-key` and `alpaca-secret` in the directory named by
--  `CREDENTIALS_DIRECTORY` (set by systemd).
package Market.Data_Access.Worker is

   --  Startup check for the listener (`--check` mode): loads the
   --  credential files and discards them. The provider is not contacted.
   --  @exception Invalid_Message `CREDENTIALS_DIRECTORY` is unset or not
   --    absolute. Errors loading the files also propagate.
   procedure Check_Credentials;

   --  Runs the one job staged by the listener (`--worker` mode) and writes
   --  its reply to `<work>/reply`: a run ID line (`-` if none) and the
   --  JSON reply. The process is killed by a watchdog after
   --  `Collection_Seconds`.
   --
   --  A collect job first checks the provider request and staging path
   --  with `Alpaca.HTTPS.Check_Environment`, then runs
   --  `Alpaca.Collector.Collect` into the staging directory through the
   --  HTTPS transport, reserving every attempt in
   --  `Market.Data_Access.Rate` first. Its failures are replies with the
   --  category `credentials_or_unsafe_request`, `work_limit`,
   --  `rate_limited`, `rate_unavailable` or `collection_failed`. An export
   --  job verifies an archived run and replies with its normalized CSV or
   --  its versioned dataset (`Market.Data_Access.Exports`), after checking
   --  the reply for credential text; any failure is reported as
   --  `run_unavailable`.
   --  @param Config Loaded configuration.
   --  @exception Invalid_Message The watchdog could not be armed, or the
   --    staged input is not a valid job. Other unexpected exceptions also
   --    propagate; the process then exits with failure, which the listener
   --    reports as `worker_failed`.
   procedure Run (Config : Policy.Configuration);
end Market.Data_Access.Worker;
--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;

--  Linux process, lock and filesystem helpers in `process_linux.c` for
--  the `market-data-service` executable. Internal to the service; not a
--  supported library interface. Each call returns a C status rather than
--  raising; the callers turn failure into `Invalid_Message` or a
--  `failed` reply.
package Market.Data_Access.Native is

   --  Abbreviation for the C interface types.
   package C renames Interfaces.C;

   --  A process identifier.
   subtype PID is C.int;

   --  Prepares the process: sets the umask to 077, marks the process not
   --  dumpable, makes SIGTERM and SIGINT set the flag read by `Stopping`,
   --  and ignores SIGPIPE. Called first by every mode of the executable.
   --  @return 1 on success, 0 on failure.
   function Initialize return C.int
     with Import, Convention => C, External_Name => "marketdata_process_init";

   --  Arms the worker watchdog: a monotonic timer that kills the process
   --  with SIGKILL after Seconds.
   --  @param Seconds Lifetime of the process.
   --  @return 1 if the timer was armed, 0 otherwise.
   function Timer (Seconds : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_worker_timer";

   --  Reports whether SIGTERM or SIGINT has been received since
   --  `Initialize`.
   --  @return Nonzero once a stop was requested.
   function Stopping return C.int
     with Import, Convention => C, External_Name => "marketdata_stopping";

   --  Opens or creates a lock file without following links and takes an
   --  exclusive, nonblocking `flock` on it. The file must be a regular,
   --  singly linked file owned by the effective user with mode 0600. The
   --  lock lasts while the descriptor is open.
   --  @param Path Lock file.
   --  @param Inherit Nonzero to keep the descriptor across `exec`, so a
   --    spawned worker holds the lock until it exits.
   --  @return The descriptor, or -1 if the file is unsuitable or the lock
   --    is held elsewhere.
   function Lock (Path : C.char_array; Inherit : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_lock";

   --  Closes a descriptor (C `close`).
   --  @param Descriptor Descriptor to close.
   --  @return 0 on success, -1 on failure.
   function Close (Descriptor : C.int) return C.int
     with Import, Convention => C, External_Name => "close";

   --  Removes a stale socket file. Call only while holding the socket's
   --  lock, in a trusted directory.
   --  @param Path Socket path.
   --  @return 1 if nothing exists at Path, or a socket owned by the
   --    effective user was removed; 0 otherwise.
   function Unlink_Socket (Path : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_socket_unlink";

   --  Sets a bound socket's mode to 0660, so members of its group may
   --  connect.
   --  @param Path Socket path.
   --  @return 1 on success, 0 on failure.
   function Socket_Mode (Path : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_socket_mode";

   --  Starts a worker by re-executing this executable through
   --  `/proc/self/exe` in `--worker` or `--check` mode with Config as its
   --  only argument. There is no shell or PATH lookup. The child is killed
   --  if the parent dies. The state lock, opened without close-on-exec,
   --  stays held by the child until it exits.
   --  @param Config Configuration path for the worker.
   --  @param Check Nonzero for `--check` (credential check), zero for
   --    `--worker`.
   --  @return The child's PID, or -1 if `fork` failed. A child that cannot
   --    start exits with status 125.
   function Spawn (Config : C.char_array; Check : C.int := 0) return PID
     with Import, Convention => C, External_Name => "marketdata_spawn";

   --  Polls or ends a worker. With Kill nonzero, sends SIGKILL and waits;
   --  otherwise checks without blocking.
   --  @param Child Worker PID from `Spawn`.
   --  @param Kill Nonzero to kill and wait.
   --  @return 0 if still running, 1 after a zero exit status, 2 after any
   --    other exit or a signal, -1 on a wait error.
   function Reap (Child : PID; Kill : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_reap";

   --  Reads the monotonic clock (`CLOCK_MONOTONIC`).
   --  @return Milliseconds, or -1 on failure.
   function Monotonic_MS return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "marketdata_monotonic_ms";

   --  Durably replaces the attempt ledger: syncs Temp, renames it over
   --  Target, then syncs Directory.
   --  @param Temp Fully written replacement file.
   --  @param Target Ledger path.
   --  @param Directory Directory that contains both.
   --  @return 1 on success, 0 if any step failed.
   function Commit_Ledger (Temp, Target, Directory : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_commit_ledger";

   --  Checks archive capacity. Walks the tree physically (never following
   --  links or leaving the device) and charges each entry the greater of
   --  its allocated size and its size rounded up to 4 KiB. This is
   --  application accounting, not a filesystem quota.
   --  @param Path Archive directory.
   --  @param Budget Total bytes allowed under Path.
   --  @param Reserve Bytes needed for the new work, both within Budget and
   --    free on the filesystem.
   --  @return 1 if the work fits; 0 if the budget or free space is
   --    insufficient; -1 if the walk failed, the filesystem has fragments
   --    over 4 KiB, the tree is deeper than 4 levels or has more than
   --    100,000 entries, or an entry is unsupported (not a directory or
   --    regular file, on another device, not owned by the effective user,
   --    with group or other permission bits, or a file with more than one
   --    link).
   function Capacity (Path : C.char_array; Budget, Reserve : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_capacity";
end Market.Data_Access.Native;
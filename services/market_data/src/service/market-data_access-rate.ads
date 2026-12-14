--  SPDX-License-Identifier: Apache-2.0

with Interfaces;

--  Durable rolling-minute limit on provider HTTP attempts, shared by all
--  clients of one service. Internal to the service; not a supported
--  library interface.
--
--  The ledger `<state>/attempts.v1` holds the boot identity and up to 10
--  monotonic millisecond stamps, one per attempt in the last minute
--  (60.001 s). An attempt is reserved, stamped with the worker's hard
--  deadline, before transport, and restamped with its completion time
--  afterwards; a worker killed in between leaves the more conservative
--  reservation. Each update is written to a temporary file and committed
--  with `Native.Commit_Ledger`. A ledger from an earlier boot is ignored
--  once the monotonic clock passes one minute. A missing ledger is empty;
--  an unsafe or malformed one fails closed with an exception, normally
--  `Invalid_Message`.
--
--  There is no locking here: the service runs at most one worker per
--  state directory and calls `Available` only while none runs.
package Market.Data_Access.Rate is

   --  The limit is reached, or a ledger from an earlier boot is found in
   --  the first minute after boot.
   Limited_Rate : exception;

   --  Monotonic milliseconds.
   subtype Tick is Interfaces.Integer_64;

   --  Reads the monotonic clock.
   --  @return Milliseconds since an unspecified start.
   --  @exception Invalid_Message The clock could not be read.
   function Now return Tick;

   --  Reports whether another attempt may start.
   --  @param State State directory.
   --  @param Limit Attempts allowed per rolling minute.
   --  @return True if fewer than Limit attempts are in the window.
   --  @exception Limited_Rate A ledger from an earlier boot was found in
   --    the first minute after boot.
   --  @exception Invalid_Message The ledger is unsafe or malformed.
   function Available (State : String; Limit : Positive) return Boolean;

   --  Durably records one attempt before it starts.
   --  @param State State directory.
   --  @param Limit Attempts allowed per rolling minute.
   --  @param Until_Tick Provisional stamp: the latest time the attempt can
   --    still be running.
   --  @exception Limited_Rate Limit attempts are already in the window,
   --    or a ledger from an earlier boot was found in the first minute
   --    after boot.
   --  @exception Invalid_Message The ledger is unsafe or malformed, or
   --    could not be committed.
   procedure Reserve (State : String; Limit : Positive; Until_Tick : Tick);

   --  Restamps the most recent reservation with the current time, after
   --  the attempt has finished.
   --  @param State State directory.
   --  @exception Invalid_Message The ledger is unsafe or malformed, or
   --    could not be committed.
   procedure Finish (State : String);
end Market.Data_Access.Rate;
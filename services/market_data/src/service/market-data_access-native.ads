--  SPDX-License-Identifier: Apache-2.0

with Interfaces;
with Interfaces.C;

package Market.Data_Access.Native is
   package C renames Interfaces.C;
   subtype PID is C.int;
   function Initialize return C.int
     with Import, Convention => C, External_Name => "marketdata_process_init";
   function Timer (Seconds : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_worker_timer";
   function Stopping return C.int
     with Import, Convention => C, External_Name => "marketdata_stopping";
   function Lock (Path : C.char_array; Inherit : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_lock";
   function Close (Descriptor : C.int) return C.int
     with Import, Convention => C, External_Name => "close";
   function Unlink_Socket (Path : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_socket_unlink";
   function Socket_Mode (Path : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_socket_mode";
   function Spawn (Config : C.char_array; Check : C.int := 0) return PID
     with Import, Convention => C, External_Name => "marketdata_spawn";
   function Reap (Child : PID; Kill : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_reap";
   function Monotonic_MS return Interfaces.Integer_64
     with Import, Convention => C, External_Name => "marketdata_monotonic_ms";
   function Commit_Ledger (Temp, Target, Directory : C.char_array) return C.int
     with Import, Convention => C, External_Name => "marketdata_commit_ledger";
   function Capacity (Path : C.char_array; Budget, Reserve : C.int) return C.int
     with Import, Convention => C, External_Name => "marketdata_capacity";
end Market.Data_Access.Native;
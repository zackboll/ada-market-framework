--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with GNAT.Sockets;

package Market.Data_Access.Wire is
   --  One 32-bit network-order length followed by exactly that many octets.
   --  Each direction ends with a write half-close. No pipelining.
   IO_Timeout, Disconnected : exception;
   procedure Prepare (Socket : GNAT.Sockets.Socket_Type);
   procedure Close (Socket : in out GNAT.Sockets.Socket_Type);
   procedure Send (Socket : GNAT.Sockets.Socket_Type; Text : String;
                   Deadline : Ada.Real_Time.Time);
   function Receive (Socket : GNAT.Sockets.Socket_Type; Limit : Positive;
                     Deadline : Ada.Real_Time.Time) return String;
end Market.Data_Access.Wire;
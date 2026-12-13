--  SPDX-License-Identifier: Apache-2.0

with Ada.Real_Time;
with GNAT.Sockets;

package Market.Data_Access.Wire is
   --  One 32-bit network-order length followed by exactly that many octets.
   --  Each direction ends with a write half-close. No pipelining.
   --  Used by the client and the service. Every wait ends at an absolute
   --  monotonic deadline.

   --  `IO_Timeout`: the deadline passed first. `Disconnected`: the peer
   --  closed too early or the socket failed.
   IO_Timeout, Disconnected : exception;
   --  Makes a connected socket close-on-exec and non-blocking.
   --  @param Socket Socket to prepare.
   --  @exception Disconnected Close-on-exec cannot be set.
   procedure Prepare (Socket : GNAT.Sockets.Socket_Type);
   --  Closes Socket if it is open and sets it to `No_Socket`, ignoring
   --  socket errors.
   --  @param Socket Socket to close.
   procedure Close (Socket : in out GNAT.Sockets.Socket_Type);
   --  Sends one frame, then half-closes the write side.
   --  @param Socket Prepared socket.
   --  @param Text Payload, 1 to `Max_Response` bytes.
   --  @param Deadline Time by which the frame must be sent.
   --  @exception Invalid_Message Text is empty or too long.
   --  @exception IO_Timeout The deadline passed.
   --  @exception Disconnected The socket failed.
   procedure Send (Socket : GNAT.Sockets.Socket_Type; Text : String;
                   Deadline : Ada.Real_Time.Time);
   --  Receives one frame and requires the peer's half-close right after it.
   --  @param Socket Prepared socket.
   --  @param Limit Largest payload to accept.
   --  @param Deadline Time by which the frame and the half-close must
   --  arrive.
   --  @return The payload.
   --  @exception Invalid_Message The length is 0 or above Limit, or more
   --  bytes follow the payload.
   --  @exception IO_Timeout The deadline passed.
   --  @exception Disconnected The peer closed before the payload was
   --  complete, or the socket failed.
   function Receive (Socket : GNAT.Sockets.Socket_Type; Limit : Positive;
                     Deadline : Ada.Real_Time.Time) return String;
end Market.Data_Access.Wire;
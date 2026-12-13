--  SPDX-License-Identifier: Apache-2.0

with Research_Config;
with Market.Strategies;

package Research_Report is
   --  Bounded summaries or canonical trace on standard output.
   type Format is (Readable, JSON, Trace);
   subtype Digest is String (1 .. 64);

   --  Canonical report parameter names and strings, in hash order.
   procedure Parameters
     (Choice : Research_Config.Rule; Emit : not null access procedure (Name, Value : String));

   --  Exact eight-decimal share image.
   function Shares (Value : Market.Strategies.Target_Quantity) return String;

   --  Hash the canonical financial trace without retaining its bytes.
   function Trace_Digest (Item : Research_Config.P.Result) return Digest;

   --  Same financial report and hash framing as CLI v1, with web-safe ratio
   --  strings and final mark provenance. Encode once before publishing a run.
   function Web_Summary
     (Item : Research_Config.P.Result; Settings : Research_Config.Configuration;
      Trace_Hash : Digest; Identity : out Digest) return String;
   procedure Write
     (Item : Research_Config.P.Result; Settings : Research_Config.Configuration; Mode : Format);
end Research_Report;
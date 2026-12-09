--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Json;

package Alpaca.JSON is
   package J renames Sparrow.Json;
   subtype Node is J.Node_Count;
   function Nodes_For (Bytes : Positive) return J.Node_Index is
     (J.Node_Index (Bytes / 2 + 1));
   type Document (Nodes : J.Node_Index; Bytes : Positive) is limited private;

   --  Validate the entire tree (including unknown fields) before any lookup.
   procedure Parse (Doc : in out Document; Text : String);
   function Kind (Doc : Document; Item : Node) return J.Kind;
   function Size (Doc : Document; Item : Node) return Natural;
   function First (Doc : Document; Item : Node) return Node;
   function Next (Doc : Document; Item : Node) return Node;
   function Name (Doc : Document; Item : Node) return String;
   function Field (Doc : Document; Item : Node; Key : String) return Node;
   function Text (Doc : Document; Item : Node) return String;
   function Number (Doc : Document; Item : Node) return String;
   function Integer_64 (Doc : Document; Item : Node) return Long_Long_Integer;

private
   type Document (Nodes : J.Node_Index; Bytes : Positive) is limited record
      --  Even a flat array of one-digit numbers needs two bytes per node
      --  (delimiter and digit), except for the root.
      Data : J.Document (Nodes, Bytes);
   end record;
end Alpaca.JSON;
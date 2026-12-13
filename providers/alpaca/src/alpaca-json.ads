--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Json;

package Alpaca.JSON is
   --  Bounded JSON documents for request files and responses, on the
   --  Sparrow 1.0.0 reader: duplicate object keys are rejected, and typed
   --  accessors raise `Error` instead of returning a wrong kind.

   --  The Sparrow JSON reader.
   package J renames Sparrow.Json;
   --  A node of a parsed document; `J.Root` is the top value and
   --  `J.No_Node` means none.
   subtype Node is J.Node_Count;
   --  Node capacity the provider uses for a text of at most Bytes bytes.
   --  @param Bytes Text length.
   --  @return Bytes / 2 + 1.
   function Nodes_For (Bytes : Positive) return J.Node_Index is
     (J.Node_Index (Bytes / 2 + 1));
   --  Parser workspace for one text. Large documents belong on the heap.
   --  @field Nodes Node capacity; use `Nodes_For (Bytes)`.
   --  @field Bytes Largest text length.
   type Document (Nodes : J.Node_Index; Bytes : Positive) is limited private;

   --  Validate the entire tree (including unknown fields) before any lookup.
   --  Parses Text into Doc. Strings may contain NUL characters.
   --  @param Doc Workspace large enough for Text.
   --  @param Text JSON text.
   --  @exception Error Text is not valid JSON or an object repeats a key.
   procedure Parse (Doc : in out Document; Text : String);
   --  Kind of a node.
   --  @param Doc Parsed document.
   --  @param Item Node.
   --  @return The node's JSON kind.
   function Kind (Doc : Document; Item : Node) return J.Kind;
   --  Number of members of an object or elements of an array.
   --  @param Doc Parsed document.
   --  @param Item Node.
   --  @return The child count.
   function Size (Doc : Document; Item : Node) return Natural;
   --  First member or element of a node.
   --  @param Doc Parsed document.
   --  @param Item Object or array.
   --  @return The first child, or `J.No_Node`.
   function First (Doc : Document; Item : Node) return Node;
   --  Next sibling of a member or element.
   --  @param Doc Parsed document.
   --  @param Item Member or element.
   --  @return The next sibling, or `J.No_Node`.
   function Next (Doc : Document; Item : Node) return Node;
   --  Key of an object member.
   --  @param Doc Parsed document.
   --  @param Item Member node.
   --  @return The decoded key.
   function Name (Doc : Document; Item : Node) return String;
   --  Member of an object by key.
   --  @param Doc Parsed document.
   --  @param Item Object.
   --  @param Key Member name.
   --  @return The member's value, or `J.No_Node` when absent.
   function Field (Doc : Document; Item : Node; Key : String) return Node;
   --  Decoded value of a string node.
   --  @param Doc Parsed document.
   --  @param Item Node that must be a string.
   --  @return The string.
   --  @exception Error Item is not a string.
   function Text (Doc : Document; Item : Node) return String;
   --  Lexeme of a number node, exactly as written.
   --  @param Doc Parsed document.
   --  @param Item Node that must be a number.
   --  @return The number's text, for example `1.25e2`.
   --  @exception Error Item is not a number.
   function Number (Doc : Document; Item : Node) return String;
   --  Value of an integer node.
   --  @param Doc Parsed document.
   --  @param Item Node that must be an integer.
   --  @return The value.
   --  @exception Error Item is not a signed 64-bit integer.
   function Integer_64 (Doc : Document; Item : Node) return Long_Long_Integer;

private
   --  Wraps a Sparrow JSON document so the provider code depends only on
   --  this package.
   --  @field Nodes Node capacity.
   --  @field Bytes Largest text length.
   type Document (Nodes : J.Node_Index; Bytes : Positive) is limited record
      --  Even a flat array of one-digit numbers needs two bytes per node
      --  (delimiter and digit), except for the root.
      Data : J.Document (Nodes, Bytes);
   end record;
end Alpaca.JSON;
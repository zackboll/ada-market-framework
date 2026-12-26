--  SPDX-License-Identifier: Apache-2.0

with Market.Backtest.Money;
with Market.Storage;
with Market.Strategies;
with Sparrow.Json;

private generic
   Doc : in out Sparrow.Json.Document;
   Web : Boolean := False;
package Research_Config.Fields is
   --  Strict JSON field decoding shared by the daily and the minute research
   --  grammars. Nothing is defaulted: a missing member, a wrong kind or a
   --  value outside its range raises `Invalid_Config`, except that range
   --  checks of numeric subtypes raise `Constraint_Error` and malformed
   --  amounts `Market.Backtest.Money.Invalid_Amount`, which callers map.
   --  Requiring an exact member count and looking up every member also
   --  rejects duplicate and unknown names. Private to the configuration
   --  decoders.
   --
   --  @formal Doc Parsed document that every lookup reads.
   --  @formal Web True for the browser grammar, whose RSI thresholds are
   --  canonical eight-place strings rather than JSON numbers.

   --  `Sparrow.Json`, for document nodes and kinds.
   package J renames Sparrow.Json;
   use type J.Node_Count;

   --  Checks the kind of a node and the number of its children.
   --  @param Node Node to check.
   --  @param Kind Required kind.
   --  @param First Fewest children.
   --  @param Last Most children.
   --  @exception Invalid_Config The node differs.
   procedure Shape (Node : J.Node_Count; Kind : J.Kind; First, Last : Natural);

   --  Looks up a required member.
   --  @param Node Object node.
   --  @param Key Member name.
   --  @return The member's value node.
   --  @exception Invalid_Config The member is absent.
   function Field (Node : J.Node_Count; Key : Sparrow.UTF8_String) return J.Node_Count;

   --  Reads a required string member.
   --  @param Node Object node.
   --  @param Key Member name.
   --  @return Its decoded text.
   --  @exception Invalid_Config The member is absent or not a string.
   function Text (Node : J.Node_Count; Key : Sparrow.UTF8_String) return String;

   --  Reads a required nonnegative integer member.
   --  @param Node Object node.
   --  @param Key Member name.
   --  @return Its value.
   --  @exception Invalid_Config The member is absent or not an integer.
   function Number (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Natural;

   --  Reads a required nonnegative amount in canonical eight-place form.
   --  @param Node Object node.
   --  @param Key Member name.
   --  @return Exact ticks of 0.00000001.
   --  @exception Invalid_Config The text is not the canonical image.
   function Exact (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Market.Backtest.Money.Amount;

   --  Reads a required share quantity in canonical eight-place form.
   --  @param Node Object node.
   --  @param Key Member name.
   --  @return Exact shares.
   --  @exception Invalid_Config The text is not the canonical image.
   function Shares (Node : J.Node_Count; Key : Sparrow.UTF8_String) return Market.Strategies.Target_Quantity;

   --  Reads the `type` and `parameters` members of a strategy object.
   --  @param Node Strategy object.
   --  @param Ceiling Largest target accepted.
   --  @return Validated strategy selection.
   --  @exception Invalid_Config Unknown type, members or parameter order.
   function Strategy (Node : J.Node_Count; Ceiling : Market.Strategies.Target_Quantity) return Rule;

   --  Reads one complete series identity, an object of exactly seven members.
   --  @param Node Object node.
   --  @return Validated key; the caller checks timeframe, adjustment and
   --  currency. `Market.Storage.Invalid_Input` and `Market.Bars.Invalid_Bar`
   --  propagate for unknown or malformed fields.
   --  @exception Invalid_Config The members are not exactly the seven.
   function Series_Key (Node : J.Node_Count) return Market.Storage.Series;
end Research_Config.Fields;

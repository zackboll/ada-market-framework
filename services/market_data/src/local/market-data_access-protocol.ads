--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Sparrow.Json;

package Market.Data_Access.Protocol is
   --  Requests of protocol version 1 and the JSON helpers shared with the
   --  service. A request is exactly one of these objects, with no other
   --  member and no duplicate name: `{"v":1,"op":"status"}`,
   --  `{"v":1,"op":"collect","symbols":[...],"start":...,"end":...,"asof":...}`,
   --  `{"v":1,"op":"export","run_id":...}` and
   --  `{"v":1,"op":"export_dataset","run_id":...}`.

   --  The Sparrow JSON reader.
   package J renames Sparrow.Json;
   --  Lists of symbols.
   package Strings is new Ada.Containers.Indefinite_Vectors (Positive, String);
   --  Request operations.
   type Operation is (
      --  Service status: readiness, whether it is busy and whether export
      --  is enabled.
      Status,
      --  Collection of daily bars for some symbols over a date range.
      Collect,
      --  Legacy export of a run.
      Export,
      --  Normalized dataset export (`Market.Data_Access.Exports`).
      Export_Dataset);
   --  One request.
   --  @field Op Operation.
   --  @field Symbols Symbols to collect, 1 to `Max_Symbols`.
   --  @field First First UTC label day, `YYYY-MM-DD`.
   --  @field Last Last UTC label day, inclusive.
   --  @field Asof Symbol-mapping date, `YYYY-MM-DD`.
   --  @field Run_ID Run identifier: six ASCII letters or digits.
   type Request (Op : Operation := Status) is record
      case Op is
         when Status => null;
         when Collect =>
            Symbols : Strings.Vector;
            First, Last, Asof : Unbounded_String;
         when Export | Export_Dataset =>
            Run_ID : Unbounded_String;
      end case;
   end record;

   --  Decodes a request. Only structure and lengths are checked: the
   --  dates are strings of 10 characters and the symbols strings of 1 to
   --  32; their content is not validated here.
   --  @param Text Request JSON, 1 to `Max_Request` bytes.
   --  @return The request.
   --  @exception Invalid_Message Text is not one of the request objects.
   function Decode (Text : String) return Request;
   --  Encodes a request as compact JSON, members in the order shown above,
   --  without validating it.
   --  @param Item Request to encode.
   --  @return The JSON text.
   function Encode (Item : Request) return String;
   --  Tells whether ID is a run identifier.
   --  @param ID Text to check.
   --  @return Whether it is exactly six ASCII letters or digits.
   function Valid_Run_ID (ID : String) return Boolean;
   --  JSON string literal of Text: quotation marks, backslashes and control
   --  characters are escaped; other bytes are copied.
   --  @param Text Text to quote.
   --  @return The literal, with its quotation marks.
   function Quote (Text : String) return String;
   --  Decimal digits of Value, without the leading space of `'Image`.
   --  @param Value Number to format.
   --  @return The digits.
   function Image (Value : Natural) return String;
   --  Checks that Doc was parsed, its root is an object, and no two root
   --  members have the same decoded name.
   --  @param Doc Parsed document.
   --  @exception Invalid_Message A check fails.
   procedure Check_Object (Doc : J.Document);
   --  Integer value of a root member.
   --  @param Doc Checked document.
   --  @param Name Member name.
   --  @return The value.
   --  @exception Invalid_Message The member is missing or is not a signed
   --  64-bit integer.
   function Integer_Field (Doc : J.Document; Name : String) return Long_Long_Integer;
end Market.Data_Access.Protocol;
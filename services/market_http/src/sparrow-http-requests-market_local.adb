--  SPDX-License-Identifier: Apache-2.0

with Sparrow.Buffers;
with Sparrow.Encoding;

package body Sparrow.Http.Requests.Market_Local is
   use type Parser.Parse_Outcome;

   function Header_Count (This : Request; Name : String) return Natural is
      use Sparrow.Encoding;
      Count : Natural := 0;
   begin
      if This.Head.Outcome = Parser.Complete then
         declare
            Text : constant String := Buffers.Content (This.Bytes);
         begin
            for I in 1 .. This.Head.Header_Total loop
               if Equal_Ignoring_Case (Slice (Text, This.Head.Headers (I).Name), Name) then
                  Count := Count + 1;
               end if;
            end loop;
         end;
      end if;
      return Count;
   end Header_Count;

   function Has_Query_Delimiter (This : Request) return Boolean is
     (This.Head.Outcome = Parser.Complete and then This.Head.Query.First > 1);
end Sparrow.Http.Requests.Market_Local;
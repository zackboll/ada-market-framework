--  SPDX-License-Identifier: Apache-2.0
package Market.Validation.Statistics.Capture_Checks is
   --  Test view of the private alignment evidence that later consumers compare.

   --  Read the alignment digest.
   --  @param Item Admitted source.
   --  @return Its execution terms and schedule digest.
   function Alignment_Of (Item : Source) return Digest;
private
   function Alignment_Of (Item : Source) return Digest is (Item.Alignment);
end Market.Validation.Statistics.Capture_Checks;

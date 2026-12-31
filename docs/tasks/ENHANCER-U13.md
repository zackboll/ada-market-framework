# Private generic library packages are taken for public ones

Issue report for [ada-gnatdoc-enhancer](https://github.com/zackboll/ada-gnatdoc-enhancer),
prepared as campaign finding U13. **Not filed yet:** the enhancer campaign
decides when. On 2026-12-31 no issue or pull request there described it.

## Summary

A library package declared with `private generic` is a private unit. GNATdoc
26.0.0 leaves it out of public documentation. The enhancer counts it as public,
finds no page for it and stops. No configuration avoids this. A site with
such a package in a configured source directory cannot be published.

| Release | Wheel SHA-256 | Result |
| --- | --- | --- |
| v0.1.10 | `a330ad5f13ebef89032af80ea6ce170caf4ce78ea0e845e32d4659807ec1c553` | Reproduced |
| v0.1.11 | `ebe60b3edc7caa1491f58411847633c28dfe8649cb04e271646239f6241d1f1b` | Reproduced, same messages |

GNATdoc: Alire `gnatdoc_bin=26.0.0`, banner `GNATdoc 26.0.0 (20260415)`.
Python 3.13.5, Linux x86-64.

## Reproduction

`src/repro.ads`:

```ada
--  SPDX-License-Identifier: Apache-2.0

package Repro is
   --  Public root package of the fixture.

   --  A small count.
   type Count is range 0 .. 99;

   --  Return the argument.
   --  @param Item Any count.
   --  @return Item.
   function Kept (Item : Count) return Count;
end Repro;
```

`src/repro.adb`:

```ada
--  SPDX-License-Identifier: Apache-2.0

with Repro.Hidden;

package body Repro is
   package Slots is new Repro.Hidden (Size => 1, Value => Count);

   function Kept (Item : Count) return Count is
   begin
      return Slots.Same (Item);
   end Kept;
end Repro;
```

`src/repro-hidden.ads`:

```ada
--  SPDX-License-Identifier: Apache-2.0

private generic
   --  Number of slots.
   Size : Positive;
   --  Type of a slot.
   type Value is private;
package Repro.Hidden is
   --  Helper of the fixture.
   --  @formal Size Number of slots.
   --  @formal Value Type of a slot.

   --  A slot number.
   subtype Slot is Positive range 1 .. Size;

   --  Return the argument.
   --  @param Item Any value.
   --  @return Item.
   function Same (Item : Value) return Value;
end Repro.Hidden;
```

`src/repro-hidden.adb`:

```ada
--  SPDX-License-Identifier: Apache-2.0

package body Repro.Hidden is
   function Same (Item : Value) return Value is
   begin
      return Item;
   end Same;
end Repro.Hidden;
```

`repro.gpr`:

```text
project Repro is
   for Source_Dirs use ("src");
   for Object_Dir use "obj";
   package Compiler is
      for Default_Switches ("Ada") use ("-gnat2022", "-gnatwa", "-gnatwe");
   end Compiler;
end Repro;
```

`enhance.toml`:

```toml
schema_version = 1
project = "Repro"
[gnatdoc]
version = "26.0.0"
[sources]
directories = ["src"]
packages = ["Repro"]
comment_style = "leading"
language_mode = "gnat2022"
[navigation]
mode = "packages"
[presentation]
theme = true
syntax_highlighting = true
type_links = true
[guides]
mode = "none"
[security]
external_hosts = []
```

```sh
mkdir -p obj site
gprbuild -q -c -P repro.gpr
gnatdoc -P repro.gpr --backend html --generate public --style leading -O site/api
grep -oh '<h1>[^<]*' site/api/*.html
gnatdoc-enhancer enhance --config enhance.toml --source-root . --site site
```

GNAT accepts the project without a warning. GNATdoc renders one package,
`Repro`. The enhancer exits with status 2:

```text
gnatdoc-enhancer: public package inventory mismatch: ['repro.hidden']
```

Listing the private package does not help. With
`packages = ["Repro", "Repro.Hidden"]`, or without a `packages` list, the
status is 2 as well:

```text
gnatdoc-enhancer: source/native package mismatch: ['repro.hidden']
```

`pin_source_view.py --schema-version 2` fails at the same check with status 1,
so no evidence can be made either.

## Cause

`inventory.py` finds the unit's header with one pattern:

```python
HEADER = re.compile(r"(?im)^\s*(private\s+)?package\s+(" + QNAME + r")\s+(is\b|renames\b)")
```

`_one` skips the unit only if this pattern captured `private`, that is, if the
word stands directly before `package`. In `private generic ... package`, the
formal part lies between them. `body_inventory.private_library_claim` already
reads `private generic` correctly, so the two readers disagree.

## Expected result

1. A unit whose library item starts with `private` is private, generic or not.
   It gets no page, source page or search record, and is not expected in the
   native output.
2. The example is enhanced and verified in both source-view schemas. The body
   of `Repro` names the private package and keeps its source page and its
   body link.
3. Public generic packages stay public. The word `private` also occurs in
   `private with` clauses and in formals such as `type Value is private;`, which
   may stand directly before `package`. A search for the word alone would
   hide public packages.

## Regression cases

The files are in
[`docs/gnatdoc/tests/upstream/u13`](https://github.com/zackboll/ada-market-framework/tree/870568f896a0399703296038ddd6ae92662d89f0/docs/gnatdoc/tests/upstream/u13)
of ada-market-framework: `base` plus the files of one case.

| Case | Today | Expected |
| --- | --- | --- |
| `private_generic` | Status 2 | `Repro` only |
| `private_generic_split`: a comment and a line break between `private` and `generic` | Status 2 | `Repro` only |
| `control_private_package`: `private package` | Passes | `Repro` only |
| `control_public_generic`: the same formals without `private` | Passes | `Repro` and `Repro.Hidden` |
| `control_private_with`: public generic after a `private with` clause | Passes | `Repro` and `Repro.Hidden` |

## Authentic case

[`market_optimization`](https://github.com/zackboll/ada-market-framework/tree/24f5cb5176df6230dba2fc89feab577d2e8fa3a9/optimization/src)
of ada-market-framework at `24f5cb5176df6230dba2fc89feab577d2e8fa3a9` has seven
public packages and the private generic `Market.Optimization.Selection_Order`.
Together with the 91 published packages, GNATdoc renders 98 pages and the
enhancer stops:

```text
gnatdoc-enhancer: public package inventory mismatch: ['market.optimization.selection_order']
```

The control, the same 91 packages without this library, passes. The case
runs with `docs/gnatdoc/tests/upstream/qualify.py --corpus` in that repository.

**Nothing else was found behind it.** The same native pages were given to the
unmodified releases with a source copy that lacks only the two files of
`Selection_Order`. Both releases then pinned, enhanced and verified all 98
packages. That was a diagnosis, not a workaround: the result does not
describe the real sources and was not published.

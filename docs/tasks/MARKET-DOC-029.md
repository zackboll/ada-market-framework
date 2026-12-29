# MARKET-DOC-029 — Source navigation for the expanded scope

Extends the schema 2 source pages to every newly published package. Figures:
[MARKET-DOC-CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md).

## Implementation navigation

The published specifications have 576 subprograms. Two of them are operator
functions, which the enhancer does not link at all (U14). The other 574:

| Category | Operations | Meaning |
| --- | --- | --- |
| Verified body | 360 | "View body" reaches the one body with the same kind, name and profile |
| Abstract | 23 | No body exists |
| Null | 0 | |
| Specification only, or package without a body | 0 | |
| Renaming | 1 | The declaration renames another subprogram |
| Unsupported or unresolved profile | 43 | A body exists on the published body page; the enhancer cannot match the profile |
| Null procedure as body | 2 | The package body completes the declaration with `is null`; the enhancer does not link it |
| Generic package without a published body | 145 | The enhancer publishes no body of a generic package |

405 operations have a body on a published page, so 360 of 405 are linked.
The 43 with an unresolved profile mostly have class-wide or anonymous access parameters, or name
a type through a parent's declarations.

Of the 1,170 visible declarations, 1,057 link to their specification line.
The other 113 are 59 exceptions, 27 package instantiations, 13 generic
formals, 11 named numbers, 2 operators and 1 constant.

## Independent check

`source_check.py` reads the Ada sources itself and does not use the
enhancer's results to decide what a link should be. For the new scope it now
handles generic packages, package renamings and `use` clauses in type names
(each read where the profile stands, see
[MARKET-DOC-032](MARKET-DOC-032.md#second-independent-review-r1)), and the
exact forms GNATdoc prints: without `overriding`, `is abstract`,
`is null` and `renames`, and with long enumerations abbreviated. For every
operation without a body link, the reason that the check finds in the source
must agree with the reason the enhancer recorded.

## Publication review

The 152 source pages show 88 specifications and 64 bodies whole, private
parts included. All were scanned for credentials, host paths, account data
and private strategy code; none was found. Each has the Apache-2.0 header.
Private units, generic bodies, internal components and external packages are
not published.

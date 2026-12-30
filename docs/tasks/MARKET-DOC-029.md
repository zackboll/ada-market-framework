# MARKET-DOC-029 — Source navigation for the expanded scope

Extends the schema 2 source pages to every newly published package. Figures:
[MARKET-DOC-CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md).

## Implementation navigation

The published specifications have 584 subprograms. Two of them are operator
functions, which the enhancer does not link at all (U14). The other 582:

| Category | Operations | Meaning |
| --- | --- | --- |
| Verified body | 362 | "View body" reaches the one body with the same kind, name and profile |
| Abstract | 23 | No body exists |
| Null | 0 | |
| Specification only, or package without a body | 0 | |
| Renaming | 1 | The declaration renames another subprogram |
| Unsupported or unresolved profile | 46 | A body exists on the published body page; the enhancer cannot match the profile |
| Null procedure as body | 2 | The package body completes the declaration with `is null`; the enhancer does not link it |
| Generic package without a published body | 148 | The enhancer publishes no body of a generic package |

410 operations have a body on a published page, so 362 of 410 are linked.
The 46 with an unresolved profile mostly have class-wide or anonymous access
parameters, or name a type through a parent's declarations or a type of the
unpublished `Market.Optimization`.

Of the 1,207 visible declarations, 1,083 link to their specification line.
The other 124 are 60 exceptions, 37 package instantiations, 13 generic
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

The 156 source pages show 91 specifications and 65 bodies whole, private
parts included. All were scanned for credentials, host paths, account data
and private strategy code; none was found. Each has the Apache-2.0 header.
Private units, generic bodies, internal components and external packages are
not published.

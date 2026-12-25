# MARKET-DOC-028 — Adopt ada-gnatdoc-enhancer 0.1.10

Moves the documentation build from enhancer 0.1.9 to 0.1.10, the newest
official release when this was done (0.1.11 was not published). Campaign
report: [MARKET-DOC-CAMPAIGN-006](MARKET-DOC-CAMPAIGN-006.md).

## Release identity

| Item | Value |
| --- | --- |
| Release | `v0.1.10` of zackboll/ada-gnatdoc-enhancer, published 2026-12-19T03:22:07Z |
| Release commit | `9dbc8bc91a0f916d033c62a5f2e106bf44036e2a` |
| Wheel SHA-256 | `a330ad5f13ebef89032af80ea6ce170caf4ce78ea0e845e32d4659807ec1c553` |
| Source archive SHA-256 | `136addc931f5124abe8d1ff1bb3fa8647f745bb31b3130c01cbad8e215e0dc42` |
| `release-provenance.json` SHA-256 | `85b317c2d7f08b2a1d5c0b51154550684bf60e43b6a1d714426696ad0d59d28d` |
| Source-view pin script SHA-256 | `73c7b4f6418daf6cb14255ed44abd1923039ffeff24cc7ac56280f147affe296` |

The wheel and source archive digests equal the release's `SHA256SUMS`.
`docs/gnatdoc/toolchain.json` pins them together with the renderer packages
and the source-view pin script, which comes from the pinned source archive.
There are no local patches and no unpublished code.

## Qualification on the existing scope

The ten packages published before were built with both versions first:

| | 0.1.9 | 0.1.10 |
| --- | --- | --- |
| Packages, guides, search records | 10, 77, 161 | 10, 77, 161 (index unchanged) |
| Declaration links | 75 | 75 |
| Body links | 47 of 55 | 55 of 55 |
| `docs-check`, `docs-guard`, `docs-browser` | pass | pass |

The eight added body links are the cases reported as U9 and U10.

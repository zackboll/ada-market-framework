# SPDX-License-Identifier: Apache-2.0
"""Documentation coverage measured from pristine GNATdoc 26 HTML.

GNATdoc decides which comment it attaches to which declaration, so the
rendered native pages are the authority for *presence*. Each gap receives a
line-number-free identity so that a committed baseline can reject new gaps
without requiring the existing backlog to be completed first.

Presence is not quality. A present description is additionally flagged when
it is only the license header or when GNATdoc attached the same comment to
the package and to its first declaration. Whether prose meets the repository
documentation standard is a separate manual review recorded in
``docs/gnatdoc-campaign-progress.md``.
"""
from __future__ import annotations

import html
import re
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

H1 = re.compile(r"<h1>(.*?)</h1>", re.S)
H3_LIST = re.compile(r"<h3>(.*?)</h3><ul>(.*?)</ul>", re.S)
ANCHOR = re.compile(r"<a href=#([0-9a-f]{64})>")
SECTION = re.compile(r"<h4 id=([0-9a-f]{64})>(.*?)</h4>", re.S)
CODE = re.compile(r"<pre class=ada-code-snippet><code>(.*?)</code></pre>", re.S)
GROUP = re.compile(r"<h5>(.*?)</h5><dl>(.*?)</dl>", re.S)
ITEM = re.compile(r"<dt>(.*?)<dd>(.*?)(?=<dt>|\Z)", re.S)
TAG = re.compile(r"<[^>]+>")
SPDX = re.compile(r"^SPDX-License-Identifier:", re.I)

#: GNATdoc 26 entity-list headings mapped to inventory categories.
CATEGORIES = {
    "Exceptions": "exceptions",
    "Simple Types": "types",
    "Record Types": "types",
    "Interface Types": "types",
    "Tagged Types": "types",
    "Access Types": "types",
    "Array Types": "types",
    "Subtypes": "types",
    "Constants": "constants",
    "Subprograms": "subprograms",
    "Generic Instantiations": "instantiations",
    "Generic formal parameters": "generic formals",
}
#: GNATdoc 26 element headings mapped to element kinds.
ELEMENTS = {
    "Parameters": "parameter",
    "Return Value": "return value",
    "Record fields": "component",
    "Enumeration Literal": "literal",
    "Raised exceptions": "exception",
}
CATEGORY_ORDER = ("types", "constants", "exceptions", "subprograms", "instantiations", "generic formals")
ELEMENT_ORDER = ("parameter", "return value", "component", "literal")


class NativeShapeError(ValueError):
    """The native page has a structure this model does not recognize."""


def text(markup: str) -> str:
    return " ".join(html.unescape(TAG.sub(" ", markup)).split())


@dataclass
class Element:
    kind: str
    name: str
    documented: bool


@dataclass
class Entry:
    name: str
    anchor: str
    category: str
    signature: str
    description: str
    elements: list[Element] = field(default_factory=list)

    @property
    def key(self) -> str:
        """Identity without line numbers: types by name, callables by profile."""
        if self.category in {"subprograms", "generic formals"}:
            return self.signature.rstrip(";")
        if self.category == "types":
            words = self.signature.split()
            return " ".join(words[:2]) if words[:1] in (["type"], ["subtype"]) else f"type {self.name}"
        singular = {"constants": "constant", "exceptions": "exception",
                    "instantiations": "instantiation"}[self.category]
        return f"{singular} {self.name}"


@dataclass
class Page:
    package: str
    file: str
    description: str
    entries: list[Entry]


def parse_page(markup: str, file: str) -> Page:
    heading = H1.findall(markup)
    if len(heading) != 1:
        raise NativeShapeError(f"{file}: expected exactly one package heading")
    package = text(heading[0])
    entities, _, rest = markup.partition("<h2>Description</h2>")
    if not rest:
        raise NativeShapeError(f"{file}: missing Description section")
    categories: dict[str, str] = {}
    for title, items in H3_LIST.findall(entities):
        title = text(title)
        if title not in CATEGORIES:
            raise NativeShapeError(f"{file}: unsupported GNATdoc entity category {title!r}")
        for anchor in ANCHOR.findall(items):
            categories[anchor] = CATEGORIES[title]
    first = rest.find("<h4 ")
    description = text(rest if first < 0 else rest[:first])
    sections = list(SECTION.finditer(rest))
    entries = []
    for index, match in enumerate(sections):
        end = sections[index + 1].start() if index + 1 < len(sections) else len(rest)
        body = rest[match.end():end]
        code = CODE.search(body)
        if code is None or match[1] not in categories:
            raise NativeShapeError(f"{file}: unsupported declaration section {text(match[2])!r}")
        after = body[code.end():]
        groups = list(GROUP.finditer(after))
        prose = after[:groups[0].start()] if groups else after
        entry = Entry(text(match[2]), match[1], categories[match[1]],
                      " ".join(html.unescape(code[1]).split()), text(prose))
        for group in groups:
            title = text(group[1])
            if title not in ELEMENTS:
                raise NativeShapeError(f"{file}: unsupported element heading {title!r}")
            kind = ELEMENTS[title]
            if kind == "return value":
                entry.elements.append(Element(kind, "", bool(text(group[2].replace("<dd>", "", 1)))))
                continue
            for name, value in ITEM.findall(group[2]):
                entry.elements.append(Element(kind, text(name), bool(text(value))))
        entries.append(entry)
    if len(categories) != len(entries):
        raise NativeShapeError(f"{file}: entity list and declaration sections disagree")
    return Page(package, file, description, entries)


def read_site(api: Path) -> dict[str, Page]:
    pages = {}
    for path in sorted(api.glob("*.html")):
        if path.name == "index.html":
            continue
        page = parse_page(path.read_text(encoding="utf-8"), path.name)
        if page.package in pages:
            raise NativeShapeError(f"duplicate native package page: {page.package}")
        pages[page.package] = page
    return pages


def description_state(page: Page) -> str:
    """``absent``, ``license-header``, ``shared-with-declaration`` or ``present``."""
    if not page.description:
        return "absent"
    if SPDX.match(page.description):
        return "license-header"
    if any(e.description == page.description for e in page.entries):
        return "shared-with-declaration"
    return "present"


@dataclass
class Measurement:
    gaps: list[str]
    packages: dict[str, dict]
    warnings_expected: Counter


def measure(pages: dict[str, Page]) -> Measurement:
    """Count documented/total by package, category and element kind."""
    gaps: list[str] = []
    summary: dict[str, dict] = {}
    expected: Counter = Counter()
    for package in sorted(pages):
        page = pages[package]
        state = description_state(page)
        row = {"description": state,
               "declarations": {c: [0, 0] for c in CATEGORY_ORDER},
               "elements": {e: [0, 0] for e in ELEMENT_ORDER},
               "flags": Counter()}
        if state != "present":
            gaps.append(f"{package} | package | description ({state})" if state != "absent"
                        else f"{package} | package | description")
        for entry in page.entries:
            cell = row["declarations"][entry.category]
            cell[1] += 1
            if entry.description:
                cell[0] += 1
                if SPDX.match(entry.description):
                    row["flags"]["license-header"] += 1
                if state == "shared-with-declaration" and entry.description == page.description:
                    row["flags"]["shared-with-package"] += 1
            else:
                gaps.append(f"{package} | {entry.key} | description")
                expected[(package, "entity", entry.name.lower())] += 1
            for element in entry.elements:
                if element.kind not in row["elements"]:
                    continue
                cell = row["elements"][element.kind]
                cell[1] += 1
                if element.documented:
                    cell[0] += 1
                    continue
                label = element.kind if element.kind == "return value" else f"{element.kind} {element.name}"
                gaps.append(f"{package} | {entry.key} | {label}")
                name = entry.name if element.kind == "return value" else element.name
                expected[(package, element.kind, name.lower())] += 1
        row["flags"] = dict(row["flags"])
        summary[package] = row
    duplicates = [g for g, n in Counter(gaps).items() if n > 1]
    if duplicates:
        raise NativeShapeError(f"ambiguous gap identities: {duplicates}")
    return Measurement(sorted(gaps), summary, expected)


def ratchet(gaps: list[str], baseline: list[str]) -> tuple[list[str], list[str]]:
    """Return (new gaps, baseline entries that are no longer gaps)."""
    current, accepted = set(gaps), set(baseline)
    return sorted(current - accepted), sorted(accepted - current)


def read_baseline(path: Path) -> list[str]:
    lines = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line and not line.startswith("#"):
            lines.append(line)
    if len(lines) != len(set(lines)):
        raise ValueError(f"{path}: duplicate baseline entries")
    return lines


BASELINE_HEADER = """\
# GNATdoc documentation gap baseline (MARKET-DOC-001).
#
# One accepted gap per line: <package> | <declaration> | <missing item>.
# Generated by `alr -n exec -- make docs-coverage-baseline` from pristine GNATdoc output.
# `make docs-coverage` fails when a gap is missing from this list (a new or
# changed public declaration without documentation) and when a listed gap no
# longer exists (remove it). Additions need a reviewer-approved reason; see
# docs/documentation-standard.md.
"""


def write_baseline(path: Path, gaps: list[str]) -> None:
    path.write_text(BASELINE_HEADER + "".join(g + "\n" for g in sorted(gaps)), encoding="utf-8")

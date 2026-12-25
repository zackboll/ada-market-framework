# SPDX-License-Identifier: Apache-2.0
"""Independent checks of Ada source browsing (MARKET-DOC-021A, 021B, 022).

The enhancer publishes complete source files only against reviewed input
evidence: a committed manifest of the pristine GNATdoc output and of the
eligible specification (and, in schema 2, body) files, pinned by its SHA-256
in ``docs/gnatdoc/enhance.toml``. This module does not reuse the enhancer. It

* recomputes which files are eligible and their digests, and compares them,
  and the pristine GNATdoc output, with the committed evidence, so that a
  stale or substituted manifest is reported by file (``evidence_problems``,
  ``native_problems``);
* reads the published source pages as a browser would: each code element must
  hold exactly the file's text, with one ``#L<n>`` anchor per line
  (``page_problems``);
* checks every "View source", "View specification" and "View body" link
  against this repository's own scanner: a specification link must land on
  the line of the declaration whose profile the package page shows under
  that heading (so overloads cannot be swapped), and a body link on the
  only subprogram body in the file with the same kind, name and profile
  tokens. A link this check cannot confirm is a failure; a declaration
  without a link is listed, not failed, because the enhancer omits links it
  cannot establish (``SourceFacts.unlinked``).

Like the rest of the documentation tooling it is lexical, not an Ada
compiler; the functional builds compile the same sources.
"""
from __future__ import annotations

import hashlib
import json
import posixpath
import re
from collections import Counter
from dataclasses import dataclass, field
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

import ada_specs

MODES = {1: "public-specifications", 2: "public-specifications-and-bodies"}
FIELDS = {1: {"schema_version", "files", "sources"},
          2: {"schema_version", "mode", "files", "sources", "bodies"}}
SETTINGS = {"schema_version", "mode", "native_manifest", "native_manifest_sha256"}
SHA = re.compile(r"[0-9a-f]{64}")
NATIVE_FILE = re.compile(r"api/(?:index\.html|gnatdoc\.css|[0-9a-f]{64}\.html)")
SOURCE_CSS = "api/gnatdoc-source.css"
#: Rendered declarations the enhancer gives no specification link (exceptions,
#: named numbers, package instantiations); listed by ``unlinked``.
LINK_TEXTS = {1: ("View source",), 2: ("View specification", "View body")}
#: The one link of every source page to its package's reference page (enhancer
#: 0.1.10, MARKET-DOC-028); it works without the API frame or JavaScript.
RETURN_TEXT = "Back to API documentation"
#: How to refresh the evidence; appended once to every evidence failure.
PIN_HINT = ("refresh it with `make docs-source-pin`, review the candidate report, then `make "
            "docs-source-pin-adopt` and commit the evidence with docs/gnatdoc/enhance.toml for "
            "independent review (docs/api-documentation.md#source-browsing)")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


@dataclass(frozen=True)
class Settings:
    """The ``[source_view]`` table of the enhancer configuration."""
    schema: int
    mode: str
    manifest: str
    sha256: str


def settings(config: dict) -> Settings | None:
    """Return the source-view settings of a parsed configuration, or None if
    source browsing is disabled. Raises ValueError for an invalid table."""
    table = config.get("source_view")
    if table is None:
        return None
    if not isinstance(table, dict) or set(table) != SETTINGS:
        raise ValueError(f"[source_view] needs exactly {sorted(SETTINGS)}")
    schema = table["schema_version"]
    if type(schema) is not int or MODES.get(schema) != table["mode"]:
        raise ValueError(f"[source_view] schema {schema!r} with mode {table['mode']!r} is not "
                         "a supported pair")
    manifest, digest = table["native_manifest"], table["native_manifest_sha256"]
    if not (isinstance(manifest, str) and re.fullmatch(r"[A-Za-z0-9_./-]+\.json", manifest)
            and ".." not in manifest.split("/")) or not (isinstance(digest, str)
                                                         and SHA.fullmatch(digest)):
        raise ValueError("[source_view] needs a project-relative .json manifest and a SHA-256")
    return Settings(schema, table["mode"], manifest, digest)


# -- eligibility and evidence -------------------------------------------------

def eligible(root: Path, directories: list[str]) -> tuple[dict[str, str], dict[str, str]]:
    """Specification and body files eligible for source browsing, mapped to
    their package names: every public library package specification directly
    in ``directories``, generic ones included, and every body of a public
    package that is not generic, in the same directory as its specification.
    The enhancer never publishes the body of a generic package."""
    specs: dict[str, str] = {}
    bodies: dict[str, str] = {}
    for directory in directories:
        folder = root / directory
        packages: dict[str, str] = {}
        for path in sorted(folder.glob("*.ads")):
            unit = ada_specs.scan(path, root)
            if unit.kind in ("package", "generic package") and not unit.private_unit:
                specs[path.relative_to(root).as_posix()] = unit.name
                if unit.kind == "package":
                    packages[unit.name.lower()] = unit.name
        for path in sorted(folder.glob("*.adb")):
            name = path.relative_to(root).as_posix()
            body = ada_specs.scan_body(path.read_text(encoding="utf-8"), name)
            if body.kind == "package body" and body.name.lower() in packages:
                bodies[name] = packages[body.name.lower()]
    return specs, bodies


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def load_evidence(root: Path, setting: Settings) -> tuple[dict | None, list[str]]:
    """Read the committed evidence; report a missing file, a digest that the
    configuration does not pin, and any field outside the schema."""
    path = root / setting.manifest
    if path.is_symlink() or not path.is_file():
        return None, [f"{setting.manifest}: source-view evidence is missing"]
    raw = path.read_bytes()
    problems = []
    if sha256(raw) != setting.sha256:
        problems.append(f"docs/gnatdoc/enhance.toml pins source-view evidence {setting.sha256[:12]}, "
                        f"but {setting.manifest} has SHA-256 {sha256(raw)[:12]}")
    try:
        data = json.loads(raw, object_pairs_hook=_unique)
    except ValueError as error:
        return None, problems + [f"{setting.manifest}: invalid JSON ({error})"]
    if not isinstance(data, dict) or set(data) != FIELDS[setting.schema] \
            or data.get("schema_version") != setting.schema \
            or (setting.schema == 2 and data.get("mode") != MODES[2]):
        shown = sorted(data) if isinstance(data, dict) else type(data).__name__
        return None, problems + [f"{setting.manifest}: not schema-{setting.schema} source-view "
                                 f"evidence (fields {shown})"]
    files = data["files"]
    if not isinstance(files, dict) or not all(
            isinstance(k, str) and NATIVE_FILE.fullmatch(k) and isinstance(v, str)
            and SHA.fullmatch(v) for k, v in files.items()):
        problems.append(f"{setting.manifest}: invalid native GNATdoc file inventory")
    return data, problems


def inventory_problems(kind: str, pinned, found: dict[str, str], schema: int, root: Path,
               manifest: str) -> list[str]:
    if not isinstance(pinned, dict):
        return [f"{manifest}: invalid {kind} inventory"]
    problems = [f"{path}: eligible {kind} of {found[path]} is not in {manifest}"
                for path in sorted(found.keys() - pinned.keys())]
    problems += [f"{manifest}: {path} is not an eligible {kind} in this tree"
                 for path in sorted(pinned.keys() - found.keys())]
    for path in sorted(pinned.keys() & found.keys()):
        entry = pinned[path]
        if schema == 1:
            digest, package = entry, found[path]
        elif isinstance(entry, dict) and set(entry) == {"package", "sha256"}:
            digest, package = entry["sha256"], entry["package"]
        else:
            problems.append(f"{manifest}: {path} needs exactly package and sha256")
            continue
        if package != found[path]:
            problems.append(f"{manifest}: {path} is recorded for package {package}, but the file "
                            f"declares {found[path]}")
        now = sha256((root / path).read_bytes())
        if digest != now:
            problems.append(f"{path}: changed since its source-view evidence was reviewed "
                            f"(pinned {str(digest)[:12]}, now {now[:12]})")
    return problems


def evidence_problems(root: Path, setting: Settings, directories: list[str]
                      ) -> tuple[dict | None, list[str]]:
    """Compare the committed evidence with the eligible files of this tree.
    Needs only Python: ``docs-guard`` runs it without GNATdoc."""
    data, problems = load_evidence(root, setting)
    if data is None:
        return None, problems
    specs, bodies = eligible(root, directories)
    problems += inventory_problems("specification", data["sources"], specs, setting.schema, root,
                           setting.manifest)
    if setting.schema == 2:
        problems += inventory_problems("body", data["bodies"], bodies, 2, root, setting.manifest)
    return data, problems


class _Heading(HTMLParser):
    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.text, self._in = "", False
        self.feed(markup)

    def handle_starttag(self, tag, attrs):
        self._in = self._in or tag == "h1"

    def handle_endtag(self, tag):
        if tag == "h1":
            self._in = False

    def handle_data(self, data):
        if self._in:
            self.text += data


def native_problems(native: Path, data: dict, manifest: str) -> list[str]:
    """Compare the pristine GNATdoc ``api`` output with the pinned inventory;
    changed package pages are named by their package."""
    observed = {p.relative_to(native).as_posix(): sha256(p.read_bytes())
                for p in sorted((native / "api").rglob("*")) if p.is_file()}
    pinned = data["files"]
    problems = []
    for name in sorted(observed.keys() | pinned.keys()):
        if observed.get(name) == pinned.get(name):
            continue
        what = ("is new" if name not in pinned else "is gone" if name not in observed
                else "changed")
        label = ""
        if name in observed and name.endswith(".html") and name != "api/index.html":
            heading = _Heading((native / name).read_text(encoding="utf-8")).text.strip()
            label = f" ({heading})" if heading else ""
        problems.append(f"pristine GNATdoc output {name}{label} {what} since {manifest} was "
                        "reviewed")
    return problems


# -- published pages ----------------------------------------------------------

def source_lines(text: str) -> list[str]:
    """The physical lines of ``text``, each with its LF; no empty line is
    invented after a final newline."""
    lines = text.split("\n")
    result = [line + "\n" for line in lines[:-1]]
    if lines[-1]:
        result.append(lines[-1])
    return result


class _SourcePage(HTMLParser):
    """Text of each ``source-line`` of the code element, and links elsewhere."""

    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.h1 = ""
        self.samp = ""
        self.ids: list[str] = []
        self.lines: list[str] = []
        self.anchors: list[tuple[str | None, str | None, str]] = []   # href, aria, text
        self.links: list[tuple[str, str]] = []      # (href, text) outside the code
        self.code = ""
        self.problems: list[str] = []
        self._stack: list[str] = []
        self._capture: str | None = None
        self._in_code = 0
        self._line_depth: int | None = None
        self._anchor: list | None = None
        self._link: list | None = None
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        keys = dict(attrs)
        if tag == "script" or any(k.startswith("on") for k in keys):
            self.problems.append(f"script or event handler <{tag}>")
        if tag in ("h1", "samp"):
            self._capture = tag
        if tag == "code" and self._stack[-1:] == ["pre"] and not self._in_code:
            self._in_code += 1
        elif self._in_code:
            if tag == "span" and keys.get("class") == "source-line":
                if self._line_depth is not None:
                    self.problems.append("nested source lines")
                self._line_depth = len(self._stack)
                self.ids.append(keys.get("id", ""))
                self.lines.append("")
            elif tag == "a":
                if keys.get("class") != "source-line-number" or self._line_depth is None:
                    self.problems.append(f"link inside the source text: {keys.get('href')}")
                self._anchor = [keys.get("href"), keys.get("aria-label"), ""]
            elif tag not in ("span",):
                self.problems.append(f"unexpected <{tag}> inside the source text")
            elif tag == "span" and not re.fullmatch(r"ada-[a-z]+", keys.get("class") or ""):
                self.problems.append(f"unexpected span class {keys.get('class')!r} in the source")
        elif tag == "a" and keys.get("href") is not None:
            self._link = [keys["href"], ""]
        if tag not in ("meta", "link", "br"):
            self._stack.append(tag)

    def handle_endtag(self, tag):
        if tag in ("meta", "link", "br"):
            return
        while self._stack and self._stack[-1] != tag:
            self._stack.pop()
        if self._stack:
            self._stack.pop()
        if tag == self._capture:
            self._capture = None
        if self._in_code:
            if tag == "a" and self._anchor is not None:
                self.anchors.append(tuple(self._anchor))
                self._anchor = None
            if tag == "span" and self._line_depth == len(self._stack):
                self._line_depth = None
            if tag == "code":
                self._in_code -= 1
        elif tag == "a" and self._link is not None:
            self.links.append(tuple(self._link))
            self._link = None

    def handle_data(self, data):
        if self._capture == "h1":
            self.h1 += data
        elif self._capture == "samp":
            self.samp += data
        if self._in_code:
            if self._anchor is not None:
                self._anchor[2] += data
                return
            self.code += data
            if self._line_depth is None:
                if data:
                    self.problems.append("source text outside a numbered line")
            else:
                self.lines[-1] += data
        elif self._link is not None:
            self._link[1] += data


class _PackagePage(HTMLParser):
    """Headings of a package page with their source links and snippet text."""

    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.entries: list[dict] = []
        self._heading: dict | None = None
        self._link: list | None = None
        self._snippet: dict | None = None
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        keys = dict(attrs)
        if tag in ("h1", "h4"):
            self._heading = {"tag": tag, "id": keys.get("id"), "name": "", "links": [],
                             "snippet": None}
            self.entries.append(self._heading)
        elif tag == "a" and keys.get("class") == "view-source" and self.entries:
            self._link = [keys.get("href", ""), ""]
        elif tag == "pre" and keys.get("class") == "ada-code-snippet" and self.entries \
                and self.entries[-1]["snippet"] is None:
            self._snippet = self.entries[-1]
            self._snippet["snippet"] = ""

    def handle_endtag(self, tag):
        if tag in ("h1", "h4"):
            self._heading = None
        elif tag == "a" and self._link is not None:
            self.entries[-1]["links"].append((self._link[0], self._link[1].strip()))
            self._link = None
        elif tag == "pre":
            self._snippet = None

    def handle_data(self, data):
        if self._heading is not None:
            self._heading["name"] += data
        if self._link is not None:
            self._link[1] += data
        if self._snippet is not None:
            self._snippet["snippet"] += data


def unit_line(text: str, name: str, body: bool) -> int | None:
    """Line of the defining name of ``package [body] <name> is``."""
    tokens = ada_specs.code_tokens(text)
    parts = name.lower().split(".")
    for i, token in enumerate(tokens):
        if token.low != "package":
            continue
        j = i + 1
        if body:
            if j >= len(tokens) or tokens[j].low != "body":
                continue
            j += 1
        words = [t.low for t in tokens[j:j + 2 * len(parts) - 1]]
        if words[::2] == parts and all(w == "." for w in words[1::2]):
            return tokens[j].line
    return None


def _profile(code: tuple[str, ...] | list[str]) -> tuple[list[str], str]:
    """Split declaration tokens after the defining name into the profile and
    what ends it: ``;``, ``is``, ``renames`` or an aspect ``with``."""
    depth, profile = 0, []
    for index, word in enumerate(code):
        if word == "(":
            depth += 1
        elif word == ")":
            depth -= 1
        elif depth == 0 and word in (";", "is", "renames", "with"):
            follow = code[index + 1] if index + 1 < len(code) else ""
            return profile, f"{word} {follow}".strip()
        profile.append(word)
    return profile, ""


def snippet_tokens(text: str) -> list[str]:
    """Lower-case tokens of a rendered declaration; GNATdoc's ellipsis is one."""
    parts = [[t.low for t in ada_specs.code_tokens(part)] for part in text.split("\u2026")]
    result = parts[0]
    for part in parts[1:]:
        result += ["\u2026"] + part
    return result


def abbreviated(declaration: ada_specs.Declaration) -> list[str] | None:
    """GNATdoc 26.0.0's rendering of an enumeration of more than ten
    literals: the first eight, an ellipsis and the last. Each other literal
    leaves its comma behind (enhancer finding P1). None for anything else."""
    literals = [name.lower() for name in declaration.literals]
    code = list(declaration.code)
    head = code[:4]
    if len(literals) <= 10 or head != ["type", declaration.name.lower(), "is", "("] \
            or code != head + [t for name in literals for t in (name, ",")][:-1] + [")", ";"]:
        return None
    shown = [t for name in literals[:8] for t in (name, ",")]
    return head + shown + [","] * (len(literals) - 10) + ["\u2026", ",", literals[-1], ")", ";"]


def rendered_code(declaration: ada_specs.Declaration) -> list[list[str]]:
    """The token sequences GNATdoc 26.0.0 can show for ``declaration``: its
    code; a subprogram without its final semicolon, its overriding indicator
    and ``is abstract`` or ``is null``; a renaming without the renamed name;
    or an abbreviated enumeration."""
    code = list(declaration.code)
    shown = [code, code[:-1] if code[-1:] == [";"] else code]
    if declaration.category == "subprogram":
        start = 2 if code[:1] == ["not"] else 1 if code[:1] == ["overriding"] else 0
        plain = shown[1][start:]
        shown.append(plain)
        if plain[-2:] in (["is", "abstract"], ["is", "null"]):
            shown.append(plain[:-2])
    if declaration.category == "renaming" and "renames" in code:
        shown.append(code[:code.index("renames")])
    short = abbreviated(declaration)
    return shown + ([short] if short else [])


#: What follows ``is`` when a subprogram or package has no nested region here.
_NO_REGION = ("new", "separate", "abstract", "null", "(", "[", "<>")


def nesting(words: list[str]) -> list[tuple[str | None, ...]]:
    """The constructs that are open around each token of a library unit,
    outermost first: a package by its name, anything else as None.

    Context clauses and the unit's own header have none, and the unit's
    declarations have one; a nested unit, record, block or statement adds one.
    Every ``end`` must close the construct it names; anything else raises
    ``ValueError``, so no conclusion rests on a misread file."""
    around: list[tuple[str | None, ...]] = []
    stack: list[list] = []           # [kind, name, whether its ``begin`` was seen, package name]
    header: list | None = None       # a unit header whose ``is`` or ``;`` is pending
    parens = skip = 0
    for i, word in enumerate(words):
        around.append(tuple(entry[3] for entry in stack))
        before = words[i - 1] if i else ";"
        after = words[i + 1] if i + 1 < len(words) else ""
        if skip:
            skip -= 1
        elif word in ("(", "["):
            parens += 1
        elif word in (")", "]"):
            parens -= 1
            if parens < 0:
                raise ValueError(f"unmatched {word}")
        elif parens:
            continue
        elif word == "end":
            if not stack:
                raise ValueError("an end closes nothing")
            kind, name, *_ = stack.pop()
            if after in ("if", "case", "loop", "record", "select"):
                if kind != after:
                    raise ValueError(f"end {after} closes a {kind}")
                skip = 1
            elif after in ("return", "do"):
                if kind != "do":
                    raise ValueError(f"end {after} closes a {kind}")
                skip = 1
            else:
                if kind not in ("unit", "block", "do"):
                    raise ValueError(f"end {after} closes a {kind}")
                closing = ""
                while i + 1 + skip < len(words) and words[i + 1 + skip] != ";":
                    closing += words[i + 1 + skip]
                    skip += 1
                if name and closing and closing != name:
                    raise ValueError(f"end {closing} closes {name}")
        elif header is not None:
            if word in (";", "renames"):
                header = None
            elif word == "is":
                if after not in _NO_REGION or (header[0] == "task" and after == "new"):
                    stack.append(["unit", header[1], False, header[1] if header[0] == "package" else None])
                header = None
        elif word in ("package", "procedure", "function", "task", "protected", "entry"):
            if before in ("access", "with", "use") or after in ("interface", "procedure", "function") \
                    or (before == "protected" and word in ("procedure", "function")):
                continue
            j = i + 1 + (after in ("body", "type"))
            name = ""
            while j < len(words) and (re.fullmatch(r"\w+", words[j]) or words[j] == "."
                                      or words[j].startswith('"')) \
                    and words[j] not in ("is", "renames", "return", "with", "when"):
                name += words[j]
                j += 1
            header = ["task" if word in ("task", "protected") else word, name]
        elif word in ("if", "case", "loop", "select"):
            stack.append([word, "", False, None])
        elif word == "record" and before != "null":
            stack.append(["record", "", False, None])
        elif word == "do":
            stack.append(["do", "", False, None])
        elif word == "declare":
            stack.append(["block", "", False, None])
        elif word == "begin":
            if stack and stack[-1][0] in ("unit", "block") and not stack[-1][2]:
                stack[-1][2] = True
            else:
                stack.append(["block", "", True, None])
    if stack or parens or header:
        raise ValueError("the unit does not end")
    return around


class _View:
    """What names mean at the level of one package: its declarations and
    those of its ancestors, innermost first, and the ``with`` and ``use``
    clauses that apply there. Clauses and renamings inside nested units do
    not apply and are not read."""

    def __init__(self, levels: list[tuple[tuple[str, ...], list[str]]]):
        self.ancestors = [ancestor for ancestor, _ in levels]
        self.units = set(self.ancestors)
        self.declared: dict[tuple[str, ...], set[str]] = {a: set() for a in self.ancestors}
        self.renamings: dict[tuple[str, ...], dict[str, set[tuple[str, ...]]]] = {
            a: {} for a in self.ancestors}
        uses: list[tuple[str, ...]] = []
        for ancestor, texts in levels:
            for text in texts:
                uses += self._read(ancestor, [t.low for t in ada_specs.code_tokens(text)])
        self.used = {self.package(name) for name in uses} - {None}

    def _read(self, ancestor: tuple[str, ...], words: list[str]) -> list[tuple[str, ...]]:
        uses = []
        for i, (word, around) in enumerate(zip(words, nesting(words))):
            depth = len(around)
            if depth > 1:
                continue
            before = words[i - 1] if i else ";"
            after = words[i + 1:i + 3]
            if word == "with" and depth == 0 and before in (";", "limited", "private") \
                    and after[:1] not in (["procedure"], ["function"], ["package"]):
                for name in self._names(words, i + 1):
                    self.units.update(name[:n] for n in range(1, len(name) + 1))
            elif word == "use" and before in (";", "is", "private") \
                    and after[:1] not in (["type"], ["all"]):
                uses += self._names(words, i + 1)
            elif word == "package" and depth == 1 and after[:1] != ["body"]:
                if after[1:] == ["renames"]:
                    self.renamings[ancestor].setdefault(after[0], set()).update(
                        self._names(words, i + 3))
                else:
                    self.declared[ancestor].add(after[0])
            elif word in ("type", "subtype") and before not in ("use", "all"):
                self.declared[ancestor].add(after[0])
        return uses

    @staticmethod
    def _names(words: list[str], start: int) -> list[tuple[str, ...]]:
        """The comma-separated names from ``start`` to the next semicolon."""
        end = words.index(";", start) if ";" in words[start:] else len(words)
        names = [tuple(n.split(".")) for n in "".join(words[start:end]).split(",")]
        return [n for n in names if all(re.fullmatch(r"\w+", part) for part in n)]

    def package(self, name: tuple[str, ...], hops: int = 0) -> tuple[str, ...] | None:
        """The full name of the package that ``name`` denotes; None if its
        first part has two meanings in one region."""
        for ancestor in self.ancestors:
            targets = self.renamings[ancestor].get(name[0], set())
            if targets:
                if len(targets) > 1 or name[0] in self.declared[ancestor] or hops > 8:
                    return None
                target = self.package(next(iter(targets)), hops + 1)
                return None if target is None else target + name[1:]
            if name[0] in self.declared[ancestor] or ancestor + name[:1] in self.units:
                return ancestor + name
        return name

    def direct(self, name: str) -> tuple[str, ...]:
        """The full name of a type written without a prefix, or only its own
        name if no package of the hierarchy declares it."""
        for ancestor in self.ancestors:
            if name in self.declared[ancestor]:
                return (*ancestor, name)
        return (name,)

    def canonical(self, profile: list[str]) -> list[tuple[str, ...] | None]:
        """``profile`` as one item per name or symbol, every name written in
        full; parameter names stay as they are."""
        items: list[tuple[str, ...] | None] = []
        i = 0
        while i < len(profile):
            before = profile[i - 1] if i else ""
            name = [profile[i]]
            while re.fullmatch(r"\w+", profile[i]) and profile[i + 1:i + 2] == ["."]:
                i += 2
                name.append(profile[i])
            if len(name) > 1:
                prefix = self.package(tuple(name[:-1]))
                items.append(None if prefix is None else (*prefix, name[-1]))
            elif before in ("(", ";", ",") and profile[i + 1:i + 2] in ([":"], [","]):
                items.append((name[0],))
            else:
                items.append(self.direct(name[0]))
            i += 1
        return items


class Scope:
    """Decides whether a profile in a package body is the one that the
    package's specification declares, although the two may name the same
    package differently.

    ``specs`` holds the text of the package's specification and of its
    ancestors' specifications by lower-case package name. A name that cannot
    be resolved never matches a different one."""

    def __init__(self, package: str, specs: dict[str, str], body: str):
        parts = package.lower().split(".")
        names = [".".join(parts[:n]) for n in range(len(parts), 0, -1)]
        levels = [(tuple(n.split(".")), [specs[n]] if n in specs else []) for n in names]
        self.spec = _View(levels)
        self.body = _View([(levels[0][0], levels[0][1] + [body])] + levels[1:])

    def same(self, wanted: list[str], found: list[str]) -> bool:
        """Whether ``found``, read in the body, is the profile ``wanted`` of
        the specification. A name without a prefix matches one with a prefix
        only if that package is used at this level."""
        left, right = self.spec.canonical(wanted), self.body.canonical(found)
        return len(left) == len(right) and all(
            a is not None and b is not None and (
                a == b or a[-1] == b[-1] and (
                    len(a) == 1 < len(b) and b[:-1] in self.spec.used
                    or len(b) == 1 < len(a) and a[:-1] in self.body.used))
            for a, b in zip(left, right))


def body_lines(tokens: list[ada_specs.Token], declaration: ada_specs.Declaration,
               scope: Scope | None = None,
               around: list[tuple[str | None, ...]] | None = None) -> list[int]:
    """Lines of the defining names of the subprogram bodies in the package
    that declares ``declaration``, the library package or one nested in it,
    (ordinary, null or expression functions) whose kind and name equal those
    of ``declaration`` and whose profile has the same tokens or, given a
    ``scope``, the same meaning. ``scope`` describes the library package's
    own level, so in a nested package only identical tokens match. Local
    subprograms, declarations, stubs, renamings, instantiations and
    access-to-subprogram types are not such bodies. ``around`` is
    ``nesting`` of the tokens, if already known."""
    code = list(declaration.code)
    code = code[2 if code[:1] == ["not"] else 1 if code[:1] == ["overriding"] else 0:]
    if len(code) < 2 or code[0] not in ("procedure", "function"):
        return []
    wanted, _ = _profile(code[2:])
    words = [t.low for t in tokens]
    around = nesting(words) if around is None else around
    nested = tuple(part.lower() for part in declaration.scope[1:])
    if nested:
        scope = None
    found = []
    for i in range(len(tokens) - 1):
        if len(around[i]) != 1 + len(nested) or around[i][1:] != nested or words[i] != code[0] or words[i + 1] != code[1] \
                or (i and words[i - 1] == "access"):
            continue
        profile, end = _profile(words[i + 2:])
        if not end.startswith("is ") or not (scope.same(wanted, profile) if scope
                                             else profile == wanted):
            continue
        if end.split()[1] in ("separate", "new", "abstract", "<>"):
            continue
        found.append(tokens[i + 1].line)
    return found


#: Kinds of declaration that enhancer 0.1.10 never links to their specification.
UNLINKED_KINDS = frozenset({"exception", "package", "generic formal", "named number", "operator"})

#: The reason that is about the enhancer rather than the declaration.
UNRESOLVED = "unsupported or unresolved profile"

#: Why a visible operation has no "View body" link, from the repository's own
#: scan of the source, and the reasons the enhancer may record for each
#: (``body_omission`` in api/presentation.json). A different reason means that
#: the two readings of the source disagree, which is a failure (MARKET-DOC-029).
OMISSIONS = {
    "abstract declaration": {"specification-abstract"},
    "null declaration": {"specification-null"},
    "specification-only implementation": {"specification-expression"},
    "renaming": {"specification-renaming"},
    "generic package without a published body": {"no-qualified-package-body"},
    "package without a body": {"no-qualified-package-body"},
    UNRESOLVED: {"unsupported-or-unresolved-profile",
                 "implementation-expression"},
}


def omission(declaration: ada_specs.Declaration, unit: ada_specs.Unit, body: bool) -> str:
    """The category of a callable declaration without a body link; ``body``
    tells whether the package's body is published. A callable that has a
    published body file and no other excuse is unresolved, never excused."""
    if declaration.category == "renaming":
        return "renaming"
    for shape, category in (("abstract", "abstract declaration"), ("null", "null declaration"),
                            ("expression", "specification-only implementation")):
        if shape in declaration.modifiers:
            return category
    if unit.kind == "generic package":
        return "generic package without a published body"
    return UNRESOLVED if body else "package without a body"


@dataclass
class SourceFacts:
    pages: int = 0
    lines: int = 0
    spec_links: int = 0
    body_links: int = 0
    package_links: int = 0
    #: Rendered declarations with no specification link: (package, name, kind).
    unlinked: list[tuple[str, str, str]] = field(default_factory=list)
    #: Callable declarations with a specification but no body link (schema 2):
    #: (package, name, specification line, category from ``OMISSIONS``, number
    #: of bodies with the same kind, name and profile tokens).
    no_body_link: list[tuple[str, str, int, str, int]] = field(default_factory=list)
    #: Verified links per package: declarations, callables, bodies.
    packages: dict[str, dict[str, int]] = field(default_factory=dict)

    def as_json(self) -> dict:
        return {"source_pages": self.pages, "source_lines": self.lines,
                "source_package_links": self.package_links,
                "source_declaration_links": self.spec_links,
                "source_body_links": self.body_links,
                "source_unlinked_declarations": [list(x) for x in self.unlinked],
                "source_operations_without_body_link": [list(x) for x in self.no_body_link],
                "source_body_omissions": dict(sorted(Counter(
                    x[3] for x in self.no_body_link).items())),
                "source_packages": self.packages}


def expected_files(data: dict, schema: int) -> set[str]:
    """Published files that source browsing adds to the site."""
    paths = set(data["sources"]) | (set(data["bodies"]) if schema == 2 else set())
    return {SOURCE_CSS} | {f"api/source/{p}.html" for p in paths}


def recorded_omissions(site: Path) -> dict[tuple[str, int], str]:
    """The enhancer's reason for each missing body link: (file, line) -> reason."""
    path = site / "api/presentation.json"
    view = json.loads(path.read_text(encoding="utf-8")).get("source_view") if path.is_file() else None
    return {(entry["source"], d["line"]): d["body_omission"]
            for entry in (view or {}).get("files", []) for d in entry["declarations"]
            if "body_omission" in d}


def page_problems(site: Path, root: Path, setting: Settings, data: dict
                  ) -> tuple[list[str], SourceFacts]:
    """Verify the published source pages and every source link of the package
    pages against the source files and this repository's scanner."""
    problems: list[str] = []
    facts = SourceFacts()
    schema = setting.schema
    specs = dict(data["sources"]) if schema == 1 else {
        p: e["package"] for p, e in data["sources"].items()}
    if schema == 1:
        specs = {p: ada_specs.scan(root / p, root).name for p in specs}
    bodies = {p: e["package"] for p, e in data["bodies"].items()} if schema == 2 else {}
    recorded = recorded_omissions(site) if schema == 2 else {}
    texts: dict[str, str] = {}
    for path in sorted(specs.keys() | bodies.keys()):
        page = f"api/source/{path}.html"
        target = site / page
        raw = (root / path).read_bytes()
        text = texts[path] = raw.decode("utf-8")
        if not target.is_file():
            problems.append(f"{page}: missing source page for {path}")
            continue
        parsed = _SourcePage(target.read_text(encoding="utf-8"))
        facts.pages += 1
        problems += [f"{page}: {p}" for p in dict.fromkeys(parsed.problems)]
        if parsed.h1.strip() != path:
            problems.append(f"{page}: heading {parsed.h1.strip()!r} is not {path}")
        if parsed.samp.strip() != sha256(raw):
            problems.append(f"{page}: shows SHA-256 {parsed.samp.strip()[:12]}, not that of {path}")
        if parsed.code != text:
            problems.append(f"{page}: the code text differs from {path}")
        lines = source_lines(text)
        facts.lines += len(lines)
        if parsed.ids != [f"L{n}" for n in range(1, len(lines) + 1)]:
            problems.append(f"{page}: line anchors are not L1..L{len(lines)}")
        elif parsed.lines != lines:
            bad = next(n for n, (a, b) in enumerate(zip(parsed.lines, lines), 1) if a != b)
            problems.append(f"{page}: line L{bad} does not hold line {bad} of {path}")
        numbered = [(f"#L{n}", f"Line {n}", "") for n in range(1, len(lines) + 1)]
        if parsed.anchors != numbered:
            problems.append(f"{page}: each line needs exactly one empty #L<n> link labelled "
                            "\"Line <n>\"")
    units = {name.lower(): (path, ada_specs.scan(root / path, root)) for path, name in specs.items()}
    body_of = {name.lower(): path for path, name in bodies.items()}
    allowed: dict[str, set[tuple[str, int]]] = {}    # source page -> (target page, line)
    pairs: dict[str, set[tuple[int, int]]] = {}       # package -> (spec line, body line)
    reference: dict[str, str] = {}                    # package -> its reference page

    def link_target(href: str, base: str) -> tuple[str, int] | None:
        parts = urlsplit(href)
        if parts.scheme or parts.netloc or not re.fullmatch(r"L[1-9][0-9]*", parts.fragment):
            return None
        page = base if not parts.path else posixpath.normpath(
            posixpath.join(posixpath.dirname(base), unquote(parts.path)))
        return page, int(parts.fragment[1:])

    for name in sorted(site.glob("api/*.html")):
        if not re.fullmatch(r"[0-9a-f]{64}\.html", name.name):
            continue
        relative = f"api/{name.name}"
        entries = _PackagePage(name.read_text(encoding="utf-8")).entries
        if not entries or entries[0]["tag"] != "h1":
            continue
        package = entries[0]["name"].strip()
        if package.lower() not in units:
            problems.append(f"{relative}: {package} has no source evidence")
            continue
        reference[package.lower()] = relative
        spec_path, unit = units[package.lower()]
        spec_page = f"api/source/{spec_path}.html"
        body_path = body_of.get(package.lower())
        body_page = f"api/source/{body_path}.html" if body_path else None
        body_tokens = ada_specs.code_tokens(texts[body_path]) if body_path else []
        scope, around = None, []
        if body_path:
            try:
                around = nesting([t.low for t in body_tokens])
                scope = Scope(package, {n: texts[p] for n, (p, _) in units.items()}, texts[body_path])
            except ValueError as error:
                problems.append(f"{relative}: cannot establish the nesting of {body_path} or a "
                                f"specification it depends on: {error}")
                continue
        head = entries[0]
        wanted = [(LINK_TEXTS[schema][0], (spec_page, unit_line(texts[spec_path], unit.name, False)))]
        if body_path:
            wanted.append(("View body", (body_page, unit_line(texts[body_path], unit.name, True))))
        shown = [(text, link_target(href, relative)) for href, text in head["links"]]
        if shown != wanted:
            problems.append(f"{relative}: package links of {package} are {shown}, not {wanted}")
        facts.package_links += len(shown)
        if body_path:
            allowed.setdefault(spec_page, set()).add(wanted[1][1])
            allowed.setdefault(body_page, set()).add(wanted[0][1])
        by_name: dict[str, list[ada_specs.Declaration]] = {}
        for declaration in unit.visible:
            by_name.setdefault(declaration.name.lower(), []).append(declaration)
        used: dict[str, set[int]] = {}
        opened: set[int] = set()                      # body lines that a link already opens
        formals = {f.lower() for f in unit.generic_formals}
        counts = facts.packages.setdefault(package, {
            "declarations": 0, "specification_links": 0, "operations": 0, "body_links": 0})
        for entry in entries[1:]:
            if entry["tag"] != "h4":
                continue
            title = entry["name"].strip()
            candidates = by_name.get(title.lower(), [])
            where = f"{relative}: {package}.{title}"
            links = [(text, link_target(href, relative)) for href, text in entry["links"]]
            texts_shown = [t for t, _ in links]
            counts["declarations"] += 1
            if not links:
                kind = ((candidates[0].kind or candidates[0].category) if candidates else
                        "generic formal" if title.lower() in formals else "?")
                if kind == "?":
                    problems.append(f"{where}: the specification declares no {title}")
                if any(d.category == "subprogram" for d in candidates):
                    # Enhancer 0.1.10 reads only identifiers as subprogram
                    # names, so an operator has no source link (finding U14).
                    if title.startswith('"'):
                        kind = "operator"
                    else:
                        problems.append(f"{where}: an operation needs a specification link")
                facts.unlinked.append((package, title, kind))
                continue
            if texts_shown[0] != LINK_TEXTS[schema][0] or len(links) > 2 or (
                    len(links) == 2 and (schema == 1 or texts_shown[1] != "View body")):
                problems.append(f"{where}: unexpected source links {texts_shown}")
                continue
            target = links[0][1]
            if target is None or target[0] != spec_page:
                problems.append(f"{where}: specification link does not open {spec_page}")
                continue
            matches = [d for d in candidates if d.line == target[1]]
            if len(matches) != 1:
                problems.append(f"{where}: line {target[1]} of {spec_path} declares no {title}")
                continue
            declaration = matches[0]
            if snippet_tokens(entry["snippet"] or "") not in rendered_code(declaration):
                problems.append(f"{where}: the link opens line {target[1]}, whose declaration is "
                                "not the one shown under this heading")
                continue
            if target[1] in used.setdefault(title.lower(), set()):
                problems.append(f"{where}: two headings link to line {target[1]}")
            used[title.lower()].add(target[1])
            facts.spec_links += 1
            counts["specification_links"] += 1
            callable_ = declaration.category == "subprogram" or (
                declaration.category == "renaming" and declaration.kind in ("function", "procedure"))
            counts["operations"] += callable_
            if schema == 1 or not callable_:
                if len(links) == 2:
                    problems.append(f"{where}: a {declaration.category} has no body destination")
                continue
            found = body_lines(body_tokens, declaration, scope, around)
            if len(links) == 1:
                category = omission(declaration, unit, body_path is not None)
                facts.no_body_link.append((package, title, declaration.line, category, len(found)))
                reason = recorded.get((spec_path, declaration.line))
                if reason not in OMISSIONS[category]:
                    problems.append(f"{where}: no body link; the source shows a {category}, but "
                                    f"the enhancer recorded {reason!r}")
                continue
            destination = links[1][1]
            if declaration.category == "renaming":
                problems.append(f"{where}: a renaming has no body of its own")
            elif destination is None or destination[0] != body_page:
                problems.append(f"{where}: body link does not open {body_page}")
            elif found != [destination[1]]:
                problems.append(f"{where}: body link opens line {destination[1]} of {body_path}, "
                                f"but the matching subprogram bodies are on lines {found}")
            elif destination[1] in opened:
                problems.append(f"{where}: two operations open the body on line {destination[1]}")
            else:
                opened.add(destination[1])
                facts.body_links += 1
                counts["body_links"] += 1
                pairs.setdefault(package.lower(), set()).add((target[1], destination[1]))
                allowed.setdefault(spec_page, set()).update({destination, (spec_page, target[1])})
                allowed.setdefault(body_page, set()).update({target, destination})

    # Navigation inside source pages: one return to the package's reference
    # page, and otherwise only verified package and operation pairs.
    for package, (spec_path, unit) in units.items():
        body_path = body_of.get(package)
        for path in filter(None, (spec_path, body_path)):
            page = f"api/source/{path}.html"
            if not (site / page).is_file():
                continue
            parsed = _SourcePage((site / page).read_text(encoding="utf-8"))
            seen = set()
            returns = [posixpath.normpath(posixpath.join(posixpath.dirname(page), unquote(href)))
                       for href, text in parsed.links if text.strip() == RETURN_TEXT]
            if returns != [reference.get(package)]:
                problems.append(f"{page}: return links open {returns}, not exactly the reference "
                                f"page of {unit.name} ({reference.get(package)})")
            for href, text in parsed.links:
                if text.strip() == RETURN_TEXT:
                    continue
                target = link_target(href, page)
                if target is None or target not in allowed.get(page, set()):
                    problems.append(f"{page}: navigation link {href} ({text.strip()!r}) is not a "
                                    "verified correspondence")
                seen.add(target)
            if body_path:
                other = f"api/source/{body_path if path == spec_path else spec_path}.html"
                for spec_line, body_line in pairs.get(package, ()):
                    line = body_line if path == spec_path else spec_line
                    if (other, line) not in seen:
                        problems.append(f"{page}: no corresponding-operation link to {other}#L{line}")
    return problems, facts

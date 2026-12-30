# SPDX-License-Identifier: Apache-2.0
"""Published guides: the authored contract and its independent checks
(MARKET-DOC-025, 026 and 027).

ada-gnatdoc-enhancer 0.1.10 highlights Ada examples and links them to the
reference pages only in its ``authored-markdown`` guide mode. In that mode
``enhance.toml`` pins the SHA-256 of a schema-2 contract,
``docs/gnatdoc/authored.json``, which names every published guide and binds
the bytes of every published input (``inputs``: the landing page, the guide
stylesheet, each guide and each example program) and of every pristine
GNATdoc page that a guide link may target (``native_sha256``). The enhancer
refuses to publish anything that differs. Editing a guide, the landing page,
an example or a published specification therefore needs refreshed evidence:
``alr -n exec -- make docs-source-pin`` recomputes the generated fields
(``candidate``) and ``alr -n exec -- make docs-source-pin-adopt`` writes them
for review (MARKET-DOC-022).

This module does not reuse the enhancer. It

* reads the contract and reports stale inputs by file before GNATdoc runs
  (``load``, ``input_problems``) and stale native pages after it
  (``native_problems``);
* enforces this repository's publication policy (``policy_problems``): every
  guide is ``docs/<id>.md``, so a same-directory ``<id>.md`` link means the
  same file on GitHub and on the site; every Markdown file in ``docs/`` is
  published or listed with a reason in ``api-scope.json``; every compiled
  example is the only Ada fence of exactly one guide, whose only text fence
  is the program's expected output; the landing page links every guide and
  every published package;
* reads the published guide pages as a browser would (``page_problems``):
  each highlighted block holds exactly its Markdown fence, only the approved
  token classes, and links whose text names the declaration at their
  destination, as must every other link into the reference pages.

Like the rest of the documentation tooling it is lexical, not an Ada
compiler; ``make test-examples`` compiles and runs the examples.
"""
from __future__ import annotations

import hashlib
import json
import posixpath
import re
from dataclasses import dataclass, field
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

MANIFEST = "docs/gnatdoc/authored.json"
HOME = "docs/index.html"
STYLESHEET = "docs/gnatdoc/guides.css"
EXAMPLES = "examples/ada"
GUIDE_DIRECTORY = "docs"
#: Files the enhancer adds for the guides; site_check expects them.
PORTAL_FILES = frozenset({"index.html", "guides/gnatdoc-guides.css"})
EXAMPLE_CSS = "assets/gnatdoc-examples.css"
#: The enhancer's schema-2 contract, in the order this repository writes it.
ORDER = ("schema_version", "home", "stylesheet", "guides", "examples", "languages",
         "attribution_base", "title_suffix", "api_label", "ada_policy", "source_links",
         "source_inventory", "landing_example", "example_project", "landing_project",
         "site_map", "anchors", "groups", "directory_pages", "renderer_exceptions",
         "inputs", "native_sha256")
GUIDE_FIELDS = ("id", "label", "path", "source", "entry_points")
SETTINGS = {"mode", "manifest", "sha256", "ada_example_highlighting", "ada_example_api_links",
            "ada_landing_example_highlighting"}
#: Token classes of a highlighted example; the end marker preserves the
#: final line break in Chromium's selection and holds no text.
TOKEN_CLASSES = frozenset({"ada-keyword", "ada-string", "ada-character", "ada-number",
                           "ada-attribute", "ada-comment", "ada-operator"})
SHA = re.compile(r"[0-9a-f]{64}")
NATIVE_PAGE = re.compile(r"[0-9a-f]{64}\.html")
NAME = re.compile(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)*")
ADA_FENCE = re.compile(r"^```ada[ \t]*\n(.*?)^```[ \t]*$", re.S | re.M)
TEXT_FENCE = re.compile(r"^```text[ \t]*\n(.*?)^```[ \t]*$", re.S | re.M)
#: Guides that explain a program in excerpts, and the files these come from.
TUTORIALS = {
    "getting-started": ("examples/consumer/src/first_app.adb", "examples/consumer/first_app.gpr",
                        "examples/consumer/alire.toml", "examples/consumer/expected.txt"),
    "tutorial-daily": (f"{EXAMPLES}/example_daily_research.adb",
                       f"{EXAMPLES}/expected/example_daily_research.txt"),
    "tutorial-minute": (f"{EXAMPLES}/example_minute_research.adb",
                        f"{EXAMPLES}/expected/example_minute_research.txt"),
}
#: Their blocks without a fence language, which are not from a file: a directory
#: layout and a pin with a commit.
PLAIN_BLOCKS = {"getting-started": 2}
#: How to refresh the evidence; appended once to every stale-evidence failure.
PIN_HINT = ("refresh it with `alr -n exec -- make docs-source-pin`, review the candidate report, "
            "then `alr -n exec -- make docs-source-pin-adopt` and commit docs/gnatdoc/authored.json with "
            "docs/gnatdoc/enhance.toml for independent review "
            "(docs/api-documentation.md#guides)")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


@dataclass(frozen=True)
class Settings:
    manifest: str
    sha256: str
    highlighting: bool
    api_links: bool


def settings(config: dict) -> Settings:
    """The ``[guides]`` table; this repository publishes authored Markdown only."""
    table = config.get("guides")
    if not isinstance(table, dict):
        raise ValueError("[guides] is missing")
    unknown = set(table) - SETTINGS
    if unknown:
        raise ValueError(f"[guides] has unsupported keys {sorted(unknown)}")
    if table.get("mode") != "authored-markdown":
        raise ValueError('[guides] mode must be "authored-markdown"')
    if table.get("manifest") != MANIFEST:
        raise ValueError(f'[guides] manifest must be "{MANIFEST}"')
    digest = table.get("sha256")
    if not isinstance(digest, str) or not SHA.fullmatch(digest):
        raise ValueError("[guides] sha256 must be a lower-case SHA-256")
    flags = {key: table.get(key, False) for key in SETTINGS if key.startswith("ada_")}
    if not all(isinstance(value, bool) for value in flags.values()):
        raise ValueError("[guides] example options must be Booleans")
    if flags["ada_landing_example_highlighting"]:
        raise ValueError("[guides] the landing page has no example to highlight")
    return Settings(MANIFEST, digest, flags["ada_example_highlighting"],
                    flags["ada_example_api_links"])


def _unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def load(raw: bytes | None, setting: Settings) -> tuple[dict | None, list[str]]:
    """Parse the committed contract if its digest is the configured one."""
    if raw is None:
        return None, [f"{setting.manifest} is missing"]
    if sha256(raw) != setting.sha256:
        return None, [f"{setting.manifest} has SHA-256 {sha256(raw)}, but enhance.toml pins "
                      f"{setting.sha256}"]
    try:
        data = json.loads(raw, object_pairs_hook=_unique)
    except ValueError as error:
        return None, [f"{setting.manifest}: {error}"]
    if not isinstance(data, dict) or set(data) != set(ORDER) or data.get("schema_version") != 2:
        return None, [f"{setting.manifest}: not a schema-2 authored contract with exactly the "
                      f"fields {', '.join(ORDER)}"]
    guides = data["guides"]
    if (not isinstance(guides, list) or not guides
            or not all(isinstance(g, dict) and tuple(g) == GUIDE_FIELDS for g in guides)):
        return None, [f"{setting.manifest}: each guide needs exactly {', '.join(GUIDE_FIELDS)}"]
    for key in ("inputs", "native_sha256"):
        if not isinstance(data[key], dict) or not all(
                isinstance(v, str) and SHA.fullmatch(v) for v in data[key].values()):
            return None, [f"{setting.manifest}: {key} must map paths to SHA-256 digests"]
    return data, []


def mapped_inputs(data: dict) -> list[str]:
    """Every file the contract authorizes, as the enhancer derives its ``inputs``."""
    found = [data["home"]["source"], data["stylesheet"]["source"]]
    found += [g["source"] for g in data["guides"]]
    found += list(data["examples"])
    found += [link["source"] for link in data["source_links"].values()]
    found += [data[key] for key in ("landing_example", "example_project", "landing_project",
                                     "site_map", "anchors") if data[key] is not None]
    return sorted(set(found))


def input_problems(read, data: dict) -> list[str]:
    """Compare ``inputs`` with the files; ``read(path)`` returns bytes or None."""
    problems = []
    expected = mapped_inputs(data)
    pinned = data["inputs"]
    for path in sorted(set(pinned) - set(expected)):
        problems.append(f"authored input {path} is pinned but no longer published")
    for path in expected:
        content = read(path)
        if content is None:
            problems.append(f"authored input {path} does not exist")
        elif path not in pinned:
            problems.append(f"authored input {path} is published but not pinned")
        elif sha256(content) != pinned[path]:
            problems.append(f"authored input {path} changed since its evidence was adopted")
    return problems


def native_digests(native: Path) -> dict[str, str]:
    """Digests of the pristine GNATdoc pages a guide link may target."""
    api = native / "api"
    found = {f"api/{name}": sha256((api / name).read_bytes()) for name in ("index.html", "gnatdoc.css")
             if (api / name).is_file()}
    found.update({f"api/{p.name}": sha256(p.read_bytes()) for p in sorted(api.glob("*.html"))
                  if NATIVE_PAGE.fullmatch(p.name)})
    return dict(sorted(found.items()))


def native_problems(native: Path, data: dict) -> list[str]:
    actual, pinned = native_digests(native), data["native_sha256"]
    problems = [f"pristine GNATdoc page {k} is not in the authored evidence"
                for k in sorted(actual.keys() - pinned.keys())]
    problems += [f"pristine GNATdoc page {k} is pinned but was not generated"
                 for k in sorted(pinned.keys() - actual.keys())]
    problems += [f"pristine GNATdoc page {k} changed since the authored evidence was adopted"
                 for k in sorted(actual.keys() & pinned.keys()) if actual[k] != pinned[k]]
    return problems


def candidate(read, native: Path, data: dict) -> dict:
    """The contract with ``inputs`` and ``native_sha256`` recomputed."""
    result = dict(data)
    inputs = {}
    for path in mapped_inputs(data):
        content = read(path)
        if content is None:
            raise ValueError(f"authored input {path} does not exist")
        inputs[path] = sha256(content)
    result["inputs"] = inputs
    result["native_sha256"] = native_digests(native)
    return result


def serialize(data: dict) -> bytes:
    """Deterministic text: one guide per line, one digest per line."""
    lines = []
    for key in ORDER:
        value = data[key]
        if key == "guides":
            inner = ",\n".join("    " + json.dumps({k: g[k] for k in GUIDE_FIELDS}) for g in value)
            lines.append(f'  "guides": [\n{inner}\n  ]')
        elif key in ("inputs", "native_sha256"):
            inner = ",\n".join(f"    {json.dumps(k)}: {json.dumps(v)}"
                               for k, v in sorted(value.items()))
            lines.append(f'  {json.dumps(key)}: {{\n{inner}\n  }}')
        else:
            lines.append(f"  {json.dumps(key)}: {json.dumps(value)}")
    return ("{\n" + ",\n".join(lines) + "\n}\n").encode()


def changes(before: dict | None, after: dict) -> dict[str, list[str]]:
    """What a contract change publishes, unpublishes or re-pins."""
    old = {g["id"]: g for g in (before or {}).get("guides", [])}
    new = {g["id"]: g for g in after["guides"]}
    old_inputs, new_inputs = (before or {}).get("inputs", {}), after["inputs"]
    old_native, new_native = (before or {}).get("native_sha256", {}), after["native_sha256"]
    return {
        "guides added": sorted(new.keys() - old.keys()),
        "guides removed": sorted(old.keys() - new.keys()),
        "guides relabelled or re-pointed": sorted(
            k for k in new.keys() & old.keys()
            if any(new[k].get(f) != old[k].get(f) for f in ("label", "path", "source"))),
        "entry points changed": sorted(k for k in new.keys() & old.keys()
                                       if new[k].get("entry_points") != old[k].get("entry_points")),
        "inputs newly authorized": sorted(new_inputs.keys() - old_inputs.keys()),
        "inputs changed": sorted(k for k in new_inputs.keys() & old_inputs.keys()
                                 if new_inputs[k] != old_inputs[k]),
        "inputs withdrawn": sorted(old_inputs.keys() - new_inputs.keys()),
        "pristine GNATdoc pages changed": sorted(
            k for k in new_native if old_native.get(k) != new_native[k]),
    }


# -- publication policy -------------------------------------------------------

class _Links(HTMLParser):
    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.links: list[tuple[str, str]] = []
        self._open: list[list[str]] = []
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        if tag == "a":
            self._open.append([dict(attrs).get("href") or "", ""])

    def handle_endtag(self, tag):
        if tag == "a" and self._open:
            href, text = self._open.pop()
            self.links.append((href, " ".join(text.split())))

    def handle_data(self, data):
        for item in self._open:
            item[1] += data


def page_name(package: str) -> str:
    """GNATdoc 26.0.0 names a package page by the SHA-256 of its lower-case name."""
    return sha256(package.lower().encode()) + ".html"


def example_problems(data: dict, guides: dict[str, str], root: Path) -> list[str]:
    """Each ``examples/ada/example_*.adb`` is pinned and is the only Ada fence
    of exactly one guide, whose only text fence equals
    ``examples/ada/expected/<name>.txt``, the output ``make test-examples``
    compares (MARKET-DOC-008)."""
    problems = []
    programs = sorted(p.relative_to(root).as_posix()
                      for p in (root / EXAMPLES).glob("example_*.adb"))
    if sorted(data["examples"]) != programs:
        problems.append(f"authored examples {sorted(data['examples'])} differ from the example "
                        f"programs {programs}")
    for program in programs:
        source = (root / program).read_text(encoding="utf-8")
        owners = [g for g, text in guides.items() if source in ADA_FENCE.findall(text)]
        if len(owners) != 1:
            problems.append(f"{program} is shown verbatim (final line break included) by "
                            f"{len(owners)} guides; it must be exactly one")
            continue
        guide = owners[0]
        fences = ADA_FENCE.findall(guides[guide])
        if len(fences) != 1:
            problems.append(f"docs/{guide}.md shows {program} and must contain no other Ada "
                            f"fence; found {len(fences)}")
        expected = root / EXAMPLES / "expected" / (Path(program).stem + ".txt")
        outputs = TEXT_FENCE.findall(guides[guide])
        if not expected.is_file():
            problems.append(f"{program}: no expected output {expected.relative_to(root)}")
        elif len(outputs) != 1:
            problems.append(f"docs/{guide}.md: needs exactly one text fence, the output of "
                            f"{program}; found {len(outputs)}")
        elif outputs[0] != expected.read_text(encoding="utf-8"):
            problems.append(f"docs/{guide}.md: the text fence differs from "
                            f"{expected.relative_to(root)}")
    return problems


def tutorial_problems(guides: dict[str, str], root: Path) -> list[str]:
    """Every Ada and text fence of a guide in ``TUTORIALS`` is a run of whole
    lines of one of the files listed for it (MARKET-DOC-034), so that a
    tutorial cannot drift from the program it explains or from its output.
    Text comes from files other than Ada sources. No other form of fence may
    hide a block from this check, and blocks without a language are counted."""
    problems = []
    for guide, sources in TUTORIALS.items():
        if guide not in guides:
            continue
        path, plain, body = f"docs/{guide}.md", 0, None
        missing = [s for s in sources if not (root / s).is_file()]
        if missing:
            problems.append(f"{path}: its source {', '.join(missing)} does not exist")
            continue
        texts = {s: "\n" + (root / s).read_text(encoding="utf-8") for s in sources}
        for line in guides[guide].splitlines():
            if body is None:
                if line in ("```ada", "```text", "```sh", "```"):
                    language, body = line[3:], []
                    plain += not language
                elif re.match(r"(?:[\s>*+-]|\d+[.)])*(```|~~~)", line):
                    problems.append(f"{path}: unsupported form of fence: {line!r}")
            elif line != "```":
                body.append(line)
            else:
                excerpt, start, body = "".join(f"{b}\n" for b in body), body[:1], None
                if not excerpt.strip():
                    problems.append(f"{path}: empty fence")
                elif language in ("ada", "text") and not any(
                        "\n" + excerpt in text for source, text in texts.items()
                        if source.endswith(".adb") == (language == "ada")):
                    problems.append(f"{path}: the {language} fence that starts with {start} is not "
                                    f"a verbatim part of {', '.join(sources)}")
        if body is not None:
            problems.append(f"{path}: a fence is not closed")
        if plain != PLAIN_BLOCKS.get(guide, 0):
            problems.append(f"{path}: {plain} blocks without a language, "
                            f"expected {PLAIN_BLOCKS.get(guide, 0)}")
    return problems


def policy_problems(root: Path, data: dict, *, packages: set[str], unpublished: dict,
                    attribution: str) -> list[str]:
    """This repository's rules for what the contract publishes and how."""
    problems = []
    fixed = {"home": {"source": HOME, "path": "index.html"},
             "stylesheet": {"source": STYLESHEET, "path": "guides/gnatdoc-guides.css"},
             "languages": ["ada", "sh", "shell", "text", ""], "attribution_base": attribution,
             "ada_policy": "source-text", "source_links": {}, "source_inventory": None,
             "landing_example": None, "example_project": None, "landing_project": None,
             "site_map": None, "anchors": None, "groups": [], "directory_pages": [],
             "renderer_exceptions": []}
    for key, value in fixed.items():
        if data[key] != value:
            problems.append(f"{MANIFEST}: {key} must be {json.dumps(value)}")
    guides: dict[str, str] = {}
    for guide in data["guides"]:
        identity = guide["id"]
        if not isinstance(identity, str) or not re.fullmatch(r"[a-z][a-z0-9-]*", identity):
            problems.append(f"{MANIFEST}: invalid guide id {identity!r}")
            continue
        if identity in guides:
            problems.append(f"{MANIFEST}: guide {identity} is listed twice")
            continue
        source = f"{GUIDE_DIRECTORY}/{identity}.md"
        if guide["source"] != source or guide["path"] != f"guides/{identity}.html":
            problems.append(f"{MANIFEST}: guide {identity} must be published from {source} to "
                            f"guides/{identity}.html, so that `{identity}.md` links mean the "
                            "same file on GitHub and on the site")
            continue
        if not (root / source).is_file():
            problems.append(f"{MANIFEST}: guide {identity}: {source} does not exist")
            continue
        text = (root / source).read_text(encoding="utf-8")
        guides[identity] = text
        if text.splitlines()[:1] != [f"# {guide['label']}"]:
            problems.append(f"{source}: the first line must be `# {guide['label']}`, the label "
                            f"in {MANIFEST}")
        if not guide["entry_points"]:
            problems.append(f"{MANIFEST}: guide {identity} needs at least one API entry point")
    listed = {f"{GUIDE_DIRECTORY}/{g}.md" for g in guides}
    present = {p.relative_to(root).as_posix() for p in (root / GUIDE_DIRECTORY).glob("*.md")}
    for path in sorted(present - listed - set(unpublished)):
        problems.append(f"{path} is neither published in {MANIFEST} nor listed with a reason "
                        "under unpublished_guides in docs/gnatdoc/api-scope.json")
    for path, reason in sorted(unpublished.items()):
        if path in listed:
            problems.append(f"{path} is published and also listed as unpublished")
        elif path not in present:
            problems.append(f"unpublished_guides lists {path}, which does not exist")
        elif not isinstance(reason, str) or not reason.strip():
            problems.append(f"unpublished_guides: {path} needs a reason")
    problems += example_problems(data, guides, root)
    problems += tutorial_problems(guides, root)
    home = (root / HOME).read_text(encoding="utf-8")
    if "{{" in home or "}}" in home:
        problems.append(f"{HOME}: double-brace tokens are not replaced in authored mode")
    linked = {urlsplit(href).path for href, _ in _Links(home).links}
    for identity in guides:
        if f"guides/{identity}.html" not in linked:
            problems.append(f"{HOME} does not link the guide guides/{identity}.html")
    for package in sorted(packages):
        if f"api/{page_name(package)}" not in linked:
            problems.append(f"{HOME} does not link the reference page of {package} "
                            f"(api/{page_name(package)})")
    return problems


# -- published pages ----------------------------------------------------------

class _ApiPage(HTMLParser):
    """Package heading and the declaration name at each ``h4`` anchor."""

    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.h1: list[str] = []
        self.anchors: dict[str, str] = {}
        self._capture: tuple[str, str | None] | None = None
        self._text = ""
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        if tag in ("h1", "h4"):
            self._capture, self._text = (tag, dict(attrs).get("id")), ""

    def handle_endtag(self, tag):
        if self._capture is not None and tag == self._capture[0]:
            text = self._text.strip()
            if tag == "h1":
                self.h1.append(text)
            elif self._capture[1]:
                self.anchors[self._capture[1]] = text
            self._capture = None

    def handle_data(self, data):
        if self._capture is not None:
            self._text += data


@dataclass
class _Block:
    attrs: tuple
    text: str = ""
    ada: bool = False
    markup: list = field(default_factory=list)


class _GuidePage(HTMLParser):
    """Headings, Ada code blocks and links of a published guide."""

    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.h1: list[str] = []
        self.blocks: list[_Block] = []
        self.links: list[dict] = []
        self.styles: list[str] = []
        self._block: _Block | None = None
        self._link: dict | None = None
        self._h1: str | None = None
        self._sections: list[bool] = []
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        values = dict(attrs)
        if tag == "link" and values.get("rel") == "stylesheet":
            self.styles.append(values.get("href") or "")
        if tag == "section":
            self._sections.append(values.get("aria-label") == "Native API entry points")
        if tag == "pre":
            self._block = _Block(tuple(sorted(attrs)))
            return
        if self._block is not None:
            if tag == "code" and not self._block.markup and \
                    "language-ada" in (values.get("class") or "").split():
                self._block.ada = True
            self._block.markup.append((tag, tuple(sorted(attrs))))
        if tag == "a":
            self._link = {"href": values.get("href") or "", "class": values.get("class"),
                          "text": "", "example": self._block is not None,
                          "entry": any(self._sections)}
        if tag == "h1":
            self._h1 = ""

    def handle_endtag(self, tag):
        if tag == "section" and self._sections:
            self._sections.pop()
        if tag == "pre" and self._block is not None:
            if self._block.ada:
                self.blocks.append(self._block)
            self._block = None
        if tag == "a" and self._link is not None:
            self._link["text"] = " ".join(self._link["text"].split())
            self.links.append(self._link)
            self._link = None
        if tag == "h1" and self._h1 is not None:
            self.h1.append(" ".join(self._h1.split()))
            self._h1 = None

    def handle_data(self, data):
        if self._block is not None:
            self._block.text += data
        if self._link is not None:
            self._link["text"] += data
        if self._h1 is not None:
            self._h1 += data


def _names_destination(text: str, heading: str, declaration: str | None) -> bool:
    """Whether link text names the package ``heading`` (no fragment) or its
    declaration ``declaration``; a qualified text must match on dot
    boundaries, so ``SMA.Update`` names ``Market.Indicators.SMA.Update``."""
    if not NAME.fullmatch(text):
        return False
    full = (heading + "." + declaration if declaration else heading).lower()
    text = text.lower()
    return full == text or full.endswith("." + text)


@dataclass
class GuideFacts:
    guide_pages: int = 0
    highlighted_blocks: int = 0
    highlighted_lines: int = 0
    example_links: int = 0
    api_links: int = 0
    entry_point_links: int = 0

    def as_json(self) -> dict:
        return {"guide_pages": self.guide_pages, "guide_highlighted_blocks": self.highlighted_blocks,
                "guide_highlighted_lines": self.highlighted_lines,
                "guide_example_api_links": self.example_links,
                "guide_prose_api_links": self.api_links,
                "guide_entry_point_links": self.entry_point_links}


def page_problems(site: Path, root: Path, data: dict, setting: Settings
                  ) -> tuple[list[str], GuideFacts]:
    """Check the published guides and the landing page against their Markdown
    and the reference pages they link."""
    problems: list[str] = []
    facts = GuideFacts()
    api: dict[str, _ApiPage] = {}

    def destination(page: str, href: str) -> tuple[_ApiPage | None, str | None, str]:
        parts = urlsplit(href)
        if parts.scheme or parts.netloc:
            return None, None, href
        target = posixpath.normpath(posixpath.join(posixpath.dirname(page), unquote(parts.path)))
        name = target.removeprefix("api/")
        if not target.startswith("api/") or not NATIVE_PAGE.fullmatch(name):
            return None, None, target
        if name not in api and (site / target).is_file():
            api[name] = _ApiPage((site / target).read_text(encoding="utf-8"))
        return api.get(name), parts.fragment or None, target

    def check_api_link(page: str, link: dict, kind: str) -> bool:
        found, fragment, target = destination(page, link["href"])
        if found is None:
            return False
        heading = found.h1[0] if len(found.h1) == 1 else ""
        declaration = found.anchors.get(fragment) if fragment else None
        if fragment and declaration is None:
            problems.append(f"{page}: {kind} link {link['text']!r} targets no declaration "
                            f"({target}#{fragment})")
        elif not _names_destination(link["text"], heading, declaration):
            shown = heading + ("." + declaration if declaration else "")
            problems.append(f"{page}: {kind} link text {link['text']!r} does not name its "
                            f"destination {shown}")
        return True

    for href, text in _Links((site / "index.html").read_text(encoding="utf-8")).links:
        check_api_link("index.html", {"href": href, "text": text}, "reference")
    for guide in data["guides"]:
        page = guide["path"]
        if not (site / page).is_file():
            problems.append(f"{page}: guide page is missing")
            continue
        facts.guide_pages += 1
        parsed = _GuidePage((site / page).read_text(encoding="utf-8"))
        if parsed.h1 != [guide["label"]]:
            problems.append(f"{page}: expected the single heading {guide['label']!r}, "
                            f"found {parsed.h1}")
        if setting.highlighting and "../assets/gnatdoc-examples.css" not in parsed.styles:
            problems.append(f"{page}: does not load the example stylesheet")
        fences = ADA_FENCE.findall((root / guide["source"]).read_text(encoding="utf-8"))
        if len(parsed.blocks) != len(fences):
            problems.append(f"{page}: {len(parsed.blocks)} Ada code blocks for {len(fences)} "
                            f"Ada fences in {guide['source']}")
        for number, (block, fence) in enumerate(zip(parsed.blocks, fences), start=1):
            where = f"{page}: Ada block {number}"
            if block.text != fence:
                problems.append(f"{where} differs from fence {number} of {guide['source']}")
            if setting.highlighting:
                facts.highlighted_blocks += 1
                facts.highlighted_lines += fence.count("\n")
                if block.attrs != (("class", "ada-example"), ("tabindex", "0")):
                    problems.append(f"{where} is not a focusable highlighted example")
                for tag, attrs in block.markup:
                    values = dict(attrs)
                    allowed = (
                        (tag == "code" and attrs == (("class", "language-ada"),))
                        or (tag == "span" and len(attrs) == 1 and values.get("class") in
                            TOKEN_CLASSES | {"ada-example-end"})
                        or (tag == "a" and set(values) == {"class", "href"}
                            and values["class"] == "ada-api-reference"))
                    if not allowed:
                        problems.append(f"{where} contains unexpected markup <{tag} {attrs}>")
            elif block.markup != [("code", (("class", "language-ada"),))]:
                problems.append(f"{where} is highlighted, but highlighting is disabled")
        entries = [link for link in parsed.links if link["entry"]]
        labels = [identity.rsplit("/", 1)[0] for identity in guide["entry_points"]]
        if [link["text"] for link in entries] != labels:
            problems.append(f"{page}: API entry points {[l['text'] for l in entries]} differ "
                            f"from {labels}")
        for link in entries:
            if check_api_link(page, link, "entry point"):
                facts.entry_point_links += 1
            else:
                problems.append(f"{page}: entry point {link['text']!r} does not target a "
                                f"reference page: {link['href']}")
        for link in parsed.links:
            if link["entry"]:
                continue
            if link["example"]:
                if link["class"] != "ada-api-reference":
                    problems.append(f"{page}: unexpected link inside an example: {link['href']}")
                elif not setting.api_links:
                    problems.append(f"{page}: example links appear, but they are disabled")
                elif check_api_link(page, link, "example"):
                    facts.example_links += 1
                else:
                    problems.append(f"{page}: example link {link['text']!r} does not target a "
                                    f"reference page: {link['href']}")
            elif check_api_link(page, link, "reference"):
                facts.api_links += 1
    return problems, facts

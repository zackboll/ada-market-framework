# SPDX-License-Identifier: Apache-2.0
"""Independent verification of a published documentation site.

These checks deliberately do not reuse the enhancer's verifier. They inspect
the output as a reader or static host would: which files exist, which
packages and declarations are shown, and whether every link resolves.
"""
from __future__ import annotations

import hashlib
import json
import posixpath
import re
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

HASH_PAGE = re.compile(r"[0-9a-f]{64}\.html")
#: Files the enhanced API directory may contain besides one page per package.
API_ASSETS = frozenset({
    "api/index.html", "api/gnatdoc.css", "api/gnatdoc-theme.css",
    "api/gnatdoc-navigation.js", "api/gnatdoc-search.css",
    "api/gnatdoc-search-index.json", "api/presentation.json",
})
#: Text that must never appear in a publication built on a developer host.
#: Host paths and file URLs. "file:" followed by a space is prose.
LEAK = re.compile(r"/home/|/tmp/|/root/|/Users/|file:(?=\S)")


class Links(HTMLParser):
    def __init__(self, markup: str):
        super().__init__(convert_charrefs=True)
        self.ids: set[str] = set()
        self.links: list[str] = []
        self.h1: list[str] = []
        self.h4: list[str] = []
        self._capture: list[str] | None = None
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        keys = dict(attrs)
        if "id" in keys:
            self.ids.add(keys["id"])
        for name in ("href", "src"):
            if name in keys and keys[name] is not None:
                self.links.append(keys[name])
        if tag in ("h1", "h4"):
            self._capture = self.h1 if tag == "h1" else self.h4
            self._capture.append("")

    def handle_endtag(self, tag):
        if tag in ("h1", "h4"):
            self._capture = None

    def handle_data(self, data):
        if self._capture is not None:
            self._capture[-1] += data


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tree(root: Path) -> dict[str, str]:
    """Relative path -> SHA-256 for every regular file; symlinks are errors."""
    result = {}
    for path in sorted(root.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"symbolic link in publication: {path}")
        if path.is_file():
            result[path.relative_to(root).as_posix()] = digest(path)
    return result


def check_site(site: Path, *, packages: set[str], guides: list[str], portal_files: frozenset[str],
               declarations: dict[str, list[str]], forbidden_packages: set[str],
               external_prefix: str, repository: Path,
               source_files: frozenset[str] = frozenset()) -> tuple[list[str], dict]:
    """Return (problems, facts) for a built site. ``declarations`` maps each
    published package to the names of its visible declarations;
    ``source_files`` are the source pages and stylesheet that the reviewed
    source-view evidence authorizes (``source_check.expected_files``), checked
    in detail by ``source_check.page_problems``; ``portal_files`` are the
    landing page and the stylesheets of the guides (``guide_check``)."""
    problems: list[str] = []
    files = tree(site)
    guide_files = {f"guides/{g}.html" for g in guides}
    package_pages = {f for f in files if f.startswith("api/") and HASH_PAGE.fullmatch(f[4:])}
    unexpected = set(files) - API_ASSETS - portal_files - guide_files - package_pages - source_files
    if unexpected:
        problems.append(f"unexpected published files: {sorted(unexpected)}")
    missing = (API_ASSETS | portal_files | guide_files | source_files) - set(files)
    if missing:
        problems.append(f"missing published files: {sorted(missing)}")

    parsed: dict[str, Links] = {}
    for name in files:
        if not name.endswith(".html"):
            continue
        markup = (site / name).read_text(encoding="utf-8")
        parsed[name] = Links(markup)
    for name in files:
        if name.endswith((".html", ".js", ".css", ".json")):
            content = (site / name).read_text(encoding="utf-8")
            if LEAK.search(content) or str(repository) in content:
                problems.append(f"host path or file URL leaked into {name}")

    shown: dict[str, str] = {}
    for name in sorted(package_pages):
        heading = [h.strip() for h in parsed[name].h1]
        if len(heading) != 1:
            problems.append(f"{name}: expected one package heading")
            continue
        shown[heading[0]] = name
    if set(shown) != packages:
        problems.append(f"published packages differ from scope: extra={sorted(set(shown) - packages)} "
                        f"missing={sorted(packages - set(shown))}")
    leaked = forbidden_packages & set(shown)
    if leaked:
        problems.append(f"private or out-of-scope units published: {sorted(leaked)}")
    for package, page in shown.items():
        rendered = sorted(h.strip().lower() for h in parsed[page].h4)
        expected = sorted(n.lower() for n in declarations.get(package, []))
        if rendered != expected:
            problems.append(f"{package}: rendered declarations differ from the visible part "
                            f"(extra={sorted(set(rendered) - set(expected))}, "
                            f"missing={sorted(set(expected) - set(rendered))})")

    external: list[str] = []
    checked = 0
    for name, page in parsed.items():
        for link in page.links:
            checked += 1
            parts = urlsplit(link)
            if parts.scheme or parts.netloc:
                external.append(link)
                if parts.scheme != "https" or not link.startswith(external_prefix):
                    problems.append(f"{name}: external link outside the allowlist: {link}")
                    continue
                target = unquote(parts.path[len(urlsplit(external_prefix).path):])
                if ".." in target.split("/") or not (repository / target).is_file():
                    problems.append(f"{name}: external guide link has no file in this tree: {link}")
                continue
            if not parts.path and parts.fragment:
                if parts.fragment not in page.ids:
                    problems.append(f"{name}: broken in-page fragment #{parts.fragment}")
                continue
            target = (site / name).parent / unquote(parts.path)
            try:
                relative = target.resolve().relative_to(site.resolve()).as_posix()
            except ValueError:
                problems.append(f"{name}: link escapes the site: {link}")
                continue
            if relative not in files:
                problems.append(f"{name}: broken link {link}")
                continue
            if parts.fragment and relative in parsed and parts.fragment not in parsed[relative].ids:
                problems.append(f"{name}: broken fragment {link}")

    index = json.loads((site / "api/gnatdoc-search-index.json").read_text(encoding="utf-8"))
    records = index.get("records", [])
    for record in records:
        target, _, fragment = record["href"].partition("#")
        relative = posixpath.normpath(f"api/{target}")
        if relative not in files or (fragment and (relative not in parsed
                                                   or fragment not in parsed[relative].ids)):
            problems.append(f"search record has no destination: {record['href']}")
    authority = re.search(r'data-sha256="([0-9a-f]{64})" data-count="([0-9]+)"',
                          (site / "api/index.html").read_text(encoding="utf-8"))
    if authority is None:
        problems.append("search authority missing from api/index.html")
    else:
        if authority[1] != digest(site / "api/gnatdoc-search-index.json"):
            problems.append("search index digest differs from its published authority")
        if int(authority[2]) != len(records):
            problems.append("search index record count differs from its published authority")

    facts = {"files": len(files), "html_pages": len(parsed), "package_pages": len(package_pages),
             "links_checked": checked, "external_links": sorted(set(external)),
             "search_records": len(records)}
    return problems, facts

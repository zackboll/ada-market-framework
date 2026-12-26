# SPDX-License-Identifier: Apache-2.0
"""GitHub Pages staging and live verification of the documentation site.

The Pages site is the enhanced site that `make docs-check` verified, copied
byte for byte, plus `publication.json`. The record names the source commit
and tree, the pinned tools, the workflow run and the SHA-256 of every
published file. Nothing else is published: no reports, logs, native GNATdoc
output, sources or tools.

`stage` refuses to publish a site that differs from the verified build, a
build of another revision, a build with problems, hidden files (which the
Pages artifact would drop) or root-absolute URLs (which break under the
`/ada-market-framework/` repository path). `verify_live` fetches every
published file from the live site and compares it with the record.
"""
from __future__ import annotations

import hashlib
import json
import re
import shutil
import time
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import quote, urljoin

import site_check

PAGES_URL = "https://zackboll.github.io/ada-market-framework/"
RECORD = "publication.json"
TEXT_SUFFIXES = {".html", ".css", ".js", ".json"}
ROOT_ABSOLUTE = re.compile(
    r"""(?:\b(?:href|src|action)\s*=\s*["']?|url\(\s*["']?|"href"\s*:\s*")/(?!/)""")
USER_AGENT = "ada-market-framework-docs-live-check"


class PagesError(Exception):
    """The site cannot be staged, or the live site does not match its record."""


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def tree_digest(files: dict[str, str]) -> str:
    """Same digest as `docs.tree_digest`, which `build.json` records."""
    return digest("".join(f"{k}\0{v}\n" for k, v in sorted(files.items())).encode())


def root_absolute_urls(site: Path, files: dict[str, str]) -> list[str]:
    """Places where a text file refers to the server root instead of the site."""
    found = []
    for name in sorted(files):
        if Path(name).suffix in TEXT_SUFFIXES:
            text = (site / name).read_text(encoding="utf-8")
            for match in ROOT_ABSOLUTE.finditer(text):
                line = text.count("\n", 0, match.start()) + 1
                found.append(f"{name}:{line}: {match.group(0)}")
    return found


def stage_problems(site: Path, build: dict, check: dict, identity: dict | None,
                   allow_modified: bool) -> list[str]:
    """Reasons why `site` must not be published; empty if it may be."""
    if identity is None:
        return ["no Git identity: publication needs a commit and tree"]
    problems = []
    current = {"commit": identity["commit"], "tree": identity["tree"]}
    for name, report in (("build.json", build), ("check.json", check)):
        source = report.get("source") or {}
        if {"commit": source.get("commit"), "tree": source.get("tree")} != current:
            problems.append(f"{name} describes {source.get('commit')}, not the current commit "
                            f"{identity['commit']}; rebuild with `alr -n exec -- make docs-check`")
    if identity["modified"] and not allow_modified:
        problems.append("the working tree has uncommitted changes, so the commit does not "
                        "identify the site (use --allow-modified only for a local preview)")
    if check.get("problems"):
        problems.append(f"docs-check reported {len(check['problems'])} problems")
    facts = check.get("facts") or {}
    if facts.get("reproducible") is not True:
        problems.append("docs-check did not establish byte-identical regeneration")
    actual = site_check.tree(site)
    if actual != build.get("site_files"):
        expected = build.get("site_files") or {}
        changed = sorted(k for k in actual.keys() | expected.keys() if actual.get(k) != expected.get(k))
        problems.append(f"site differs from the verified build: {changed[:10]}")
    if not tree_digest(actual) == build.get("site_sha256") == facts.get("site_sha256"):
        problems.append("site digest differs from build.json or check.json")
    if RECORD in actual:
        problems.append(f"the site already contains {RECORD}")
    hidden = [name for name in actual if any(part.startswith(".") for part in name.split("/"))]
    if hidden:
        problems.append(f"hidden files are not published by the Pages artifact: {hidden}")
    problems += [f"root-absolute URL breaks under the repository path: {where}"
                 for where in root_absolute_urls(site, actual)]
    return problems


def publication_record(build: dict, identity: dict, run: dict | None) -> dict:
    tools = build["tools"]
    return {
        "schema_version": 1,
        "source": {"commit": identity["commit"], "tree": identity["tree"],
                   "modified": identity["modified"]},
        "run": run,
        "tools": {
            "gnatdoc": {k: tools["gnatdoc"][k] for k in ("version", "release", "sha256")},
            "enhancer": {k: tools["enhancer"][k] for k in ("version", "wheel_sha256")},
        },
        "site_sha256": build["site_sha256"],
        "native_sha256": build["native_sha256"],
        "files": build["site_files"],
    }


def stage(site: Path, pages: Path, build: dict, check: dict, identity: dict | None,
          run: dict | None, allow_modified: bool = False) -> dict:
    """Copy the verified site into the empty directory `pages` and add its record."""
    problems = stage_problems(site, build, check, identity, allow_modified)
    if problems:
        raise PagesError("cannot stage the site for GitHub Pages:\n  " + "\n  ".join(problems))
    shutil.copytree(site, pages)
    if site_check.tree(pages) != build["site_files"]:
        raise PagesError("the staged copy differs from the verified site")
    record = publication_record(build, identity, run)
    (pages / RECORD).write_text(json.dumps(record, indent=2, sort_keys=True) + "\n",
                                encoding="utf-8")
    return record


def fetch(url: str, timeout: float = 30) -> tuple[bytes | None, str]:
    """Body of `url`, or None and a reason. Redirects are followed by urllib."""
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT,
                                                   "Cache-Control": "no-cache"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return response.read(), response.geturl()
    except (urllib.error.URLError, OSError) as error:
        return None, str(error)


def verify_live(base_url: str, record_bytes: bytes, nonce: str, *, timeout: float = 900,
                interval: float = 20, fetcher=fetch, sleep=time.sleep,
                clock=time.monotonic) -> dict:
    """Wait until `base_url` serves exactly the staged site and its record.

    Every published file, the record itself, the directory URL (which must
    serve `index.html`) and a direct package link (`api/index.html?package=`)
    are compared byte for byte. A query string with `nonce` bypasses caches.
    Mismatches are retried until `timeout` seconds, because a new deployment
    can take a few minutes to reach every edge server.
    """
    loopback = re.match(r"http://(127\.0\.0\.1|localhost)(:\d+)?/", base_url)
    if not (base_url.startswith("https://") or loopback) or not base_url.endswith("/"):
        raise PagesError(f"base URL must be https (http only on loopback) and end with '/': "
                         f"{base_url}")
    record = json.loads(record_bytes)
    expected = {name: value for name, value in record["files"].items()}
    expected[RECORD] = digest(record_bytes)
    checks = {RECORD: RECORD, "": "index.html", "api/index.html?package=Market": "api/index.html"}
    checks.update({name: name for name in record["files"]})
    pending = dict(checks)
    start, attempts, reasons = clock(), 0, {}
    while True:
        attempts += 1
        for path, name in sorted(pending.items()):
            separator = "&" if "?" in path else "?"
            url = urljoin(base_url, quote(path, safe="/?=.")) + f"{separator}verify={nonce}"
            body, final = fetcher(url)
            if body is None:
                reasons[path] = final
            elif not final.startswith(base_url):
                reasons[path] = f"redirected outside the site: {final}"
            elif digest(body) != expected[name]:
                reasons[path] = f"content differs from {name}"
            else:
                reasons.pop(path, None)
                del pending[path]
        if not pending:
            return {"schema_version": 1, "status": "verified", "base_url": base_url,
                    "source": record["source"], "run": record.get("run"),
                    "site_sha256": record["site_sha256"], "urls_checked": len(checks),
                    "attempts": attempts, "seconds": round(clock() - start, 1)}
        if clock() - start + interval > timeout:
            details = [f"{p or '(site root)'}: {reasons.get(p, 'unchecked')}" for p in sorted(pending)]
            raise PagesError(f"live site at {base_url} does not match the publication record "
                             f"after {attempts} attempts:\n  " + "\n  ".join(details[:20]))
        sleep(interval)

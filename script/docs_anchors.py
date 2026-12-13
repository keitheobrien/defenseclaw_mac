# Copyright 2026 Cisco Systems, Inc. and its affiliates
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.
#
# SPDX-License-Identifier: Apache-2.0

"""Pages, titles and heading anchors of the DefenseClaw docs site.

Read from the site's Fumadocs source (docs-site/content/docs). Anchors follow
github-slugger, the slugger Fumadocs uses; a heading ending in [#id] keeps
that id, and an <Accordion id="..."> is an anchor too. With --live, every page
in --pages is also fetched from the published site and its heading ids read
from the HTML.

Prints JSON: {"pages": {path: {"title": str, "anchors": [str]}}, "live": {...}}
"""

import argparse
import html
import json
import os
import re
import sys
import unicodedata
import urllib.request


def slug_base(text):
    out = []
    for ch in text.lower():
        if ch == " ":
            out.append("-")
        elif ch in "-_" or unicodedata.category(ch)[0] in ("L", "N", "M"):
            out.append(ch)
    return "".join(out)


def plain(heading):
    heading = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading)
    heading = re.sub(r"<[^>]+>", "", heading)
    heading = heading.replace("`", "")
    heading = re.sub(r"(\*\*|__|\*|_)(\S(?:.*?\S)?)\1", r"\2", heading)
    return heading.replace("\\", "").strip()


def read_page(text):
    title = ""
    front = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if front:
        found = re.search(r"^title:\s*(.+?)\s*$", front.group(1), re.M)
        if found:
            title = found.group(1).strip().strip("'\"")
    seen, anchors, fence = {}, [], False
    for line in text.splitlines():
        if re.match(r"^\s*(```|~~~)", line):
            fence = not fence
            continue
        if fence:
            continue
        accordion = re.search(r"<Accordion\b[^>]*>", line)
        if accordion:
            explicit = re.search(r'\bid="([^"]+)"', accordion.group(0))
            named = re.search(r'\btitle="([^"]+)"', accordion.group(0))
            if explicit:
                anchors.append(explicit.group(1))
            elif named:
                anchors.append(slug_base(plain(named.group(1))))
            continue
        heading = re.match(r"^(#{2,6})\s+(.*?)\s*#*\s*$", line)
        if not heading:
            continue
        custom = re.search(r"\s*\[#([^\]]+)\]\s*$", heading.group(2))
        if custom:
            anchors.append(custom.group(1))
            continue
        base = slug_base(plain(heading.group(2)))
        count = seen.get(base, 0)
        anchors.append(base if count == 0 else f"{base}-{count}")
        seen[base] = count + 1
    return title, anchors


def index(content_root):
    pages = {}
    for dirpath, _, files in os.walk(content_root):
        for name in files:
            if not name.endswith(".mdx"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, name), content_root)[:-4]
            path = "" if rel == "index" else (rel[: -len("index")] if rel.endswith("/index") else rel + "/")
            with open(os.path.join(dirpath, name), encoding="utf-8") as handle:
                title, anchors = read_page(handle.read())
            pages[path] = {"title": title, "anchors": anchors}
    return pages


def live(paths):
    found = {}
    for path in paths:
        url = "https://cisco-ai-defense.github.io/defenseclaw/docs/" + path
        request = urllib.request.Request(url, headers={"User-Agent": "docs-link-check"})
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read().decode("utf-8", "replace")
        ids = re.findall(r'<(?:h[1-6]|div|details|button)[^>]*\bid="([^"]+)"', body)
        found[path] = sorted({html.unescape(i) for i in ids})
    return found


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("content_root")
    parser.add_argument("--live", action="store_true")
    parser.add_argument("--pages", default="[]", help="JSON list of page paths to fetch with --live")
    args = parser.parse_args()
    result = {"pages": index(args.content_root)}
    if args.live:
        result["live"] = live(json.loads(args.pages))
    json.dump(result, sys.stdout)

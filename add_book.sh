#!/usr/bin/env bash
# Convert every EPUB in _draft/ into a paginated novel post in _posts/.
# Existing posts (matched by slug) are skipped.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRAFT_DIR="$ROOT_DIR/_draft"
POSTS_DIR="$ROOT_DIR/_posts"

mkdir -p "$POSTS_DIR"

shopt -s nullglob
epubs=("$DRAFT_DIR"/*.epub)
if [ ${#epubs[@]} -eq 0 ]; then
  echo "No EPUB files found in $DRAFT_DIR"
  exit 0
fi

for epub in "${epubs[@]}"; do
  if ! python3 - "$epub" "$POSTS_DIR" <<'PY'
import datetime
import glob
import json
import os
import posixpath
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET
import zipfile
from html.parser import HTMLParser

epub_path, posts_dir = sys.argv[1], sys.argv[2]
epub_name = os.path.basename(epub_path)

# Build a clean title from the EPUB filename:
# "Book Title (Author) (z-library...).epub" -> "Book Title".
stem = epub_name[:-5] if epub_name.lower().endswith(".epub") else epub_name
title = re.split(r"\s+\(", stem, maxsplit=1)[0].strip() or stem
slug = re.sub(r"[^\w]+", "-", title, flags=re.UNICODE).strip("-")

# Skip if a post for this book already exists, regardless of its date prefix.
for existing in os.listdir(posts_dir):
    if not existing.endswith(".md"):
        continue
    existing_slug = re.sub(r"^\d{4}-\d{2}-\d{2}-", "", existing[:-3])
    if existing_slug == slug:
        print(f"Skipping {epub_name} (already exists: _posts/{existing})")
        sys.exit(0)


class XhtmlTextExtractor(HTMLParser):
    SKIP_TAGS = {"head", "script", "style", "title", "rp", "svg"}
    BLOCK_TAGS = {
        "p", "div", "section", "article", "header", "footer", "aside",
        "blockquote", "li", "ul", "ol", "pre", "tr", "td", "th", "br", "hr",
    }
    HEADING_TAGS = {"h1": 2, "h2": 2, "h3": 3, "h4": 4, "h5": 5, "h6": 6}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.blocks = []
        self.buffer = []
        self.skip_depth = 0
        self.heading_level = None

    def _clean(self):
        text = "".join(self.buffer)
        self.buffer = []
        text = text.replace("\xa0", " ").replace("\u200b", "")
        text = re.sub(r"[ \t\r\n]+", " ", text).strip()
        return text

    def _flush(self):
        text = self._clean()
        if not text:
            return
        if self.heading_level:
            self.blocks.append("#" * self.heading_level + " " + text)
        else:
            self.blocks.append(text)

    def handle_starttag(self, tag, attrs):
        tag = tag.split(":")[-1].lower()
        if tag in self.SKIP_TAGS:
            self.skip_depth += 1
            return
        if self.skip_depth:
            return
        if tag in self.HEADING_TAGS:
            self._flush()
            self.heading_level = self.HEADING_TAGS[tag]
        elif tag in self.BLOCK_TAGS:
            self._flush()

    def handle_endtag(self, tag):
        tag = tag.split(":")[-1].lower()
        if tag in self.SKIP_TAGS:
            self.skip_depth = max(0, self.skip_depth - 1)
            return
        if self.skip_depth:
            return
        if tag in self.HEADING_TAGS:
            self._flush()
            self.heading_level = None
        elif tag in self.BLOCK_TAGS:
            self._flush()

    def handle_data(self, data):
        if not self.skip_depth:
            self.buffer.append(data)


def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def read_epub_parts(path):
    with zipfile.ZipFile(path) as zf:
        container = ET.fromstring(zf.read("META-INF/container.xml"))
        opf_path = next(
            (e.attrib["full-path"] for e in container.iter() if local_name(e.tag) == "rootfile"),
            None,
        )
        if not opf_path:
            raise RuntimeError("EPUB container has no rootfile")

        base_dir = posixpath.dirname(opf_path)
        opf = ET.fromstring(zf.read(opf_path))
        manifest = {}
        for e in opf.iter():
            if local_name(e.tag) == "item":
                manifest[e.attrib["id"]] = e.attrib
        spine = [
            e.attrib["idref"]
            for e in opf.iter()
            if local_name(e.tag) == "itemref"
        ]

        parts = []
        pending_heading = None

        for idref in spine:
            item = manifest.get(idref)
            if not item:
                continue
            href = urllib.parse.unquote(item.get("href", ""))
            media_type = item.get("media-type", "")
            if not href or (
                "html" not in media_type
                and not href.lower().endswith((".html", ".xhtml", ".htm"))
            ):
                continue

            full_path = posixpath.normpath(posixpath.join(base_dir, href))
            try:
                raw = zf.read(full_path).decode("utf-8", errors="replace")
            except KeyError:
                continue

            raw_title_match = re.search(r"<title[^>]*>(.*?)</title>", raw, re.I | re.S)
            raw_title = (
                re.sub(r"<[^>]+>", "", raw_title_match.group(1)).strip()
                if raw_title_match
                else ""
            )

            parser = XhtmlTextExtractor()
            parser.feed(raw)
            parser.close()
            blocks = parser.blocks
            plain = re.sub(r"^#+\s*", "", "\n".join(blocks), flags=re.M)

            lower_href = href.lower()
            if (
                "tableofcontents" in lower_href
                or re.search(r"(^|/)toc\.(x?html?)$", lower_href)
                or raw_title.lower() in {"table of contents", "目次", "もくじ", "contents"}
                or re.match(r"^(目次|もくじ|Table of Contents)", plain)
            ):
                continue

            if len(plain) < 100:
                # Keep a standalone chapter heading and attach it to the next part.
                headings = [b for b in blocks if b.startswith("#")]
                if headings:
                    heading_text = re.sub(r"^#+\s*", "", headings[0]).strip()
                    if heading_text and heading_text != title:
                        pending_heading = headings[0]
                continue

            if pending_heading:
                blocks = [pending_heading] + blocks
                pending_heading = None
            parts.append("\n\n".join(blocks))

        return parts


def fullwidth_number(n):
    return "".join(chr(ord("０") + int(d)) for d in str(n))


try:
    parts = read_epub_parts(epub_path)
except Exception as exc:
    print(f"Failed to convert {epub_name}: {exc}", file=sys.stderr)
    sys.exit(1)

if not parts:
    print(f"Failed to convert {epub_name}: no readable text found", file=sys.stderr)
    sys.exit(1)

today = datetime.date.today().isoformat()
output_path = os.path.join(posts_dir, f"{today}-{slug}.md")
novel_path = f"novel/{slug}"

body = []
for index, part in enumerate(parts, 1):
    body.append(fullwidth_number(index))
    body.append(part)

markdown = (
    "---\n"
    f"title: {json.dumps(title, ensure_ascii=False)}\n"
    f"date: {today} 00:00:00 +0900\n"
    "tags: [Novel]\n"
    "render_with_liquid: false\n"
    "paginate_novel: true\n"
    f"novel_path: {novel_path}\n"
    "---\n\n"
    + "\n\n".join(body)
    + "\n"
)

with open(output_path, "w", encoding="utf-8") as f:
    f.write(markdown)

print(f"Created _posts/{os.path.basename(output_path)} ({len(parts)} parts)")
PY
  then
    echo "Failed to process $epub" >&2
  fi
done

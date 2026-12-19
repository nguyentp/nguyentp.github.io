---
name: add-book
description: Add a book from _draft/ to the Jekyll site by converting its EPUB into a chapter-paginated post in _posts/, testing the local build, and pushing to origin main. Use this whenever the user says "add-book", "add book", "add the book", "import this epub", "convert the epub in _draft", "publish a new novel", or otherwise wants a book from _draft/ turned into a live site post. Also use when pagination or build errors occur for a newly added book.
---

# Add Book

Turn every EPUB in `_draft/` into one chapter-paginated markdown post in `_posts/`, verify the local Jekyll build, and land it on `origin/main`.

The repo already supports long novels through `_plugins/novel-paginator.rb` and `add_book.sh`. Reuse them instead of rewriting the conversion pipeline unless the new EPUB's structure requires a fix.

## Procedure

### 1. Confirm the input

Run from the repository root.

1. Check `_draft/*.epub`. If there are no EPUB files, say so and stop.
2. Check `add_book.sh` exists. It uses Python 3's standard library only and handles:
   - Parsing EPUB `container.xml`, OPF manifest/spine, and XHTML text.
   - Building the title and slug from the EPUB filename (stripping trailing `(author)` / z-library parentheticals).
   - Skipping a book when a post with the same slug already exists in `_posts/`.
   - Inserting standalone full-width number markers between chapters for `novel-paginator`.
   - Writing `paginate_novel: true` and `novel_path: novel/<slug>` front matter.

### 2. Convert the books

Run:

```bash
./add_book.sh
```

It loops over every EPUB, prints `Created ... (N parts)` or `Skipping ... (already exists: ...)`. If the user wants an existing post rebuilt, confirm before deleting the old post, then rerun the script.

### 3. Verify pagination is by chapter

Inspect the generated post(s) in `_posts/`:

- Front matter has `render_with_liquid: false`, `paginate_novel: true`, `novel_path: novel/<slug>`.
- The body is split into the book's chapters/sections, not page numbers or tiny fragments.
- Each part is a sensible chapter-sized chunk; a tiny heading-only part or one huge whole-book part means the split is wrong.
- Every generated chapter page has navigation back to the book's table of contents via a `TOC` link (middle pages show `← previous | TOC | next →`), pointing at the original post URL (for example `/posts/<slug>/`).

Pitfalls to watch for:

- **EPUB text uses standalone digits as page numbers.** `add_book.sh` treats spine documents as parts and drops short/empty docs. If a book is split at printed page numbers instead of chapters, switch the generated post to `novel_split_by: chapter` and either emit standalone `第...章` headings at real chapter boundaries or adjust the extractor to use the EPUB NCX/TOC chapter boundaries. Never leave one page per book page.
- **Chapter count exceeds 19.** `novel-paginator.rb` supports arbitrary chapter numbers via `kanji_number`; do not reintroduce a fixed 20-entry kanji list.
- **TOC/cover/colophon pages become parts.** Skip files whose `<title>`/heading is 目次 / もくじ / Table of Contents / Cover, and skip image-only or near-empty documents.
- **Ruby annotations.** Keep `<rt>` text inline and drop `<rp>` punctuation so furigana reads naturally like the existing novels.
- **No way back to the TOC from deep chapters.** Keep the always-visible `TOC` link in `novel-paginator.rb` navigation; every part (first, middle, last) must link back to `toc_url`.
- **YAML title.** Quote titles when they contain special characters.

If the extractor needs adjustment, fix `add_book.sh` (or `_plugins/novel-paginator.rb`) rather than hand-editing a huge generated markdown file, then rerun the script on the affected book.

### 4. Test the local build

Run the same build/test shape as CI:

```bash
bundle install
JEKYLL_ENV=production bundle exec jekyll b -d _site
bundle exec htmlproofer _site --disable-external --check-html --allow_hash_href
```

If `bundle` is not on PATH in this environment, use the installed versioned wrapper (commonly `bundle3.2`).

If the build or htmlproofer fails, read the actual error and fix it, then rerun both checks until they pass. Common fixes:

- Missing gem on Ruby 3.4 (for example `bigdecimal` for `liquid 4.x`) -> add the gem to `Gemfile` and run `bundle install`.
- Bad chapter markers or unbalanced Liquid tags in a generated post -> fix the extraction/marker logic and regenerate the post.
- Broken internal links from missing generated chapter pages -> verify the post's `novel_path` matches the generated directory and the plugin ran on all parts.

Do not proceed to git while build or htmlproofer fails.

### 5. Push to origin main

Only after the build and htmlproofer pass:

1. Run `git status --short` and `git diff --stat` first. Stage only task-relevant files: generated `_posts/*.md`, any `add_book.sh` / `_plugins/novel-paginator.rb` / `Gemfile` fixes, and the skill itself if it changed. Do not commit unrelated working-tree changes or large raw `.epub` files from `_draft/` unless the user explicitly asks.
2. Commit with a concise message, for example:
   ```bash
   git add add_book.sh _plugins/novel-paginator.rb _posts/<new-post>.md
   git commit -m "Add <book title>"
   git push origin main
   ```
3. Confirm the push output shows `main -> main`. If the push is rejected, inspect the error, rebase/merge safely without destructive resets, and retry; never force-push.

## Reporting

Report back briefly with:

- Which EPUBs were created or skipped.
- The generated post path(s) and chapter/part count.
- That local `jekyll build` and `htmlproofer` passed.
- The commit hash pushed to `origin/main` (or the exact blocker if something failed).

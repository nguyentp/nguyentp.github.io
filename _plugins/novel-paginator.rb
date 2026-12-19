# frozen_string_literal: true

# NovelPaginator
#
# Splits a very long post (a novell/book dumped into one markdown file) into
# several shorter pages at build time, so the reader never loads the whole
# text at once.
#
# Trigger: a post whose front matter contains `paginate_novel: true`.
#
# The post body is expected to contain standalone full-width-digit lines
# (the book's printed page numbers, e.g. `　　　　１`). Each such marker
# line starts a new part; the marker line itself is dropped.
#
# With `novel_split_by: chapter` in the front matter, parts are instead split
# on standalone chapter headings (e.g. `第　二　章`), and the standalone
# digit lines are treated as page numbers and dropped.
#
# Result:
#   * The original post still keeps its URL but its content is replaced by a
#     table of contents listing every part.
#   * One sub-page per part is generated below `<novel_path>/<n>/` (default
#     `novel/<slug>/<n>/`), sharing the `post` layout, each with prev/next
#     navigation pointing at the neighbouring parts.
#   * `novel_path` front matter overrides the output directory prefix.

module Jekyll
  class NovelPaginator < Generator
    safe true
    priority :low

    MARKER = /^[[:space:]]*[０-９]+[[:space:]]*$/
    CHAPTER = /^[[:space:]]*第[[:space:]　]*[一二三四五六七八九十百零〇0-9０-９[:space:]　]+章[[:space:]]*$/

    KANJI_DIGITS = %w[〇 一 二 三 四 五 六 七 八 九].freeze

    def kanji_number(n)
      return n.to_s if n <= 0
      if n < 10
        KANJI_DIGITS[n]
      elsif n < 100
        tens, ones = n.divmod(10)
        "#{tens == 1 ? '' : KANJI_DIGITS[tens]}十#{ones.zero? ? '' : KANJI_DIGITS[ones]}"
      elsif n < 1000
        hundreds, rest = n.divmod(100)
        "#{hundreds == 1 ? '' : KANJI_DIGITS[hundreds]}百#{rest.zero? ? '' : kanji_number(rest)}"
      elsif n < 10_000
        thousands, rest = n.divmod(1000)
        "#{thousands == 1 ? '' : KANJI_DIGITS[thousands]}千#{rest.zero? ? '' : kanji_number(rest)}"
      else
        n.to_s
      end
    end

    def generate(site)
      site.posts.docs.each do |doc|
        next unless doc.data["paginate_novel"]

        build(site, doc)
      end
    end

    private

    def build(site, doc)
      parts = if doc.data["novel_split_by"] == "chapter"
                split_chapters(doc.content)
              else
                split_parts(doc.content)
              end
      return if parts.empty?

      total = parts.length
      base = (doc.data["novel_path"] || "novel/#{doc.data['slug']}").delete_prefix("/").delete_suffix("/")
      toc_url = doc.url
      doc.data["description"] = "#{doc.data['title']} — 全#{kanji_number(total)}話の目次"

      parts.each_with_index do |text, index|
        part = index + 1
        dir = "#{base}/#{part}"
        url = "/#{dir}/"

        nav = navigation_markdown(part, total, base, toc_url)
        body = converter(site).convert("#{nav}\n\n#{text}\n")

        page = ChapterPage.new(
          site, site.source, dir, "index.html",
          {
            "layout" => "post",
            "title" => "#{doc.data['title']}（第#{kanji_number(part)}話）",
            "description" => "#{doc.data['title']} 第#{kanji_number(part)}話（全#{kanji_number(total)}話）",
            "novel_part" => part,
            "novel_total" => total,
            "permalink" => url,
            "regenerate" => true,
            "render_with_liquid" => false,
            "path" => doc.path
          },
          body
        )
        site.pages << page
      end

      doc.content = toc_content(total, base)
      # The excerpt was memoized from the original full-length body at read
      # time; rebuild it from the short TOC so feed/SEO stay small.
      doc.data["excerpt"] = Jekyll::Excerpt.new(doc)
    end

    # Splits body lines around standalone full-width-digit marker lines.
    def split_parts(content)
      parts = []
      buffer = []
      content.each_line do |line|
        if MARKER.match?(line)
          parts << buffer.join unless buffer.join.strip.empty?
          buffer = []
        else
          buffer << line
        end
      end
      parts << buffer.join unless buffer.join.strip.empty?
      parts
    end

    # Splits body lines around standalone chapter heading lines, dropping page
    # number markers. Content before the first heading becomes chapter one.
    def split_chapters(content)
      parts = []
      buffer = []
      content.each_line do |line|
        if CHAPTER.match?(line)
          parts << buffer.join unless buffer.join.strip.empty?
          buffer = []
        elsif MARKER.match?(line)
          next
        else
          buffer << line
        end
      end
      parts << buffer.join unless buffer.join.strip.empty?
      parts
    end

    def navigation_markdown(part, total, base, toc_url)
      prev_link = if part > 1
                    "[← 第#{kanji_number(part - 1)}話](/#{base}/#{part - 1}/)"
                  else
                    "[目次](#{toc_url})"
                  end
      next_link = if part < total
                    "[第#{kanji_number(part + 1)}話 →](/#{base}/#{part + 1}/)"
                  else
                    "[目次](#{toc_url})"
                  end

      "> #{prev_link}　｜　#{next_link}"
    end

    def toc_content(total, base)
      lines = ["## 目次", "", "この物語は全#{kanji_number(total)}話に分けて掲載しています。", ""]
      total.times do |i|
        part = i + 1
        lines << "#{part}. [#{kanji_number(part)}話](/#{base}/#{part}/)"
      end
      lines.join("\n")
    end

    def converter(site)
      site.find_converter_instance(Jekyll::Converters::Markdown)
    end
  end

  # A virtual page (no source file on disk) rendered like a regular page.
  class ChapterPage < Jekyll::Page
    def initialize(site, base, dir, name, data, content)
      @site = site
      @base = base
      @dir = dir
      @name = name
      @path = site.in_source_dir(base, dir, name)
      process(name)
      self.data = data
      self.content = content
      self.output = nil
    end

    # The page exists only in memory; there is no YAML to read.
    def read_yaml(*)
    end

    def type
      :pages
    end
  end
end

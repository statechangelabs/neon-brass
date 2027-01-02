#!/usr/bin/env python3
"""Build the /get-started and /credits pages of neonbrass.statechange.ai from docs/get-started.md and CREDITS.md (#66).

    python3 scripts/web_pages.py <dist>     writes <dist>/get-started.html (served at /get-started) and credits.html

scripts/web_publish.sh runs it while staging, so the page always matches the doc. It reads the
Markdown that doc uses and stops on anything else: headings, paragraphs, lists, tables,
fenced code, inline code, bold and links. Links to the site itself become site-relative, so
a preview links its own downloads; links to other files in the repository lead to GitHub.
docs/web.md has the rest.
"""
import html
import posixpath
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# page: (source, title in the browser's tab, description)
PAGES = {
	"get-started": ("docs/get-started.md", "Get started", "Download Neon Brass for Mac, Windows or Linux, connect a language model, write your own bot and run the drills."),
	"credits": ("CREDITS.md", "Credits and licenses", "Who made the art, music, sounds, fonts and code in Neon Brass, and the licenses they come with."),
}
REPO = "https://github.com/statechangelabs/neon-brass/blob/main/"
SITE_HOSTS = ("https://neonbrass.statechange.ai", "https://neon-brass.pages.dev", "https://neonbrass.rakheja.xyz")
SOURCE = None   # the file being read, for messages and for links beside it

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>%(title)s · Neon Brass</title>
<meta name="description" content="%(description)s">
<meta name="theme-color" content="#06080f">
<meta name="color-scheme" content="dark">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/style.css">
</head>
<body class="doc-page">
<a class="skip" href="#doc">Skip to the text</a>
<header>
  <nav class="nav" aria-label="Main">
    <a class="nav-logo" href="/" aria-label="Neon Brass home"><span class="diamond" aria-hidden="true"></span>NEON BRASS</a>
    <span class="nav-links">
      <a href="/#build">The game</a>
      <a href="/#builders">For builders</a>
      <a href="/get-started">Get started</a>
      <a href="/#download" class="nav-dl">Download</a>
    </span>
  </nav>
</header>
<main class="doc" id="doc">
<!-- Built by scripts/web_pages.py from %(source)s: change that file, not this one. -->
%(body)s
</main>
<footer class="footer">
  <div class="wrap footer-row">
    <a class="footer-logo" href="/"><span class="diamond" aria-hidden="true"></span>NEON BRASS</a>
    <span class="footer-links">
      <a href="/get-started">Get started</a>
      <a href="https://github.com/statechangelabs/neon-brass">GitHub</a>
      <a href="/credits">Credits and licenses</a>
      <a href="https://statechange.ai/privacy-policy">Privacy Policy</a>
      <a href="https://statechange.ai/terms-of-service">Terms of Service</a>
      <a href="/#download">Download</a>
    </span>
  </div>
  <p class="wrap footer-small">Built with gratitude with <a href="https://godotengine.org">Godot</a>.</p>
</footer>
</body>
</html>
"""


def slug(text):
	"""Anchor for a heading, without its step number: "3. Define your own bot" -> define-your-own-bot."""
	text = re.sub(r"^\d+\.\s*", "", text)
	return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def link(label, url):
	url = html.unescape(url)
	for host in SITE_HOSTS:
		if url == host or url.startswith(host + "/"):
			url = url[len(host):] or "/"
	if not re.match(r"(https?:|/|#)", url):
		# Another file in the repository, which is not on the site.
		url = REPO + posixpath.normpath(posixpath.join(posixpath.dirname(SOURCE), url))
	rel = ' rel="noopener"' if url.startswith("http") else ""
	return '<a href="%s"%s>%s</a>' % (html.escape(url), rel, label)


def inline(text):
	codes = []

	def keep(m):
		codes.append("<code>%s</code>" % html.escape(m.group(1), quote=False))
		return "\0%d\0" % (len(codes) - 1)

	text = re.sub(r"`([^`]+)`", keep, text)
	text = html.escape(text, quote=False)
	text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: link(m.group(1), m.group(2)), text)
	text = re.sub(r"&lt;(https?://[^\s&]+)&gt;", lambda m: link(m.group(1), m.group(1)), text)
	text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
	if re.search(r"[*\[\]`]", re.sub(r"\0\d+\0", "", text)):
		sys.exit("web_pages: unsupported Markdown in %s: %r" % (SOURCE, text))
	return re.sub(r"\0(\d+)\0", lambda m: codes[int(m.group(1))], text)


def cells(row):
	return [c.strip() for c in row.strip().strip("|").split("|")]


def convert(md):
	lines = md.split("\n")
	out, para = [], []
	title = None
	i = 0

	def flush():
		if para:
			out.append("<p>%s</p>" % inline(" ".join(para)))
			para.clear()

	while i < len(lines):
		line = lines[i]
		heading = re.match(r"(#{1,3}) (.+)", line)
		if line.startswith("```"):
			flush()
			end = lines.index("```", i + 1)
			out.append("<pre><code>%s</code></pre>" % html.escape("\n".join(lines[i + 1:end]), quote=False))
			i = end + 1
		elif heading:
			flush()
			level, text = len(heading.group(1)), heading.group(2).strip()
			if level == 1:
				title = text
				out.append("<h1>%s</h1>" % inline(text))
			else:
				out.append('<h%d id="%s">%s</h%d>' % (level, slug(text), inline(text), level))
			i += 1
		elif line.startswith("|"):
			flush()
			rows = []
			while i < len(lines) and lines[i].startswith("|"):
				rows.append(cells(lines[i]))
				i += 1
			head, body = rows[0], rows[2:]
			if not re.fullmatch(r"-+", "".join(rows[1]).replace(":", "")) or any(len(r) != len(head) for r in body):
				sys.exit("web_pages: a table in %s has a row with the wrong number of cells" % SOURCE)
			out.append('<div class="table-wrap"><table>\n<thead><tr>%s</tr></thead>\n<tbody>\n%s\n</tbody></table></div>' % (
				"".join("<th>%s</th>" % inline(c) for c in head),
				"\n".join("<tr>%s</tr>" % "".join("<td>%s</td>" % inline(c) for c in r) for r in body)))
		elif line.startswith("- "):
			flush()
			items = []
			while i < len(lines) and (lines[i].startswith("- ") or (items and lines[i].startswith("  ") and lines[i].strip())):
				if lines[i].startswith("- "):
					items.append(lines[i][2:].strip())
				else:
					items[-1] += " " + lines[i].strip()
				i += 1
			out.append("<ul>\n%s\n</ul>" % "\n".join("<li>%s</li>" % inline(t) for t in items))
		elif re.match(r"\s*(\d+\.|[*+>]) ", line) or line.startswith(("<", "    ")):
			sys.exit("web_pages: unsupported Markdown in %s, line %d: %r" % (SOURCE, i + 1, line))
		elif not line.strip():
			flush()
			i += 1
		else:
			para.append(line.strip())
			i += 1
	flush()
	if title is None:
		sys.exit("web_pages: %s has no title" % SOURCE)
	return "\n".join(out)


def main():
	global SOURCE
	if len(sys.argv) != 2:
		sys.exit("usage: web_pages.py <dist>")
	dist = Path(sys.argv[1])
	for name, (SOURCE, title, description) in PAGES.items():
		body = convert((ROOT / SOURCE).read_text(encoding="utf-8"))
		page = PAGE % {"body": body, "title": title, "description": html.escape(description), "source": SOURCE}
		(dist / (name + ".html")).write_text(page, encoding="utf-8")
		print("web_pages: %s/%s.html from %s" % (dist, name, SOURCE))


if __name__ == "__main__":
	main()

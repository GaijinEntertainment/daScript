# site-dasllama - the dasllama.io site

Static site for dasllama.io, served from dasweb-1 (own Caddy vhost, own root beside
daslang.io's). Design originated in the Claude Design forge (`consumers/dasllama-io/`,
project "daslang.io Forge") on the daslang.io Forge system.

## Layout

- `index.html` - news-first home (identity masthead, feed, how-to-get, ladder teaser)
- `examples.html` - the browser examples: one card per example, each opening the example on its own
  page under `examples/<id>/` (the page is `examples/dasLLAMA/<id>/web_shell.html` in the repo,
  built by `daspkg release wasm`; its model set is named by `examples/dasLLAMA/<id>/models.json`
  and MINTED by the deploy for the build it ships - `examples/dasLLAMA/wasm/mint_models.py`
  fetches the GGUFs from Hugging Face, bakes the `.dlim` images against the wasm64 build's
  configuration, writes `models/manifest.json` and stamps the page's IMAGE_VERSION); posters
  under `files/examples/`
- `stories.html` - the stories index (title, date, tag, lede per story), generated from
  `_stories/` between the `stories:begin` markers by `build_news.py`; the index rows use
  `forge.css`'s shared blog-list language (`forge-blog-*`), so their styling is shared with
  daslang.io
- `stories/<slug>.html` - one page per story, generated from `_stories/<slug>.md` through
  `_stories/template.html` (`{{root}}` = `../`, so the shared chrome's links work one level
  down); the deploy copies the directory whole; plain "we", llama.cpp named as the yardstick
- `articles.html` / `articles/<slug>.html` - the articles: the same pipeline as the stories
  (`_articles/<slug>.md`, `_articles/template.html`, the `articles:begin` markers), with one
  more front-matter key, `author`, shown on the index row and the page's eyebrow when it is
  set. A story is one arc of the work in the plain "we"; an article is a longer piece - the kind that
  gets posted elsewhere and linked back here - and is held to the same copy rules
- `features.html` - every model family the engine loads, grouped by what it does (text LLMs,
  MoE, audio-in, image-in, speech-to-text, text-to-speech, translation, voice activity), then
  the formats, backends and ways to run it. Hand-maintained from `modules/dasLLAMA/README.md`'s
  "Supported model families" (the two lists say the same thing, the README in more detail); a
  family merged to master but not yet in a release is marked **in master**
- `ladder.html` - ALL measurements (official + community); daslang.io/dasllama.html stays
  official-only. Five sections: LLM (das and `mlx-lm` rows, each paired with the llama.cpp
  run of its lane), image in (one picture: the vision tower's encode in wall ms, then the turn's
  prefill and decode rates, each against `llama-mtmd-cli` on the same lane in the same
  submission), and the ASR, TTS and audio-in ladders - one row per engine run and test from the
  run's `audio` cells, ranked by × realtime (audio seconds / wall seconds); an ASR clip's length
  is borrowed from any run that recorded it, a TTS length never is, and a reference row takes
  the das version of the submission it rode in for the version filter
- `sidecars.html` - the sidecar exchange: finder, kernel-win viewer, downloads. The exchange is
  closed: the page is unlinked from every tab bar and footer and carries `noindex`; it stays so
  the service can reopen without a rebuild
- `files/dasllama-io.css` - site chrome (`dio-` prefix)
- `files/dasllama-io.js` - the one renderer for all three pages (page detected by mount
  points); community text is escaped before it reaches markup
- `files/dasllama-favicon.svg` - from the dasllama-mark brand set (amber)
- `stamp_assets.py` - the deploy's cache-busting pass: stamps each staged page's own
  `files/*.js|css` references with `?v=<content hash>`; `serve.py` imports its `stamp_html` and
  stamps with mtimes as it serves
- `test_metadata.py` - the page census and head metadata, and the ladder sections' view mounts
  (bars the default view on every section); the deploy runs it while staging
- `_news/` - news entries as dated markdown, same pipeline shape as `site/_news`; a news
  item is a few lines, the detail is a story it links to
- `_stories/` - the stories as dated markdown (front matter: date, tag, title, lede; fenced
  code and tables render)
- `build_news.py` - regenerates the index.html news region (between the `news:begin`
  markers), the stories.html index (`stories:begin`), the `stories/*.html` pages (stale
  ones removed), `feed.xml` (Atom, news and stories) and `sitemap.xml` from `_news/` and
  `_stories/`; output is checked in so the preview matches production, and the deploy
  re-runs it anyway
- `robots.txt` - static

The public home URL is `https://dasllama.io/`. All pages link home with `/`, each page
declares an absolute canonical URL, and `utils/internal/dasllama-ladder/caddy.snippet` permanently
redirects `/index.html` to `/`. The sitemap and Atom feed also use the root URL so crawlers
never receive competing home-page identities.

Shared css is NOT duplicated here: `forge.css`, `nav-dropdown.css` and
`dasllama-table.css` live in `site/files/` (single source) and are staged into this
site's `files/` at deploy - as are `highlight.js` and `cm/daslang-keywords.js`, the daslang
code-block highlighter the story and article pages load (a fenced `das` block renders as
`<code class="language-das">`, which it tokenizes; the `tok-*` colors are `forge.css`'s). `dasllama-table.css` is the shared measurement-table language
(`dl-` prefix) both sites render; dasllama.html's inline copy folds onto it as a
ledgered follow-up.

## Preview

    py -3 serve.py     # http://127.0.0.1:8932/ - stages shared css like the deploy does; serve.py <port> picks another

`serve.py` maps `/examples/<id>/` onto `../web/output64/examples/<id>/` and sends the two
cross-origin-isolation headers the Caddy vhost sends under `/examples/` (`utils/internal/dasllama-ladder/caddy.snippet`),
so a locally built example runs here as deployed once its model set sits in `<id>/models/`. A
`devlog.on` marker file beside the examples (or `?devlog=1` on the page) makes a served example
page carry an injected console/touch/audio tap that posts to `/api/devlog`, which `serve.py`
appends to `web/output64/examples/devlog.jsonl` - a phone's run then reads on the serving box,
and that page is not the deployed one.

`serve.py` also proxies `/api/*` (except `/api/devlog`, above) to a locally running ladder
service on 127.0.0.1:8201 (mirroring the Caddy vhost), so a preview against real data is: start
`utils/internal/dasllama-ladder/main.das` with `--official-dir modules/dasLLAMA/performance/records`,
then browse. Without the service the pages show their unreachable/zero states.

## Data

Tables, fact tiles, and the sidecar finder render client-side from the `dasllama-ladder`
service (`utils/internal/dasllama-ladder/README.md`, *Routes*, lists the routes; 127.0.0.1:8201 behind
Caddy). The ladder paints from `/api/runs` alone - every run's cells ride its row - and
pairing is within one submission only (a ratio appears when the methodology's reference
flavor rode along in the same document). The verbatim `/api/submission/:id` document is the
receipt: fetched once per submission, the first time one of its rows opens, so receipts and
command lines still come from the submission itself. The sidecar finder lists `/api/sidecars` and fetches the
sidecar document on expand. Pages must read sensibly with zero rows (launch state) and
with the service down.

## Copy rules (Boris)

Strictly factual, numbers-not-adjectives, no performance promo on the home page - the
promo scoreboard is daslang.io/dasllama.html. An empty ratio cell means "not raced",
never implied parity; a cell a board annotation withholds (the run's `voided_tests` on
`/api/runs`) reads `✱`, and so does its ratio.

How a claim is checked: a claim about what a shipped
tool does is checked against that tool's current code; a claim about what a page here renders
against the page's markup and `files/dasllama-io.js`; a claim about what a linked download
contains against the artifact reachable at that link when the site deploys.

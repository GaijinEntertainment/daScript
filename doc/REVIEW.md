# Doc Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
doc: `ARCHITECTURE.md`. A diff to an `.rst` under `source` is also reviewed with
`skills/internal/documentation_rst.md` (repo root) for RST mechanics and with
`skills/internal/tutorial_prose.md` (repo root) for how the page reads. A handmade
stdlib stub - an `.rst` named `<kind>-<module>-...` whose text `reflections/das2rst.das` splices
into a generated stdlib page - answers to `source/stdlib/handmade/REVIEW.md` as well, wherever
the diff puts it.

**Weakening `REVIEW.das` (beside this file) is a defect - a diff that makes it read fewer
files, or report less than it did before the change with the same `ALLOWED_HOSTS`, is weaker.**

**A diff that adds a host to `REVIEW.das`'s `ALLOWED_HOSTS` states, in the PR body, what a
reader sends that host and whether the host sets cookies.**

**A diff that adds to an `.rst` under `source` a URL, download, command, or third-party package or
library name the tree does not ship, which a reader is told to fetch, run, or type, names in the PR
body, for each, where it was checked to exist and work at merge.** The build proves the page
renders, never that what it points a reader at is there.

**For such an item that does not exist until a release or a package-manager install creates it, the
PR body names what proves it instead: the job of a release-tag workflow in `.github/workflows/`
(repo root) that creates and smoke-tests it, or the `ci/` test (repo root) that asserts the name in
the package manifest that ships it.**

**A diff that adds to an `.rst` under `source` a name, syntax, option or command the tree ships, in
a code block or an instruction the reader is to type, or that adds or rewords a sentence stating
what such a name does or that the compiler rejects it, names in the PR body a test or CI step
anywhere in the tree for each use shown and each behavior stated: one that compiles a shown syntax,
runs a shown name, option or command, or asserts a stated behavior.** A reflow that keeps the words
rewords nothing. The build proves the page renders, never that what it shows works.

**A diff that changes a file under `reflections/` states, in the PR body, that every name the
change newly places on a page resolves in the tree, and where that was checked** - a name the
generator lists is a name a reader will type.

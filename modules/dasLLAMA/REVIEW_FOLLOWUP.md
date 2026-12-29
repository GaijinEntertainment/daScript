# dasLLAMA Follow-up Documents Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`ARCHITECTURE_DOCS.md`. Planned work: the `followup_<theme>.md` files beside this file.

**A diff that removes the problem a follow-up item states deletes the item in the same change; a diff that
removes part of it rewrites the item to what is left.**

**A diff that removes a problem deletes or corrects, in the same change, every comment or doc sentence outside
the follow-up documents that states the problem as still open.**

**A diff that adds or edits a follow-up item writes it as a `##` heading that names the problem, with no anchor
and no number, then three parts and nothing else - `**Code:**` the files and symbols it is about, `**Problem:**`
what is wrong or missing today, `**Done when:**` the end state a reader can observe - the heading and its parts
at most 8 lines together.**

**A follow-up item never carries a measured figure, a date, a word stating how far the work has got, or the
story of how the problem was found - the PR that measures a figure states it in its description instead.**

**A diff never adds a defect to a follow-up document - something a user or a test can observe going wrong: a
wrong result, a crash, a hang, a red test, a file that should load and does not, or a path slower than it was
before - it files a GitHub issue instead.**

**A diff never adds a follow-up item whose problem is a measured gap alone - a rate, a ratio against another
engine, a slow path with no missing code named.** The gap shows itself again when that path is optimized.

**A diff that adds or changes a rule, a gate or a test that a diff can satisfy by adding a follow-up item is a
defect - make it demand the code change instead.**

**No file outside the follow-up documents names a follow-up item, by its name or its position in the file -
state the fact in place instead.**

**A diff that renames, moves or deletes a file or a symbol that a follow-up item or a `refuted_ideas.md` entry
names in a backtick span writes the new name into it in the same change, or deletes the entry whose code is
gone.**

**A diff that adds a follow-up item asking to shorten or split a function carrying a STYLE037/STYLE038
suppression (`// nolint:`, `options _function_length`/`_cyclomatic_complexity`), or adds such a suppression, of
a STYLE code the function carried nowhere on the base branch, to a function a follow-up item asks to shorten or
split, lands the shortening or split in the same change, or drops the suppression.** A loop replacing
hand-copied code shortens; merging near-copies onto one template does not.

**A diff that adds a follow-up item puts it in the document whose opening sentence covers it; where none does,
the diff adds a `followup_<theme>.md` with its opening sentence.**

**A diff that adds or edits a `refuted_ideas.md` entry writes it as a `##` heading that names the idea, with no
anchor and no number, then four parts and nothing else - `**Code:**` the kernels, functions or files it is
about, `**Idea:**` what was tried, `**Lost because:**` the reason as a fact about the code or the hardware,
`**Where it lost:**` the backend (CPU, Vulkan, CUDA or Metal), device class, weight format or shape, and how
much it lost, rounded, or that the margin is not kept.**

**A diff that ships a form a `refuted_ideas.md` entry says lost - a kernel's or a serving path's shape, layout
or algorithm - deletes or rewrites that entry in the same change.**

**A diff that adds a kernel `missing_kernels.md` lists corrects that file in the same change.**

**A diff that times a kernel's or a serving path's shape, layout or algorithm - never one constant's value -
against the current one, finds it slower or worse, and lands without that form's code, or that deletes a kernel
form - a `[tune_perm]` row of a `[tune]` family - that no `performance/defaults/` profile picks, adds a
`refuted_ideas.md` entry for it in the same change.** A form that lost leaves no code behind, so the entry is the
only trace.

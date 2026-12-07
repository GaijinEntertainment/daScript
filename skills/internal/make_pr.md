# Pre-PR Checklist

The --list-only discovery output is authoritative for auditor
allocation. Exactly one review-md-auditor per returned path.
Routed companion documents are the responsibility of their
parent auditor. Never discover checklists using filename globs.

Complete every step in order; fix a failure before proceeding.

**The mechanical gates are one command:** `daslang utils/internal/make-pr/main.das --` runs
sync -> stamp-reach -> jit-smoke (stamp-reach checks the changed record stores' engine stamps
are reachable from HEAD - a rebase orphans them; jit-smoke auto-skips when the diff has no JIT
surface), then chains `preflight --full` (`skills/internal/preflight.md` maps each gate to its
CI lane; review-md and ast-verify are its fast-tier gates, one pass each). `--only <gate>`
runs one gate by name - `--only dupes` for the duplicate-function report (advisory, triage is
yours, off the default chain), `--only review-md` / `--only ast-verify` for a rerun; `--no-preflight`
skips the chain; exit 2 names the red gate. This file is the authority on fix policy and on what
the tool prints as STILL YOURS. Commit, run it, push once (one batched PR).

**A gate run is watched, not waited for.** Start it in the background with its output in a log
file of its own, read the log after 1 minute and then at least every 5 minutes, and act on what
each read shows. Remove the log of the run before it first: a verdict read from an old log is a
verdict on another commit.

**The full preflight runs ONCE per PR - never a second full run.** On failure fix everything,
validate each fix with the **targeted** gate or an isolated repro (`make-pr --only <gate>` for
its own gates, `utils/internal/preflight/main.das -- --only <lane>` for a preflight lane - the
lanes a red fast tier skipped included, each run once - the failing test slice, a scratch
probe - minutes, not tens of minutes), say so in your summary, and let CI validate the tip. Later fix commits - its own findings, Copilot/CI rounds
(`skills/internal/babysit.md`) - do NOT re-trigger it.

**The tree is FROZEN while the chain runs** - no commits, no reconfigure, no `cmake
--install`, and never `ci/smoke_test_bundle.sh` (it hides `lib/` for its whole run, which
kills the chain's JIT loads, AOT links, and spawned tools mid-suite).

## The checklist

| Step | Gate / tool | Fix policy |
|---|---|---|
| 0 Sync | make-pr `sync` | Red = behind origin/master: rebase (never onto local `master`), re-run. A listed PR-set file you did not edit = the rebase went wrong; a conflict on a file also changed upstream keeps origin/master's. Squash only AFTER the rebase - `git reset --soft master` on a stale `master` bakes other PRs in; already pushed: rebase + `git push --force-with-lease`. Re-read any `skills/*.md` / `REVIEW*.md` the rebase changed |
| 0 Commit order | one `commit-auditor` (`.claude/agents/commit-auditor.md`) over `origin/master..HEAD`; its mechanical half is `ci/check_branch_history.py merges\|overwrites <base> HEAD` | No merge commit: the branch rebases onto origin/master, never merges it in (CI's `commit_messages` job fails on one). Fixes first, features after: every bug fix the branch carries is its own commit, ahead of every feature commit, so it can land or be cherry-picked without the feature. No commit rewrites or removes lines an earlier commit on the branch introduced - that change folds into the earlier commit (soft-reset and rebuild the series), so each commit reads as final. Each commit is one logical unit that reverts alone and leaves a tree that builds and passes - its tests ride in it; a commit that depends on an earlier one is rare and the PR body names it. A pin or version stamp (`LLVM_JIT_EMITTER_HASH`, `LLVM_JIT_CODEGEN_VERSION`) is the exception: every commit that changes what it covers sets it again |
| 0 Commit messages | the `git log` + `awk` check in `skills/internal/preflight.md` sec."extended_checks.yml - commit_messages" (CI's `extended_checks.yml` job) | Each message is a short, meaningful subject - an area tag from master's log plus one clause saying what changed, at most 72 characters - then a blank line and a short body wrapped at 80 (at most 1500 characters) that says why and the details a reviewer needs; the PR body carries the rest. Reword with `git commit --amend` or a rebase |
| 0 Untracked | preflight `untracked` gate | Empty at PR time - commit, delete, or ignore each (`.gitignore`; `.git/info/exclude` for box-local) |
| 0a0 Comment harvest | the diff's ADDED comments, per touched module root | Working comments are welcome while building the PR; this row is where they settle. When the diff adds comments beyond the hygiene skill's kept set, spawn ONE `harvester` per touched module root, scoped to the comments the diff adds (a full-file harvest is the on-first-touch sweep, not a PR gate). YOU rule on its ledger - RENAME first (the strongest resolution), RULE proposals land in the folder's REVIEW.md, a FACT lands as three things - the section, its `{#anchor}`, and the `[arch]` citation from the function the comment came from (the harvest duty in REVIEW_COMMON.md; the ledger names the citer), KEEP one-liners are `//!` contract comments, TODO signals are possibly unfinished PR work, lint candidates surface per CLAUDE.md's lint-opportunities rule. Sits before the audits because landings re-enter the diff |
| 0a REVIEW audit | preflight `review-md` gate (`make-pr --only review-md` reruns it alone) | Red = a discovered `REVIEW.das` gate failed - fail-fix, no agents until green. Then one `review-md-auditor` per checklist. Discovered rules bind on top of this file; checklist defects fixed in the same batch, then two dragon passes per rule document at most - one over the batch, one cold re-read whose serious findings close the round without a third read (`skills/review_md.md`, the damper) |
| 0a TDD audit | one `tdd-auditor` over the whole diff, REVIEW.md folders or not (`skills/tdd_audit.md`) | UNTESTED branch -> test in the same change, never a follow-up promise. UNPROVEN -> run its named settling gate or state the claim in the PR body. RETUNED/WEAKENED test edit -> restore the expectation/instrument or state the reason |
| 0a Dupe audit | one `dupe-auditor` over the whole diff (`skills/dupe_audit.md`) | DUPLICATE -> reuse the existing function, or state in the change why it cannot serve. TEMPLATABLE -> discuss the fold before any fix; a declined fold is named in the PR body's `### Not done` |
| 0a Serving-image audit | one `serving-image-auditor` over the whole diff, on ANY diff that touches `modules/dasLLAMA/` | DEFECT -> fix in the same change: the bytes come from the mint, and a load that cannot serve the home it was asked for fails naming the reason - it never serves another home in its place. MINT-ROUND-TRIP -> fold the passes into one. A finding is never ledgered and never declined in the PR body |
| 0a IR DSL audit | one `ir-dsl-auditor` over the whole diff, on ANY diff that changes code under `modules/dasLLVM/daslib/` (`modules/dasLLVM/CLAUDE.md`) | RAW -> rewrite the multi-line raw code with `ir_dsl` in the same change; a missing DSL operation is a one-line `def` added to `ir_dsl.das`, never a reason to keep the raw calls |
| 0a2 Style hygiene | `style-hygiene-auditor` (`skills/comment_style_hygiene.md`) | Mandatory run, non-blocking findings: fix each or consciously decline it |
| 0a3 Woodpecker | external codex round (`skills/internal/woodpecker.md`), background Bash at final branch shape; keep working the checklist while it runs | Every arc, trivial or not; non-trivial arcs re-round on the fixed tip. Verify each finding; harvest before step 6 |
| 0b Build drift | nuke `build/` only on the three symptoms below | No proactive clean build. Never run full preflight on a Debug host |
| 1 Lint | preflight lint gate (debug one file: MCP `lint`) | **Zero warnings** - CI runs the same utility on the whole tree. The gate applies `--fix` first: review the files it lists as `FIXED`, fold each edit into its commit, and re-run what the edit can affect. Fix the rest (idiom table in `CLAUDE.md`), or `// nolint:CODE` **with the reason**, for a known false positive only (handled types like `xml_node` need `var`) |
| 1.5 Dupes | `make-pr --only dupes` (scoping + report; modes: `skills/internal/detect_dupe.md`) - off the default chain, the rerun form when commits after row 0a add functions | The structural sweep alone; the verdicts are the row-0a `dupe-auditor`'s (`skills/dupe_audit.md`), which reads the code. Skip for tests/fixtures/generated-only PRs |
| 1.6 AST verify | preflight `ast-verify` gate (`make-pr --only ast-verify` reruns it alone) | **Zero** `AST verify` lines and no crash - the tree is clean tree-wide, so any report is a bug in what built the node. A compile error is not a failure (many tests assert one). Plain `--ast-verify` on ONE file names the pass that broke it (`skills/das_macros.md`) |
| 1.7 Workarounds | `git diff origin/master..HEAD` - read every changed file | A smell (below) is a STOP-and-decide: surface fix-vs-workaround and **ask the user** |
| 2 Tests | preflight tests gate (debug one file: MCP `run_test`) | A dasLLAMA PR plans its model runs by `skills/internal/dasllama_testing.md` first - intermediate PR or an arc's final one. Failures (assertions) and errors (compilation) both count. Fix yours and obvious pre-existing ones; **ask the user** about non-obvious - never call one pre-existing without checking the affected `tests/dasX/` against master's count. Changed `modules/X/daslib/`? Run that module's tests even if your build disables it (CI enables all of `ci/release_modules.txt`) |
| 2.5 JIT smoke | make-pr `jit-smoke` | The smoke files run through `dastest -jit`; a verifier error or a failed run is red. Widen to `tests/soa/test_soa_basic.das` + `tests/language/generics.das` for generic-instance or capture-frame changes. Windows `clang-cl` "program not executable" at the `.dll` link is linker discovery, not codegen - ignore it; end-to-end needs WSL (`skills/internal/wsl_ci_repro.md`) |
| 2.7 Type system | sequence smoke (commands in `skills/internal/preflight.md`) + externals sweep (`skills/internal/abi_break_sweep.md`) | Only when the PR changes the type system, generic binding rules, AST node layout, or widely-instantiated daslib generics (`builtin.das`, `safe_addr.das`, ...); neither gate overlaps the test suite |
| 3 AOT build | kill by path first (below), then `cmake --build build --config Release --target test_aot -j 64 -- /nodeReuse:false` in the background, its log read every 5 minutes (2-25 min) | Doesn't build: register new test directories in `tests/aot/CMakeLists.txt` (`skills/internal/aot_testing.md`); `error[50101]` is a hash desync (`skills/internal/aot_hash_desync_debugging.md`) |
| 3 AOT tests | `bin/Release/test_aot.exe -use-aot dastest/dastest.das -- --use-aot --color --failures-only --timeout 1800 --test tests` (the `-use-aot` / `--use-aot` doubling matches CI) | Same triage as step 2. PR CI builds only `test_aot_subset` - this run and the nightly cron are the only full-AOT checks |
| 4 Docs | see below | Skip when the PR only changes examples, tests, or non-public code |
| 5 Format | MCP `format_file` on all changed `.das` in ONE batched call | Only files in the PR, every era - it handles gen1 and `.das_project`, and CI fails on unformatted gen1; no folder arms comment stripping any more - comments are harvested (row 0a0), never formatter-deleted. Verify the files still compile. New comments written after 0a0 re-run that row before continuing. CI's `utils/das-fmt/dasfmt.das -- --path ./ --verify` wraps the same engine and the same policy |
| 5 `.md` stop | `git diff --name-only origin/master..HEAD \| grep '\.md$'` | Any match: STOP, list the changes, ask the user to review BEFORE push |
| 6 PR | GitHub MCP `create_pull_request` or `gh pr create` | Body follows the two-layer template below. On a squashed branch every later fix is `git commit --amend --no-edit` + force-push, never a new commit |
| 6 Nightly arm | `#nightly` in the PR body (or the `run-nightly` label) | Per-PR CI never walks the nightly lanes - the whole-tree lint, the sanitizer cells, windows Debug, mingw, clang-cl, the full AOT suite, the backend sweeps and the extended checks' nightly jobs. A PR that changes a file under `src/` or `include/` arms itself. Arm the rest when the diff can break a lane per-PR CI does not run: the pinned dasLLVM emitter set, AST node layout, the type system or generic binding, semantic-hash or AOT surface, a generator whose output is committed, or simply a diff too broad to reason about lane by lane. A one-line fix, a `.das`-only edit, docs or tests alone do not need it. A PR closing a `nightly-failure` issue arms itself. `#nightly` is alphabetic, so GitHub does not autolink it the way it does a bare `#N`. The arm is a case-insensitive substring test over the whole body, so a negation ("no `#nightly`") ARMS it - a body that does not want the nightly never spells the token; say "the nightly arm stays off" |
| 6a Babysit | continue into `skills/internal/babysit.md`; triage every comment per `skills/internal/review_triage.md` | Creating the PR does not end the workflow; the stop rule and merge gate are babysit sec.0's |
| 7 Post-land sweep | `git ls-files --others --exclude-standard` | Babysit rounds mint debris after the `untracked` gate - sweep it per Workspace Hygiene in `CLAUDE.md` (probe scripts, dumps, `__pycache__`, ad-hoc logs, typically `_`-prefixed) |

## 0a0-0a3. Agent topology

**The order is strict: row 0a0 FINISHES - the harvester's ledger ruled, every accepted landing
applied (the `[arch]` citations, the anchors, the REVIEW.md rules, the `//!` keepers), the
amend committed - before ANY agent of 0a, 0a2, 0a3 or the review round spawns.** The audits
exist to check the harvested tree: a `review-md-auditor` reads whether the landed rules bind,
the `style-hygiene-auditor` reads the surviving comments, LINT026 reads the citations. An
audit started beside the harvester audits a tree that no longer exists by the time it
reports, and its verdicts are noise. "Final branch shape" for the woodpecker means the same
thing: after the harvest landed. Nothing runs concurrently with the harvester except the
harvester itself (one per module root, in one message).

**0a0** - ONE `harvester` (`.claude/agents/harvester.md`) per touched module root, scoped to the comments the diff adds; it edits only the source files (deletions, `//!` compressions) and PROPOSES every document landing - the session rules on the ledger and lands what it accepts. Same registry caveat as 0a.

**0a** - ONE `review-md-auditor` (`.claude/agents/review-md-auditor.md`) per discovered checklist, each auditing only its own under the self-review rule, plus ONE `tdd-auditor` (`.claude/agents/tdd-auditor.md`) and ONE `dupe-auditor` (`.claude/agents/dupe-auditor.md`) for the whole diff, ONE `serving-image-auditor` (`.claude/agents/serving-image-auditor.md`) when the diff touches `modules/dasLLAMA/`, ONE `ir-dsl-auditor` (`.claude/agents/ir-dsl-auditor.md`) when the diff changes code under `modules/dasLLVM/daslib/`, and ONE `commit-auditor` (`.claude/agents/commit-auditor.md`) over the commit series; merge the reports. **Registry caveat: agent definitions snapshot at session start - a just-pulled or just-edited definition only exists in the NEXT session.** A non-trivial change runs the full round (`skills/internal/review_round.md`) on top; these instances are its surfacing phase, not a repeat.

**0a2** - `style-hygiene-auditor` (`.claude/agents/style-hygiene-auditor.md`): one instance over the whole changed set for a small diff, one per file cluster (directory or language) for a large one, reports merged. Same registry caveat.

**Every auditor's report is on disk.** Each agent of 0a and 0a2, and the dragon, writes the report it returns to
`logs/audits/<branch>/<tip>-<agent>-<subject>.md` in the main checkout (gitignored) and names the file on its last
line. Read a finding you did not act on from there in a later session - a checklist's self-review defects among
them - before running the audit again.

**0a3** - no agent: the damper, the verify-before-believing loop, and the no-codex-on-PATH fallback are all in `skills/internal/woodpecker.md`.

## 0b. Build-config drift

**No per-PR clean-build step** - `skills/internal/build_and_debug.md` repairs every other build failure. Nuke and reconfigure only on these three symptoms:

- **MSVC `LNK2038` `/MT` vs `/MD`** (canonically `dasModuleHV`) - a cache var (e.g. `DAS_USE_STATIC_STD_LIBS`) toggled across configures leaves `.vcxproj`s on one CRT and the cache on another.
- **Stale `ExternalProject` byproducts** - libhv's `hv_static.lib` freezes at the CRT it first built with.
- **Build/link errors that survive a full rebuild** of the affected target and vanish in a fresh build dir.

```bash
rm -rf build                                            # sanctioned only on the symptoms above
# Set DASLANG_OPENSSL_DIR first, or this rebuilds OpenSSL from source (build_and_debug.md)
cmake -S . -B build -DDAS_HV_DISABLED=OFF -DDAS_LLVM_DISABLED=OFF -DDAS_AUDIO_DISABLED=OFF \
  -DDAS_PUGIXML_DISABLED=OFF -DDAS_SQLITE_DISABLED=OFF -DDAS_GLFW_DISABLED=OFF   # ci/release_modules.txt
cmake --build build --config Release -j 64              # in the background, log read every 5 minutes
```

After a rebase pulling in C++ changes, rebuild incrementally before trusting test or AOT results - a stale `bin/test_aot` fails AOT where interp passes.

**Never run full preflight with a Debug host** - preflight rejects Debug before starting. When `LNK1104` on `bin/Release/libDaScriptDyn_runtime.dll` blocks the Release build, terminate the MCP host holding it (its watcher restarts it) and retry - never fall back to Debug to spare the host.

## 1.7. Workaround smells

Read the whole diff: *is this change compensating for something that should already work?*

- **Redundant step** - a close/reset/refresh after an action that already does it; a `sleep`/retry to line timing up.
- **Divergence compensation** - a synthetic or programmatic path behaves differently from the real user action and you papered over the gap. **Invariant: synthetic input MUST equal real input, side effects included** - synth mouse == real mouse, injected / L2 click == real click, remote value-set == real edit. The divergence is a framework bug to fix at the source layer, never route around in app, test, or recording.
- **Special-case branch** - a button for an action that already has a key; an injection rail because "the gesture doesn't fire"; a flag toggled only to dodge a misbehavior.
- **Copied-from-here justification** - "the codebase already does it this way" is not validation; in AI-assisted code you may be copying a *past* workaround. Validate against upstream semantics, not local precedent.

The call is the user's: name the divergence, offer (1) fix at source vs (2) keep the workaround, **ask before shipping the compensating code**. After a root-cause fix in a dependency, note the now-redundant compensations elsewhere.

## 3. Kill by path, never by image name

`taskkill /IM daslang.exe` kills every daslang on the box, including the servers other sessions depend on - they die with a silent exit 1 and no log.

```powershell
# Only processes running from THIS tree
Get-Process daslang,daslang-live,mcp -ErrorAction SilentlyContinue |
  Where-Object { $_.Path -like "$(Get-Location)\*" } | Stop-Process -Force
```

## 4. Documentation

Run when any changed: `daslib/*.das` publics (added, removed, renamed, re-signed) or their `//!` comments; C++ bindings in `modules/*/src/*.cpp` or `src/builtin/*.cpp` adding public functions, types, or fields; **fields or enum values added, REMOVED, or reordered** in a C++ type documented under `doc/source/stdlib/handmade/` - das2rst validates those **positionally** (line 1 = type description, line N+1 = Nth field/value) - a removal is as CI-fatal as an addition; RST under `doc/source/`; `das2rst.das` or `daslib/rst.das` / `rst_comment.das`.

Substeps by what changed: handwritten RST only -> **4f, 4g** (das2rst regenerates daslib, not handwritten pages); `//!` comments / new daslib publics / C++ bindings -> **4a-4g**; both, or `das2rst.das` / `rst.das` itself -> **all**. The five CI doc gates: `skills/internal/preflight.md`.

**4a** group the new publics (`group_by_regex` in `das2rst.das`) -> **4b** `bin/Release/daslang.exe -documentation doc/reflections/das2rst.das` -> **4c** fill every `// stub` under `doc/source/stdlib/handmade/` -> **4d** re-run 4b -> **4e** `grep -c Uncategorized doc/source/stdlib/generated/*.rst | grep -v ':0$'` must be empty -> **4f** delete `doc/sphinx-build`, then `sphinx-build -j auto -b html -d doc/sphinx-build doc/source site/doc` -> **4g** stage it all. Mechanics: `skills/internal/documentation_rst.md`. On top of them:

- das2rst **stops at the FIRST validation panic** - one CI round hides N-1 issues, so loop 4b locally until clean.
- CI runs `sphinx-build -W`: **any** warning fails, including classes only handwritten RST produces - never skip 4f. Two non-obvious ones: a title's over/underline must be at least as long as the title in SOURCE characters (backticks and inline-code spans count); a page not in a `.. toctree::` warns "document not in any toctree".
- 4g stages every changed and new file under `doc/` and `doc/reflections/` (amend on a squashed branch): `git ls-files --others --exclude-standard doc/source/stdlib/` must be empty - CI fails on untracked generated files.

## 6. The PR body - two layers, one artifact

**Top - the reviewer document.** The consumer-impact line when there is one, then four parts in this order: `**Why.**`, `**What changes.**`, `**Observable behavior.**`, `**Where to look.**` - bold labels spelled exactly so, never markdown headers, nothing else before the `<details>` block. Budget: 100 words; 200 is the ceiling, not a second target - a reviewer reads the top in thirty seconds.

- ESL-plain: short sentences, common words, no idioms, one clause per thought.
- **Line 1 = consumer impact, bold** whenever there is any - ABI break, required rebuild, behavior change; never buried in a bullet.
- `**Why.**` - the problem, prose, one or two sentences. A measured problem carries the number that proves it; a correctness problem carries the wrong behavior. No history of how it was found.
- `**What changes.**` - a bullet list, one bullet per mechanism, one sentence each: what the code does now that it did not before.
- `**Observable behavior.**` - a bullet list of `before -> after` lines: what a user, a test, or CI sees differently. Never omitted: with nothing to list it reads `**Observable behavior.** None - <why nothing>.` (`None - refactor only.`, `None - docs only.`).
- `**Where to look.**` - entry points and risky spots, prose, one sentence.
- In the top layer, never narrate machinery (agents, review rounds, gate lists) - state conclusions; a finding's origin is at most a tag ("negative-controlled"). A skipped or deviating gate is disclosed in `### Validation`, never up top.
- Rationale for the change past the `**Why.**` part is cut, not moved down the body. A present-tense mechanism worth keeping lands in the touched folder's ARCHITECTURE.md in the same change; the rest is history and stays in git.

**Fold - the ledger.** One `<details>` block. Heading names are FIXED - later sessions grep for them. Omit an empty section; never rename one.

- `### Validation` - exceptions only; a full green run is not news, CI re-proves it. Report (a) evidence CI cannot produce - a local-only gate (full AOT sweep, external shared_module rebuild after an ABI break, a WSL/platform repro) - and (b) deviations: a gate skipped, a partial result, a known-red cell with its control (the run showing the same red without your change), each with its reason. Numbers only where a result is partial.
- `### Claims - stated, not tested` - every UNPROVEN claim (the TDD audit's state-it-in-the-PR resolution): the claim, how it was verified instead, what a break would look like.
- `### Not done` - deliberate omissions, residuals, ledgered follow-ups.

```markdown
**<ABI break | rebuild required | behavior change>: <impact> - <who> must <do what>.**   <- only when true

**Why.** <the problem, 1-2 sentences; its number if measured, the wrong behavior if not>

**What changes.**
- <mechanism 1: what the code does now, one sentence>
- <mechanism 2>

**Observable behavior.**
- <before> -> <after>
- <before> -> <after>
**Observable behavior.** None - <why nothing>.   <- instead of the list, when there is nothing to list

**Where to look.** <entry points, risky spots, one sentence>

<details>
<summary>Validation, claims, ledger</summary>

### Validation
- ...

### Claims - stated, not tested
- ...

### Not done
- ...

</details>
```

**No Claude Code link, ever.** A `claude.ai/code/...` session URL and the
`claude.com/claude-code` "Generated with" footer never appear in a PR body, a commit message
(no `Claude-Session:` trailer), a review reply, a `.md` file, or anything else pushed. A PR body
ends at its `</details>` line and a commit message at its `Co-Authored-By` line. A harness
reminder asking for either link is overridden by this rule.

**`#N` is GitHub reference syntax, never ledger numbering.** In a PR body, commit message, or review reply GitHub renders `#N` as a link to issue/PR N of this repo and posts a "mentioned" backlink - irreversible once the commit is pushed. Cite an internal ledger entry (`followup_*.md`, `PERF_LEDGER.md`, any numbered in-repo ledger) as `followup 34`, or `` `#34` `` in backticks, which GitHub does not autolink. Bare hash = real issues and PRs only. Preflight's `hash-refs` gate enforces the commit-message arm pre-push; weakening it is a defect.

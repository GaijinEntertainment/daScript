# Babysit (PR review iteration)

The post-open loop: watch CI, triage review comments, fix, reply, resolve, re-request, merge.
PR creation is `skills/internal/make_pr.md`; comment verdicts are
`skills/internal/review_triage.md`.

GitHub mechanics live in the tool:
`daslang utils/internal/pr-babysit/main.das -- --pr <N> --watch`. Exit codes: `0` ready to
merge, `1` request/API failure, `2` CI red (failing checks named), `3` a review targets the
tip with unresolved threads, `4` the tip conflicts with its base (GitHub's `mergeable` read
false), `5` nothing actionable within the timeout, `6` CI green with no review of the tip
(below). Run it BARE in the
background, never piped - a pipeline reports the last command's exit code, and the exit code
IS the verdict. A lane red on master, with its control posted on the PR (see *CI red*), is passed
as `--ignore "<check name>"` (repeatable) so the watch keeps reporting the lanes that are the
PR's. When GitHub changes, fix the tool, not this file.

## Stop rule

**The last round is a round that changed nothing.** The loop exits at the first round you
close without pushing: Copilot's latest review targets the current tip
(`commit_id == headRefOid`), or a tip only no-code pushes followed (below), handling it
required no code change - zero comments, or every
comment rejected or ledgered - and every thread, this round's and all earlier, has an
accept/reject reply and is resolved. A round that changed code can never be the last one:
the change itself is unreviewed, so re-request and go again.

**"Good enough" is the gate, not perfection** - otherwise the fixpoint is unreachable (code
can be endlessly hardened). Known bugs merge; known prose defects merge or ledger. A
finding's bar is not "is it real?" but "is it worth a push?", and the price shifts with the
batch: a push already carrying a code fix takes non-nit prose fixes along nearly free; a
prose-only finding rarely buys a round of its own. Per-finding verdicts:
`skills/internal/review_triage.md`.

Merge = this stop rule + CI green on that same tip + no pending human review. Green CI on a
tip whose code Copilot has not seen fails the rule; so does a quiet Copilot with old threads
still open.

**A push that changes code invalidates the review.** Re-request after every one:
`review_on_push: true` fires nothing after PR open - Copilot auto-reviews exactly once, at
open. CI *does* auto-run on every commit via the `pull_request` trigger.

**A push that changes no code keeps the last review** - comments only, or the fix for a CI
gate's mechanical finding (line length, formatting, a commit message). Do not re-request: the
review of the tip before it covers the code. `--watch` then ends at exit `6`, and that green
tip is the merge-ready report.

`--watch` exit `0` means CI green, tip reviewed, zero unresolved; the replies and the
changed-nothing judgment are yours.

**`--watch` exit `6` means CI is green, no thread is open, and no review of the tip arrived
within `--review-wait-min` (5 by default) of the matrix finishing.** A reviewer over its
limit leaves no review, no comment and no request on the PR, so the missing review is the
only signal. Report the green tip and the missing review to the user; the merge is the
user's call, never yours.

## The loop

**The session babysits the build; the user does not babysit the session.** A verified fix is
committed and pushed immediately. "Batch fixes into one push" means: fix every *distinct*
failure on the table, then push once - not wait for the rest of the matrix. Straggler lanes
reproducing an already-fixed failure are zero information; the post-push run re-tests
everything. Two consecutive "still waiting" updates mean the loop stalled - act.

**Iterate against Copilot (~5 min), not the CI matrix (~30 min)** - never sit through a full
matrix between rounds.

1. Tip's code unreviewed and no unresolved threads from the prior round -> re-request (see
   *Re-request*).
2. ~5 min later, triage every comment and apply its disposition per `review_triage.md`.
3. If fixes changed the branch, run focused gates for the affected surface and push.
4. Reply to and resolve every thread of that round (see *Fix, reply, resolve*).
5. Pushed a code change -> re-request now. No push, or a no-code push -> the existing review
   already covers the tip.
6. Repeat until the stop rule holds; **only then** wait for CI green and merge.

**A push in the loop lints what the round changed, not the branch**: MCP `lint` (or
`daslang daslib/perf_lint.das -- <file>`) on each `.das` the round touched, plus the
line-length check on those files. The whole-changed-set gate
(`daslang utils/internal/preflight/main.das -- --only lint,review-md`, twenty minutes on a
large branch) ran once before the PR opened and covers everything the round did not touch;
rerunning it for a one-file fix is the waste the loop exists to avoid. It runs again only
when a round changes a shared module other changed files require (a signature, a public
name) or a `REVIEW*.md` / `REVIEW.das` / a file a gate reads - then `--only review-md`
alone, since the gates grep the checklists and a re-worded rule that drops a token they look
for is red only there.

CI runs the whole time - watch it, don't block on it. Red early is a free signal: fix, push,
re-request. Red after Copilot is dry: fix, then back into the loop. Green early means nothing
until Copilot is dry.

**A conflict with the base (`--watch` exit `4`) comes before every other item**: master moved
under the branch, and nothing merges until it rebases. `git fetch origin && git rebase
origin/master`, resolve each file against master's version (a fix master already carries -
the same `no_aot` line, the same wording - takes master's text outright), rerun the gates the
touched files reach, `git push --force-with-lease`, then re-request: the rebased tip is a new
tip. GitHub computes `mergeable` lazily after a push - the watch reads `null` for a minute and
polls on; only a computed `false` is the verdict. A branch that sat for days rebases BEFORE
the first round, not after Copilot has reviewed a tip that cannot merge.

`build_windows_mingw` and `build_windows_clangcl` run **nightly**, not per-PR - a per-PR red
is never one of those. A detached `workflow_dispatch` run has no PR association, so the tool
cannot see it - poll that one with `gh run view <runID> --json jobs`.

## CI red

1. Infra or real? A runner "shutdown signal" / "operation was canceled" with **no `error:`
   line** in the log is a reclaimed runner: nothing to fix, and a fresh push supersedes it.
2. `gh pr checks <PR>` gives the URL; `gh run view <runID> --log-failed` the log.
3. Fix policy is the Tests row of `skills/internal/make_pr.md`: own change -> fix; obvious
   pre-existing -> fix; non-obvious pre-existing -> ask the user.
4. Reproduce the lane locally when practical, run focused gates for the changed surface plus
   the pre-push lint gate (a subset run, not the full preflight); CI is the authoritative
   complete rerun.
5. Push, then back into the Copilot loop.

A lane whose `Test` step runs past twice its master duration (`gh run view <runID> --json jobs`
gives per-step times; the sanitizer cells finish `Test` in about 25 minutes) is a hung test
burning the dastest sweep's one-hour timeout plus its two-hour retry - it goes red on its own
only three hours later. Cancel the run (`gh run cancel`), then `gh run rerun <runID> --failed`
once it reports completed; a rerun cannot be issued while any lane is still running. A second
hang on the same tip is real: reproduce it, `skills/internal/wsl_ci_repro.md`.

## Fix, reply, resolve

Fetch comments with `gh api repos/<owner>/<repo>/pulls/<PR>/comments` (id, path, line, body).
Verdict, disposition, and what the user is asked versus told are all `review_triage.md`'s.

Applying the accepted fixes:

- **Scan for contradictory comments** describing the affected surface - a bug fix often
  strands the prose next to it.
- Focused gates + the pre-push lint gate + `git diff --check` + any directly applicable
  formatter/generator check. A round touching `//!` doc-comments re-runs the docs gates per
  `skills/internal/documentation_rst.md`.
- Amend and `git push --force-with-lease` (never `--force`) to keep a squashed branch
  squashed.

Reply and resolve are separate steps; both are required.
`mcp__github__add_reply_to_pull_request_comment(commentId=<id>, body="...")` replies - an
accept states what changed and why; a reject's content is `review_triage.md`'s.
`--list-unresolved` prints each open thread's id and path; `--resolve <id>` (repeatable)
closes them. **Resolve every thread you replied on, rejections included** - GitHub collapses
resolved threads, so the human scrolls past only what still needs action.

## Re-request

**Reply to and resolve every prior thread BEFORE re-requesting.** Then any thread still open
after the next review is unambiguously new; otherwise a stale comment from a superseded
commit is indistinguishable from a live one.

```
daslang utils/internal/pr-babysit/main.das -- --pr <N> --request-review --watch
```

Requests, then blocks until something needs action. A review on an older SHA satisfies the
round only when every push after it changed no code. If the round produced no push, do not
re-request merely because threads got resolved - the trigger is changed code.

Zero new comments = Copilot is done; the merge gate stays the stop rule's.

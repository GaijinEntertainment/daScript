# Babysit (PR review iteration)

The post-open loop: watch CI, triage review comments, fix, reply, resolve, report
merge-ready. PR creation is `skills/internal/make_pr.md`; comment verdicts are
`skills/internal/review_triage.md`.

GitHub mechanics live in the tool:
`daslang utils/internal/pr-babysit/main.das -- --pr <N> --watch`. Exit codes: `0` the part
of the stop rule the tool reads holds, `1` bad arguments or a failed `--resolve` /
`--list-unresolved`, `2` CI red (failing checks named), `3` a review thread is open,
whichever commit it was left on, `4` the tip conflicts with its base (GitHub's `mergeable`
read false), `5` nothing actionable, or no successful read, within the timeout.
Run it BARE in the background, never piped - a pipeline reports the last command's exit
code, and the exit code IS the verdict. A lane red on master, with its control posted on the
PR (see *CI red*), is passed as `--ignore "<check name>"` (repeatable) so the watch keeps
reporting the lanes that are the PR's. When GitHub changes, fix the tool, not this file.

## Reviews

**Never request a bot's review on the PR, never wait for one, and never count one toward
merge-ready.** `skills/internal/make_pr.md` runs the automated reviews before the PR opens.
Triage every comment that arrives on the PR, whoever wrote it, per
`skills/internal/review_triage.md`.

## Stop rule

**The PR is merge-ready when every check on the tip is green, skipped, or passed as
`--ignore`, the tip does not conflict with its base, no human review is pending, every
comment from somebody else that makes a claim or asks for something has an accept/reject
reply, and every thread is resolved.** The merge is the user's call, never yours.

**"Good enough" is the gate, not perfection** - code can be endlessly hardened. Known bugs
merge; known prose defects merge or ledger. A finding's bar is not "is it real?" but "is it
worth a push?", and the price shifts with the batch: a push already carrying a code fix
takes non-nit prose fixes along nearly free; a prose-only finding rarely buys a push of its
own. Per-finding verdicts: `skills/internal/review_triage.md`.

`--watch` exit `0` means that for 90 seconds of successful polls in a row (three at the
default interval) the same tip had a listed check, every check that is not ignored had
passed or was skipped, GitHub had computed the tip mergeable, and no thread was open. The
human review and the comments outside a thread are yours to read: `gh pr view <N> --json
reviewRequests,comments,reviews`.

## The loop

**The session babysits the build; the user does not babysit the session.** A verified fix
is committed and pushed immediately. "Batch fixes into one push" means: fix every
*distinct* failure on the table, then push
once - not wait for the rest of the matrix. Straggler lanes reproducing an already-fixed
failure are zero information; the post-push run re-tests everything. Two consecutive "still
waiting" updates mean the loop stalled - act.

Run `--watch` and act on its exit code. After every step but `0`, start it again:

- `4`: rebase (below).
- `2`: fix each red (see *CI red*) and push.
- `3`: triage every comment and apply its disposition per `review_triage.md`. If fixes
  changed the branch, run focused gates for the affected surface and push. Reply to and
  resolve every thread (see *Fix, reply, resolve*).
- `5`: when the log ends in `api read failed`, repair `gh` first (`gh auth status`).
- `0`: read the rest of the stop rule. A comment outside a thread with no reply: handle it
  as in `3`. A human review still pending: tell the user the PR waits on it, and do not
  report merge-ready. All of it holds: report merge-ready.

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

CI runs the whole time - watch it, don't block on it. Red early is a free signal: fix it and
push.

**A conflict with the base (`--watch` exit `4`) comes before every other item**: master moved
under the branch, and nothing merges until it rebases. `git fetch origin && git rebase
origin/master`, resolve each file against master's version (a fix master already carries -
the same `no_aot` line, the same wording - takes master's text outright), rerun the gates the
touched files reach, `git push --force-with-lease`. GitHub computes `mergeable` lazily
after a push - the watch reads `null` for a minute, and a `null` holds back exit `0`; only
a computed `false` is exit `4`.

`build_windows_mingw` and `build_windows_clangcl` run **nightly**, and on a PR only when it
arms the nightly lanes (`skills/internal/make_pr.md`, the Nightly arm row). A detached
`workflow_dispatch` run has no PR association, so the tool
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
5. Push, then back into the loop.

A lane whose `Test` step runs past twice its master duration (`gh run view <runID> --json jobs`
gives per-step times; the sanitizer cells finish `Test` in about 25 minutes) is a hung test
burning the dastest sweep's one-hour timeout plus its two-hour retry - it goes red on its own
only three hours later. Cancel the run (`gh run cancel`), then `gh run rerun <runID> --failed`
once it reports completed; a rerun cannot be issued while any lane is still running. A second
hang on the same tip is real: reproduce it, `skills/internal/wsl_ci_repro.md`.

## Fix, reply, resolve

Fetch comments with `gh api repos/<owner>/<repo>/pulls/<PR>/comments` (id, path, line, body);
a comment outside a thread - on the PR's conversation, or the body of a review - comes from
`gh pr view <N> --json comments,reviews`.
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
accept states what changed and why; a reject's content is `review_triage.md`'s. A comment
outside a thread is answered on the PR's conversation (`mcp__github__add_issue_comment`),
naming the comment it answers.
`--list-unresolved` prints each open thread's id and path; `--resolve <id>` (repeatable)
closes them. **Resolve every thread you replied on, rejections included** - GitHub collapses
resolved threads, so the human scrolls past only what still needs action.

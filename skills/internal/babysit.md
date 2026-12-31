# Babysit (PR review iteration)

The post-open loop: watch CI, triage review comments, fix, reply, resolve, send the one
re-request when the pushes are significant, report merge-ready.
PR creation is `skills/internal/make_pr.md`; comment verdicts are
`skills/internal/review_triage.md`.

GitHub mechanics live in the tool:
`daslang utils/internal/pr-babysit/main.das -- --pr <N> --watch`. Exit codes: `0` ready to
merge, `1` request/API failure, `2` CI red (failing checks named), `3` a review targets the
tip with unresolved threads, `4` the tip conflicts with its base (GitHub's `mergeable` read
false), `5` the timeout ended first - a thread can still be open (*Stop rule*), `6` CI green with no
review of the tip
(below). Run it BARE in the
background, never piped - a pipeline reports the last command's exit code, and the exit code
IS the verdict. A lane red on master, with its control posted on the PR (see *CI red*), is passed
as `--ignore "<check name>"` (repeatable) so the watch keeps reporting the lanes that are the
PR's. When GitHub changes, fix the tool, not this file.

## Review budget

**A PR gets at most two Copilot reviews: the one requested when the PR opens, and one
re-request.** Copilot reviews are a monthly budget every PR of the repo draws on, and a
reviewer over its limit reviews nothing for the rest of the month. The ruleset `Copilot
review for default branch` (repo settings) requests the first review and has `review_on_push`
off, so no push requests one. A review that did not come is never asked for again.

**The re-request is sent last, and only on a significant change.** It goes out once CI is
green and every fix is pushed - the first review's findings, the CI reds, the human
comments - so it reads the tip that merges. The pushes since a review are the difference
between the commit it read (its `commit_id`) and the tip:
`git range-diff --creation-factor=100 origin/master <commit_id> <tip>`. A line with `-:` on
either side is a commit without a pair, and range-diff prints only its title: read that
commit with `git show <sha>`. The pushes are significant
when they change what the code does in a way the review did not propose: a new `if` arm, a
new code path, a changed algorithm, a new public name. Not significant: a review comment
applied as written, a CI gate's mechanical fix (line length, formatting, a commit message),
comments and documents, a test-only change, a rebase whose conflict resolutions keep what the
code does.

**Nothing is pushed between the PR opening and the first of these: the first review arrives,
a refusal arrives (below), or a `--watch` ends at exit `6` - unless CI is red or the tip
conflicts with its base.** A push in that window leaves the first review on a superseded tip.

**A review whose body says Copilot was unable to review is no review.** A reviewer over its
limit leaves either nothing at all or that refusal, on the tip. `--watch` takes the refusal
for a review of the tip and can exit `0` on it: read the body of Copilot's latest review
before calling a tip reviewed.

## Stop rule

**The PR is merge-ready when CI is green on the tip, no human review is pending, every thread
has an accept/reject reply and is resolved, and one of these holds:**

- Copilot's latest review targets the tip (`commit_id == headRefOid`);
- the pushes since Copilot's latest review are not significant (*Review budget*);
- Copilot brings nothing more: the re-request was sent and its watch has ended, with a
  review or without one; or the first review never came - a `--watch` ended at exit `6` with
  no review on the PR, or Copilot's only answer is a refusal.

Under the last two the merge-ready report names what Copilot did not read: each change in
the difference between the commit it read and the tip, or the whole PR when it read none. A
quiet Copilot with old threads still open fails the rule. The merge is the user's call, never
yours.

**"Good enough" is the gate, not perfection** - code can be endlessly hardened. Known bugs
merge; known prose defects merge or ledger. A finding's bar is not "is it real?" but "is it
worth a push?", and the price shifts with the batch: a push already carrying a code fix
takes non-nit prose fixes along nearly free; a prose-only finding rarely buys a push of its
own. Per-finding verdicts: `skills/internal/review_triage.md`.

`--watch` exit `0` means CI green, tip reviewed, zero unresolved; the replies are yours.

**`--watch` exit `6` means CI is green, no thread is open, and no review of the tip arrived
within `--review-wait-min` (5 by default) of the watch first seeing the matrix green.** A tip
pushed after Copilot's latest review ends here, and so does a PR whose reviewer is over its
limit and leaves nothing. Next: re-request if *Review budget* allows it, else report
merge-ready.

**A thread open on a tip Copilot did not review keeps the watch polling until exit `5`.**
On every exit `5` run `--list-unresolved` and triage each thread it prints; when it prints
none, start the watch again, without `--request-review`. After a push made before the first
review arrived, run it 15 minutes after the PR opened too.

## The loop

**The session babysits the build; the user does not babysit the session.** Outside the
first-review window (*Review budget*), a verified fix is committed and pushed immediately.
"Batch fixes into one push" means: fix every *distinct* failure on the table, then push
once - not wait for the rest of the matrix. Straggler lanes reproducing an already-fixed
failure are zero information; the post-push run re-tests everything. Two consecutive "still
waiting" updates mean the loop stalled - act.

**A push is not followed by a Copilot request or by a wait for a Copilot review; the one
request is the re-request step below.** The steps, in order:

- The first review usually arrives within 15 minutes of the PR opening. Triage every comment
  and apply its disposition per `review_triage.md`.
- If fixes changed the branch, run focused gates for the affected surface and push. Reply to
  and resolve every thread of that review (see *Fix, reply, resolve*).
- Watch CI; fix each red (see *CI red*) and push.
- CI green and every fix pushed: when the pushes since the first review are significant and
  no re-request was sent, re-request (see *Re-request*), then triage, fix, reply and resolve
  as for the first review.
- The stop rule holds: report merge-ready.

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
push, in the first-review window too.

**A conflict with the base (`--watch` exit `4`) comes before every other item**: master moved
under the branch, and nothing merges until it rebases. `git fetch origin && git rebase
origin/master`, resolve each file against master's version (a fix master already carries -
the same `no_aot` line, the same wording - takes master's text outright), rerun the gates the
touched files reach, `git push --force-with-lease`. A rebase is significant only when a
conflict's resolution changes what the code does (*Review budget*). GitHub computes
`mergeable` lazily after a push - the watch reads `null` for a minute and polls on; only a
computed `false` is the verdict. A branch that sat for days rebases BEFORE the PR opens, not
after Copilot has reviewed a tip that cannot merge.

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
5. Push, then back into the loop.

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
daslang utils/internal/pr-babysit/main.das -- --pr <N> --request-review
daslang utils/internal/pr-babysit/main.das -- --pr <N> --watch --review-wait-min 30
```

The first sends the request and returns; the second blocks until something needs action.
They are never one command: `--request-review --watch` sends the request again, by GraphQL,
at half the watch's timeout when no review of the tip has come, and a slow review then costs
the PR a third one. This is the PR's one re-request (*Review budget*). Before sending it,
list the requests Copilot already got, one line each:

```
gh api repos/<owner>/<repo>/issues/<N>/timeline --paginate --jq '.[] | select(.event == "review_requested" and .requested_reviewer.login == "Copilot") | .created_at'
```

Send only when it prints exactly one line - the request at open - and that request brought
a review. Two lines or more mean the re-request is spent, whoever sent it: do not send. The
stop rule's last case then holds once a review newer than the last line is on the PR, or 30
minutes after that line. Exit `6` of this watch, and nothing earlier, means the re-request
brought no review back.

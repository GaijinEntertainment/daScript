options gen2

// pr-babysit - the GitHub mechanics of the babysit loop (skills/internal/babysit.md keeps the policy).
// Exit codes: 0 ready to merge, 1 request/api failure, 2 CI red,
// 3 an open review thread,
// 4 the tip conflicts with its base (rebase before anything else),
// 5 watch timeout, 6 CI green but no review of the tip within
// --review-wait-min, 7 the review budget refuses --request-review.
// Thread resolution is GraphQL-only - REST has none.
// Bot reviewers never appear in requested_reviewers or
// reviewRequests: a request is read from the issue timeline, a review
// from /pulls/N/reviews - commit_id == the tip, and a body that does
// not open with Copilot's refusal.

require strings
require daslib/fio
require daslib/clargs
require daslib/strings_boost
require daslib/strings_convert
require watch_verdict
require ../../common/text_lines.das

let COPILOT = "copilot-pull-request-reviewer[bot]"

[CommandLineArgs]
struct Config {
    @clarg_required
    @clarg_doc = "Pull request number"
    pr : int

    @clarg_doc = "GitHub repository, owner/name"
    repo : string = "GaijinEntertainment/daScript"

    @clarg_doc = "Request Copilot's second review, of the current tip; exit 7 if the budget refuses"
    request_review : bool

    @clarg_doc = "Block until action is needed; the exit code names it (the header lists them)"
    watch : bool

    @clarg_doc = "List unresolved review threads, GraphQL id and path per line"
    list_unresolved : bool

    @clarg_doc = "Resolve a review thread by GraphQL id (repeatable)"
    resolve : array<string>

    @clarg_doc = "A check name whose red is master's, with the control posted on the PR - not counted by --watch (repeatable)"
    ignore : array<string>

    @clarg_doc = "Watch poll interval, seconds"
    interval_sec : int = 30

    @clarg_doc = "Watch timeout, minutes"
    timeout_min : int = 45

    @clarg_doc = "Minutes a green tip waits for its review before --watch exits 6"
    review_wait_min : int = 5
}

def private gh(args : array<string>; var out : string&) : int {
    var argv <- ["gh"]
    argv |> push_from(args)
    return run_and_capture(argv, out, 120.0)
}

def private gh_line(args : array<string>) : string {
    var out : string
    return gh(args, out) == 0 ? trim(out) : ""
}

def private head_sha(cfg : Config) : string =>
    gh_line(["api", "repos/{cfg.repo}/pulls/{cfg.pr}", "--jq", ".head.sha"])

// the tip and GitHub's mergeable field in one read:
// "<sha> true|false|null"; both empty on an api failure
def private head_state(cfg : Config) : tuple<sha : string; mergeable : string> {
    let line = gh_line(["api", "repos/{cfg.repo}/pulls/{cfg.pr}", "--jq",
        ".head.sha + \" \" + (.mergeable|tostring)"])
    let sp = find(line, " ")
    var r : tuple<sha : string; mergeable : string>
    if (sp > 0) {
        r.sha = slice(line, 0, sp)
        r.mergeable = slice(line, sp + 1)
    }
    return r
}

// non-empty output lines; ok=false on spawn/api failure so a caller never reads an error page as data
def private gh_lines(args : array<string>; var ok : bool&) : array<string> {
    var out : string
    ok = gh(args, out) == 0
    var lines : array<string>
    if (ok) {
        lines <- non_empty_lines(out)
    }
    return <- lines
}

// "<bucket> <name>" per check
def private check_lines(cfg : Config; var ok : bool&) : array<string> {
    return <- gh_lines(["pr", "checks", "{cfg.pr}", "--repo", cfg.repo,
        "--json", "name,bucket", "--jq", ".[] | .bucket + \" \" + .name"], ok)
}

// "<commit> <start of the body>" per Copilot review; the start
// carries the refusal sentence reviewed_shas drops
def private copilot_review_lines(cfg : Config; var ok : bool&) : array<string> {
    let jq = (".[] | select(.user.login == \"{COPILOT}\") | .commit_id + \" \" + " +
        "((.body // \"\")[0:120] | gsub(\"\\\\s+\"; \" \"))")
    return <- gh_lines(["api", "repos/{cfg.repo}/pulls/{cfg.pr}/reviews", "--paginate",
        "--jq", jq], ok)
}

// one line per review request Copilot got on the PR, whoever sent it
def private copilot_requests(cfg : Config; var ok : bool&) : array<string> {
    let jq = (".[] | select(.event == \"review_requested\" and " +
        ".requested_reviewer.login == \"Copilot\") | .created_at")
    return <- gh_lines(["api", "repos/{cfg.repo}/issues/{cfg.pr}/timeline", "--paginate",
        "--jq", jq], ok)
}

// "<id> <path>" per unresolved thread; paginated - an undercounted page must never read as zero
def private unresolved_threads(cfg : Config; var ok : bool&) : array<string> {
    let slash = find(cfg.repo, "/")
    let owner = slice(cfg.repo, 0, slash)
    let name = slice(cfg.repo, slash + 1)
    var threads : array<string>
    var cursor = ""
    ok = true
    while (true) {
        let after = empty(cursor) ? "" : ", after: \"{cursor}\""
        let query = "query \{ repository(owner: \"{owner}\", name: \"{name}\") \{ pullRequest(number: {cfg.pr}) \{ reviewThreads(first: 100{after}) \{ pageInfo \{ hasNextPage endCursor \} nodes \{ id isResolved path \} \} \} \} \}"
        var page_ok = false
        var inscope lines <- gh_lines(["api", "graphql", "-f", "query={query}", "--jq",
            "(.data.repository.pullRequest.reviewThreads.pageInfo | (.hasNextPage|tostring) + \" \" + (.endCursor // \"\")), (.data.repository.pullRequest.reviewThreads.nodes[] | select(.isResolved==false) | .id + \" \" + (.path // \"\"))"], page_ok)
        if (!page_ok || empty(lines)) {
            ok = false
            break
        }
        threads |> reserve(length(threads) + length(lines) - 1)
        for (i in range(1, length(lines))) {
            threads |> push(lines[i])
        }
        break if (!(lines[0] |> starts_with("true ")))
        cursor = slice(lines[0], find(lines[0], " ") + 1)
    }
    return <- threads
}

def private unresolved_count(cfg : Config) : int {
    var ok = false
    let threads <- unresolved_threads(cfg, ok)
    return ok ? length(threads) : -1
}

def private resolve_thread(thread_id : string) : bool {
    let mutation = "mutation \{ resolveReviewThread(input: \{ threadId: \"{thread_id}\" \}) \{ thread \{ id \} \} \}"
    var out : string
    return gh(["api", "graphql", "-f", "query={mutation}"], out) == 0
}

def private request_review(cfg : Config) : int {
    let head = head_sha(cfg)
    if (empty(head)) {
        to_log(LOG_ERROR, "pr-babysit: cannot read {cfg.repo}#{cfg.pr} - is gh authenticated?\n")
        return 1
    }
    var requests_ok = false
    var reviews_ok = false
    let requests <- copilot_requests(cfg, requests_ok)
    let review_lines <- copilot_review_lines(cfg, reviews_ok)
    if (!requests_ok || !reviews_ok) {
        let unread = requests_ok ? "reviews" : "review requests"
        to_log(LOG_ERROR, "pr-babysit: cannot read the {unread} of {cfg.repo}#{cfg.pr}\n")
        return 1
    }
    let blocked = request_block_reason(length(requests), review_lines)
    if (!empty(blocked)) {
        let last = empty(requests) ? "" : "; last request {requests[length(requests) - 1]}"
        to_log(LOG_ERROR, "pr-babysit: no review requested on {cfg.repo}#{cfg.pr} - {blocked}" +
            "{last} (skills/internal/babysit.md, Review budget)\n")
        return 7
    }
    var out : string
    let rc = gh(["api", "-X", "POST", "repos/{cfg.repo}/pulls/{cfg.pr}/requested_reviewers",
        "-f", "reviewers[]={COPILOT}"], out)
    if (rc != 0) {
        to_log(LOG_ERROR, "pr-babysit: review request refused (rc={rc})\n{out}\n")
        return 1
    }
    to_log(LOG_INFO, "pr-babysit: copilot review requested on {slice(head, 0, 9)}\n")
    return 0
}

def private watch(cfg : Config) : int {
    let polls = poll_budget(cfg.timeout_min, cfg.interval_sec)
    let review_polls = review_wait_polls(cfg.review_wait_min, cfg.interval_sec)
    var last_state = ""
    var waited_head = ""
    var waited_polls = 0
    for (poll in range(polls)) {
        if (poll != 0) {
            sleep(uint(cfg.interval_sec * 1000))
        }
        let tip = head_state(cfg)
        let head = tip.sha
        var checks_ok = false
        var reviews_ok = false
        var inscope checks <- check_lines(cfg, checks_ok)
        var inscope review_lines <- copilot_review_lines(cfg, reviews_ok)
        let unresolved = unresolved_count(cfg)
        if (empty(head) || !checks_ok || !reviews_ok || unresolved < 0) {
            to_log(LOG_WARNING, "pr-babysit: api read failed, retrying\n")
            continue
        }
        let cls <- classify_checks(checks, cfg.ignore)
        let reviewed = reviewed_shas(review_lines) |> has_value(head)
        let refused = !reviewed && has_value(reviewed_shas(review_lines, true), head)
        let conflicted = conflicted_from(tip.mergeable)
        let ignored_note = empty(cls.ignored) ? "" : ", {length(cls.ignored)} ignored ({join(cls.ignored, ", ")})"
        let checks_note = "{length(cls.fails)} failed, {cls.pending} pending{ignored_note}"
        let review_note = "reviewed={reviewed}, unresolved={unresolved}"
        let tip_note = "tip {slice(head, 0, 9)}: mergeable={tip.mergeable}"
        let state = "{tip_note}, {checks_note}, {review_note}"
        if (state != last_state) {
            to_log(LOG_INFO, "pr-babysit: {state}\n")
            last_state = state
        }
        let green_unreviewed = empty(cls.fails) && cls.pending == 0 && !reviewed
        waited_polls = green_unreviewed && head == waited_head ? waited_polls + 1 : 0
        waited_head = head
        let verdict = watch_verdict(length(cls.fails), cls.pending, reviewed, unresolved,
            conflicted, review_wait_spent(waited_polls, review_polls, refused))
        if (verdict == WatchVerdict.conflict) {
            to_log(LOG_ERROR, "pr-babysit: the tip conflicts with its base - rebase first\n")
        } elif (verdict == WatchVerdict.ci_red) {
            to_log(LOG_ERROR, "pr-babysit: CI red - {join(cls.fails, ", ")}\n")
        } elif (verdict == WatchVerdict.green_unreviewed) {
            let why = (refused ? "Copilot was unable to review the tip" :
                "no review of the tip within {cfg.review_wait_min} min - none is due, " +
                "or the reviewer is over its limit")
            to_log(LOG_WARNING, "pr-babysit: CI green on {slice(head, 0, 9)}, {why}; " +
                "the merge is the user's call\n")
        }
        let ec = exit_for(verdict)
        return ec if (ec >= 0)
    }
    to_log(LOG_ERROR, "pr-babysit: nothing actionable within {cfg.timeout_min} min\n")
    return 5
}

[export]
def main() : int {
    var cfg = Config()
    let rc = parse_args_with_help(cfg, "pr-babysit")
    return rc if (rc >= 0)
    if (find(cfg.repo, "/") <= 0) {
        to_log(LOG_ERROR, "pr-babysit: --repo must be owner/name, got '{cfg.repo}'\n")
        return 1
    }
    if (!cfg.request_review && !cfg.watch && !cfg.list_unresolved && empty(cfg.resolve)) {
        to_log(LOG_ERROR, "pr-babysit: pick --request-review, --watch, --list-unresolved, and/or --resolve\n")
        return 1
    }
    for (tid in cfg.resolve) {
        if (!resolve_thread(tid)) {
            to_log(LOG_ERROR, "pr-babysit: failed to resolve thread {tid}\n")
            return 1
        }
        to_log(LOG_INFO, "pr-babysit: resolved {tid}\n")
    }
    if (cfg.list_unresolved) {
        var ok = false
        let threads <- unresolved_threads(cfg, ok)
        if (!ok) {
            to_log(LOG_ERROR, "pr-babysit: cannot read review threads\n")
            return 1
        }
        for (t in threads) {
            print("{t}\n")   //! the listing is the command's product: `to_log` at info is filtered by default
        }
        to_log(LOG_INFO, "pr-babysit: {length(threads)} unresolved\n")
    }
    if (cfg.request_review) {
        let request_rc = request_review(cfg)
        return request_rc if (request_rc != 0)
    }
    return cfg.watch ? watch(cfg) : 0
}

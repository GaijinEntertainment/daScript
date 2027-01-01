options gen2

// pr-babysit - the GitHub mechanics of the babysit loop (skills/internal/babysit.md keeps the policy).
// Exit codes: 0 ready to merge, 1 bad arguments or a failed
// --resolve / --list-unresolved, 2 CI red,
// 3 an open review thread,
// 4 the tip conflicts with its base (rebase before anything else),
// 5 watch timeout.
// Thread resolution is GraphQL-only - REST has none.

require strings
require daslib/fio
require daslib/clargs
require daslib/strings_boost
require daslib/strings_convert
require watch_verdict
require ../../common/text_lines.das

[CommandLineArgs]
struct Config {
    @clarg_required
    @clarg_doc = "Pull request number"
    pr : int

    @clarg_doc = "GitHub repository, owner/name"
    repo : string = "GaijinEntertainment/daScript"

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

def private watch(cfg : Config) : int {
    let polls = poll_budget(cfg.timeout_min, cfg.interval_sec)
    let settle_polls = green_polls_to_settle(cfg.interval_sec)
    var last_state = ""
    var green_head = ""
    var green_polls = 0
    for (poll in range(polls)) {
        if (poll != 0) {
            sleep(uint(cfg.interval_sec * 1000))
        }
        let tip = head_state(cfg)
        let head = tip.sha
        var checks_ok = false
        var inscope checks <- check_lines(cfg, checks_ok)
        let unresolved = unresolved_count(cfg)
        if (empty(head) || !checks_ok || unresolved < 0) {
            //! a conflicting tip lists no check, and the checks
            //! read fails on a tip with none
            if (conflicted_from(tip.mergeable)) {
                to_log(LOG_ERROR, "pr-babysit: the tip conflicts with its base - rebase first\n")
                return exit_for(WatchVerdict.conflict)
            }
            green_polls = 0
            to_log(LOG_WARNING, "pr-babysit: api read failed, retrying\n")
            continue
        }
        let cls <- classify_checks(checks, cfg.ignore)
        let conflicted = conflicted_from(tip.mergeable)
        let ignored_note = empty(cls.ignored) ? "" : ", {length(cls.ignored)} ignored ({join(cls.ignored, ", ")})"
        let checks_note = "{length(cls.fails)} failed, {cls.pending} pending{ignored_note}"
        let tip_note = "tip {slice(head, 0, 9)}: mergeable={tip.mergeable}"
        let state = "{tip_note}, {checks_note}, unresolved={unresolved}"
        if (state != last_state) {
            to_log(LOG_INFO, "pr-babysit: {state}\n")
            last_state = state
        }
        let green = tip_is_green(length(checks), length(cls.fails), cls.pending, tip.mergeable)
        green_polls = next_green_polls(green_polls, green, head == green_head)
        green_head = head
        let verdict = watch_verdict(length(cls.fails), cls.pending, unresolved, conflicted,
            green_polls >= settle_polls)
        if (verdict == WatchVerdict.conflict) {
            to_log(LOG_ERROR, "pr-babysit: the tip conflicts with its base - rebase first\n")
        } elif (verdict == WatchVerdict.ci_red) {
            to_log(LOG_ERROR, "pr-babysit: CI red - {join(cls.fails, ", ")}\n")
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
    if (!cfg.watch && !cfg.list_unresolved && empty(cfg.resolve)) {
        to_log(LOG_ERROR, "pr-babysit: pick --watch, --list-unresolved, and/or --resolve\n")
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
    return cfg.watch ? watch(cfg) : 0
}

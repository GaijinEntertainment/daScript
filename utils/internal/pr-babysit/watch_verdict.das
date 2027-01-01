options gen2

// pure decision core for --watch; network reads live in main.das

require strings
require math

enum public WatchVerdict {
    keep_polling
    ci_red
    review_to_triage
    ready_to_merge
    conflict
}

def public watch_verdict(fail_count : int; pending_count : int; unresolved : int;
                         conflicted : bool; green_settled : bool) : WatchVerdict {
    // a tip that conflicts with its base outranks a red check: nothing
    // merges before the rebase, and the rebase re-runs CI
    return WatchVerdict.conflict if (conflicted)
    return WatchVerdict.ci_red if (fail_count > 0)
    return WatchVerdict.review_to_triage if (unresolved > 0)
    return WatchVerdict.keep_polling if (pending_count > 0 || !green_settled)
    return WatchVerdict.ready_to_merge
}

//! seconds one tip reads green before it is ready: a workflow lists
//! a lane only once the job that lane waits on has ended
let public GREEN_SETTLE_SEC = 90

//! green polls in a row that cover the settle time, three at least
def public green_polls_to_settle(interval_sec : int) : int {
    let interval = max(1, interval_sec)
    return max(3, (GREEN_SETTLE_SEC + interval - 1) / interval)
}

//! no check at all is a matrix that has not started, and a "null"
//! mergeable is a conflict GitHub has not computed yet
def public tip_is_green(check_count : int; fail_count : int; pending_count : int;
                        mergeable : string) : bool =>
    check_count > 0 && fail_count == 0 && pending_count == 0 && mergeable == "true"

def public next_green_polls(polls : int; green : bool; same_tip : bool) : int =>
    !green ? 0 : same_tip ? polls + 1 : 1

// "<bucket> <name>" check lines -> failing names + pending count; other buckets pass or skip.
// A cancelled lane is red until it is re-run - between a cancel and a rerun it must not read as "nothing pending".
// A failing check named in `ignored` - a lane red on master with a control posted on the PR - is
// reported apart and does not make the verdict red.
def public classify_checks(checks : array<string>; ignored : array<string>) : tuple<fails : array<string>; ignored : array<string>; pending : int> {
    var r : tuple<fails : array<string>; ignored : array<string>; pending : int>
    for (c in checks) {
        var name = ""
        if (c |> starts_with("fail ")) {
            name = slice(c, 5)
        } elif (c |> starts_with("cancel ")) {
            name = slice(c, 7)
        } elif (c |> starts_with("pending ")) {
            r.pending++
        }
        continue if (empty(name))
        if (ignored |> has_value(name)) {
            r.ignored |> push(name)
        } else {
            r.fails |> push(name)
        }
    }
    return <- r
}

def public classify_checks(checks : array<string>) : tuple<fails : array<string>; ignored : array<string>; pending : int> {
    let none : array<string>
    return <- classify_checks(checks, none)
}

// process exit per verdict; keep_polling has none
def public exit_for(verdict : WatchVerdict) : int {
    return 2 if (verdict == WatchVerdict.ci_red)
    return 3 if (verdict == WatchVerdict.review_to_triage)
    return 4 if (verdict == WatchVerdict.conflict)
    return 0 if (verdict == WatchVerdict.ready_to_merge)
    return -1
}

// GitHub's `mergeable` as the REST field prints: "true", "false", or
// "null" while it is still computing after a push - only a computed
// "false" is a conflict
def public conflicted_from(mergeable : string) : bool => mergeable == "false"

def public poll_budget(timeout_min : int; interval_sec : int) : int =>
    max(1, (timeout_min * 60) / max(1, interval_sec))

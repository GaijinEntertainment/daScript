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
    green_unreviewed
}

def public watch_verdict(fail_count : int; pending_count : int; reviewed_tip : bool;
                         unresolved : int; conflicted : bool = false;
                         review_wait_over : bool = false) : WatchVerdict {
    // a tip that conflicts with its base outranks a red check: nothing
    // merges before the rebase, and the rebase re-runs CI
    return WatchVerdict.conflict if (conflicted)
    return WatchVerdict.ci_red if (fail_count > 0)
    return WatchVerdict.review_to_triage if (unresolved > 0)
    return WatchVerdict.keep_polling if (pending_count > 0)
    return WatchVerdict.ready_to_merge if (reviewed_tip)
    // no review is due on most tips, and a reviewer over its limit
    // may answer nothing: the watch says so once the wait is spent
    return WatchVerdict.green_unreviewed if (review_wait_over)
    return WatchVerdict.keep_polling
}

let public REVIEW_REQUESTS_PER_PR = 2

def public request_block_reason(requests : int; review_lines : array<string>) : string {
    //! why a Copilot review is not requested, "" when it may be: a
    //! PR gets the request at open and one more, after a review
    if (requests == 0) {
        return "this PR has no earlier request, and a re-request follows a review"
    }
    if (requests >= REVIEW_REQUESTS_PER_PR) {
        return "Copilot already got {requests} requests on this PR"
    }
    if (empty(reviewed_shas(review_lines))) {
        return "the first request brought no review of the code and is not repeated"
    }
    return ""
}

let COPILOT_REFUSAL = " Copilot was unable to review"

//! a refusal opens with the sentence; a review may quote it
def public is_refusal(line : string) : bool {
    let body_at = find(line, " ")
    return body_at >= 0 && find(line, COPILOT_REFUSAL) == body_at
}

//! "<commit> <start of the body>" lines -> commits Copilot reviewed
def public reviewed_shas(lines : array<string>; refusals_too : bool = false) : array<string> =>
    [for (l in lines); slice(l, 0, find(l + " ", " "));
        where refusals_too || !is_refusal(l)]

//! a refusal on the tip ends the wait for its review at once
def public review_wait_spent(waited_polls, review_polls : int; refused_tip : bool) : bool =>
    refused_tip || waited_polls >= review_polls

// polls a green, unreviewed tip is given to wait for its review
def public review_wait_polls(wait_min : int; interval_sec : int) : int =>
    max(0, (wait_min * 60) / max(1, interval_sec))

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
    return 6 if (verdict == WatchVerdict.green_unreviewed)
    return -1
}

// GitHub's `mergeable` as the REST field prints: "true", "false", or
// "null" while it is still computing after a push - only a computed
// "false" is a conflict; "null" keeps polling
def public conflicted_from(mergeable : string) : bool => mergeable == "false"

def public poll_budget(timeout_min : int; interval_sec : int) : int =>
    max(1, (timeout_min * 60) / max(1, interval_sec))

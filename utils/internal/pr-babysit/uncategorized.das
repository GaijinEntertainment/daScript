options gen2
require dastest/testing_boost public
require watch_verdict

[test(description = "the watch verdict ranks conflict over red CI over open review threads, maps each verdict to its exit code, and classifies check lines with ignored lanes reported apart")]
def test_watch_verdict(t : T?) {
    t |> run("a conflict with the base outranks everything, red CI included") @(t : T?) {
        t |> equal(watch_verdict(0, 0, true, 0, true), WatchVerdict.conflict)
        t |> equal(watch_verdict(2, 3, true, 2, true), WatchVerdict.conflict)
        t |> equal(watch_verdict(0, 5, false, 0, true), WatchVerdict.conflict)
        t |> equal(watch_verdict(0, 0, true, 0, false), WatchVerdict.ready_to_merge,
            "the default reads as no conflict")
    }
    t |> run("GitHub's mergeable field: only a computed false is a conflict") @(t : T?) {
        t |> success(conflicted_from("false"))
        t |> success(!conflicted_from("true"))
        t |> success(!conflicted_from("null"), "null is still computing after a push")
        t |> success(!conflicted_from(""), "an unread field keeps polling")
    }
    t |> run("red CI outranks the review") @(t : T?) {
        t |> equal(watch_verdict(1, 0, false, 0), WatchVerdict.ci_red)
        t |> equal(watch_verdict(1, 3, true, 2), WatchVerdict.ci_red)
        t |> equal(watch_verdict(2, 0, true, 0), WatchVerdict.ci_red)
    }
    t |> run("an open thread means triage on any tip, even mid-matrix") @(t : T?) {
        t |> equal(watch_verdict(0, 5, true, 1), WatchVerdict.review_to_triage)
        t |> equal(watch_verdict(0, 0, true, 3), WatchVerdict.review_to_triage)
        t |> equal(watch_verdict(0, 0, false, 4), WatchVerdict.review_to_triage,
            "the tip has no review of its own")
        t |> equal(watch_verdict(0, 7, false, 1), WatchVerdict.review_to_triage)
    }
    t |> run("ready only when green, dry, and zero unresolved") @(t : T?) {
        t |> equal(watch_verdict(0, 0, true, 0), WatchVerdict.ready_to_merge)
        t |> equal(watch_verdict(0, 1, true, 0), WatchVerdict.keep_polling)
        t |> equal(watch_verdict(0, 0, false, 0), WatchVerdict.keep_polling)
    }
    t |> run("an unreviewed tip with no open thread polls while the matrix runs") @(t : T?) {
        t |> equal(watch_verdict(0, 9, false, 0), WatchVerdict.keep_polling)
    }
    t |> run("check lines classify by bucket; pass and skip are neither") @(t : T?) {
        let r <- classify_checks(["fail build_linux", "pending docs", "pass lint", "skipping macos", "fail extended checks", "cancel build_eastl (pc)"])
        t |> equal(length(r.fails), 3)
        t |> equal(r.fails[0], "build_linux")
        t |> equal(r.fails[1], "extended checks")
        t |> equal(r.fails[2], "build_eastl (pc)")   // a cancelled lane is red, not done
        t |> equal(r.pending, 1)
        let none <- classify_checks([])
        t |> equal(length(none.fails), 0)
        t |> equal(none.pending, 0)
    }
    t |> run("an ignored check's red is reported apart and does not count as failed") @(t : T?) {
        let r <- classify_checks(["fail build_windows_clangcl", "fail build_linux", "pending docs"], ["build_windows_clangcl"])
        t |> equal(length(r.fails), 1)
        t |> equal(r.fails[0], "build_linux")
        t |> equal(length(r.ignored), 1)
        t |> equal(r.ignored[0], "build_windows_clangcl")
        t |> equal(r.pending, 1)
        let only <- classify_checks(["fail build_windows_clangcl"], ["build_windows_clangcl"])
        t |> equal(length(only.fails), 0, "a PR whose only red is the ignored lane reads as not red")
        t |> equal(exit_for(watch_verdict(length(only.fails), only.pending, true, 0)), 0)
    }
    t |> run("verdicts map to the documented exits; keep_polling has none") @(t : T?) {
        t |> equal(exit_for(WatchVerdict.ci_red), 2)
        t |> equal(exit_for(WatchVerdict.review_to_triage), 3)
        t |> equal(exit_for(WatchVerdict.conflict), 4)
        t |> equal(exit_for(WatchVerdict.ready_to_merge), 0)
        t |> equal(exit_for(WatchVerdict.green_unreviewed), 6)
        t |> equal(exit_for(WatchVerdict.keep_polling), -1)
    }
    t |> run("poll budget clamps both zeroes") @(t : T?) {
        t |> equal(poll_budget(45, 30), 90)
        t |> equal(poll_budget(1, 5), 12)
        t |> equal(poll_budget(0, 30), 1)
        t |> equal(poll_budget(1, 0), 60)
    }
}

[test(description = "a green tip whose review never came is reported once the wait for the review is spent, and never ahead of red CI, a conflict, a running matrix or an open thread")]
def test_watch_green_unreviewed(t : T?) {
    t |> run("the wait decides, and every other verdict outranks it") @(t : T?) {
        let green = WatchVerdict.green_unreviewed
        let polling = WatchVerdict.keep_polling
        t |> equal(watch_verdict(0, 0, false, 0, false, true), green)
        t |> equal(watch_verdict(0, 0, false, 0, false, false), polling, "the wait is not spent")
        t |> equal(watch_verdict(0, 2, false, 0, false, true), polling, "the matrix still runs")
        t |> equal(watch_verdict(0, 0, false, 3, false, true), WatchVerdict.review_to_triage,
            "an open thread outranks the spent wait")
        t |> equal(watch_verdict(1, 0, false, 0, false, true), WatchVerdict.ci_red)
        t |> equal(watch_verdict(0, 0, false, 0, true, true), WatchVerdict.conflict)
        t |> equal(watch_verdict(0, 0, true, 0, false, true), WatchVerdict.ready_to_merge)
        t |> equal(exit_for(green), 6)
    }
    t |> run("the review wait in polls: zero minutes waits for nothing") @(t : T?) {
        t |> equal(review_wait_polls(5, 30), 10)
        t |> equal(review_wait_polls(0, 30), 0)
        t |> equal(review_wait_polls(1, 0), 60)
        t |> equal(review_wait_polls(-3, 30), 0)
    }
}

[test(description = "the review budget blocks every request but the second one of a PR whose first brought a review; a refusal review reads no tip and still answers it")]
def test_review_budget(t : T?) {
    let read = "7bdd5517f <!-- ccr-overview-v2 --> ### Changes recommended"
    let refused = ("1b09089af Copilot was unable to review this pull request because the " +
        "user who requested the review has insufficient remaining quota.")
    t |> run("the one re-request: exactly one request so far, and a review came of it") @(t : T?) {
        t |> equal(request_block_reason(1, [read]), "")
        t |> equal(request_block_reason(1, [refused, read]), "")
    }
    t |> run("every other state blocks and says why") @(t : T?) {
        let none : array<string>
        let no_request = "this PR has no earlier request, and a re-request follows a review"
        let no_review = "the first request brought no review of the code and is not repeated"
        t |> equal(request_block_reason(0, none), no_request)
        t |> equal(request_block_reason(0, [read]), no_request)
        t |> equal(request_block_reason(1, none), no_review)
        t |> equal(request_block_reason(1, [refused]), no_review,
            "a refusal is no review of the code")
        t |> equal(request_block_reason(2, [read]), "Copilot already got 2 requests on this PR")
        t |> equal(request_block_reason(7, [read]), "Copilot already got 7 requests on this PR")
        t |> equal(request_block_reason(2, none), "Copilot already got 2 requests on this PR",
            "a spent budget is named before a missing review")
    }
    t |> run("a review that says it could not review read no tip") @(t : T?) {
        let shas <- reviewed_shas([read, refused, "e8e471b4f"])
        t |> equal(length(shas), 2)
        t |> equal(shas[0], "7bdd5517f")
        t |> equal(shas[1], "e8e471b4f", "a review with an empty body still read its tip")
        t |> equal(length(reviewed_shas([refused])), 0)
        let quotes = ("5f3c2a91d <!-- ccr-overview-v2 --> ### Changes recommended The watch " +
            "takes a Copilot was unable to review answer for a review")
        t |> equal(length(reviewed_shas([quotes])), 1, "a review that quotes the refusal")
        t |> success(!is_refusal(quotes))
        t |> success(is_refusal(refused))
        t |> success(!is_refusal("e8e471b4f"), "no body at all")
        let none : array<string>
        t |> equal(length(reviewed_shas(none)), 0)
    }
    t |> run("a refusal still answers its tip, and ends the wait for a review") @(t : T?) {
        let answered <- reviewed_shas([read, refused], true)
        t |> equal(length(answered), 2)
        t |> equal(answered[1], "1b09089af")
        t |> success(review_wait_spent(0, 10, true), "a refusal ends the wait at once")
        t |> success(!review_wait_spent(9, 10, false))
        t |> success(review_wait_spent(10, 10, false))
    }
}

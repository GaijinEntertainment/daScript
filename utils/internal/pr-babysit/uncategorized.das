options gen2
require dastest/testing_boost public
require watch_verdict

[test(description = "the watch verdict ranks conflict over red CI over open review threads over a running matrix, is ready only on a settled green tip with no open thread, reads only a computed false as a conflict, maps each verdict to its exit code, classifies check lines with ignored lanes reported apart, and clamps the poll budget")]
def test_watch_verdict(t : T?) {
    t |> run("a conflict with the base outranks everything, red CI included") @(t : T?) {
        t |> equal(watch_verdict(0, 0, 0, true, true), WatchVerdict.conflict)
        t |> equal(watch_verdict(2, 3, 2, true, false), WatchVerdict.conflict)
        t |> equal(watch_verdict(0, 5, 0, true, false), WatchVerdict.conflict)
    }
    t |> run("GitHub's mergeable field: only a computed false is a conflict") @(t : T?) {
        t |> success(conflicted_from("false"))
        t |> success(!conflicted_from("true"))
        t |> success(!conflicted_from("null"), "null is still computing after a push")
        t |> success(!conflicted_from(""), "an unread field keeps polling")
    }
    t |> run("red CI outranks an open thread") @(t : T?) {
        t |> equal(watch_verdict(1, 0, 0, false, false), WatchVerdict.ci_red)
        t |> equal(watch_verdict(1, 3, 2, false, false), WatchVerdict.ci_red)
        t |> equal(watch_verdict(2, 0, 0, false, true), WatchVerdict.ci_red)
    }
    t |> run("an open thread means triage, even mid-matrix") @(t : T?) {
        t |> equal(watch_verdict(0, 5, 1, false, false), WatchVerdict.review_to_triage)
        t |> equal(watch_verdict(0, 0, 3, false, true), WatchVerdict.review_to_triage)
        t |> equal(watch_verdict(0, 7, 1, false, false), WatchVerdict.review_to_triage)
    }
    t |> run("ready only on a settled green tip with no open thread") @(t : T?) {
        t |> equal(watch_verdict(0, 0, 0, false, true), WatchVerdict.ready_to_merge)
        t |> equal(watch_verdict(0, 1, 0, false, true), WatchVerdict.keep_polling)
        t |> equal(watch_verdict(0, 9, 0, false, false), WatchVerdict.keep_polling)
        t |> equal(watch_verdict(0, 0, 0, false, false), WatchVerdict.keep_polling,
            "a green read that has not settled")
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
        t |> equal(exit_for(watch_verdict(length(only.fails), only.pending, 0, false, true)), 0)
    }
    t |> run("verdicts map to the documented exits; keep_polling has none") @(t : T?) {
        t |> equal(exit_for(WatchVerdict.ci_red), 2)
        t |> equal(exit_for(WatchVerdict.review_to_triage), 3)
        t |> equal(exit_for(WatchVerdict.conflict), 4)
        t |> equal(exit_for(WatchVerdict.ready_to_merge), 0)
        t |> equal(exit_for(WatchVerdict.keep_polling), -1)
    }
    t |> run("poll budget clamps both zeroes") @(t : T?) {
        t |> equal(poll_budget(45, 30), 90)
        t |> equal(poll_budget(1, 5), 12)
        t |> equal(poll_budget(0, 30), 1)
        t |> equal(poll_budget(1, 0), 60)
    }
}

[test(description = "a poll counts as green only with a check listed, none failed or pending, and mergeable computed true; the count of green polls restarts on a new tip and drops on a read that is not green; and the polls that settle a tip cover 90 seconds, three at least")]
def test_green_settles(t : T?) {
    t |> run("a green poll: a listed check, none red or pending, mergeable true") @(t : T?) {
        t |> success(tip_is_green(40, 0, 0, "true"))
        t |> success(tip_is_green(1, 0, 0, "true"))
        t |> success(!tip_is_green(0, 0, 0, "true"), "no check is listed yet")
        t |> success(!tip_is_green(40, 1, 0, "true"))
        t |> success(!tip_is_green(40, 0, 2, "true"))
        t |> success(!tip_is_green(40, 0, 0, "null"), "GitHub is still computing the conflict")
        t |> success(!tip_is_green(40, 0, 0, "false"))
        t |> success(!tip_is_green(40, 0, 0, ""), "an unread field")
    }
    t |> run("the green count restarts on a new tip and drops on a non-green read") @(t : T?) {
        t |> equal(next_green_polls(0, true, false), 1, "the first green read of a tip")
        t |> equal(next_green_polls(1, true, true), 2)
        t |> equal(next_green_polls(2, true, true), 3)
        t |> equal(next_green_polls(2, true, false), 1, "a push moved the tip")
        t |> equal(next_green_polls(2, false, true), 0, "a lane was listed or went red")
        t |> equal(next_green_polls(0, false, false), 0)
    }
    t |> run("two polls with mergeable still computing do not count toward the three") @(t : T?) {
        var streak = 0
        for (mergeable in ["null", "null", "true"]) {
            streak = next_green_polls(streak, tip_is_green(40, 0, 0, mergeable), true)
        }
        t |> equal(streak, 1)
        t |> success(streak < green_polls_to_settle(30))
        streak = next_green_polls(streak, tip_is_green(40, 0, 0, "true"), true)
        streak = next_green_polls(streak, tip_is_green(40, 0, 0, "true"), true)
        t |> equal(streak, green_polls_to_settle(30), "three green polls in a row settle it")
    }
    t |> run("the settle is 90 seconds of polls, and three polls at least") @(t : T?) {
        t |> equal(green_polls_to_settle(30), 3)
        t |> equal(green_polls_to_settle(60), 3)
        t |> equal(green_polls_to_settle(10), 9)
        t |> equal(green_polls_to_settle(1), 90)
        t |> equal(green_polls_to_settle(0), 90, "a zero interval is clamped to one second")
        t |> equal(green_polls_to_settle(7), 13, "rounded up")
    }
}

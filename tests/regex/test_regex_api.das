options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
options persistent_heap

require dastest/testing_boost public
require daslib/regex_boost
require daslib/regex

// ── regex_match API ─────────────────────────────────────────

[test(description = "regex_match returns the end position, -1 on failure, handles an empty string and honors an offset")]
def test_regex_match_api(t : T?) {
    t |> run("returns end pos") @(t : T?) {
        var re <- regex_compile("hello")
        t |> equal(regex_match(re, "hello world"), 5)
    }
    t |> run("returns -1 on fail") @(t : T?) {
        var re <- regex_compile("xyz")
        t |> equal(regex_match(re, "hello"), -1)
    }
    t |> run("empty string") @(t : T?) {
        var re <- regex_compile("a")
        t |> equal(regex_match(re, ""), -1)
    }
    t |> run("with offset") @(t : T?) {
        var re <- regex_compile("world")
        t |> equal(regex_match(re, "hello world", 6), 11)
        t |> equal(regex_match(re, "hello world", 0), -1)
    }
}

// ── regex_group API ─────────────────────────────────────────

[test(description = "regex_group returns a single capture and sequential captures in order")]
def test_regex_group(t : T?) {
    t |> run("single group capture") @(tt : T?) {
        var re <- regex_compile("(\\w+)@(\\w+)")
        let inp = "user@host"
        let result = regex_match(re, inp)
        tt |> equal(result, 9)
        tt |> equal(regex_group(re, 1, inp), "user")
        tt |> equal(regex_group(re, 2, inp), "host")
    }
    t |> run("sequential groups") @(tt : T?) {
        var re <- regex_compile("(\\w+)-(\\w+)")
        let inp = "foo-bar"
        let result = regex_match(re, inp)
        tt |> equal(result, 7)
        tt |> equal(regex_group(re, 1, inp), "foo")
        tt |> equal(regex_group(re, 2, inp), "bar")
    }
}

// ── regex_foreach API ───────────────────────────────────────

[test(description = "regex_foreach visits every match and stops when the callback returns early")]
def test_regex_foreach(t : T?) {
    t |> run("finds all matches") @(tt : T?) {
        var re <- regex_compile("\\d+")
        let src = "a12b34c56"
        var matches : array<string>
        regex_foreach(re, src) $(at) {
            matches |> push(slice(src, at.x, at.y))
            return true
        }
        tt |> equal(length(matches), 3)
        tt |> equal(matches[0], "12")
        tt |> equal(matches[1], "34")
        tt |> equal(matches[2], "56")
    }
    t |> run("early return stops") @(tt : T?) {
        var re <- regex_compile("\\w+")
        var count = 0
        regex_foreach(re, "one two three") $(at) {
            count++
            return false
        }
        tt |> equal(count, 1)
    }
}

// ── regex_replace API ───────────────────────────────────────

[test(description = "regex_replace substitutes matches and returns the original when nothing matches")]
def test_regex_replace(t : T?) {
    t |> run("simple replacement") @(tt : T?) {
        var re <- regex_compile("\\d+")
        let result = regex_replace(re, "a1b2c3") $(match_str) {
            return "X"
        }
        tt |> equal(result, "aXbXcX")
    }
    t |> run("no match returns original") @(tt : T?) {
        var re <- regex_compile("xyz")
        let result = regex_replace(re, "hello") $(match_str) {
            return "X"
        }
        tt |> equal(result, "hello")
    }
}

// ── is_valid API ────────────────────────────────────────────

[test(description = "is_valid accepts a good pattern and rejects a malformed one")]
def test_is_valid(t : T?) {
    t |> run("valid regex") @(t : T?) {
        var re : Regex
        regex_compile(re, "abc")
        t |> equal(is_valid(re), true)
    }
    t |> run("invalid regex") @(t : T?) {
        var re : Regex
        regex_compile(re, "[abc")
        t |> equal(is_valid(re), false)
    }
}

// ── regex_debug API ─────────────────────────────────────────

[test(description = "regex_debug on a compiled pattern runs without crashing")]
def test_regex_debug(t : T?) {
    t |> run("debug does not crash") @(t : T?) {
        var re <- regex_compile("(a|b)+c")
        regex_debug(re)
        t |> equal(is_valid(re), true)
    }
    t |> run("debug prints an empty alternative") @(t : T?) {
        var re <- regex_compile("a(|b)")
        regex_debug(re)
        t |> equal(is_valid(re), true)
    }
}

// ── regex_boost reader macro ────────────────────────────────

[test(description = "the regex reader macro compiles literal patterns, including character classes")]
def test_regex_boost_macro(t : T?) {
    t |> run("reader macro compiles") @(t : T?) {
        var re <- %regex~\d+%%
        t |> equal(is_valid(re), true)
        t |> equal(regex_match(re, "123abc"), 3)
    }
    t |> run("reader macro with classes") @(t : T?) {
        var re <- %regex~[a-z]+%%
        t |> equal(regex_match(re, "hello"), 5)
    }
}

//! on the persistent heap a free is exact, so the byte count
//! sees a node nothing owns
[test(description = "compiling and deleting quantified patterns leaves the persistent-heap byte count unchanged")]
def test_a_compiled_quantifier_frees_its_pass_end(t : T?) {
    for (pat in ["a*b+c?", "(ab|cd)*x", "(a\{2,3\})+"]) {
        var warm <- regex_compile(pat)
        unsafe {
            delete warm
        }
        let before = heap_bytes_allocated()
        for (_ in range(100)) {
            var r <- regex_compile(pat)
            unsafe {
                delete r
            }
        }
        t |> equal(before, heap_bytes_allocated(), "{pat} leaks per compile")
    }
}

[test(description = "a match starts with no captures: a group that took no part reads (-1,-1) and an empty string, also across the matches of regex_foreach")]
def test_a_match_resets_the_captures(t : T?) {
    t |> run("a zero-pass group after a match that captured") @(t : T?) {
        var re <- regex_compile("(a)*b")
        t |> equal(regex_match(re, "ab"), 2)
        t |> equal(regex_group(re, 1, "ab"), "a")
        t |> equal(regex_match(re, "b"), 1)
        t |> equal(re[1], range(-1, -1))
        t |> equal(regex_group(re, 1, "b"), "")
    }
    t |> run("an empty capture is not a missing one") @(t : T?) {
        var re <- regex_compile("(a*)b")
        t |> equal(regex_match(re, "b"), 1)
        t |> equal(re[1], range(0, 0))
    }
    t |> run("each match of regex_foreach") @(t : T?) {
        var re <- regex_compile("(a)?b")
        let text = "ab b"
        var seen : array<string>
        regex_foreach(re, text) $(at) {
            seen |> push(regex_group(re, 1, text))
            return true
        }
        t |> equal(length(seen), 2)
        t |> equal(seen[0], "a")
        t |> equal(seen[1], "")
    }
}

//! `(a)?b` scans with an early-out set; `(a)?b*` matches the empty
//! string, so it scans without one
[test(description = "every entry point starts each match with no captures, on a pattern scanned with an early-out set and on one scanned without: regex_foreach, regex_search and both forms of regex_replace")]
def test_every_entry_point_resets_the_captures(t : T?) {
    let text = "ab b xb"
    for (pattern, replaced in ["(a)?b", "(a)?b*"], ["<a> <> x<>", "<a><> <><> <>x<>"]) {
        var re <- regex_compile(pattern)
        t |> equal(regex_replace(re, text, "<$1>"), replaced, "template, {pattern}")
        let by_block = regex_replace(re, text) $(_at) {
            return "<{regex_group(re, 1, text)}>"
        }
        t |> equal(by_block, replaced, "block, {pattern}")
        var matches = 0
        regex_foreach(re, text) $(at) {
            t |> equal(regex_group(re, 1, text), matches == 0 ? "a" : "", "foreach {at}, {pattern}")
            matches++
            return true
        }
        t |> success(matches >= 3, "foreach visits every match, {pattern}")
        t |> equal(regex_search(re, "ab"), int2(0, 2), pattern)
        t |> equal(re[1], range(0, 1), pattern)
        t |> equal(regex_search(re, "xb", 1), int2(1, 2), pattern)
        t |> equal(re[1], range(-1, -1), pattern)
    }
}

[test(description = "an attempt that fails at one position leaves no capture for the match found at a later one: a quantifier and a lookahead that wrote a group and then failed")]
def test_a_failed_attempt_leaves_no_capture(t : T?) {
    for (pattern in ["(a)*c|b", "(a)+c|b", "(?=(a))ac|b"]) {
        var re <- regex_compile(pattern)
        t |> equal(regex_search(re, "aab"), int2(2, 3), pattern)
        t |> equal(re[1], range(-1, -1), pattern)
        var inscope seen : array<range>
        regex_foreach(re, "ac aab") $(_at) {
            seen |> push(re[1])
            return true
        }
        t |> equal(length(seen), 2, pattern)
        t |> equal(seen[0], range(0, 1), pattern)
        t |> equal(seen[1], range(-1, -1), pattern)
    }
}

[test(description = "group 0 is the whole match, for regex_match at an offset and for regex_search, and (-1,-1) after a match that failed")]
def test_group_zero_is_the_whole_match(t : T?) {
    var re <- regex_compile("b+")
    t |> equal(regex_match(re, "abbc", 1), 3)
    t |> equal(re[0], range(1, 3))
    t |> equal(regex_group(re, 0, "abbc"), "bb")
    t |> equal(regex_search(re, "aabbb"), int2(2, 5))
    t |> equal(re[0], range(2, 5))
    t |> equal(regex_match(re, "xyz"), -1)
    t |> equal(re[0], range(-1, -1), "a failed match leaves no whole match")
}

[test(description = "a call that cannot match, on an empty string or at a negative offset, leaves no captures of the match before it")]
def test_a_refused_call_leaves_no_captures(t : T?) {
    var re <- regex_compile("(b)+")
    for (text, offset in ["", "abb"], [0, -1]) {
        t |> equal(regex_match(re, "bb"), 2)
        t |> equal(regex_match(re, text, offset), -1)
        t |> equal(re[0], range(-1, -1), "regex_match, '{text}' at {offset}")
        t |> equal(re[1], range(-1, -1), "regex_match, '{text}' at {offset}")
        t |> equal(regex_search(re, "abb"), int2(1, 3))
        t |> equal(regex_search(re, text, offset), int2(-1, -1))
        t |> equal(re[0], range(-1, -1), "regex_search, '{text}' at {offset}")
        t |> equal(re[1], range(-1, -1), "regex_search, '{text}' at {offset}")
    }
}

[test(description = "a quantifier that gives back every pass but its mandatory one keeps the capture of that pass")]
def test_a_mandatory_pass_keeps_its_capture(t : T?) {
    var re <- regex_compile("(a)+a")
    t |> equal(regex_match(re, "aa"), 2)
    t |> equal(re[1], range(0, 1))
    t |> equal(regex_match(re, "aaa"), 3)
    t |> equal(re[1], range(1, 2))
}

[test(description = "a negative offset finds no match in regex_match and regex_search; an offset at the end of the string is a place to match")]
def test_negative_offset_finds_no_match(t : T?) {
    var re <- regex_compile("a*")
    t |> equal(regex_match(re, "ab", -1), -1)
    t |> equal(regex_match(re, "ab", -2), -1)
    t |> equal(regex_search(re, "ab", -1), int2(-1, -1))
    t |> equal(regex_search(re, "ab", -2), int2(-1, -1))
    t |> equal(regex_match(re, "ab", 2), 2)
}

[test(description = "compiling into a Regex that already holds a pattern replaces its groups and its early-out set, and frees the old tree")]
def test_recompile_replaces_the_groups(t : T?) {
    var re : Regex
    t |> success(regex_compile(re, "(a)(b)x"))
    t |> equal(length(re.groups), 3)
    t |> success(is_char_in_set('a', re.earlyOut))
    t |> success(regex_compile(re, "(c)"))
    t |> equal(length(re.groups), 2)
    t |> success(!is_char_in_set('a', re.earlyOut), "the early-out set of the old pattern is gone")
    t |> equal(regex_match(re, "c"), 1)
    t |> equal(regex_group(re, 1, "c"), "c")
    t |> equal(regex_match(re, "x"), -1)
    let before = heap_bytes_allocated()
    for (_ in range(100)) {
        regex_compile(re, "(a)(b)x")
        regex_compile(re, "(c)")
    }
    t |> equal(before, heap_bytes_allocated(), "a recompile frees the tree it replaces")
}

options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
require dastest/testing_boost public
require daslib/regex
require _regex_test_helpers

// ── \w (word characters) ────────────────────────────────────

[test(description = "the word class matches letters, digits and underscore and rejects non-word characters")]
def test_word_class(t : T?) {
    t |> run("\\w matches letters") @(t : T?) {
        t |> equal(regex_test_match("\\w", "a"), 1)
        t |> equal(regex_test_match("\\w", "Z"), 1)
    }
    t |> run("\\w matches digits") @(t : T?) {
        t |> equal(regex_test_match("\\w", "0"), 1)
        t |> equal(regex_test_match("\\w", "9"), 1)
    }
    t |> run("\\w matches underscore") @(t : T?) {
        t |> equal(regex_test_match("\\w", "_"), 1)
    }
    t |> run("\\w rejects non-word") @(t : T?) {
        t |> equal(regex_test_match("\\w", " "), -1)
        t |> equal(regex_test_match("\\w", "!"), -1)
        t |> equal(regex_test_match("\\w", "-"), -1)
    }
}

// ── \W (non-word characters) ────────────────────────────────

[test(description = "the non-word class matches non-word characters and rejects word characters")]
def test_non_word_class(t : T?) {
    t |> run("\\W matches non-word chars") @(t : T?) {
        t |> equal(regex_test_match("\\W", " "), 1)
        t |> equal(regex_test_match("\\W", "!"), 1)
        t |> equal(regex_test_match("\\W", "-"), 1)
    }
    t |> run("\\W rejects word chars") @(t : T?) {
        t |> equal(regex_test_match("\\W", "a"), -1)
        t |> equal(regex_test_match("\\W", "0"), -1)
        t |> equal(regex_test_match("\\W", "_"), -1)
    }
}

// ── \d (digit) ──────────────────────────────────────────────

[test(description = "the digit class matches digits and rejects non-digits")]
def test_digit_class(t : T?) {
    t |> run("\\d matches digits") @(t : T?) {
        t |> equal(regex_test_match("\\d", "0"), 1)
        t |> equal(regex_test_match("\\d", "5"), 1)
        t |> equal(regex_test_match("\\d", "9"), 1)
    }
    t |> run("\\d rejects non-digits") @(t : T?) {
        t |> equal(regex_test_match("\\d", "a"), -1)
        t |> equal(regex_test_match("\\d", " "), -1)
    }
}

// ── \D (non-digit) ──────────────────────────────────────────

[test(description = "the non-digit class matches non-digits and rejects digits")]
def test_non_digit_class(t : T?) {
    t |> run("\\D matches non-digits") @(t : T?) {
        t |> equal(regex_test_match("\\D", "a"), 1)
        t |> equal(regex_test_match("\\D", " "), 1)
        t |> equal(regex_test_match("\\D", "!"), 1)
    }
    t |> run("\\D rejects digits") @(t : T?) {
        t |> equal(regex_test_match("\\D", "0"), -1)
        t |> equal(regex_test_match("\\D", "5"), -1)
    }
}

// ── \s (whitespace) ─────────────────────────────────────────

[test(description = "the space class matches whitespace and rejects non-whitespace")]
def test_space_class(t : T?) {
    t |> run("\\s matches whitespace") @(t : T?) {
        t |> equal(regex_test_match("\\s", " "), 1)
        t |> equal(regex_test_match("\\s", "\t"), 1)
        t |> equal(regex_test_match("\\s", "\n"), 1)
        t |> equal(regex_test_match("\\s", "\r"), 1)
    }
    t |> run("\\s rejects non-whitespace") @(t : T?) {
        t |> equal(regex_test_match("\\s", "a"), -1)
        t |> equal(regex_test_match("\\s", "0"), -1)
    }
}

// ── \S (non-whitespace) ─────────────────────────────────────

[test(description = "the non-space class matches non-whitespace and rejects whitespace")]
def test_non_space_class(t : T?) {
    t |> run("\\S matches non-whitespace") @(t : T?) {
        t |> equal(regex_test_match("\\S", "a"), 1)
        t |> equal(regex_test_match("\\S", "0"), 1)
        t |> equal(regex_test_match("\\S", "!"), 1)
    }
    t |> run("\\S rejects whitespace") @(t : T?) {
        t |> equal(regex_test_match("\\S", " "), -1)
        t |> equal(regex_test_match("\\S", "\t"), -1)
        t |> equal(regex_test_match("\\S", "\n"), -1)
    }
}

// ── \t \n \r standalone escapes ─────────────────────────────

[test(description = "the tab, newline and carriage-return escapes match their characters")]
def test_escape_chars(t : T?) {
    t |> run("\\t matches tab") @(t : T?) {
        t |> equal(regex_test_match("\\t", "\t"), 1)
        t |> equal(regex_test_match("\\t", " "), -1)
    }
    t |> run("\\n matches newline") @(t : T?) {
        t |> equal(regex_test_match("\\n", "\n"), 1)
        t |> equal(regex_test_match("\\n", "n"), -1)
    }
    t |> run("\\r matches carriage return") @(t : T?) {
        t |> equal(regex_test_match("\\r", "\r"), 1)
        t |> equal(regex_test_match("\\r", "r"), -1)
    }
}

// ── character classes combined ──────────────────────────────

[test(description = "character classes combine in patterns such as digits, email-like and whitespace-then-word")]
def test_combined_classes(t : T?) {
    t |> run("\\d+ matches digits") @(t : T?) {
        t |> equal(regex_test_match("\\d+", "12345"), 5)
        t |> equal(regex_test_match("\\d+", "abc"), -1)
    }
    t |> run("\\w+@\\w+ email-like") @(t : T?) {
        t |> equal(regex_test_match("\\w+@\\w+", "a@b"), 3)
    }
    t |> run("\\s+\\S+ whitespace then word") @(t : T?) {
        let inp = " hi"
        t |> equal(regex_test_match("\\s+\\S+", inp), 3)
    }
}

// ── hex escapes ─────────────────────────────────────────────

[test(description = "hex escapes work inside character sets and standalone with one or two digits")]
def test_hex_escapes_charclass(t : T?) {
    t |> run("hex in character set") @(t : T?) {
        t |> equal(regex_test_match("[\\x41-\\x5a]", "A"), 1)  // A-Z
        t |> equal(regex_test_match("[\\x41-\\x5a]", "M"), 1)
        t |> equal(regex_test_match("[\\x41-\\x5a]", "Z"), 1)
        t |> equal(regex_test_match("[\\x41-\\x5a]", "a"), -1)
    }
    t |> run("hex 2-digit standalone") @(t : T?) {
        t |> equal(regex_test_match("\\x41", "A"), 1)
        t |> equal(regex_test_match("\\x41", "B"), -1)
    }
    t |> run("hex 1-digit standalone") @(t : T?) {
        t |> equal(regex_test_match("\\x9", "\t"), 1)
    }
}

// ── classes inside character sets ───────────────────────────

[test(description = "digit and word classes work inside a bracketed set")]
def test_classes_in_sets(t : T?) {
    t |> run("\\d in set") @(t : T?) {
        t |> equal(regex_test_match("[\\d_]+", "123_456"), 7)
        t |> equal(regex_test_match("[\\d_]+", "abc"), -1)
    }
    t |> run("\\w in set") @(t : T?) {
        t |> equal(regex_test_match("[\\w.]+", "foo.bar"), 7)
    }
}

[test(description = "a dash is a literal at the edge of a set: last, first, first after ^, right after a range and after a class escape")]
def test_set_dash_at_the_edge_is_a_literal(t : T?) {
    t |> run("last") @(t : T?) {
        t |> equal(regex_test_match("[+*-]", "-"), 1)
        t |> equal(regex_test_match("[+*-]", "+"), 1)
        t |> equal(regex_test_match("[+*/=;()\{\}-]", "-"), 1)
    }
    t |> run("first") @(t : T?) {
        t |> equal(regex_test_match("[-+*]", "-"), 1)
        t |> equal(regex_test_match("[-+*]", "*"), 1)
    }
    t |> run("first after ^") @(t : T?) {
        t |> equal(regex_test_match("[^-a]", "-"), -1)
        t |> equal(regex_test_match("[^-a]", "a"), -1)
        t |> equal(regex_test_match("[^-a]", "b"), 1)
    }
    t |> run("after a range") @(t : T?) {
        for (text in ["a", "b", "-", "c"]) {
            t |> equal(regex_test_match("[a-b-c]", text), 1, text)
        }
        t |> equal(regex_test_match("[a-b-c]", "d"), -1)
    }
    t |> run("after a class escape, last") @(t : T?) {
        t |> equal(regex_test_match("[\\d-]", "5"), 1)
        t |> equal(regex_test_match("[\\d-]", "-"), 1)
    }
    t |> run("an escaped dash stays a literal") @(t : T?) {
        t |> equal(regex_test_match("[a\\-z]", "-"), 1)
        t |> equal(regex_test_match("[a\\-z]", "m"), -1)
    }
}

[test(description = "a dash between two single characters is a range, a dash itself and an escaped character included as an end")]
def test_set_dash_between_two_characters_is_a_range(t : T?) {
    t |> run("a range that starts at a dash") @(t : T?) {
        for (text in ["-", ".", "/"]) {
            t |> equal(regex_test_match("[--/]", text), 1, text)
        }
        t |> equal(regex_test_match("[--/]", "0"), -1)
    }
    t |> run("a range that ends at a dash") @(t : T?) {
        for (text in ["+", ",", "-"]) {
            t |> equal(regex_test_match("[+--]", text), 1, text)
        }
        t |> equal(regex_test_match("[+--]", "."), -1)
    }
    t |> run("an escaped character ends a range") @(t : T?) {
        t |> equal(regex_test_match("[!-\\/]", "#"), 1)
        t |> equal(regex_test_match("[!-\\/]", "/"), 1)
        t |> equal(regex_test_match("[!-\\/]", "0"), -1)
    }
}

[test(description = "a range out of order, and a range with a class escape at either end, do not compile")]
def test_malformed_set_range_does_not_compile(t : T?) {
    for (pattern in ["[z-a]", "[a--]", "[\\d-x]", "[a\\d-x]", "[a-\\d]", "[\\d--]"]) {
        var re : Regex
        t |> success(!regex_compile(re, pattern), pattern)
    }
}

[test(description = "a class escape followed by a range, then a literal dash, compiles: the range closes what the class opened")]
def test_set_range_after_a_class_escape(t : T?) {
    for (text in ["5", "a", "b", "c", "-", "x"]) {
        t |> equal(regex_test_match("[\\da-c-x]", text), 1, text)
    }
    t |> equal(regex_test_match("[\\da-c-x]", "d"), -1)
}

[test(description = "a hex escape takes one or two hex digits; with none it does not compile, inside a set and outside one")]
def test_hex_escape_needs_a_digit(t : T?) {
    for (pattern in ["\\xg", "[\\xg]", "\\x", "[\\x]"]) {
        var re : Regex
        t |> success(!regex_compile(re, pattern), pattern)
    }
    t |> equal(regex_test_match("\\x41", "A"), 1)
    t |> equal(regex_test_match("[\\x41]", "A"), 1)
    t |> equal(regex_test_match("\\x9", "\t"), 1)
    t |> equal(regex_test_match("[\\x9]", "\t"), 1)
}

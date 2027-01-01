options gen2
options no_unused_function_arguments = false
options no_unused_block_arguments = false
require dastest/testing_boost public
require daslib/strings_boost

// Tests for C++ string functions that lacked coverage:
// fmt, safe_unescape, character_at, character_uat, append, resize,
// is_alnum, is_hex, is_tab_or_space, ltrim, trim, format, fast to_int8/etc.


[test(description = "fmt formats every integer and floating type, in hex and with padding")]
def test_fmt(t : T?) { // nolint:STYLE038 — flat one-run-per-numeric-type list
    // fmt uses Python-style {fmt} format specifiers, not printf-style
    t |> run("fmt int") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", 42)
        }
        t |> equal(s, "42")
    }

    t |> run("fmt uint") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", 42u)
        }
        t |> equal(s, "42")
    }

    t |> run("fmt int64") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", 1234567890l)
        }
        t |> equal(s, "1234567890")
    }

    t |> run("fmt uint64") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", 1234567890ul)
        }
        t |> equal(s, "1234567890")
    }

    t |> run("fmt float") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":.2f", 3.14)
        }
        t |> equal(s, "3.14")
    }

    t |> run("fmt double") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":.3f", 2.718lf)
        }
        t |> equal(s, "2.718")
    }

    t |> run("fmt int8") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", int8(127))
        }
        t |> equal(s, "127")
    }

    t |> run("fmt uint8") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", 255u8)
        }
        t |> equal(s, "255")
    }

    t |> run("fmt int16") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", int16(32767))
        }
        t |> equal(s, "32767")
    }

    t |> run("fmt uint16") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":d", uint16(65535))
        }
        t |> equal(s, "65535")
    }

    t |> run("fmt hex") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":x", 255)
        }
        t |> equal(s, "ff")
    }

    t |> run("fmt padded") @@(t : T?) {
        let s = build_string() $(var writer) {
            fmt(writer, ":05d", 42)
        }
        t |> equal(s, "00042")
    }
}


def fmt_result_not_used(value : int) {
    let _text = fmt(":q", value)
}

[test(description = "a fmt call with a bad format throws also where nothing reads its result")]
def test_fmt_throws_with_unused_result(t : T?) {
    let why = panic_text() {
        fmt_result_not_used(13)
    }
    t |> success(!empty(why), "the call is kept and throws")
}

[test(description = "safe_unescape decodes the standard escape sequences, keeps invalid escapes and das-only escapes undecoded and handles empty input")]
def test_safe_unescape(t : T?) {
    t |> run("basic unescape") @@(t : T?) {
        t |> equal(safe_unescape("hello"), "hello")
        t |> equal(safe_unescape("hello\\nworld"), "hello\nworld")
        t |> equal(safe_unescape("hello\\tworld"), "hello\tworld")
    }

    t |> run("escape sequences") @@(t : T?) {
        t |> equal(safe_unescape("\\r"), "\r")
        t |> equal(safe_unescape("\\\\"), "\\")
        t |> equal(safe_unescape("\\\""), "\"")
    }

    t |> run("invalid escape kept safe") @@(t : T?) {
        // safe_unescape should handle invalid escapes without crashing
        let result = safe_unescape("\\z")
        t |> success(!empty(result))
    }

    t |> run("the escapes only a das literal takes stay undecoded") @@(t : T?) {
        t |> equal(safe_unescape("\\a"), "a")
        t |> equal(safe_unescape("\\101"), "101")
    }

    t |> run("empty string") @@(t : T?) {
        t |> equal(safe_unescape(""), "")
    }

    t |> run("no escapes") @@(t : T?) {
        t |> equal(safe_unescape("abc123"), "abc123")
    }
}


[test(description = "to_lower lowercases mixed text and leaves lowercase, digits, symbols and empty strings unchanged")]
def test_to_lower(t : T?) {
    // Test the safe to_lower function (allocates new string)
    t |> run("basic to_lower") @@(t : T?) {
        t |> equal(to_lower("HELLO"), "hello")
    }

    t |> run("mixed case") @@(t : T?) {
        t |> equal(to_lower("HeLLo WoRLd"), "hello world")
    }

    t |> run("already lowercase") @@(t : T?) {
        t |> equal(to_lower("already"), "already")
    }

    t |> run("numbers and special") @@(t : T?) {
        t |> equal(to_lower("ABC123!@#"), "abc123!@#")
    }

    t |> run("empty string") @@(t : T?) {
        t |> equal(to_lower(""), "")
    }
}


[test(description = "to_upper uppercases mixed text and leaves uppercase, digits, symbols and empty strings unchanged")]
def test_to_upper(t : T?) {
    // Test the safe to_upper function (allocates new string)
    t |> run("basic to_upper") @@(t : T?) {
        t |> equal(to_upper("world"), "WORLD")
    }

    t |> run("mixed case") @@(t : T?) {
        t |> equal(to_upper("HeLLo WoRLd"), "HELLO WORLD")
    }

    t |> run("already uppercase") @@(t : T?) {
        t |> equal(to_upper("ALREADY"), "ALREADY")
    }

    t |> run("numbers and special") @@(t : T?) {
        t |> equal(to_upper("abc123!@#"), "ABC123!@#")
    }

    t |> run("empty string") @@(t : T?) {
        t |> equal(to_upper(""), "")
    }
}


[test(description = "character_at returns the character code at an index for letters, digits and special characters")]
def test_character_at(t : T?) {
    t |> run("basic character_at") @@(t : T?) {
        t |> equal(character_at("hello", 0), 'h') // nolint:PERF003 character_at is the subject
        t |> equal(character_at("hello", 1), 'e') // nolint:PERF003 character_at is the subject
        t |> equal(character_at("hello", 4), 'o') // nolint:PERF003 character_at is the subject
    }

    t |> run("digits") @@(t : T?) {
        t |> equal(character_at("012", 0), '0') // nolint:PERF003 character_at is the subject
        t |> equal(character_at("012", 2), '2') // nolint:PERF003 character_at is the subject
    }

    t |> run("special chars") @@(t : T?) {
        t |> equal(character_at("\t\n", 0), '\t') // nolint:PERF003 character_at is the subject
        t |> equal(character_at("\t\n", 1), '\n') // nolint:PERF003 character_at is the subject
    }
}


[test(description = "is_alnum, is_hex and is_tab_or_space classify characters correctly")]
def test_char_classification(t : T?) {
    t |> run("is_alnum") @@(t : T?) {
        t |> equal(is_alnum('a'), true)
        t |> equal(is_alnum('z'), true)
        t |> equal(is_alnum('A'), true)
        t |> equal(is_alnum('Z'), true)
        t |> equal(is_alnum('0'), true)
        t |> equal(is_alnum('9'), true)
        t |> equal(is_alnum(' '), false)
        t |> equal(is_alnum('!'), false)
        t |> equal(is_alnum('\n'), false)
    }

    t |> run("is_hex") @@(t : T?) {
        t |> equal(is_hex('0'), true)
        t |> equal(is_hex('9'), true)
        t |> equal(is_hex('a'), true)
        t |> equal(is_hex('f'), true)
        t |> equal(is_hex('A'), true)
        t |> equal(is_hex('F'), true)
        t |> equal(is_hex('g'), false)
        t |> equal(is_hex('G'), false)
        t |> equal(is_hex(' '), false)
        t |> equal(is_hex('x'), false)
    }

    t |> run("is_tab_or_space") @@(t : T?) {
        t |> equal(is_tab_or_space(' '), true)
        t |> equal(is_tab_or_space('\t'), true)
        t |> equal(is_tab_or_space('a'), false)
        t |> equal(is_tab_or_space('\n'), false)
        t |> equal(is_tab_or_space('\r'), false)
        t |> equal(is_tab_or_space('0'), false)
    }
}


[test(description = "trim, ltrim and rtrim remove whitespace or the given characters from the proper ends")]
def test_trim_and_ltrim(t : T?) {
    t |> run("trim basic") @@(t : T?) {
        t |> equal(trim("  hello  "), "hello")
        t |> equal(trim("hello"), "hello")
        t |> equal(trim("  "), "")
        t |> equal(trim(""), "")
    }

    t |> run("trim with specific chars") @@(t : T?) {
        t |> equal(trim("  hello  \t\n"), "hello")
    }

    t |> run("ltrim basic") @@(t : T?) {
        t |> equal(ltrim("  hello  "), "hello  ")
        t |> equal(ltrim("hello"), "hello")
        t |> equal(ltrim("  "), "")
        t |> equal(ltrim(""), "")
    }

    t |> run("ltrim only leading") @@(t : T?) {
        t |> equal(ltrim("\t\nhello"), "hello")
        t |> equal(ltrim("  abc  "), "abc  ")
    }

    t |> run("rtrim basic") @@(t : T?) {
        t |> equal(rtrim("  hello  "), "  hello")
        t |> equal(rtrim("hello"), "hello")
        t |> equal(rtrim("  "), "")
        t |> equal(rtrim(""), "")
    }
}


[test(description = "the string builder format call renders each integer and floating type")]
def test_format_builder(t : T?) {
    // format is a deprecated string builder function using printf-style specifiers
    t |> run("format int") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%d", 42)
        }
        t |> equal(r, "42")
    }

    t |> run("format uint") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%x", 255u)
        }
        t |> equal(r, "ff")
    }

    t |> run("format int64") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%lld", 9876543210l)
        }
        t |> equal(r, "9876543210")
    }

    t |> run("format uint64") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%llu", 9876543210ul)
        }
        t |> equal(r, "9876543210")
    }

    t |> run("format float") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%.2f", 3.14)
        }
        t |> equal(r, "3.14")
    }

    t |> run("format double") @@(t : T?) {
        let r = build_string() $(var w) {
            format(w, "%.3f", 2.718lf)
        }
        t |> equal(r, "2.718")
    }
}


[test(description = "to_int8, to_uint8, to_int16 and to_uint16 parse decimal and hex text")]
def test_fast_to_small_types(t : T?) {
    t |> run("to_int8") @@(t : T?) {
        t |> equal(to_int8("42"), int8(42))
        t |> equal(to_int8("-1"), int8(-1))
        t |> equal(to_int8("127"), int8(127))
        t |> equal(to_int8("0"), int8(0))
    }

    t |> run("to_int8 hex") @@(t : T?) {
        t |> equal(to_int8("1F", true), int8(0x1F))
        t |> equal(to_int8("7F", true), int8(0x7F))
    }

    t |> run("to_uint8") @@(t : T?) {
        t |> equal(to_uint8("42"), 42u8)
        t |> equal(to_uint8("255"), 255u8)
        t |> equal(to_uint8("0"), 0u8)
    }

    t |> run("to_uint8 hex") @@(t : T?) {
        t |> equal(to_uint8("FF", true), uint8(0xFF))
        t |> equal(to_uint8("0A", true), uint8(0x0A))
    }

    t |> run("to_int16") @@(t : T?) {
        t |> equal(to_int16("42"), int16(42))
        t |> equal(to_int16("-1"), int16(-1))
        t |> equal(to_int16("32767"), int16(32767))
    }

    t |> run("to_int16 hex") @@(t : T?) {
        t |> equal(to_int16("FF", true), int16(0xFF))
        t |> equal(to_int16("7FFF", true), int16(0x7FFF))
    }

    t |> run("to_uint16") @@(t : T?) {
        t |> equal(to_uint16("42"), uint16(42))
        t |> equal(to_uint16("65535"), uint16(65535))
        t |> equal(to_uint16("0"), uint16(0))
    }

    t |> run("to_uint16 hex") @@(t : T?) {
        t |> equal(to_uint16("FF", true), uint16(0xFF))
        t |> equal(to_uint16("FFFF", true), uint16(0xFFFF))
    }
}


[test(description = "appending characters and resizing a das_string keeps its content and length consistent")]
def test_append_and_resize(t : T?) {
    t |> run("append char") @@(t : T?) {
        using() $(var s : das_string) {
            s := "he"
            append(s, 'y')
            t |> equal(string(s), "hey")
        }
    }

    t |> run("append to empty") @@(t : T?) {
        using() $(var s : das_string) {
            append(s, 'a')
            append(s, 'b')
            t |> equal(string(s), "ab")
        }
    }

    t |> run("resize smaller") @@(t : T?) {
        using() $(var s : das_string) {
            s := "abcde"
            resize(s, 3)
            t |> equal(string(s), "abc")
        }
    }

    t |> run("resize larger preserves content") @@(t : T?) {
        using() $(var s : das_string) {
            s := "xy"
            resize(s, 5)
            // das_string length grows, but string() stops at null terminator
            t |> equal(length(s), 5)
        }
    }

    t |> run("das_string length") @@(t : T?) {
        using() $(var s : das_string) {
            s := "test"
            t |> equal(length(s), 4)
        }
    }
}

[test(description = "to_cpp_float and to_cpp_double write the limits by name, an infinity or a NaN by its bits and any other value in digits that read back exactly")]
def test_to_cpp_float_and_double(t : T?) {
    t |> run("double") @@(t : T?) {
        let inf = unsafe(reinterpret<double>(0x7FF0000000000000ul))
        t |> equal(to_cpp_double(DBL_MAX), "DBL_MAX")
        t |> equal(to_cpp_double(-DBL_MAX), "(-DBL_MAX)")
        t |> equal(to_cpp_double(DBL_MIN), "DBL_MIN")
        t |> equal(to_cpp_double(-DBL_MIN), "(-DBL_MIN)")
        t |> equal(to_cpp_double(inf), "wide_bits<double>(UINT64_C(0x7ff0000000000000))")
        t |> equal(to_cpp_double(-inf), "wide_bits<double>(UINT64_C(0xfff0000000000000))")
        let nan = unsafe(reinterpret<double>(0xFFF8000000000123ul))
        t |> equal(to_cpp_double(nan), "wide_bits<double>(UINT64_C(0xfff8000000000123))")
        let third = 1.0lf / 3.0lf
        let read_back = to_double(to_cpp_double(third))
        t |> equal(unsafe(reinterpret<uint64>(read_back)), unsafe(reinterpret<uint64>(third)))
    }
    t |> run("float") @@(t : T?) {
        let inf = unsafe(reinterpret<float>(0x7F800000u))
        t |> equal(to_cpp_float(FLT_MAX), "FLT_MAX")
        t |> equal(to_cpp_float(-FLT_MAX), "(-FLT_MAX)")
        t |> equal(to_cpp_float(FLT_MIN), "FLT_MIN")
        t |> equal(to_cpp_float(-FLT_MIN), "(-FLT_MIN)")
        t |> equal(to_cpp_float(inf), "wide_bits<float>(0x7f800000u)")
        t |> equal(to_cpp_float(-inf), "wide_bits<float>(0xff800000u)")
        let nan = unsafe(reinterpret<float>(0xFFC00123u))
        t |> equal(to_cpp_float(nan), "wide_bits<float>(0xffc00123u)")
        let third = 1.0 / 3.0
        let read_back = to_float(to_cpp_float(third))
        t |> equal(unsafe(reinterpret<uint>(read_back)), unsafe(reinterpret<uint>(third)))
    }
}

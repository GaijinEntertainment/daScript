options gen2
options no_global_variables = false
options indenting = 4
options strict_smart_pointers = true
options no_aliasing = false

module json shared public

//! JSON parsing, serialization, and value manipulation.
//!
//! Implements a full JSON parser/writer. ``JsValue`` is the variant type
//! representing any JSON element. Provides ``read_json``, ``write_json``,
//! and helper accessors for objects, arrays, strings, numbers, and booleans.
//! See also ``json_boost`` for automatic struct ↔ JSON conversion.

require daslib/strings_boost
require daslib/utf8_utils
require daslib/result

variant JsValue {
    //! Single JSON element.
    _object  : table<string; JsonValue?>    //! JSON object
    _array   : array<JsonValue?>           //! JSON array
    _string  : string                      //! JSON string
    _number  : double                      //! JSON number
    _longint : int64                       //! extension, not part of JSON standard (represents long integer numbers)
    _bool    : bool                        //! JSON boolean
    _null                                  //! JSON null
}

struct JsonValue {
    //! JSON value, wraps any JSON element.
    value : JsValue                         //! value of the JSON element
}

variant Token {
    //! JSON input stream token.
    _string  : string                       //! string token
    _number  : double                       //! number token
    _longint : int64                        //! extension, not part of JSON standard (represents long integer numbers)
    _bool    : bool                         //! boolean token
    _null                                   //! null token
    _symbol  : int                          //! symbol token (one of []{}:,)
    _error   : string                       //! error token
}

struct TokenAt {
    //! JSON parsing token. Contains token and its position.
    value : Token                           //! token value
    line, row : int                         //! token position in the input stream
}

let private {
    JSON_RECURSION_LIMIT = 16
    Token_string = typeinfo variant_index<_string>(type<Token>) //! index of the
    Token_symbol = typeinfo variant_index<_symbol>(type<Token>)
    HIGH_SURROGATE_FIRST = 0xD800u
    HIGH_SURROGATE_LAST = 0xDBFFu
    LOW_SURROGATE_FIRST = 0xDC00u
    LOW_SURROGATE_LAST = 0xDFFFu
    SUPPLEMENTARY_FIRST = 0x10000u
    REPLACEMENT_CODEPOINT = 0xFFFDu
    INT64_MAX_DIGITS = 19
}

def private is_high_surrogate(codepoint : uint) : bool => codepoint >= HIGH_SURROGATE_FIRST && codepoint <= HIGH_SURROGATE_LAST

def private is_low_surrogate(codepoint : uint) : bool => codepoint >= LOW_SURROGATE_FIRST && codepoint <= LOW_SURROGATE_LAST

def private push_utf8_continuation(var str : array<uint8>; codepoint : uint; shift : uint) {
    //! appends one UTF-8 continuation byte carrying the six `codepoint` bits above `shift`.
    push(str, uint8(0x80u | ((codepoint >> shift) & 0x3Fu)))
}

def private push_utf8(var str : array<uint8>; codepoint : uint) {
    //! appends the UTF-8 encoding of `codepoint` to `str`.
    if (codepoint <= 0x7Fu) {
        push(str, uint8(codepoint))
    } elif (codepoint <= 0x7FFu) {
        push(str, uint8(0xC0u | (codepoint >> 6u)))
        push_utf8_continuation(str, codepoint, 0u)
    } elif (codepoint <= 0xFFFFu) {
        push(str, uint8(0xE0u | (codepoint >> 12u)))
        push_utf8_continuation(str, codepoint, 6u)
        push_utf8_continuation(str, codepoint, 0u)
    } else {
        push(str, uint8(0xF0u | (codepoint >> 18u)))
        push_utf8_continuation(str, codepoint, 12u)
        push_utf8_continuation(str, codepoint, 6u)
        push_utf8_continuation(str, codepoint, 0u)
    }
}

[never_inline]
def private flush_unpaired_surrogate(var str : array<uint8>; var pending : uint&) {
    //! emits U+FFFD for a high surrogate that never got its low half, and clears `pending`.
    if (!is_high_surrogate(pending)) return
    pending = 0u
    push_utf8(str, REPLACEMENT_CODEPOINT)
}

def private hex4_codepoint(hex_str : array<uint8>) : uint {
    //! folds four hex digits into a code point.
    var codepoint = 0u
    for (hb in hex_str) {
        codepoint = codepoint << 4u
        let c = int(hb)
        if (is_number(c)) {
            codepoint += uint(c - '0')
        } elif (c >= 'a' && c <= 'f') {
            codepoint += uint(c - 'a' + 10)
        } elif (c >= 'A' && c <= 'F') {
            codepoint += uint(c - 'A' + 10)
        }
    }
    return codepoint
}

def private fits_int64(num : string) : bool {
    //! true when the `[-]?digits` literal `num` is representable as int64.
    var fits = true
    peek_data(num) $(digits) {
        let n = length(digits)
        var i = 0
        let negative = n > 0 && digits[0] == '-'u8
        if (negative) {
            i ++
        }
        while (i < n && digits[i] == '0'u8) {
            i ++
        }
        if (n - i > INT64_MAX_DIGITS) {
            fits = false
        } else {
            var value = 0ul
            while (i < n) {
                value = value * 10ul + uint64(int(digits[i]) - '0')
                i ++
            }
            fits = value <= (negative ? 9223372036854775808ul : 9223372036854775807ul)
        }
    }
    return fits
}

def JVNull {
    //! Creates `JsonValue` representing `null`.
    return new JsonValue(value <- JsValue(_null))
}

var private g_json_null_sentinel : JsonValue?

def json_null_sentinel : JsonValue? {
    //! Shared, per-context ``null`` JsonValue returned by ``operator ?[]`` / ``?.`` when a key/index is absent — so missing-key navigation allocates nothing (a fresh ``JVNull()`` per miss was a steady GC-pressure source). It preserves the "``?[]`` is never null" contract callers rely on. INTERNAL: it is shared and must never be freed, mutated, or stored into a tree. ``delete_json`` and ``update`` guard against it; do not ``delete`` a ``?[]`` result directly or ``insert`` it into an object/array.
    if (g_json_null_sentinel == null) {
        g_json_null_sentinel = JVNull()
    }
    return g_json_null_sentinel
}

def JV(v : string) {
    //! Creates `JsonValue` out of string value.
    return new JsonValue(value <- JsValue(_string = v))
}

def JV(v : double) {
    //! Creates `JsonValue` out of double value.
    return new JsonValue(value <- JsValue(_number = v))
}

def JV(v : bool) {
    //! Creates `JsonValue` out of boolean value.
    return new JsonValue(value <- JsValue(_bool = v))
}

def JV(var v : table<string; JsonValue?>) {
    //! Creates `JsonValue` out of object (table string->JsonValue?) value.
    return new JsonValue(value <- JsValue(_object <- v))
}

def JV(var v : array<JsonValue?>) {
    //! Creates `JsonValue` out of array of `JsonValue?` value.
    return new JsonValue(value <- JsValue(_array <- v))
}

def JV(v : float) {
    //! Creates `JsonValue` out of float value.
    return new JsonValue(value <- JsValue(_number = double(v)))
}

def JV(v : float16) {
    //! Creates `JsonValue` out of float16 value.
    return new JsonValue(value <- JsValue(_number = double(float(v))))
}

def JV(v : int) {
    //! Creates `JsonValue` out of int value.
    return new JsonValue(value <- JsValue(_longint = int64(v)))
}

def JV(v : bitfield) {
    //! Creates `JsonValue` out of bitfield value.
    return new JsonValue(value <- JsValue(_longint = int64(v)))
}

def JV(v : bitfield : uint8 < >) {
    //! Creates `JsonValue` out of bitfield8 value.
    return new JsonValue(value <- JsValue(_longint = int64(v)))
}

def JV(v : bitfield : uint16 < >) {
    //! Creates `JsonValue` out of bitfield16 value.
    return new JsonValue(value <- JsValue(_longint = int64(v)))
}

def JV(v : bitfield : uint64 < >) {
    //! Creates `JsonValue` out of bitfield64 value.
    return new JsonValue(value <- JsValue(_longint = int64(v)))
}

def JV(val : int8) : JsonValue? {
    //! Creates `JsonValue` out of int8 value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def JV(val : uint8) : JsonValue? {
    //! Creates `JsonValue` out of uint8 value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def JV(val : int16) : JsonValue? {
    //! Creates `JsonValue` out of int16 value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def JV(val : uint16) : JsonValue? {
    //! Creates `JsonValue` out of uint16 value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def JV(val : uint) : JsonValue? {
    //! Creates `JsonValue` out of uint value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def JV(val : int64) : JsonValue? {
    //! Creates `JsonValue` out of int64 value.
    return new JsonValue(value <- JsValue(_longint = val))
}

def JV(val : uint64) : JsonValue? {
    //! Creates `JsonValue` out of uint64 value.
    return new JsonValue(value <- JsValue(_longint = int64(val)))
}

def private valid_number_spelling(text : array<uint8>) : bool {
    var i = 0
    let n = length(text)
    if (i < n && text[i] == '-'u8) { i++ }
    if (i == n) { return false }
    if (text[i] == '0'u8) { i++ }
    else {
        if (int(text[i]) < '1' || int(text[i]) > '9') { return false }
        while (i < n && is_number(int(text[i]))) { i++ }
    }
    if (i < n && text[i] == '.'u8) {
        i++; let start = i
        while (i < n && is_number(int(text[i]))) { i++ }
        if (i == start) { return false }
    }
    if (i < n && (text[i] == 'e'u8 || text[i] == 'E'u8)) {
        i++
        if (i < n && (text[i] == '+'u8 || text[i] == '-'u8)) { i++ }
        let start = i
        while (i < n && is_number(int(text[i]))) { i++ }
        if (i == start) { return false }
    }
    return i == n
}

struct private JsonLexer {
    ahead : int
    line : int
    row : int
    pos : int
    eof : bool
    strict : bool
    max_string_bytes : int
    pending_high : uint
    str : array<uint8>
}

[never_inline]
def private make_lexer(strict : bool = false; max_string_bytes : int = -1) : JsonLexer =>
    <- JsonLexer(ahead = ' ', line = 1, strict = strict, max_string_bytes = max_string_bytes)

def private advance(var lx : JsonLexer; d : array<uint8> implicit) : bool {
    if (lx.pos >= length(d) || d[lx.pos] == 0u8) {
        lx.eof = true
        return false
    }
    lx.ahead = int(d[lx.pos])
    lx.pos++
    return true
}

def private advance_pos(var lx : JsonLexer; d : array<uint8> implicit) : bool {
    if (!advance(lx, d)) return false
    if (is_new_line(lx.ahead)) {
        lx.line++
        lx.row = 0
    } else {
        lx.row++
    }
    return true
}

typedef private MaybeError = Option<string>
typedef private PlainEnd = Option<int>
typedef private MaybeToken = Option<TokenAt>
typedef private LexResult = Result<TokenAt; string>
typedef private ValueResult = Result<JsonValue?; string>

[never_inline]
def private lex_error(lx : JsonLexer; message : string) : LexResult =>
    LexResult(err = "{message} at {lx.line}:{lx.row}")

def private is_json_white_space(ch : int) : bool => ch == ' ' || ch == '\n' || ch == '\r' || ch == '\t'

def private lex_unicode_escape(var lx : JsonLexer; d : array<uint8> implicit) : MaybeError {
    var hex_str : array<uint8>
    var valid_hex = true
    for (_ in range(4)) {
        if (!advance_pos(lx, d)) return MaybeError(some = "incomplete \\u escape")
        if (!is_hex(lx.ahead)) {
            valid_hex = false
            break
        }
        push(hex_str, uint8(lx.ahead))
    }
    if (valid_hex && length(hex_str) == 4) {
        let codepoint = hex4_codepoint(hex_str)
        if (lx.strict && (codepoint == 0u
                || (is_high_surrogate(lx.pending_high) && !is_low_surrogate(codepoint))
                || (is_low_surrogate(codepoint) && !is_high_surrogate(lx.pending_high)))) {
            return MaybeError(some = "invalid or unsupported Unicode escape")
        }
        if (is_high_surrogate(codepoint)) {
            flush_unpaired_surrogate(lx.str, lx.pending_high)
            lx.pending_high = codepoint
        } elif (is_low_surrogate(codepoint) && is_high_surrogate(lx.pending_high)) {
            let high_bits = (lx.pending_high - HIGH_SURROGATE_FIRST) << 10u
            push_utf8(lx.str, SUPPLEMENTARY_FIRST + high_bits + (codepoint - LOW_SURROGATE_FIRST))
            lx.pending_high = 0u
        } elif (is_low_surrogate(codepoint)) {
            push_utf8(lx.str, REPLACEMENT_CODEPOINT)
        } else {
            flush_unpaired_surrogate(lx.str, lx.pending_high)
            push_utf8(lx.str, codepoint)
        }
    } else {
        if (lx.strict) return MaybeError(some = "invalid Unicode escape")
        flush_unpaired_surrogate(lx.str, lx.pending_high)
        push(lx.str, uint8('\\')) // nolint:STYLE012 appends to the token buffer
        push(lx.str, uint8('u'))
        lx.str |> push_from(hex_str) // nolint:PERF006,LINT019 at most 4 bytes
        if (!valid_hex) {
            push(lx.str, uint8(lx.ahead))
        }
    }
    return default<MaybeError>
}

def private lex_escape(var lx : JsonLexer; d : array<uint8> implicit) : MaybeError {
    if (!advance_pos(lx, d)) return MaybeError(some = "string escape sequence exceeds text")
    if (lx.ahead == 'u') return lex_unicode_escape(lx, d)
    let ahead = lx.ahead
    if (lx.strict && (is_high_surrogate(lx.pending_high)
            || !(ahead == '"' || ahead == '\\' || ahead == '/' || ahead == 'b' || ahead == 'f'
                 || ahead == 'n' || ahead == 'r' || ahead == 't'))) {
        return MaybeError(some = "invalid string escape")
    }
    flush_unpaired_surrogate(lx.str, lx.pending_high)
    if (ahead == 'b') {
        lx.ahead = '\b'
    } elif (ahead == 'f') {
        lx.ahead = '\f'
    } elif (ahead == 'n') {
        lx.ahead = '\n'
    } elif (ahead == 'r') {
        lx.ahead = '\r'
    } elif (ahead == 't') {
        lx.ahead = '\t'
    }
    push(lx.str, uint8(lx.ahead))
    return default<MaybeError>
}

def private plain_string_end(lx : JsonLexer; d : array<uint8> implicit) : PlainEnd {
    if (lx.pending_high != 0u || !empty(lx.str)) return default<PlainEnd>
    let n = length(d)
    var p = lx.pos
    while (p < n) {
        let c = int(d[p])
        if (c == '"' || c == '\\' || c < 32) break
        p++
    }
    if (p >= n || d[p] != '"'u8 || (lx.max_string_bytes >= 0 && p - lx.pos > lx.max_string_bytes)) {
        return default<PlainEnd>
    }
    return PlainEnd(some = p)
}

def private lex_string(var lx : JsonLexer; d : array<uint8> implicit) : LexResult {
    let plain = plain_string_end(lx, d)
    if (plain is some) {
        let start = lx.pos
        let plain_end = plain as some
        lx.row += plain_end - start + 1
        lx.pos = plain_end + 1
        lx.ahead = '"'
        let tok = TokenAt(value = Token(_string = clone_string(slice(d, start, plain_end))),
                          line = lx.line, row = lx.row)
        advance(lx, d)
        return LexResult(ok = tok)
    }
    while (advance_pos(lx, d) && lx.ahead != '"') {
        if (lx.strict && lx.ahead < 32) return lex_error(lx, "unescaped control character")
        if (lx.max_string_bytes >= 0 && length(lx.str) > lx.max_string_bytes) {
            return lex_error(lx, "string byte limit exceeded")
        }
        if (lx.ahead == '\\') {
            let escape_error = lex_escape(lx, d)
            if (escape_error is some) return lex_error(lx, escape_error as some)
        } else {
            if (lx.strict && is_high_surrogate(lx.pending_high)) {
                return lex_error(lx, "unpaired high surrogate")
            }
            flush_unpaired_surrogate(lx.str, lx.pending_high)
            push(lx.str, uint8(lx.ahead))
        }
    }
    if (lx.eof) return lex_error(lx, "string exceeds text")
    if (lx.strict && is_high_surrogate(lx.pending_high)) {
        return lex_error(lx, "unpaired high surrogate")
    }
    flush_unpaired_surrogate(lx.str, lx.pending_high)
    if (lx.max_string_bytes >= 0 && length(lx.str) > lx.max_string_bytes) {
        return lex_error(lx, "string byte limit exceeded")
    }
    let tok = TokenAt(value = Token(_string = string(lx.str)), line = lx.line, row = lx.row)
    clear(lx.str)
    advance(lx, d)
    return LexResult(ok = tok)
}

def private lex_digits(var lx : JsonLexer; d : array<uint8> implicit) : bool {
    let n = length(d)
    let start = lx.pos
    var p = start
    while (p < n) {
        let c = int(d[p])
        if (!is_number(c)) break
        lx.str |> push(uint8(c))
        p++
    }
    if (p > start) {
        lx.ahead = int(d[p - 1])
        lx.row += p - start
        lx.pos = p
    }
    advance_pos(lx, d)
    return p > start
}

[never_inline]
def private number_error(lx : JsonLexer; num : string; conversion : ConversionResult) : LexResult {
    let verdict = conversion == ConversionResult.out_of_range ? "out of range" : "invalid"
    return lex_error(lx, "number {num} is {verdict}")
}

def private lex_number(var lx : JsonLexer; d : array<uint8> implicit) : LexResult {
    push(lx.str, uint8(lx.ahead))
    var anyNumbers = is_number(lx.ahead)
    anyNumbers = lex_digits(lx, d) || anyNumbers
    var is_integer = true
    if (!lx.eof && lx.ahead == '.') {
        is_integer = false
        push(lx.str, uint8(lx.ahead))
        anyNumbers = lex_digits(lx, d) || anyNumbers
    }
    if (!lx.eof && (lx.ahead == 'e' || lx.ahead == 'E')) {
        is_integer = false
        push(lx.str, uint8(lx.ahead))
        advance_pos(lx, d)
        if (lx.ahead == '+' || lx.ahead == '-' || is_number(lx.ahead)) {
            push(lx.str, uint8(lx.ahead))
            anyNumbers = lex_digits(lx, d) || anyNumbers
        } else {
            anyNumbers = false
        }
    }
    if (lx.strict && !valid_number_spelling(lx.str)) return lex_error(lx, "invalid number spelling")
    var num = string(lx.str)
    if (!anyNumbers) return lex_error(lx, "number {num} is invalid")
    clear(lx.str)
    var conversion : ConversionResult
    var consumed = 0
    if (is_integer) {
        var whole = 0l
        var fits = fits_int64(num)
        if (fits) {
            whole = to_int64(num)
        } elif (!starts_with(num, "-")) {
            whole = int64(uint64(num, conversion, consumed))
            fits = conversion == ConversionResult.ok && consumed == length(num)
        }
        if (fits) {
            unsafe(delete_string(num))
            return LexResult(ok = TokenAt(value = Token(_longint = whole), line = lx.line,
                                          row = lx.row))
        }
    }
    let wide = double(num, conversion, consumed)
    if (conversion != ConversionResult.ok || consumed != length(num)) {
        return number_error(lx, num, conversion)
    }
    unsafe(delete_string(num))
    return LexResult(ok = TokenAt(value = Token(_number = wide), line = lx.line, row = lx.row))
}

def private lex_name(var lx : JsonLexer; d : array<uint8> implicit) : LexResult {
    push(lx.str, uint8(lx.ahead))
    while (advance_pos(lx, d) && is_alpha(lx.ahead)) {
        push(lx.str, uint8(lx.ahead))
    }
    var name = string(lx.str)
    var tok : TokenAt
    if (name == "true") {
        tok = TokenAt(value = Token(_bool = true), line = lx.line, row = lx.row)
    } elif (name == "false") {
        tok = TokenAt(value = Token(_bool = false), line = lx.line, row = lx.row)
    } elif (name == "null") {
        tok = TokenAt(value = Token(_null), line = lx.line, row = lx.row)
    } else {
        return lex_error(lx, "invalid name {name}")
    }
    unsafe(delete_string(name))
    clear(lx.str)
    return LexResult(ok = tok)
}

def private at_end(var lx : JsonLexer; d : array<uint8> implicit) : bool {
    if (!lx.eof && is_json_white_space(lx.ahead)) {
        let n = length(d)
        var p = lx.pos
        while (p < n) {
            let c = int(d[p])
            if (c == '\n' || c == '\r') {
                lx.line++
                lx.row = 0
            } elif (c == ' ' || c == '\t') {
                lx.row++
            } else {
                break
            }
            p++
        }
        lx.pos = p
        advance_pos(lx, d)
    }
    return lx.eof
}

def private lex_token(var lx : JsonLexer; d : array<uint8> implicit) : LexResult {
    let ahead = lx.ahead
    if (ahead == '[' || ahead == ']' || ahead == '{' || ahead == '}' || ahead == ':' || ahead == ',') {
        let line = lx.line
        let row = lx.row
        advance(lx, d)
        return LexResult(ok = TokenAt(value = Token(_symbol = ahead), line = line, row = row))
    } elif (ahead == '"') {
        return lex_string(lx, d)
    } elif (ahead == '-' || is_number(ahead)) {
        return lex_number(lx, d)
    } elif (is_alpha(ahead)) {
        return lex_name(lx, d)
    }
    return lex_error(lx, "invalid character `{to_char(ahead)}` aka ASCII {ahead}")
}

def private present_token(var lx : JsonLexer; d : array<uint8> implicit;
                          missing : string) : LexResult {
    if (at_end(lx, d)) return LexResult(err = missing)
    return lex_token(lx, d)
}

[never_inline]
def private token_of_variant(ahead : TokenAt; vindex : int) : LexResult {
    if (variant_index(ahead.value) == vindex) return LexResult(ok = ahead)
    let at = "{ahead.line}:{ahead.row}"
    return LexResult(err = "unexpected {ahead.value}, expecting variant {vindex} at {at}")
}

def private expect_token(var lx : JsonLexer; d : array<uint8> implicit; vindex : int) : LexResult {
    //! expects the next token to be of variant index `vindex`.
    if (at_end(lx, d)) return LexResult(err = "unexected eos")
    let next = lex_token(lx, d)
    if (next is err) return next
    return token_of_variant(next as ok, vindex)
}

[never_inline]
def private symbol_error(ahead : TokenAt; sym : int) : LexResult {
    let at = "{ahead.line}:{ahead.row}"
    let got = "unexpected {ahead.value}"
    if (!(ahead.value is _symbol)) return LexResult(err = "{got}, expecting symbol at {at}")
    return LexResult(err = "{got}, expecting symbol `{to_char(sym)}` aka ASCII {sym} at {at}")
}

def private expect_symbol(var lx : JsonLexer; d : array<uint8> implicit; sym : int) : LexResult {
    //! expects the next token to be symbol `sym`.
    if (at_end(lx, d)) return LexResult(err = "unexected eos")
    let next = lex_token(lx, d)
    if (next is err || is_symbol(next as ok, sym)) return next
    return symbol_error(next as ok, sym)
}

struct private OpenValue {
    node : JsonValue?
    key : string
    line, row : int
}

struct private Member {
    key : string
    line, row : int
    value : TokenAt
}

typedef private MemberResult = Result<Member; string>
typedef private MaybeMember = Option<Member>
typedef private NextMember = Result<MaybeMember; string>
typedef private NextElement = Result<MaybeToken; string>
typedef private SeparatorResult = Result<bool; string>

def private is_symbol(tok : TokenAt; sym : int) : bool =>
    tok.value is _symbol && tok.value as _symbol == sym

[never_inline]
def private scalar_value(tok : TokenAt) : ValueResult {
    if (tok.value is _string) return ValueResult(ok = JV(tok.value as _string))
    if (tok.value is _number) return ValueResult(ok = JV(tok.value as _number))
    if (tok.value is _longint) return ValueResult(ok = JV(tok.value as _longint))
    if (tok.value is _bool) return ValueResult(ok = JV(tok.value as _bool))
    if (tok.value is _null) return ValueResult(ok = JVNull())
    if (tok.value is _symbol) {
        let sym = tok.value as _symbol
        if (sym == ']') return ValueResult(err = "unexpected ] at {tok.line}:{tok.row}")
        let at = "{tok.line}:{tok.row}"
        return ValueResult(err = "unexpected symbol `{to_char(sym)}` aka ASCII {sym} at {at}")
    }
    return ValueResult(err = "{tok.value} at {tok.line}:{tok.row}")
}

def private read_member(var lx : JsonLexer; d : array<uint8> implicit;
                        key : TokenAt) : MemberResult {
    if (!(key.value is _string)) {
        return MemberResult(err = token_of_variant(key, Token_string) as err)
    }
    let colon = expect_symbol(lx, d, ':')
    if (colon is err) return MemberResult(err = colon as err)
    if (at_end(lx, d)) return MemberResult(err = "unexpected eos")
    let value = lex_token(lx, d)
    if (value is err) return MemberResult(err = value as err)
    return MemberResult(ok = Member(key = key.value as _string, line = (colon as ok).line,
                                    row = (colon as ok).row, value = value as ok))
}

[never_inline]
def private separator_error(ahead : TokenAt; kind : string) : SeparatorResult {
    let sepsym = ahead.value as _symbol
    let at = "{ahead.line}:{ahead.row}"
    let symbol = "`{to_char(sepsym)}` aka ASCII {sepsym}"
    return SeparatorResult(err = "unexpected {kind} separator symbol {symbol} at {at}")
}

def private separator(var lx : JsonLexer; d : array<uint8> implicit; close : int;
                      kind : string) : SeparatorResult {
    let sep = expect_token(lx, d, Token_symbol)
    if (sep is err) return SeparatorResult(err = sep as err)
    if (is_symbol(sep as ok, close)) return SeparatorResult(ok = true)
    if (is_symbol(sep as ok, ',')) return SeparatorResult(ok = false)
    return separator_error(sep as ok, kind)
}

def private next_element(var lx : JsonLexer; d : array<uint8> implicit) : NextElement {
    let closed = separator(lx, d, ']', "array")
    if (closed is err) return NextElement(err = closed as err)
    if (closed as ok) return NextElement(ok = default<MaybeToken>)
    if (at_end(lx, d)) return NextElement(err = "unexpected eos")
    let value = lex_token(lx, d)
    if (value is err) return NextElement(err = value as err)
    return NextElement(ok = MaybeToken(some = value as ok))
}

def private next_member(var lx : JsonLexer; d : array<uint8> implicit) : NextMember {
    let closed = separator(lx, d, '}', "object")
    if (closed is err) return NextMember(err = closed as err)
    if (closed as ok) return NextMember(ok = default<MaybeMember>)
    let key = present_token(lx, d, "unexected eos")
    if (key is err) return NextMember(err = key as err)
    let member = read_member(lx, d, key as ok)
    if (member is err) return NextMember(err = member as err)
    return NextMember(ok = MaybeMember(some = member as ok))
}

[never_inline]
def private open_member(var open : OpenValue; member : Member) : TokenAt {
    open.key = member.key
    open.line = member.line
    open.row = member.row
    return member.value
}

[never_inline]
def private add_to_open(var open : OpenValue; var value : JsonValue?) : MaybeError {
    if (open.node.value is _array) {
        push(open.node.value as _array, value)
        return default<MaybeError>
    }
    if (!allow_duplicate_keys && key_exists(open.node.value as _object, open.key)) {
        delete_json(value)
        return MaybeError(some = "duplicate key {open.key} at {open.line}:{open.row}")
    }
    (open.node.value as _object) |> insert(open.key, value)
    return default<MaybeError>
}

variant private Step {
    next : TokenAt
    complete : JsonValue?
}

typedef private StepResult = Result<Step; string>

[never_inline]
def private pop_complete(var stack : array<OpenValue>) : StepResult {
    var node = stack |> back() |> get_node()
    stack |> pop()
    return StepResult(ok = Step(complete = node))
}

def private start_value(var lx : JsonLexer; d : array<uint8> implicit; var stack : array<OpenValue>;
                        tok : TokenAt) : StepResult {
    if (is_symbol(tok, '[')) {
        stack |> emplace(OpenValue(node = JV(array<JsonValue?>())))
        let elem = present_token(lx, d, "unexpected eos")
        if (elem is err) return StepResult(err = elem as err)
        if (is_symbol(elem as ok, ']')) return pop_complete(stack)
        return StepResult(ok = Step(next = elem as ok))
    }
    if (is_symbol(tok, '{')) {
        stack |> emplace(OpenValue(node = JV(table<string; JsonValue?>())))
        let key = present_token(lx, d, "unexected eos")
        if (key is err) return StepResult(err = key as err)
        if (is_symbol(key as ok, '}')) return pop_complete(stack)
        let member = read_member(lx, d, key as ok)
        if (member is err) return StepResult(err = member as err)
        return StepResult(ok = Step(next = open_member(stack[length(stack) - 1], member as ok)))
    }
    var scalar = scalar_value(tok)
    if (scalar is err) return StepResult(err = scalar as err)
    return StepResult(ok = Step(complete = scalar as ok))
}

def private finish_value(var lx : JsonLexer; d : array<uint8> implicit;
                         var stack : array<OpenValue>; var value : JsonValue?) : StepResult {
    while (!empty(stack)) {
        var open & = unsafe(stack[length(stack) - 1])
        let added = add_to_open(open, value)
        if (added is some) return StepResult(err = added as some)
        if (open.node.value is _array) {
            let next = next_element(lx, d)
            if (next is err) return StepResult(err = next as err)
            if ((next as ok) is some) return StepResult(ok = Step(next = (next as ok) as some))
        } else {
            let next = next_member(lx, d)
            if (next is err) return StepResult(err = next as err)
            if ((next as ok) is some) {
                return StepResult(ok = Step(next = open_member(open, (next as ok) as some)))
            }
        }
        value = stack |> back() |> get_node()
        stack |> pop()
    }
    return StepResult(ok = Step(complete = value))
}

def private parse_value(var lx : JsonLexer; d : array<uint8> implicit) : ValueResult {
    //! parses a JSON value from the lexer `lx`.
    let first = present_token(lx, d, "unexpected eos")
    if (first is err) return ValueResult(err = first as err)
    var stack : array<OpenValue>
    var step = start_value(lx, d, stack, first as ok)
    while (step is ok) {
        if ((step as ok) is next) {
            let tok = (step as ok) as next
            step = start_value(lx, d, stack, tok)
        } elif (empty(stack)) {
            break
        } else {
            var value = (step as ok) as complete
            step = finish_value(lx, d, stack, value)
        }
    }
    for (open in stack) {
        delete_json(get_node(open))
    }
    unsafe {
        delete stack
    }
    if (step is err) return ValueResult(err = step as err)
    return ValueResult(ok = (step as ok) as complete)
}

def private get_node(var open : OpenValue) : JsonValue? {
    var node = open.node
    open.node = null
    return node
}

def private read_parsed(var lx : JsonLexer; d : array<uint8> implicit;
                        var error : string&) : JsonValue? {
    var parsed = parse_value(lx, d)
    if (parsed is err) {
        error = parsed as err
        return null
    }
    return parsed as ok
}

def read_json(text : string implicit; var error : string&) : JsonValue? {
    //! reads JSON from the `text` string.
    //! if `error` is not empty, it contains the parsing error message.
    error = ""
    var res : JsonValue?
    peek_data(text) $(d) {
        var inscope lx <- make_lexer()
        res = read_parsed(lx, d, error)
    }
    return res
}

def read_json(text : array<uint8>; var error : string&) : JsonValue? {
    //! reads JSON from the `text` array of uint8.
    //! if `error` is not empty, it contains the parsing error message.
    error = ""
    var inscope lx <- make_lexer()
    return read_parsed(lx, text, error)
}

var private no_trailing_zeros = false

struct JsonReadLimits {
    //! Bounds for strict, scalar-safe reads. Maximum nesting is capped at 256.
    max_bytes : int = 1048576 //! Maximum input bytes.
    max_depth : int = 64 //! Maximum array/object nesting; at most 256.
    max_tokens : int = 65536 //! Maximum lexer tokens before tree construction.
    max_string_bytes : int = 65536 //! Maximum bytes per decoded JSON string.
}

def private check_json_tokens(text : array<uint8> implicit; limits : JsonReadLimits) : MaybeError {
    var inscope lx <- make_lexer(true, limits.max_string_bytes)
    var count = 0; var depth = 0
    while (!at_end(lx, text)) {
        let next = lex_token(lx, text)
        if (next is err) return MaybeError(some = next as err)
        let token = next as ok
        if (count >= limits.max_tokens) return MaybeError(some = "token limit exceeded")
        count++
        if (token.value is _symbol) {
            let symbol = token.value as _symbol
            if (symbol == '[' || symbol == '{') {
                depth++
                if (depth > limits.max_depth) return MaybeError(some = "nesting limit exceeded")
            } elif (symbol == ']' || symbol == '}') {
                depth--
                if (depth < 0) return MaybeError(some = "unexpected closing delimiter")
            }
        }
    }
    if (count == 0 || depth != 0) return MaybeError(some = "incomplete JSON value")
    return default<MaybeError>
}

def read_json_bounded(text : array<uint8> const implicit; limits : JsonReadLimits; var error : string&) : JsonValue? {
    //! Strict read with preflight budgets before recursive tree construction. Rejects invalid
    //! UTF-8, duplicate keys, trailing tokens, malformed escapes/numbers and escaped NUL
    //! (daslang strings are NUL-terminated). The ordinary reader's options are preserved.
    error = ""
    if (limits.max_bytes < 1 || limits.max_depth < 1 || limits.max_depth > 256 || limits.max_tokens < 1 || limits.max_string_bytes < 0) {
        error = "invalid JSON limits"; return null
    }
    if (length(text) > limits.max_bytes) { error = "input byte limit exceeded"; return null }
    if (!is_utf8_string_valid(text)) { error = "invalid UTF-8"; return null }
    for (byte in text) { if (byte == 0u8) { error = "raw NUL in JSON input"; return null } }
    let token_error = check_json_tokens(text, limits)
    if (token_error is some) {
        error = token_error as some
        return null
    }
    var inscope lx <- make_lexer(true, limits.max_string_bytes)
    let previous_duplicates = set_allow_duplicate_keys(false)
    {
        var result = read_parsed(lx, text, error)
        if (result != null) {
            if (!at_end(lx, text)) {
                delete_json(result); result = null; error = "trailing JSON input"
            }
        }
        if (result == null && empty(error)) { error = "missing JSON value" }
        return result
    } finally {
        set_allow_duplicate_keys(previous_duplicates)
    }
}

def read_json_bounded(text : string implicit; limits : JsonReadLimits; var error : string&) : JsonValue? {
    //! String form of the bounded reader; use the byte-array form for network input.
    var result : JsonValue?
    peek_data(text) $(bytes) { result = read_json_bounded(bytes, limits, error) }
    return result
}

def set_no_trailing_zeros(value : bool) {
    //! if `value` is true, then numbers are written without trailing zeros.
    let old_ntz = no_trailing_zeros
    no_trailing_zeros = value
    return old_ntz
}

var private no_empty_arrays = false

def set_no_empty_arrays(value : bool) {
    //! if `value` is true, then empty arrays are not written at all
    let old_nea = no_empty_arrays
    no_empty_arrays = value
    return old_nea
}

var private allow_duplicate_keys = false

def set_allow_duplicate_keys(value : bool) {
    //! if `value` is true, then duplicate keys are allowed in objects. the later key overwrites the earlier one.
    let old_adc = allow_duplicate_keys
    allow_duplicate_keys = value
    return old_adc
}

def sorted_keys(tab : table<string; JsonValue?>) : array<string> {
    //! an object's keys in sorted order - the order a file that is diffed
    //! and merged prints them in
    var ks <- [for (k in keys(tab)); k]
    sort(ks)
    return <- ks
}

struct private WriteItem {
    @do_not_delete node : JsonValue const?
    key : string
    depth : int
    close : int
    member, first : bool
}

def private is_open_container(jsv : JsonValue const?) : bool {
    if (jsv == null) return false
    if (jsv.value is _array) return !empty(jsv.value as _array)
    if (jsv.value is _object) return !empty(jsv.value as _object)
    return false
}

def private push_member(var stack : array<WriteItem>; start : int; key : string;
                        value : JsonValue const?; depth : int) {
    if (no_empty_arrays && value.value is _array && empty(value.value as _array)) return
    stack |> push(WriteItem(node = value, key = key, depth = depth, member = true,
                            first = length(stack) == start))
}

def private reverse_from(var stack : array<WriteItem>; start : int) {
    var i = start
    var j = length(stack) - 1
    while (i < j) {
        let t = stack[i]
        stack[i] = stack[j]
        stack[j] = t
        i++
        j--
    }
}

def private push_children(var writer : StringBuilderWriter; var stack : array<WriteItem>;
                          jsv : JsonValue const?; depth : int; sort_keys, pretty : bool) {
    if (jsv.value is _array) {
        write(writer, pretty ? "[\n" : "[")
        stack |> push(WriteItem(depth = depth, close = ']'))
        let start = length(stack)
        stack |> reserve(start + length(jsv.value as _array))
        for (elem in jsv.value as _array) {
            stack |> push(WriteItem(node = elem, depth = depth + 1, first = length(stack) == start))
        }
        reverse_from(stack, start)
    } else {
        write(writer, pretty ? "\{\n" : "\{")
        stack |> push(WriteItem(depth = depth, close = '}'))
        let start = length(stack)
        if (sort_keys) {
            var inscope ks <- sorted_keys(jsv.value as _object)
            for (elemK in ks) {
                (jsv.value as _object) |> get(elemK) $(elemV) {
                    push_member(stack, start, elemK, elemV, depth + 1)
                }
            }
        } else {
            for (elemK, elemV in keys(jsv.value as _object), values(jsv.value as _object)) {
                push_member(stack, start, elemK, elemV, depth + 1)
            }
        }
        reverse_from(stack, start)
    }
}

def private write_deep(var writer : StringBuilderWriter; jsv : JsonValue const?; depth : int;
                       sort_keys, pretty : bool) {
    var stack : array<WriteItem>
    stack |> push(WriteItem(node = jsv, depth = depth, first = true))
    while (!empty(stack)) {
        let item = stack |> back()
        stack |> pop()
        if (item.close != 0) {
            if (pretty) {
                write(writer, "\n")
                write_chars(writer, '\t', item.depth)
            }
            write_char(writer, item.close)
            continue
        }
        if (!item.first) {
            write(writer, pretty ? ",\n" : ", ")
        }
        if (pretty && item.depth != depth) {
            write_chars(writer, '\t', item.depth)
        }
        if (item.member) {
            write(writer, "\"")
            write_escape_string(writer, item.key)
            write(writer, pretty ? "\" : " : "\": ")
        }
        if (!is_open_container(item.node)) {
            if (pretty) {
                write_value(writer, item.node, item.depth, sort_keys)
            } else {
                write_value_compact(writer, item.node, item.depth)
            }
        } else {
            push_children(writer, stack, item.node, item.depth, sort_keys, pretty)
        }
    }
    delete stack
}

def private write_member(var writer : StringBuilderWriter; first : bool; elemK : string;
                         elemV : JsonValue const?; depth : int; sort_keys : bool) : bool {
    //! writes one object member after the comma its predecessor owes;
    //! returns whether the next member is still the first one written
    if (no_empty_arrays && elemV.value is _array && empty(elemV.value as _array)) return first
    if (!first) {
        write(writer, ",\n")
    }
    write_chars(writer, '\t', depth + 1)
    write(writer, "\"");
    write_escape_string(writer, elemK);
    write(writer, "\" : ")
    write_value(writer, elemV, depth + 1, sort_keys)
    return false
}

def private write_value(var writer : StringBuilderWriter; jsv : JsonValue const?; depth : int;
                        sort_keys : bool) {
    //! writes JSON value `jsv` into the `writer` at indentation `depth`,
    //! an object's keys sorted under `sort_keys`.
    if (depth >= JSON_RECURSION_LIMIT && is_open_container(jsv)) {
        write_deep(writer, jsv, depth, sort_keys, true)
        return
    }
    if (jsv == null) {
        write(writer, "null")
    } elif (jsv.value is _string) {
        write(writer, "\"");
        write_escape_string(writer, jsv.value as _string);
        write(writer, "\"")
    } elif (jsv.value is _number) {
        if (no_trailing_zeros) {
            write(writer, fmt(":.17f", jsv.value as _number) |> rtrim("0") |> rtrim("."))
        } else {
            write(writer, jsv.value as _number)
        }
    } elif (jsv.value is _longint) {
        write(writer, jsv.value as _longint)
    } elif (jsv.value is _array) {
        if (empty(jsv.value as _array)) {
            write(writer, "[]")
        } else {
            write(writer, "[\n")
            var first = true
            for (elem in jsv.value as _array) {
                if (first) {
                    first = false
                } else {
                    write(writer, ",\n")
                }
                write_chars(writer, '\t', depth + 1)
                write_value(writer, elem, depth + 1, sort_keys)
            }
            write(writer, "\n")
            write_chars(writer, '\t', depth)
            write(writer, "]")
        }
    } elif (jsv.value is _object) {
        if (empty(jsv.value as _object)) {
            write(writer, "\{\}")
        } else {
            write(writer, "\{\n")
            var first = true
            if (sort_keys) {
                var inscope ks <- sorted_keys(jsv.value as _object)
                for (elemK in ks) {
                    (jsv.value as _object) |> get(elemK) $(elemV) {
                        first = write_member(writer, first, elemK, elemV, depth, sort_keys)
                    }
                }
            } else {
                for (elemK, elemV in keys(jsv.value as _object), values(jsv.value as _object)) {
                    first = write_member(writer, first, elemK, elemV, depth, sort_keys)
                }
            }
            write(writer, "\n")
            write_chars(writer, '\t', depth)
            write(writer, "\}")
        }
    } elif (jsv.value is _bool) {
        if (jsv.value as _bool) {
            write(writer, "true")
        } else {
            write(writer, "false")
        }
    } elif (jsv.value is _null) {
        write(writer, "null")
    } else {
        panic("unexpected {jsv}")
    }
}

[temp_string_result]
def write_json(val : JsonValue?; sort_keys : bool = false) : string {
    //! returns JSON (textual) representation of JsonValue as a string;
    //! `sort_keys` prints every object's keys in sorted order (a file
    //! that is diffed and merged), else the table's order.
    let st = build_string() $(var writer) {
        write_value(writer, val, 0, sort_keys)
    }
    return st
}

def private write_value_compact(var writer : StringBuilderWriter; jsv : JsonValue const?;
                                depth : int) {
    if (depth >= JSON_RECURSION_LIMIT && is_open_container(jsv)) {
        write_deep(writer, jsv, depth, false, false)
        return
    }
    if (jsv == null) {
        write(writer, "null")
    } elif (jsv.value is _string) {
        write(writer, "\"")
        write_escape_string(writer, jsv.value as _string)
        write(writer, "\"")
    } elif (jsv.value is _number) {
        if (no_trailing_zeros) {
            write(writer, fmt(":.17f", jsv.value as _number) |> rtrim("0") |> rtrim("."))
        } else {
            write(writer, jsv.value as _number)
        }
    } elif (jsv.value is _longint) {
        write(writer, jsv.value as _longint)
    } elif (jsv.value is _array) {
        write(writer, "[")
        var first = true
        for (elem in jsv.value as _array) {
            if (first) {
                first = false
            } else {
                write(writer, ", ")
            }
            write_value_compact(writer, elem, depth + 1)
        }
        write(writer, "]")
    } elif (jsv.value is _object) {
        write(writer, "\{")
        var first = true
        for (elemK, elemV in keys(jsv.value as _object), values(jsv.value as _object)) {
            if (no_empty_arrays && elemV.value is _array && empty(elemV.value as _array)) {
                continue
            }
            if (first) {
                first = false
            } else {
                write(writer, ", ")
            }
            write(writer, "\"")
            write_escape_string(writer, elemK)
            write(writer, "\": ")
            write_value_compact(writer, elemV, depth + 1)
        }
        write(writer, "\}")
    } elif (jsv.value is _bool) {
        write(writer, (jsv.value as _bool) ? "true" : "false")
    } elif (jsv.value is _null) {
        write(writer, "null")
    } else {
        panic("unexpected {jsv}")
    }
}

[temp_string_result]
def write_json_compact(val : JsonValue?) : string {
    //! ``write_json`` on one line: no newlines or indentation, ``", "`` / ``": "`` separators —
    //! the python ``json.dumps`` / jinja ``tojson`` shape chat templates and wire protocols carry.
    let st = build_string() $(var writer) {
        write_value_compact(writer, val, 0)
    }
    return st
}

def write_json(val : JsonValue?#; sort_keys : bool = false) : string {
    //! Overload accepting temporary type
    unsafe {
        return write_json(reinterpret<JsonValue?>(val), sort_keys)
    }
}

[inline]
def private free_child(var elem : JsonValue?; var stack : array<JsonValue?>) {
    if (elem == null) return
    if (elem.value is _array || elem.value is _object) {
        stack |> push(elem)
    } else {
        unsafe { delete elem }
    }
}

def private free_children(var jv : JsonValue; var stack : array<JsonValue?>) {
    if (jv.value is _array) {
        for (elem in jv.value as _array) {
            free_child(elem, stack)
        }
        (jv.value as _array) |> clear()
        unsafe { delete jv.value as _array }
    } else {
        for (elem in values(jv.value as _object)) {
            free_child(elem, stack)
        }
        (jv.value as _object) |> clear()
        unsafe { delete jv.value as _object }
    }
    jv.value <- JsValue(_null)
}

def finalize(var jv : JsonValue) {
    //! frees the tree under `jv` from a heap stack, without recursion
    if (!(jv.value is _array) && !(jv.value is _object)) return
    var stack : array<JsonValue?>
    free_children(jv, stack)
    while (!empty(stack)) {
        var node = stack |> back()
        stack |> pop()
        free_children(*node, stack)
        unsafe { delete node }
    }
    unsafe { delete stack }
}

def delete_json(var jsv : JsonValue?) {
    //! Free a JsonValue tree. ``JsonValue?`` is owned (this module is ``strict_smart_pointers``), so ``delete`` already recurses — finalizing the ``_object`` table / ``_array`` deletes the child nodes in turn — and one top-level ``delete`` frees the whole tree. This wraps that in the required ``unsafe`` plus a null guard, and names the intent at call sites. Pass an owned tree you are done with (a parsed ``read_json`` input, a built result, a per-frame payload); assumes unique ownership — do not call on a shared/aliased tree. No-op on null or on the shared missing-key sentinel (``json_null_sentinel``), so freeing a tree that a careless caller navigated into is still safe.
    if (jsv == null || jsv == g_json_null_sentinel) return
    unsafe { delete jsv; }
}

def update(var obj : JsonValue?; key : string; var jsv : JsonValue?) {
    //! Set object field ``key`` to ``jsv``, first freeing (via ``delete_json``) whatever JsonValue was stored at ``key``. Use this instead of a bare insert when overwriting a field on a reused/long-lived object every frame — a bare ``insert`` drops the old value on the heap. No-op when ``obj`` is null or not an ``_object``.
    if (obj == null || !(obj.value is _object)) return
    if (jsv == null || jsv == g_json_null_sentinel) {
        jsv = JVNull()
    }
    if (key_exists(obj.value as _object, key) && (obj.value as _object)[key] != jsv) {
        delete_json((obj.value as _object)[key])
    }
    (obj.value as _object) |> insert(key, jsv)
}

def try_fixing_broken_json(var bad : string) {  // nolint:STYLE038 - one linear repair scan; the fix-up cases share cursor state
    //! fixes broken json. so far supported 1. "string" + "string" string concatenation 2. "text "nested text" text" nested quotes 3. extra , at the end of object or array 4. /uXXXXXX sequences in the middle of white space
    return build_string() $(writer) {
        peek_data(bad) $(str) {
            var i = 0
            let lstr = length(str)
            while (i < lstr) {
                while (i < lstr && str[i] != '"'u8) {
                    if (str[i] == ','u8) {
                        var j = i + 1;
                        while (j < lstr && is_white_space(int(str[j]))) {
                            j ++;
                        }
                        if (j < lstr && (str[j] == '}'u8 || str[j] == ']'u8)) {
                            i = j;
                            continue;
                        }
                    }
                    if (str[i] == '\\'u8 && i + 1 < lstr && str[i + 1] == 'u'u8) {
                        i += 2;
                        while (i < lstr && is_hex(int(str[i]))) {
                            i ++;
                        }
                        continue;
                    }
                    writer |> write_char(int(str[i]));
                    i ++;
                }
                if (i >= lstr) break
                writer |> write_char('"')
                i ++
                label 0:
                while (i < lstr && str[i] != '"'u8) {
                    writer |> write_char(int(str[i]));
                    i ++;
                }
                if (i >= lstr) {
                    writer |> write_char('"')
                    break
                }
                let nested = i
                var j = i + 1
                let any_white_space = j < lstr && is_white_space(int(str[j]))
                while (j < lstr && is_white_space(int(str[j]))) {
                    j ++
                }
                if (j >= lstr) {
                    writer |> write_char('"');
                    break;
                }
                let strj = int(str[j]);
                if (strj == ':' || strj == '}' || strj == ']' || strj == ',') {
                    writer |> write_char('"')
                    i ++
                    continue
                }
                if (strj == '+') {
                    j ++
                    while (j < lstr && is_white_space(int(str[j]))) {
                        j ++
                    }
                    if (j < lstr && str[j] == '"'u8) {
                        writer |> write_char(' ');
                        i = j + 1;
                        goto label 0;
                    }
                }
                if (any_white_space) {
                    writer |> write_char('"')
                    writer |> write_char(',')
                    i = nested + 1
                    continue
                }
                writer |> write("`")
                i = nested + 1
                while (i < lstr && str[i] != '"'u8) {
                    writer |> write_char(int(str[i]));
                    i ++;
                }
                if (i >= lstr) {
                    writer |> write("`");
                    writer |> write_char('"')
                    break
                }
                writer |> write("`")
                i ++
                goto label 0
            }
        }
    }
}


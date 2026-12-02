options gen2
options indenting = 4
options strict_smart_pointers = true
options no_global_variables = false

module regex shared public

//! Regular expression engine.
//!
//! Pure-daslang regex compiler and backtracking matcher. Supports
//! character classes,
//! capturing and non-capturing groups, named groups ``(?P<name>...)``,
//! quantifiers (greedy and lazy), counted repetitions ``{n,m}``,
//! alternation, anchors, word boundaries, character sets,
//! lookahead assertions ``(?=...)`` and ``(?!...)``,
//! case-insensitive matching, and dot-all mode.
//!
//! Key functions: ``regex_compile``, ``regex_match``, ``regex_search``,
//! ``regex_foreach``, ``regex_replace`` (block and template-string forms),
//! ``regex_split``, ``regex_match_all``, ``regex_group``,
//! ``regex_group_by_name``.
//!
//! See also ``regex_boost`` for compile-time regex construction via the
//! ``%regex~`` reader macro with optional flags (``~i`` for case-insensitive,
//! ``~s`` for dot-all).

require daslib/strings_boost
require strings public

enum ReOp {
    //! Type of regular expression operation.
    Char
    Set
    Any
    Eos
    Bos
    Group
    Plus
    Star
    Question
    Concat
    Union
    Repeat
    WordBoundary
    NonWordBoundary
    Lookahead
    NegativeLookahead
    Empty
}

//! Bit-set representing a set of characters for regex matching.
typedef CharSet = uint[8]
//! Iterator of random uints used for regex-based string generation.
typedef ReGenRandom = iterator<uint>


struct ReNode {
    //! Single node in regular expression parsing tree.
    op      : ReOp
    id      : int
    @do_not_convert fun2 : function< (var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? >
    @do_not_convert gen2 : function< (var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void >
    at      : range
    text    : string
    textLen : int
    all     : array<ReNode?>
    left    : ReNode?
    right   : ReNode?
    subexpr : ReNode?
    @do_not_delete@do_not_convert next : ReNode?
    cset    : CharSet
    negative : bool  //! set: written negated, `[^...]`
    index   : int
    min_rep : int
    max_rep : int
    lazy    : bool
    @do_not_convert tail : uint8 const?  //! match end on the path tried; a group ends with its body
    @do_not_convert sub_end : ReNode?  //! quantifier: closes one pass of the sub, `next` back here
    @do_not_convert pass_mode : PassMode
    @do_not_convert reach_target : uint8 const?  //! quantifier: the stop a reaching pass must hit
    @do_not_convert pass_stops : array<uint8 const?>  //! quantifier: collected stops, best first
    @do_not_convert run_stops : array<uint8 const?>  //! quantifier: where each pass of a run ended, a stack of runs
    @do_not_convert captures : range  //! quantifier: the groups inside the sub, by index
    @do_not_convert run_captures : array<range>  //! quantifier: those groups as each run found them
    @do_not_convert rest_first : bool  //! quantifier: the rest of the pattern before another pass
    @do_not_convert ends_pass : bool  //! a quantifier's `sub_end`: reaching it ends one pass
    @do_not_convert single_path : bool  //! quantifier: no choice in the sub, so one set of stops
}

struct Regex {
    //! Regular expression.
    root            : ReNode?
    @do_not_convert match : uint8 const?
    groups          : array<tuple<range; string>>
    earlyOut        : CharSet
    canEarlyOut     : bool
    caseInsensitive : bool   //! when true, matching is case-insensitive (ASCII)
    dotAll          : bool   //! when true, ``.`` matches ``\n`` as well
}

variant MaybeReNode {
    //! Single regular expression node or nothing.
    value   : ReNode?
    nothing
}

let private log_parse_enabled = false
let private log_match_enabled = false
let private range_check_enabled = false
let private log_gen_enabled = false

var private trace_tab = 0
var private re_gen_rep_limit = 8u

def public re_gen_get_rep_limit {
    //! Returns the current repetition limit for regex string generation.
    return re_gen_rep_limit
}

[unused_argument(msg, offset)]
def private trace(msg : string; offset : int) {
    static_if (log_parse_enabled) {
        print("{repeat(" ",trace_tab)}{offset}: {msg}\n")
        trace_tab ++
    }
}

[unused_argument(msg, offset)]
def private note(msg : string; offset : int) {
    static_if (log_parse_enabled) {
        print("{repeat(" ",trace_tab)}{offset}: {msg}\n")
    }
}

def private trace_backtrack() {
    static_if (log_parse_enabled) {
        trace_tab --
        print("{repeat(" ",trace_tab)}backtrack\n")
    }
}

[unused_argument(value)]
def private trace_value(value : ReNode?) {
    static_if (log_parse_enabled) {
        if (value == null) {
            panic("trace_value null?")
        }
        trace_tab --
        print("{repeat(" ",trace_tab)}matched {value.op}, next {value.at.y}\n")
    }
}

def private nada() {
    trace_backtrack()
    return MaybeReNode(nothing)
}

def private maybe(var value : ReNode?) {
    trace_value(value)
    return MaybeReNode(value = value)
}

def private eos(expr : string; offset : int) => offset >= length(expr)

def private at(expr : string; offset : int) : int {
    static_if (range_check_enabled) {
        let len = length(expr)
        if (offset < len) {
            return character_at(expr, offset)
        } elif (offset == len) {
            return 0
        } else {
            stackwalk()
            panic("out of range {offset} of {len}")
        }
    } else {
        unsafe {
            return character_uat(expr, offset)
        }
    }
}

def private next(re : MaybeReNode) {
    if (!(re is value)) {
        stackwalk()
        panic("expecting value")
    }
    return (re as value).at.y
}

def private is_set_empty(cset : CharSet) {
    for (x in cset) {
        if (x != 0u) return false
    }
    return true
}

def private set_or_char(var cset : CharSet; ch : int) {
    cset[ch >> 5] |= uint(1 << (ch & 31))
}

def private set_or_range(var cset : CharSet; bits : range) {
    for (ch in range(bits.x, bits.y + 1)) {
        cset[ch >> 5] |= uint(1 << (ch & 31))
    }
}

def private set_or_set(var cset : CharSet; eset : CharSet) {
    for (x, y in cset, eset) {
        x |= y
    }
}

def private set_negative(var cset : CharSet) {
    for (x in cset) {
        x = ~x
    }
}

def private set_meta(var cset : CharSet; che : int) {
    if (che == 'w') {
        set_or_range(cset, range('a', 'z'))
        set_or_range(cset, range('A', 'Z'))
        set_or_range(cset, range('0', '9'))
        set_or_char(cset, '_')
    } elif (che == 'W') {
        var eset : CharSet
        set_meta(eset, 'w')
        set_negative(eset)
        set_or_set(cset, eset)
    } elif (che == 's') {
        set_or_char(cset, ' ')
        set_or_char(cset, '\t')
        set_or_char(cset, '\n')
        set_or_char(cset, '\r')
        set_or_char(cset, int(0x0C))
        set_or_char(cset, int(0x0B))
    } elif (che == 'S') {
        var eset : CharSet
        set_meta(eset, 's')
        set_negative(eset)
        set_or_set(cset, eset)
    } elif (che == 'd') {
        set_or_range(cset, range('0', '9'))
    } elif (che == 'D') {
        var eset : CharSet
        set_meta(eset, 'd')
        set_negative(eset)
        set_or_set(cset, eset)
    } elif (che == 'n') {
        set_or_char(cset, '\n')
    } elif (che == 'r') {
        set_or_char(cset, '\r')
    } elif (che == 't') {
        set_or_char(cset, '\t')
    } elif (che == 'f') {
        set_or_char(cset, int(0x0C))
    } elif (che == 'v') {
        set_or_char(cset, int(0x0B))
    } else {
        set_or_char(cset, che)
    }
}

let private meta = "\\+*.()[]|^\{}"
let private meta_set = "wWsSdDnrtfvbB"

def private is_meta_character(ch : int) : bool => find(meta, ch) != -1

def private is_set_character(ch : int) : bool => find(meta_set, ch) != -1

def private is_digit(ch : int) : bool =>
    ch >= '0' && ch <= '9'  // nolint:PERF014 (regex char-class primitive)

def private is_word_character(ch : int) : bool =>
    (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '_'  // nolint:PERF014

def private from_hex(ch : int) {
    if (ch >= '0' && ch <= '9') return ch - '0'  // nolint:PERF014
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10
    panic("from_hex")
}

def private from_hex(ch1, ch2) => from_hex(ch1) * 16 + from_hex(ch2)

//! the hex escape at `offset`, `\xH` or `\xHH`: its value and its
//! length, a length of 0 when no hex digit follows
def private re_hex_escape(expr : string; offset : int) : int2 {
    let hex1 = at(expr, offset + 2)
    if (!is_hex(hex1)) {
        note("syntax error, expecting a hex digit", offset + 2)
        return int2(0, 0)
    }
    let hex2 = at(expr, offset + 3)
    if (is_hex(hex2)) return int2(from_hex(hex1, hex2), 4)
    return int2(from_hex(hex1), 3)
}

def private re_char(expr : string; offset : int) : MaybeReNode {
    trace("re_char", offset)
    if (eos(expr, offset)) return nada()
    let ch = at(expr, offset)
    if (ch == '\\') {
        let ech = at(expr, offset + 1)
        if (ech == 0) {
            note("syntax error, expecting meta", offset + 1)
            return nada()
        }
        if (ech == 'x') {
            let hex = re_hex_escape(expr, offset)
            if (hex.y == 0) return nada()
            return maybe(new ReNode(op = ReOp.Char, text = to_char(hex.x), textLen = 1,
                at = range(offset, offset + hex.y)))
        }
        if (is_set_character(ech)) {
            if (ech == 'b') {
                return maybe(new ReNode(op = ReOp.WordBoundary, at = range(offset, offset + 2)))
            } elif (ech == 'B') return maybe(new ReNode(op = ReOp.NonWordBoundary, at = range(offset, offset + 2)))
            var cset : CharSet
            set_meta(cset, ech)
            return maybe(new ReNode(op = ReOp.Set, cset = cset, at = range(offset, offset + 2)))
        }
        return maybe(new ReNode(op = ReOp.Char, text = to_char(ech), textLen = 1, at = range(offset, offset + 2)))
    } elif (is_meta_character(ch)) return nada()
    return maybe(new ReNode(op = ReOp.Char, text = to_char(ch), textLen = 1, at = range(offset, offset + 1)))
}

[arch(at="ARCHITECTURE_REGEX.md#regex-set-dash")]
def private re_set_items(expr : string; offset : int) : MaybeReNode {  // nolint:STYLE038 - one arm per set-item grammar production
    trace("re_set_items", offset)
    if (eos(expr, offset)) return nada()
    var cset : CharSet
    var iofs = offset
    var prev_char = -1
    var after_class = false
    var next_range = false
    var dash_after_class = false
    while (!eos(expr, iofs)) {
        let ch = at(expr, iofs)
        var next_char = -1
        var next_class = false
        if (ch == ']') {
            note("set - break - ]", iofs)
            break
        } elif (ch == '\\') {
            let che = at(expr, iofs + 1)
            if (che == 0) {
                note("syntax error, expecting meta", iofs)
                return nada()
            }
            if (che == 'x') {
                let hex = re_hex_escape(expr, iofs)
                if (hex.y == 0) return nada()
                next_char = hex.x
                iofs += hex.y
            } else {
                if (is_set_character(che)) {
                    next_class = true
                    set_meta(cset, che)
                    note("set - meta {to_char(che)}", iofs)
                } else {
                    next_char = che
                    note("set - {to_char(che)}", iofs)
                }
                iofs += 2
            }
        } elif (ch == '-' && !next_range && !dash_after_class) {
            iofs++
            if (prev_char != -1) {
                next_range = true
            } elif (after_class) {
                dash_after_class = true
            } else {
                note("set - literal dash", iofs)
                set_or_char(cset, '-')
                prev_char = '-'
            }
            continue
        } else {
            next_char = ch
            note("set - character {uint(ch)} {ch} {uint(ch)}", iofs)
            iofs++
        }
        if (dash_after_class || (next_class && next_range)) {
            note("syntax error, a range in a set needs a single character on both sides", iofs)
            return nada()
        }
        if (next_class) {
            prev_char = -1
            after_class = true
        } elif (next_range) {
            if (prev_char > next_char) {
                note("syntax error, a range in a set is out of order", iofs)
                return nada()
            }
            note("set - range {uint(prev_char)} {uint(next_char)}", iofs)
            set_or_range(cset, range(prev_char, next_char))
            next_range = false
            prev_char = -1
            after_class = false
        } else {
            note("set - char {uint(next_char)}", iofs)
            set_or_char(cset, next_char)
            prev_char = next_char
            after_class = false
        }
    }
    if (next_range || dash_after_class) {
        set_or_char(cset, '-')
    }
    return maybe(new ReNode(op = ReOp.Set, cset = cset, at = range(offset, iofs)))
}

def private re_set(expr : string; offset : int) : MaybeReNode {
    trace("re_set", offset)
    if (eos(expr, offset) || at(expr, offset) != '[') return nada()
    var negative = false;
    if (at(expr, offset + 1) == '^') {
        negative = true;
    }
    var oset = re_set_items(expr, negative ? offset + 2 : offset + 1);
    if (oset is nothing) return nada();
    if (at(expr, next(oset)) != ']') {
        unsafe {
            delete oset
        }
        return nada()
    }
    var oval = oset as value
    oval.at.x = offset
    oval.at.y ++
    oval.op = ReOp.Set
    oval.negative = negative
    if (negative) {
        set_negative(oval.cset)
    }
    trace_value(oval)
    return oset
}

def private re_any(expr : string; offset : int) : MaybeReNode {
    trace("re_any", offset)
    if (eos(expr, offset)) return nada()
    if (at(expr, offset) == '.') return maybe(new ReNode(op = ReOp.Any, at = range(offset, offset + 1)))
    return nada()
}

def private re_eos(expr : string; offset : int) : MaybeReNode {
    trace("re_eos", offset)
    if (eos(expr, offset)) return nada()
    if (at(expr, offset) == '$') return maybe(new ReNode(op = ReOp.Eos, at = range(offset, offset + 1)))
    return nada()
}

def private re_bos(expr : string; offset : int) : MaybeReNode {
    trace("re_bos", offset)
    if (eos(expr, offset)) return nada()
    if (at(expr, offset) == '^') return maybe(new ReNode(op = ReOp.Bos, at = range(offset, offset + 1)))
    return nada()
}

def private re_group(expr : string; offset : int) : MaybeReNode {
    trace("re_group", offset)
    if (eos(expr, offset) || at(expr, offset) != '(') return nada()
    var group_offset = offset + 1
    var non_capturing = false
    var group_name = ""
    var lookahead_op = ReOp.Group
    if (!eos(expr, group_offset) && at(expr, group_offset) == '?') {
        if (!eos(expr, group_offset + 1) && at(expr, group_offset + 1) == ':') {
            non_capturing = true
            group_offset += 2
        } elif (!eos(expr, group_offset + 1) && at(expr, group_offset + 1) == '=') {
            lookahead_op = ReOp.Lookahead
            group_offset += 2
        } elif (!eos(expr, group_offset + 1) && at(expr, group_offset + 1) == '!') {
            lookahead_op = ReOp.NegativeLookahead
            group_offset += 2
        } elif (!eos(expr, group_offset + 1) && at(expr, group_offset + 1) == 'P') {
            if (!eos(expr, group_offset + 2) && at(expr, group_offset + 2) == '<') {
                let name_start = group_offset + 3
                var name_end = name_start
                while (!eos(expr, name_end) && at(expr, name_end) != '>') {
                    name_end++
                }
                if (eos(expr, name_end)) {
                    note("syntax error, expecting >", name_end)
                    return nada()
                }
                group_name = slice(expr, name_start, name_end)
                group_offset = name_end + 1
            }
        }
    }
    var body = re_re(expr, group_offset)
    if (at(expr, body.at.y) != ')') {
        unsafe {
            delete body
        }
        return nada()
    }
    if (lookahead_op != ReOp.Group) {
        var node = new ReNode(op = lookahead_op, subexpr = body, at = range(offset, body.at.y + 1))
        node.index = -1
        return maybe(node)
    }
    var node = new ReNode(op = ReOp.Group, subexpr = body, at = range(offset, body.at.y + 1))
    if (non_capturing) {
        node.index = -1
    }
    if (!empty(group_name)) {
        node.text = group_name
    }
    return maybe(node)
}

def private re_elementary(expr : string; offset : int) : MaybeReNode {
    trace("re_elementary", offset)
    if (eos(expr, offset)) return nada()
    var ogr = re_group(expr, offset)
    if (ogr is value) return ogr
    var oany = re_any(expr, offset)
    if (oany is value) return oany
    var oeos = re_eos(expr, offset)
    if (oeos is value) return oeos
    var obos = re_bos(expr, offset)
    if (obos is value) return obos
    var oset = re_set(expr, offset)
    if (oset is value) return oset
    var ochr = re_char(expr, offset)
    if (ochr is value) return ochr
    return nada()
}

def private mk_concat(var left, right : ReNode?) {
    if (left == null) {
        return right
    } elif (left.op == ReOp.Char && right.op == ReOp.Char) {
        left.at.y = right.at.y
        left.text += right.text
        left.textLen += right.textLen
        unsafe {
            delete right
        }
        return left
    } elif (left.op == ReOp.Concat && left.right.op == ReOp.Char && right.op == ReOp.Char) {
        var lor = left.right
        left.at.y = right.at.y
        lor.at.y = right.at.y
        lor.text += right.text
        lor.textLen += right.textLen
        unsafe {
            delete right
        }
        return left
    } else {
        return new ReNode(op = ReOp.Concat, left = left, right = right, at = range(left.at.x, right.at.y))
    }
}

def private mk_union(var left, right : ReNode?) : ReNode? {
    if (left.op == ReOp.Union) {
        left.at.y = right.at.y
        if (right.op == ReOp.Union) {
            push_from(left.all, right.all)
            unsafe {
                delete right
            }
        } else {
            push(left.all, right)
        }
        return left
    } elif (right.op == ReOp.Union) {
        right.at.x = left.at.x
        push(right.all, left, 0)
        return right
    } else {
        return new ReNode(op = ReOp.Union, all <- array<ReNode?>(left, right), at = range(left.at.x, right.at.y))
    }
}

def private mk_empty(offset : int) : ReNode? =>
    new ReNode(op = ReOp.Empty, at = range(offset, offset))

//! an empty pattern, group or alternative parses to an `Empty` node
def private  re_re(expr : string; offset : int) : ReNode? {
    trace("re_re", offset)
    var cofs = offset
    var last : ReNode?
    while (!eos(expr, cofs)) {
        if (at(expr, cofs) == '|') {
            if (last == null) {
                last = mk_empty(cofs)
            }
            last = mk_union(last, re_re(expr, cofs + 1))
            cofs = last.at.y
        } else {
            var onext = re_basic(expr, cofs)
            if (onext is nothing) break
            last = mk_concat(last, onext as value)
            cofs = last.at.y
        }
    }
    return last != null ? last : mk_empty(cofs)
}

def private mk_quantifier(op : ReOp; var sub : ReNode?; min_rep, max_rep : int; is_lazy : bool;
                          at : range) : MaybeReNode {
    return maybe(new ReNode(op = op, subexpr = sub, min_rep = min_rep, max_rep = max_rep,
                            lazy = is_lazy, at = at))
}

def private re_basic(expr : string; offset : int) : MaybeReNode {  // nolint:STYLE037,STYLE038 - one arm per regex grammar production
    trace("re_basic", offset)
    if (eos(expr, offset)) return nada()
    var oelem = re_elementary(expr, offset)
    if (oelem is nothing) return nada()
    let ch = at(expr, next(oelem))
    if (ch == '*' || ch == '+' || ch == '?' || ch == '{') {
        let eop = (oelem as value).op
        if (eop == ReOp.Lookahead || eop == ReOp.NegativeLookahead) {
            note("quantifier on lookahead is not allowed", next(oelem))
            return nada()
        }
    }
    if (ch == '*') {
        var end_ofs = next(oelem) + 1
        var is_lazy = false
        if (!eos(expr, end_ofs) && at(expr, end_ofs) == '?') {
            is_lazy = true
            end_ofs++
        }
        return mk_quantifier(ReOp.Star, oelem as value, 0, -1, is_lazy, range(offset, end_ofs))
    } elif (ch == '+') {
        var end_ofs = next(oelem) + 1
        var is_lazy = false
        if (!eos(expr, end_ofs) && at(expr, end_ofs) == '?') {
            is_lazy = true
            end_ofs++
        }
        return mk_quantifier(ReOp.Plus, oelem as value, 1, -1, is_lazy, range(offset, end_ofs))
    } elif (ch == '?') {
        var end_ofs = next(oelem) + 1
        var is_lazy = false
        if (!eos(expr, end_ofs) && at(expr, end_ofs) == '?') {
            is_lazy = true
            end_ofs++
        }
        return mk_quantifier(ReOp.Question, oelem as value, 0, 1, is_lazy, range(offset, end_ofs))
    } elif (ch == '{') {
        var rofs = next(oelem) + 1
        var min_val = 0
        var max_val = 0
        var has_comma = false
        var has_max = false
        if (eos(expr, rofs) || !is_digit(at(expr, rofs))) {
            note("syntax error, expecting digit after \{", rofs)
            return nada()
        }
        while (!eos(expr, rofs) && is_digit(at(expr, rofs))) {
            min_val = min_val * 10 + (at(expr, rofs) - '0')
            rofs++
        }
        if (eos(expr, rofs)) {
            note("syntax error, expecting \} or ,", rofs)
            return nada()
        }
        let nch = at(expr, rofs)
        if (nch == ',') {
            has_comma = true
            rofs++
            if (eos(expr, rofs)) {
                note("syntax error, expecting \} or digit", rofs)
                return nada()
            }
            if (is_digit(at(expr, rofs))) {
                has_max = true
                while (!eos(expr, rofs) && is_digit(at(expr, rofs))) {
                    max_val = max_val * 10 + (at(expr, rofs) - '0')
                    rofs++
                }
            }
        }
        if (eos(expr, rofs) || at(expr, rofs) != '}') {
            note("syntax error, expecting \}", rofs)
            return nada()
        }
        rofs++
        if (!has_comma) {
            max_val = min_val
        } elif (!has_max) {
            max_val = -1
        }
        var is_lazy = false
        if (!eos(expr, rofs) && at(expr, rofs) == '?') {
            is_lazy = true
            rofs++
        }
        return maybe(new ReNode(op = ReOp.Repeat, subexpr = oelem as value, min_rep = min_val, max_rep = max_val, lazy = is_lazy, at = range(offset, rofs)))
    }
    return oelem
}

def private re_parse(expr : string) : ReNode? {
    var root = re_re(expr, 0)
    if (root.at.y != length(expr)) {
        note("syntax error", root.at.y)
        unsafe {
            delete root
        }
        return null
    }
    return root
}

def public visit_top_down(var node : ReNode?; blk : block<(var n : ReNode?) : void>) {
    //! Recursively visits all nodes in the regex tree in top-down order.
    invoke(blk, node)
    for (x in node.all) {
        visit_top_down(x, blk)
    }
    if (node.subexpr != null) {
        visit_top_down(node.subexpr, blk)
    }
    if (node.left != null) {
        visit_top_down(node.left, blk)
    }
    if (node.right != null) {
        visit_top_down(node.right, blk)
    }
}

[arch(at="ARCHITECTURE_REGEX.md#regex-lookahead-chain")]
def private re_assign_next(var re : Regex) {
    var id = 0
    visit_top_down(re.root) $(var node) {
        node.id = id ++
        if (node.op == ReOp.Concat) {
            node.left.next = node.right
            node.right.next = node.next
        } elif (node.op == ReOp.Group) {
            node.subexpr.next = node.next
        } elif (is_quantifier(node.op)) {
            if (node.sub_end == null) {
                node.sub_end = new ReNode(op = node.op, next = node, at = node.at, ends_pass = true)
            }
            node.subexpr.next = node.sub_end
            node.rest_first = node.lazy
            node.single_path = !has_choice(node.subexpr)
        } elif (node.op == ReOp.Lookahead || node.op == ReOp.NegativeLookahead) {
            node.subexpr.next = null
        } elif (node.op == ReOp.Union) {
            for (sub in node.all) {
                sub.next = node.next
            }
        }
    }
}

def private is_quantifier(op : ReOp) : bool =>
    op == ReOp.Star || op == ReOp.Plus || op == ReOp.Question || op == ReOp.Repeat

def private has_choice(node : ReNode?) : bool {
    if (node == null || node.op == ReOp.Lookahead || node.op == ReOp.NegativeLookahead) return false
    if (node.op == ReOp.Union || is_quantifier(node.op)) return true
    return has_choice(node.subexpr) || has_choice(node.left) || has_choice(node.right)
}

def private re_assign_groups(var re : Regex) {
    push(re.groups, (range(0), ""))
    visit_top_down(re.root) $(var node) {
        if (node.op == ReOp.Group) {
            if (node.index == -1) return
            let index = length(re.groups)
            node.index = index
            if (!empty(node.text)) {
                push(re.groups, (range(0), node.text))
            } else {
                push(re.groups, (range(0), "{index}"))
            }
        }
    }
}

//! groups are numbered in visiting order, so the ones inside a
//! subtree are one run of indices
def private captures_inside(var sub : ReNode?) : range {
    var first = -1
    var past = 0
    visit_top_down(sub) $(var node) {
        if (node.op == ReOp.Group && node.index >= 0) {
            if (first == -1) {
                first = node.index
            }
            past = node.index + 1
        }
    }
    return first == -1 ? range(0) : range(first, past)
}

[arch(at="ARCHITECTURE_REGEX.md#regex-set-dash")]
def private case_fold_set(var cset : CharSet; negative : bool) {
    if (negative) {
        set_negative(cset)
    }
    case_fold_set(cset)
    if (negative) {
        set_negative(cset)
    }
}

def private re_assign_match_functions(var re : Regex) {  // nolint:STYLE038 - one arm per node kind
    visit_top_down(re.root) $(var node) {  // nolint:STYLE037 - the ladder IS the node-kind dispatch table
        if (node.sub_end != null) {
            node.sub_end.fun2 = @@re_match2_quantifier_pass_end
            node.sub_end.gen2 = @@re_gen2_sub_end
            node.captures = captures_inside(node.subexpr)
        }
        if (node.op == ReOp.Lookahead || node.op == ReOp.NegativeLookahead) {
            node.captures = captures_inside(node.subexpr)
        }
        if (node.op == ReOp.Char) {
            if (re.caseInsensitive) {
                if (node.textLen == 1) {
                    node.fun2 = @@re_match2_single_char_ci
                } else {
                    node.fun2 = @@re_match2_char_ci
                }
            } else {
                if (node.textLen == 1) {
                    node.fun2 = @@re_match2_single_char
                } else {
                    node.fun2 = @@re_match2_char
                }
            }
            node.gen2 = @@re_gen2_char
        } elif (node.op == ReOp.Union) {
            node.fun2 = @@re_match2_union
            node.gen2 = @@re_gen2_union
        } elif (node.op == ReOp.Set) {
            if (re.caseInsensitive) {
                case_fold_set(node.cset, node.negative)
            }
            node.fun2 = @@re_match2_set
            node.gen2 = @@re_gen2_set
        } elif (node.op == ReOp.Any) {
            node.fun2 = @@re_match2_any
            node.gen2 = @@re_gen2_any
        } elif (node.op == ReOp.Eos) {
            node.fun2 = @@re_match2_eos
            node.gen2 = @@re_gen2_eos
        } elif (node.op == ReOp.Concat) {
            node.fun2 = @@re_match2_concat
            node.gen2 = @@re_gen2_concat
        } elif (node.op == ReOp.Plus) {
            node.fun2 = @@re_match2_quantifier
            node.gen2 = @@re_gen2_plus
        } elif (node.op == ReOp.Star) {
            node.fun2 = @@re_match2_quantifier
            node.gen2 = @@re_gen2_star
        } elif (node.op == ReOp.Question) {
            node.fun2 = @@re_match2_quantifier
            node.gen2 = @@re_gen2_question
        } elif (node.op == ReOp.Group) {
            node.fun2 = @@re_match2_group
            node.gen2 = @@re_gen2_group
        } elif (node.op == ReOp.Bos) {
            node.fun2 = @@re_match2_bos
            node.gen2 = @@re_gen2_bos
        } elif (node.op == ReOp.Empty) {
            node.fun2 = @@re_match2_empty
            node.gen2 = @@re_gen2_bos
        } elif (node.op == ReOp.Repeat) {
            node.fun2 = @@re_match2_quantifier
            node.gen2 = @@re_gen2_repeat
        } elif (node.op == ReOp.WordBoundary) {
            node.fun2 = @@re_match2_word_boundary
            node.gen2 = @@re_gen2_word_boundary
        } elif (node.op == ReOp.NonWordBoundary) {
            node.fun2 = @@re_match2_non_word_boundary
            node.gen2 = @@re_gen2_non_word_boundary
        } elif (node.op == ReOp.Lookahead) {
            node.fun2 = @@re_match2_lookahead
            node.gen2 = @@re_gen2_lookahead
        } elif (node.op == ReOp.NegativeLookahead) {
            node.fun2 = @@re_match2_lookahead
            node.gen2 = @@re_gen2_negative_lookahead
        } else {
            panic("unsupported {node.op}")
        }
        if (node.sub_end != null && node.op != ReOp.Group && is_one_character(node.subexpr)) {
            let cset = character_class(re, node.subexpr)
            node.cset = cset
            node.fun2 = @@re_match2_char_run
        }
    }
}

def private is_one_character(sub : ReNode?) : bool =>
    sub.op == ReOp.Set || sub.op == ReOp.Any || (sub.op == ReOp.Char && sub.textLen == 1)

def private character_class(re : Regex; sub : ReNode?) : CharSet {
    var cset : CharSet
    if (sub.op == ReOp.Set) {
        cset = sub.cset
    } elif (sub.op == ReOp.Any) {
        if (!re.dotAll) {
            set_or_char(cset, '\n')
        }
        set_negative(cset)
    } else {
        set_or_char(cset, first_character(sub.text))
    }
    if (re.caseInsensitive) {
        case_fold_set(cset, sub.op == ReOp.Set && sub.negative)
    }
    return cset
}

def private ci_lower(ch : int) : int {
    //! Converts ASCII uppercase to lowercase for case-insensitive matching.
    if (ch >= 'A' && ch <= 'Z') return ch + 32
    return ch
}

def private case_fold_set(var cset : CharSet) {
    //! Expands a charset to include both upper and lower case variants for case-insensitive matching.
    for (ch in range(0, 256)) {
        if (is_char_in_set(ch, cset)) {
            let lo = ci_lower(ch)
            let up = (lo >= 'a' && lo <= 'z') ? lo - 32 : lo
            set_or_char(cset, lo)
            set_or_char(cset, up)
        }
    }
}

[unsafe_deref]
def private re_match2_single_char(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match single char `{node.text}` {str}\n")
    }
    if (*str == 0u8) return null
    unsafe {
        if (character_uat(node.text, 0) != int(*str)) return null
        var tail = str + 1
        node.tail = tail
        var node2 = node.next
        if (node2 != null) {
            return invoke(node2.fun2, regex, node2, tail)
        } else {
            return tail
        }
    }
}

[unsafe_deref, arch(at="ARCHITECTURE_REGEX.md#regex-literal-compare")]
def private re_match2_char(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match char `{node.text}` {str}\n")
    }
    if (*str == 0u8) return null
    unsafe {
        for (i in range(node.textLen)) {
            let c = int(*(str + i))
            if (c == 0 || character_uat(node.text, i) != c) return null
        }
        var tail = str + node.textLen
        node.tail = tail
        var node2 = node.next
        if (node2 != null) {
            if (log_match_enabled) {
                print("NOP invoke\n")
            }
            return invoke(node2.fun2, regex, node2, tail)
        } else {
            return tail
        }
    }
}

[unsafe_deref]
def private re_match2_single_char_ci(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match single char ci `{node.text}` {str}\n")
    }
    if (*str == 0u8) return null
    unsafe {
        if (ci_lower(character_uat(node.text, 0)) != ci_lower(int(*str))) return null
        var tail = str + 1
        node.tail = tail
        var node2 = node.next
        if (node2 != null) {
            return invoke(node2.fun2, regex, node2, tail)
        } else {
            return tail
        }
    }
}

[unsafe_deref, arch(at="ARCHITECTURE_REGEX.md#regex-literal-compare")]
def private re_match2_char_ci(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match char ci `{node.text}` {str}\n")
    }
    if (*str == 0u8) return null
    unsafe {
        for (i in range(node.textLen)) {
            let c = int(*(str + i))
            if (c == 0 || ci_lower(character_uat(node.text, i)) != ci_lower(c)) return null
        }
        var tail = str + node.textLen
        node.tail = tail
        var node2 = node.next
        if (node2 != null) {
            return invoke(node2.fun2, regex, node2, tail)
        } else {
            return tail
        }
    }
}

[unsafe_deref]
def private re_match2_union(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match union {str}\n")
    }
    for (sub in node.all) {
        let osub = invoke(sub.fun2, regex, sub, str)
        if (osub != null) {
            node.tail = sub.tail
            return osub
        }
    }
    return null
}

[unsafe_deref]
def private re_match2_set(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 set {str}\n")
    }
    if (*str == 0u8 || !is_char_in_set(int(*str), node.cset)) return null
    var tail = unsafe(str + 1)
    node.tail = tail
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, tail)
    } else {
        return tail
    }
}

[unsafe_deref]
def private re_match2_any(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 any {str}\n")
    }
    if (*str == 0u8 || (!regex.dotAll && int(*str) == '\n')) return null
    var tail = unsafe(str + 1)
    node.tail = tail
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, tail)
    } else {
        return tail
    }
}

[unsafe_deref]
def private re_match2_concat(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 concat {str}\n")
    }
    var left = node.left
    let oleft = invoke(left.fun2, regex, left, str)
    if (oleft != null) {
        node.tail = node.right.tail
    }
    return oleft
}

[unsafe_deref]
def private re_match2_eos(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match eos {str}\n")
    }
    if (*str != 0u8) return null
    node.tail = str
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, str)
    } else {
        return str
    }
}

enum PassMode {
    probe
    collect
    reach
}

[inline]
def private re_continue(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    node.tail = str
    var node2 = node.next
    if (node2 == null || (node2.ends_pass && node2.next.pass_mode == PassMode.probe)) return str
    return invoke(node2.fun2, regex, node2, str)
}

def private is_zero_width(op : ReOp) : bool {
    return (op == ReOp.Eos || op == ReOp.Bos
        || op == ReOp.WordBoundary || op == ReOp.NonWordBoundary)
}

[unsafe_deref]
def private pass_cannot_start(node : ReNode?; at : uint8 const?) : bool =>
    *at == 0u8 && !is_zero_width(node.subexpr.op)

[inline]
def private re_run_pass(var regex : Regex; var node : ReNode?; str : uint8 const?; mode : PassMode;
                        target : uint8 const?) : uint8 const? {
    let outer_mode = node.pass_mode
    let outer_target = node.reach_target
    node.pass_mode = mode
    node.reach_target = target
    var nsub = node.subexpr
    let pass_stop = invoke(nsub.fun2, regex, nsub, str)
    node.pass_mode = outer_mode
    node.reach_target = outer_target
    return pass_stop
}

def private re_pass_stops(var regex : Regex; var node : ReNode?;
                          str : uint8 const?) : array<uint8 const?> {
    var outer_stops <- node.pass_stops
    re_run_pass(regex, node, str, PassMode.collect, null)
    var stops <- node.pass_stops
    node.pass_stops <- outer_stops
    return <- stops
}

[inline]
def private re_probe_pass(var regex : Regex; var node : ReNode?; at : uint8 const?) : uint8 const? {
    if (node.pass_mode != PassMode.probe) return re_run_pass(regex, node, at, PassMode.probe, null)
    var nsub = node.subexpr
    return invoke(nsub.fun2, regex, nsub, at)
}

[inline]
def private re_retry_choices(var regex : Regex; var node : ReNode?; str : uint8 const?;
                             found_pass : bool; entry : int) : uint8 const? {
    if (!found_pass || node.single_path) return null
    return re_quantifier_search(regex, node, str, entry)
}

[inline]
def private re_quantifier_committed(var regex : Regex; var node : ReNode?;
                                    str : uint8 const?; entry : int) : uint8 const? {
    var at = str
    var passes = 0
    while (passes < node.min_rep) {
        if (pass_cannot_start(node, at)) {
            return re_retry_choices(regex, node, str, passes > 0, entry)
        }
        let further = re_probe_pass(regex, node, at)
        if (further == null) return re_retry_choices(regex, node, str, passes > 0, entry)
        at = further
        passes++
    }
    if (node.rest_first) return re_committed_rest_first(regex, node, str, at, passes, entry)
    return re_committed_longest_first(regex, node, str, at, passes, entry)
}

[inline]
def private re_committed_rest_first(var regex : Regex; var node : ReNode?; str : uint8 const?;
                                    from : uint8 const?; done : int;
                                    entry : int) : uint8 const? {
    var at = from
    var passes = done
    while (true) {
        let rest = re_continue(regex, node, at)
        if (rest != null) return rest
        let at_max = node.max_rep != -1 && passes >= node.max_rep
        if (at_max) return re_retry_choices(regex, node, str, passes > 0, entry)
        let further = re_probe_pass(regex, node, at)
        let stuck = further == null || further == at
        if (stuck) return re_retry_choices(regex, node, str, passes > 0 || further != null, entry)
        at = further
        passes++
    }
    return null
}

def private re_restore_captures(var regex : Regex; var node : ReNode?; snapshot : int) {
    for (group in node.captures) {
        regex.groups[group]._0 = node.run_captures[snapshot + group - node.captures.x]
    }
}

//! a snapshot leaves the stack: the groups go back to it unless the
//! node keeps what was written since
def private re_close_captures(var regex : Regex; var node : ReNode?; snapshot : int; keep : bool) {
    if (node.captures.x == node.captures.y) return
    if (!keep) {
        re_restore_captures(regex, node, snapshot)
    }
    node.run_captures |> resize(snapshot)
}

[arch(at="ARCHITECTURE_REGEX.md#regex-captures")]
def private re_save_captures(regex : Regex; var node : ReNode?) : int {
    let count = node.captures.y - node.captures.x
    if (count == 0) return 0
    let saved = length(node.run_captures)
    node.run_captures |> resize(saved + count)
    for (group in node.captures) {
        node.run_captures[saved + group - node.captures.x] = regex.groups[group]._0
    }
    return saved
}

//! the passes a run gave back wrote captures too: the groups go back
//! to what the run found, and the passes it keeps, `base` to `kept`
//! on the stack of stops, run again to write theirs
def private re_keep_captures(var regex : Regex; var node : ReNode?; base, kept, saved : int) {
    if (node.captures.x == node.captures.y) return
    re_restore_captures(regex, node, saved)
    for (stop in range(base, kept)) {
        let pass_from = node.run_stops[stop]
        let pass_to = node.run_stops[stop + 1]
        re_run_pass(regex, node, pass_from, PassMode.reach, pass_to)
    }
}

[inline, arch(at="ARCHITECTURE_REGEX.md#regex-greedy-pass-order")]
def private re_committed_longest_first(var regex : Regex; var node : ReNode?; str : uint8 const?;
                                       from : uint8 const?; done : int;
                                       entry : int) : uint8 const? {
    var at = from
    var passes = done
    var found_empty = false
    let base = length(node.run_stops)
    let saved = done == 0 ? entry : re_save_captures(regex, node)
    node.run_stops |> push(at)
    while (node.max_rep == -1 || passes < node.max_rep) {
        let further = re_probe_pass(regex, node, at)
        found_empty = further == at
        if (further == null || further == at) break
        at = further
        node.run_stops |> push(at)
        passes++
    }
    let taken = length(node.run_stops) - 1
    var top = taken
    var rest = re_continue(regex, node, node.run_stops[top])
    while (rest == null && node.single_path && top > base) {
        top--
        rest = re_continue(regex, node, node.run_stops[top])
    }
    if (top < taken) {
        re_keep_captures(regex, node, base, rest != null ? top : base, saved)
    }
    node.run_stops |> resize(base)
    if (done != 0) {
        re_close_captures(regex, node, saved, true)
    }
    if (rest != null) return rest
    return re_retry_choices(regex, node, str, passes > 0 || found_empty, entry)
}

struct private PassFrame {
    at : uint8 const?
    passes : int
    stops : array<uint8 const?>
    next_stop : int
    continued : bool
}

def private re_pass_frame(var regex : Regex; var node : ReNode?; at : uint8 const?;
                          passes : int) : PassFrame {
    var frame = PassFrame(at = at, passes = passes)
    let can_repeat = node.max_rep == -1 || passes < node.max_rep
    if (can_repeat && !(passes < node.min_rep && pass_cannot_start(node, at))) {
        frame.stops <- re_pass_stops(regex, node, at)
    }
    return <- frame
}

[arch(at="ARCHITECTURE_REGEX.md#regex-greedy-pass-order")]
def private re_search_captures(var regex : Regex; var node : ReNode?; frames : array<PassFrame>;
                               entry : int) {
    if (node.captures.x == node.captures.y) return
    let base = length(node.run_stops)
    node.run_stops |> reserve(base + length(frames))
    for (frame in frames) {
        node.run_stops |> push(frame.at)
    }
    re_keep_captures(regex, node, base, length(node.run_stops) - 1, entry)
    node.run_stops |> resize(base)
}

//! what is left to try from a frame depends only on where it stands and, until `min_rep` is
//! reached or when `max_rep` bounds it, on how many passes it took
def private pass_state_key(node : ReNode?; str, at : uint8 const?; passes : int) : int64 {
    let seen = node.max_rep == -1 && passes > node.min_rep ? node.min_rep : passes
    return ((at - str) << 32) | int64(seen)
}

//! a frame explored to the end without a match is recorded, and the same state reached along
//! another sequence of passes is not explored again - without the record, nested quantifiers
//! over a failing tail are exponential in the input
def private re_quantifier_search(var regex : Regex; var node : ReNode?;
                                 str : uint8 const?; entry : int) : uint8 const? {
    var frames : array<PassFrame>
    var failed : table<int64>
    frames |> emplace(re_pass_frame(regex, node, str, 0))
    while (!empty(frames)) {
        let top = length(frames) - 1
        let at = frames[top].at
        let passes = frames[top].passes
        let stops_left = frames[top].next_stop < length(frames[top].stops)
        if (passes >= node.min_rep && !frames[top].continued && (node.rest_first || !stops_left)) {
            frames[top].continued = true
            let rest = re_continue(regex, node, at)
            if (rest != null) {
                re_search_captures(regex, node, frames, entry)
                return rest
            }
        } elif (stops_left) {
            let stop = frames[top].stops[frames[top].next_stop]
            frames[top].next_stop++
            let key = pass_state_key(node, str, stop, passes + 1)
            if (passes >= node.min_rep && stop == at || failed |> key_exists(key)) continue
            re_run_pass(regex, node, at, PassMode.reach, stop)
            frames |> emplace(re_pass_frame(regex, node, stop, passes + 1))
        } else {
            failed |> insert(pass_state_key(node, str, at, passes))
            frames |> erase(top)
        }
    }
    return null
}

[unsafe_deref, arch(at="ARCHITECTURE_REGEX.md#regex-captures")]
def private re_match2_quantifier(var regex : Regex; var node : ReNode?;
                                 str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 {node.op} \{{node.min_rep},{node.max_rep}\} {str}\n")
    }
    let entry = re_save_captures(regex, node)
    let rest = re_quantifier_committed(regex, node, str, entry)
    re_close_captures(regex, node, entry, rest != null)
    return rest
}

[unsafe_deref, unused_argument(regex)]
def private re_match2_quantifier_pass_end(var regex : Regex; var node : ReNode?;
                                          str : uint8 const?) : uint8 const? {
    var owner = node.next
    if (owner.pass_mode == PassMode.probe) return str
    if (owner.pass_mode == PassMode.reach) return str == owner.reach_target ? str : null
    if (owner.pass_stops |> find_index(str) < 0) {
        owner.pass_stops |> push(str)
    }
    return null
}

[inline, unsafe_deref]
def private in_char_run(node : ReNode?; at : uint8 const?) : bool =>
    *at != 0u8 && is_char_in_set(int(*at), node.cset)

[unsafe_deref]
def private re_match2_char_run(var regex : Regex; var node : ReNode?;
                               str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 char run {node.op} \{{node.min_rep},{node.max_rep}\} {str}\n")
    }
    unsafe {
        var run = 0
        while (run < node.min_rep) {
            if (!in_char_run(node, str + run)) return null
            run++
        }
        if (node.rest_first) {
            while (true) {
                let rest = re_continue(regex, node, str + run)
                if (rest != null) return rest
                let at_max = node.max_rep != -1 && run >= node.max_rep
                if (at_max || !in_char_run(node, str + run)) return null
                run++
            }
        }
        let shortest = run
        while ((node.max_rep == -1 || run < node.max_rep) && in_char_run(node, str + run)) {
            run++
        }
        while (run >= shortest) {
            let rest = re_continue(regex, node, str + run)
            if (rest != null) return rest
            run--
        }
        return null
    }
}

[unsafe_deref]
def private re_match2_group(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match2 group {str}\n")
    }
    var nsub = node.subexpr
    let result = invoke(nsub.fun2, regex, nsub, str)
    if (result == null) return null
    node.tail = nsub.tail
    if (node.index >= 0) {
        regex.groups[node.index]._0 = range(int(str - regex.match), int(node.subexpr.tail - regex.match))  // nolint:LINT020 - group slots are `range`; spans fit int, string length is int-guarded
    }
    return result
}

[unsafe_deref]
def private re_match2_bos(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match bos {str}\n")
    }
    if (str != regex.match) return null
    node.tail = str
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, str)
    } else {
        return str
    }
}

def private re_match2_empty(var regex : Regex; var node : ReNode?;
                            str : uint8 const?) : uint8 const? => re_continue(regex, node, str)

[unsafe_deref]
def private re_match2_word_boundary(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match word_boundary {str}\n")
    }
    var prev_is_word = false
    if (str != regex.match) {
        prev_is_word = is_word_character(int(*(unsafe(str + (-1)))))
    }
    let curr_is_word = (*str != 0u8) && is_word_character(int(*str))
    if (prev_is_word == curr_is_word) return null
    node.tail = str
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, str)
    } else {
        return str
    }
}

[unsafe_deref]
def private re_match2_non_word_boundary(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match non_word_boundary {str}\n")
    }
    var prev_is_word = false
    if (str != regex.match) {
        prev_is_word = is_word_character(int(*(unsafe(str + (-1)))))
    }
    let curr_is_word = (*str != 0u8) && is_word_character(int(*str))
    if (prev_is_word != curr_is_word) return null
    node.tail = str
    var node2 = node.next
    if (node2 != null) {
        return invoke(node2.fun2, regex, node2, str)
    } else {
        return str
    }
}

[arch(at="ARCHITECTURE_REGEX.md#regex-captures")]
def private re_match2_lookahead(var regex : Regex; var node : ReNode?; str : uint8 const?) : uint8 const? {
    if (log_match_enabled) {
        print("match {node.op} {str}\n")
    }
    let negative = node.op == ReOp.NegativeLookahead
    var nsub = node.subexpr
    let entry = re_save_captures(regex, node)
    let inside = invoke(nsub.fun2, regex, nsub, str)
    var rest : uint8 const?
    if ((inside != null) != negative) {
        rest = re_continue(regex, node, str)
    }
    re_close_captures(regex, node, entry, !negative && rest != null)
    return rest
}

def private re_early_out(var cset : CharSet; node : ReNode?) : bool {
    if (node.op == ReOp.Char) {
        let fc = first_character(node.text)
        set_or_char(cset, fc)
        if (fc >= 'A' && fc <= 'Z') {
            set_or_char(cset, fc + 32)
        } elif (fc >= 'a' && fc <= 'z') {
            set_or_char(cset, fc - 32)
        }
        return false
    } elif (node.op == ReOp.Set) {
        set_or_set(cset, node.cset)
        return false
    } elif (node.op == ReOp.Any) {
        for (x in cset) {
            x = 0xffffffffu
        }
        return false
    } elif (node.op == ReOp.Eos) {
        return false
    } elif (node.op == ReOp.Group) {
        return re_early_out(cset, node.subexpr)
    } elif (node.op == ReOp.Plus) {
        return re_early_out(cset, node.subexpr)
    } elif (node.op == ReOp.Star) {
        re_early_out(cset, node.subexpr)
        return true
    } elif (node.op == ReOp.Question) {
        re_early_out(cset, node.subexpr)
        return true
    } elif (node.op == ReOp.Concat) {
        let left = re_early_out(cset, node.left)
        return left ? re_early_out(cset, node.right) : false
    } elif (node.op == ReOp.Union) {
        var any = false
        for (sub in node.all) {
            any = re_early_out(cset, sub) || any
        }
        return any
    } elif (node.op == ReOp.Bos || node.op == ReOp.Empty) {
        return true
    } elif (node.op == ReOp.WordBoundary || node.op == ReOp.NonWordBoundary) {
        return true
    } elif (node.op == ReOp.Lookahead || node.op == ReOp.NegativeLookahead) {
        return true
    } elif (node.op == ReOp.Repeat) {
        re_early_out(cset, node.subexpr)
        return node.min_rep == 0
    } else {
        panic("unsupported operation")
    }
}

def is_valid(re : Regex) {
    //! returns `true` if enumeration compiled correctly
    return re.root != null
}

def regex_compile(var re : Regex; expr : string; case_insensitive : bool = false; dot_all : bool = false) : bool {
    //! Compile regular expression.
    re.caseInsensitive = case_insensitive
    re.dotAll = dot_all
    unsafe {
        delete re.root
    }
    re.groups |> clear()
    for (bits in re.earlyOut) {
        bits = 0u
    }
    re.root = re_parse(expr)
    if (re.root != null) {
        re_assign_next(re)
        re_assign_groups(re)
        re_assign_match_functions(re)
        let matchesEmpty = re_early_out(re.earlyOut, re.root)
        re.canEarlyOut = !matchesEmpty && !is_set_empty(re.earlyOut)
    }
    return re.root != null
}

def regex_compile(expr : string; case_insensitive : bool = false; dot_all : bool = false) {
    //! Compiles a regular expression string into a Regex object, panics on failure.
    //! When `case_insensitive` is true, matching ignores ASCII case.
    //! When `dot_all` is true, '.' also matches newline characters.
    var re : Regex
    if (!regex_compile(re, expr, case_insensitive, dot_all)) {
        panic("regular expression {expr} did not compile")
    }
    return <- re
}

def regex_compile(var re : Regex) {
    //! Finalizes compilation of a Regex by assigning next pointers and match functions.
    if (re.root != null) {
        re_assign_next(re)
        re_assign_match_functions(re)
    }
    return <- re
}

def private re_clear_captures(var regex : Regex) {
    for (group in regex.groups) {
        group._0 = range(-1, -1)
    }
}

[arch(at="ARCHITECTURE_REGEX.md#regex-captures")]
def private re_match_at(var regex : Regex; at : uint8 const?) : uint8 const? {
    let stale = regex.groups[0]._0.x >= 0
    if (stale && length(regex.groups) > 1) {
        re_clear_captures(regex)
    }
    var root = regex.root
    let stop = invoke(root.fun2, regex, root, at)
    if (stop != null) {
        let first = int(at - regex.match)
        let past = int(stop - regex.match)
        regex.groups[0]._0 = range(first, past)
    } elif (stale) {
        regex.groups[0]._0 = range(-1, -1)
    }
    return stop
}

def regex_match(var regex : Regex; str : string; offset : int = 0) : int {
    //! Returns first match for the regular expression in `str`.
    //! If `offset` is specified, first that many number of symbols will not be matched.
    //! A negative `offset` finds no match; past the end is unchecked.
    if (empty(str) || offset < 0) {
        re_clear_captures(regex)
        return -1
    }
    if (log_match_enabled) {
        print("matching with `{str}` at {offset}\n")
    }
    unsafe {
        regex.match = reinterpret<uint8?>(str)
        let mptr = re_match_at(regex, regex.match + offset)
        if (mptr == null) return -1
        return int(mptr - regex.match)
    }
}

def regex_group(regex : Regex; index : int; match : string) {
    //! Returns string for the given group index and match result.
    let sub_range = regex.groups[index]._0
    return slice(match, sub_range.x, sub_range.y)
}

[unsafe_deref]
def regex_foreach(var regex : Regex; str : string; blk : block<(at : range) : bool>) {
    //! Iterates through all matches for the given regular expression in `str`.
    if (empty(str)) return
    unsafe {
        regex.match = reinterpret<uint8 const?>(str)
        var pstr = reinterpret<uint8 const?>(str)
        var cstr = pstr
        if (regex.canEarlyOut) {
            while (true) {
                let Ch = int(*cstr)
                if (Ch == 0) break
                if (is_char_in_set(Ch, regex.earlyOut)) {
                    let om = re_match_at(regex, cstr)
                    if (om != null) {
                        if (!invoke(blk, range(int(cstr - pstr), int(om - pstr)))) break  // nolint:LINT020 - block takes `range`; spans fit int
                        if (om == cstr) {
                            cstr++
                        } else {
                            cstr = om
                        }
                    } else {
                        cstr++
                    }
                } else {
                    cstr++
                }
            }
        } else {
            while (int(*cstr) != 0) {
                let om = re_match_at(regex, cstr)
                if (om != null) {
                    if (!invoke(blk, range(int(cstr - pstr), int(om - pstr)))) break  // nolint:LINT020 - block takes `range`; spans fit int
                    if (om == cstr) {
                        cstr++
                    } else {
                        cstr = om
                    }
                } else {
                    cstr ++
                }
            }
        }
    }
}

[unsafe_deref, temp_string_result]
def regex_replace(var regex : Regex; str : string; blk : block<(at : string) : string>) {
    //! Iterates through all matches for the given regular expression in `str`.
    if (empty(str)) return ""
    unsafe {
        return build_string() $(writer) {
            peek_data(str) $(sdata) {
                regex.match = reinterpret<uint8 const?>(str)
                var pstr = reinterpret<uint8 const?>(str)
                var cstr = pstr
                if (regex.canEarlyOut) {
                    while (true) {
                        let Ch = int(*cstr)
                        if (Ch == 0) break
                        if (is_char_in_set(Ch, regex.earlyOut)) {
                            let om = re_match_at(regex, cstr)
                            if (om != null) {
                                let repl = invoke(blk, slice(sdata, int(cstr - pstr), int(om - pstr)))
                                writer |> write(repl)
                                if (om == cstr) {
                                    writer |> write_char(Ch)
                                    cstr++
                                } else {
                                    cstr = om
                                }
                            } else {
                                writer |> write_char(Ch)
                                cstr++
                            }
                        } else {
                            writer |> write_char(Ch)
                            cstr++
                        }
                    }
                } else {
                    while (int(*cstr) != 0) {
                        let om = re_match_at(regex, cstr)
                        if (om != null) {
                            let repl = invoke(blk, slice(sdata, int(cstr - pstr), int(om - pstr)))
                            writer |> write(repl)
                            if (om == cstr) {
                                writer |> write_char(int(*cstr))
                                cstr++
                            } else {
                                cstr = om
                            }
                        } else {
                            writer |> write_char(int(*cstr))
                            cstr ++
                        }
                    }
                }
            }
        }
    }
}

def private expand_replacement(regex : Regex; str : string; replacement : string; match_start, match_end : int) : string {
    //! Expands replacement template with group references: $0 or $& for whole match, $1-$9 for numbered groups, ${name} for named groups, $$ for literal $.
    return build_string() $(writer) {
        let rlen = length(replacement)
        peek_data(replacement) $(rdata) {
            peek_data(str) $(sdata) {
                var i = 0
                while (i < rlen) {
                    let ch = int(rdata[i])
                    if (ch == '$' && i + 1 < rlen) {
                        let nch = int(rdata[i + 1])
                        if (nch == '$') {
                            writer |> write_char('$')
                            i += 2
                        } elif (nch == '&' || nch == '0') {
                            writer |> write(slice(sdata, match_start, match_end))
                            i += 2
                        } elif (nch >= '1' && nch <= '9') {
                            let group_num = nch - '0'
                            if (group_num < length(regex.groups)) {
                                let grng = regex.groups[group_num]._0
                                writer |> write(slice(sdata, grng.x, grng.y))
                            }
                            i += 2
                        } elif (nch == '{') {
                            let close = find(rdata, "}", i + 2)
                            if (close != -1) {
                                let name = slice(rdata, i + 2, close)
                                var is_numeric = !empty(name)
                                for (nc in name) {
                                    if (!is_number(nc)) {
                                        is_numeric = false
                                        break
                                    }
                                }
                                if (is_numeric) {
                                    var group_num = 0
                                    for (nc in name) {
                                        group_num = group_num * 10 + (nc - '0')
                                    }
                                    if (group_num == 0) {
                                        writer |> write(slice(sdata, match_start, match_end))
                                    } elif (group_num < length(regex.groups)) {
                                        let grng = regex.groups[group_num]._0
                                        writer |> write(slice(sdata, grng.x, grng.y))
                                    }
                                } else {
                                    let grp = regex_group_by_name(regex, name, str)
                                    writer |> write(grp)
                                }
                                i = close + 1
                            } else {
                                writer |> write_char(ch)
                                i++
                            }
                        } else {
                            writer |> write_char(ch)
                            i++
                        }
                    } else {
                        writer |> write_char(ch)
                        i++
                    }
                }
            }
        }
    }
}

[unsafe_deref, temp_string_result]
def regex_replace(var regex : Regex; str : string; replacement : string) : string {
    //! Replaces all matches of the regular expression in `str` with `replacement`.
    if (empty(str)) return ""
    unsafe {
        return build_string() $(writer) {
            regex.match = reinterpret<uint8 const?>(str)
            var pstr = reinterpret<uint8 const?>(str)
            var cstr = pstr
            if (regex.canEarlyOut) {
                while (true) {
                    let Ch = int(*cstr)
                    if (Ch == 0) break
                    if (is_char_in_set(Ch, regex.earlyOut)) {
                        let om = re_match_at(regex, cstr)
                        if (om != null) {
                            let match_start = int(cstr - pstr)
                            let match_end = int(om - pstr)
                            let repl = expand_replacement(regex, str, replacement, match_start, match_end)
                            writer |> write(repl)
                            if (om == cstr) {
                                writer |> write_char(Ch)
                                cstr++
                            } else {
                                cstr = om
                            }
                        } else {
                            writer |> write_char(Ch)
                            cstr++
                        }
                    } else {
                        writer |> write_char(Ch)
                        cstr++
                    }
                }
            } else {
                while (int(*cstr) != 0) {
                    let om = re_match_at(regex, cstr)
                    if (om != null) {
                        let match_start = int(cstr - pstr)
                        let match_end = int(om - pstr)
                        let repl = expand_replacement(regex, str, replacement, match_start, match_end)
                        writer |> write(repl)
                        if (om == cstr) {
                            writer |> write_char(int(*cstr))
                            cstr++
                        } else {
                            cstr = om
                        }
                    } else {
                        writer |> write_char(int(*cstr))
                        cstr++
                    }
                }
            }
        }
    }
}

[unsafe_deref]
def regex_search(var regex : Regex; str : string; offset : int = 0) : int2 {
    //! Searches for the first occurrence of the regular expression in `str`.
    //! Returns int2 with x = start position and y = end position, or int2(-1,-1) if not found.
    //! Unlike `regex_match` which only matches at the given offset, this scans the entire string.
    if (empty(str) || offset < 0) {
        re_clear_captures(regex)
        return int2(-1, -1)
    }
    unsafe {
        regex.match = reinterpret<uint8 const?>(str)
        var pstr = reinterpret<uint8 const?>(str)
        var cstr = pstr + offset
        if (regex.canEarlyOut) {
            while (true) {
                let Ch = int(*cstr)
                if (Ch == 0) break
                if (is_char_in_set(Ch, regex.earlyOut)) {
                    let om = re_match_at(regex, cstr)
                    if (om != null) return int2(int(cstr - pstr), int(om - pstr))
                }
                cstr++
            }
        } else {
            while (int(*cstr) != 0) {
                let om = re_match_at(regex, cstr)
                if (om != null) return int2(int(cstr - pstr), int(om - pstr))
                cstr++
            }
        }
        return int2(-1, -1)
    }
}

def regex_split(var regex : Regex; str : string) : array<string> {
    //! Splits `str` by matches of the regular expression. Returns array of substrings between matches.
    var result : array<string>
    if (empty(str)) return <- result
    var last_end = 0
    regex_foreach(regex, str) $(at : range) {
        push(result, slice(str, last_end, at.x))
        last_end = at.y
        return true
    }
    push(result, slice(str, last_end))
    return <- result
}

def regex_match_all(var regex : Regex; str : string) : array<range> {
    //! Returns an array of all match ranges for the regular expression in `str`.
    var result : array<range>
    regex_foreach(regex, str) $(at : range) {
        push(result, at)
        return true
    }
    return <- result
}

[temp_string_result]
def regex_group_by_name(regex : Regex; name : string; str : string) : string {
    //! Returns the matched string for the given named group.
    //! Returns empty string if the group name is not found.
    for (g in regex.groups) {
        if (g._1 == name) return slice(str, g._0.x, g._0.y)
    }
    return ""
}

def operator [] (regex : Regex; index : int) : range {
    //! Returns the match range for the given group index.
    return regex.groups[index]._0
}

def operator [] (regex : Regex; name : string) : range {
    //! Returns the match range for the given named group.
    //! Returns ``range(0,0)`` if not found.
    for (g in regex.groups) {
        if (g._1 == name) return g._0
    }
    return range(0, 0)
}

def regex_debug(regex : Regex) {
    //! Prints regular expression and its related information in human readable form.
    debug_re(regex.root, 1)
    print("\n")
    if (regex.canEarlyOut) {
        print("early out: ")
        debug_set(regex.earlyOut)
        print("\n")
    }
    if (!empty(regex.groups)) {
        print("groups:")
        for (g in regex.groups) {
            print("\t{g._1}\n")
        }
    }
}

def debug_set(cset : CharSet) {
    //! Prints character set in human readable form.
    for (x in range(256)) {
        if ((cset[x >> 5] & uint(1 << (x & 31))) != 0u) {
            if (x >= 32 && x <= 127) {
                print("{to_char(x)}")
            } else {
                print("\\{x}")
            }
        }
    }
}

def private debug_re(node : ReNode?; tab : int) {  // nolint:STYLE037,STYLE038 - one arm per node kind, print-only
    print("(")
    if (node != null) {
        print("#{node.id}")
        if (node.next != null) {
            print("->{node.next.id}")
        } else {
            print("->!")
        }
        print(" ")
    }
    if (node == null) {
        print("null)")
    } elif (node.op == ReOp.Char) {
        print("Char `{node.text}`)")
    } elif (node.op == ReOp.Set) {
        print("Set ")
        debug_set(node.cset)
        print(")")
    } elif (node.op == ReOp.Any) {
        print("Any)")
    } elif (node.op == ReOp.Eos) {
        print("Eos)")
    } elif (node.op == ReOp.Group) {
        if (node.index == -1) {
            print("NonCapGroup ")
        } elif (!empty(node.text)) {
            print("Group<{node.text}> ")
        } else {
            print("Group ")
        }
        debug_re(node.subexpr, tab + 1)
        print(")")
    } elif (node.op == ReOp.Plus) {
        print(node.lazy ? "Plus? " : "Plus ")
        debug_re(node.subexpr, tab)
        print(")")
    } elif (node.op == ReOp.Star) {
        print(node.lazy ? "Star? " : "Star ")
        debug_re(node.subexpr, tab)
        print(")")
    } elif (node.op == ReOp.Question) {
        print(node.lazy ? "Question? " : "Question ")
        debug_re(node.subexpr, tab)
        print(")")
    } elif (node.op == ReOp.Concat) {
        print("Contact")
        print("\n{repeat("\t",tab)}")
        debug_re(node.left, tab + 1)
        print("\n{repeat("\t",tab)}")
        debug_re(node.right, tab + 1)
        print("\n{repeat("\t",tab-1)})")
    } elif (node.op == ReOp.Union) {
        print("Union\n")
        for (sub in node.all) {
            print("{repeat("\t",tab)}")
            debug_re(sub, tab + 1)
            print("\n")
        }
        print("{repeat("\t",tab-1)})")
    } elif (node.op == ReOp.Bos) {
        print("Bos)")
    } elif (node.op == ReOp.Empty) {
        print("Empty)")
    } elif (node.op == ReOp.Repeat) {
        print(node.lazy ? "Repeat? \{{node.min_rep},{node.max_rep}\} " : "Repeat \{{node.min_rep},{node.max_rep}\} ")
        debug_re(node.subexpr, tab)
        print(")")
    } elif (node.op == ReOp.WordBoundary) {
        print("WordBoundary)")
    } elif (node.op == ReOp.NonWordBoundary) {
        print("NonWordBoundary)")
    } elif (node.op == ReOp.Lookahead) {
        print("Lookahead ")
        debug_re(node.subexpr, tab + 1)
        print(")")
    } elif (node.op == ReOp.NegativeLookahead) {
        print("NegLookahead ")
        debug_re(node.subexpr, tab + 1)
        print(")")
    } else {
        panic("unsupported op")
    }
}



def private rnd_set_character(cset : uint[8]; var rnd : ReGenRandom) : int {
    let total = set_total(cset)
    var idx = 0u
    next(rnd, idx)
    idx = idx % total
    return set_element(int(idx), cset)
}

[unused_argument(node, rnd, str)]
def private re_gen2_fail(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen fail\n")
    }
    assert(false, "not running generated regex")
}

def private re_gen2_char(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen char `{node.text}`\n")
    }
    str |> write(node.text)
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_union(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen union\n")
    }
    var nidx = 0u
    next(rnd, nidx)
    nidx = nidx % uint(length(node.all))
    var sub = node.all[nidx]
    invoke(sub.gen2, sub, rnd, str)
}

def private re_gen2_set(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen set {node.cset}\n")
    }
    str |> write_char(rnd_set_character(node.cset, rnd))
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_any(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen any\n")
    }
    var ch : uint
    next(rnd, ch)
    ch = (ch % 254u) + 1u
    if (ch >= 10u) {
        ch++
    }
    str |> write_char(int(ch))
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_concat(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen concat\n")
    }
    var left = node.left
    invoke(left.gen2, left, rnd, str)
}

def private re_gen2_eos(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen eos\n")
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

[unused_argument(node, rnd, str)]
def private re_gen2_sub_end(var node : ReNode?; var rnd : ReGenRandom;
                            var str : StringBuilderWriter) : void {
    pass
}

def private re_gen2_question(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen question\n")
    }
    var a = 0u
    next(rnd, a)
    if ((a & 1u) != 0u) {
        var nsub = node.subexpr
        if (nsub != null) {
            invoke(nsub.gen2, nsub, rnd, str)
        }
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_plus(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen plus\n")
    }
    var cnt = 0u
    next(rnd, cnt)
    cnt = (cnt % re_gen_rep_limit) + 1u
    var nsub = node.subexpr
    if (nsub != null) {
        for (_i in urange(cnt)) {
            invoke(nsub.gen2, nsub, rnd, str)
        }
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_star(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen star\n")
    }
    var cnt = 0u
    next(rnd, cnt)
    cnt = cnt % re_gen_rep_limit
    var nsub = node.subexpr
    if (nsub != null) {
        for (_i in urange(cnt)) {
            invoke(nsub.gen2, nsub, rnd, str)
        }
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_group(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("match2 group\n")
    }
    var nsub = node.subexpr
    invoke(nsub.gen2, nsub, rnd, str)
}

def private re_gen2_bos(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen bos\n")
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_repeat(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen repeat \{{node.min_rep},{node.max_rep}\}\n")
    }
    var cnt : uint
    if (node.max_rep == -1) {
        next(rnd, cnt)
        cnt = (cnt % re_gen_rep_limit) + uint(node.min_rep)
    } elif (node.max_rep == node.min_rep) {
        cnt = uint(node.min_rep)
    } else {
        next(rnd, cnt)
        cnt = uint(node.min_rep) + (cnt % uint(node.max_rep - node.min_rep + 1))
    }
    var nsub = node.subexpr
    if (nsub != null) {
        for (_i in urange(cnt)) {
            invoke(nsub.gen2, nsub, rnd, str)
        }
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_word_boundary(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen word_boundary\n")
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_non_word_boundary(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen non_word_boundary\n")
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_lookahead(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen lookahead\n")
    }
    var nsub = node.subexpr
    if (nsub != null) {
        invoke(nsub.gen2, nsub, rnd, str)
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def private re_gen2_negative_lookahead(var node : ReNode?; var rnd : ReGenRandom; var str : StringBuilderWriter) : void {
    if (log_gen_enabled) {
        print("gen negative_lookahead\n")
    }
    var node2 = node.next
    if (node2 != null) {
        invoke(node2.gen2, node2, rnd, str)
    }
}

def public re_gen(var re : Regex; var rnd : ReGenRandom) : string {
    //! Generates a random string that matches the compiled regular expression.
    return build_string() $(writer) {
        invoke(re.root.gen2, re.root, rnd, writer)
    }
}

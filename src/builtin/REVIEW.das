options gen2

require ./review_nttp // compile-time gate, no runtime symbol to reference
require strings
require daslib/strings_boost
require daslib/fio
require daslib/regex
require daslib/regex_boost
require dastest/review_gate

// The mechanical half of src/builtin/REVIEW.md (contract:
// REVIEW_COMMON.md at the repo root). Run from the repo root:
// bin/daslang src/builtin/REVIEW.das. The bind-flavor scan runs at
// compile time through review_nttp; inlineOnlyModules there is its
// one list. The flag-name check compares each das-visible flag type
// with the C++ bits it names.

var private NAME_LIST <- %regex~TypeDeclPtr\s+(make\w+)\(\s*\)\s*\{[^}]*argNames\s*=\s*\{([^}]*)\}%%
var private FLAG_FIELD <- %regex~offsetof\(\s*([\w:]+)\s*,\s*(\w+)\s*\)\s*,\s*(make\w+)\s*\(\s*\)%%
var private TYPE_HEAD <- %regex~\b(?:struct|class)\s+([^:;\{]*)%%
var private BIT_MEMBER <- %regex~\b\w+(?:\s+(\w+))?\s*:\s*(\d+)\s*;%%
var private WHOLE_WORD <- %regex~\buint\d+_t\s+(\w+)\s*(?:=[^;]*)?;%%
var private MASK_BIT <- %regex~(\w+)\s*=\s*\(?\s*1u?\s*<<\s*(\d+)%%

//! flag types whose C++ bits are the `1<<N` enumerators of an enum
//! class, or of an enum in a struct; bit members the bound field has
//! too name the first of those bits
let private ENUM_OF = {
    "makeContextCategoryFlags" => "ContextCategory",
    "makeFunctionSideEffectFlags" => "SideEffects",
    "makeJsonPrintFlags" => "JsonPrintFlags",
    "makePrintFlags" => "PrintFlags",
    "makeStructInfoFlags" => "StructInfo",
    "makeTypeInfoFlags" => "TypeInfo"
}

//! das names that differ from the C++ bit in more than case and `_`
let private RENAMED = {
    "_unsafe" => "unsafeFunction",
    "audio" => "audio_context",
    "fixedPoint" => "fixedFloatingPoint",
    "isPrivate" => "flag_private",
    "itTupleExpansion" => "isTupleExpansion",
    "reinterpretCast" => "reinterpret",
    "upcastCast" => "upcast"
}

struct FlagNames {
    path : string
    line : int
    names : array<string>
}

def private plain_name(name : string) : string => to_lower(replace(name, "_", ""))

def private same_flag(das_name, cpp_name : string) : bool {
    let renamed = RENAMED?[das_name] ?? ""
    return true if (!empty(renamed) && renamed == cpp_name)
    return plain_name(das_name) == plain_name(trim_prefix(cpp_name, "flag_"))
}

def private type_name(line : string) : string {
    if (regex_search(TYPE_HEAD, line).x < 0) return ""
    var name = ""
    for (word in split_by_chars(regex_group(TYPE_HEAD, 1, line), " \t")) {
        if (!empty(word) && word != "final") {
            name = word
        }
    }
    return name
}

def private set_bit_name(var bits : array<string>; bit : int; name : string) {
    if (bit >= length(bits)) {
        bits |> resize(bit + 1)
    }
    bits[bit] = name
}

//! adds the C++ bit names in `text`, in bit order: a bitfield union
//! under `<struct>.<field>`, `1<<N` enumerators under the enum class
//! or the struct that holds them
def private collect_cpp_bits(text : string; var cpp_bits : table<string; array<string>>) {
    var owners : array<tuple<name : string; depth : int>>
    var bits : array<string>
    var field = ""
    var depth = 0
    var union_depth = -1
    for (ln in split(text, "\n")) {
        let outer = depth
        depth += count(ln, "\{") - count(ln, "\}")
        if (depth > outer) {
            let name = type_name(ln)
            if (!empty(name)) {
                owners |> push((name = name, depth = outer))
            } elif (union_depth < 0 && contains_word(ln, "union")) {
                union_depth = outer
                bits |> clear()
                field = ""
            }
        }
        regex_foreach(BIT_MEMBER, ln) $(_at) {
            let name = regex_group(BIT_MEMBER, 1, ln)
            for (_ in range(to_int(regex_group(BIT_MEMBER, 2, ln)))) {
                bits |> push(empty(name) ? "(unnamed)" : name)
            }
            return true
        }
        if (regex_search(WHOLE_WORD, ln).x >= 0) {
            field = regex_group(WHOLE_WORD, 1, ln)
        } elif (!empty(owners) && regex_search(MASK_BIT, ln).x >= 0) {
            set_bit_name(cpp_bits[back(owners).name], to_int(regex_group(MASK_BIT, 2, ln)),
                regex_group(MASK_BIT, 1, ln))
        }
        if (union_depth >= 0 && depth <= union_depth) {
            if (!empty(owners) && !empty(field) && !empty(bits)) {
                cpp_bits["{back(owners).name}.{field}"] := bits
            }
            union_depth = -1
        }
        while (!empty(owners) && depth <= back(owners).depth) {
            owners |> pop()
        }
    }
}

//! `list` names the bits of `cpp_name` in bit order. A C++ bit past
//! the end of the list is hidden from scripts, and is no finding. A
//! name past the last C++ bit is one, unless `cpp_name` is `partial`.
def private check_list(maker : string; list : FlagNames; cpp_name : string;
                       cpp_bits : table<string; array<string>>; partial : bool = false) {
    if (!(cpp_bits |> key_exists(cpp_name))) {
        gate_finding(list.path, list.line,
            "{maker} names the bits of {cpp_name}, and include/daScript has no such bits: no " +
            "union of bit members and that word in that struct, and no `1<<N` enum of that " +
            "name - a flag type whose bits are an enum gets a row in ENUM_OF in " +
            "src/builtin/REVIEW.das")
        return
    }
    cpp_bits |> get(cpp_name) $(bits) {
        for (das_name, bit in list.names, count()) {
            break if (partial && bit >= length(bits))
            let cpp_bit = bit < length(bits) ? bits[bit] : ""
            if (!same_flag(das_name, cpp_bit)) {
                let truth = empty(cpp_bit) ? "C++ has no such bit" : "C++ calls it {cpp_bit}"
                gate_finding(list.path, list.line,
                    "{maker} calls bit {bit} of {cpp_name} \"{das_name}\", and {truth} - a " +
                    "script reads and writes the wrong flag; list the names in the order of " +
                    "the C++ bits, leaving none out in the middle")
                break
            }
        }
    }
}

def private check_flag_names {
    var cpp_bits : table<string; array<string>>
    for (path in tracked_files(["include/daScript/*.h"], "the flag-name check")) {
        collect_cpp_bits(strip_line_comments(fread(path)), cpp_bits)
    }
    let sources <- tracked_files(["src/builtin/*.cpp", "src/builtin/*.h"], "the flag-name check")
    var lists : table<string; FlagNames>
    var fields : table<string; array<string>>
    for (path in sources) {
        let text = strip_line_comments(fread(path))
        regex_foreach(NAME_LIST, text) $(_at) {
            let maker = regex_group(NAME_LIST, 1, text)
            lists[maker] <- FlagNames(path = path,
                line = find_line(text, "TypeDeclPtr {maker}("),
                names <- quoted_segments(regex_group(NAME_LIST, 2, text)))
            return true
        }
        regex_foreach(FLAG_FIELD, text) $(_at) {
            let owner = split(regex_group(FLAG_FIELD, 1, text), "::") |> back()
            fields[regex_group(FLAG_FIELD, 3, text)] |> push(
                "{owner}.{regex_group(FLAG_FIELD, 2, text)}")
            return true
        }
    }
    if (empty(lists) && empty(fields)) {
        gate_finding("src/builtin/REVIEW.das",
            "no `TypeDeclPtr makeFlags()` with an argNames list was found in src/builtin - the " +
            "flag-name check compared nothing")
    }
    for (maker, names in keys(fields), values(fields)) {
        if (!(lists |> key_exists(maker))) {
            gate_finding("src/builtin/REVIEW.das",
                "{maker} is bound to {join(names, ", ")}, and its flag names cannot be read - " +
                "write it as `TypeDeclPtr {maker}() \{ ... argNames = \{ \"a\", \"b\" \}; ... \}`")
        }
    }
    for (maker, list in keys(lists), values(lists)) {
        let enum_name = ENUM_OF?[maker] ?? ""
        let partial = !empty(enum_name)
        if (partial) {
            check_list(maker, list, enum_name, cpp_bits)
        }
        if (fields |> key_exists(maker)) {
            fields |> get(maker) $(names) {
                for (cpp_name in names) {
                    if (!partial || cpp_bits |> key_exists(cpp_name)) {
                        check_list(maker, list, cpp_name, cpp_bits, partial)
                    }
                }
            }
        } elif (!partial) {
            gate_finding(list.path, list.line,
                "{maker} lists flag names, and no `offsetof(Type, field), {maker}()` bind says " +
                "which C++ bits they are - bind it so, or name its enum in ENUM_OF in " +
                "src/builtin/REVIEW.das")
        }
    }
}

[export]
def main {
    check_flag_names()
    return gate_verdict("src/builtin")
}

options gen2

require strings
require daslib/strings_boost
require daslib/fio
require dastest/review_gate

// The mechanical half of src/parser/REVIEW.md
// (contract: REVIEW_COMMON.md at the repo root).
// Run from the repo root: bin/daslang src/parser/REVIEW.das
// - exit 0 clean, 1 with findings.

let private LEXER = "src/parser/ds2_lexer.lpp"
let private GRAMMAR = "tree-sitter-daslang/grammar.js"
let private SCANNER = "tree-sitter-daslang/src/scanner.c"

//! the quoted words of `const <name> = [ ... ];` in grammar.js
def private grammar_array(text, name : string) : array<string> {
    var none : array<string>
    let start = find(text, "const {name} = [")
    return <- none if (start < 0)
    return <- quoted_segments(slice(text, start, find(text, "];", start)), "'")
}

//! words the scanner reserves: `strcmp(word, "<word>")`
def private scanner_words(text : string) : table<string> {
    var words : table<string>
    let needle = "strcmp(word, \""
    peek_data(text) $(view) {
        var at = find(view, needle)
        while (at >= 0) {
            let from = at + length(needle)
            words |> insert(slice(view, from, find(view, "\"", from)))
            at = find(view, needle, from)
        }
    }
    return <- words
}

//! tree-sitter reserves exactly the words the gen2 lexer reserves
def private check_tree_sitter_keywords(lexer : table<string; string>; grammar, scanner : string) {
    var ts : table<string>
    for (name in ["BASIC_TYPES", "KEYWORDS"]) {
        for (word in grammar_array(grammar, name)) {
            ts |> insert(word)
        }
    }
    if (empty(ts)) {
        gate_finding(GRAMMAR, "no BASIC_TYPES / KEYWORDS array found - the gate reads "
            + "`const KEYWORDS = [ ... ];`; fix the gate with the grammar")
        return
    }
    let scanned <- scanner_words(scanner)
    for (word in keys(lexer)) {
        if (!key_exists(ts, word) && !key_exists(scanned, word)) {
            gate_finding(GRAMMAR, "'{word}' is a reserved word of {LEXER} but not in KEYWORDS "
                + "or BASIC_TYPES, nor matched by {SCANNER} - tree-sitter parses it as a name "
                + "the compiler rejects; add it")
        }
    }
    for (word in keys(ts)) {
        if (!key_exists(lexer, word)) {
            gate_finding(GRAMMAR, "'{word}' is in KEYWORDS or BASIC_TYPES but {LEXER} has no "
                + "rule reserving it - tree-sitter rejects a name the compiler accepts; drop it")
        }
    }
    for (word in keys(scanned)) {
        if (!key_exists(lexer, word)) {
            gate_finding(SCANNER, "'{word}' is matched by the scanner but {LEXER} has no rule "
                + "reserving it - tree-sitter rejects a name the compiler accepts; drop it")
        }
    }
}

[export]
def main() : int {
    if (!fexist("src/parser/REVIEW.das") || !fexist(GRAMMAR)) {
        to_log(LOG_ERROR, "src/parser/REVIEW.das: run from the repo root\n")
        return 2
    }
    let lexer <- gen2_lexer_keywords(fread(LEXER))
    if (empty(lexer)) {
        gate_finding(LEXER, "no `<normal>\"word\" return DAS_...;` rule found - fix the gate "
            + "with the lexer")
    } else {
        check_tree_sitter_keywords(lexer, fread(GRAMMAR), fread(SCANNER))
    }
    return gate_verdict("src/parser")
}

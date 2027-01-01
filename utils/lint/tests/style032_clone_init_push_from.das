//! STYLE032 reports an array default-initialized and then filled by
//! one push_from from another array.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
// STYLE032: array<T> default-initialized then filled by a single `push_from` /
// `push_clone_from` from another array<T> — that is a clone of the source, so
// `var w := SRC` (clone-assign) expresses it in one line.
//
// Problem: an empty `var w : array<T>` immediately followed by a single bulk
// `w |> push_from(src)` (or `push_clone_from`) is just a verbose clone of src.
// `:=` clones the whole array (each element, for push_clone_from) in one step:
//
//   var w := src
//
// Match rules:
//   * ExprLet declares an array<T> local with NO initializer
//   * the IMMEDIATELY following statement is `w |> push_from(src)` or
//     `w |> push_clone_from(src)` (exactly 2 args, arg[0] == w)
//   * src is itself an array<T> — a C-array (fixed-array) source has no clean
//     `:=` rewrite, so it stays silent
//   * elements with an `operator :=`, their own or of a part, are
//     copied by `push_from` and cloned by `:=`: `push_from` of them
//     stays silent
//   * an array type with an `operator :=` of its own stays silent:
//     neither call runs it, and `:=` does

expect 31209:8

require daslib/style_lint

struct Item {
    data : array<int>
}

// --- Bad patterns (must fire) ---

def bad_push_from(src : array<uint>) : array<uint> {
    var w : array<uint>                       // STYLE032 — clone via push_from
    w |> push_from(src)
    return <- w
}

def bad_push_clone_from(src : array<Item>) : array<Item> {
    var w : array<Item>                       // STYLE032 — clone-each-element via push_clone_from
    w |> push_clone_from(src)
    return <- w
}

def bad_push_from_no_return(src : array<uint>) : int {
    var w : array<uint>                       // STYLE032 — fires even without a return
    w |> push_from(src)
    w |> push(99u)
    return length(w)
}

// --- Good patterns (must NOT fire) ---

def good_clone_init(src : array<uint>) : array<uint> {
    // Already the suggested form.
    var w := src
    return <- w
}

def good_c_array_source() : array<uint> {
    // Source is a fixed C-array — `var w := cdata` would not yield an array<uint>.
    var cdata = fixed_array(1u, 2u, 3u)
    var w : array<uint>
    w |> push_from(cdata)
    return <- w
}

def good_nonempty_init(src : array<uint>) : array<uint> {
    // Init is non-empty — push_from genuinely appends here.
    var w <- [7u]
    w |> push_from(src)
    return <- w
}

def good_intervening_statement(src : array<uint>) : array<uint> {
    // Decl and the push_from are not adjacent; w is not fresh-empty at push_from.
    var w : array<uint>
    w |> push(0u)
    w |> push_from(src)
    return <- w
}

def good_single_push(src : uint) : array<uint> {
    // A single element push is not a bulk clone.
    var w : array<uint>
    w |> push(src)
    return <- w
}

struct Counter {
    id : int
}

def operator :=(var dst : Counter&; src : Counter) {
    dst.id = src.id + 100
}

struct NamedCounter {
    counter : Counter
}

struct DerivedCounter : Counter {
    name : string
}

def good_copied_past_the_operator(src : array<NamedCounter>) : array<NamedCounter> {
    var w : array<NamedCounter>
    w |> push_from(src)
    return <- w
}

def good_copied_past_an_ancestor_operator(src : array<DerivedCounter>) : array<DerivedCounter> {
    var w : array<DerivedCounter>
    w |> push_from(src)
    return <- w
}

struct Money {
    cents : int
}

def operator :=(var dst : Money&; src : Money | #) {
    dst.cents = src.cents + 100
}

def good_copied_past_a_generic_operator(src : array<Money>) : array<Money> {
    var w : array<Money>
    w |> push_from(src)
    return <- w
}

typedef distinct Ticket = int

def operator :=(var dst : Ticket&; src : Ticket) {
    dst !:= Ticket(*src + 100)
}

def good_copied_past_an_operator_of_a_distinct_type(src : array<Ticket>) : array<Ticket> {
    var w : array<Ticket>
    w |> push_from(src)
    return <- w
}

typedef CounterAndName = tuple<Counter; string>

def good_tuple_holds_an_operator(src : array<CounterAndName>) : array<CounterAndName> {
    var w : array<CounterAndName>
    w |> push_from(src)
    return <- w
}

def good_fixed_array_holds_an_operator(src : array<Counter[2]>) : array<Counter[2]> {
    var w : array<Counter[2]>
    w |> push_from(src)
    return <- w
}

def bad_cloned_by_the_operator(src : array<NamedCounter>) : array<NamedCounter> {
    var w : array<NamedCounter>               // STYLE032 - both forms run the operator
    w |> push_clone_from(src)
    return <- w
}

struct Tagged {
    id : int
}

def operator :=(var dst : tuple<auto(TT); int>&; src : tuple<TT; int>) {
    dst._0 := src._0
    dst._1 = src._1 + 100
}

typedef NameAndId = tuple<string; int>

def good_operator_takes_any_first_element(src : array<NameAndId>) : array<NameAndId> {
    var w : array<NameAndId>
    w |> push_from(src)
    return <- w
}

struct Segment {
    first : Tagged
    second : Tagged
}

def bad_same_part_twice(src : array<Segment>) : array<Segment> {
    var w : array<Segment>                    // STYLE032 - no part has an operator
    w |> push_from(src)
    return <- w
}

struct Flagged {
    id : int
}

def clone(var dst : Flagged&; src : Flagged; deep : bool) {
    dst.id = deep ? src.id : 0
}

def bad_clone_with_a_third_argument(src : array<Flagged>) : array<Flagged> {
    var w : array<Flagged>                    // STYLE032 - := never calls it
    w |> push_from(src)
    return <- w
}

struct Deep {
    id : int
}

def clone(var dst : Deep&; src : Deep; deep : bool = true) {
    dst.id = deep ? src.id + 100 : src.id
}

def good_clone_with_a_default_third_argument(src : array<Deep>) : array<Deep> {
    var w : array<Deep>                       // := runs the clone with deep = true
    w |> push_from(src)
    return <- w
}

struct Row {
    id : int
}

def operator :=(var dst : array<Row>&; src : array<Row>) {
    dst |> resize(length(src) + 1)
}

def good_array_has_an_operator(src : array<Row>) : array<Row> {
    var w : array<Row>                        // push_from runs no operator of the array
    w |> push_from(src)
    return <- w
}

def good_array_has_an_operator_and_clones(src : array<Row>) : array<Row> {
    var w : array<Row>                        // push_clone_from clones each Row
    w |> push_clone_from(src)
    return <- w
}

struct Labelled {
    name : string
}

def keep(src : Labelled#) : Labelled {
    var kept : Labelled
    kept := src
    return <- kept
}

def bad_clone_made_by_the_compiler(src : array<Labelled>) : array<Labelled> {
    var w : array<Labelled>                   // STYLE032 - keep has the clone generated
    w |> push_from(src)
    return <- w
}

def bad_operator_of_another_type(src : array<Tagged>) : array<Tagged> {
    var w : array<Tagged>                     // STYLE032 - the operator takes tuples
    w |> push_from(src)
    return <- w
}

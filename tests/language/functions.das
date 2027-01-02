options gen2
options no_unused_function_arguments = false
require dastest/testing_boost public
require strings

[sideeffects, no_jit]
def unused_index() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        var _unused = arr[10]
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_div(num : int; den : int) : bool {
    var ex = false
    try {
        var _unused = num / den
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_first_character(s : string) : bool {
    var ex = false
    try {
        var _unused = first_character(s)
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def dead_store() : bool {
    let arr <- [1, 2]
    var y = 0
    var ex = false
    try {
        y = arr[10]
        y = 5
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def same_expression() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        var _unused = arr[10] - arr[10]  // nolint:LINT007 -- deliberate: the fold under test
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def folded_operand() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        var _unused = arr[10] * 0
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def dropped_condition() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        if (arr[10] > 0) {
        }
    } recover {
        ex = true
    }
    return ex
}

def at_ten(a : array<int>) : int => a[10]

[sideeffects, no_jit]
def unused_user_call() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        var _unused = at_ten(arr)
    } recover {
        ex = true
    }
    return ex
}

struct Boxed {
    v : int
}

def operator +(a, b : Boxed) : Boxed {
    let arr <- [a.v, b.v]
    return Boxed(v = arr[10])
}

[sideeffects, no_jit]
def unused_user_operator() : bool {
    var ex = false
    try {
        var _unused = Boxed(v = 1) + Boxed(v = 2)
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_mod(num : int; den : int) : bool {
    var ex = false
    try {
        var _unused = num % den
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_string_to_int(s : string) : bool {
    var ex = false
    try {
        var _unused = int(s)
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_invoked_block() : bool {
    let arr <- [1, 2]
    var ex = false
    try {
        let blk = $() : int {
            return arr[10]
        }
        var _unused = invoke(blk)
    } recover {
        ex = true
    }
    return ex
}

[never_inline]
def asserted(x : int) : int {
    assert(x > 0, "not positive")
    return x
}

[never_inline]
def verified(x : int) : int {
    verify(x > 0, "not positive")
    return x
}

[sideeffects, no_jit]
def unused_asserted_call() : bool {
    var ex = false
    try {
        var _unused = asserted(-1)
    } recover {
        ex = true
    }
    return ex
}

[sideeffects, no_jit]
def unused_verified_call() : bool {
    var ex = false
    try {
        var _unused = verified(-1)
    } recover {
        ex = true
    }
    return ex
}

[test(description = "an expression whose value is never used still raises its runtime error - index, division, modulo, conversion, user call, user operator, block invoke, assert and verify - instead of being optimized away")]
def test_unused_may_raise(t : T?) {
    t |> run("unused out of range index still raises") @(t : T?) {
        t |> equal(unused_index(), true)
    }
    t |> run("unused division by zero still raises") @(t : T?) {
        t |> equal(unused_div(7, 0), true)
    }
    t |> run("unused first_character of an empty string still raises") @(t : T?) {
        t |> equal(unused_first_character(""), true)
    }
    t |> run("a dead store whose value raises still raises") @(t : T?) {
        t |> equal(dead_store(), true)
    }
    t |> run("E op E folding keeps the raise") @(t : T?) {
        t |> equal(same_expression(), true)
    }
    t |> run("an operand folded away by x * 0 still raises") @(t : T?) {
        t |> equal(folded_operand(), true)
    }
    t |> run("the condition of an empty if still raises") @(t : T?) {
        t |> equal(dropped_condition(), true)
    }
    t |> run("an unused call to a das function whose body raises still raises") @(t : T?) {
        t |> equal(unused_user_call(), true)
    }
    t |> run("an unused user operator whose body raises still raises") @(t : T?) {
        t |> equal(unused_user_operator(), true)
    }
    t |> run("unused modulo by zero still raises") @(t : T?) {
        t |> equal(unused_mod(7, 0), true)
    }
    t |> run("an unused failing string-to-int conversion still raises") @(t : T?) {
        t |> equal(unused_string_to_int("abc"), true)
    }
    t |> run("an unused invoke of a block whose body raises still raises") @(t : T?) {
        t |> equal(unused_invoked_block(), true)
    }
    t |> run("an unused call to a das function that asserts still raises") @(t : T?) {
        t |> equal(unused_asserted_call(), true)
    }
    t |> run("an unused call to a das function that verifies still raises") @(t : T?) {
        t |> equal(unused_verified_call(), true)
    }
}

// mixed positional + a trailing default; used for the flagship bare
// form
def three(a : int; hint : string; extra : int = 7) : string => "{a}/{hint}/{extra}"

// four positional floats + a named hint -- the tool_slider(...) shape
def slider4(name : string; val, lo, hi : float; hint : string) : string =>
    "{name}:{hint}:{int(val)}:{int(lo)}:{int(hi)}"

// overload set disambiguated by the named argument's name + type
def over(a : int; kind : string) : string => "{a}:S:{kind}"
def over(a : int; count : int) : string => "{a}:I:{count}"

// generic first argument + a named argument
def gen_named(a; hint : string) : string => "{a}:{hint}"

// a named call INSIDE a generic body: the body is cloned on
// instantiation before the named call demotes - the clone must carry
// the positional in nonNamedArguments, else matching fails "can't
// skip hint"
def in_generic(g) : string => three(g, hint = "gen")

// mutable-ref param: lets clone (:=) be observed vs by-ref (= / <-).
// _tag is a leading positional so the array can be bound as a named
// arg.
def drain(_tag : int; var a : array<int>) { a |> clear() }

// piped block as the trailing positional, with a named option after
// it
def section(_tag : int; body : block<() : int>; open : bool = false) : int =>
    invoke(body) + (open ? 1000 : 0)

// method-style (dot) call target
struct Widget { id : int }
def render(self : Widget; title : string; depth : int = 0) : string => "W{self.id}:{title}:{depth}"

// a name that is BOTH a struct and a function (struct construction
// must win)
struct SameName { p : int }
def SameName(p : int; q : int) : string => "fn:{p}:{q}"

// a class method is a struct field, unreachable by bare name, so a
// call to it goes through the member-call path, which must keep a
// middle positional after self beside a named/defaulted arg
class Gadget {
    id : int
    def paint(title : string; depth : int = 0) : string => "G{id}:{title}:{depth}"
    // calls its own method with implicit self
    def repaint(title : string) : string => paint(title, depth = 5)
}

[test(description = "a bracket-less call mixes positional and named arguments, several named ones in parameter order, after four positionals")]
def test_bare_mixed(t : T?) {
    t |> equal(three(1, hint = "bare"), "1/bare/7")
    t |> equal(three(2, hint = "multi", extra = 9), "2/multi/9")
    t |> equal(slider4("radius", 5.0, 0.1, 50.0, hint = "scatter"), "radius:scatter:5:0:50")
}

[test(description = "the bracketed [name = value] named-argument form still binds")]
def test_bracketed_still_works(t : T?) {
    t |> equal(three(3, [hint = "brk"]), "3/brk/7")
    t |> equal(three(4, [hint = "brk", extra = 5]), "4/brk/5")
}

[test(description = "a named argument binds by reference with =, clones with := and moves with <-")]
def test_named_move_clone(t : T?) {
    var s1 <- [1, 2, 3]
    drain(0, a = s1)
    t |> equal(length(s1), 0)
    var s2 <- [1, 2, 3]
    drain(0, a := s2)
    t |> equal(length(s2), 3)
    var s3 <- [1, 2, 3]
    drain(0, a <- s3)
    t |> equal(length(s3), 0)
}

struct Envelope {
    text : string
}

def read_envelope(number : int; envelope : Envelope) : string => "{number} {envelope.text}"

def seal_envelope(var envelope : Envelope) : string {
    envelope.text = "sealed"
    return clone_string(envelope.text)
}

def address_envelope(var envelope : Envelope?) : string {
    envelope.text = "addressed"
    return clone_string(envelope.text)
}

def read_text(text : string) : string => "text {text}"

def read_constant(number : int ==const) : string => "constant {number}"

def read_through_block(envelope : Envelope; blk : block<(text : string) : string>) : string =>
    invoke(blk, envelope.text)

def read_temporary(envelope : Envelope#; text : string#) : array<string> {
    return <- [
        read_envelope(1, [envelope := envelope]),
        read_envelope([number = 2, envelope := envelope]),
        read_text([text := text]),
        seal_envelope([envelope := envelope]),
        read_through_block([envelope := envelope]) $(inner) => "block {inner}"
    ]
}

[test(description = "a named argument with := takes the type of the clone: the source can be temporary, or constant for a var parameter, and a pointer stays a pointer to writable memory")]
def test_named_argument_clones_its_source(t : T?) {
    let envelope = Envelope(text = "letter")
    t |> equal(seal_envelope([envelope := envelope]), "sealed", "a constant source")
    t |> equal(envelope.text, "letter", "the source stays")
    var number = 7
    t |> equal(read_constant([number := number]), "constant 7", "a number, as from a function")
    number++
    var posted = new Envelope(text = "letter")
    t |> equal(address_envelope([envelope := posted]), "addressed", "a pointer")
    t |> equal(posted.text, "addressed", "the clone of a pointer is the same pointer")
    unsafe {
        delete posted
    }
    let expected = ["1 letter", "2 letter", "text note", "sealed", "block letter"]
    unsafe {
        let read <- read_temporary(reinterpret<Envelope#>(envelope), reinterpret<string#>("note"))
        t |> equal(length(read), length(expected))
        for (text, wanted in read, expected) {
            t |> equal(text, wanted, "a temporary source")
        }
    }
    t |> equal(envelope.text, "letter", "the temporary source stays")
}

[test(description = "the named argument's name and type pick between overloads")]
def test_overload_by_named(t : T?) {
    t |> equal(over(1, kind = "hi"), "1:S:hi")
    t |> equal(over(1, count = 9), "1:I:9")
}

struct Parcel : Envelope {
    weight : int
}

def over_slot(_x : int; _item : Envelope) : string => "constant"
def over_slot(_x : int; var _item : Envelope) : string => "writable"
def over_slot(_x : int; _item : Envelope?) : string => "base"
def over_slot(_x : int; _item : Parcel?) : string => "derived"

[test(description = "between overloads that all take a named argument the call picks the one a call without names picks, by constness and by the exact type; := gives a writable value")]
def test_named_argument_ranks_the_overloads(t : T?) {
    let constant = Envelope(text = "one")
    var writable = Envelope(text = "two")
    t |> equal(over_slot(1, [_item = constant]), "constant")
    t |> equal(over_slot(1, [_item = writable]), "writable")
    t |> equal(over_slot([_x = 1, _item = writable]), "writable", "every argument named")
    t |> equal(over_slot(1, [_item := constant]), "writable")
    var parcel = new Parcel(weight = 3)
    t |> equal(over_slot(1, [_item = parcel]), "derived")
    unsafe { delete parcel }
}

def over_piped(_x : int; _item : Envelope; _extra : int = 1; _blk : block<() : int>) : string =>
    "constant"

def over_piped(_x : int; var _item : Envelope; _extra : int = 1; _blk : block<() : int>) : string =>
    "writable"

[test(description = "a named argument picks between overloads of a call whose piped block lands across a default")]
def test_named_argument_ranks_the_overloads_of_a_piped_call(t : T?) {
    let constant = Envelope(text = "one")
    var writable = Envelope(text = "two")
    let from_constant = over_piped(1, [_item = constant]) $ {
        return 1
    }
    t |> equal(from_constant, "constant")
    let from_writable = over_piped(1, [_item = writable]) $ {
        return 1
    }
    t |> equal(from_writable, "writable")
}

def over_generic(_x : int) : string => "function"
def over_generic(_x : int[2]) : string => "function of an array"
def over_generic(_x : auto(TT)) : string => "generic"
def over_generic(_x : auto(TT)[2]) : string => "generic of an array"

[test(description = "a function wins over every generic that matches the same named arguments, as it does in a call without names")]
def test_function_beats_generic_in_a_named_call(t : T?) {
    let pair : int[2]
    t |> equal(over_generic([_x = 1]), "function")
    t |> equal(over_generic([_x = pair]), "function of an array", "two generics match")
    t |> equal(over_generic(pair), "function of an array")
    t |> equal(over_generic([_x = 1.0]), "generic")
    t |> equal(late_or_generic([_x = 1, _z = 5]), "function", "the function names a later typedef")
}

def late_or_generic(_x : auto; _y : int = 1; _z : int = 2) : string => "generic"
def late_or_generic(_x : LateNamedInt; _z : int) : string => "function"

typedef LateNamedInt = int

[test(description = "a generic function takes a named argument beside its inferred positional for each instantiation")]
def test_generic_named(t : T?) {
    t |> equal(gen_named(42, hint = "g"), "42:g")
    t |> equal(gen_named("hey", hint = "s"), "hey:s")
}

[test(description = "a piped block fills the block slot of a named call, with a named option before it or defaulted")]
def test_piped_block_named(t : T?) {
    let r = section(5, open = true) {
        return 42
    }
    t |> equal(r, 1042)
    let r2 = section(6) {
        return 8
    }
    t |> equal(r2, 8)
}

[test(description = "a dot method call on a free function takes a positional and a named argument")]
def test_method_bare(t : T?) {
    let w = Widget(id = 7)
    t |> equal(w.render("hdr", depth = 2), "W7:hdr:2")
}

[test(description = "the -> method-call form takes named arguments, bare or bracketed, like the dot form")]
def test_method_arrow(t : T?) {
    let w = Widget(id = 7)
    t |> equal(w->render("hdr", depth = 2), "W7:hdr:2")
    t |> equal(w->render([title = "brk", depth = 3]), "W7:brk:3")
}

[test(description = "a method call with only named arguments after self resolves through both . and ->")]
def test_method_all_named(t : T?) {
    let w = Widget(id = 7)
    t |> equal(w.render(title = "hi"), "W7:hi:0")
    t |> equal(w->render(title = "hi"), "W7:hi:0")
    t |> equal(w.render(title = "yo", depth = 3), "W7:yo:3")
    t |> equal(w->render(title = "yo", depth = 3), "W7:yo:3")
}

[test(description = "a call with only named arguments resolves as a function call and still picks the overload by name and type")]
def test_all_named(t : T?) {
    t |> equal(three(a = 1, hint = "an"), "1/an/7")
    t |> equal(three(a = 2, hint = "an", extra = 9), "2/an/9")
    t |> equal(over(a = 5, kind = "z"), "5:S:z")
}

[test(description = "an all-named call on a name that is both a struct and a function constructs the struct")]
def test_struct_beats_function(t : T?) {
    let s = SameName(p = 7)
    t |> equal(s.p, 7)
}

[test(description = "a genuine class method keeps a middle positional after self beside a named argument, including an implicit-self call")]
def test_class_method_bare(t : T?) {
    var g = new Gadget(id = 3)
    t |> equal(g.paint("hdr", depth = 2), "G3:hdr:2")
    t |> equal(g.repaint("hi"), "G3:hi:5")
    unsafe { delete g }
}

[test(description = "-> on a genuine class method keeps a middle positional beside a named argument")]
def test_class_method_arrow(t : T?) {
    var g = new Gadget(id = 3)
    t |> equal(g->paint("hdr", depth = 2), "G3:hdr:2")
    unsafe { delete g }
}

[test(description = "a genuine class method called with only named arguments resolves through both . and ->")]
def test_class_method_all_named(t : T?) {
    var g = new Gadget(id = 3)
    t |> equal(g.paint(title = "hi"), "G3:hi:0")
    t |> equal(g->paint(title = "hi"), "G3:hi:0")
    unsafe { delete g }
}

[test(description = "a named call inside a generic body keeps its positional argument when the body is cloned for instantiation")]
def test_named_call_in_generic(t : T?) {
    t |> equal(in_generic(1), "1/gen/7")
}

def add(a, b : int) : int => a + b

def public greet(name : string) : string => "hello, {name}"

def private secret(x : int) : int => x * 7

def make_arr() : array<int> => <- [1, 2, 3]

[generic]
def dbl(x : auto(T)) : auto(T) => x + x

def no_ret(x : int) => x + 1

def next_line(x : int) : int =>
    x * 3

// `tag` carries a field annotation right after an arrow-bodied
// method: the lexer must not read the '@' as a trailing-block pipe
class ArrowWidget {
    w : int
    h : int
    def area() : int => w * h
    @do_not_delete tag : int
    def perimeter() : int => 2 * (w + h)
    def scaled(k : int) : int => area() * k
    def static unit() : int => 1
}

struct Vec2 {
    x : int
    y : int
    def dot(o : Vec2) : int => x * o.x + y * o.y
    def cloned() : Vec2 => <- Vec2(x = x, y = y)
}

[test(description = "def name(args) : T => expr and => <- expr parse as function bodies with visibility prefixes, generics, no return type, a body on the next line, and on class and struct methods")]
def test_function_arrow_body(t : T?) {
    t |> run("basic value arrow") @(t : T?) {
        t |> equal(add(2, 3), 5)
        t |> equal(add(-1, 1), 0)
    }
    t |> run("public visibility prefix") @(t : T?) {
        t |> equal(greet("world"), "hello, world")
    }
    t |> run("private visibility prefix") @(t : T?) {
        t |> equal(secret(3), 21)
    }
    t |> run("move-arrow returning array") @(t : T?) {
        let xs <- make_arr()
        t |> equal(length(xs), 3)
        t |> equal(xs[0], 1)
        t |> equal(xs[2], 3)
    }
    t |> run("generic with [generic] annotation") @(t : T?) {
        t |> equal(dbl(5), 10)
        t |> equal(dbl(2.5), 5.0)
    }
    t |> run("no explicit return type") @(t : T?) {
        t |> equal(no_ret(10), 11)
    }
    t |> run("body on the line after '=>'") @(t : T?) {
        t |> equal(next_line(2), 6)
    }
    t |> run("class method arrow bodies") @(t : T?) {
        var wp = new ArrowWidget(w = 3, h = 4)
        t |> equal(wp->area(), 12)
        t |> equal(wp->perimeter(), 14)
        t |> equal(wp->scaled(2), 24)
        t |> equal(ArrowWidget`unit(), 1)
        unsafe { delete wp; }
    }
    t |> run("struct method arrow bodies") @(t : T?) {
        var a = Vec2(x = 1, y = 2)
        var b = Vec2(x = 3, y = 4)
        t |> equal(a.dot(b), 11)
        let c <- a.cloned()
        t |> equal(c.x, 1)
        t |> equal(c.y, 2)
    }
}

typedef FaFn = function<(a, b : int) : int>

def fa_add(a, b : int) : int => a + b

def fa_mul(a, b : int) : int => a * b

struct FaSlot {
    handle : uint64
}

def fa_handle_of(f : FaFn) : uint64 => intptr(f)

def fa_inline_handle : uint64 => unsafe(reinterpret<uint64>(@@fa_add))

[test(description = "a function pointer invokes, compares to itself and null, and its uint64 handle is the same non-null value in every store position and casts back to a callable, while invoking a null one panics")]
def test_func_addr(t : T?) {
    t |> run("function pointer invoke") @(t : T?) {
        let fn = @@fa_add
        let val = invoke(fn, 1, 2)
        t |> equal(val, 3)
    }
    t |> run("function pointer comparison") @(t : T?) {
        let fn = @@fa_add
        t |> equal(fn != null, true)
        t |> equal(fn == @@fa_add, true)
        t |> equal(fn == null, false)
        t |> equal(fn != @@fa_add, false)
    }
    t |> run("null function pointer") @(t : T?) {
        let qq : function
        t |> equal(qq == null, true)
    }
    t |> run("a function address is a non-null uint64 handle in every store position") @(t : T?) {
        // not its own baseline - the direct spelling is what this block tests
        let handle_via_param = fa_handle_of(@@fa_add)
        t |> success(handle_via_param != 0ul, "the handle through a parameter is not null")
        unsafe {
            var assigned : uint64
            assigned = reinterpret<uint64>(@@fa_add)   // nolint:STYLE011 - the split IS the case under test: a store into a live local, not an initializer
            let declared = reinterpret<uint64>(@@fa_add)
            var fixarr : uint64[2]
            fixarr[1] = reinterpret<uint64>(@@fa_add)
            var slot : FaSlot
            slot.handle = reinterpret<uint64>(@@fa_add)
            let literal = FaSlot(handle = reinterpret<uint64>(@@fa_add))
            let arith = 0ul + reinterpret<uint64>(@@fa_add)
            let as_ptr = reinterpret<void?>(@@fa_add)
            t |> equal(assigned, handle_via_param, "assignment to a local")
            t |> equal(declared, handle_via_param, "declaration with initializer")
            t |> equal(fixarr[1], handle_via_param, "fixed-array element store")
            t |> equal(slot.handle, handle_via_param, "struct field assignment")
            t |> equal(literal.handle, handle_via_param, "struct literal field")
            t |> equal(arith, handle_via_param, "arithmetic operand")
            t |> equal(intptr(as_ptr), handle_via_param, "cast to void?")
            t |> equal(reinterpret<int64>(@@fa_add), int64(handle_via_param), "cast to int64")
            t |> equal(invoke(reinterpret<FaFn>(as_ptr), 20, 22), 42,
                       "a void? handle casts back to a callable")
        }
        t |> equal(fa_inline_handle(), handle_via_param, "the direct spelling inside a return")
    }
    t |> run("distinct functions get distinct handles") @(t : T?) {
        t |> success(fa_handle_of(@@fa_add) != fa_handle_of(@@fa_mul),
            "two functions do not share a handle")
    }
    t |> run("a uint64 handle casts back to a callable") @(t : T?) {
        unsafe {
            let h = reinterpret<uint64>(@@fa_add)
            t |> equal(invoke(reinterpret<FaFn>(h), 20, 22), 42)
        }
    }
    t |> run("invoke null function panics") @(t : T?) {
        var failed = false
        try {
            let fn2 : function<(a, b : int) : int>
            invoke(fn2, 1, 2)
        } recover {
            failed = true
        }
        t |> equal(failed, true)
    }
}

// a [nodiscard] result consumed by string interpolation is USED: the
// string builder formats it
[nodiscard]
def answer : int => 42

[test(description = "a [nodiscard] result formatted by string interpolation counts as used, in a call argument and in a let initializer")]
def test_nodiscard_in_interpolation(t : T?) {
    to_log(LOG_INFO, "nodiscard in interpolation: {answer()}\n")
    let s = "value is {answer()}"
    t |> equal(s, "value is 42")
}

[test(description = "a [nodiscard] result bound to a let, used as an operand or as the right side of a compound assignment compiles and carries its value")]
def test_nodiscard_consumed_forms(t : T?) {
    let x = answer()
    t |> equal(x, 42)
    t |> equal(answer() + 0, 42)
    var total = 1
    total += answer()
    total -= answer()
    total *= answer()
    t |> equal(total, 42)
}

[test(description = "a piped block that reaches its parameter only across a default waits for an overload whose block type names a later typedef, and does not land on the overload that takes any block")]
def test_piped_block_ahead_of_unresolved_signature(t : T?) {
    let picked = piped_late_pick(1) $(v : int) {
        return v
    }
    t |> equal(picked, 1)
}

def piped_late_pick(_a : int; _b : float = 1.0; _blk : PipedLateBlock) : int => 1

def piped_late_pick(_a : int; _b : float = 1.0; _blk : auto) : int => 2

typedef PipedLateBlock = block<(v : int) : int>

[test(description = "a call with named arguments waits for an overload whose signature names a later typedef, and its piped block does not land across a default on another overload")]
def test_named_call_ahead_of_unresolved_signature(t : T?) {
    let across_a_default = named_late_pick([_a = 1]) $(v : int) {
        return v
    }
    t |> equal(across_a_default, 1)
}

def named_late_pick(_a : int; _b : float = 1.0; _blk : NamedLateBlock) : int => 1

def named_late_pick(_a : int; _b : int = 2; _blk : auto) : int => 2

typedef NamedLateBlock = block<(v : int) : int>

struct TypedOverVoidTarget {
    x : int
}

def typed_or_void_pointer(_p : TypedOverVoidTarget?) : string => "typed"

def typed_or_void_pointer(_p : void?) : string => "void"

[test(description = "between an overload on a typed pointer and one on void?, a typed pointer argument picks the typed one and a void? or null argument the void? one")]
def test_typed_pointer_overload_beats_void_pointer(t : T?) {
    var q = new TypedOverVoidTarget(x = 1)
    t |> equal(typed_or_void_pointer(q), "typed")
    var v : void? = q
    t |> equal(typed_or_void_pointer(v), "void")
    t |> equal(typed_or_void_pointer(null), "void")
    unsafe {
        delete q
    }
}

def typed_or_void_piped(_p : TypedOverVoidTarget?; _tag : int = 1; _blk : block) : string => "typed"

def typed_or_void_piped(_p : void?; _tag : int = 1; _blk : block) : string => "void"

[test(description = "a typed pointer picks the overload on it, not the one on void?, in a call whose piped block lands across a default, with and without the name of the argument")]
def test_typed_pointer_overload_of_a_piped_call(t : T?) {
    var q = new TypedOverVoidTarget(x = 1)
    let by_position = typed_or_void_piped(q) $ {
        pass
    }
    t |> equal(by_position, "typed")
    let by_name = typed_or_void_piped([_p = q]) $ {
        pass
    }
    t |> equal(by_name, "typed")
    unsafe {
        delete q
    }
}

def typed_or_void_generic(_p : TypedOverVoidTarget?; _tag : auto) : string => "typed"

def typed_or_void_generic(_p : void?; _tag : auto) : string => "void"

[test(description = "between two generics that differ on a typed pointer and void?, a typed pointer argument picks the typed one and a void? or null argument the void? one")]
def test_typed_pointer_generic_beats_void_pointer(t : T?) {
    var q = new TypedOverVoidTarget(x = 1)
    t |> equal(typed_or_void_generic(q, 1), "typed")
    var v : void? = q
    t |> equal(typed_or_void_generic(v, 1), "void")
    t |> equal(typed_or_void_generic(null, 1), "void")
    unsafe {
        delete q
    }
}

def only_null_result() => null

var nested_typed_returns_seen = 0

def null_result_beside_a_nested_typed_return(q : TypedOverVoidTarget?) {
    let inner = $ {
        return q
    }
    if (invoke(inner) != null) {
        nested_typed_returns_seen++
    }
    return null
}

[test(description = "a ternary with a void? value first and a typed pointer second stays void?, and with null first it takes the typed pointer's type")]
def test_ternary_type_follows_its_first_branch_unless_it_is_null(t : T?) {
    var q = new TypedOverVoidTarget(x = 1)
    let v : void? = q
    let yes = q != null
    t |> equal(typed_or_void_pointer(yes ? v : q), "void")
    t |> equal(typed_or_void_pointer(yes ? null : q), "typed")
    t |> equal(typed_or_void_pointer(yes ? q : v), "typed")
    unsafe {
        delete q
    }
}

[test(description = "a function whose only returns are null has a void? result, and a typed return inside a nested block does not change that")]
def test_null_only_returns_stay_void(t : T?) {
    var q = new TypedOverVoidTarget(x = 1)
    t |> equal(typed_or_void_pointer(only_null_result()), "void")
    t |> equal(typed_or_void_pointer(null_result_beside_a_nested_typed_return(q)), "void")
    t |> equal(nested_typed_returns_seen, 1)
    unsafe {
        delete q
    }
}

def private add_one_by_value(x : int) : int => x + 1

[test(description = "invoking the address of a function that takes an int by value passes the value of a local, not its address")]
def test_invoke_function_address_by_value_argument(t : T?) {
    let values <- [1, 2, 3]
    let n = length(values)
    t |> equal(invoke(@@add_one_by_value, n), 4)
}

[unsafe_operation]
def unsafe_reset(var x : int&) {
    x = 0
}

class UnsafeMethodHolder {
    [unsafe_operation]
    def reset(var x : int&) {
        x = 1
    }
    def reset_and_lock(var x : int&) {
        unsafe(reset(x))
        unsafe {
            reset(x)
            lock(x)
            x += 10
        }
    }
    [unsafe_operation]
    def sealed lock(var x : int &) {
        x = 2
    }
    [unsafe_operation]
    def scaled(x : int; scale : int = 2) : int => x * scale
    def scaled_by_four(x : int) : int => unsafe(scaled([x = x, scale = 4]))
    [unsafe_operation]
    def scaled_block(tag : int; scale : int = 2; blk : block<() : int>) : int =>
        tag + scale * invoke(blk)
}

class QuietMethodHolder : UnsafeMethodHolder {
    def override reset(var x : int&) {
        x = 3
    }
}

class LoudMethodHolder : QuietMethodHolder {
    [unsafe_operation]
    def override reset(var x : int&) {
        unsafe(super.reset(x))
        x += 20
    }
}

[test(description = "`@@` of an [unsafe_operation] function compiles inside `unsafe(...)` and inside an `unsafe` block, and calls it; a class whose method has the mark builds its method table without one")]
def test_address_of_unsafe_function(t : T?) {
    var a = 5
    let reset_address = unsafe(@@unsafe_reset)
    invoke(reset_address, a)
    t |> equal(a, 0)
    a = 5
    var b = 6
    unsafe {
        let in_block = @@unsafe_reset
        invoke(in_block, a)
        unsafe_reset(b)
    }
    t |> equal(a, 0)
    t |> equal(b, 0)
    var holder = new UnsafeMethodHolder()
    unsafe(holder->reset(a))
    t |> equal(a, 1)
    unsafe {
        delete holder
    }
}

[test(description = "a call of a class method marked [unsafe_operation] compiles inside `unsafe(...)` and inside an `unsafe` block: through the object, from another method, of a sealed method, of an override that does not repeat the mark, through its own class and through the base, and of that override through `super`; an override may repeat the mark; the method read as a value compiles inside `unsafe(...)`, and so does a call with named arguments, with a piped block too")]
def test_call_of_unsafe_method(t : T?) {
    var a = 5
    var holder = new UnsafeMethodHolder()
    holder->reset_and_lock(a)
    t |> equal(a, 12)
    unsafe(holder->lock(a))
    t |> equal(a, 2)
    var quiet = new QuietMethodHolder()
    unsafe(quiet->reset(a))
    t |> equal(a, 3)
    a = 0
    var base : UnsafeMethodHolder? = quiet
    unsafe(base->reset(a))
    t |> equal(a, 3)
    var loud = new LoudMethodHolder()
    unsafe(loud->reset(a))
    t |> equal(a, 23)
    let reset_value = unsafe(holder.reset)
    invoke(reset_value, *holder, a)
    t |> equal(a, 1)
    invoke(unsafe(loud.reset), *loud, a)
    t |> equal(a, 23)
    t |> equal(unsafe(holder->scaled([x = 3, scale = 5])), 15)
    t |> equal(holder->scaled_by_four(3), 12)
    let piped = unsafe(holder->scaled_block(1, scale = 3) $ {
        return 4
    })
    t |> equal(piped, 13)
    unsafe {
        delete holder
        delete quiet
        delete loud
    }
}

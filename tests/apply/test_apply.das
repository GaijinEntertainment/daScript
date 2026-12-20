options gen2

require daslib/apply
require dastest/testing_boost public

variant FooBar {
    foo : int
    bar : string
}

[test(description = "apply over a variant visits only the active arm with its field name and value")]
def test_apply_variant(t : T?) {
    t |> run("contents") @(t : T?) {
        apply(FooBar(foo = 1)) $(name, field) {
            if (name != "foo") {
                t->fatal("unknown field")
            }
            static_if (typeinfo stripped_typename(field) == "int") {
                t |> equal(field, 1)
            } else {
                t->fatal("we got unsupported field here")
            }
        }
        apply(FooBar(bar = "hello")) $(name, field) {
            if (name != "bar") {
                t->fatal("unknown field")
            }
            static_if (typeinfo stripped_typename(field) == "string") {
                t |> equal(field, "hello")
            } else {
                t->fatal("we got unsupported field here")
            }
        }
    }
}

struct Foo {
    a : int
    b : string
}

[test(description = "apply over a struct visits every field by name and can assign through the field reference")]
def test_apply_struct(t : T?) {
    t |> run("contents") @(t : T?) {
        var foo = Foo(a = 1, b = "hello")
        apply(foo) $(name, field) {
            if (name != "a" && name != "b") {
                t->fatal("unknown field")
            }
            static_if (typeinfo stripped_typename(field) == "int") {
                t |> equal(field, 1)
            } static_elif (typeinfo stripped_typename(field) == "string") {
                t |> equal(field, "hello")
            }
        }
    }
    t |> run("assign") @(t : T?) {
        var foo = Foo(a = 1, b = "hello")
        apply(foo) $(name, field) {
            static_if (typeinfo stripped_typename(field) == "int") {
                field = 13
            } static_elif (typeinfo stripped_typename(field) == "string") {
                field = "13"
            }
        }
        apply(foo) $(name, field) {
            t |> equal("{field}", "13")
        }
    }
}

[test(description = "apply over a tuple visits fields named _0, _1 and can assign through them")]
def test_apply_tuple(t : T?) {
    t |> run("contents") @(t : T?) {
        var foo = (1, "hello")
        apply(foo) $(name, field) {
            if (name != "_0" && name != "_1") {
                t->fatal("unknown field")
            }
            static_if (typeinfo stripped_typename(field) == "int") {
                t |> equal(field, 1)
            } static_elif (typeinfo stripped_typename(field) == "string") {
                t |> equal(field, "hello")
            }
        }
    }
    t |> run("assign") @(t : T?) {
        var foo = (1, "hello")
        apply(foo) $(name, field) {
            static_if (typeinfo stripped_typename(field) == "int") {
                field = 13
            } static_elif (typeinfo stripped_typename(field) == "string") {
                field = "13"
            }
        }
        apply(foo) $(name, field) {
            t |> equal("{field}", "13")
        }
    }
}

[test(description = "apply over a named tuple hands each field its declared name")]
def test_apply_named_tuple(t : T?) {
    var foo = (a = 1, b = "hello")
    apply(foo) $(name, field) {
        static_if (name == "a") {
            t |> equal(field, 1)
        } static_elif (name == "b") {
            t |> equal(field, "hello")
        } else {
            t->fatal("unknown field")
        }
    }
}

[test(description = "apply_imm over a const struct visits every field by name and value")]
def test_apply_imm_struct(t : T?) {
    t |> run("contents") @(t : T?) {
        let foo = Foo(a = 1, b = "hello")
        apply_imm(foo) $(name, field) {
            if (name != "a" && name != "b") {
                t->fatal("unknown field")
            }
            static_if (typeinfo stripped_typename(field) == "int") {
                t |> equal(field, 1)
            } static_elif (typeinfo stripped_typename(field) == "string") {
                t |> equal(field, "hello")
            }
        }
    }
    t |> run("assign") @(t : T?) {
        var foo = Foo(a = 1, b = "hello")
        apply_imm(foo) $(name, field) {
            static_if (typeinfo stripped_typename(field) == "int") {
                field = 13
            } static_elif (typeinfo stripped_typename(field) == "string") {
                field = "13"
            }
        }
        apply_imm(foo) $(name, field) {
            t |> equal("{field}", "13")
        }
    }
}

struct FooAnn {
    @min = 0 @max = 3 a : int = 1
    b : string
}

[test(description = "apply_imm passes each field's annotations to a block that asks for them")]
def test_apply_imm_annotations(t : T?) {
    let foo = FooAnn(a = 2, b = "hi")
    apply_imm(foo) $(name; field; annotations) {
        static_if (name == "a") {
            t |> equal(field, 2)
            t |> equal(length(annotations), 2)
            for (ann in annotations) {
                if (ann.name == "min" && ann.data is tInt) {
                    t |> equal(ann.data as tInt, 0)
                } elif (ann.name == "max" && ann.data is tInt) {
                    t |> equal(ann.data as tInt, 3)
                }
            }
        } else {
            t |> equal(field, "hi")
            t |> equal(length(annotations), 0)
        }
    }
}

struct Foos {
    a : int
    b : float
}

tuple Foot {
    a : int
    b : float
}

variant Foov {
    a : int
    b : float
}

[test(description = "a static_if on the field name selects per-field code at compile time inside apply")]
def test_static_assert_on_name(_t : T?) {
    var f = Foos(a = 1, b = 2.0)
    apply(f) $(name, value) {
        static_if (name == "a") {
            assert(value == 1)
        } else {
            assert(value == 2.0)
        }
    }
    var g  = tuple(1, 2.0)
    apply(g) $(name, value) {
        static_if (name == "_0") {
            assert(value == 1)
        } else {
            assert(value == 2.0)
        }
    }
    var gg = Foot(a = 1, b = 2.0)
    apply(gg) $(name, value) {
        static_if (name == "a") {
            assert(value == 1)
        } else {
            assert(value == 2.0)
        }
    }
    var h = Foov(a = 1)
    apply(h) $(name, value) {
        static_if (name == "a") {
            assert(value == 1)
        } else {
            assert(value == 0.0)
        }
    }
    var h2 = Foov(b = 2.0)
    apply(h2) $(name, value) {
        static_if (name == "b") {
            assert(value == 2.0)
        } else {
            assert(value == 0)
        }
    }
}

// ===== Regular (non-workhorse) field types: nested struct + array =====

struct Inner {
    v : int
}

struct RegStruct {
    inner : Inner
    nums  : array<int>
    tag   : int
}

[test(description = "apply over a struct with nested struct and array fields reads every field of every type")]
def test_apply_regular_struct_read(t : T?) {
    var rs <- RegStruct(inner = Inner(v = 7), tag = 3, nums <- [10, 20])
    var seen = 0
    apply(rs) $(name : string; field) {
        static_if (typeinfo stripped_typename(field) == "Inner") {
            t |> equal(field.v, 7)
            seen++
        } static_elif (typeinfo is_array(field)) {
            t |> equal(length(field), 2)
            seen++
        } static_elif (typeinfo stripped_typename(field) == "int") {
            t |> equal(field, 3)
            seen++
        }
    }
    t |> equal(seen, 3)
}

[test(description = "apply with a var field writes through to nested struct fields of the source")]
def test_apply_regular_struct_mutate(t : T?) {
    var rs : RegStruct
    apply(rs) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "Inner") {
            field.v = 99
        } static_elif (typeinfo is_array(field)) {
            field |> push(5)
        } static_elif (typeinfo stripped_typename(field) == "int") {
            field = 42
        }
    }
    t |> equal(rs.inner.v, 99)   // nested-struct field mutation propagates
    t |> equal(length(rs.nums), 1)
    t |> equal(rs.tag, 42)
}

[test(description = "apply over a tuple of a struct and an int reads and mutates both elements")]
def test_apply_regular_tuple(t : T?) {
    var tu : tuple<Inner; int>
    tu._0 = Inner(v = 8)
    tu._1 = 5
    apply(tu) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "Inner") {
            field.v = 80
        } static_elif (typeinfo stripped_typename(field) == "int") {
            field = 50
        }
    }
    t |> equal(tu._0.v, 80)
    t |> equal(tu._1, 50)
}

variant RegVar {
    sm : Inner
    n  : int
}

[test(description = "apply over a variant with a struct arm mutates the active arm in place")]
def test_apply_regular_variant(t : T?) {
    var rv = RegVar(sm = Inner(v = 11))
    apply(rv) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "Inner") {
            field.v = 110
        }
    }
    t |> equal(unsafe(rv.sm).v, 110)   // active-arm struct mutation propagates
}

// ===== const self (read-only) =====

[test(description = "apply over a const struct reads its fields without needing a mutable source")]
def test_apply_const_self(t : T?) {
    let cs = Foo(a = 5, b = "world")
    var seen = 0
    apply(cs) $(name : string; field) {
        static_if (typeinfo stripped_typename(field) == "int") {
            t |> equal(field, 5)
            seen++
        } static_elif (typeinfo stripped_typename(field) == "string") {
            t |> equal(field, "world")
            seen++
        }
    }
    t |> equal(seen, 2)
    // mutating a const-self field does not compile (field binds as `let &`) — by design.
}

// ===== variant: mutation through the active arm =====

[test(description = "apply over a variant assigns a new value to the active arm")]
def test_apply_variant_mutate(t : T?) {
    var v = FooBar(foo = 1)
    apply(v) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "int") {
            field = 42
        }
    }
    t |> equal(unsafe(v.foo), 42)
    var v2 = FooBar(bar = "hi")
    apply(v2) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "string") {
            field = "bye"
        }
    }
    t |> equal(unsafe(v2.bar), "bye")
}

// ===== annotations (struct, 3-arg block) =====

[test(description = "apply passes each struct field's annotations, with the declared count, to the block")]
def test_apply_struct_annotations(t : T?) {
    let foo = FooAnn(a = 2, b = "hi")
    apply(foo) $(name : string; field; annotations) {
        static_if (name == "a") {
            t |> equal(length(annotations), 2)
            for (ann in annotations) {
                if (ann.name == "min" && ann.data is tInt) {
                    t |> equal(ann.data as tInt, 0)
                } elif (ann.name == "max" && ann.data is tInt) {
                    t |> equal(ann.data as tInt, 3)
                }
            }
        } else {
            t |> equal(length(annotations), 0)
        }
    }
}

[test(description = "apply takes the annotations argument with its type written out")]
def test_apply_typed_annotations(t : T?) {
    let foo = FooAnn(a = 2, b = "hi")
    var counts : array<int>
    apply(foo) $(name, field; annotations : array<tuple<name : string; data : RttiValue>>) {
        counts |> push(length(annotations))
    }
    t |> equal(counts, [2, 0])
}

struct WideAnn {
    @wide = 4102444800l @huge = 18446744073709551615ul @offset = 0xD0 a : int
}

[test(description = "apply delivers every annotation of a field that carries many")]
def test_apply_wide_annotations(t : T?) {
    // 64-bit and unsigned values keep their type and value
    let foo = WideAnn()
    var seen = 0
    apply(foo) $(name : string; field; annotations) {
        for (ann in annotations) {
            if (ann.name == "wide") {
                t |> success(ann.data is tInt64)
                t |> equal(ann.data as tInt64, 4102444800l)
            } elif (ann.name == "huge") {
                t |> success(ann.data is tUInt64)
                t |> equal(ann.data as tUInt64, 18446744073709551615ul)
            } elif (ann.name == "offset") {
                t |> success(ann.data is tUInt64)
                t |> equal(ann.data as tUInt64, 0xD0ul)
            }
            seen++
        }
    }
    apply_imm(foo) $(name; field; annotations) {
        for (ann in annotations) {
            if (ann.name == "offset") {
                t |> equal(ann.data as tUInt64, 0xD0ul)
                seen++
            }
        }
    }
    t |> equal(seen, 4)
}

// ===== rvalue self is evaluated exactly once (single-bind, not per-field) =====

var g_apply_make_count = 0

def make_counted_foo() : Foo {
    g_apply_make_count++
    return Foo(a = 1, b = "x")
}

[test(description = "apply over a call expression evaluates that expression exactly once however many fields it visits")]
def test_apply_rvalue_single_eval(t : T?) {
    g_apply_make_count = 0
    var seen = 0
    apply(make_counted_foo()) $(name : string; field) {
        seen++
    }
    t |> equal(g_apply_make_count, 1)   // self materialized once, not re-evaluated per field
    t |> equal(seen, 2)
}

// ===== a nested block in the body captures + mutates the field ref =====

def take_int_block(blk : block<(v : int) : void>) {
    invoke(blk, 77)
}

[test(description = "a block passed to apply can call a function taking a block with the visited field")]
def test_apply_nested_capture(t : T?) {
    var foo = Foo(a = 1, b = "x")
    apply(foo) $(name : string; var field) {
        static_if (typeinfo stripped_typename(field) == "int") {
            take_int_block() $(v) {
                field = v   // capture the field ref into a nested block, mutate through it
            }
        }
    }
    t |> equal(foo.a, 77)
}

// ===== arbitrary field count (> DAS_MAX_FUNCTION_ARGUMENTS = 32): inline needs no subrange split =====

struct Big36 {
    f00, f01, f02, f03, f04, f05, f06, f07, f08, f09 : int
    f10, f11, f12, f13, f14, f15, f16, f17, f18, f19 : int
    f20, f21, f22, f23, f24, f25, f26, f27, f28, f29 : int
    f30, f31, f32, f33, f34, f35 : int
}

[test(description = "apply over a struct with 36 fields visits every field exactly once")]
def test_apply_large_arity(t : T?) {
    var b : Big36
    var count = 0
    apply(b) $(name : string; var field) {
        field = count
        count++
    }
    t |> equal(count, 36)   // every field visited despite exceeding the old per-helper arg limit
    t |> equal(b.f00, 0)
    t |> equal(b.f35, 35)
}

// ===== invoke fallback: a block that uses `return` to skip a field routes to the generated helper =====
//
// With the inline path a bare `return` would escape the enclosing function, so a block that uses
// `return` to skip a field falls back to the per-field invoke codegen, where `return` keeps its
// original block-local "skip this field" meaning. That is also why these compile inside an
// int-returning function — an inlined `return;` would be a return-type mismatch.

struct Triple {
    a : int
    b : int
    c : int
}

def sum_skip_b(tr : Triple) : int {
    var sum = 0
    apply(tr) $(name : string; field) {
        static_if (name == "b") {
            return     // block-local skip; routes apply to the invoke fallback
        }
        sum += field
    }
    return sum
}

[test(description = "an apply block that returns early falls back to per-field helpers and skips just the returned field of a struct")]
def test_apply_invoke_fallback_struct(t : T?) {
    t |> equal(sum_skip_b(Triple(a = 1, b = 2, c = 3)), 4)   // a + c; b skipped, function returns normally
}

def sum_skip_first(tu : tuple<int; int; int>) : int {
    var sum = 0
    apply(tu) $(name : string; field) {
        static_if (name == "_0") {
            return
        }
        sum += field
    }
    return sum
}

[test(description = "an apply block that returns early skips just the returned element of a tuple")]
def test_apply_invoke_fallback_tuple(t : T?) {
    t |> equal(sum_skip_first((1, 2, 3)), 5)   // _1 + _2; _0 skipped
}

variant Triv {
    x : int
    y : int
}

def read_skip_x(v : Triv) : int {
    var got = -1
    apply(v) $(name : string; field) {
        static_if (name == "x") {
            return    // skip the active arm when it is x
        }
        got = field
    }
    return got
}

[test(description = "an apply block that returns early skips the active variant arm and still processes another arm")]
def test_apply_invoke_fallback_variant(t : T?) {
    t |> equal(read_skip_x(Triv(x = 7)), -1)   // active arm x is skipped -> got stays -1
    t |> equal(read_skip_x(Triv(y = 9)), 9)    // active arm y is processed
}

// ---- call-site keys ----

//! An `apply` whose block uses `return` to skip a field falls back to generated per-field
//! helpers whose names key the call site. Two applies sharing a line must each get their own
//! instantiation and their own value; a key without a column component gives them one name.

struct KeyFoo {
    a : int
    b : string
}

struct OtherFoo {
    a : int
    b : string
    c : int
}

[test(description = "two applies on one source line each get their own instantiation and their own value")]
def test_two_applies_on_one_line_stay_separate(t : T?) {
    t |> run("same struct twice") @(t : T?) {
        var left = ""
        var right = ""
        apply(KeyFoo(a = 1, b = "x")) $(name, field) { if (name == "b") { return }; left += "{name}={field};" }; apply(KeyFoo(a = 2, b = "y")) $(name, field) { if (name == "a") { return }; right += "{name}={field};" }
        t |> equal(left, "a=1;")
        t |> equal(right, "b=y;")
    }
    t |> run("different structs") @(t : T?) {
        var left = ""
        var right = ""
        apply(KeyFoo(a = 3, b = "p")) $(name, field) { if (name == "a") { return }; left += "{name};" }; apply(OtherFoo(a = 4, b = "q", c = 5)) $(name, field) { if (name == "b") { return }; right += "{name};" }
        t |> equal(left, "b;")
        t |> equal(right, "a;c;")
    }
    t |> run("const and mutable sources") @(t : T?) {
        let fixed = KeyFoo(a = 6, b = "r")
        var movable = KeyFoo(a = 7, b = "s")
        var left = ""
        var right = ""
        apply(fixed) $(name, field) { if (name == "b") { return }; left += "{field};" }; apply(movable) $(name, field) { if (name == "a") { return }; right += "{field};" }
        t |> equal(left, "6;")
        t |> equal(right, "s;")
    }
}

// ===== Constant marks: field annotations by name and type =====

struct Marked {
    @always @blk = "class" shader : string
    @rows = "suffix" @limit = 3 @scale = 1.5 roles : int
    @rows plain : int
    bare : float
}

[test(description = "apply binds a typed block argument to the field annotation of that name as a constant")]
def test_apply_marks(t : T?) {
    var m = Marked(shader = "lit", roles = 7, plain = 9, bare = 2.0)
    var seen = 0
    apply(m) $(name, field; always : bool; blk : string; limit : int; scale : float) {
        static_if (always) {
            t |> equal(name, "shader")
            t |> equal(field, "lit")
            t |> equal(blk, "class")
            seen++
        } static_elif (limit == 3) {
            t |> equal(name, "roles")
            t |> equal(field, 7)
            t |> equal(scale, 1.5)
            t |> equal(blk, "")
            seen++
        } else {
            t |> equal(limit, 0)
            t |> equal(scale, 0.0)
            t |> equal(blk, "")
            seen++
        }
    }
    t |> equal(seen, 4)
}

[test(description = "an int64 mark and a uint64 mark read 64-bit annotation values, and a field without them reads zero")]
def test_apply_wide_marks(t : T?) {
    let w = WideAnn(a = 1)
    apply(w) $(name, field; wide : int64; huge : uint64; missing : int64; absent : uint64) {
        t |> equal(wide, 4102444800l)
        t |> equal(huge, 18446744073709551615ul)
        t |> equal(missing, 0l)
        t |> equal(absent, 0ul)
        t |> equal(field, 1)
    }
}

[test(description = "an @has block argument says whether the field carries the mark, bare or valued, and a bare mark reads as the value default")]
def test_apply_has_mark(t : T?) {
    let m = Marked()
    var numbered, keys : array<string>
    apply(m) $(name, field; @has = "rows" isNumbered : bool; rows : string; @has blk : bool) {
        static_if (isNumbered) {
            numbered |> push(name)
            keys |> push(rows)
        }
        t |> equal(blk, name == "shader")
    }
    t |> equal(numbered, ["roles", "plain"])
    t |> equal(keys, ["suffix", ""])
}

[test(description = "marks stay constants when the block skips a field with return, beside the run-time annotations, and in apply_imm")]
def test_apply_marks_other_paths(t : T?) {
    let m = Marked(shader = "lit")
    var names : array<string>
    apply(m) $(name, _field; always : bool; limit : int) {
        static_if (!always) {
            return if (limit == 0)
        }
        names |> push(name)
    }
    t |> equal(names, ["shader", "roles"])
    var counts : array<int>
    apply(m) $(name, field, annotations; always : bool) {
        static_if (always) {
            counts |> push(length(annotations))
        }
    }
    t |> equal(counts, [2])
    var imm : array<string>
    apply_imm(m) $(name, _field; blk : string; @has = "rows" numbered : bool) {
        static_if (numbered || !empty(blk)) {
            imm |> push(name)
        }
    }
    t |> equal(imm, ["shader", "roles", "plain"])
}

struct WithDefaults {
    @always id : int
    count : int = 3
    name : string = "none"
    tags : array<string>
}

[test(description = "apply over two values of one struct hands the block the same field of both, and a write to the first field reaches its value")]
def test_apply_two_values(t : T?) {
    var v = WithDefaults(id = 0, count = 5)
    let z = WithDefaults()
    var changed : array<string>
    apply(v, z) $(name, field, zfield; always : bool) {
        static_if (typeinfo is_array(field)) {
            changed |> push(name) if (length(field) != length(zfield))
        } else {
            changed |> push(name) if (always || field != zfield)
        }
    }
    t |> equal(changed, ["id", "count"])
    apply(v, z) $(name, field, zfield) {
        static_if (!typeinfo is_array(field)) {
            field = zfield
        }
    }
    t |> equal(v.count, 3)
}

// ===== apply_inline: return, break, continue are the caller's =====

def int_field(m : Marked; key : string) : int {
    apply_inline(m) $(name, field; blk : string) {
        static_if (typeinfo is_int(field)) {
            return field if (key == (empty(blk) ? name : blk))
        }
    }
    return -1
}

[test(description = "a return in an apply_inline block leaves the function with its value, and the walk falls through when no field returns")]
def test_apply_inline_return(t : T?) {
    let m = Marked(shader = "lit", roles = 7, plain = 9, bare = 2.0)
    t |> equal(int_field(m, "roles"), 7)
    t |> equal(int_field(m, "plain"), 9)
    t |> equal(int_field(m, "class"), -1)
    t |> equal(int_field(m, "missing"), -1)
}

[test(description = "break and continue in an apply_inline block act on the loop around the call")]
def test_apply_inline_break_continue(t : T?) {
    let m = Marked(shader = "lit", roles = 7, plain = 9, bare = 2.0)
    var visited : array<string>
    visited |> reserve(6)
    for (round in range(3)) {
        apply_inline(m) $(name, field) {
            static_if (name == "roles") {
                continue if (round == 0)
                break if (round == 2)
            }
            visited |> push("{round}:{name}")
        }
    }
    t |> equal(visited, ["0:shader", "1:shader", "1:roles", "1:plain", "1:bare", "2:shader"])
}

def first_changed(v, z : WithDefaults) : string {
    apply_inline(v, z) $(name, field, zfield) {
        static_if (!typeinfo is_array(field)) {
            return name if (field != zfield)
        }
    }
    return ""
}

[test(description = "apply_inline over two values can return from inside the walk")]
def test_apply_inline_two_values(t : T?) {
    t |> equal(first_changed(WithDefaults(count = 5), WithDefaults()), "count")
    t |> equal(first_changed(WithDefaults(name = "x"), WithDefaults()), "name")
    t |> equal(first_changed(WithDefaults(), WithDefaults()), "")
}

def arm_name(v : Triv) : string {
    apply_inline(v) $(name, field) {
        return name
    }
    return "none"
}

def first_big(tu : tuple<a : int; b : int; c : int>) : string {
    apply_inline(tu) $(name, field) {
        return name if (field > 10)
    }
    return ""
}

[test(description = "apply_inline returns from the active arm of a variant and from an element of a tuple")]
def test_apply_inline_variant_and_tuple(t : T?) {
    t |> equal(arm_name(Triv(y = 4)), "y")
    t |> equal(arm_name(Triv(x = 4)), "x")
    t |> equal(first_big((a = 1, b = 20, c = 30)), "b")
    t |> equal(first_big((a = 1, b = 2, c = 3)), "")
}

def int_setters(m : auto(TT)) {
    var tab : table<string; function<(var r : TT -const -&; v : int) : bool>>
    apply(m) $(fname, field; blk : string) {
        static_if (typeinfo is_int(field)) {
            tab[empty(blk) ? fname : blk] = @@(var r : TT -const -&; v : int) : bool {
                apply_inline(r) $(name, f) {
                    static_if (name == fname) {
                        f = v
                        return true
                    }
                }
                return false
            }
        }
    }
    return <- tab
}

def name_lengths(m : Marked) {
    var tab : table<string; function<(v : int) : int>>
    apply(m) $(fname, field) {
        tab[fname] = @@(v : int) : int {
            return v + length(fname)
        }
    }
    return <- tab
}

[test(description = "a function literal made in an apply block keeps the name of its own field, and reaches that field of another value through apply_inline")]
def test_apply_inline_field_handlers(t : T?) {
    var setters <- int_setters(Marked())
    t |> equal(length(setters), 2)
    var m = Marked(roles = 1, plain = 2)
    t |> success(invoke(setters["roles"], m, 10))
    t |> success(invoke(setters["plain"], m, 20))
    t |> equal(m.roles, 10)
    t |> equal(m.plain, 20)
    var lengths <- name_lengths(Marked())
    t |> equal(invoke(lengths["shader"], 1), 7)
    t |> equal(invoke(lengths["bare"], 1), 5)
}

// ===== The field is a reference: writes and captures reach it =====

struct Pair {
    a : int
    b : int
}

[test(description = "apply over two values, the first a field of a variable, pairs the fields and writes to both values")]
def test_apply_two_values_first_is_a_field(t : T?) {
    var holder = (p = Pair(a = 1, b = 2), extra = 0)
    var z = Pair(a = 10, b = 20)
    var seen : array<string>
    apply(holder.p, z) $(name, x, y) {
        seen |> push("{name} {x} {y}")
        x += y
        y = 0
    }
    t |> equal(seen, ["a 1 10", "b 2 20"])
    t |> equal(holder.p.a, 11)
    t |> equal(holder.p.b, 22)
    t |> equal(z.a, 0)
    t |> equal(z.b, 0)
}

def pair_ref(var p : Pair) : Pair& {
    unsafe {
        return p
    }
}

def pair_copy(p : Pair) : Pair => p

[test(description = "apply and apply_inline write through a dereferenced pointer and through a call that returns a reference, and copy a call that returns a value")]
def test_apply_value_is_a_reference(t : T?) {
    var q = new Pair(a = 1, b = 2)
    apply(*q) $(name, x) {
        x++
    }
    apply_inline(*q) $(name, x) {
        x++
    }
    t |> equal(q.a, 3)
    t |> equal(q.b, 4)
    var p = Pair(a = 1, b = 2)
    apply(p, pair_ref(p)) $(name, x, y) {
        y++
    }
    apply_inline(pair_ref(p)) $(name, x) {
        x++
    }
    t |> equal(p.a, 3)
    t |> equal(p.b, 4)
    var sum = 0
    apply(pair_copy(p)) $(name, x) {
        x++
        sum += x
    }
    apply_inline(pair_copy(p)) $(name, x) {
        x++
        sum += x
    }
    t |> equal(sum, 18)
    t |> equal(p.a, 3)
    t |> equal(p.b, 4)
}

[test(description = "a field argument with the name of the applied variable writes to the field")]
def test_apply_field_named_like_the_value(t : T?) {
    var name = Pair(a = 5, b = 6)
    apply(name) $(n, name) {
        name *= 2
    }
    t |> equal(name.a, 10)
    t |> equal(name.b, 12)
}

[test(description = "a lambda in an apply or apply_inline block writes the field; a lambda in an apply_inline block and a generator in an apply block read a later write of the field")]
def test_apply_field_captured_by_reference(t : T?) {
    var p = Pair(a = 1, b = 2)
    apply(p) $(name, field) {
        var add <- @() { field += 10 }
        invoke(add)
        unsafe {
            delete add
        }
    }
    t |> equal(p.a, 11)
    t |> equal(p.b, 12)
    var seen : array<int>
    apply_inline(p) $(name, field) {
        var read <- @() : int { return field }
        field++
        seen |> push(invoke(read))
        unsafe {
            delete read
        }
    }
    t |> equal(seen, [12, 13])
    apply(p) $(name, field) {
        var gen <- generator<int> {
            yield field
            return false
        }
        field++
        for (x in gen) {
            seen |> push(x)
        }
    }
    t |> equal(seen, [12, 13, 13, 14])
    apply_inline(p) $(name, field) {
        var add <- @() { field += 100 }
        invoke(add)
        unsafe {
            delete add
        }
    }
    t |> equal(p.a, 113)
    t |> equal(p.b, 114)
}

// ===== Compiler: a field block that folds away =====

[test(description = "the finally section of an apply block runs for a field whose body folds away")]
def test_apply_finally_runs_for_folded_field(t : T?) {
    let foo = Foo(a = 1, b = "s")
    var visited = 0
    var sum = 0
    apply(foo) $(name, field) {
        static_if (name == "a") {
            sum += field
        }
    } finally {
        visited++
    }
    t |> equal(sum, 1)
    t |> equal(visited, 2)
}

// ===== A function or lambda literal in the block =====

[test(description = "a function literal and a lambda literal in an apply block read the field name")]
def test_apply_literal_reads_name(t : T?) {
    let foo = Foo(a = 1, b = "s")
    var seen : array<string>
    apply(foo) $(name, field) {
        let f = @@() : string { return name }
        var l <- @() : string { return "{name}!" }
        seen |> push("{invoke(f)} {invoke(l)} {field}")
        unsafe {
            delete l
        }
    }
    t |> equal(seen, ["a a! 1", "b b! s"])
}

[test(description = "a function literal that reads only a typed name or only a mark reads the constant, in an apply, an apply_inline and an apply_imm block")]
def test_apply_literal_reads_typed_names(t : T?) {
    let m = Marked()
    var seen : array<string>
    apply(m) $(name : string; field; limit : int) {
        let get_name = @@() : string { return name }
        let get_limit = @@() : int { return limit }
        seen |> push("{invoke(get_name)} {invoke(get_limit)}")
    }
    t |> equal(seen, ["shader 0", "roles 3", "plain 0", "bare 0"])
    var pasted : array<string>
    apply_inline(m) $(name : string; field; limit : int) {
        let get_name = @@() : string { return name }
        let get_limit = @@() : int { return limit }
        pasted |> push("{invoke(get_name)} {invoke(get_limit)}")
    }
    t |> equal(pasted, seen)
    var immediate : array<string>
    apply_imm(m) $(name : string; field; limit : int) {
        let get_name = @@() : string { return name }
        let get_limit = @@() : int { return limit }
        immediate |> push("{invoke(get_name)} {invoke(get_limit)}")
    }
    t |> equal(immediate, seen)
}

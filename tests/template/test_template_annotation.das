options gen2
require daslib/match
require daslib/templates
require dastest/testing_boost public

[template(a), sideeffects]
def boo(x : int; a : auto(TT)) => "{x}_{typeinfo typename(type<TT>)}"

[test(description = "a [template] argument binds a type or decltype so the function sees it as a const type name")]
def test_template(t : T?) {
    let a = boo(123, type<float>)
    t |> equal(a, "123_float const")
    let b = boo(456, decltype(2 + 2))
    t |> equal(b, "456_int const")
}

struct TemplateHolder {
    data : void?
}

def template_raw_data(h : auto(HH)) => h.data

[template(t), unused_argument(t)]
def template_find(h : TemplateHolder?; t : type<auto(TT)>) : bool {
    let p = unsafe(reinterpret<TT -const? -const>(template_raw_data(h)))
    return p != null
}

[test(description = "the body of a [template] function still names the alias of its erased type argument")]
def test_template_alias_in_body(t : T?) {
    var x = 42
    var h = TemplateHolder(data = unsafe(addr(x)))
    t |> equal(template_find(unsafe(addr(h)), type<int>), true)
    h.data = null
    t |> equal(template_find(unsafe(addr(h)), type<int>), false)
}

typedef TemplateClash = float

[template(t), unused_argument(t)]
def template_clash(t : auto(TemplateClash)) => 1

[test(description = "a [template] argument alias that shares a module type name still erases without a name clash")]
def test_template_alias_clashes_with_module_type(t : T?) {
    t |> equal(template_clash(type<int>), 1)
}

enum TemplateClashEnum {
    first
    second
}

[template(t), unused_argument(t)]
def template_clash_enum(t : auto(TemplateClashEnum)) => 1

[test(description = "a [template] argument alias that shares an enum name still erases without a name clash")]
def test_template_alias_clashes_with_enum(t : T?) {
    t |> equal(template_clash_enum(type<int>), 1)
}

[unused_argument(a)]
def template_plain_typename(h : TemplateHolder?; a : auto(TT)[]) : string {
    let p = unsafe(reinterpret<TT?>(template_raw_data(h)))
    return typeinfo typename(p)
}

[template(a), unused_argument(a)]
def template_erased_typename(h : TemplateHolder?; a : auto(TT)[]) : string {
    let p = unsafe(reinterpret<TT?>(template_raw_data(h)))
    return typeinfo typename(p)
}

[test(description = "an erased fixed-array [template] argument binds its alias const, as an ordinary generic does")]
def test_template_alias_const_under_dim(t : T?) {
    var x = 1
    var h = TemplateHolder(data = unsafe(addr(x)))
    let arr : int[4]
    let erased = template_erased_typename(unsafe(addr(h)), type<int[4]>)
    t |> equal(erased, template_plain_typename(unsafe(addr(h)), arr))
    t |> equal(erased, "int const? const")
}

[inline, template(t), unused_argument(t)]
def template_inlined(x : int; t : auto(TT)) => x + 1

[template(a, b)]
def template_twice(a : auto(TT); b : auto(TT)) => 1

[test(description = "an erased alias does not block inlining and may repeat across erased arguments")]
def test_template_alias_inline_and_repeat(t : T?) {
    t |> equal(template_inlined(1, type<int>), 2)
    t |> equal(template_twice(type<int>, type<float>), 1)
}

[template(t), unused_argument(t)]
def template_repeat_erased_last(h : TemplateHolder?; x : auto(TT); t : auto(TT)) : string {
    let p = unsafe(reinterpret<TT?>(template_raw_data(h)))
    return typeinfo typename(p)
}

[template(t), unused_argument(t)]
def template_repeat_erased_first(h : TemplateHolder?; t : auto(TT); x : auto(TT)) : string {
    let p = unsafe(reinterpret<TT?>(template_raw_data(h)))
    return typeinfo typename(p)
}

[test(description = "a repeated alias keeps the binding of the first argument, erased or retained")]
def test_template_repeated_alias_first_wins(t : T?) {
    var x = 1
    var h = TemplateHolder(data = unsafe(addr(x)))
    t |> equal(template_repeat_erased_last(unsafe(addr(h)), 1, type<float>), "int const? const")
    t |> equal(template_repeat_erased_first(unsafe(addr(h)), type<float>, 1), "float const? const")
}

def is_positive(x : auto) => x > 0

[template(t), unused_argument(t)]
def template_erased_facts(x : int; t : auto(TT)) : string {
    let made : typedecl(t)
    let facts = "{typeinfo typename(t)} {typeinfo is_const(t)} {typeinfo has_field<data>(t)}"
    return "{facts} {made.data == null} {boo(x, decltype(t))}"
}

[template(t), unused_argument(t)]
def template_late_erased_facts(x : int; t : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        let made : typedecl(t)
        let facts = "{typeinfo typename(t)} {typeinfo is_const(t)} {typeinfo has_field<data>(t)}"
        return "{facts} {made.data == null} {boo(x, decltype(t))}"
    }
    return "the static_if branch is not taken"
}

[test(description = "an erased argument named in a static_if branch that waits for a generic call's result gives the same type facts as one named in the plain body")]
def test_template_erased_argument_in_late_branch(t : T?) {
    let late = template_late_erased_facts(7, type<TemplateHolder>)
    t |> equal(late, template_erased_facts(7, type<TemplateHolder>))
    t |> equal(late, "TemplateHolder const true true true 7_TemplateHolder const")
}

[template(t), unused_argument(t)]
def template_late_rebound_name(x : int; t : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        let as_argument = @(t : int) : int { return t + 1; }
        let as_local = @@(y : int) : int { let t = y + 2; return t; }
        let as_tuple = @(y : int) : int { let (t, q) = (y + 3, y); return t * q; }
        let as_iterator = @(y : int) : int {
            var total = 0
            for (t in range(y)) {
                total += t
            }
            return total + typeinfo sizeof(t)
        }
        let as_comprehension = @(y : int) : int {
            let squares <- [for (t in range(y)); t * t; where t > 1]
            return squares[0] + typeinfo sizeof(t)
        }
        let as_alias = @@(y : int) : int { assume t = y + 5; return t; }
        let as_alias_size = @@(y : int) : int { assume t = y + 5; return typeinfo sizeof(t); }
        let own = "{invoke(as_argument, x)} {invoke(as_local, x)} {invoke(as_tuple, x)}"
        let aliased = "{invoke(as_alias, x)} {invoke(as_alias_size, x)}"
        let loops = "{invoke(as_iterator, x)} {invoke(as_comprehension, x)}"
        return "{own} {aliased} {loops} {typeinfo typename(t)}"
    }
    return "the static_if branch is not taken"
}

[test(description = "a lambda or a local function in a late static_if branch that declares its own variable with the name of an erased argument reads that variable, and only inside its scope")]
def test_template_rebound_name_in_late_branch(t : T?) {
    t |> equal(template_late_rebound_name(4, type<double>), "5 6 28 9 4 14 12 double const")
}

[template(t), unused_argument(t)]
def template_late_match(x : int; t : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        let bound = match (x) {
            1 => "one"
            t => "other {t}"
        }
        let named = match (x) {
            1 => "one"
            n => "{n} {typeinfo typename(t)}"
        }
        return "{bound}, {named}"
    }
    return "the static_if branch is not taken"
}

[test(description = "a match arm in a late static_if branch binds a name equal to an erased argument's name, and an arm that binds another name still sees the erased argument")]
def test_template_match_in_late_branch(t : T?) {
    t |> equal(template_late_match(4, type<double>), "other 4, 4 double const")
}

[template(t), unused_argument(t)]
def template_late_repeated_alias(x : auto(TT); t : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        return "{typeinfo typename(type<TT>)} {typeinfo typename(t)}"
    }
    return "the static_if branch is not taken"
}

[test(description = "an erased argument named in a late static_if branch does not take an alias over from a retained argument that binds it first")]
def test_template_repeated_alias_in_late_branch(t : T?) {
    t |> equal(template_late_repeated_alias(4, type<double>), "int const double const")
}

[template(t), unused_argument(t)]
def template_late_second_name(x : int; t aka tag : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        return "{typeinfo typename(t)} {typeinfo typename(tag)}"
    }
    return "the static_if branch is not taken"
}

[test(description = "both names of an erased argument declared with aka give its type in a late static_if branch")]
def test_template_aka_name_in_late_branch(t : T?) {
    t |> equal(template_late_second_name(4, type<double>), "double const double const")
}

let global_and_argument = 1

[template(global_and_argument), unused_argument(global_and_argument)]
def template_late_global_name(x : int; global_and_argument : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        return "{typeinfo typename(global_and_argument)}"
    }
    return "the static_if branch is not taken"
}

[test(description = "an erased argument named in a late static_if branch hides a global of the same name")]
def test_template_erased_argument_hides_global(t : T?) {
    t |> equal(template_late_global_name(4, type<double>), "double const")
    t |> equal(global_and_argument, 1)
}

struct FieldNamedTag {
    tag : int
}

[template(tag), unused_argument(tag)]
def template_late_with_field(x : int; tag : auto(TT)) : string {
    static_if (!typeinfo is_pointer(is_positive(x))) {
        let holder = FieldNamedTag(tag = x)
        with (holder) {
            return "{typeinfo typename(tag)} {holder.tag}"
        }
    }
    return "the static_if branch is not taken"
}

[test(description = "an erased argument named in a late static_if branch hides a field of the same name that a with block opens")]
def test_template_erased_argument_hides_with_field(t : T?) {
    t |> equal(template_late_with_field(4, type<double>), "double const 4")
}

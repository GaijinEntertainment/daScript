//! STYLE025 is reported for: `unsafe { ... }` block where only one
//! statement needs unsafe.
options gen2
options auto_inline_functions = false   // lint fixtures assert SOURCE shapes; splices rewrite them
// STYLE025: `unsafe { ... }` block where only one statement needs unsafe
//
// Problem: a multi-statement `unsafe` block can hide a single unsafe op
// behind a wide scope. Reads as if the whole block were dangerous; in
// fact only one expression is. CLAUDE.md states the gen2 preference:
// `unsafe(expr)` over `unsafe { block }`. When the block has exactly
// one unsafe-needing statement AND narrowing is semantically safe,
// rewrite it.
//
// Narrowing is feasible only when:
//   - the unsafe-needing stmt is a *call-shaped* expression statement
//     (ExprCall / ExprOp* / ExprNew / ExprInvoke / ExprNamedCall) —
//     `unsafe(x = expr)` is a parse error, so ExprCopy/Move/Clone don't
//     qualify even though they're expression statements,
//   - AND no descendant of that stmt is itself unsafe-needing
//     (`addr(x)`, `reinterpret<>`, variant write, table index, etc.).
// Block form unsafe propagates `unsafeDepth` to inner expressions;
// `unsafe(...)` expression form does not — narrowing a stmt with nested
// `addr(...)` would re-trigger the compiler's safeExpression error.
//
// Bad pattern:
//   unsafe {
//       my_unsafe_fn(plain_arg)
//       my_plain_op(plain_arg)
//   }
//
// Good pattern:
//   unsafe(my_unsafe_fn(plain_arg))
//   my_plain_op(plain_arg)

expect 31209:6

require daslib/style_lint
require daslib/rtti
require daslib/fio

[unsafe_operation]
def my_unsafe_void(a : int) : void {
    // intentional empty — `[unsafe_operation]` is the attribute that
    // requires callers to wrap in unsafe.
    pass
}

// --- Bad patterns ---

def bad_single_stmt_unsafe_call() : void {
    unsafe {                                          // STYLE025 — single call to unsafe fn
        my_unsafe_void(5)
    }
}

def bad_mixed_block() : void {
    unsafe {                                          // STYLE025 — only my_unsafe_void needs unsafe
        my_unsafe_void(5)
        print("after\n")
    }
}

// --- Good patterns (silent) ---

def good_two_unsafe_calls() : void {
    unsafe {                                          // 2 unsafe-needing stmts — block justified
        my_unsafe_void(5)
        my_unsafe_void(7)
    }
}

def good_narrowed_expression_form() : void {
    unsafe(my_unsafe_void(5))                         // expression form — no STYLE025
}

class FixtureWidget {
    x : int
}

def good_stack_class_declaration() : void {
    unsafe {
        let w = FixtureWidget()
        print("{w.x}\n")
    }
}

def good_nested_addr_block() : void {
    // Block form is required when nested `addr(x)` needs unsafeDepth to
    // propagate — STYLE025 should NOT fire here.
    var arr <- [1, 2, 3]
    unsafe {
        my_unsafe_void(*addr(arr[0]))
    }
}

// --- Regression: a move that is not the block's first statement still has no narrow form ---
// `unsafe(a <- b)` does not parse, so the scan covers the whole block, as it does for delete:
// STYLE025 must NOT fire on a benign statement followed by the one move that needs unsafe.

struct private MoveHolder {
    ctx : smart_ptr<Context>
}

var private g_move_dst : MoveHolder
var private g_move_src : MoveHolder

def good_move_after_benign_statement() : void {
    var counted = 0
    unsafe {
        counted += 1
        g_move_dst <- g_move_src
    }
    print("{counted}\n")
}

// --- Regression: `unsafe(...)` takes no statement, at any depth ---

def good_move_in_a_branch(flag : bool) : void {
    unsafe {
        if (flag) {
            g_move_dst <- g_move_src
        }
    }
}

struct AssignedUnsafely {
    id : int
}

[unsafe_operation]
def operator =(var dst : AssignedUnsafely&; src : AssignedUnsafely) {
    dst.id = src.id
}

[unsafe_operation]
def operator :=(var dst : AssignedUnsafely&; src : AssignedUnsafely) {
    dst.id = src.id
}

[unsafe_operation]
def operator <-(var dst : AssignedUnsafely&; var src : AssignedUnsafely&) {
    dst.id = src.id
}

[unsafe_operation]
def operator +=(var dst : AssignedUnsafely&; src : AssignedUnsafely) {
    dst.id += src.id
}

def good_assignment_after_benign_statement(var a, b : AssignedUnsafely&) : void {
    unsafe {
        print("{b.id}\n")
        a = b
    }
}

def good_clone_in_a_branch(var a, b : AssignedUnsafely&; flag : bool) : void {
    unsafe {
        if (flag) {
            a := b
        }
    }
}

struct ClonedText {
    text : string
}

def good_clone_of_a_temporary(var into : ClonedText&; from : ClonedText#) : void {
    unsafe {
        into := from
        my_unsafe_void(5)
    }
}

def good_compound_assignment(var a, b : AssignedUnsafely&) : void {
    unsafe {
        a += b
    }
}

struct AssignedDerived : AssignedUnsafely {
    extra : int
}

def good_derived_copy(var a, b : AssignedDerived&) : void {
    unsafe {
        a = b
    }
}

def good_derived_clone(var a, b : AssignedDerived&) : void {
    unsafe {
        a := b
    }
}

def good_derived_move(var a, b : AssignedDerived&) : void {
    unsafe {
        a <- b
    }
}

struct AssignedFromAny {
    id : int
}

[unsafe_operation]
def operator =(var dst : AssignedFromAny&; src : auto(TT)) {
    dst.id = int(src)
}

[unsafe_operation]
def operator . value :=(var dst : AssignedFromAny&; src : auto(TT)) {
    dst.id = int(src)
}

[unsafe_operation]
def operator [] =(var dst : AssignedFromAny&; at : int; src : auto(TT)) {
    dst.id = at + int(src)
}

def good_generic_assignment(var a : AssignedFromAny&) : void {
    unsafe {
        a = 3
    }
}

def good_generic_property_clone(var a : AssignedFromAny&) : void {
    unsafe {
        a.value := 3
    }
}

def good_generic_index_assignment(var a : AssignedFromAny&) : void {
    unsafe {
        a[1] = 3
    }
}

// --- Regression: the delete `var inscope` adds needs the block ---

struct FixturePoint {
    x : int
}

struct FixtureOwner {
    held : FixturePoint?
}

def good_inscope_pointer() : void {
    unsafe {
        var inscope p = new FixturePoint(x = 1)
        print("{p.x}\n")
    }
}

def good_inscope_owner_after_benign_statement() : void {
    unsafe {
        print("before\n")
        var inscope owner : FixtureOwner
        print("{owner.held == null}\n")
    }
}

def good_inscope_native_pointer() : void {
    unsafe {
        var inscope stat : FStat?
        print("{stat == null}\n")
    }
}

def good_inscope_in_a_branch(flag : bool) : void {
    unsafe {
        if (flag) {
            var inscope p = new FixturePoint(x = 1)
            print("{p.x}\n")
        }
    }
}

def good_delete_in_a_loop(var points : array<FixturePoint?>) : void {
    unsafe {
        for (p in points) {
            print("{p == null}\n")
            delete p
        }
    }
}

def bad_delete_of_an_array(var numbers : array<int>) : void {
    unsafe {                                          // STYLE025 — the array's delete is safe
        my_unsafe_void(length(numbers))
        delete numbers
    }
}

def bad_inscope_array() : void {
    unsafe {                                          // STYLE025 — the array's delete is safe
        var inscope numbers <- [1, 2]
        my_unsafe_void(length(numbers))
    }
}

def good_inscope_tuple_of_a_pointer() : void {
    unsafe {
        var inscope pair : tuple<int; FixturePoint?>
        print("{pair._0}\n")
    }
}

// --- Regression: an initializer through an unsafe operator ---
// It needs the block: `let made = unsafe(from)` does not compile,
// because the operator runs outside the parentheses.

struct HoldsAssigned {
    slot : AssignedUnsafely
}

def good_copy_initializer(from : AssignedUnsafely) : int {
    var id = 0
    unsafe {
        let made = from
        id = made.id
    }
    return id
}

def good_clone_initializer(from : AssignedUnsafely) : int {
    var id = 0
    unsafe {
        let made := from
        id = made.id
    }
    return id
}

def good_move_initializer(var from : AssignedUnsafely&) : int {
    var id = 0
    unsafe {
        var made <- from
        id = made.id
    }
    return id
}

def good_derived_initializer(from : AssignedDerived) : int {
    var id = 0
    unsafe {
        let made = from
        id = made.id
    }
    return id
}

def good_field_initializer(from : AssignedUnsafely) : int {
    var id = 0
    unsafe {
        let made = HoldsAssigned(slot = from)
        id = made.slot.id
    }
    return id
}

def good_initializer_from_a_local() : int {
    var id = 0
    var from : AssignedUnsafely
    unsafe {
        let made = from
        id = made.id
    }
    return id
}

// --- Regression: `unsafe(p += 1)` does not parse ---

def good_pointer_step(var p : int?) : bool {
    unsafe {
        p += 1
    }
    return p == null
}

def good_pointer_step_back(var p : int?) : bool {
    unsafe {
        p -= 1
    }
    return p == null
}

def good_block_in_a_generic(x : auto(TT)) : int {
    unsafe {
        let made := x
        return made.id
    }
}

def good_assignment_in_a_generic(x : auto(TT)) : int {
    var made : TT -const -&
    unsafe {
        made = x
    }
    return made.id
}

// --- Regression: a pointer to a derived struct by reference ---

struct NarrowBase {
    a : int
}

struct NarrowDerived : NarrowBase {
    b : int
}

def forget_base(var p : NarrowBase?&) : void {
    p = null
}

def finalize(var self : NarrowBase?&) : void {
    self = null
}

def bad_one_derived_pointer(var one : NarrowDerived?&) : void {
    unsafe {                                          // STYLE025 - unsafe(forget_base(one))
        print("before\n")
        forget_base(one)
    }
}

def good_delete_of_a_derived_pointer(var one : NarrowDerived?&) : void {
    unsafe {
        print("before\n")
        delete one
    }
}

def bad_one_call_of_a_block(var one : NarrowDerived?&;
                            blk : block<(var p : NarrowBase?&) : void>) : void {
    unsafe {                                          // STYLE025 - unsafe(blk(one))
        print("before\n")
        blk(one)
    }
}

def good_narrowed_calls(var one, two : NarrowDerived?&;
                        blk : block<(var p : NarrowBase?&) : void>) : void {
    unsafe(forget_base(one))
    unsafe(blk(two))
}

struct NarrowSlot {
    id : int
}

[unsafe_operation]
def operator =(var dst : NarrowSlot&; src : NarrowSlot) {
    dst.id = src.id
}

def good_narrowed_comprehension(slots : array<NarrowSlot>) : int {
    let picked <- unsafe([for (slot in slots); slot])
    return length(picked)
}

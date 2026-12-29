options gen2
options no_unused_block_arguments = false
options no_unused_function_arguments = false

require dastest/testing_boost public
require daslib/archive
require daslib/json_boost
require daslib/interfaces
require _implements_helper

// ═══════════════════════════════════════
// Interfaces for testing
// ═══════════════════════════════════════

[interface]
class ITick {
    def abstract tick(dt : float) : void
    def abstract beforeTick : bool
}

[interface]
class ILogger {
    def abstract log(message : string) : void
}

[interface]
class IEmpty {
    // no methods — valid but useless interface
}

// ═══════════════════════════════════════
// Implementing structs
// ═══════════════════════════════════════

// Implements both ITick and ILogger
[implements(ITick), implements(ILogger)]
class Actor {
    name : string
    ticked : int = 0
    logged : int = 0
    def Actor(n : string) {
        name = n
    }
    def ITick`tick(dt : float) {
        ticked++
    }
    def ITick`beforeTick() {
        return ticked < 10
    }
    def ILogger`log(message : string) {
        logged++
    }
}

// Implements only ITick
[implements(ITick)]
class Timer {
    elapsed : float = 0.0
    def Timer() {
        pass
    }
    def ITick`tick(dt : float) {
        elapsed += dt
    }
    def ITick`beforeTick() {
        return true
    }
}

// Implements only ILogger
[implements(ILogger)]
class ConsoleLogger {
    count : int = 0
    def ConsoleLogger() {
        pass
    }
    def ILogger`log(message : string) {
        count++
    }
}

// Implements IEmpty (empty interface)
[implements(IEmpty)]
class Placeholder {
    def Placeholder() {
        pass
    }
}

// ═══════════════════════════════════════
// Tests: basic interface dispatch
// ═══════════════════════════════════════

[test(description = "calls through an interface proxy dispatch to the implementing methods, including return values and state")]
def test_basic_dispatch(t : T?) {

    t |> run("tick dispatch") @(t : T?) {
        var a = new Actor("hero")
        var tick_iface = a->get`ITick()
        tick_iface->tick(0.016)
        t |> equal(a.ticked, 1)
        tick_iface->tick(0.016)
        t |> equal(a.ticked, 2)
        unsafe { delete a; }
    }

    t |> run("beforeTick return value") @(t : T?) {
        var a = new Actor("hero")
        t |> equal(a->get`ITick()->beforeTick(), true)
        a.ticked = 10
        t |> equal(a->get`ITick()->beforeTick(), false)
        unsafe { delete a; }
    }

    t |> run("logger dispatch") @(t : T?) {
        var a = new Actor("hero")
        a->get`ILogger()->log("hello")
        a->get`ILogger()->log("world")
        t |> equal(a.logged, 2)
        unsafe { delete a; }
    }

    t |> run("timer ticks accumulate") @(t : T?) {
        var tm = new Timer()
        var tick_iface = tm->get`ITick()
        tick_iface->tick(1.0)
        tick_iface->tick(2.5)
        tick_iface->tick(0.5)
        t |> equal(tm.elapsed, 4.0)
        unsafe { delete tm; }
    }

    t |> run("console logger counts") @(t : T?) {
        var cl = new ConsoleLogger()
        var log_iface = cl->get`ILogger()
        log_iface->log("a")
        log_iface->log("b")
        log_iface->log("c")
        t |> equal(cl.count, 3)
        unsafe { delete cl; }
    }
}

// ═══════════════════════════════════════
// Tests: multiple interfaces on one struct
// ═══════════════════════════════════════

[test(description = "a class implementing two interfaces serves each through its own independent proxy")]
def test_multiple_interfaces(t : T?) {

    t |> run("actor has both ITick and ILogger") @(t : T?) {
        var a = new Actor("multi")
        a->get`ITick()->tick(0.1)
        a->get`ILogger()->log("msg")
        t |> equal(a.ticked, 1)
        t |> equal(a.logged, 1)
        unsafe { delete a; }
    }

    t |> run("proxies are independent") @(t : T?) {
        var a = new Actor("multi")
        var tick_proxy = a->get`ITick()
        var log_proxy = a->get`ILogger()
        tick_proxy->tick(1.0)
        log_proxy->log("x")
        tick_proxy->tick(1.0)
        log_proxy->log("y")
        t |> equal(a.ticked, 2)
        t |> equal(a.logged, 2)
        unsafe { delete a; }
    }
}

// ═══════════════════════════════════════
// Tests: lazy proxy construction
// ═══════════════════════════════════════

[test(description = "an interface proxy is null until first requested and is reused on later requests")]
def test_lazy_proxy(t : T?) {

    t |> run("proxy is null before first get") @(t : T?) {
        var a = new Actor("lazy")
        t |> equal(a._interface_ITick.proxy == null, true)
        a->get`ITick()
        t |> equal(a._interface_ITick.proxy != null, true)
        unsafe { delete a; }
    }

    t |> run("repeated get returns same proxy") @(t : T?) {
        var a = new Actor("lazy")
        var p1 = a->get`ITick()
        var p2 = a->get`ITick()
        // both calls should return the same object
        t |> equal(unsafe(reinterpret<int64>(p1)), unsafe(reinterpret<int64>(p2)))
        unsafe { delete a; }
    }
}

// ═══════════════════════════════════════
// Tests: is operator (compile-time)
// ═══════════════════════════════════════

[test(description = "is is true for implemented interfaces and false for ones the class does not implement, including the empty interface")]
def test_is_operator(t : T?) {

    t |> run("Actor is ITick") @(t : T?) {
        var a = new Actor("is-test")
        t |> equal(a is ITick, true)
        unsafe { delete a; }
    }

    t |> run("Actor is ILogger") @(t : T?) {
        var a = new Actor("is-test")
        t |> equal(a is ILogger, true)
        unsafe { delete a; }
    }

    t |> run("Timer is ITick") @(t : T?) {
        var tm = new Timer()
        t |> equal(tm is ITick, true)
        unsafe { delete tm; }
    }

    t |> run("Timer is not ILogger") @(t : T?) {
        var tm = new Timer()
        t |> equal(tm is ILogger, false)
        unsafe { delete tm; }
    }

    t |> run("ConsoleLogger is ILogger") @(t : T?) {
        var cl = new ConsoleLogger()
        t |> equal(cl is ILogger, true)
        unsafe { delete cl; }
    }

    t |> run("ConsoleLogger is not ITick") @(t : T?) {
        var cl = new ConsoleLogger()
        t |> equal(cl is ITick, false)
        unsafe { delete cl; }
    }

    t |> run("Placeholder is IEmpty") @(t : T?) {
        var ph = new Placeholder()
        t |> equal(ph is IEmpty, true)
        unsafe { delete ph; }
    }

    t |> run("Placeholder is not ITick") @(t : T?) {
        var ph = new Placeholder()
        t |> equal(ph is ITick, false)
        unsafe { delete ph; }
    }
}

// ═══════════════════════════════════════
// Tests: as operator
// ═══════════════════════════════════════

[test(description = "as returns a working proxy for each implemented interface")]
def test_as_operator(t : T?) {

    t |> run("Actor as ITick returns proxy") @(t : T?) {
        var a = new Actor("as-test")
        var tick_proxy = a as ITick
        t |> equal(tick_proxy != null, true)
        tick_proxy->tick(1.0)
        t |> equal(a.ticked, 1)
        unsafe { delete a; }
    }

    t |> run("Actor as ILogger returns proxy") @(t : T?) {
        var a = new Actor("as-test")
        var log_proxy = a as ILogger
        t |> equal(log_proxy != null, true)
        log_proxy->log("via as")
        t |> equal(a.logged, 1)
        unsafe { delete a; }
    }

    t |> run("Timer as ITick works") @(t : T?) {
        var tm = new Timer()
        var tick_proxy = tm as ITick
        tick_proxy->tick(3.0)
        t |> equal(tm.elapsed, 3.0)
        unsafe { delete tm; }
    }
}

// ═══════════════════════════════════════
// Tests: ?as operator (null-safe)
// ═══════════════════════════════════════

[test(description = "?as returns a working proxy for a non-null object and null for a null one, for each interface")]
def test_safe_as_operator(t : T?) {

    t |> run("non-null ?as returns proxy") @(t : T?) {
        var a = new Actor("safe-test")
        var tick_proxy = a ?as ITick
        t |> equal(tick_proxy != null, true)
        unsafe { delete a; }
    }

    t |> run("null ?as returns null") @(t : T?) {
        var nothing : Actor?
        var tick_proxy = nothing ?as ITick
        t |> equal(tick_proxy == null, true)
    }

    t |> run("null ?as ILogger returns null") @(t : T?) {
        var nothing : Actor?
        var log_proxy = nothing ?as ILogger
        t |> equal(log_proxy == null, true)
    }

    t |> run("non-null ?as ILogger works") @(t : T?) {
        var a = new Actor("safe-test")
        var log_proxy = a ?as ILogger
        t |> equal(log_proxy != null, true)
        unsafe { delete a; }
    }

    t |> run("Timer null ?as ITick") @(t : T?) {
        var nothing : Timer?
        var tick_proxy = nothing ?as ITick
        t |> equal(tick_proxy == null, true)
    }

    t |> run("?as dispatches correctly after null check") @(t : T?) {
        var a = new Actor("safe-dispatch")
        var tick_proxy = a ?as ITick
        if (tick_proxy != null) {
            tick_proxy->tick(0.5)
        }
        t |> equal(a.ticked, 1)
        unsafe { delete a; }
    }
}

// ═══════════════════════════════════════
// Tests: empty interface
// ═══════════════════════════════════════

[test(description = "a class can implement an interface with no methods and is and as work on it")]
def test_empty_interface(t : T?) {

    t |> run("Placeholder implements IEmpty") @(t : T?) {
        var ph = new Placeholder()
        t |> equal(ph is IEmpty, true)
        var proxy = ph as IEmpty
        t |> equal(proxy != null, true)
        unsafe { delete ph; }
    }

    t |> run("null Placeholder ?as IEmpty") @(t : T?) {
        var nothing : Placeholder?
        var proxy = nothing ?as IEmpty
        t |> equal(proxy == null, true)
    }
}

[interface]
class INamed {
    def abstract number() : int
}

[implements(INamed)]
struct Named {
    x : int
    def INamed`number() : int {
        return x
    }
}

[test(description = "a clone of a struct answers through an interface of its own")]
def test_clone_has_its_own_proxy(t : T?) {
    static_assert(!typeinfo can_copy(type<Named>), "a plain copy would share the proxy")
    var first = new Named(x = 1)
    t |> equal((first as INamed)->number(), 1)
    var second = new Named()
    *second := *first
    second.x = 2
    t |> success(second._interface_INamed.proxy == null, "a clone starts without a proxy")
    t |> equal((second as INamed)->number(), 2)
    t |> equal((first as INamed)->number(), 1)
    unsafe {
        delete first
    }
    t |> equal((second as INamed)->number(), 2)
    unsafe {
        delete second
    }
}

[test(description = "a struct finalized and cloned back into its storage gets a new proxy")]
def test_clone_back_after_finalize(t : T?) {
    var first = Named(x = 1)
    var first_ptr = unsafe(addr(first))
    t |> equal((first_ptr as INamed)->number(), 1)
    var second := first
    unsafe {
        delete first
    }
    var other = new Named(x = 9)
    t |> equal((other as INamed)->number(), 9)
    first := second
    t |> equal((first_ptr as INamed)->number(), 1)
    t |> equal((other as INamed)->number(), 9)
    unsafe {
        delete first
    }
    t |> equal((other as INamed)->number(), 9)
    unsafe {
        delete second
        delete other
    }
}

[test(description = "a clone into a struct that has a proxy keeps that proxy")]
def test_clone_over_a_used_struct(t : T?) {
    var first = new Named(x = 1)
    var second = new Named(x = 2)
    var second_named = second as INamed
    t |> equal((first as INamed)->number(), 1)
    *second := *first
    t |> success((second as INamed) == second_named, "the proxy made before the clone stays")
    unsafe {
        delete first
    }
    t |> equal(second_named->number(), 1)
    unsafe {
        delete second
    }
}

[test(description = "a move takes the proxy along and the proxy answers for the new place")]
def test_move_takes_the_proxy(t : T?) {
    var first = new Named(x = 1)
    let named = first as INamed
    var second = new Named()
    *second <- *first
    t |> success(first._interface_INamed.proxy == null)
    *first <- Named(x = 5)
    t |> success((second as INamed) == named)
    t |> equal((second as INamed)->number(), 1)
    t |> equal((first as INamed)->number(), 5)
    unsafe {
        delete first
        delete second
    }
}

[test(description = "a clone from a const struct and from a const array has interfaces of its own")]
def test_clone_from_const(t : T?) {
    let first = Named(x = 1)
    var second := first
    t |> equal((unsafe(addr(second)) as INamed)->number(), 1)
    let list <- [Named(x = 2)]
    var list_copy := list
    t |> equal((unsafe(addr(list_copy[0])) as INamed)->number(), 2)
    unsafe {
        delete second
        delete list_copy
    }
}

struct NamedList {
    items : array<Named>
}

[test(description = "structs in a growing array and in a cloned struct keep interfaces of their own")]
def test_interfaces_in_containers(t : T?) {
    var list : NamedList
    for (i in range(20)) {
        list.items |> emplace(Named(x = i))
        t |> equal((unsafe(addr(list.items[i])) as INamed)->number(), i)
    }
    var copy := list
    for (item in copy.items) {
        item.x += 100
    }
    for (item, other, i in list.items, copy.items, count()) {
        t |> equal((unsafe(addr(item)) as INamed)->number(), i)
        t |> equal((unsafe(addr(other)) as INamed)->number(), i + 100)
    }
    unsafe {
        delete list
    }
    for (other, i in copy.items, count()) {
        t |> equal((unsafe(addr(other)) as INamed)->number(), i + 100)
    }
    unsafe {
        delete copy
    }
}

[test(description = "a clone of a struct of another module deletes only its own proxy")]
def test_clone_of_a_struct_of_another_module(t : T?) {
    var first = new Sized(x = 5)
    t |> equal((first as ISized)->size(), 5)
    var second = new Sized()
    *second := *first
    unsafe {
        delete second
    }
    t |> equal((first as ISized)->size(), 5)
    unsafe {
        delete first
    }
}

[test(description = "a struct with an interface goes to an archive and to JSON and keeps the interface")]
def test_interface_after_archive_load(t : T?) {
    var value = new Sized(x = 5)
    t |> equal((value as ISized)->size(), 5)
    var data <- mem_archive_save(*value)
    value.x = 1
    t |> success(mem_archive_load(data, *value, true))
    t |> success(JV(*value) != null)
    t |> equal((value as ISized)->size(), 5)
    unsafe {
        delete value
    }
}

[interface]
class ICounted {
    def abstract count() : int
}

[implements(ICounted)]
class CountedBase {
    x : int = 3
    def CountedBase() {
        pass
    }
    def ICounted`count() : int {
        return x
    }
}

class CountedChild : CountedBase {
    def CountedChild() {
        super()
        x = 4
    }
}

[test(description = "a class whose parent implements an interface is that interface")]
def test_interface_of_a_parent_class(t : T?) {
    var child = new CountedChild()
    t |> success(child is ICounted)
    t |> equal((child as ICounted)->count(), 4)
    t |> equal((child ?as ICounted)->count(), 4)
    unsafe {
        delete child
    }
}

[implements(ICounted)]
class CountedAgain : CountedBase {
    def CountedAgain() {
        super()
    }
    def override ICounted`count() : int {
        return x * 2
    }
}

[test(description = "a class may implement an interface its parent has")]
def test_interface_implemented_again(t : T?) {
    var child = new CountedAgain()
    t |> equal((child as ICounted)->count(), 6)
    unsafe {
        delete child
    }
}

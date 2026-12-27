#include "jit_script.h"
#include "llvm_dll.h"

using namespace das;

static uint32_t g_callHookRuns = 0;
static uint32_t g_loopHookRuns = 0;
static uint32_t g_hookStopAt = 0;

static void overwriteRegisters () {
    char text[128];
    snprintf(text, sizeof(text), "%f %f %i", double(g_loopHookRuns) * 0.7, double(g_callHookRuns) / 3.0, int(g_loopHookRuns));
}

static void visitHost ( Context * context ) {
    overwriteRegisters();
    if ( g_hookStopAt && g_callHookRuns + g_loopHookRuns >= g_hookStopAt ) context->throw_error("the host stopped it");
}

extern "C" uint32_t jit_get_context_offset ( const char * slot );

void os_debug_break () { abort(); }

namespace das {
    void os_keepalive_call ( Context * context ) { g_callHookRuns ++; visitHost(context); }
    void os_keepalive_loop ( Context * context ) { g_loopHookRuns ++; visitHost(context); }
}

namespace {

const char * KEEP_ALIVE_SCRIPT = R"(
options gen2
options keep_alive = true

var g_fib_function : function<(n : int) : int64>
var g_fib_lambda : lambda<(n : int) : int64>

[export]
def setup {
    g_fib_function = @@by_pointer
    g_fib_lambda <- @(n : int) : int64 {
        return n < 2 ? int64(n) : invoke(g_fib_lambda, n - 1) + invoke(g_fib_lambda, n - 2)
    }
}

def by_pointer(n : int) : int64 {
    return n < 2 ? int64(n) : invoke(g_fib_function, n - 1) + invoke(g_fib_function, n - 2)
}

def by_name(n : int) : int64 {
    return n < 2 ? int64(n) : by_name(n - 1) + by_name(n - 2)
}

[export]
def endless_while {
    var n = 1
    while (n != 0) {
        n = n * 3 + 2
    }
}

[export]
def endless_while_continue {
    var n = 1
    while (true) {
        n = n * 3 + 2
        if (n != 0) {
            continue
        }
        break
    }
}

[export]
def endless_for {
    var n = 0l
    for (i in range64(0l, 9000000000000000000l)) {
        n ^= i
    }
    g_sink = n
}

[export]
def endless_goto {
    label 0:
    g_sink ++
    goto label 0
}

var g_sink = 0l
var g_deep = 80

[export]
def endless_by_name {
    g_sink = by_name(g_deep)
}

[export]
def endless_by_pointer {
    g_sink = by_pointer(g_deep)
}

[export]
def endless_by_lambda {
    g_sink = invoke(g_fib_lambda, g_deep)
}

[export]
def rounds(n : int) : int {
    var sum = 0
    for (i in range(n)) {
        sum += i ^ n
    }
    return sum
}

[export]
def forty_rounds(n : int) : int {
    var sum = 0
    for (i in range(40)) {
        sum += i ^ n
    }
    return sum
}

[export]
def two_hundred_rounds(n : int) : int {
    var sum = 0
    for (i in range(200)) {
        sum += i ^ n
    }
    return sum
}

[export]
def letters(n : int) : int {
    var sum = n
    for (c in "a string of some length") {
        sum = sum * 3 + c
    }
    return sum
}

[export]
def letters_and_range(n : int) : int {
    var sum = n
    for (c, i in "a string of some length", range(n)) {
        sum = sum * 3 + c + i
    }
    return sum
}

[export]
def count_only(n : int) : int {
    var sum = 0
    for (i in count()) {
        break if (i == n)
        sum ^= i * 7
    }
    return sum
}

[hint(noinline)]
def plain_callee(n : int) : int {
    return n < 0 ? -n : n * 3
}

[export]
def plain_calls(n : int) : int {
    var sum = 0
    for (i in range(n)) {
        sum ^= plain_callee(i)
    }
    return sum
}

[export]
def forty_plain_calls(n : int) : int {
    var sum = 0
    for (i in range(40)) {
        sum ^= plain_callee(i + n)
    }
    return sum
}

[export]
def forty_recursive_calls(n : int) : int64 {
    var sum = 0l
    for (i in range(40)) {
        sum += by_name(i & 1) + int64(n)
    }
    return sum
}

[hint(noinline)]
def two_levels(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range(60)) {
            sum += i ^ j * n
        }
    }
    return sum
}

[hint(noinline)]
def calls_two_levels(n : int) : int {
    return two_levels(n) + 1
}

[export]
def nest_of_two(n : int) : int {
    return two_levels(n)
}

[export]
def nest_of_three(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range(60)) {
            for (k in range(60)) {
                sum += (i ^ j) + k * n
            }
        }
    }
    return sum
}

[export]
def nest_of_three_64(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range64(0l, 60l)) {
            for (k in range64(0l, 60l)) {
                sum += (i ^ int(j)) + int(k) * n
            }
        }
    }
    return sum
}

[export]
def nest_of_three_unsigned(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in urange(0u, 60u)) {
            for (k in urange(0u, 60u)) {
                sum += (i ^ int(j)) + int(k) * n
            }
        }
    }
    return sum
}

[export]
def small_nest(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range(40)) {
            for (k in range(20)) {
                sum += (i ^ j) + k * n
            }
        }
    }
    return sum
}

[export]
def small_nest_64(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range64(0l, 40l)) {
            for (k in range64(0l, 20l)) {
                sum += (i ^ int(j)) + int(k) * n
            }
        }
    }
    return sum
}

[export]
def small_nest_of_array(n : int) : int {
    var few : int[20]
    few[3] = n
    var sum = 0
    for (i in range(60)) {
        for (j in range(40)) {
            for (x in few) {
                sum += (i ^ j) + x
            }
        }
    }
    return sum
}

def inlined_nest(rows, lanes : int) : int {
    var sum = 0
    for (i in range(rows)) {
        for (j in range(lanes)) {
            sum += i ^ j * g_deep
        }
    }
    return sum
}

[export]
def small_nest_of_parameters(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        sum ^= inlined_nest(5, 7) + i * n
    }
    return sum
}

[export]
def nest_of_long_parameters(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        sum ^= inlined_nest(40, 50) + i * n
    }
    return sum
}

[export]
def two_nests_in_one(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        for (j in range(20)) {
            for (k in range(30)) {
                sum += (i ^ j) + k * n
            }
        }
        for (j in range(20)) {
            for (k in range(30)) {
                sum ^= (i + j) * k + n
            }
        }
    }
    return sum
}

[export]
def nest_by_call(n : int) : int {
    var sum = 0
    for (i in range(60)) {
        sum ^= calls_two_levels(i + n)
    }
    return sum
}

struct Rounds {
    sum : int
    def Rounds() {
        sum = two_levels(g_deep)
    }
}

[export]
def nest_by_new(n : int) : int {
    var sum = n
    for (_ in range(60)) {
        var made = new Rounds()
        sum += made.sum
        unsafe {
            delete made
        }
    }
    return sum
}

struct Made {
    sum : int = two_levels(g_deep)
    extra : int
}

[export]
def nest_by_make(n : int) : int {
    var sum = n
    for (i in range(60)) {
        let made = Made(extra = i)
        sum += made.sum + made.extra
    }
    return sum
}

[export]
def every_loop(n : int) : int64 {
    var sum = 0l
    var numbers <- [for (i in range(n)); i * 7]
    var few : int[300]
    for (few_i, i in few, range(-100, 1000)) {
        few_i = i * 3
    }
    for (x in numbers) {
        continue if ((x & 3) == 1)
        sum = sum * 3l + int64(x)
    }
    for (x, y, i in numbers, few, count()) {
        sum ^= int64(x * i - y)
        break if (i == 290)
    }
    for (i, x in range(-100, 1000), few) {
        sum = sum * 3l + int64(x) * int64(i)
    }
    for (x in few) {
        sum += int64(x)
    }
    for (i in range(n)) {
        for (j in range64(int64(i & 3))) {
            sum += j ^ int64(i)
        }
    }
    for (c, u in "a string of some length", urange(3u, 4000000000u)) {
        sum = sum * 5l + int64(c) - int64(u)
    }
    for (_ in range(5, 5)) {
        sum = 0l
    }
    return sum
}

[export]
def kept_integers(n : int) : int64 {
    var a = 1
    var b = 2l
    var c = 3u
    var d = 4
    var e = 5
    for (i in range(n)) {
        a = a * 3 + i
        b = b * 5l + int64(a)
        c ^= uint(b)
        d += a ^ e
        e += d - i
    }
    return int64(a) ^ b ^ int64(c) ^ int64(d) ^ int64(e)
}

[hint(noinline)]
def turned(first, scale, step : vfloat8; n : int) : vfloat8 {
    var w = first
    var v = step
    for (_ in range(n)) {
        w = w * scale + step
        v = v * scale - w
    }
    return w + v * step
}

[export]
def kept_wide(n : int) : int64 {
    let w = turned(vfloat8(1.), vfloat8(0.5), vfloat8(3.), n)
    return int64(w.s0 + w.s3 * 10. + w.s4 * 100. + w.s7 * 1000.)
}

var g_make_wide : function<(n : int) : vfloat8>
var g_add_wide : function<(v : vfloat8; n : int) : int64>

[hint(noinline)]
def wide_for_invoke(wide : bool; p : vfloat8?; n : int) : int64 {
    return invoke(g_add_wide, wide ? *p : invoke(g_make_wide, n), int(invoke(g_fib_function, 1)))
}

[export]
def kept_argument(n : int) : int64 {
    g_make_wide = @@(n : int) : vfloat8 => vfloat8(float(n))
    g_add_wide = @@(v : vfloat8; n : int) : int64 => int64(v.s0) + int64(v.s7) * 1000l + int64(n)
    var wide = vfloat8(7.0)
    var sum = 0l
    for (i in range(n)) {
        unsafe {
            sum += wide_for_invoke(true, addr(wide), i)
        }
    }
    return sum
}

[export]
def kept_floats(n : int) : int64 {
    var x = 1.0
    var y = 2.0
    var u = 4.0
    for (i in range(n)) {
        x = x * 0.5 + float(i & 7)
        y = y * 0.25 + x
        u = u * 0.75 - x
    }
    return int64((x + y * 3.0 - u) * 65536.0)
}
)";

CodeOfPolicies policiesFor ( const string & driver, bool keepAlive ) {
    CodeOfPolicies policies;
    policies.keep_alive = keepAlive;
    policies.jit_enabled = !driver.empty();
    policies.jit_dll_mode = false;
    policies.jit_driver = driver;
    return policies;
}

struct KeepAliveProgram {
    unique_ptr<Context> context;

    KeepAliveProgram ( const string & driver, bool keepAlive )
        : context(simulateScript("test_jit_keep_alive.das", KEEP_ALIVE_SCRIPT, policiesFor(driver, keepAlive))) {
        for ( auto name : { "endless_while", "endless_while_continue", "endless_for", "endless_goto", "endless_by_name",
                "endless_by_pointer", "endless_by_lambda", "by_name", "by_pointer", "rounds", "forty_rounds",
                "two_hundred_rounds", "letters", "letters_and_range", "count_only", "plain_calls", "every_loop",
                "forty_plain_calls", "forty_recursive_calls", "nest_of_two", "nest_of_three", "nest_of_three_64",
                "nest_of_three_unsigned", "small_nest", "small_nest_64", "small_nest_of_array",
                "small_nest_of_parameters", "nest_of_long_parameters", "two_nests_in_one", "nest_by_call",
                "nest_by_new", "nest_by_make",
                "kept_integers", "kept_floats", "kept_wide", "kept_argument", "wide_for_invoke" } ) {
            CAPTURE(string(name));
            CHECK_EQ(context->findFunction(name)->jitFunction != nullptr, !driver.empty());
        }
        run("setup");
    }

    vec4f run ( const char * name, int32_t n = 0, uint32_t stopAt = 0 ) {
        g_callHookRuns = g_loopHookRuns = 0;
        g_hookStopAt = stopAt;
        vec4f args[1] = { cast<int32_t>::from(n) };
        context->restart();
        auto result = context->evalWithCatch(context->findFunction(name), args);
        g_hookStopAt = 0;
        return result;
    }
};

vector<string> allTiers () {
    vector<string> drivers = { "" };
#if defined(DAS_ARCH_X64)
    drivers.push_back(getDasRoot() + "/modules/dasAsm/asm/just_in_time_x64_asm.das");
#endif
    if ( hasLlvmDll(getDasRoot()) ) drivers.push_back(getDasRoot() + "/daslib/just_in_time.das");
    return drivers;
}

}

TEST_CASE("keep_alive: a host's hook stops a loop, a goto and a recursion that do not end, in every tier") {
    for ( const auto & driver : allTiers() ) {
        CAPTURE(driver);
        KeepAliveProgram app(driver, true);
        struct Row { const char * name; bool byCall; };
        for ( auto row : { Row{"endless_while", false}, Row{"endless_while_continue", false}, Row{"endless_for", false},
                Row{"endless_goto", true}, Row{"endless_by_name", true}, Row{"endless_by_pointer", true},
                Row{"endless_by_lambda", true} } ) {
            CAPTURE(string(row.name));
            app.run(row.name, 0, 5);
            REQUIRE(app.context->getException());
            CHECK_NE(string(app.context->getException()).find("the host stopped it"), string::npos);
            CHECK_EQ(g_callHookRuns + g_loopHookRuns, 5);
            CHECK_EQ(g_callHookRuns, driver.empty() && row.byCall ? 5 : 0);
        }
    }
}

TEST_CASE("keep_alive: every tier calls the hook once in 256 rounds, native code finds every register as it was, and without the policy nothing calls it") {
    for ( const auto & driver : allTiers() ) {
        CAPTURE(driver);
        KeepAliveProgram app(driver, true);
        KeepAliveProgram plain(driver, false);
        app.context->keepAliveLeft = Context::KEEP_ALIVE_ROUNDS;
        auto sum = cast<int32_t>::to(app.run("rounds", 1000));
        CHECK_EQ(g_loopHookRuns, 3);
        CHECK_EQ(g_callHookRuns, 0);
        CHECK_EQ(app.context->keepAliveLeft, 256 - (1000 - 3 * 256));
        CHECK_EQ(cast<int32_t>::to(plain.run("rounds", 1000)), sum);
        CHECK_EQ(g_loopHookRuns, 0);
        CHECK_EQ(plain.context->keepAliveLeft, 256);
        app.context->keepAliveLeft = Context::KEEP_ALIVE_ROUNDS;
        uint32_t hookRuns = 0;
        for ( uint32_t calls = 1; calls <= 4; ++calls ) {
            CAPTURE(calls);
            app.run("two_hundred_rounds");
            hookRuns += g_loopHookRuns;
            CHECK_EQ(hookRuns, calls * 200 / Context::KEEP_ALIVE_ROUNDS);
        }
        for ( auto name : { "kept_integers", "kept_floats", "kept_wide", "kept_argument" } ) {
            CAPTURE(string(name));
            auto kept = cast<int64_t>::to(app.run(name, 700));
            CHECK_GE(g_callHookRuns + g_loopHookRuns, 2);
            CHECK_EQ(cast<int64_t>::to(plain.run(name, 700)), kept);
        }
    }
}

TEST_CASE("keep_alive: every tier counts a round of any loop, dasLLVM a short constant one only when its nest is large, and no call of a function that cannot recurse") {
    struct Row { const char * name; int32_t n; uint32_t rounds, llvmRounds; };
    const uint32_t two = 60 + 60 * 60, three = 60 + 60 * two, small = 60 + 60 * (40 + 40 * 20);
    for ( const auto & driver : allTiers() ) {
        CAPTURE(driver);
        bool isLlvm = !driver.empty() && driver.find("x64_asm") == string::npos;
        KeepAliveProgram app(driver, true);
        for ( auto row : { Row{"letters", 5, 23, 23}, Row{"letters_and_range", 1000, 23, 23},
                Row{"rounds", 40, 40, 40}, Row{"two_hundred_rounds", 5, 200, 200}, Row{"plain_calls", 100, 100, 100},
                Row{"forty_rounds", 5, 40, 0}, Row{"forty_plain_calls", 5, 40, 0},
                Row{"forty_recursive_calls", 5, 80, 40},
                Row{"nest_of_two", 5, two, 0},
                Row{"nest_of_three", 5, three, 60},
                Row{"nest_of_three_64", 5, three, 60},
                Row{"nest_of_three_unsigned", 5, three, 60},
                Row{"small_nest", 5, small, 0},
                Row{"small_nest_64", 5, small, 0},
                Row{"small_nest_of_array", 5, small, 0},
                Row{"small_nest_of_parameters", 5, 60 + 60 * (5 + 5 * 7), 0},
                Row{"nest_of_long_parameters", 5, 60 + 60 * (40 + 40 * 50), 60 * (40 + 40 * 50)},
                Row{"two_nests_in_one", 5, 60 + 60 * 2 * (20 + 20 * 30), 60},
                Row{"nest_by_call", 5, three, 60},
                Row{"nest_by_new", 5, three, 60},
                Row{"nest_by_make", 5, three, 60} } ) {
            CAPTURE(string(row.name));
            app.context->keepAliveLeft = Context::KEEP_ALIVE_ROUNDS;
            app.run(row.name, row.n);
            CHECK_EQ((g_loopHookRuns + 1) * Context::KEEP_ALIVE_ROUNDS - app.context->keepAliveLeft, isLlvm ? row.llvmRounds : row.rounds);
            CHECK_EQ(g_callHookRuns, 0);
        }
        bool countsRoundThatBreaks = driver.empty();
        app.context->keepAliveLeft = Context::KEEP_ALIVE_ROUNDS;
        app.run("count_only", 40);
        CHECK_EQ(Context::KEEP_ALIVE_ROUNDS - app.context->keepAliveLeft, countsRoundThatBreaks ? 41 : 40);
    }
}

TEST_CASE("keep_alive: a program built for another target finds the count by its name") {
    CHECK_EQ(jit_get_context_offset("keepAliveLeft"), uint32_t(offsetof(Context, keepAliveLeft)));
}

TEST_CASE("keep_alive: every kind of loop makes the same rounds with the policy as without") {
    KeepAliveProgram interpreted("", false);
    for ( const auto & driver : allTiers() ) {
        CAPTURE(driver);
        KeepAliveProgram app(driver, true);
        for ( int32_t n : { 0, 1, 255, 256, 257, 700 } ) {
            CAPTURE(n);
            auto sum = cast<int64_t>::to(interpreted.run("every_loop", n));
            CHECK_FALSE(interpreted.context->getException());
            CHECK_EQ(g_callHookRuns + g_loopHookRuns, 0);
            CHECK_EQ(cast<int64_t>::to(app.run("every_loop", n)), sum);
            CHECK_FALSE(app.context->getException());
        }
    }
}

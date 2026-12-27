#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/dyn_modules.h"
#include "daScript/misc/das_root.h"
#include "llvm_dll.h"

using namespace das;

struct HeapUse {
    uint64_t heap = 0;
    uint64_t strings = 0;
};

static const char * const SHAPES = R"(
[never_inline]
def private checked_half(value : int) : int {
    verify(value >= 0, "a negative value")
    return value / 2
}

[never_inline]
def private wave(at : float4) : float4 => sin(at) * exp2(at * 0.25) + float4(int4(at))

[export]
def shapes(count : int) : int {
    var total = 0
    var names : table<int; int>
    for (k in range(count)) {
        names |> insert(k, checked_half(k))
    } finally {
        total ++
    }
    var order <- [for (k in range(count)); count - k]
    sort(order) $(a, b) {
        let less = a < b
        total += less ? 1 : 0
        return less
    }
    for (k, v in keys(names), values(names)) {
        total += k * v + order[k]
    }
    let at = wave(float4(float(count)))
    total += int(float(float16(at.x)) + at.y)
    let halves <- [for (k in range(count)); float16(float(k))]
    var chain = 0.0
    for (half in halves) {
        chain = chain * 0.5 + float(half)
    }
    total += int(chain)
    let lanes = byte16(count) * byte16(3) + byte16(1)
    total += int(lanes.x)
    try {
        total += order[count]
    } recover {
        total += 100
    }
    unsafe {
        if (total > 0) {
            goto label 1
        }
        total = -1
        label 1:
        total ++
    }
    return total
}
)";

static string reloadedProgram() {
    TextWriter source;
    source << "options gen2\nrequire math\n";
    for ( int i = 0; i != 20; ++i ) {
        source << "[never_inline]\ndef private step" << i << "(var seen : array<string>; value : int) : int {\n"
               << "    if (value == " << i << ") {\n        panic(\"at {value}\")\n    }\n"
               << "    seen |> push(\"{value} of " << i << "\")\n    return length(seen)\n}\n"
               << "[export]\ndef run" << i << "(count : int; at : float3) : int {\n"
               << "    var seen : array<string>\n    var sum = int(dot(at, at))\n"
               << "    for (k in range(count)) {\n        sum += step" << i << "(seen, k)\n    }\n"
               << "    return sum\n}\n";
    }
    source << SHAPES;
    return source.str();
}

static const char * const ASM_DRIVER = "/modules/dasAsm/asm/just_in_time_x64_asm.das";

static unique_ptr<Context> loadUnderJit ( const string & name, const string & text, const string & driver, bool saved, bool debugInfo = false ) {
    auto fileName = getDasRoot() + "/tests-cpp/small/" + name;
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    REQUIRE_MESSAGE(require_dynamic_modules(fAccess, getDasRoot(), getDasRoot(), {}, logs), logs.str());
    fAccess->setFileInfo(fileName, make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    policies.jit_dll_mode = saved;
    policies.jit_debug_info = debugInfo;
    policies.jit_driver = getDasRoot() + driver;
    ModuleGroup libGroup;
    auto program = compileDaScript(fileName, fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto ctx = make_unique<Context>(program->getContextStackSize());
    REQUIRE_MESSAGE(program->simulate(*ctx, logs), logs.str());
    return ctx;
}

static HeapUse reload ( const string & text, const string & driver, const vector<string> & jitModules, bool saved, bool debugInfo ) {
    auto ctx = loadUnderJit("test_jit_reload_heap.das", text, driver, saved, debugInfo);
    REQUIRE(ctx->findFunction("run0")->jitFunction);
    REQUIRE(ctx->findFunction("shapes")->jitFunction);
    HeapUse use;
    for ( auto & name : jitModules ) {
        auto mod = Module::require(name);
        REQUIRE(mod);
        REQUIRE(mod->macroContext);
        use.heap += mod->macroContext->heap->bytesAllocated();
        use.strings += mod->macroContext->stringHeap->bytesAllocated();
    }
    return use;
}

static void checkReloadsLeaveNothing ( const string & driver, const vector<string> & jitModules, bool saved, bool debugInfo ) {
    const uint64_t maxStringsPerReload = 1024;
    auto text = reloadedProgram();
    reload(text, driver, jitModules, saved, debugInfo);
    auto before = reload(text, driver, jitModules, saved, debugInfo);
    for ( int i = 1; i != 4; ++i ) {
        auto after = reload(text, driver, jitModules, saved, debugInfo);
        CHECK_EQ(after.heap, before.heap);
        CHECK_LE(after.strings, before.strings + i * maxStringsPerReload);
    }
}

#ifdef DAS_ARCH_X64

TEST_CASE("jit: a reload of a program leaves nothing in the heap of the dasAsm JIT, compiled anew or loaded from the saved code") {
    for ( bool saved : { false, true } ) {
        CAPTURE(saved);
        checkReloadsLeaveNothing(ASM_DRIVER, { "jit_x64_link", "jit_x64_blob" }, saved, false);
    }
}

#endif

TEST_CASE("jit: a reload of a program leaves nothing in the heap of the LLVM JIT that compiles in memory, with debug info and without") {
    if ( !hasLlvmDll(getDasRoot()) ) {
        MESSAGE("no lib/LLVM.dll in this build tree - skipping the LLVM JIT reload test");
        return;
    }
    for ( bool debugInfo : { false, true } ) {
        CAPTURE(debugInfo);
        checkReloadsLeaveNothing("/daslib/just_in_time.das", { "llvm_jit_link" }, false, debugInfo);
    }
}

#if DAS_LINUX64

extern "C" const void * _Unwind_Find_FDE ( void * pc, void * bases );

static bool hasFrame ( void * code ) {
    void * bases[3];
    return _Unwind_Find_FDE(code, bases) != nullptr;
}

TEST_CASE("jit: native code and its frames live as long as the last context that shares them") {
    string text = R"(
options gen2
def private hit(value : int) : int {
    if (value == 3) {
        panic("three")
    }
    return value
}
[export]
def run() : int {
    var sum = 0
    for (i in range(5)) {
        try {
            sum += hit(i)
        } recover {
            sum += 100
        }
    }
    return sum
}
)";
    auto load = [&]( bool saved ) {
        auto ctx = loadUnderJit("test_jit_code_released.das", text, ASM_DRIVER, saved);
        auto code = ctx->findFunction("run")->jitFunction;
        REQUIRE(code);
        CHECK(hasFrame(code));
        auto clone = make_unique<Context>(*ctx, uint32_t(ContextCategory::none));
        ctx.reset();
        CHECK(hasFrame(code));
        CHECK_EQ(cast<int32_t>::to(clone->evalWithCatch(clone->findFunction("run"), nullptr)), 107);
        CHECK_FALSE(clone->getException());
        clone.reset();
        CHECK_FALSE(hasFrame(code));
    };
    for ( int i = 0; i != 3; ++i ) {
        load(false);
        load(true);
    }
}

#endif

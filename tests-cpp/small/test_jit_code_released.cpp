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

static string twentyFunctionSource() {
    TextWriter source;
    source << "options gen2\nrequire math\n";
    for ( int i = 0; i != 20; ++i ) {
        source << "def private step" << i << "(var seen : array<string>; value : int) : int {\n"
               << "    if (value == " << i << ") {\n        panic(\"at {value}\")\n    }\n"
               << "    seen |> push(\"{value} of " << i << "\")\n    return length(seen)\n}\n"
               << "[export]\ndef run" << i << "(count : int; at : float3) : int {\n"
               << "    var seen : array<string>\n    var sum = int(dot(at, at))\n"
               << "    for (k in range(count)) {\n        sum += step" << i << "(seen, k)\n    }\n"
               << "    return sum\n}\n";
    }
    return source.str();
}

static unique_ptr<Context> loadUnderJit ( const string & name, const string & text, const string & driver, bool saved ) {
    auto fileName = getDasRoot() + "/tests-cpp/small/" + name;
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    REQUIRE_MESSAGE(require_dynamic_modules(fAccess, getDasRoot(), getDasRoot(), {}, logs), logs.str());
    fAccess->setFileInfo(fileName, make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    policies.jit_dll_mode = saved;
    policies.jit_driver = getDasRoot() + driver;
    ModuleGroup libGroup;
    auto program = compileDaScript(fileName, fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto ctx = make_unique<Context>(program->getContextStackSize());
    REQUIRE_MESSAGE(program->simulate(*ctx, logs), logs.str());
    return ctx;
}

static HeapUse heapAfterReload ( const string & text, const string & driver, const string & jitModule, bool saved ) {
    auto ctx = loadUnderJit("test_jit_reload_heap.das", text, driver, saved);
    REQUIRE(ctx->findFunction("run0")->jitFunction);
    auto mod = Module::require(jitModule);
    REQUIRE(mod);
    REQUIRE(mod->macroContext);
    return { mod->macroContext->heap->bytesAllocated(), mod->macroContext->stringHeap->bytesAllocated() };
}

static void checkReloadsDoNotGrowHeap ( const string & driver, const string & jitModule, bool saved ) {
    auto text = twentyFunctionSource();
    heapAfterReload(text, driver, jitModule, saved);
    auto settled = heapAfterReload(text, driver, jitModule, saved);
    for ( int i = 0; i != 3; ++i ) {
        auto next = heapAfterReload(text, driver, jitModule, saved);
        CHECK_EQ(next.heap, settled.heap);
        CHECK_EQ(next.strings, settled.strings);
    }
}

#ifdef DAS_ARCH_X64

static const char * const ASM_DRIVER = "/modules/dasAsm/asm/just_in_time_x64_asm.das";

TEST_CASE("jit: a reload of a program does not grow the heap of the dasAsm JIT, compiled anew or loaded from the saved code") {
    for ( bool saved : { false, true } ) {
        CAPTURE(saved);
        checkReloadsDoNotGrowHeap(ASM_DRIVER, "jit_x64_link", saved);
    }
}

#endif

TEST_CASE("jit: a reload of a program does not grow the heap of the LLVM JIT that compiles in memory") {
    if ( !hasLlvmDll(getDasRoot()) ) {
        MESSAGE("no lib/LLVM.dll in this build tree - skipping the LLVM JIT reload test");
        return;
    }
    checkReloadsDoNotGrowHeap("/daslib/just_in_time.das", "llvm_jit_link", false);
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

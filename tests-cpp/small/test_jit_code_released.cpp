#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/dyn_modules.h"
#include "daScript/misc/das_root.h"

#if DAS_LINUX64

using namespace das;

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
    auto fileName = getDasRoot() + "/tests-cpp/small/test_jit_code_released.das";
    auto load = [&]( bool saved ) {
        auto fAccess = make_smart<FsFileAccess>();
        TextWriter logs;
        REQUIRE_MESSAGE(require_dynamic_modules(fAccess, getDasRoot(), getDasRoot(), {}, logs), logs.str());
        fAccess->setFileInfo(fileName, make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
        CodeOfPolicies policies;
        policies.jit_enabled = true;
        policies.jit_dll_mode = saved;
        policies.jit_driver = getDasRoot() + "/modules/dasAsm/asm/just_in_time_x64_asm.das";
        ModuleGroup libGroup;
        auto program = compileDaScript(fileName, fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        auto ctx = make_unique<Context>(program->getContextStackSize());
        REQUIRE_MESSAGE(program->simulate(*ctx, logs), logs.str());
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

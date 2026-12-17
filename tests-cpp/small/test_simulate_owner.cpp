#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/misc/das_root.h"
#include "daScript/simulate/aot_builtin_jit.h"

using namespace das;

namespace {
    const char * const OWNER_PROBE = "test_simulate_owner_probe";

    const char * const DAS_TAKES =
        "options gen2\n"
        "module test_simulate_owner_takes\n"
        "require daslib/ast_boost\n"
        "[simulate_macro(name = \"owner_takes\")]\n"
        "class OwnerTakes : AstSimulateMacro {\n"
        "    def override simulateFunctions(prog : Program?; var ctx : Context?) : bool {\n"
        "        return true\n"
        "    }\n"
        "}\n";

    const char * const DAS_DECLINES =
        "options gen2\n"
        "module test_simulate_owner_declines\n"
        "require daslib/ast_boost\n"
        "[simulate_macro(name = \"owner_declines\")]\n"
        "class OwnerDeclines : AstSimulateMacro {\n"
        "    def override simulate(prog : Program?; var ctx : Context?) : bool {\n"
        "        return true\n"
        "    }\n"
        "}\n";

    vec4f nativeAnswer ( Context *, vec4f *, void * ) {
        return cast<int32_t>::from(42);
    }

    vec4f nativeOverAnswer ( Context *, vec4f *, void * ) {
        return cast<int32_t>::from(99);
    }

    struct OwnerProbe : SimulateMacro {
        OwnerProbe ( const string & n ) : SimulateMacro(n) {}
        bool            takes = false;
        int             asked = 0;
        int             withCode = 0;
        SimFunction *   table = nullptr;
        virtual bool simulateFunctions ( Program *, Context * ctx ) override {
            asked ++;
            table = ctx->getFunction(0);
            for ( int i=0, is=ctx->getTotalFunctions(); i!=is; ++i ) {
                auto fn = ctx->getFunction(i);
                if ( fn->code ) withCode ++;
                if ( takes && strcmp(fn->name, "answer")==0 ) {
                    das_instrument_jit((void *) &nativeAnswer, Func(fn), LineInfo(), *ctx);
                }
            }
            return takes;
        }
        void reset ( bool t ) {
            takes = t;
            asked = withCode = 0;
            table = nullptr;
        }
    };

    OwnerProbe * g_first = nullptr;
    OwnerProbe * g_second = nullptr;

    struct Module_SimulateOwnerProbe : Module {
        Module_SimulateOwnerProbe () : Module(OWNER_PROBE) {
            simulateMacros.emplace_back(g_first = new OwnerProbe("first"));
            simulateMacros.emplace_back(g_second = new OwnerProbe("second"));
        }
    };

    void resetOwnerProbes ( bool first, bool second ) {
        if ( !g_first ) (new Module_SimulateOwnerProbe())->freeze();
        g_first->reset(first);
        g_second->reset(second);
    }

    uint64_t aotHashOf ( const ProgramPtr & program, const char * name ) {
        Function * found = nullptr;
        program->thisModule->functions.foreach([&]( auto fn ) {
            if ( fn->name == name ) found = fn;
        });
        REQUIRE(found);
        CHECK_EQ(program->hashOf(found) == 0, getFunctionAotHash(program.get(), found) == 0);
        return getFunctionAotHash(program.get(), found);
    }

    int32_t callInt ( Context & ctx, const char * name ) {
        auto fn = ctx.findFunction(name);
        REQUIRE(fn);
        auto res = ctx.evalWithCatch(fn, nullptr);
        REQUIRE_MESSAGE(!ctx.getException(), ctx.getException());
        return cast<int32_t>::to(res);
    }

    ProgramPtr compileOwnerRoot ( ModuleGroup & libGroup, bool aot, const char * dasModule = nullptr, const char * dasText = nullptr ) {
        auto fAccess = make_smart<FsFileAccess>();
        auto dir = getDasRoot() + "/tests-cpp/small/";
        string root = "options gen2\nrequire test_simulate_owner_probe\n";
        if ( dasModule ) {
            root += string("require ") + dasModule + "\n";
            fAccess->setFileInfo(dir + dasModule + ".das", make_unique<TextFileInfo>(dasText, uint32_t(strlen(dasText)), false));
        }
        root += "def twice(a : int) : int {\n    return a * 2\n}\n"
            "[export]\ndef answer() : int {\n    return 1\n}\n"
            "[export]\ndef other() : int {\n    return twice(3) + 1\n}\n";
        fAccess->setFileInfo(dir + "test_simulate_owner_root.das", make_unique<TextFileInfo>(root.c_str(), uint32_t(root.size()), false));
        TextWriter logs;
        CodeOfPolicies policies;
        policies.aot = aot;
        policies.keep_symbol_tables = true;
        auto program = compileDaScript(dir + "test_simulate_owner_root.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        return program;
    }
}

TEST_CASE("simulate owner: the first macro that takes a context is asked before any body, the rest are not asked, its functions are never simulated, the table stays where it was, no function has a semantic hash, and remove_jit takes code instrumented over the owner's back to the owner's") {
    resetOwnerProbes(true, true);
    ModuleGroup libGroup;
    auto program = compileOwnerRoot(libGroup, false);
    CHECK_EQ(g_first->asked, 0);
    Context ctx(program->getContextStackSize());
    TextWriter logs;
    REQUIRE_MESSAGE(program->simulate(ctx, logs), logs.str());
    CHECK_EQ(g_first->asked, 1);
    CHECK_EQ(g_first->withCode, 0);
    CHECK_EQ(g_second->asked, 0);
    CHECK_EQ(ctx.getFunction(0), g_first->table);
    CHECK_EQ(callInt(ctx, "answer"), 42);
    CHECK_EQ(callInt(ctx, "other"), 7);
    auto answer = ctx.findFunction("answer");
    CHECK(das_is_jit_function(Func(answer)));
    CHECK_FALSE(das_remove_jit(Func(answer)));
    CHECK_EQ(callInt(ctx, "answer"), 42);
    LineInfo over;
    over.line = 7;
    REQUIRE(das_instrument_jit((void *) &nativeOverAnswer, Func(answer), over, ctx));
    CHECK_EQ(callInt(ctx, "answer"), 99);
    CHECK_EQ(answer->getLineInfo()->line, 7);
    CHECK(das_remove_jit(Func(answer)));
    CHECK_EQ(callInt(ctx, "answer"), 42);
    CHECK_EQ(answer->getLineInfo()->line, 0);
    CHECK_FALSE(das_remove_jit(Func(answer)));
    CHECK_EQ(aotHashOf(program, "answer"), 0);
    CHECK_EQ(aotHashOf(program, "other"), 0);
}

TEST_CASE("simulate owner: with no macro taking the context every macro is asked, every body is simulated and the code is relocated, and remove_jit puts back a body that exists") {
    resetOwnerProbes(false, false);
    ModuleGroup libGroup;
    auto program = compileOwnerRoot(libGroup, false);
    Context ctx(program->getContextStackSize());
    TextWriter logs;
    REQUIRE_MESSAGE(program->simulate(ctx, logs), logs.str());
    CHECK_EQ(g_first->asked, 1);
    CHECK_EQ(g_second->asked, 1);
    CHECK_NE(ctx.getFunction(0), g_first->table);
    CHECK_EQ(callInt(ctx, "answer"), 1);
    CHECK_NE(aotHashOf(program, "answer"), 0);
    CHECK_NE(aotHashOf(program, "other"), 0);
    auto answer = ctx.findFunction("answer");
    REQUIRE(das_instrument_jit((void *) &nativeAnswer, Func(answer), LineInfo(), ctx));
    CHECK_EQ(callInt(ctx, "answer"), 42);
    CHECK(das_remove_jit(Func(answer)));
    CHECK_EQ(callInt(ctx, "answer"), 1);
}

TEST_CASE("simulate owner: under policies.aot the macros are asked first, and the one that takes the context keeps it from the C++ link") {
    resetOwnerProbes(true, true);
    ModuleGroup libGroup;
    auto program = compileOwnerRoot(libGroup, true);
    Context ctx(program->getContextStackSize());
    TextWriter logs;
    REQUIRE_MESSAGE(program->simulate(ctx, logs), logs.str());
    CHECK_EQ(g_first->asked, 1);
    CHECK_EQ(g_second->asked, 0);
    CHECK_EQ(ctx.getFunction(0), g_first->table);
    CHECK_EQ(callInt(ctx, "answer"), 42);
}

TEST_CASE("simulate owner: a das macro that answers true from simulateFunctions owns the context, and one that leaves the method out owns nothing") {
    {
        resetOwnerProbes(false, false);
        ModuleGroup libGroup;
        auto program = compileOwnerRoot(libGroup, false, "test_simulate_owner_takes", DAS_TAKES);
        Context ctx(program->getContextStackSize());
        TextWriter logs;
        REQUIRE_MESSAGE(program->simulate(ctx, logs), logs.str());
        REQUIRE_GE(g_first->asked, 1);
        CHECK_EQ(ctx.getFunction(0), g_first->table);
        CHECK_EQ(callInt(ctx, "answer"), 1);
    }
    {
        resetOwnerProbes(false, false);
        ModuleGroup libGroup;
        auto program = compileOwnerRoot(libGroup, false, "test_simulate_owner_declines", DAS_DECLINES);
        Context ctx(program->getContextStackSize());
        TextWriter logs;
        REQUIRE_MESSAGE(program->simulate(ctx, logs), logs.str());
        REQUIRE_GE(g_first->asked, 1);
        CHECK_NE(ctx.getFunction(0), g_first->table);
        CHECK_EQ(callInt(ctx, "answer"), 1);
    }
}

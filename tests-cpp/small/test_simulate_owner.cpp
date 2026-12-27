#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/misc/das_root.h"
#include "daScript/simulate/aot_builtin_jit.h"

#include <chrono>
#include <future>
#include <thread>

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

static const pair<string, string> COLLECT_SOURCES[] = {
        { "test_collected_macro", R"(
options gen2
module test_collected_macro public
require daslib/ast_boost
require daslib/rtti
[simulate_macro]
class FailsForRefused : AstSimulateMacro {
    def override simulate(prog : Program?; ctx : Context?) : bool {
        return prog.thisModuleName != "test_refused_root"
    }
}
[reader_macro(name = "collected_text")]
class CollectedText : AstReaderMacro {
    def override suffix(prog : ProgramPtr; mod : Module?; expr : ExprReader?; info : LineInfo; var outLine : int&; var outFile : FileInfo?&) : string {
        return "written at {int(info.line)}"
    }
}
)" },
        { "test_uncollected_macro", R"(
options gen2
module test_uncollected_macro public
require daslib/ast_boost
require test_collected_macro
[function_macro(name = "left_alone")]
class LeftAlone : AstFunctionAnnotation {}
)" },
        { "test_accepted_root", R"(
options gen2
module test_accepted_root
require test_uncollected_macro
def private twice(value : int) => value * 2
[export, left_alone]
def run() : int => twice(21)
)" },
        { "test_refused_root", R"(
options gen2
module test_refused_root
require test_uncollected_macro
[export]
def run() : int => 1
)" },
        { "test_init_cycle_root", R"(
options gen2
module test_init_cycle_root
require test_uncollected_macro
[init(tag = "first", after = "second")]
def first() {
    pass
}
[init(tag = "second", after = "first")]
def second() {
    pass
}
)" } };

static ProgramPtr compileCollectRoot ( const string & rootName, ModuleGroup & libGroup, TextWriter & logs ) {
    auto dir = getDasRoot() + "/tests-cpp/small/";
    auto fAccess = make_smart<FsFileAccess>();
    for ( auto & [name, text] : COLLECT_SOURCES ) {
        fAccess->setFileInfo(dir + name + ".das", make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
    }
    auto program = compileDaScript(dir + rootName + ".das", fAccess, logs, libGroup);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    return program;
}

static Context & macroContextOf ( ModuleGroup & libGroup, const char * name ) {
    auto mod = libGroup.findModule(name);
    REQUIRE(mod);
    REQUIRE(mod->macroContext);
    return *mod->macroContext;
}

TEST_CASE("simulate macros: a simulate collects the heap of their macro context once, on success, on a macro that fails and on an init cycle, and a compile does not") {
    for ( string rootName : { "test_accepted_root", "test_refused_root", "test_init_cycle_root" } ) {
        CAPTURE(rootName);
        TextWriter logs;
        ModuleGroup libGroup;
        auto program = compileCollectRoot(rootName, libGroup, logs);
        auto & collected = macroContextOf(libGroup, "test_collected_macro");
        CHECK_EQ(collected.gcCollections, 0);
        Context ctx(program->getContextStackSize());
        CHECK_EQ(program->simulate(ctx, logs), rootName == "test_accepted_root");
        CHECK_EQ(collected.gcCollections, 1);
        CHECK_EQ(macroContextOf(libGroup, "test_uncollected_macro").gcCollections, 0);
    }
}

TEST_CASE("simulate macros: a collect leaves alone a macro context that code is inside of, on this thread or on another, and does not wait for it") {
    TextWriter logs;
    ModuleGroup libGroup;
    auto program = compileCollectRoot("test_accepted_root", libGroup, logs);
    auto mod = libGroup.findModule("test_collected_macro");
    auto & macros = macroContextOf(libGroup, "test_collected_macro");
    macros.threadlock_context([&]() { mod->collectMacroHeap(); });
    CHECK_EQ(macros.gcCollections, 0);
    std::promise<void> held, tried;
    std::thread holder([&]() {
        lock_guard<recursive_mutex> guard(*macros.contextMutex);
        held.set_value();
        tried.get_future().wait_for(std::chrono::seconds(5));
    });
    held.get_future().wait();
    mod->collectMacroHeap();
    CHECK_EQ(macros.gcCollections, 0);
    tried.set_value();
    holder.join();
    mod->collectMacroHeap();
    CHECK_EQ(macros.gcCollections, 1);
}

TEST_CASE("reader macros: the text a suffix returns is not on the heap of its macro context, so a collect leaves it") {
    TextWriter logs;
    ModuleGroup libGroup;
    auto program = compileCollectRoot("test_accepted_root", libGroup, logs);
    auto mod = libGroup.findModule("test_collected_macro");
    auto reader = mod->findReaderMacro("collected_text");
    REQUIRE(reader);
    int nextLine = 0;
    FileInfo * nextFile = nullptr;
    LineInfo at;
    at.line = 7;
    auto text = reader->suffix(program.get(), program->thisModule.get(), nullptr, nextLine, nextFile, at);
    REQUIRE(text);
    auto & macros = macroContextOf(libGroup, "test_collected_macro");
    bool onMacroHeap = false;
    macros.stringHeap->forEachString([&]( const char * held ) { onMacroHeap |= held == text; });
    CHECK_FALSE(onMacroHeap);
    mod->collectMacroHeap();
    CHECK_EQ(macros.gcCollections, 1);
    CHECK_EQ(string(text), "written at 7");
}

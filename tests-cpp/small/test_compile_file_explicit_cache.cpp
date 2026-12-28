#include <doctest/doctest.h>

#include "daScript/daScript.h"
#include "daScript/ast/ast_serializer.h"
#include "daScript/simulate/aot.h"
#include "daScript/simulate/aot_builtin_fio.h"
#include "daScript/simulate/aot_builtin_rtti.h"

#include <stdexcept>

using namespace das;

#if !DAS_NO_FILEIO
namespace {

struct ExplicitCacheFixture {
    Context context { 65536 };
    string dir;
    ExplicitCacheFixture () {
        context.setup(0, 0, CodeOfPolicies(), AnnotationArgumentList());
        char * error = nullptr;
        auto path = builtin_fs_create_temp_directory(
            "das_explicit_cache", error, &context, nullptr);
        REQUIRE_MESSAGE(path != nullptr, (error ? error : "no temp path"));
        dir = path;
    }
    ~ExplicitCacheFixture () {
        char * error = nullptr;
        CHECK(builtin_rmdir_rec_ec(dir.c_str(), error, &context, nullptr));
    }
    template <typename Callback>
    string compile ( const string & file, const string & cache,
            FileAccessPtr access, ModuleGroup & group,
            Callback && callback, bool noopt = false ) {
        das_stack_prologue frame(&context, 256, "explicit_cache_callback");
        bool invoked = false;
        string inBlock;
        auto onCompiled = [&](bool ok, ProgramPtr program, string * issues) {
            invoked = true;
            inBlock = rtti_builtin_module_cache_verdict(group, &context, nullptr);
            callback(ok, program, *issues);
        };
        das_make_block<void,bool,ProgramPtr,string *> block(
            &context, uint32_t(sizeof(Prologue)), 0, nullptr, onCompiled);
        CodeOfPolicies policies;
        policies.ignore_shared_modules = true;
        policies.no_optimizations = noopt;
        string verdict = rtti_builtin_compile_file_cached(
            const_cast<char *>(file.c_str()), access, &group, policies,
            const_cast<char *>(cache.c_str()), block, &context, nullptr);
        if ( invoked ) CHECK(inBlock == verdict);
        return verdict;
    }
};

struct ThrowingFileAccess : FsFileAccess {
    FileInfo * getNewFileInfo ( const string & ) override {
        throw std::runtime_error("explicit cache compile failure");
    }
};

struct ExplicitCacheLocation : FunctionAnnotation {
    FileInfoPtr source = make_unique<FileInfo>();
    ExplicitCacheLocation () : FunctionAnnotation("explicit_cache_location") {
        source->name = "generated-explicit-cache-location";
    }
    bool apply ( const FunctionPtr & function, ModuleGroup &,
            AnnotationArgumentList &, string & ) override {
        function->at.fileInfo = source.get();
        function->at.line = 17;
        function->at.last_line = 17;
        return true;
    }
    bool finalize ( const FunctionPtr &, ModuleGroup &,
            AnnotationArgumentList &, const AnnotationArgumentList &,
            string & ) override {
        return true;
    }
    bool apply ( ExprBlock *, ModuleGroup &, AnnotationArgumentList &,
            string & ) override {
        return false;
    }
    bool finalize ( ExprBlock *, ModuleGroup &, AnnotationArgumentList &,
            const AnnotationArgumentList &, string & ) override {
        return false;
    }
};

struct LocationRegistration {
    Module module { "explicit_cache_test" };
    ExplicitCacheLocation * annotation = new ExplicitCacheLocation();
    LocationRegistration () {
        module.addAnnotation(annotation);
        module.gc_collect(&gc_root::gc_get_thread_root());
    }
};

FileInfo * checkLocation ( const ProgramPtr & program,
        const ExplicitCacheLocation & annotation ) {
    auto function = program->thisModule->findUniqueFunction("probe");
    REQUIRE(function != nullptr);
    REQUIRE(function->at.fileInfo != nullptr);
    CHECK(function->at.fileInfo != annotation.source.get());
    CHECK(function->at.fileInfo->name == annotation.source->name);
    CHECK(function->at.line == 17);
    CHECK_FALSE(function->at.describe().empty());
    return function->at.fileInfo;
}

void serveText ( FsFileAccess & access, const string & name, const char * text ) {
    access.setFileInfo(name, make_unique<TextFileInfo>(
        text, uint32_t(strlen(text)), false));
}

int32_t runProbe ( const ProgramPtr & program ) {
    TextPrinter logs;
    Context context(program->getContextStackSize());
    REQUIRE(program->simulate(context, logs));
    auto probe = context.findFunction("probe");
    REQUIRE(probe != nullptr);
    auto result = context.evalWithCatch(probe, nullptr);
    CHECK(context.getException() == nullptr);
    return cast<int32_t>::to(result);
}

}

TEST_CASE("explicit compile_file cache: verdicts, failed writes and nested compiles") {
    ExplicitCacheFixture fixture;
    auto file = getDasRoot() + "/tests-cpp/small/test_env_serializer.das";
    auto cache = fixture.dir + "/cache.bin";
    ModuleGroup group;
    auto access = make_smart<FsFileAccess>();
    bool called = false;
    auto callback = [&](bool ok, ProgramPtr program, const string issues) {
        called = true;
        REQUIRE_MESSAGE(ok, issues);
        REQUIRE(program != nullptr);
    };
    CHECK(string(rtti_builtin_module_cache_verdict(group,
        &fixture.context, nullptr)) == "none");
    SUBCASE("an empty explicit path caches nothing") {
        CHECK(fixture.compile(file, "", access, group, callback) == "none");
    }
    SUBCASE("a null file access uses the filesystem") {
        CHECK(fixture.compile(file, cache, nullptr, group,
            callback) == "none");
    }
    SUBCASE("cold and warm explicit paths") {
        CHECK(fixture.compile(file, cache, access, group, callback) == "none");
        ModuleGroup warmGroup;
        CHECK(fixture.compile(file, cache, make_smart<FsFileAccess>(),
            warmGroup, callback) == "clean");
    }
    SUBCASE("different compile policies return a partial verdict") {
        CHECK(fixture.compile(file, cache, access, group, callback) == "none");
        ModuleGroup warmGroup;
        CHECK(fixture.compile(file, cache, make_smart<FsFileAccess>(),
            warmGroup, callback, true) == "partial");
    }
    SUBCASE("failed cache writes reach the compile callback") {
        auto blocked = fixture.dir + "/regular-file";
        auto handle = fopen(blocked.c_str(), "wb");
        REQUIRE(handle != nullptr);
        fclose(handle);
        fixture.compile(file, blocked + "/cache.bin", access, group,
            [&](bool ok, ProgramPtr, const string issues) {
                called = true;
                CHECK(ok);
                CHECK(issues.find("ser: cannot write '") != string::npos);
                CHECK(issues.find(blocked) != string::npos);
            });
    }
    SUBCASE("a nested compilation failure reaches its own callback") {
        fixture.compile(file, cache, access, group,
            [&](bool ok, ProgramPtr, const string issues) {
                REQUIRE_MESSAGE(ok, issues);
                ModuleGroup nestedGroup;
                fixture.compile(file + ".missing", "", access, nestedGroup,
                    [&](bool nestedOk, ProgramPtr, const string) {
                        called = true;
                        CHECK_FALSE(nestedOk);
                    });
            });
    }
    SUBCASE("a callback exception escapes the compile") {
        auto boundProgram = daScriptEnvironment::getBound()->g_Program;
        CHECK_THROWS_AS(fixture.compile(file, cache, access, group,
            [&](bool ok, ProgramPtr, const string issues) {
                REQUIRE_MESSAGE(ok, issues);
                called = true;
                throw std::runtime_error("explicit callback failure");
            }), std::runtime_error);
        daScriptEnvironment::getBound()->g_Program = boundProgram;
    }
    SUBCASE("an escaped compile exception") {
        auto throwing = make_smart<ThrowingFileAccess>();
        CHECK_THROWS_AS(fixture.compile(file, cache, throwing, group,
            callback), std::runtime_error);
        called = true;
    }
    CHECK(called);
}

TEST_CASE("explicit compile_file cache retains restored source locations") {
    ExplicitCacheFixture fixture;
    LocationRegistration registration;
    auto annotation = registration.annotation;
    auto file = fixture.dir + "/root.das";
    auto cache = fixture.dir + "/cache.bin";
    auto makeAccess = [&]() {
        auto access = make_smart<FsFileAccess>();
        serveText(*access, file, "options gen2\n"
            "require explicit_cache_test\n"
            "[explicit_cache_location, export]\n"
            "def probe() : int { return 7 }\n");
        return access;
    };
    {
        ModuleGroup coldGroup;
        CHECK(fixture.compile(file, cache, makeAccess(),
            coldGroup, [](bool ok, ProgramPtr, const string issues) {
                REQUIRE_MESSAGE(ok, issues);
            }) == "none");
    }
    ModuleGroup group;
    ProgramPtr restored;
    CHECK(fixture.compile(file, cache, makeAccess(), group,
        [&](bool ok, ProgramPtr program, const string issues) {
            REQUIRE_MESSAGE(ok, issues);
            restored = program;
        }) == "clean");
    REQUIRE(restored != nullptr);
    auto owner = group.getUserData("module_cache_state");
    REQUIRE(owner != nullptr);
    ProgramPtr second;
    string secondIssues;
    auto secondVerdict = fixture.compile(file, cache, makeAccess(), group,
        [&](bool ok, ProgramPtr program, const string issues) {
            REQUIRE_MESSAGE(ok, issues);
            second = program;
            secondIssues = issues;
        });
    CHECK_MESSAGE(secondVerdict == "fallback", secondIssues);
    ProgramPtr third;
    auto thirdVerdict = fixture.compile(file, cache, makeAccess(), group,
        [&](bool ok, ProgramPtr program, const string issues) {
            REQUIRE_MESSAGE(ok, issues);
            third = program;
            secondIssues = issues;
        });
    CHECK_MESSAGE(thirdVerdict == "clean", secondIssues);
    REQUIRE(second != nullptr);
    CHECK(group.getUserData("module_cache_state") == owner);
    REQUIRE(third != nullptr);
    auto firstLocation = checkLocation(restored, *annotation);
    CHECK(checkLocation(third, *annotation) != firstLocation);
    CHECK(runProbe(restored) == 7);
}

TEST_CASE("explicit compile_file cache stamps virtual includes") {
    ExplicitCacheFixture fixture;
    auto file = fixture.dir + "/root.das";
    auto included = fixture.dir + "/body.inc";
    auto cache = fixture.dir + "/cache.bin";
    const char * body = "[export] def probe() : int { return 1111 }\n";
    int expected = 1111;
    bool present = true;
    bool pinSameName = false;
    auto makeAccess = [&]() {
        auto access = make_smart<FsFileAccess>();
        serveText(*access, file, "options gen2\ninclude body.inc\n");
        if ( present ) serveText(*access, included, body);
        return access;
    };
    auto compile = [&]() {
        ModuleGroup group;
        bool called = false;
        auto verdict = fixture.compile(file, cache, makeAccess(), group,
            [&](bool ok, ProgramPtr program, const string issues) {
                called = true;
                if ( !present ) {
                    CHECK_FALSE(ok);
                    return;
                }
                REQUIRE_MESSAGE(ok, issues);
                CHECK(runProbe(program) == expected);
                if ( pinSameName ) {
                    pinModuleCacheDependency(program.get(), included);
                    pinModuleCacheDependency(program.get(), included);
                    size_t count = 0;
                    for ( auto & dep : program->moduleCacheDependencies ) {
                        if ( get<0>(dep) == included ) ++count;
                    }
                    CHECK(count == 2);
                }
            });
        CHECK(called);
        return verdict;
    };
    CHECK(compile() == "none");
    CHECK(compile() == "clean");
    SUBCASE("same-size include edits invalidate the record") {
        body = "[export] def probe() : int { return 2222 }\n";
        expected = 2222;
        CHECK(compile() == "fallback");
        CHECK(compile() == "clean");
    }
    SUBCASE("unchanged include bytes keep serving") {
        CHECK(compile() == "clean");
    }
    SUBCASE("macro inputs keep a separate entry with the same name") {
        pinSameName = true;
        CHECK(compile() == "clean");
    }
    SUBCASE("missing include bytes reject the record") {
        present = false;
        CHECK(compile() == "fallback");
    }
}

// src/ast/ARCHITECTURE_SHARED.md#shared-promotion
TEST_CASE("explicit compile_file cache: ignore_shared_modules hides a module another compile promoted") {
    ExplicitCacheFixture fixture;
    auto file = fixture.dir + "/root.das";
    auto requirer = fixture.dir + "/requirer.das";
    static const string probe = "[export] def probe() : int {\n"
        "    let promoted = typeinfo builtin_module_exists(explicit_cache_promoted)\n"
        "    let native = typeinfo builtin_module_exists(math)\n"
        "    let already_pinned = typeinfo builtin_module_exists(math)\n"
        "    return (promoted ? 1 : 0) + (native ? 2 : 0) + (already_pinned ? 4 : 0)\n"
        "}\n";
    const int32_t nativeOnly = 6;
    const int32_t nativeAndPromoted = 7;
    static const string fileText = "options gen2\n" + probe;
    static const string requirerText = "options gen2\nrequire explicit_cache_promoted\n" + probe;
    auto makeAccess = [&]() {
        auto access = make_smart<FsFileAccess>();
        serveText(*access, fixture.dir + "/explicit_cache_promoted.das",
            "options gen2\nmodule explicit_cache_promoted shared\n");
        serveText(*access, requirer, requirerText.c_str());
        serveText(*access, file, fileText.c_str());
        return access;
    };
    auto checkIgnoring = [&]( const string & name, const string & cache, const string & verdict ) {
        ModuleGroup group;
        bool called = false;
        auto actual = fixture.compile(name, fixture.dir + cache, makeAccess(), group,
            [&](bool ok, ProgramPtr program, const string issues) {
                called = true;
                REQUIRE_MESSAGE(ok, issues);
                CHECK(runProbe(program) == nativeOnly);
            });
        CHECK(called);
        CHECK(actual == verdict);
    };
    auto checkSharing = [&]( const string & name ) {
        TextWriter logs;
        ModuleGroup group;
        auto program = compileDaScript(name, makeAccess(), logs, group);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        CHECK(runProbe(program) == nativeAndPromoted);
    };
    checkIgnoring(file, "/before.bin", "none");
    checkIgnoring(requirer, "/requirer.bin", "none");
    CHECK(Module::requireEx("explicit_cache_promoted", true) == nullptr);
    checkSharing(requirer);
    auto promoted = Module::requireEx("explicit_cache_promoted", true);
    REQUIRE(promoted != nullptr);
    CHECK(bool(promoted->promoted));
    checkIgnoring(file, "/before.bin", "clean");
    checkIgnoring(file, "/after.bin", "none");
    checkIgnoring(requirer, "/requirer.bin", "clean");
    checkSharing(file);
}

#else

TEST_CASE("explicit compile_file cache reports unavailable file IO") {
    Context context(65536);
    CodeOfPolicies policies;
    context.setup(0, 0, policies, AnnotationArgumentList());
    TBlock<void,bool,ProgramPtr,const string> block;
    auto unavailable = [&](auto operation) {
        CHECK_FALSE(context.runWithCatch(operation));
        REQUIRE(context.getException() != nullptr);
        CHECK(string(context.getException()).find("DAS_NO_FILEIO")
            != string::npos);
        context.clearException();
    };
    SUBCASE("cache path") {
        unavailable([&]() {
            rtti_builtin_module_cache_path(nullptr, policies,
                &context, nullptr);
        });
    }
    SUBCASE("compilation") {
        unavailable([&]() {
            rtti_builtin_compile_file_cached(nullptr, nullptr, nullptr,
                policies, nullptr, block, &context, nullptr);
        });
    }
    SUBCASE("cache verdict") {
        ModuleGroup group;
        unavailable([&]() {
            rtti_builtin_module_cache_verdict(group, &context, nullptr);
        });
    }
}

#endif

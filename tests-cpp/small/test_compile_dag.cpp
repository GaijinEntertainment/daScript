#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/ast_serializer.h"

using namespace das;

TEST_CASE("compile DAG: four threads compile the modules one thread compiles") {
    auto compileWith = []( int32_t threads ) {
        auto fAccess = make_smart<FsFileAccess>();
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = threads;
        auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        vector<string> names;
        for ( auto mod : libGroup.getModules() ) names.push_back(mod->name + (mod->macroNestsCompile ? " nesting" : ""));
        sort(names.begin(), names.end());
        return names;
    };
    auto parallel = compileWith(4);
    CHECK(find(parallel.begin(), parallel.end(), "test_compile_dag_nesting nesting") != parallel.end());
    CHECK(find(parallel.begin(), parallel.end(), "test_compile_dag_leaf") != parallel.end());
    CHECK_EQ(parallel, compileWith(1));
}

TEST_CASE("compile DAG: a module required by name and by a path spelled another way is one node, so its requirer waits for it") {
    auto edgesFrom = []( const string & dir ) {
        auto fAccess = make_smart<FsFileAccess>();
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = 1;
        policies.ignore_shared_modules = true;
        auto program = compileDaScript(getDasRoot() + dir + "test_compile_dag_by_path_root.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        auto text = logs.str();
        const string counted = " modules, ";
        auto at = text.find(counted);
        REQUIRE_NE(at, string::npos);
        return atoi(text.c_str() + at + counted.size());
    };
    auto edges = edgesFrom("/tests-cpp/small/");
    CHECK_GT(edges, 0);
    CHECK_EQ(edgesFrom("/tests-cpp/small/../small/"), edges);
}

TEST_CASE("compile DAG: the modules after an !inscope module wait for it, so its comment reader sees a later module") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.compile_threads = 4;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_reader_root.das", fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto reader = libGroup.findModule("test_compile_dag_reader");
    REQUIRE(reader);
    REQUIRE(reader->macroContext);
    auto ctx = reader->macroContext.get();
    auto index = ctx->findVariable("sibling_comment_chars");
    REQUIRE(index >= 0);
    CHECK_GT(*(int32_t *)ctx->getVariable(index), 0);
}

TEST_CASE("compile DAG: a module that installs a comment reader without !inscope fails to compile") {
    auto fAccess = make_smart<FsFileAccess>();
    auto dir = getDasRoot() + "/tests-cpp/small/";
    string reader = "options gen2\nmodule test_compile_dag_unmarked public\nrequire daslib/ast_boost\n"
        "require test_compile_dag_reader\n[comment_reader]\nclass UnmarkedCommentCounter : SiblingCommentCounter {}\n";
    string root = "options gen2\nrequire test_compile_dag_unmarked\n";
    fAccess->setFileInfo(dir + "test_compile_dag_unmarked.das", make_unique<TextFileInfo>(reader.c_str(), uint32_t(reader.size()), false));
    fAccess->setFileInfo(dir + "test_compile_dag_unmarked_root.das", make_unique<TextFileInfo>(root.c_str(), uint32_t(root.size()), false));
    TextWriter logs;
    ModuleGroup libGroup;
    auto program = compileDaScript(dir + "test_compile_dag_unmarked_root.das", fAccess, logs, libGroup);
    REQUIRE(program->failed());
    string errors;
    for ( auto & err : program->errors ) errors += err.what + " " + err.extra + "\n";
    CHECK_MESSAGE(errors.find("!inscope") != string::npos, errors);
}

TEST_CASE("compile DAG: the program of a module that fails in a job belongs to the caller's module group") {
    auto fAccess = make_smart<FsFileAccess>();
    auto dir = getDasRoot() + "/tests-cpp/small/";
    auto addFile = [&]( const string & name, const string & text ) {
        fAccess->setFileInfo(dir + name + ".das", make_unique<TextFileInfo>(text.c_str(), uint32_t(text.size()), false));
    };
    string good = "options gen2\nmodule test_compile_dag_good public\ndef good() : int => 1\n";
    string bad = "options gen2\nmodule test_compile_dag_bad public\ndef bad() : int => \"text\"\n";
    string root = "options gen2\nrequire test_compile_dag_good\nrequire test_compile_dag_bad\n";
    addFile("test_compile_dag_good", good);
    addFile("test_compile_dag_bad", bad);
    addFile("test_compile_dag_failed_root", root);
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.compile_threads = 4;
    auto program = compileDaScript(dir + "test_compile_dag_failed_root.das", fAccess, logs, libGroup, policies);
    REQUIRE(program->failed());
    CHECK_EQ(program->thisModuleGroup, &libGroup);
}

TEST_CASE("compile DAG: a compile that starts with a comment reader loaded runs its jobs, and the reader reads what one thread reads") {
    auto readWith = []( int32_t threads ) {
        auto fAccess = make_smart<FsFileAccess>();
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = 1;
        auto withReader = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_reader_root.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!withReader->failed(), logs.str());
        auto ctx = libGroup.findModule("test_compile_dag_reader")->macroContext.get();
        auto chars = (int32_t *)ctx->getVariable(ctx->findVariable("all_comment_chars"));
        auto before = *chars;
        policies.compile_threads = threads;
        auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_reader_jobs.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        return *chars - before;
    };
    readWith(1);
    auto read = readWith(1);
    CHECK_GT(read, 0);
    CHECK_EQ(readWith(4), read);
}

static int32_t modulePosition ( ModuleGroup & libGroup, const string & name ) {
    int32_t at = 0;
    for ( auto mod : libGroup.getModules() ) {
        if ( mod->name == name ) return at;
        at ++;
    }
    return -1;
}

TEST_CASE("compile DAG: an extra module is walked ahead of the script's modules, the just_in_time one under jit_enabled as well") {
    struct ExtraModuleWalk {
        bool    leafAheadOfNesting;
        size_t  nestingAt;
        string  logs;
    };
    auto compileWithExtraModule = []( bool jit, const string & extraName, const string & extraFile ) {
        auto fAccess = make_smart<FsFileAccess>();
        fAccess->addExtraModule(extraName, getDasRoot() + "/tests-cpp/small/" + extraFile);
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = 4;
        policies.jit_enabled = jit;
        policies.ignore_shared_modules = true;
        auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_jit_root.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        ExtraModuleWalk walk { false, 0, logs.str() };
        int32_t leaf = modulePosition(libGroup, "test_compile_dag_leaf");
        int32_t nesting = modulePosition(libGroup, "test_compile_dag_nesting");
        REQUIRE_GE(leaf, 0);
        REQUIRE_GE(nesting, 0);
        walk.leafAheadOfNesting = leaf < nesting;
        const string nestLine = "modules whose macros nest a compile: test_compile_dag_nesting (";
        auto nestAt = walk.logs.find(nestLine);
        REQUIRE_NE(nestAt, string::npos);
        walk.nestingAt = size_t(atoi(walk.logs.c_str() + nestAt + nestLine.size()));
        return walk;
    };
    auto jitWalk = compileWithExtraModule(true, "just_in_time", "test_compile_dag_just_in_time.das");
    CHECK_FALSE(jitWalk.leafAheadOfNesting);
    CHECK_NE(jitWalk.logs.find("from test_compile_dag_nesting on, the modules compile in walk order"), string::npos);
    CHECK_EQ(jitWalk.logs.find("just_in_time ("), string::npos);
    auto plainWalk = compileWithExtraModule(false, "just_in_time", "test_compile_dag_just_in_time.das");
    CHECK_FALSE(plainWalk.leafAheadOfNesting);
    CHECK_EQ(jitWalk.nestingAt, plainWalk.nestingAt);
    CHECK_FALSE(compileWithExtraModule(true, "test_compile_dag_nesting", "test_compile_dag_nesting.das").leafAheadOfNesting);
}

TEST_CASE("compile DAG: a driver the jit_driver policy names is walked ahead of the script's modules and of the host's extra modules, whatever its module is named") {
    auto walkUnder = []( const string & driverFile, ModuleGroup & libGroup ) {
        auto fAccess = make_smart<FsFileAccess>();
        fAccess->addExtraModule("test_compile_dag_sibling", getDasRoot() + "/tests-cpp/small/test_compile_dag_sibling.das");
        TextWriter logs;
        CodeOfPolicies policies;
        policies.jit_enabled = true;
        policies.jit_driver = getDasRoot() + "/tests-cpp/small/" + driverFile;
        policies.ignore_shared_modules = true;
        auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_jit_root.das", fAccess, logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
    };
    {
        ModuleGroup libGroup;
        walkUnder("test_compile_dag_nesting.das", libGroup);
        int32_t driver = modulePosition(libGroup, "test_compile_dag_nesting");
        REQUIRE_GE(driver, 0);
        CHECK_LT(driver, modulePosition(libGroup, "test_compile_dag_sibling"));
        CHECK_LT(driver, modulePosition(libGroup, "test_compile_dag_leaf"));
    }
    {
        ModuleGroup libGroup;
        walkUnder("test_compile_dag_twin/just_in_time.das", libGroup);
        int32_t leaf = modulePosition(libGroup, "test_compile_dag_leaf");
        REQUIRE_GE(leaf, 0);
        int32_t driver = modulePosition(libGroup, "just_in_time");
        REQUIRE_GE(driver, 0);
        CHECK_LT(driver, leaf);
    }
}

TEST_CASE("compile DAG: a script that requires another file as module just_in_time fails, two modules of one name") {
    auto fAccess = make_smart<FsFileAccess>();
    fAccess->addExtraModule("just_in_time", getDasRoot() + "/tests-cpp/small/test_compile_dag_just_in_time.das");
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    policies.ignore_shared_modules = true;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_jit_twin_root.das", fAccess, logs, libGroup, policies);
    REQUIRE(program->failed());
    string errors = logs.str();
    for ( auto & err : program->errors ) errors += err.what + "\n" + err.extra + "\n";
    CHECK_MESSAGE(errors.find("several modules with the same name 'test_compile_dag_twin/just_in_time'") != string::npos, errors);
}

TEST_CASE("compile DAG: the two compile entry points beside compileDaScript walk the just_in_time extra module under jit_enabled") {
    auto jitAccess = []() {
        auto fAccess = make_smart<FsFileAccess>();
        fAccess->addExtraModule("just_in_time", getDasRoot() + "/tests-cpp/small/test_compile_dag_just_in_time.das");
        return fAccess;
    };
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    policies.ignore_shared_modules = true;
    {
        TextWriter logs;
        ModuleGroup libGroup;
        auto program = parseDaScriptWithPrerequisits(getDasRoot() + "/tests-cpp/small/test_compile_dag_jit_root.das", jitAccess(), logs, libGroup, policies);
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        CHECK(libGroup.findModule("test_compile_dag_nesting"));
    }
    {
        TextWriter logs;
        ModuleGroup libGroup;
        auto failed = requireDefaultModules(jitAccess(), logs, libGroup, policies);
        REQUIRE_MESSAGE(!failed, logs.str());
        CHECK(libGroup.findModule("test_compile_dag_nesting"));
    }
}

TEST_CASE("compile DAG: a just_in_time extra module that requires a missing module fails the compile under jit_enabled") {
    auto fAccess = make_smart<FsFileAccess>();
    fAccess->addExtraModule("just_in_time", getDasRoot() + "/tests-cpp/small/test_compile_dag_just_in_time_broken.das");
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    policies.ignore_shared_modules = true;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_jit_root.das", fAccess, logs, libGroup, policies);
    REQUIRE(program->failed());
    string errors;
    for ( auto & err : program->errors ) errors += err.what + "\n" + err.extra + "\n";
    CHECK_NE(errors.find("test_compile_dag_no_such_module"), string::npos);
}

TEST_CASE("compile DAG deadlock prevention: a macro module that forks a debug agent context is nesting") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.compile_threads = 1;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag_fork_root.das", fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto fork = libGroup.findModule("test_compile_dag_fork");
    REQUIRE(fork);
    REQUIRE(fork->macroContext);
    CHECK(fork->macroNestsCompile);
}

TEST_CASE("compile DAG deadlock prevention: a macro module reaching a nesting builtin through a helper is nesting") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    ModuleGroup libGroup;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag.das", fAccess, logs, libGroup);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto nesting = libGroup.findModule("test_compile_dag_nesting");
    auto leaf = libGroup.findModule("test_compile_dag_leaf");
    REQUIRE(nesting);
    REQUIRE(leaf);
    REQUIRE(nesting->macroContext);
    REQUIRE(leaf->macroContext);
    CHECK(nesting->macroNestsCompile);
    CHECK_FALSE(leaf->macroNestsCompile);
}

TEST_CASE("compile DAG cached prefix: a cache four threads wrote serves clean, and an edit before both macro modules recompiles them in parallel") {
    auto fAccess = make_smart<FsFileAccess>();
    auto root = getDasRoot() + "/tests-cpp/small/";
    auto compileWith = [&]( SerializationStorageVector * readFrom, SerializationStorageVector * writeTo ) {
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = 4;
        unique_ptr<AstSerializer> reader, writer;
        if ( readFrom ) {
            readFrom->bufferPos = 0;
            reader = make_unique<AstSerializer>(readFrom, false);
        }
        if ( writeTo ) writer = make_unique<AstSerializer>(writeTo, true);
        auto program = compileDaScript(root + "test_compile_dag.das", fAccess, logs, libGroup, policies,
            ModuleCacheStream{reader.get(), writer.get()});
        REQUIRE_MESSAGE(!program->failed(), logs.str());
        struct { bool failed; uint64_t served, resumed; string cutoff, reason; } read = { false, 0, 0, "", "" };
        if ( reader ) read = { reader->failed, reader->servedModules, reader->resumedModules, reader->cutoffFile, reader->cutoffReason };
        if ( reader ) reader->moduleLibrary = nullptr;
        if ( writer ) writer->moduleLibrary = nullptr;
        return read;
    };
    compileWith(nullptr, nullptr);
    SerializationStorageVector cold;
    compileWith(nullptr, &cold);
    REQUIRE(cold.writingSize() > 0);
    auto warm = compileWith(&cold, nullptr);
    CHECK_FALSE(warm.failed);
    CHECK(warm.resumed == 0);
    CHECK(warm.served > 0);
    auto edit = root + "test_compile_dag_base.das";
    string source;
    {
        auto fi = fAccess->getFileInfo(edit);
        REQUIRE(fi);
        const char * src = nullptr;
        uint32_t len = 0;
        fi->getSourceAndLength(src, len);
        source.assign(src, len);
    }
    source += "\n// edited\n";
    fAccess->setFileInfo(edit, make_unique<TextFileInfo>(source.c_str(), uint32_t(source.size()), false));
    SerializationStorageVector edited;
    auto cut = compileWith(&cold, &edited);
    CHECK(cut.failed);
    CHECK(cut.cutoff == edit);
    CHECK(cut.reason == "file changed");
    REQUIRE(edited.writingSize() > 0);
    auto rewarm = compileWith(&edited, nullptr);
    CHECK_FALSE(rewarm.failed);
    CHECK(rewarm.served == warm.served);
}

TEST_CASE("compile DAG: a structure of a frozen module reads its aliases without a lock, so jobs share it") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.compile_threads = 4;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag.das", fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    int32_t checked = 0;
    auto checkModule = [&]( Module * mod ) {
        if ( !mod->frozen ) return true;
        for ( auto & st : mod->structures.each() ) {
            CHECK_MESSAGE(st->aliases.isFrozen(), mod->name, "::", st->name);
            checked ++;
        }
        return true;
    };
    libGroup.foreach(checkModule, "*");
    Module::foreach(checkModule);
    CHECK(checked > 0);
}

TEST_CASE("compile DAG: a module that writes or folds a global of a frozen module leaves that global's flags alone, so jobs share it") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.compile_threads = 1;
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_compile_dag.das", fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    auto base = libGroup.findModule("test_compile_dag_base");
    REQUIRE(base);
    REQUIRE(base->frozen);
    auto counter = base->findVariable("compile_dag_counter");
    REQUIRE(counter);
    CHECK_FALSE(bool(counter->access_ref));
    CHECK_FALSE(bool(counter->access_info_pass_mutable));
    auto limit = base->findVariable("compile_dag_limit");
    REQUIRE(limit);
    CHECK_FALSE(bool(limit->access_fold));
}

namespace {
    const char * const DEFERRED_PROBE = "test_compile_dag_deferred";

    struct Module_DeferredProbe : Module {
        Module_DeferredProbe () : Module(DEFERRED_PROBE) {}
    };

    bool g_deferredProbeRow = true;

    bool loadDeferredProbe ( const string & name ) {
        if ( name != DEFERRED_PROBE || !g_deferredProbeRow ) return false;
        g_deferredProbeRow = false;
        (new Module_DeferredProbe())->freeze();
        return true;
    }
}

TEST_CASE("compile DAG: a deferred module a job loads reaches the other jobs and the compiling environment") {
    REQUIRE_FALSE(Module::require(DEFERRED_PROBE));
    auto fAccess = make_smart<FsFileAccess>();
    auto dir = getDasRoot() + "/tests-cpp/small/";
    auto probe = []( const string & mod ) {
        return "options gen2\nmodule " + mod + " public\n"
            "def public " + mod + "_sees : bool {\n"
            "    static_if (typeinfo builtin_module_exists(test_compile_dag_deferred)) {\n"
            "        return true\n"
            "    } else {\n"
            "        return " + mod + "_found_no_deferred_module()\n"
            "    }\n"
            "}\n";
    };
    string first = probe("test_compile_dag_probe_a"), second = probe("test_compile_dag_probe_b");
    string root = "options gen2\nrequire test_compile_dag_probe_a\nrequire test_compile_dag_probe_b\n";
    fAccess->setFileInfo(dir + "test_compile_dag_probe_a.das", make_unique<TextFileInfo>(first.c_str(), uint32_t(first.size()), false));
    fAccess->setFileInfo(dir + "test_compile_dag_probe_b.das", make_unique<TextFileInfo>(second.c_str(), uint32_t(second.size()), false));
    fAccess->setFileInfo(dir + "test_compile_dag_probe_root.das", make_unique<TextFileInfo>(root.c_str(), uint32_t(root.size()), false));
    g_deferredProbeRow = true;
    setDeferredModuleLoader(&loadDeferredProbe);
    {
        TextWriter logs;
        ModuleGroup libGroup;
        CodeOfPolicies policies;
        policies.compile_threads = 4;
        auto program = compileDaScript(dir + "test_compile_dag_probe_root.das", fAccess, logs, libGroup, policies);
        CHECK_MESSAGE(!program->failed(), logs.str());
    }
    setDeferredModuleLoader(nullptr);
    CHECK_FALSE(g_deferredProbeRow);
    CHECK(Module::require(DEFERRED_PROBE));
}

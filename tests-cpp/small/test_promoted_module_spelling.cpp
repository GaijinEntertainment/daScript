#include <doctest/doctest.h>
#include "daScript/daScript.h"

#include <filesystem>
#include <fstream>
#include <random>

using namespace das;

// A promoted (shared) module must be identity-matched by the file it was built from, not only
// by the require spelling it was promoted with — the same file is legitimately spelled several
// ways (mount prefix, directory-relative vs bare). Rejecting a legitimate respelling compiles
// and promotes a SECOND instance of the module; a later compile that reaches the first instance
// through one require and the second through another gets a library where the module NAME binds
// the duplicate, and a fresh generic instantiation inside the first instance stops resolving:
//
//   error[30341]: no matching functions or generics: square(float const&)
//       while compiling common`use_square` ... instanced from main
//
// It takes three compiles in one process to surface (found in dagor's multi-file AOT step):
//   prog1 promotes promo_base as 'promo_base' (same-dir spelling inside promo_common)
//   prog2 requires the same file as 'promo_libs/promo_base' — the respelling under test
//   prog3 reaches both spellings at once
// Without the file-identity match in Module::requireEx, prog2 duplicates the module and prog3
// fails with the error above.

static const char * PROMO_BASE =
    "options gen2\n"
    "module promo_base shared public\n"
    "def promo_square(x) {\n"
    "    return x * x\n"
    "}\n";

static const char * PROMO_COMMON =
    "options gen2\n"
    "module promo_common shared public\n"
    "require promo_base\n"
    "def promo_use_square(x) {\n"
    "    return promo_square(x)\n"
    "}\n";

static const char * PROG1 =
    "options gen2\n"
    "require promo_libs/promo_common\n"
    "[export] def main() { print(\"{promo_use_square(2)}\\n\") }\n";

static const char * PROG2 =
    "options gen2\n"
    "require promo_libs/promo_base\n"
    "[export] def main() { print(\"{promo_square(4.0)}\\n\") }\n";

static const char * PROG3 =
    "options gen2\n"
    "require promo_libs/promo_base\n"
    "require promo_libs/promo_common\n"
    "[export] def main() { print(\"{promo_use_square(3.5)} {promo_square(4.0)}\\n\") }\n";

static ProgramPtr compile_with ( const smart_ptr<FsFileAccess> & fa, const string & name ) {
    TextWriter tout;
    ModuleGroup libGroup;
    auto program = compileDaScript(name, fa, tout, libGroup);
    REQUIRE(program);
    for ( auto & err : program->errors ) {
        MESSAGE(name << ": " << reportError(err.at, err.what, err.extra, err.fixme, err.cerr));
    }
    return program;
}

static ProgramPtr compile_one ( const char * name, const char * src ) {
    auto fa = make_smart<FsFileAccess>();
    fa->setFileInfo("promo_libs/promo_base.das",
        make_unique<TextFileInfo>(PROMO_BASE, uint32_t(strlen(PROMO_BASE)), false));
    fa->setFileInfo("promo_libs/promo_common.das",
        make_unique<TextFileInfo>(PROMO_COMMON, uint32_t(strlen(PROMO_COMMON)), false));
    fa->setFileInfo(name, make_unique<TextFileInfo>(src, uint32_t(strlen(src)), false));
    return compile_with(fa, name);
}

// promoted modules live in the process-global registry until Module::Shutdown; delete this
// test's own so repeated in-process runs start clean and the suite-end leak check stays green
static void unpromote ( const char * name ) {
    vector<Module *> victims;
    Module::foreach([&](Module * m){
        if ( m->promoted && m->name==name ) victims.push_back(m);
        return true;
    });
    for ( auto v : victims ) delete v;
}

static int promoted_instances ( const string & name ) {
    int count = 0;
    Module::foreach([&](Module * m){
        count += m->promoted && m->name==name;
        return true;
    });
    return count;
}

TEST_CASE("promoted shared module matches by file across require spellings") {
    auto p1 = compile_one("promo_prog1.das", PROG1);
    CHECK_FALSE(p1->failed());
    auto p2 = compile_one("promo_prog2.das", PROG2);
    CHECK_FALSE(p2->failed());
    auto p3 = compile_one("promo_prog3.das", PROG3);
    CHECK_FALSE(p3->failed());
    unpromote("promo_common");
    unpromote("promo_base");
}

TEST_CASE("two spellings of one path are the same path, and a missing file is the same only as itself") {
    const string dir = getDasRoot() + "/tests-cpp/small";
    const string file = dir + "/test_module_identity_shared.das";
    CHECK(isSamePath(file, dir + "/../small/test_module_identity_shared.das"));
    CHECK_FALSE(isSamePath(file, dir + "/test_module_identity_root.das"));
    CHECK(isSamePath("no such file", "no such file"));
    CHECK_FALSE(isSamePath("no such file", "no other file"));
    const string upperCase = dir + "/TEST_MODULE_IDENTITY_SHARED.DAS";
    FILE * opened = das_fopen_utf8(upperCase.c_str(), "rb");
    CHECK(isSamePath(file, upperCase) == (opened != nullptr));
    if ( opened ) fclose(opened);
}

TEST_CASE("one module file reached under two path spellings is one module") {
    const string dir = getDasRoot() + "/tests-cpp/small";
    auto fa = make_smart<FsFileAccess>();
    REQUIRE(fa->addFsRoot("module_identity_mount", dir + "/../small"));
    CHECK_FALSE(compile_with(fa, dir + "/test_module_identity_root.das")->failed());
}

TEST_CASE("a promoted module is found again when its file is reached by another path spelling") {
    const string dir = getDasRoot() + "/tests-cpp/small";
    const auto compiles = [&]( const string & fileName, const string & required ) {
        const string source = "options gen2\nrequire " + required + "\n[export]\ndef probe() : int => identity_shared()\n";
        auto fa = make_smart<FsFileAccess>();
        REQUIRE(fa->addFsRoot("module_identity_mount", dir));
        fa->setFileInfo(fileName, make_unique<TextFileInfo>(source.c_str(), uint32_t(source.size()), false));
        return !compile_with(fa, fileName)->failed();
    };
    CHECK(compiles(dir + "/../small/module_identity_first.das", "test_module_identity_shared"));
    CHECK(compiles("module_identity_second.das", "module_identity_mount/test_module_identity_shared"));
    CHECK(promoted_instances("test_module_identity_shared") == 1);
    unpromote("test_module_identity_shared");
}

static const char * ALIASED_MODULE = "options gen2\nmodule aliased_shared shared public\ndef aliased() : int => 1\n";

class OneFileBehindAliases : public FsFileAccess {
public:
    virtual bool isSameFileName ( const string & a, const string & b ) const override {
        return fileBehind(a) == fileBehind(b);
    }
private:
    static string fileBehind ( const string & name ) {
        return name.find("alias_") == 0 ? name.substr(name.find('/')) : name;
    }
};

TEST_CASE("a promoted module is found under another name the project gives its file") {
    const auto compiles = [&]( const string & fileName, const string & required ) {
        const string source = "options gen2\nrequire " + required + "\n[export]\ndef probe() : int => aliased()\n";
        auto fa = make_smart<OneFileBehindAliases>();
        for ( const char * alias : {"alias_first/aliased_shared.das", "alias_second/aliased_shared.das"} ) {
            fa->setFileInfo(alias, make_unique<TextFileInfo>(ALIASED_MODULE, uint32_t(strlen(ALIASED_MODULE)), false));
        }
        fa->setFileInfo(fileName, make_unique<TextFileInfo>(source.c_str(), uint32_t(source.size()), false));
        return !compile_with(fa, fileName)->failed();
    };
    CHECK(compiles("aliased_one.das", "alias_first/aliased_shared"));
    CHECK(compiles("aliased_two.das", "alias_second/aliased_shared"));
    CHECK(promoted_instances("aliased_shared") == 1);
    unpromote("aliased_shared");
}

TEST_CASE("a promoted module keeps its file when the working directory moves to another project") {
    namespace fs = std::filesystem;
    struct TwoProjects {
        fs::path started = fs::current_path();
        fs::path root = fs::temp_directory_path() / ("das_two_projects_" + std::to_string(std::random_device{}()));
        TwoProjects() {
            for ( const char * project : {"first", "second"} ) {
                fs::create_directories(root / project / "lib");
                std::ofstream(root / project / "lib" / "moved_shared.das")
                    << "options gen2\nmodule moved_shared shared public\ndef from_" << project << "() : int => 1\n";
            }
        }
        ~TwoProjects() {
            std::error_code ec;
            fs::current_path(started, ec);
            fs::remove_all(root, ec);
        }
    } projects;
    const auto compiles = [&]( const char * project, const string & fileName, const string & required ) {
        fs::current_path(projects.root / project);
        const string source = "options gen2\nrequire " + required + "\n[export]\ndef probe() : int => from_" + project + "()\n";
        auto fa = make_smart<FsFileAccess>();
        fa->setFileInfo(fileName, make_unique<TextFileInfo>(source.c_str(), uint32_t(source.size()), false));
        return !compile_with(fa, fileName)->failed();
    };
    CHECK(compiles("first", "moved_one.das", "lib/moved_shared"));
    CHECK(compiles("second", "lib/moved_two.das", "moved_shared"));
    CHECK(promoted_instances("moved_shared") == 2);
    unpromote("moved_shared");
}

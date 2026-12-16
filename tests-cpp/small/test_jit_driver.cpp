#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/misc/das_root.h"
#include "daScript/ast/dyn_modules.h"
#include "daScript/simulate/aot_builtin_dasbind.h"

using namespace das;

static string twinFile () {
    return getDasRoot() + "/tests-cpp/small/test_jit_driver_twin.das";
}

TEST_CASE("jit driver: none without jit_enabled, with no file access and under an empty policy, a named file is the driver under its stem, a missing file is an error") {
    auto fAccess = make_smart<FsFileAccess>();
    CodeOfPolicies policies;
    policies.jit_driver = twinFile();
    auto off = getJitDriver(fAccess, policies);
    CHECK(off.moduleName.empty());
    CHECK(off.fileName.empty());
    CHECK(off.error.empty());
    policies.jit_enabled = true;
    auto named = getJitDriver(fAccess, policies);
    CHECK_EQ(named.moduleName, "test_jit_driver_twin");
    CHECK_EQ(named.fileName, twinFile());
    CHECK(named.error.empty());
    CHECK_FALSE(named.hostNamed);
    auto noAccess = getJitDriver(FileAccessPtr(), policies);
    CHECK(noAccess.fileName.empty());
    CHECK(noAccess.error.empty());
    policies.jit_driver.clear();
    auto none = getJitDriver(fAccess, policies);
    CHECK(none.moduleName.empty());
    CHECK(none.fileName.empty());
    CHECK(none.error.empty());
    policies.jit_driver = getDasRoot() + "/tests-cpp/small/test_jit_driver_no_such_file.das";
    auto missing = getJitDriver(fAccess, policies);
    CHECK(missing.fileName.empty());
    CHECK_NE(missing.error.find("test_jit_driver_no_such_file.das"), string::npos);
}

TEST_CASE("jit driver: a host's just_in_time extra module is the driver whatever the policy says") {
    auto fAccess = make_smart<FsFileAccess>();
    fAccess->addExtraModule("just_in_time", twinFile());
    CodeOfPolicies policies;
    policies.jit_enabled = true;
    auto driver = getJitDriver(fAccess, policies);
    CHECK_EQ(driver.moduleName, "just_in_time");
    CHECK_EQ(driver.fileName, twinFile());
    CHECK(driver.hostNamed);
    policies.jit_driver = getDasRoot() + "/tests-cpp/small/test_jit_driver_no_such_file.das";
    CHECK_EQ(getJitDriver(fAccess, policies).fileName, twinFile());
}

TEST_CASE("jit driver: the build's pick is the LLVM driver where dasbind loads the library the LLVM bindings name, else the dasAsm one on an x86-64 host and an error elsewhere, and only the LLVM one for an executable") {
    auto fAccess = make_smart<FsFileAccess>();
    TextWriter scanLog;
    REQUIRE_MESSAGE(require_dynamic_modules(fAccess, getDasRoot(), getDasRoot(), {}, scanLog), scanLog.str());
    CodeOfPolicies policies;
    bool hasLlvm = dasbind_get_library("llvm=LLVM.dll") != nullptr;
    string expected = hasLlvm ? "just_in_time" : "";
#ifdef DAS_ARCH_X64
    if ( !hasLlvm ) expected = "just_in_time_x64_asm";
#endif
    auto picked = getDefaultJitDriver(fAccess, policies);
    CHECK_EQ(picked.moduleName, expected);
    if ( expected.empty() ) {
        CHECK(picked.fileName.empty());
        CHECK_NE(picked.error.find("this build has no JIT"), string::npos);
    } else {
        CHECK(picked.error.empty());
        CHECK_NE(picked.fileName.find(expected + ".das"), string::npos);
        CHECK(dasIsFile(picked.fileName.c_str()));
    }
    policies.jit_exe_mode = true;
    auto forExe = getDefaultJitDriver(fAccess, policies);
    CHECK_EQ(forExe.moduleName, hasLlvm ? "just_in_time" : "");
    if ( !hasLlvm ) CHECK_NE(forExe.error.find("the LLVM JIT alone"), string::npos);
}

TEST_CASE("jit driver: a compile under jit_enabled takes the module the policy names, no driver module under an empty policy, and fails on a missing one") {
    auto compileWith = []( const string & driver, ModuleGroup & libGroup ) {
        auto fAccess = make_smart<FsFileAccess>();
        TextWriter logs;
        CodeOfPolicies policies;
        policies.jit_enabled = true;
        policies.jit_driver = driver;
        policies.ignore_shared_modules = true;
        return compileDaScript(getDasRoot() + "/tests-cpp/small/test_jit_driver_root.das", fAccess, logs, libGroup, policies);
    };
    {
        ModuleGroup libGroup;
        auto program = compileWith(twinFile(), libGroup);
        REQUIRE_FALSE(program->failed());
        CHECK_NE(libGroup.findModule("test_jit_driver_twin"), nullptr);
    }
    {
        ModuleGroup libGroup;
        auto program = compileWith("", libGroup);
        REQUIRE_FALSE(program->failed());
        CHECK(program->policies.jit_enabled);
        for ( auto mod : libGroup.getModules() ) {
            CHECK_EQ(mod->name.find("just_in_time"), string::npos);
            CHECK_NE(mod->name, "test_jit_driver_twin");
        }
    }
    {
        ModuleGroup libGroup;
        auto program = compileWith(getDasRoot() + "/tests-cpp/small/test_jit_driver_no_such_file.das", libGroup);
        REQUIRE(program->failed());
        string errors;
        for ( auto & err : program->errors ) errors += err.what + "\n";
        CHECK_NE(errors.find("jit_driver"), string::npos);
    }
}

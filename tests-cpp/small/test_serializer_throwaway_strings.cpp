#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/ast_serializer.h"

using namespace das;

namespace {

ProgramPtr compileFixture ( ModuleGroup & libGroup, TextWriter & logs, ModuleCacheStream stream ) {
    auto fAccess = make_smart<FsFileAccess>();
    return compileDaScript(getDasRoot() + "/tests-cpp/small/test_serializer_throwaway_strings.das", fAccess, logs, libGroup, CodeOfPolicies(), stream);
}

string globalInitString ( Module * mod, const char * name ) {
    auto var = mod->findVariable(name);
    if ( !var || !var->init || !var->init->rtti_isStringConstant() ) return string();
    return ((ExprConstString *) var->init)->text;
}

}

TEST_CASE("a module read after an already loaded one keeps the strings that one named first") {
    {
        TextWriter logs;
        ModuleGroup libGroup;
        auto program = compileFixture(libGroup, logs, ModuleCacheStream());
        REQUIRE(program != nullptr);
        REQUIRE_FALSE(program->failed());
    }
    REQUIRE(Module::require("match") != nullptr);
    SerializationStorageVector storage;
    {
        TextWriter logs;
        ModuleGroup libGroup;
        AstSerializer writer(&storage, true);
        auto program = compileFixture(libGroup, logs, ModuleCacheStream { nullptr, &writer });
        writer.moduleLibrary = nullptr;
        REQUIRE(program != nullptr);
        REQUIRE_FALSE(program->failed());
    }
    TextWriter logs;
    ModuleGroup libGroup;
    AstSerializer reader(&storage, false);
    auto program = compileFixture(libGroup, logs, ModuleCacheStream { &reader, nullptr });
    reader.moduleLibrary = nullptr;
    REQUIRE(program != nullptr);
    REQUIRE_FALSE(program->failed());
    CHECK_FALSE(bool(reader.failed));
    CHECK(globalInitString(program->thisModule.get(), "g_kw") == "match_type");
    CHECK(globalInitString(program->thisModule.get(), "g_kw2") == "static_match");
}

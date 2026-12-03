#include <doctest/doctest.h>
#include "daScript/daScript.h"

using namespace das;

TEST_CASE("a void? value passes to a typed pointer parameter only when the policy or the option relaxes it") {
    bool relaxed = false;
    bool succeeds = false;
    const char * option = "";
    SUBCASE("the default rejects it") {
    }
    SUBCASE("the policy on accepts it") {
        relaxed = true;
        succeeds = true;
    }
    SUBCASE("the option on overrides the policy") {
        succeeds = true;
        option = "options relaxed_void_pointer = true\n";
    }
    SUBCASE("the option off overrides the policy") {
        relaxed = true;
        option = "options relaxed_void_pointer = false\n";
    }
    string script = string("options gen2\n") + option
        + "struct Foo {\nx : int\n}\n"
        + "def read_x(p : Foo?) : int => p.x\n"
        + "[export]\ndef test : int {\nvar q = new Foo(x = 3)\nvar v : void? = q\nreturn read_x(v)\n}\n";
    auto access = make_smart<FsFileAccess>();
    access->setFileInfo("relaxed_void_pointer_policy.das",
        make_unique<TextFileInfo>(script.c_str(), uint32_t(script.size()), false));
    TextWriter logs;
    ModuleGroup group;
    CodeOfPolicies policies;
    CHECK_FALSE(policies.relaxed_void_pointer);
    policies.relaxed_void_pointer = relaxed;
    auto program = compileDaScript("relaxed_void_pointer_policy.das", access, logs, group, policies);
    REQUIRE(program);
    for (auto & error : program->errors) {
        logs << reportError(error.at, error.what, error.extra, error.fixme, error.cerr);
    }
    INFO(logs.str());
    REQUIRE(program->failed() == !succeeds);
    if (!succeeds) {
        REQUIRE(program->errors.size() == 1);
        CHECK(program->errors[0].cerr == CompilationError::invalid_argument_type);
        return;
    }
    Context context(program->getContextStackSize());
    REQUIRE(program->simulate(context, logs));
    auto fn = context.findFunction("test");
    REQUIRE(fn);
    auto result = context.evalWithCatch(fn, nullptr);
    REQUIRE(context.getException() == nullptr);
    CHECK(cast<int32_t>::to(result) == 3);
}

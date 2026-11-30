#include <doctest/doctest.h>
#include "daScript/daScript.h"

using namespace das;

TEST_CASE("a literal element moves a named value only with <- unless the policy or the option relaxes it") {
    bool relaxed = false;
    bool succeeds = false;
    const char * body = nullptr;
    const char * option = "";
    SUBCASE("the default rejects an array literal of a named array") {
        body = "var lit <- [source]\nreturn length(lit[0]) + length(source)";
    }
    SUBCASE("the default rejects a tuple literal of a named array") {
        body = "var lit <- (source, 1)\nreturn length(lit._0) + length(source)";
    }
    SUBCASE("the default rejects a comprehension element that names an array") {
        body = "var lit <- [for (i in range(1)); source]\nreturn length(lit[0]) + length(source)";
    }
    SUBCASE("the default accepts an explicit move") {
        succeeds = true;
        body = "var lit <- [<- source]\nreturn length(lit[0]) + length(source)";
    }
    SUBCASE("the policy on moves the named array") {
        relaxed = true;
        succeeds = true;
        body = "var lit <- [source]\nreturn length(lit[0]) + length(source)";
    }
    SUBCASE("the option on overrides the policy") {
        succeeds = true;
        option = "options relaxed_literal_move = true\n";
        body = "var lit <- (source, 1)\nreturn length(lit._0) + length(source)";
    }
    SUBCASE("the option off overrides the policy") {
        relaxed = true;
        option = "options relaxed_literal_move = false\n";
        body = "var lit <- [source]\nreturn length(lit[0]) + length(source)";
    }
    REQUIRE(body);
    string script = string("options gen2\n") + option
        + "[export]\ndef test : int {\nvar source <- [1, 2]\n" + body + "\n}\n";
    auto access = make_smart<FsFileAccess>();
    access->setFileInfo("relaxed_literal_move_policy.das",
        make_unique<TextFileInfo>(script.c_str(), uint32_t(script.size()), false));
    TextWriter logs;
    ModuleGroup group;
    CodeOfPolicies policies;
    CHECK_FALSE(policies.relaxed_literal_move);
    policies.relaxed_literal_move = relaxed;
    auto program = compileDaScript("relaxed_literal_move_policy.das", access, logs, group, policies);
    REQUIRE(program);
    for (auto & error : program->errors) {
        logs << reportError(error.at, error.what, error.extra, error.fixme, error.cerr);
    }
    INFO(logs.str());
    REQUIRE(program->failed() == !succeeds);
    if (!succeeds) return;
    Context context(program->getContextStackSize());
    REQUIRE(program->simulate(context, logs));
    auto fn = context.findFunction("test");
    REQUIRE(fn);
    auto result = context.evalWithCatch(fn, nullptr);
    REQUIRE(context.getException() == nullptr);
    CHECK(cast<int32_t>::to(result) == 2);
}

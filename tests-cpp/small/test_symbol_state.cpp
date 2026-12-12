#include <doctest/doctest.h>
#include "daScript/daScript.h"

using namespace das;

#define PROGRAM_A_PATH "/tests-cpp/small/test_symbol_state_a.das"
#define PROGRAM_B_PATH "/tests-cpp/small/test_symbol_state_b.das"

// src/ast/ARCHITECTURE.md#program-scoped-symbol-state
TEST_CASE("symbol use and context slots are per program, not per shared function") {
    TextPrinter tout;
    auto fAccess = make_smart<FsFileAccess>();
    CodeOfPolicies policies;
    policies.keep_symbol_tables = true;
    ModuleGroup groupA;
    auto a = compileDaScript(getDasRoot() + PROGRAM_A_PATH, fAccess, tout, groupA, policies);
    REQUIRE(a);
    REQUIRE_FALSE(a->failed());
    Context ctxA(a->getContextStackSize());
    REQUIRE(a->simulate(ctxA, tout));
    auto shared = Module::require("test_symbol_state_shared");
    REQUIRE(shared);
    auto usedByA = shared->findUniqueFunction("used_by_a");
    auto usedByB = shared->findUniqueFunction("used_by_b");
    REQUIRE(usedByA);
    REQUIRE(usedByB);
    CHECK(a->isUsed(usedByA));
    CHECK_FALSE(a->isUsed(usedByB));
    CHECK_GE(a->indexOf(usedByA), 0);
    CHECK_EQ(a->indexOf(usedByB), -2);

    ModuleGroup groupB;
    auto b = compileDaScript(getDasRoot() + PROGRAM_B_PATH, fAccess, tout, groupB, policies);
    REQUIRE(b);
    REQUIRE_FALSE(b->failed());
    Context ctxB(b->getContextStackSize());
    REQUIRE(b->simulate(ctxB, tout));
    CHECK(b->isUsed(usedByB));
    CHECK_FALSE(b->isUsed(usedByA));
    CHECK_GE(b->indexOf(usedByB), 0);
    CHECK_EQ(b->indexOf(usedByA), -2);

    CHECK(a->isUsed(usedByA));
    CHECK_FALSE(a->isUsed(usedByB));
    CHECK_GE(a->indexOf(usedByA), 0);
    CHECK_EQ(a->indexOf(usedByB), -2);

    a->setJitSelected(usedByA, true);
    CHECK(a->isJitSelected(usedByA));
    CHECK_FALSE(b->isJitSelected(usedByA));
    CHECK_FALSE(bool(usedByA->requestJit));
    a->clearJitSelection();
    CHECK_FALSE(a->isJitSelected(usedByA));
}

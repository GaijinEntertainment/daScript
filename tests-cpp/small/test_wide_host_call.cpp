#include <doctest/doctest.h>

#include "daScript/daScript.h"

#include <cstring>

using namespace das;

#define SCRIPT_PATH "/tests-cpp/small/test_wide_host_call.das"

TEST_CASE("a host call of a function with a wide vector result or argument") {
    TextPrinter tout;
    ModuleGroup dummyLibGroup;
    auto fAccess = make_smart<FsFileAccess>();
    auto program = compileDaScript(getDasRoot() + SCRIPT_PATH, fAccess, tout, dummyLibGroup);
    REQUIRE_FALSE(program->failed());
    Context ctx(program->getContextStackSize());
    REQUIRE(program->simulate(ctx, tout));

    SUBCASE("a one-expression function returns its wide result into the host buffer") {
        auto fn = ctx.findFunction("wide_splat");
        REQUIRE(fn);
        alignas(32) float lanes[8] = {};
        vec4f args[1] = { cast<float>::from(2.5f) };
        ctx.evalWithCatch(fn, args, lanes);
        REQUIRE_MESSAGE(ctx.getException() == nullptr, ctx.getException());
        for ( int i = 0; i != 8; ++i ) CHECK(lanes[i] == 2.5f);
    }

    SUBCASE("a framed function returns its wide result into the host buffer") {
        auto fn = ctx.findFunction("wide_ramp");
        REQUIRE(fn);
        alignas(32) float lanes[8] = {};
        vec4f args[1] = { cast<float>::from(10.f) };
        ctx.evalWithCatch(fn, args, lanes);
        REQUIRE_MESSAGE(ctx.getException() == nullptr, ctx.getException());
        for ( int i = 0; i != 8; ++i ) CHECK(lanes[i] == 10.f + float(i));
    }

    SUBCASE("a wide argument takes two slots of the host argument array") {
        auto fn = ctx.findFunction("wide_lane_sum");
        REQUIRE(fn);
        alignas(32) float lanes[8] = { 1.f, 2.f, 3.f, 4.f, 5.f, 6.f, 7.f, 8.f };
        vec4f args[3];
        memcpy(args, lanes, sizeof(lanes));
        args[2] = cast<float>::from(2.f);
        vec4f res = ctx.evalWithCatch(fn, args);
        REQUIRE_MESSAGE(ctx.getException() == nullptr, ctx.getException());
        CHECK(cast<float>::to(res) == 72.f);
    }
}

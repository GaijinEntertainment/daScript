#include <doctest/doctest.h>

#include "daScript/daScript.h"

using namespace das;

TEST_CASE("a GcRootLambda keeps its capture through a heap collection and lets go of a dead context") {
    TextPrinter tout;
    ModuleGroup libGroup;
    auto fAccess = make_smart<FsFileAccess>();
    auto program = compileDaScript(getDasRoot() + "/tests-cpp/small/test_retained_lambda.das", fAccess, tout, libGroup);
    REQUIRE(program);
    REQUIRE_FALSE(program->failed());
    auto ctx = make_unique<Context>(program->getContextStackSize());
    REQUIRE(program->simulate(*ctx, tout));
    Lambda lmb;
    ctx->runWithCatchAndClear([&](){
        lmb = cast<Lambda>::to(ctx->callOrFastcall(ctx->findFunction("make_greeter"), nullptr, nullptr));
    });
    GcRootLambda kept(lmb, ctx.get());
    ctx->collectHeap(nullptr, true, false);
    string text;
    ctx->runWithCatchAndClear([&](){
        ctx->callOrFastcall(ctx->findFunction("make_garbage"), nullptr, nullptr);
        text = das_invoke_lambda<char *>::invoke(ctx.get(), nullptr, kept);
    });
    CHECK(text == "rooted 42");
    ctx.reset();
    CHECK(kept.context == nullptr);
}

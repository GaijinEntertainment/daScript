#include <doctest/doctest.h>
#include "daScript/daScript.h"

using namespace das;

namespace {

const char * CALLS_SCRIPT = R"(
options gen2

[hint(noinline)]
def leaf(n : int) : int {
    return n < 0 ? -n : n * 3
}

[hint(noinline)]
def left_of(n : int) : int {
    return leaf(n) + 1
}

[export]
def two_paths(n : int) : int {
    return left_of(n) ^ leaf(n + 1)
}

[export]
def by_name(n : int) : int {
    return n < 2 ? n : by_name(n - 1) + by_name(n - 2)
}

def ping(n : int) : int {
    return n <= 0 ? 0 : pong(n - 1) + 1
}

def pong(n : int) : int {
    return n <= 0 ? 0 : ping(n - 1) + leaf(n)
}

[export]
def into_cycle(n : int) : int {
    return ping(n)
}
)";

}

TEST_CASE("keep_alive: only a function on a cycle of calls is marked recursive, not one with two paths to a callee") {
    auto fAccess = make_smart<FsFileAccess>();
    fAccess->setFileInfo("keep_alive_calls.das", make_unique<TextFileInfo>(CALLS_SCRIPT, uint32_t(strlen(CALLS_SCRIPT)), false));
    TextWriter logs;
    ModuleGroup libGroup;
    CodeOfPolicies policies;
    policies.keep_alive = true;
    auto program = compileDaScript("keep_alive_calls.das", fAccess, logs, libGroup, policies);
    REQUIRE_MESSAGE(!program->failed(), logs.str());
    Context context(program->getContextStackSize());
    REQUIRE_MESSAGE(program->simulate(context, logs), logs.str());
    auto recursive = [&] ( const string & name ) {
        auto fn = program->thisModule->findUniqueFunction(name);
        REQUIRE_MESSAGE(fn, name);
        return bool(fn->recursive);
    };
    for ( const string name : { "by_name", "ping", "pong" } ) CHECK_MESSAGE(recursive(name), name);
    for ( const string name : { "leaf", "left_of", "two_paths", "into_cycle" } ) CHECK_MESSAGE(!recursive(name), name);
}

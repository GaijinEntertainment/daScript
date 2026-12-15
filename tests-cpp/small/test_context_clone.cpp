#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/simulate/fs_file_info.h"

using namespace das;

TEST_CASE("a clone takes no pointer that is valid only while its program simulates") {
    const char * src =
        "options gen2\n"
        "[export]\n"
        "def main {\n"
        "}\n";
    auto access = make_smart<FsFileAccess>();
    access->setFileInfo("ctx_clone.das", make_unique<TextFileInfo>(src, uint32_t(strlen(src)), false));
    TextWriter logs;
    ModuleGroup group;
    auto program = compileDaScript("ctx_clone.das", access, logs, group);
    REQUIRE(program);
    REQUIRE_FALSE(program->failed());
    ContextPtr ctx(new Context(program->getContextStackSize()));
    REQUIRE(program->simulate(*ctx, logs));
    DebugInfoHelper helper;
    ctx->thisProgram = program.get();
    ctx->thisHelper = &helper;
    program->isSimulating = true;
    ContextPtr during(new Context(*ctx, 0u));
    CHECK(during->thisProgram == nullptr);
    CHECK(during->thisHelper == nullptr);
    program->isSimulating = false;
    ctx->thisHelper = nullptr;
    ContextPtr after(new Context(*ctx, 0u));
    CHECK(after->thisProgram == program.get());
    ctx->thisProgram = nullptr;
}

#include <doctest/doctest.h>

#include "daScript/daScript.h"

#include <cstring>
#include <cstdlib>
#include <string>

extern "C" {
    DAS_API das::Context * jit_create_standalone_ctx ( uint64_t totalVariables,
                                                       uint64_t totalFunctions,
                                                       uint64_t globalStringHeapSize,
                                                       uint64_t globalsSize,
                                                       uint64_t sharedSize,
                                                       bool pinvoke,
                                                       uint64_t stackSize );
    DAS_API int32_t jit_lib_invoke_guarded ( das::Context * ctx,
                                             void (*tramp)(das::Context *, void *),
                                             void * frame,
                                             int32_t frameSize );
    DAS_API das::Context * jit_lib_create_finish ( das::Context * ctx, int32_t ok, char ** err );
    DAS_API void jit_lib_free_error ( char ** err );
    DAS_API void jit_lib_free_fileinfo ( int32_t * guard, void (*destructor)() );
    DAS_API const char * jit_lib_last_error ( das::Context * ctx );
    DAS_API void jit_destroy_standalone_ctx ( das::Context * ctx );
    DAS_API int32_t jit_lib_run_once ( int32_t * guard, void ** env, void (*fn)() );
    DAS_API void * jit_register_module_once ( const char * dasName, das::Module * (*reg)() );
}

namespace {

static int g_ran = 0;

static void tramp_quiet ( das::Context *, void * frame ) {
    if ( frame ) *(int *) frame = 7;
    g_ran ++;
}

static void tramp_raises ( das::Context * ctx, void * ) {
    ctx->throw_error("boom in the body");
}

static int g_once_calls = 0;
static void bump_once () { g_once_calls ++; }

static int g_fileinfo_frees = 0;
static void count_fileinfo_free () { g_fileinfo_frees ++; }

static das::Context * make_ctx () {
    return jit_create_standalone_ctx(0, 1, 0, 0, 0, false, 16 * 1024);
}

}

TEST_CASE("jit_lib_invoke_guarded runs a body and reports success") {
    das::Context * ctx = make_ctx();
    REQUIRE(ctx != nullptr);
    g_ran = 0;
    int slot = 0;
    CHECK(jit_lib_invoke_guarded(ctx, &tramp_quiet, &slot, 256) == 1);
    CHECK(g_ran == 1);
    CHECK(slot == 7);
    CHECK(jit_lib_last_error(ctx) == nullptr);
    jit_destroy_standalone_ctx(ctx);
}

TEST_CASE("jit_lib_invoke_guarded turns a das panic into a return code plus a message") {
    das::Context * ctx = make_ctx();
    REQUIRE(ctx != nullptr);
    CHECK(jit_lib_invoke_guarded(ctx, &tramp_raises, nullptr, 256) == 0);
    const char * err = jit_lib_last_error(ctx);
    REQUIRE(err != nullptr);
    CHECK(std::strstr(err, "boom in the body") != nullptr);

    int slot = 0;
    CHECK(jit_lib_invoke_guarded(ctx, &tramp_quiet, &slot, 256) == 1);
    CHECK(slot == 7);
    CHECK(jit_lib_last_error(ctx) == nullptr);
    jit_destroy_standalone_ctx(ctx);
}

TEST_CASE("jit_lib_create_finish drops a context whose init raised, and keeps the message until jit_lib_free_error") {
    das::Context * ctx = make_ctx();
    REQUIRE(ctx != nullptr);
    jit_lib_invoke_guarded(ctx, &tramp_raises, nullptr, 256);
    char * slot = nullptr;
    CHECK(jit_lib_create_finish(ctx, 0, &slot) == nullptr);
    REQUIRE(slot != nullptr);
    CHECK(std::strstr(slot, "boom in the body") != nullptr);

    das::Context * good = make_ctx();
    REQUIRE(good != nullptr);
    CHECK(jit_lib_create_finish(good, 1, &slot) == good);
    CHECK(jit_lib_last_error(nullptr) == nullptr);
    jit_destroy_standalone_ctx(good);
    jit_lib_free_error(&slot);
    CHECK(slot == nullptr);
}

TEST_CASE("jit_lib_free_fileinfo frees the FileInfo of a created library, once") {
    g_fileinfo_frees = 0;
    int32_t never_created = 0;
    jit_lib_free_fileinfo(&never_created, &count_fileinfo_free);
    CHECK(g_fileinfo_frees == 0);
    CHECK(never_created == 0);

    int32_t owner = 1;
    jit_lib_free_fileinfo(&owner, &count_fileinfo_free);
    CHECK(g_fileinfo_frees == 1);
    CHECK(owner == 3);
    jit_lib_free_fileinfo(&owner, &count_fileinfo_free);
    CHECK(g_fileinfo_frees == 1);

    int32_t guest = 2;
    jit_lib_free_fileinfo(&guest, &count_fileinfo_free);
    CHECK(g_fileinfo_frees == 2);
    CHECK(guest == 3);
}

TEST_CASE("jit_lib_run_once runs a library's init in a process that already carries a runtime") {
    das::daScriptEnvironment::ensure();
    REQUIRE(das::daScriptEnvironment::getBound() != nullptr);
    REQUIRE(das::daScriptEnvironment::getBound()->modules != nullptr);
    g_once_calls = 0;
    int32_t guard = 0;
    void * env = nullptr;
    CHECK(jit_lib_run_once(&guard, &env, &bump_once) == 1);
    CHECK(g_once_calls == 1);
    CHECK(guard == 2);
    CHECK(env == (void *) das::daScriptEnvironment::getBound());
    CHECK(jit_lib_run_once(&guard, &env, &bump_once) == 1);
    CHECK(g_once_calls == 1);
    CHECK(das::daScriptEnvironment::getBound()->modules != nullptr);
}

TEST_CASE("jit_register_module_once hands back a module the process already registered") {
    das::daScriptEnvironment::ensure();
    das::Module * have = das::Module::require("math");
    REQUIRE(have != nullptr);
    CHECK(jit_register_module_once("math", nullptr) == (void *) have);
}

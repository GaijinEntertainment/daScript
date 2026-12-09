#include "daScript/ast/ast.h"
#include "daScript/ast/ast_handle.h"
#include "daScript/daScriptModule.h"
#include "daScript/misc/platform.h"   // DAS_CC_API

static const das::LazyBuiltinModule g_lazyBuiltinModules[] = {
    { "rtti_core",      &::register_Module_Rtti },
    { "ast_core",       &::register_Module_Ast },
    { "jit",            &::register_Module_Jit },
    { "debugapi",       &::register_Module_Debugger },
    { "network_core",   &::register_Module_Network },
    { "uriparser",      &::register_Module_UriParser },
    { "jobque",         &::register_Module_JobQue },
    { "fio_core",       &::register_Module_FIO },
    { nullptr,          nullptr },
};

static void register_builtin_modules_impl() {
    using das::Module;
    NEED_FUSION;
    if (!Module::require("$")) {
        NEED_MODULE(Module_BuiltIn);
    }
    if (!Module::require("math")) {
        NEED_MODULE(Module_Math);
    }
    if (!Module::require("strings")) {
        NEED_MODULE(Module_Strings);
    }
    das::daScriptEnvironment::getBound()->lazyBuiltinModules = g_lazyBuiltinModules;
    if (!Module::require("dasbind")) {
        NEED_MODULE(Module_DASBIND);
    }
}

extern "C" {
    // Move to JIT compiler module, once it's here.
    DAS_CC_API void jit_register_all_builtin_modules() {
        register_builtin_modules_impl();
    }
}

namespace das {
    void register_builtin_modules() {
        // Register from namespace is not yet supported.
        register_builtin_modules_impl();
    }
}

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_handle.h"
#include "daScript/daScriptModule.h"
#include "daScript/misc/platform.h"   // DAS_CC_API

static const das::BuiltinModule g_builtinModules[] = {
    { "$",              &::register_Module_BuiltIn },
    { "math",           &::register_Module_Math },
    { "strings",        &::register_Module_Strings },
    { "rtti_core",      &::register_Module_Rtti },
    { "ast_core",       &::register_Module_Ast },
    { "jit",            &::register_Module_Jit },
    { "debugapi",       &::register_Module_Debugger },
    { "network_core",   &::register_Module_Network },
    { "uriparser",      &::register_Module_UriParser },
    { "jobque",         &::register_Module_JobQue },
    { "fio_core",       &::register_Module_FIO },
    { "dasbind",        &::register_Module_DASBIND },
    { nullptr,          nullptr },
};

static void register_builtin_modules_impl() {
    NEED_FUSION;
    das::daScriptEnvironment::ensure();
    das::daScriptEnvironment::getBound()->builtinModules = g_builtinModules;
    das::Module::require("$");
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

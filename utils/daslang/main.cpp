#include "daScript/daScript.h"
#include "daScript/daScriptModule.h"
#include "daScript/daslang_driver.h"
#include "asan_options.h"

#if __has_include("modules/external_declare.inc")
#include "modules/external_declare.inc"
#endif

static void require_static_modules() {
#if __has_include("modules/external_pull.inc")
    #include "modules/external_pull.inc"
#endif
}

static int daslang_entry ( int argc, char * argv[] ) {
    das::DaslangMainOptions options;
    options.requireStaticModules = &require_static_modules;
#ifdef DAS_AOT_MACRO_HOST
    options.aotMacros = true;
#endif
    return das::daslang_main(argc, argv, options);
}

int main ( int argc, char * argv[] ) {
    return das::runMainWithUtf8Arguments(daslang_entry, argc, argv);
}

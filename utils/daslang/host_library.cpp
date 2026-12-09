// src/misc/ARCHITECTURE_DAS_ROOT.md#root-sidecar
#include "daScript/daScript.h"
#include "daScript/daslang_driver.h"

extern "C" DAS_EXPORT_DLL int daslang_main ( int argc, char * argv[] ) {
    das::DaslangMainOptions options;
#ifdef DAS_AOT_MACRO_HOST
    options.aotMacros = true;
#endif
    return das::daslang_main(argc, argv, options);
}

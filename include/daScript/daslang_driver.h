#pragma once

#include "daScript/misc/platform.h"

namespace das {
    struct DaslangMainOptions {
        bool version2syntax = true;
        bool gen2MakeSyntax = false;
        bool aotMacros = false;
        bool exitOnLeaks = true;
        bool quietModuleCache = false;
        void (*requireStaticModules)() = nullptr;
        bool defaultModuleCache = true;
    };
    DAS_CC_API int daslang_main ( int argc, char * argv[], const DaslangMainOptions & options = DaslangMainOptions() );
}

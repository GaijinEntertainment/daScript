#pragma once

#include "daScript/misc/das_root.h"

inline bool hasLlvmDll ( const das::string & dasRoot ) {
    return das::dasIsFile((dasRoot + "/lib/LLVM.dll").c_str());
}

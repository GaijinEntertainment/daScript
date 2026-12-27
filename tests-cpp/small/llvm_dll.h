#pragma once

#include <cstdio>
#include <string>

inline bool hasLlvmDll ( const std::string & dasRoot ) {
    if ( FILE * f = fopen((dasRoot + "/lib/LLVM.dll").c_str(), "rb") ) {
        fclose(f);
        return true;
    }
    return false;
}

#pragma once

#include "daScript/misc/platform.h"

namespace das {
    class Module;
    class Function;
    DAS_API char * safe_pass_string ( const char * str );
    DAS_API void dasbind_set_library ( Module * dasbind, const char * alias, const char * libraries );
    DAS_API void dasbind_set_search_paths ( Module * dasbind, const vector<string> & paths );
    DAS_API void * dasbind_get_library ( const char * library );
    DAS_API void * dasbind_resolve_or_error ( const char * mangledName, string & err );
    DAS_API bool dasbind_is_extern ( const Function * fn );
}
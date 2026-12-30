#pragma once

#include "daScript/misc/vectypes.h"
#include "daScript/misc/arraytype.h"
#include "daScript/misc/smart_ptr.h"
#include "daScript/simulate/fused_math.h"

namespace das {

    class Context;
    struct LineInfo;
    struct LineInfoArg;
    class Function;
    struct ExprCallFunc;
    struct ExprStringBuilder;

    struct TypeDecl;
    typedef TypeDecl * TypeDeclPtr;

    float4 das_invoke_code ( void * pfun, vec4f anything, void * cmres, Context * context );
    void * das_alloc_jit_code ( uint64_t size, Context & context );
    bool das_protect_jit_code ( void * code, uint64_t size );
    void das_free_jit_code ( void * code, uint64_t size );
    bool das_add_jit_unwind ( void * code, void * table, uint32_t count, Context & context );
    void das_remove_jit_unwind ( void * table );
    bool das_is_jit_function ( const Func func );
    bool das_is_aot_function ( const Func func );
    bool das_has_jit_fastpath ( const Func func );
    void das_drop_jit_fastpath ( const Func func );
    bool das_remove_jit ( const Func func );
    bool das_instrument_jit ( void * pfun, const Func func, const LineInfo & info, Context & context );
    void * das_instrument_line_info ( const LineInfo & info, Context * context, LineInfoArg * at );
    void * das_get_builtin_function_address ( Function * fn, Context * context, LineInfoArg * at );
    const char * das_get_builtin_function_link_name ( Function * fn, Context * context, LineInfoArg * at );
    void * das_get_strict_builtin_function_address ( Function * fn, Context * context, LineInfoArg * at );
    const char * das_get_strict_builtin_function_link_name ( Function * fn, Context * context, LineInfoArg * at );
}

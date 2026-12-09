#pragma once

#include "daScript/simulate/aot.h"
#include "daScript/simulate/simulate.h"

namespace das {
    struct DAS_API AotFactory {
        bool is_cmres;
        void * fn;
        vec4f (*wrappedFn)(Context*);
        bool is_jit = false;
        const char * declineReason = nullptr;
        AotFactory(bool is_cmres, void *fn, vec4f(*wrappedFn)(Context*))
            : is_cmres(is_cmres), fn(fn), wrappedFn(wrappedFn) {}
        explicit AotFactory(void *jitFn)
            : is_cmres(false), fn(jitFn), wrappedFn(nullptr), is_jit(true) {}
        static AotFactory declined ( const char * reason ) {
            AotFactory factory(nullptr);
            factory.declineReason = reason;
            return factory;
        }

        SimNode * operator ()(Context &ctx) const;
    };
    struct AotLibrary : unordered_map<uint64_t,AotFactory> {
        das_hash_map<uint64_t,void *> byName;
        das_hash_set<uint64_t> astConstants;
    };

    typedef void ( * RegisterAotFunctions ) ( AotLibrary & );

    struct DAS_API AotListBase {
        AotListBase( RegisterAotFunctions prfn );
        static void registerAot ( AotLibrary & lib );

        AotListBase * tail = nullptr;
        static AotListBase * head;
        RegisterAotFunctions regFn;
    };

    DAS_API void aotLibraryEmplace ( AotLibrary & lib, uint64_t hash, const AotFactory & factory );

    DAS_API AotLibrary & getGlobalAotLibrary();
    DAS_API void * findPrebuiltFunction ( uint64_t mangledNameHash );
    DAS_API bool prebuiltHasAstConstants ( uint64_t mangledNameHash );
    DAS_API void clearGlobalAotLibrary();

    // makeAotJitNode builds a SimNode_Jit (defined in jit_runtime.cpp, where it is visible);
    SimNode * makeAotJitNode ( Context & ctx, void * publ );

}


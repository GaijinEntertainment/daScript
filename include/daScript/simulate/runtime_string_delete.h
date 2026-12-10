#pragma once

#include "daScript/simulate/simulate.h"
#include "daScript/simulate/simulate_visit_op.h"

namespace das
{
    struct DAS_API StringIterator : Iterator {
        StringIterator ( char * st, LineInfo * at ) : Iterator(at), str(st) {}
        virtual bool first ( Context & context, char * value ) override;
        virtual bool next  ( Context & context, char * value ) override;
        virtual void close ( Context & context, char * value ) override;
        char * str;
    };

    DAS_SIMNODE_CLASSES_BEGIN
    struct SimNode_StringIterator : SimNode {
        SimNode_StringIterator ( const LineInfo & at, SimNode * s )
            : SimNode(at), source(s) { }
        virtual SimNode * visit ( SimVisitor & vis ) override;
        virtual vec4f DAS_EVAL_ABI eval ( Context & context ) override;
        SimNode *   source;
    };
    DAS_SIMNODE_CLASSES_END
}

#include "daScript/simulate/simulate_visit_op_undef.h"


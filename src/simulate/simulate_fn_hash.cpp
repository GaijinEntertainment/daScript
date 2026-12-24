#include "daScript/misc/platform.h"

#include "daScript/ast/ast.h"
#include "daScript/simulate/hash.h"
#include "daScript/simulate/simulate_nodes.h"

#include <cinttypes>

namespace das {

#if 1
#define debug_hash(...)
#else
#define debug_hash  printf
#endif


    struct SimFnHashVisitor :  SimVisitor {
        Context * context = nullptr;
        SimFnHashVisitor ( Context * ctx )
            : context(ctx) {
        }
        // 64 bit FNV1a
        const uint64_t fnv_prime = 1099511628211ul;
        uint64_t offset_basis = 14695981039346656037ul;
        __forceinline void write ( const void * pb, uint32_t size ) {
            const uint8_t * block = (const uint8_t *) pb;
            while ( size-- ) {
                offset_basis = ( offset_basis ^ *block++ ) * fnv_prime;
            }
            debug_hash("%" PRIx64 " ", offset_basis);
        }
        __forceinline void write ( const void * pb ) {
            const uint8_t * block = (const uint8_t *) pb;
            for (; *block; block++) {
                offset_basis = ( offset_basis ^ *block ) * fnv_prime;
            }
            debug_hash("[%s] %" PRIx64 " ", (const char *) pb, offset_basis);
        }
        __forceinline uint64_t getHash() const  {
            return (offset_basis <= 1) ? fnv_prime : offset_basis;
        }
        das_set<const StructInfo *> reflected;
        void reflectedDefaults ( const TypeInfo * ti ) {
            if ( !ti ) return;
            if ( ti->type == Type::tStructure && ti->structType ) {
                auto st = ti->structType;
                if ( !reflected.insert(st).second ) return;
                // Shared AOT modules and their callers can have different RTTI policies.
                // Key the declaration independently of which payloads the caller emits.
                write(&st->hash, sizeof(st->hash));
                for ( uint32_t i = 0; i < st->count; ++i ) {
                    auto field = st->fields[i];
                    uint32_t flags = field->flags & (TypeInfo::flag_defaultZero
                        | TypeInfo::flag_hasInitValue | TypeInfo::flag_defaultStruct);
                    write(&flags, sizeof(flags));
                    if ( flags & (TypeInfo::flag_hasInitValue | TypeInfo::flag_defaultStruct) ) {
                        if ( field->type == Type::tString ) {
                            auto value = field->sValue ? field->sValue : "";
                            write(value, uint32_t(strlen(value)) + 1);
                        } else {
                            write(&field->value, sizeof(field->value));
                        }
                    }
                    for ( uint32_t a = 0; a < field->annotation_argument_count; ++a ) {
                        auto & arg = field->annotation_arguments[a];
                        if ( arg.type == Type::tBool && arg.bValue && strcmp(arg.name, "always") == 0 )
                            write("always");
                    }
                    reflectedDefaults(field);
                }
            }
            reflectedDefaults(ti->firstType);
            reflectedDefaults(ti->secondType);
            if ( ti->argTypes ) {
                for ( uint32_t i = 0; i < ti->argCount; ++i ) reflectedDefaults(ti->argTypes[i]);
            }
        }
        virtual void preVisit ( SimNode * node ) override {
            auto flags = node->rtti_node_flags();
            if ( flags & SimNode::rtti_CallBase ) {
                auto call = static_cast<SimNode_CallBase *>(node);
                if ( call->types ) {
                    for ( int i = 0; i < call->nArguments; ++i ) reflectedDefaults(call->types[i]);
                }
            } else if ( flags & SimNode::rtti_TypeInfo ) {
                reflectedDefaults(static_cast<SimNode_TypeInfo *>(node)->typeInfo);
            }
        }
        // semantic walker
        virtual void op ( const char * name, uint32_t sz, const string & TT ) override {
            write(name);
            if ( sz ) write(&sz, sizeof(sz));
            if ( !TT.empty() ) write(TT.c_str());
        }
        virtual void sp ( uint32_t stackTop,  const char * op ) override {
            write(&stackTop, sizeof(stackTop));
            write(op);
        }
        virtual void arg ( Func, const char * mangledName, const char * argN ) override {
            write(mangledName);
            write(argN);
        }
        virtual void arg ( Func, uint32_t mangledNameHash, const char * argN ) override {
            write(&mangledNameHash, sizeof(mangledNameHash));
            write(argN);
        }
        virtual void arg ( int32_t argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( uint32_t argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( const char * argV,  const char * argN  ) override {
            if ( argV ) {
                write(argV);
                if ( auto blobLength = context && context->constStringHeap ? context->constStringHeap->blobLength(argV) : 0 ) write(argV, blobLength);
            }
            write(argN);
        }
        virtual void arg ( vec4f argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( uint64_t argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( bool argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( float argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void arg ( double argV,  const char * argN ) override {
            write(&argV,sizeof(argV));
            write(argN);
        }
        virtual void sub ( SimNode ** nodes, uint32_t count, const char * argN ) override {
            write(&count, sizeof(count));
            write(argN);
            for ( uint32_t t=0; t!=count; ++t ) {
                nodes[t] = nodes[t]->visit(*this);
            }
        }
        virtual SimNode * sub ( SimNode * node, const char * opN ) override {
            write(opN);
            return SimVisitor::sub(node, opN);
        }
    };

    uint64_t getSemanticHash ( SimNode * node, Context * context ) {
        debug_hash("\n");
        SimFnHashVisitor hashV(context);
        node->visit(hashV);
        debug_hash("\n");
        return hashV.getHash();
    }

    uint64_t getFunctionHash ( Function * fun, SimNode * node, Context * context ) {
        debug_hash("\n%s\n", fun->getMangledName().c_str());
        SimFnHashVisitor hashV(context);
        // append return type and result type
        uint64_t resT = fun->result->getSemanticHash();
        hashV.write(&resT, sizeof(uint64_t));
        debug_hash("\nresult <%s> = %" PRIx64 "\n", fun->result->getMangledName().c_str(), resT);
        for ( auto & arg : fun->arguments ) {
            uint64_t argT = arg->type->getSemanticHash();
            hashV.write(&argT, sizeof(argT));
            debug_hash("arg %s <%s> = %" PRIx64 "\n", arg->type->getMangledName().c_str(), arg->name.c_str(), argT);
        }

        // append code
        node->visit(hashV);
        if ( fun->aotHashDeppendsOnArguments ) {
            for ( auto & arg : fun->arguments ) {
                hashV.write(arg->name.c_str());
                if ( arg->init ) {
                    TextWriter tw;
                    tw << *(arg->init);
                    hashV.write(tw.str().c_str());
                }
            }
        }
        uint64_t res = hashV.getHash();
        debug_hash("\n%s = %" PRIx64 "\n", fun->getMangledName().c_str(), res);
        return res;
    }
}

#include "daScript/misc/platform.h"

#include "daScript/simulate/bin_serializer.h"
#include "daScript/simulate/simulate.h"
#include "daScript/simulate/hash.h"

namespace das {

#ifndef DEBUG_BIN_DATA
#define DEBUG_BIN_DATA(...)
#endif

    struct BinDataSerialize : DataWalker {
        char * bytesAt = nullptr;
        LineInfo * debugInfo = nullptr;
        uint32_t bytesAllocated = 0;
        uint32_t bytesWritten = 0;
        uint32_t bytesGrow = 1024;
        bool nullLambda = false;
    // writer
        BinDataSerialize ( Context & ctx, LineInfo * at ) {
            DEBUG_BIN_DATA("writing\n");
            context = &ctx;
            debugInfo = at;
            reading = false;
        }
        BinDataSerialize ( Context & ctx, LineInfo * at, char * b, uint32_t l ) {
            context = &ctx;
            debugInfo = at;
            reading = true;
            bytesAt = b;
            bytesAllocated = l;
            DEBUG_BIN_DATA("reading %i bytes\n", bytesAllocated);
        }
        __forceinline void read ( void * data, uint32_t size ) {
            if ( size <= bytesAllocated && bytesWritten <= bytesAllocated - size ) {
                DEBUG_BIN_DATA("reading %i bytes at %i\n", size, bytesWritten );
                memcpy ( data, bytesAt + bytesWritten, size );
                bytesWritten += size;
            } else {
                error("binary data too short");
            }
        }
        __forceinline void write ( void * data, uint32_t size ) {
            if ( !size ) return;
            if ( bytesWritten + size > bytesAllocated ) {
                uint32_t newSize = das::max ( bytesAllocated + bytesGrow, bytesWritten + size );
                bytesAt = context->reallocate(bytesAt, bytesAllocated, newSize, debugInfo);
                context->heap->mark_comment(bytesAt, "binary serializer write");
                bytesAllocated = newSize;
            }
            DEBUG_BIN_DATA("writing %i bytes at %i\n", size, bytesWritten );
            memcpy ( bytesAt + bytesWritten, data, size );
            bytesWritten += size;
        }
        template <typename TT>
        __forceinline void save ( TT & data ) {
            write ( &data, sizeof(TT) );
        }
        template <typename TT>
        __forceinline void load ( TT & data ) {
            read ( &data, sizeof(TT) );
        }
        template <typename TT>
        __forceinline void serialize ( TT & data ) {
            if ( reading ) {
                read ( &data, sizeof(TT) );
            } else {
                write ( &data, sizeof(TT) );
            }
        }
        __forceinline void verify ( uint32_t & data ) {
            if ( reading ) {
                uint32_t test = 0;
                load(test);
                DEBUG_BIN_DATA("verify, reading %xi\n", test);
                if ( test != data ) {
                    error("binary data type mismatch");
                }
            } else {
                DEBUG_BIN_DATA("verify, writing %xi\n", data);
                save(data);
            }
        }
        __forceinline void verify_hash ( uint64_t & data ) {
            if ( reading ) {
                uint64_t test = 0;
                load(test);
                DEBUG_BIN_DATA("verify, reading %xi\n", test);
                if ( test != data ) {
                    error("binary data type mismatch");
                }
            } else {
                DEBUG_BIN_DATA("verify, writing %xi\n", data);
                save(data);
            }
        }
        void close () {
            if ( !reading && bytesAt ) {
                DEBUG_BIN_DATA("close at %i bytes\n\n", bytesWritten);
                bytesAt = context->reallocate(bytesAt, bytesAllocated, bytesWritten, debugInfo);
                bytesAllocated = bytesWritten;
            }
        }
    // data structures
        static bool isByteArray ( TypeInfo * ti ) {
            auto element = ti->firstType;
            return element->type == Type::tUInt8 && element->dimSize == 0
                && !(element->flags & TypeInfo::flag_ref);
        }
        virtual bool canVisitArray ( Array * pa, TypeInfo * ti ) override {
            if ( !isByteArray(ti) ) return true;
            beforeArray(pa, ti);
            if ( pa->size ) {
                if ( pa->size > UINT32_MAX - bytesWritten ) {
                    error("binary byte array is too large");
                    return false;
                }
                if ( reading ) read(pa->data, uint32_t(pa->size));
                else write(pa->data, uint32_t(pa->size));
            }
            return false;
        }
        virtual void beforeStructure ( char *, StructInfo * si ) override {
            verify_hash(si->hash);
        }
        virtual void beforeDim ( char *, TypeInfo * ti ) override {
            verify_hash(ti->hash);
            verify(ti->dimSize);
        }
        virtual void beforeArray ( Array * pa, TypeInfo * ti ) override {
            verify_hash(ti->hash);
            if ( reading ) {
                uint64_t newSize = 0;
                load(newSize);
                if ( isByteArray(ti) && newSize > bytesAllocated - bytesWritten ) {
                    error("binary data too short");
                    return;
                }
                array_clear(*context, *pa, /*at*/nullptr);
                // exact reserve first: the final size is known, so the resize never grows -
                // no pow2 slack on big payloads, and no max_unreserved_size panic
                array_reserve(*context, *pa, newSize, ti->firstType->size, /*at*/nullptr);
                array_resize(*context, *pa, newSize, ti->firstType->size, true, /*at*/nullptr);
            } else {
                save(pa->size);
            }
        }
        virtual void beforeVariant ( char * ps, TypeInfo * ti ) override {
            int32_t & active = *(int32_t *)ps;
            int32_t index = active;
            serialize(index);
            if ( !reading ) return;
            if ( uint32_t(index) >= ti->argCount ) {
                error("binary data has an invalid variant index");
                return;
            }
            if ( index != active ) memset(ps, 0, ti->size);
            active = index;
        }
        virtual void beforeTable ( Table *, TypeInfo * ) override {
            error("binary serialization of tables is not supported");
        }
        virtual void beforePtr ( char *, TypeInfo * ) override {
            error("binary serialization of pointers is not supported");
        }
        virtual void beforeHandle ( char *, TypeInfo * ti ) override {
            verify_hash(ti->hash);
        }
    // types
        virtual void String ( char * & data ) override {
            DEBUG_BIN_DATA("string\n");
            if ( reading ) {
                uint32_t length = 0;
                load ( length );
                char * temp = new char[length+1];
                read ( temp, length );
                data = (char *) context->allocateString(temp,length, debugInfo);
                delete [] temp;
            } else {
                uint32_t length = stringLengthSafe(*context, data);
                save ( length );
                write ( data, length );
            }
        }
        virtual void Bool ( bool & data ) override {
            serialize(data);
        }
        virtual void Int8 ( int8_t & data ) override {
            serialize(data);
        }
        virtual void UInt8 ( uint8_t & data ) override {
            serialize(data);
        }
        virtual void Int16 ( int16_t & data ) override {
            serialize(data);
        }
        virtual void UInt16 ( uint16_t & data ) override {
            serialize(data);
        }
        virtual void Int64 ( int64_t & data ) override {
            serialize(data);
        }
        virtual void UInt64 ( uint64_t & data ) override {
            serialize(data);
        }
        virtual void Double ( double & data ) override {
            serialize(data);
        }
        virtual void Float ( float & data ) override {
            serialize(data);
        }
        virtual void Int ( int32_t & data ) override {
            serialize(data);
        }
        virtual void UInt ( uint32_t & data ) override {
            serialize(data);
        }
        virtual void Bitfield ( uint32_t & data, TypeInfo * ) override {
            serialize(data);
        }
        virtual void Bitfield8 ( uint8_t & data, TypeInfo * ) override {
            serialize(data);
        }
        virtual void Bitfield16 ( uint16_t & data, TypeInfo * ) override {
            serialize(data);
        }
        virtual void Bitfield64 ( uint64_t & data, TypeInfo * ) override {
            serialize(data);
        }
        virtual void Int2 ( int2 & data ) override {
            serialize(data);
        }
        virtual void Int3 ( int3 & data ) override {
            serialize(data);
        }
        virtual void Int4 ( int4 & data ) override {
            serialize(data);
        }
        virtual void UInt2 ( uint2 & data ) override {
            serialize(data);
        }
        virtual void UInt3 ( uint3 & data ) override {
            serialize(data);
        }
        virtual void UInt4 ( uint4 & data ) override {
            serialize(data);
        }
        virtual void Float2 ( float2 & data ) override {
            serialize(data);
        }
        virtual void Float3 ( float3 & data ) override {
            serialize(data);
        }
        virtual void Float4 ( float4 & data ) override {
            serialize(data);
        }
        virtual void Range ( range & data ) override {
            serialize(data);
        }
        virtual void URange ( urange & data ) override {
            serialize(data);
        }
        virtual void Range64 ( range64 & data ) override {
            serialize(data);
        }
        virtual void URange64 ( urange64 & data ) override {
            serialize(data);
        }
        virtual void Float16 ( float16_t & data ) override {
            serialize(data);
        }
        virtual void Half2 ( half2 & data ) override {
            serialize(data);
        }
        virtual void Half3 ( half3 & data ) override {
            serialize(data);
        }
        virtual void Half4 ( half4 & data ) override {
            serialize(data);
        }
        virtual void Half8 ( half8 & data ) override {
            serialize(data);
        }
        virtual void Short2 ( short2 & data ) override {
            serialize(data);
        }
        virtual void Short3 ( short3 & data ) override {
            serialize(data);
        }
        virtual void Short4 ( short4 & data ) override {
            serialize(data);
        }
        virtual void Short8 ( short8 & data ) override {
            serialize(data);
        }
        virtual void UShort2 ( ushort2 & data ) override {
            serialize(data);
        }
        virtual void UShort3 ( ushort3 & data ) override {
            serialize(data);
        }
        virtual void UShort4 ( ushort4 & data ) override {
            serialize(data);
        }
        virtual void UShort8 ( ushort8 & data ) override {
            serialize(data);
        }
        virtual void Byte2 ( byte2 & data ) override {
            serialize(data);
        }
        virtual void Byte3 ( byte3 & data ) override {
            serialize(data);
        }
        virtual void Byte4 ( byte4 & data ) override {
            serialize(data);
        }
        virtual void Byte8 ( byte8 & data ) override {
            serialize(data);
        }
        virtual void Byte16 ( byte16 & data ) override {
            serialize(data);
        }
        virtual void UByte2 ( ubyte2 & data ) override {
            serialize(data);
        }
        virtual void UByte3 ( ubyte3 & data ) override {
            serialize(data);
        }
        virtual void UByte4 ( ubyte4 & data ) override {
            serialize(data);
        }
        virtual void UByte8 ( ubyte8 & data ) override {
            serialize(data);
        }
        virtual void UByte16 ( ubyte16 & data ) override {
            serialize(data);
        }
        virtual void VFloat8 ( vfloat8 & data ) override {
            serialize(data);
        }
        virtual void VFloat16 ( vfloat16 & data ) override {
            serialize(data);
        }
        virtual void VInt8 ( vint8 & data ) override {
            serialize(data);
        }
        virtual void VInt16 ( vint16 & data ) override {
            serialize(data);
        }
        virtual void VUInt8 ( vuint8 & data ) override {
            serialize(data);
        }
        virtual void VUInt16 ( vuint16 & data ) override {
            serialize(data);
        }
        virtual void Byte32 ( byte32 & data ) override {
            serialize(data);
        }
        virtual void Byte64 ( byte64 & data ) override {
            serialize(data);
        }
        virtual void UByte32 ( ubyte32 & data ) override {
            serialize(data);
        }
        virtual void UByte64 ( ubyte64 & data ) override {
            serialize(data);
        }
        virtual void Short16 ( short16 & data ) override {
            serialize(data);
        }
        virtual void Short32 ( short32 & data ) override {
            serialize(data);
        }
        virtual void UShort16 ( ushort16 & data ) override {
            serialize(data);
        }
        virtual void UShort32 ( ushort32 & data ) override {
            serialize(data);
        }
        virtual void Half16 ( half16 & data ) override {
            serialize(data);
        }
        virtual void Half32 ( half32 & data ) override {
            serialize(data);
        }
        virtual void FakeContext ( Context * ) override {
            DAS_ASSERT(0 && "can't serialize context");
        }
        virtual void WalkEnumeration ( int32_t & data, EnumInfo * ei ) override {
            verify_hash(ei->hash);
            serialize(data);
        }
        virtual void WalkEnumeration8 ( int8_t & data, EnumInfo * ei ) override {
            verify_hash(ei->hash);
            serialize(data);
        }
        virtual void WalkEnumeration16 ( int16_t & data, EnumInfo * ei ) override {
            verify_hash(ei->hash);
            serialize(data);
        }
        virtual void WalkEnumeration64 ( int64_t & data, EnumInfo * ei ) override {
            verify_hash(ei->hash);
            serialize(data);
        }
        virtual void Null ( TypeInfo * ) override {
            if ( nullLambda ) {
                nullLambda = false;
                return;
            }
            error("binary serialization of null pointers is not supported");
        }
        virtual void VoidPtr ( void * & ) override {
            error("binary serialization of void pointers is not supported");
        }
        virtual void beforeIterator ( Sequence *, TypeInfo * ) override {
            error("binary serialization of iterators is not supported");
        }
        virtual void WalkBlock ( Block * ) override {
            error("binary serialization of blocks is not supported");
        }
        virtual void WalkFunction ( Func * func ) override {
            if ( reading ) {
                uint64_t mnh;
                serialize(mnh);
                func->PTR = context->fnByMangledName(mnh);
            } else {
                uint64_t mnh = func->PTR ? func->PTR->mangledNameHash : 0;
                serialize(mnh);
            }
        }
        virtual void beforeLambda ( Lambda * lambda, TypeInfo * ) override {
            TypeInfo * info = nullptr;
            if ( reading ) {
                uint64_t hash = 0;
                serialize(hash);
                if ( hash == 0 ) {
                    lambda->capture = nullptr;
                    nullLambda = true;
                    return;
                }
                info = context->debugInfo->lookup[hash];    // TODO: verify if there is capture, all that
                DAS_ASSERTF(info,"type info not found. how did we get type, which is not in the typeinfo hash?");
                uint32_t size = getTypeSize(info) + 16;
                char * ptr = context->allocate(size);
                context->heap->mark_comment(ptr, "lambda (via bin serializer)");
                memset ( ptr, 0, size );
                *((TypeInfo **)ptr) = info;
                ptr += 16;
                lambda->capture = ptr;
            } else {
                info = lambda->getTypeInfo();
                uint64_t hash = info ? info->hash : 0;
                serialize(hash);
                nullLambda = info == nullptr;
            }
        }
    };

    // save ( obj, block<(bytesAt)> )
    vec4f _builtin_binary_save ( Context & context, SimNode_CallBase * call, vec4f * args ) {
        bool ok = false;
        {
            BinDataSerialize writer(context, &call->debugInfo);
            Block * block = cast<Block *>::to(args[1]);
            auto info = call->types[0];
            ok = context.runWithCatch([&]() {
                writer.walk(args[0], info);
                writer.close();
                Array borrowedBytesView;
                array_mark_locked(borrowedBytesView, writer.bytesAt, writer.bytesWritten);
                vec4f borrowedBytesArgument = cast<char *>::from((char *)&borrowedBytesView);
                context.invoke(*block, &borrowedBytesArgument, nullptr, &call->debugInfo);
            });
            context.free(writer.bytesAt, writer.bytesAllocated, &call->debugInfo);
        }
        if (!ok) context.rethrow();
        return v_zero();
    }

    // load ( obj, bytesAt )
    void _builtin_binary_load ( Context & context, LineInfo * at, TypeInfo* info, const char *data, uint64_t len, char *to) {
        if ( !(info->flags&(TypeInfo::flag_refType | TypeInfo::flag_ref)) )
            return;
        bool ok = false;
        {
            BinDataSerialize reader(context, at, const_cast<char*>(data), len);
            ok = context.runWithCatch([&]() {
                reader.walk(to, info);
            });
        }
        if (!ok) context.rethrow();
    }

    vec4f _builtin_binary_load ( Context & context, SimNode_CallBase * call, vec4f * args ) {
        Array * ba = cast<Array *>::to(args[1]);
        _builtin_binary_load(context, &call->debugInfo, call->types[0], ba->data, ba->size, cast<char *>::to(args[0]));
        return v_zero();
    }

}

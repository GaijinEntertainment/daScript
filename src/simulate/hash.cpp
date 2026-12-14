#include "daScript/misc/platform.h"


#include "daScript/simulate/hash.h"
#include "daScript/simulate/runtime_string.h"
#include "daScript/simulate/data_walker.h"

namespace das
{
    struct HashDataWalker : DataWalker, HashBuilder {
    public:
    // walker
        HashDataWalker ( Context & ctx ) {
            context = &ctx;
        }
    // data types
        virtual void Null ( TypeInfo * ti ) override    { update(ti->hash); }
        virtual void Bool ( bool & t ) override         { update(t); }
        virtual void Int8 ( int8_t & t ) override       { update(t); }
        virtual void UInt8 ( uint8_t & t ) override     { update(t); }
        virtual void Int16 ( int16_t & t ) override     { update(t); }
        virtual void UInt16 ( uint16_t & t ) override   { update(t); }
        virtual void Int64 ( int64_t & t ) override     { update(t); }
        virtual void UInt64 ( uint64_t & t ) override   { update(t); }
        virtual void String ( char * & t ) override     { updateString(t); }
        virtual void Double ( double & t ) override     { update(t); }
        virtual void Float ( float & t ) override       { update(t); }
        virtual void Int ( int32_t & t ) override       { update(t); }
        virtual void UInt ( uint32_t & t ) override     { update(t); }
        virtual void Bitfield ( uint32_t & t, TypeInfo * ti ) override { update(t); update(ti->hash); }
        virtual void Bitfield8 ( uint8_t & t, TypeInfo * ti ) override   { update(t); update(ti->hash); }
        virtual void Bitfield16 ( uint16_t & t, TypeInfo * ti ) override { update(t); update(ti->hash); }
        virtual void Bitfield64 ( uint64_t & t, TypeInfo * ti ) override { update(t); update(ti->hash); }
        virtual void Int2 ( int2 & t ) override         { update(t); }
        virtual void Int3 ( int3 & t ) override         { update(t); }
        virtual void Int4 ( int4 & t ) override         { update(t); }
        virtual void UInt2 ( uint2 & t ) override       { update(t); }
        virtual void UInt3 ( uint3 & t ) override       { update(t); }
        virtual void UInt4 ( uint4 & t ) override       { update(t); }
        virtual void Float2 ( float2 & t ) override     { update(t); }
        virtual void Float3 ( float3 & t ) override     { update(t); }
        virtual void Float4 ( float4 & t ) override     { update(t); }
        virtual void Range ( range & t ) override       { update(t); }
        virtual void URange ( urange & t ) override     { update(t); }
        virtual void Range64 ( range64 & t ) override   { update(t); }
        virtual void URange64 ( urange64 & t ) override { update(t); }
        virtual void Float16 ( float16_t & t ) override { update(t); }
        virtual void Half2 ( half2 & t ) override { update(t); }
        virtual void Half3 ( half3 & t ) override { update(t); }
        virtual void Half4 ( half4 & t ) override { update(t); }
        virtual void Half8 ( half8 & t ) override { update(t); }
        virtual void Short2 ( short2 & t ) override { update(t); }
        virtual void Short3 ( short3 & t ) override { update(t); }
        virtual void Short4 ( short4 & t ) override { update(t); }
        virtual void Short8 ( short8 & t ) override { update(t); }
        virtual void UShort2 ( ushort2 & t ) override { update(t); }
        virtual void UShort3 ( ushort3 & t ) override { update(t); }
        virtual void UShort4 ( ushort4 & t ) override { update(t); }
        virtual void UShort8 ( ushort8 & t ) override { update(t); }
        virtual void Byte2 ( byte2 & t ) override { update(t); }
        virtual void Byte3 ( byte3 & t ) override { update(t); }
        virtual void Byte4 ( byte4 & t ) override { update(t); }
        virtual void Byte8 ( byte8 & t ) override { update(t); }
        virtual void Byte16 ( byte16 & t ) override { update(t); }
        virtual void UByte2 ( ubyte2 & t ) override { update(t); }
        virtual void UByte3 ( ubyte3 & t ) override { update(t); }
        virtual void UByte4 ( ubyte4 & t ) override { update(t); }
        virtual void UByte8 ( ubyte8 & t ) override { update(t); }
        virtual void UByte16 ( ubyte16 & t ) override { update(t); }
        virtual void VFloat8 ( vfloat8 & t ) override { update(t); }
        virtual void VFloat16 ( vfloat16 & t ) override { update(t); }
        virtual void VInt8 ( vint8 & t ) override { update(t); }
        virtual void VInt16 ( vint16 & t ) override { update(t); }
        virtual void VUInt8 ( vuint8 & t ) override { update(t); }
        virtual void VUInt16 ( vuint16 & t ) override { update(t); }
        virtual void Byte32 ( byte32 & t ) override { update(t); }
        virtual void Byte64 ( byte64 & t ) override { update(t); }
        virtual void UByte32 ( ubyte32 & t ) override { update(t); }
        virtual void UByte64 ( ubyte64 & t ) override { update(t); }
        virtual void Short16 ( short16 & t ) override { update(t); }
        virtual void Short32 ( short32 & t ) override { update(t); }
        virtual void UShort16 ( ushort16 & t ) override { update(t); }
        virtual void UShort32 ( ushort32 & t ) override { update(t); }
        virtual void Half16 ( half16 & t ) override { update(t); }
        virtual void Half32 ( half32 & t ) override { update(t); }
        virtual void VoidPtr ( void * & p ) override    { update(uint64_t(intptr_t(p))); }
        // WalkBlock
        virtual void WalkFunction ( Func * fn ) override { if ( fn && fn->PTR ) update(fn->PTR->mangledNameHash); }
        virtual void WalkEnumeration ( int32_t & t, EnumInfo * en ) override   { update(t); update(en->hash); }
        virtual void WalkEnumeration8  ( int8_t & t, EnumInfo * en ) override  { update(t); update(en->hash); }
        virtual void WalkEnumeration16 ( int16_t & t, EnumInfo * en ) override { update(t); update(en->hash); }
        virtual void WalkEnumeration64 ( int64_t & t, EnumInfo * en ) override { update(t); update(en->hash); }
    // unsupported
        virtual void beforeIterator ( Sequence *, TypeInfo * ) override { error("HASH, not expecting iterator"); }
        virtual void WalkBlock ( Block * ) override                     { error("HASH, not expecting block"); }
        virtual void FakeContext ( Context * ) override                 { error("HASH, not expecting context"); }
    };

    uint64_t hash_value ( Context & ctx, void * pX, TypeInfo * info ) {
        HashDataWalker walker(ctx);
        walker.walk((char*)pX,info);
        return walker.getHash();
    }

    uint64_t hash_value ( Context & ctx, vec4f value, TypeInfo * info ) {
        HashDataWalker walker(ctx);
        walker.walk(value,info);
        return walker.getHash();
    }
}


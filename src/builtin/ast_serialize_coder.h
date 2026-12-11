#pragma once

#include "daScript/misc/platform.h"

namespace das {

    class SerializeCoder {
    public:
        SerializeCoder ();
        ~SerializeCoder ();
        SerializeCoder ( const SerializeCoder & ) = delete;
        SerializeCoder & operator = ( const SerializeCoder & ) = delete;

        void beginWrite ();
        void endWrite ( vector<uint8_t> & symbols, vector<uint8_t> & raw );
        void beginRead ( const uint8_t * symbols, size_t symbolsLength, const uint8_t * raw, size_t rawLength );

        void enter ( uint32_t name ) {
            Frame & top = *frameTop;
            Scope * parent = top.scope;
            uint32_t at = clampPos(top.pos ++);
            auto & last = parent->last[at];
            Scope * scope = last.scope;
            if ( !scope || last.name != name ) scope = enterMiss(parent, top.name, at, name);
            if ( frameTop + 1 == frameEnd ) growFrames();
            *++frameTop = {scope, 0, name};
        }

        void leave () {
            frameTop --;
        }

        void putValue ( uint64_t value ) {
            Context & ctx = nextContext();
            if ( value < TokenExact ) {
                putToken(ctx, uint32_t(value), 0, 0);
            } else {
                uint32_t bits = 64 - uint32_t(das_clz64(value));
                putToken(ctx, TokenExact + bits, value, bits - 1);
            }
        }

        // forced: the serializer reads every value through here from many call sites, and the compiler
        // otherwise keeps it as a call, which costs about 1% of a module cache read
        __forceinline uint64_t getValue () {
            if ( failure ) return 0;
            uint32_t token = getToken(nextContext(), TokenCount);
            return token < TokenExact ? token : getLarge(token);
        }

        void putText ( const char * data, uint32_t length );
        void getText ( char * data, uint32_t length );
        void putBytes ( const uint8_t * data, size_t size );
        void getBytes ( uint8_t * data, size_t size );

        const char * error () const { return failure; }

    private:
        static constexpr uint32_t RansLow = 1u << 23;
        static constexpr uint32_t TableBits = 12;
        static constexpr uint32_t TokenExact = 64;
        static constexpr uint32_t TokenCount = TokenExact + 65;
        static constexpr uint32_t MaxPos = 32;

        struct Context {
            uint32_t    gen = 0;
            uint32_t    index = 0;
            uint16_t    token = 0;
            uint8_t     bits = 0;
            uint8_t     single = 0;
        };

        struct Scope {
            struct Child { uint32_t name = 0; Scope * scope = nullptr; };
            Context     values[MaxPos];
            Child       last[MaxPos];
            Child       prev[MaxPos];
        };

        struct Frame { Scope * scope; uint32_t pos; uint32_t name; };

        struct Writer;
        struct Table;
        struct MetaValue;
        struct Meta;

        static uint32_t clampPos ( uint32_t pos ) {
            return pos < MaxPos - 1 ? pos : MaxPos - 1;
        }

        Context & nextContext () {
            Frame & top = *frameTop;
            return top.scope->values[clampPos(top.pos ++)];
        }

        uint32_t getToken ( Context & ctx, uint32_t limit ) {
            if ( ctx.gen != gen ) readTable(ctx, limit);
            if ( ctx.single ) return ctx.token;
            uint32_t bits = ctx.bits;
            uint32_t slot = ransState & ((1u << bits) - 1);
            uint32_t entry = lookup[ctx.index + slot];
            ransState = ((entry >> 12) & 0xFFF) * (ransState >> bits) + slot - (entry & 0xFFF);
            renormalize();
            return entry >> 24;
        }

        void renormalize () {
            while ( ransState < RansLow ) {
                if ( ransPtr >= ransEnd ) {
                    fail("corrupt stream: coded symbols run past the record");
                    ransState = RansLow;
                    return;
                }
                ransState = (ransState << 8) | *ransPtr++;
            }
        }

        uint64_t getRawBits ( uint32_t width ) {
            if ( rawCount < width ) refillRaw(width);
            uint64_t value = rawAcc & ((uint64_t(1) << width) - 1);
            rawAcc >>= width;
            rawCount -= width;
            return value;
        }

        uint64_t getRaw ( uint32_t width ) {
            if ( width <= 56 ) return getRawBits(width);
            uint64_t low = getRawBits(32);
            return low | (getRawBits(width - 32) << 32);
        }

        uint64_t getLarge ( uint32_t token );
        void putToken ( Context & ctx, uint32_t token, uint64_t raw, uint32_t width );
        void emitRaw ( uint64_t value, uint32_t width );
        void metaPut ( MetaValue & m, uint64_t value );
        uint64_t metaGet ( MetaValue & m );
        void writeTable ( Table & t );
        void readTable ( Context & ctx, uint32_t limit );
        void refillRaw ( uint32_t width );
        Scope * enterMiss ( Scope * parent, uint32_t parentName, uint32_t at, uint32_t name );
        void growFrames ();
        void fail ( const char * message );
        void failTable ( Context & ctx, const char * message );

        uint32_t                                    gen = 0;
        const char *                                failure = nullptr;
        unique_ptr<Frame[]>                         frames;
        Frame *                                     frameTop = nullptr;
        Frame *                                     frameEnd = nullptr;
        das_hash_map<uint64_t, unique_ptr<Scope>>   scopes;
        Scope                                       root;
        Context                                     text[256];
        unique_ptr<Writer>                          writer;
        unique_ptr<Meta>                            meta;

        unique_ptr<uint32_t[]>  lookup;
        uint32_t                lookupSize = 0;
        uint32_t                lookupCapacity = 0;
        const uint8_t *         ransPtr = nullptr;
        const uint8_t *         ransEnd = nullptr;
        uint32_t                ransState = 0;
        const uint8_t *         rawPtr = nullptr;
        const uint8_t *         rawEnd = nullptr;
        uint64_t                rawAcc = 0;
        uint32_t                rawCount = 0;
    };

}

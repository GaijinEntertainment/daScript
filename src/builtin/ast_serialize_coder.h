#pragma once

#include "daScript/misc/platform.h"

namespace das {

    class SerializeCoder {
    public:
        void beginWrite ();
        void endWrite ( vector<uint8_t> & symbols, vector<uint8_t> & raw );
        void beginRead ( const uint8_t * symbols, size_t symbolsLength, const uint8_t * raw, size_t rawLength );

        void enter ( uint32_t ) {}
        void leave () {}

        void putValue ( uint64_t value ) {
            while ( value >= 0x80 ) {
                out.push_back(uint8_t(value) | 0x80);
                value >>= 7;
            }
            out.push_back(uint8_t(value));
        }

        // forced: the serializer reads every value through here from many call sites, and the compiler
        // otherwise keeps it as a call, which costs about 1% of a module cache read
        __forceinline uint64_t getValue () {
            uint64_t value = 0;
            for ( uint32_t shift = 0; shift < 64 && readPtr != readEnd; shift += 7 ) {
                uint8_t byte = *readPtr++;
                value |= uint64_t(byte & 0x7f) << shift;
                if ( !(byte & 0x80) ) return value;
            }
            fail("corrupt stream: bad value");
            return 0;
        }

        void putText ( const char * data, uint32_t length );
        void getText ( char * data, uint32_t length );
        void putBytes ( const uint8_t * data, size_t size );
        void getBytes ( uint8_t * data, size_t size );

        const char * error () const { return failure; }

    private:
        void fail ( const char * message );

        vector<uint8_t>     out;
        const uint8_t *     readPtr = nullptr;
        const uint8_t *     readEnd = nullptr;
        const char *        failure = nullptr;
    };

}

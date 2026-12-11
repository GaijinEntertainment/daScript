#include "daScript/misc/platform.h"

#include "ast_serialize_coder.h"

namespace das {

    void SerializeCoder::fail ( const char * message ) {
        if ( !failure ) failure = message;
        readPtr = readEnd;
    }

    void SerializeCoder::beginWrite () {
        out.clear();
    }

    void SerializeCoder::endWrite ( vector<uint8_t> & symbols, vector<uint8_t> & raw ) {
        symbols.swap(out);
        out.clear();
        raw.clear();
    }

    void SerializeCoder::beginRead ( const uint8_t * symbols, size_t symbolsLength, const uint8_t *, size_t rawLength ) {
        failure = nullptr;
        readPtr = symbols;
        readEnd = symbols + symbolsLength;
        if ( rawLength != 0 ) fail("corrupt stream: unexpected raw bits");
    }

    void SerializeCoder::putText ( const char * data, uint32_t length ) {
        out.insert(out.end(), data, data + length);
    }

    void SerializeCoder::getText ( char * data, uint32_t length ) {
        if ( size_t(readEnd - readPtr) < length ) {
            fail("corrupt stream: text runs past the record");
            memset(data, 0, length);
            return;
        }
        memcpy(data, readPtr, length);
        readPtr += length;
    }

    void SerializeCoder::putBytes ( const uint8_t * data, size_t size ) {
        out.insert(out.end(), data, data + size);
    }

    void SerializeCoder::getBytes ( uint8_t * data, size_t size ) {
        if ( size_t(readEnd - readPtr) < size ) {
            fail("corrupt stream: bytes run past the record");
            memset(data, 0, size);
            return;
        }
        memcpy(data, readPtr, size);
        readPtr += size;
    }

}

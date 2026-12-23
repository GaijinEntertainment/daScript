#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/ast_serializer.h"

using namespace das;

namespace {
    struct StreamedBytes : SerializationStorage {
        vector<uint8_t> stream;
        size_t streamPos = 0;
        size_t largestRead = 0;
        size_t writingSize () const override { return stream.size(); }
        void write ( const void * data, size_t size ) override {
            auto bytes = (const uint8_t *) data;
            stream.insert(stream.end(), bytes, bytes + size);
        }
        bool readOverflow ( void * data, size_t size ) override {
            largestRead = max(largestRead, size);
            if ( size > stream.size() - streamPos ) return false;
            memcpy(data, stream.data() + streamPos, size);
            streamPos += size;
            return true;
        }
    };
}

TEST_CASE("serializer: a truncated stream whose record claims gigabytes fails without a read of that size") {
    for ( uint32_t length : { 0xffffffffu, 0x7fffffffu } ) {
        StreamedBytes storage;
        uint32_t lengths[2] = { length, length };
        storage.write(lengths, sizeof(lengths));
        storage.stream.resize(storage.stream.size() + (200 << 10));
        AstSerializer reader(&storage, false);
        CHECK_THROWS_AS(reader.beginCoder(), dasException);
        CHECK_LE(storage.largestRead, size_t(1) << 20);
    }
}

TEST_CASE("serializer: a record longer than one read of a stream reads back") {
    StreamedBytes storage;
    const uint32_t count = 300000;
    {
        AstSerializer writer(&storage, true);
        writer.beginCoder();
        for ( uint32_t i = 0; i != count; ++i ) writer.putCoded(i * 2654435761u);
        writer.endCoder();
    }
    REQUIRE_GT(storage.stream.size(), size_t(1) << 18);
    AstSerializer reader(&storage, false);
    reader.beginCoder();
    uint32_t same = 0;
    for ( uint32_t i = 0; i != count; ++i ) same += reader.getCoded() == i * 2654435761u;
    reader.endCoder();
    CHECK_EQ(same, count);
    CHECK_EQ(storage.streamPos, storage.stream.size());
}

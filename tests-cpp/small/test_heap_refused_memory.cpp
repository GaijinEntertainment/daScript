#include <doctest/doctest.h>

#include "daScript/daScript.h"
#include "daScript/misc/memory_model.h"

#include <cstdint>
#include <cstring>

using namespace das;

#if !DAS_ASAN && !defined(DAGOR_TSAN_ENABLED)
namespace {
    const uint64_t REFUSED_BYTES = uint64_t(1) << 62;
}

#if SIZE_MAX < UINT64_MAX
TEST_CASE("MemoryModel refuses a big block that does not fit size_t") {
    MemoryModel mm;
    CHECK(mm.allocate((uint64_t(1) << 32) + 1024) == nullptr);
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.bigStuff.empty());
}

TEST_CASE("LinearChunkAllocator refuses a request that does not fit size_t") {
    LinearChunkAllocator heap;
    REQUIRE(heap.allocate(64) != nullptr);
    CHECK(heap.allocate((uint64_t(1) << 32) + 1024) == nullptr);
    CHECK(heap.bytesAllocated() == 64);
}
#endif

TEST_CASE("LinearChunkAllocator keeps the old block when a reallocation is refused") {
    LinearChunkAllocator heap;
    char * first = heap.allocate(64);
    REQUIRE(first != nullptr);
    memset(first, 7, 64);
    REQUIRE(heap.allocate(64) != nullptr);
    CHECK(heap.reallocate(first, 64, REFUSED_BYTES) == nullptr);
    CHECK(first[63] == 7);
    CHECK(heap.bytesAllocated() == 128);
}

#endif

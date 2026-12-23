#include <doctest/doctest.h>

#include "daScript/misc/platform.h"
#include "daScript/misc/memory_model.h"

#include <cstdint>

using namespace das;

TEST_CASE("MemoryModel reset returns the used total to zero and keeps the decks reserved") {
    MemoryModel mm;
    REQUIRE(mm.allocate(32) != nullptr);
    REQUIRE(mm.allocate(1024) != nullptr);
    const uint64_t deckBytes = mm.shoe.totalBytesAllocated();
    mm.reset();
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.totalAlignedMemoryAllocated() == deckBytes);
    REQUIRE(mm.allocate(1024) != nullptr);
    CHECK(mm.bytesAllocated() == 1024);
    CHECK(mm.totalAlignedMemoryAllocated() == deckBytes + 1024);
}

#if !DAS_ASAN && !defined(DAGOR_TSAN_ENABLED)
TEST_CASE("MemoryModel counts nothing for a big block the system refuses") {
    const uint64_t refused = uint64_t(SIZE_MAX) & ~uint64_t(0xffff);
    MemoryModel mm;
    char * kept = mm.allocate(1024);
    REQUIRE(kept != nullptr);
    CHECK(mm.allocate(refused) == nullptr);
    CHECK(mm.reallocate(kept, 1024, refused) == nullptr);
    CHECK(mm.bytesAllocated() == 1024);
    CHECK(mm.maxBytesAllocated() == 1024);
    CHECK(mm.totalAlignedMemoryAllocated() == 1024);
    CHECK(mm.bigStuff.size() == 1);
    CHECK(mm.isAllocatedPtr(kept, 1024));
}
#endif

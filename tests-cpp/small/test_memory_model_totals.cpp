#include <doctest/doctest.h>

#include "daScript/misc/platform.h"
#include "daScript/misc/memory_model.h"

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

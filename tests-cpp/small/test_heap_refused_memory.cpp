#include <doctest/doctest.h>

#include "daScript/daScript.h"
#include "daScript/misc/memory_model.h"
#include "daScript/simulate/aot_builtin.h"

#include <cstdint>
#include <cstring>

using namespace das;

#if !DAS_ASAN && !defined(DAGOR_TSAN_ENABLED)
namespace {
    const uint64_t REFUSED_BYTES = uint64_t(1) << 62;

    template <typename Tag, typename Tag::type member>
    struct ExposeMember {
        friend typename Tag::type memberOf ( Tag ) { return member; }
    };
    struct ObjectHeapModel {
        typedef MemoryModel PersistentHeapAllocator::* type;
        friend type memberOf ( ObjectHeapModel );
    };
    struct StringHeapModel {
        typedef MemoryModel PersistentStringAllocator::* type;
        friend type memberOf ( StringHeapModel );
    };
    template struct ExposeMember<ObjectHeapModel, &PersistentHeapAllocator::model>;
    template struct ExposeMember<StringHeapModel, &PersistentStringAllocator::model>;

    struct CountingModel {
        mutable int asked = 0;
        char block[64] = {};
        uint64_t bytesAllocated () const { ++asked; return 0; }
        char * allocate ( uint64_t ) { return block; }
        char * reallocate ( char *, uint64_t, uint64_t ) { return block; }
    };
    struct AllocateFrom {
        typedef char * (AnyHeapAllocator::* type) ( CountingModel &, uint64_t );
        friend type memberOf ( AllocateFrom );
    };
    struct ReallocateFrom {
        typedef char * (AnyHeapAllocator::* type) ( CountingModel &, char *, uint64_t, uint64_t );
        friend type memberOf ( ReallocateFrom );
    };
    template struct ExposeMember<AllocateFrom, &AnyHeapAllocator::allocateFrom<CountingModel>>;
    template struct ExposeMember<ReallocateFrom, &AnyHeapAllocator::reallocateFrom<CountingModel>>;

    void checkRefusedIsNotCounted ( AnyHeapAllocator & heap ) {
        char * block = heap.impl_allocate(1024);
        REQUIRE(block != nullptr);
        REQUIRE(heap.impl_allocate(1024) != nullptr);
        CHECK(heap.impl_allocate(REFUSED_BYTES) == nullptr);
        CHECK(heap.impl_reallocate(block, 1024, REFUSED_BYTES) == nullptr);
        CHECK(heap.getTotalAllocations() == 2);
        CHECK(heap.getTotalReallocations() == 0);
        CHECK(heap.getTotalBytesAllocated() == 2048);
        block = heap.impl_reallocate(block, 1024, 4096);
        REQUIRE(block != nullptr);
        CHECK(heap.getTotalAllocations() == 3);
        CHECK(heap.getTotalReallocations() == 1);
        CHECK(heap.getTotalBytesAllocated() == 5120);
        REQUIRE(heap.impl_reallocate(block, 4096, 2048) != nullptr);
        CHECK(heap.getTotalBytesAllocated() == 5120);
        CHECK(heap.getTotalBytesDeleted() == 2048);
    }

    struct RefusedMarkBitmap {
        explicit RefusedMarkBitmap ( Deck * d ) : deck(d), entries(d->total) { deck->total = REFUSED_BYTES; }
        ~RefusedMarkBitmap() { deck->total = entries; }
        Deck * const deck;
        const uint64_t entries;
    };

    void checkRefusedCollection ( Context & ctx, AnyHeapAllocator & heap, MemoryModel & model ) {
        const uint64_t collections = ctx.gcCollections;
        REQUIRE(heap.impl_allocate(32) != nullptr);
        {
            RefusedMarkBitmap refused(model.shoe.chunks[(32 >> 4) - 1]);
            CHECK_FALSE(ctx.collectHeapIfMostlyFree());
        }
        CHECK(ctx.gcCollections == collections);
        CHECK(heap.bytesAllocated() == 32);
        REQUIRE(heap.impl_allocate(32) != nullptr);
        CHECK(ctx.collectHeapIfMostlyFree());
        CHECK(ctx.gcCollections == collections + 1);
        CHECK(heap.bytesAllocated() == 0);
    }

    void checkMarkHandsTheRefusalOn ( AnyHeapAllocator & heap, MemoryModel & model ) {
        REQUIRE(heap.impl_allocate(32) != nullptr);
        {
            RefusedMarkBitmap refused(model.shoe.chunks[(32 >> 4) - 1]);
            CHECK_FALSE(heap.mark());
        }
        CHECK(heap.mark());
        heap.sweep();
        CHECK(heap.bytesAllocated() == 0);
    }
}

TEST_CASE("the malloc binding serves a size that fits size_t") {
    void * block = builtin_das_aligned_alloc16(64);
    REQUIRE(block != nullptr);
    memset(block, 0, 64);
    das_aligned_free16(block);
}

#if SIZE_MAX < UINT64_MAX
TEST_CASE("the malloc binding refuses a size that does not fit size_t") {
    CHECK(builtin_das_aligned_alloc16((uint64_t(1) << 32) + 1024) == nullptr);
}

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

TEST_CASE("a deck with a bitmap and no memory for its slots is not backed") {
    Deck deck(uint64_t(1) << 20, uint32_t(1) << 31, nullptr);
    CHECK(deck.data == nullptr);
    CHECK(deck.bits != nullptr);
    CHECK_FALSE(deck.isBacked());
}

TEST_CASE("MemoryModel hands out no small block when its first deck is refused") {
    MemoryModel mm;
    mm.setInitialSize(REFUSED_BYTES);
    CHECK(mm.allocate(32) == nullptr);
    CHECK(mm.bytesAllocated() == 0);
    CHECK(mm.totalAlignedMemoryAllocated() == 0);
    mm.setInitialSize(4096);
    CHECK(mm.allocate(32) != nullptr);
    CHECK(mm.bytesAllocated() == 32);
}

TEST_CASE("MemoryModel keeps the decks it has when a growth is refused") {
    MemoryModel mm;
    mm.setInitialSize(4096);
    mm.customGrow = []( uint64_t ) { return REFUSED_BYTES / 32; };
    uint64_t served = 0;
    while ( mm.allocate(32) ) ++served;
    CHECK(served == 4096 / 32);
    CHECK(mm.bytesAllocated() == 4096);
    CHECK(mm.shoe.totalChunks() == 1);
}

TEST_CASE("MemoryModel refuses a collection without a mark bitmap and runs the next one") {
    MemoryModel mm;
    mm.setInitialSize(4096);
    char * live = mm.allocate(32);
    char * dead = mm.allocate(32);
    REQUIRE(live != nullptr);
    REQUIRE(dead != nullptr);
    while ( mm.shoe.totalChunks() == 1 ) REQUIRE(mm.allocate(32) != nullptr);
    Deck * newest = mm.shoe.chunks[(32 >> 4) - 1];
    Deck * oldest = newest->next;
    {
        RefusedMarkBitmap refused(oldest);
        CHECK_FALSE(mm.shoe.beforeGC());
    }
    CHECK(mm.isAllocatedPtr(live, 32));
    CHECK(mm.isAllocatedPtr(dead, 32));
    uint32_t * kept = newest->gc_bits;
    REQUIRE(kept != nullptr);
    REQUIRE(mm.shoe.beforeGC());
    CHECK(newest->gc_bits == kept);
    CHECK(mm.mark(live, 32));
    mm.sweep();
    CHECK(mm.isAllocatedPtr(live, 32));
    CHECK_FALSE(mm.isAllocatedPtr(dead, 32));
    CHECK(mm.bytesAllocated() == 32);
}

TEST_CASE("the persistent heaps hand a refused mark bitmap on to the collector") {
    PersistentHeapAllocator objects;
    PersistentStringAllocator strings;
    checkMarkHandsTheRefusalOn(objects, objects.*memberOf(ObjectHeapModel()));
    checkMarkHandsTheRefusalOn(strings, strings.*memberOf(StringHeapModel()));
}

TEST_CASE("a conditional collection without memory for a mark bitmap reports that it did not run") {
    Context ctx(16*1024, true);
    ctx.gcEnabled = true;
    ctx.gcHeapBudget = 16;
    ctx.gcStringBudget = 16;
    auto objects = make_unique<PersistentHeapAllocator>();
    auto strings = make_unique<PersistentStringAllocator>();
    MemoryModel & objectModel = (*objects).*memberOf(ObjectHeapModel());
    MemoryModel & stringModel = (*strings).*memberOf(StringHeapModel());
    ctx.heap = das::move(objects);
    ctx.stringHeap = das::move(strings);
    checkRefusedCollection(ctx, *ctx.heap, objectModel);
    checkRefusedCollection(ctx, *ctx.stringHeap, stringModel);
}

TEST_CASE("MemoryModel serves a small block larger than its initial size") {
    MemoryModel mm;
    mm.setInitialSize(100);
    CHECK(mm.allocate(192) != nullptr);
    CHECK(mm.allocate(256) != nullptr);
    CHECK(mm.bytesAllocated() == 448);
}

// src/misc/ARCHITECTURE_HEAP.md#refused-memory
TEST_CASE("heap statistics leave a refused request out") {
    PersistentHeapAllocator persistentHeap;
    LinearHeapAllocator linearHeap;
    PersistentStringAllocator persistentStrings;
    LinearStringAllocator linearStrings;
    checkRefusedIsNotCounted(persistentHeap);
    checkRefusedIsNotCounted(linearHeap);
    checkRefusedIsNotCounted(persistentStrings);
    checkRefusedIsNotCounted(linearStrings);
}

TEST_CASE("a heap without a limit does not ask for its used bytes") {
    PersistentHeapAllocator heap;
    CountingModel model;
    const auto allocateFrom = memberOf(AllocateFrom());
    const auto reallocateFrom = memberOf(ReallocateFrom());
    CHECK((heap.*allocateFrom)(model, 32) == model.block);
    CHECK((heap.*reallocateFrom)(model, model.block, 32, 64) == model.block);
    CHECK(model.asked == 0);
    heap.setLimit(4096);
    CHECK((heap.*allocateFrom)(model, 32) == model.block);
    CHECK((heap.*reallocateFrom)(model, model.block, 32, 64) == model.block);
    CHECK(model.asked == 2);
}

#endif

TEST_CASE("a heap limit refuses what goes over it and serves what fits") {
    PersistentHeapAllocator persistentHeap;
    LinearHeapAllocator linearHeap;
    for ( AnyHeapAllocator * heap : { (AnyHeapAllocator *) &persistentHeap, (AnyHeapAllocator *) &linearHeap } ) {
        char * block = heap->impl_allocate(1024);
        REQUIRE(block != nullptr);
        heap->setLimit(heap->bytesAllocated() + 3072);
        CHECK(heap->impl_allocate(3088) == nullptr);
        CHECK(heap->impl_reallocate(block, 1024, 1024 + 3088) == nullptr);
        CHECK(heap->impl_allocate(3072) != nullptr);
        CHECK(heap->getTotalAllocations() == 2);
    }
}

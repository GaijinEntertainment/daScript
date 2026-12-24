# src/misc Architecture - the persistent heap

`MemoryModel` (`memory_model.cpp`) serves a context's persistent object heap and string heap. A
request up to `maxShoeAllocation` takes a slot in a deck of its size class; a bigger one is a block
of its own, and `bigStuff` maps the block to its size. `ARCHITECTURE.md` beside this file holds the
folder's other mechanisms.

## The reserved total is read without a walk over the big blocks {#heap-totals}

`bigStuffBytes` holds the sum of the sizes in `bigStuff`. A big block's allocation and free change
it, a reset zeroes it, and a sweep sums it again from the blocks it keeps.
`totalAlignedMemoryAllocated` adds it to what the decks reserve. A walk over `bigStuff` costs by the
map's capacity, not by the blocks in it: hundreds of microseconds once a heap has held 200 thousand
big blocks, also after they are all freed, and the audio callback reads this total once a second
while it renders. The decks are walked, because a class has only a few: each new deck is twice the
head it replaces unless `customGrow` says otherwise.

`totalAllocated`, the used total, less the live slots of the decks does not give this sum. The string
heap counts an allocation and a free at the request rounded to 4 bytes, and a sweep counts the same
string at its slot, a multiple of 16, so the share of the small strings in the used total is not
known from the decks.

A reset zeroes `totalAllocated` too. A pooled fork context resets its heaps before each job it
serves, unless the pool is told to skip that (`forkSkipHeapReset`), and the heap limit is checked
against this total, so bytes counted from an earlier job would end in an out-of-memory error on an
empty heap. A big block the system refuses returns null before either total or the map changes.

## A sweep gives a dead deck back; the head of its class stays {#empty-deck-release}

A size class in `MemoryModel` is a chain of decks, newest at the head, and a request walks the
chain from the head for a free slot. Growth is geometric - each new deck is twice the head it
replaces unless `customGrow` says otherwise - so the chain behind the head sums to about the head's
own size, and it is the part a loading burst leaves behind: the burst's objects die, the survivors
allocated after it sit in the head, and the older decks hold nothing. A deck kept until the context
is reset would hold the reserved capacity of its class at the peak for the life of the context, and
a persistent heap would carry its startup peak as dirty memory for the whole run.

`Shoe::dropEmptyDecks` unlinks every deck whose live count is zero and frees it; a deck's
destructor frees the chain behind it, so a released deck is detached from its successor before
`delete`. `MemoryModel::sweep` calls it with `DeckRelease::keepHead` after the per-deck live
count it already computes, keeping the head deck of each class even when empty: the head is where
the next request lands and the base the next growth doubles from, so keeping it stops a steady
workload from freeing and re-creating the same deck every collection. `MemoryModel::shrink` calls it
with `DeckRelease::all` - after a reset every deck is empty, and shrink's contract is to give unused
memory back. A deck with one live object stays whole: the heap does not move objects, so a partly
used deck is reclaimed only by its last object dying. `Shoe::lastChunk` is cleared on every pass,
because it may have named a deck that is gone. Under ASan `maxShoeAllocation` is 0, so no deck
exists and the pass finds nothing.

## Memory the system refuses is a null, never a bad pointer {#refused-memory}

`allocateHeapMemory` is the one way the decks, the big blocks, the linear heap's chunks and the das
`malloc` take memory from the system. A size that does not fit `size_t` is a null there, so on a
32-bit build a request past 4 GB is refused and never served by a shorter block. For a heap,
`Context::throw_out_of_memory` turns the null into an error the program can catch, and an Emscripten
build ends the process there; the das `malloc` returns the null to the program.

A reallocation the system refuses returns null and leaves the old block with its contents, in both
heaps.

A deck whose slots or bitmap the system refuses is deleted before it joins its chain. The small
block it was made for is a null, and nothing is counted.

A collection needs a mark bitmap for every deck. When the system refuses one, `beforeGC` returns
false, the heap's `mark()` hands that on, and `Context::tryCollectHeap` returns false before it
marks or sweeps anything; `heap_collect_if_needed` then answers false, and `Context::collectHeap`
drops the answer. The bitmaps taken before the refusal stay on their decks for the next collection.

The first deck of a size class holds at least 32 slots, so an initial size smaller than one block is
not a refusal.

The allocation statistics count a request after it is served: every allocation path of the four
heaps ends in `countServed` in `AnyHeapAllocator`, which leaves a null out. `isOverLimit` reads the
limit before the used bytes: the linear heap adds those up over its chunks, and a heap without a
limit does not pay for that walk.

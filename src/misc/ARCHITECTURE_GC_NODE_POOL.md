# src/misc Architecture - the AST node pool

Every AST node is a `gc_node`, and a big module's compile holds hundreds of thousands of them.
`ARCHITECTURE.md` beside this file holds the folder's other mechanisms.

## AST nodes come from a header-less pool that merges free neighbours {#gc-node-pool}

`gc_node::operator new/delete` (`gc_node.cpp`) serve every node up to 640 bytes; larger ones go
to the global `operator new`. The pool cuts 4 MB regions, aligned to their size, from
`mmap`/`VirtualAlloc`. A region starts with a bitmap of one bit per 16-byte granule, set while
the granule is free. A node takes its size rounded up to 16 bytes and nothing more: no header,
because `delete` on a `gc_node` is sized - the virtual destructor passes the dynamic type's size
- and the region is found by masking the address. A free block keeps its size at both ends and
its list links inside itself. Freeing a node merges it with a free block on either side - the
bitmap says whether the neighbour is free, the neighbour's end word gives its size - so the
memory one node size gave back serves any other size. Free blocks sit in bins: one per 16-byte
size below 1 KB, one per power of two above, with a bit mask of the bins that hold a block; an
allocation takes the first block of the smallest bin that fits and returns the rest as a free
block. A region that becomes wholly free is unmapped, except one kept for the next allocation.
One spin lock guards the pool - modules compile on several threads, and a node can die on
another thread than the one that made it. Under ASan free memory is poisoned, the pool unpoisons
the words it reads or writes for as long as it uses them, and a node is unpoisoned for its exact
size; every region is a LeakSanitizer root region, because LSan does not scan `mmap` memory and
would report what the nodes point to as leaked; the leak tracker sees every node through `track_alloc_hook`/`track_free_hook`.
`DAS_GC_DEBUG` (it sizes a swept node with `malloc_usable_size`), Emscripten and platforms
without `mmap`/`VirtualAlloc` keep the global `operator new`.

Infer frees nodes in waves of one size - parse-time call nodes, then result types - while the
next phase allocates other sizes, and each sweep leaves survivors scattered across what it frees.
A size-class allocator keeps the freed memory reserved for its class, and a chunk with one
survivor cannot go back; merging neighbours is what lets that memory serve the next phase. The
measurements: peak RSS and wall time of a `-compile-only` run of dasDOOM and dasQUAKE, and a
synthetic driver of `gc_node` subclasses - "waves" is 24 phases of 300K nodes drawn from the
dasDOOM size histogram with the dominant size shifting each phase and 35% random survivors per
sweep, "random" is 6M random allocations and frees of sizes 48-632 bytes.

| AST node allocator | dasDOOM | dasQUAKE | waves | random |
|---|---|---|---|---|
| this pool | 159.6 MB, 0.89 s | 191.6 MB, 1.13 s | 95.4 MB, 0.69 s | 106.1 MB, 0.41 s |
| glibc `malloc` | 167.3 MB, 0.99 s | 200.6 MB, 1.28 s | 102.9 MB, 1.14 s | 110.5 MB, 0.41 s |
| slab: 16 KB chunks of one 8-byte class, empty chunks returned | 164.2 MB, 0.80 s | 197.1 MB, 1.00 s | 145.0 MB, 0.60 s | 106.2 MB, 0.38 s |
| slab that also takes a slot of a class up to 1.5x larger | | | 123.7 MB | 110.6 MB |
| per-class free lists, nothing returned | 184-189 MB, 0.97 s | | | |
| `MemoryModel` (decks double) | 199 MB, 0.81 s | 251 MB | | |
| `MemoryModel` with fixed 64 KB decks | 174 MB, 1.9 s | 210 MB, 3.7 s | | |
| mimalloc | 189.9 MB, 0.72 s | 223.3 MB, 0.90 s | 147.8 MB, 0.50 s | 116.1 MB, 0.41 s |
| jemalloc | 184.1 MB, 0.75 s | 220.6 MB, 0.90 s | 147.4 MB, 0.50 s | 114.7 MB, 0.34 s |
| tcmalloc | 172.3 MB, 0.75 s | 207.2 MB, 0.93 s | 151.4 MB, 0.73 s | 115.9 MB, 0.34 s |
| snmalloc | 186.3 MB, 0.74 s | 224.5 MB, 0.93 s | 143.8 MB, 0.48 s | 125.9 MB, 0.36 s |
| rpmalloc | 172.5 MB, 0.74 s | 202.7 MB, 0.91 s | 149.9 MB, 0.55 s | 110.3 MB, 0.35 s |

The external allocators replace `malloc` for the whole process and serve the nodes too; each
compiles 0.14-0.17 s faster than this pool and holds 13-30 MB more, because thread caches and
size-class pages hold the memory a wave frees. With this pool in front of them they keep their
speed lead (0.84-0.86 s) and stay 1-11 MB above it on glibc. The slab is the fastest of the pools and
loses memory exactly where survivors scatter; letting it borrow larger slots trades that loss for
waste on random sizes. `MemoryModel` decks double, so a deck rarely empties, and with fixed decks
its owner lookup walks the deck chain on every free. A per-size cache of recently freed nodes in
front of the bins cuts the random load to 0.33 s and changes neither compile, so the pool has none.

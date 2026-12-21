#include "daScript/misc/platform.h"
#include "daScript/misc/gc_node.h"
#include "daScript/misc/crash_handler.h"
#include "daScript/misc/env_cfg.h"

#include <inttypes.h>
#include <stdlib.h>
#include <thread>

#include "daScript/misc/das_asan.h"

#if !DAS_GC_DEBUG && !defined(__EMSCRIPTEN__) && (defined(_WIN32) || defined(__linux__) || defined(__APPLE__))
    #define DAS_GC_NODE_POOL 1
#else
    #define DAS_GC_NODE_POOL 0
#endif

#if DAS_GC_NODE_POOL
    #if defined(_WIN32)
        #ifndef WIN32_LEAN_AND_MEAN
            #define WIN32_LEAN_AND_MEAN
        #endif
        #ifndef NOMINMAX
            #define NOMINMAX
        #endif
        #include <windows.h>
    #else
        #include <sys/mman.h>
    #endif
    #if DAS_ASAN && !defined(_WIN32)
        #include <sanitizer/lsan_interface.h>
        #define DAS_LSAN_ROOT_REGION(ptr,size)      __lsan_register_root_region(ptr, size)
        #define DAS_LSAN_DROP_ROOT_REGION(ptr,size) __lsan_unregister_root_region(ptr, size)
    #else
        #define DAS_LSAN_ROOT_REGION(ptr,size)      ((void)(ptr), (void)(size))
        #define DAS_LSAN_DROP_ROOT_REGION(ptr,size) ((void)(ptr), (void)(size))
    #endif
#endif

namespace das {
    static_assert(sizeof(void *) != 8 || sizeof(gc_node) == 40, "gc_node: 32-bit gc_id packs beside gc_magic");

    // installed by the AST layer (ast_gc_report.cpp); see gc_node.h
    DAS_API gc_describe_fn gc_node_describe_hook = nullptr;

#if DAS_GC_NODE_POOL
    namespace {
        struct GcNodePool {
            enum : uint64_t {
                maxSize = 640,
                regionSize = 4 * 1024 * 1024,
                granule = 16,
                granules = regionSize / granule,
                bitmapBytes = granules / 8,
                firstGranule = bitmapBytes / granule,
                wholeRegion = regionSize - bitmapBytes,
                exactBins = 64,
                numBins = exactBins + 14,
                minListed = 32,
                offSize = 0,
                offNext = 8,
                offPrev = 16,
            };
            static_assert(numBins <= 128, "gc node pool bin mask holds 128 bins");

            std::atomic_flag    busy = ATOMIC_FLAG_INIT;
            char *              bins[numBins] = {};
            uint64_t            mask[2] = {};
            uint32_t            emptyRegions = 0;

            void lock () {
                while ( busy.test_and_set(std::memory_order_acquire) ) std::this_thread::yield();
            }
            void unlock () {
                busy.clear(std::memory_order_release);
            }
            template <typename T>
            static T peek ( const char * at ) {
                T v;
                DAS_ASAN_UNPOISON(at, sizeof(T));
                memcpy(&v, at, sizeof(T));
                DAS_ASAN_POISON(at, sizeof(T));
                return v;
            }
            template <typename T>
            static void poke ( char * at, T v ) {
                DAS_ASAN_UNPOISON(at, sizeof(T));
                memcpy(at, &v, sizeof(T));
                DAS_ASAN_POISON(at, sizeof(T));
            }
            static uint32_t binOf ( uint64_t size ) {
                if ( size < exactBins * granule ) return uint32_t(size / granule);
                return uint32_t(exactBins + (63 - das_clz64(size)) - 10);
            }
            static char * regionOf ( const void * p ) {
                return (char *)( uintptr_t(p) & ~uintptr_t(regionSize - 1) );
            }
            static uint64_t * bitsOf ( char * region ) {
                return (uint64_t *) region;
            }
            static bool isFree ( const uint64_t * bits, uint64_t g ) {
                return (bits[g >> 6] >> (g & 63)) & 1;
            }
            static void markRange ( uint64_t * bits, uint64_t g, uint64_t n, bool free ) {
                while ( n ) {
                    uint64_t w = g >> 6, o = g & 63, take = das::min<uint64_t>(n, 64 - o);
                    uint64_t m = (take == 64 ? ~0ull : ((1ull << take) - 1)) << o;
                    if ( free ) bits[w] |= m; else bits[w] &= ~m;
                    g += take;
                    n -= take;
                }
            }
            void listInsert ( char * b, uint64_t size ) {
                uint32_t bi = binOf(size);
                char * head = bins[bi];
                poke<char *>(b + offPrev, nullptr);
                poke<char *>(b + offNext, head);
                if ( head ) poke<char *>(head + offPrev, b);
                bins[bi] = b;
                mask[bi >> 6] |= 1ull << (bi & 63);
            }
            void listRemove ( char * b, uint64_t size ) {
                uint32_t bi = binOf(size);
                char * next = peek<char *>(b + offNext);
                char * prev = peek<char *>(b + offPrev);
                if ( prev ) poke<char *>(prev + offNext, next); else bins[bi] = next;
                if ( next ) poke<char *>(next + offPrev, prev);
                if ( !bins[bi] ) mask[bi >> 6] &= ~(1ull << (bi & 63));
            }
            void addFree ( char * p, uint64_t size ) {
                poke<uint64_t>(p + offSize, size);
                poke<uint64_t>(p + size - 8, size);
                if ( size >= minListed ) listInsert(p, size);
            }
            void dropFree ( char * p, uint64_t size ) {
                if ( size >= minListed ) listRemove(p, size);
            }
            int findBin ( uint32_t from ) {
                for ( uint32_t w = from >> 6; w != 2; ++w ) {
                    uint64_t m = mask[w];
                    if ( w == (from >> 6) ) m &= ~0ull << (from & 63);
                    if ( m ) return int(w * 64 + das_ctz64(m));
                }
                return -1;
            }
            static char * mapRegion () {
#if defined(_WIN32)
                for ( int attempt = 0; attempt != 16; ++attempt ) {
                    char * raw = (char *) VirtualAlloc(nullptr, regionSize * 2, MEM_RESERVE, PAGE_NOACCESS);
                    if ( !raw ) return nullptr;
                    char * r = (char *)( (uintptr_t(raw) + regionSize - 1) & ~uintptr_t(regionSize - 1) );
                    VirtualFree(raw, 0, MEM_RELEASE);
                    if ( char * mem = (char *) VirtualAlloc(r, regionSize, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE) ) return mem;
                }
                return nullptr;
#else
                char * raw = (char *) mmap(nullptr, regionSize * 2, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
                if ( raw == (char *) MAP_FAILED ) return nullptr;
                char * r = (char *)( (uintptr_t(raw) + regionSize - 1) & ~uintptr_t(regionSize - 1) );
                if ( r > raw ) munmap(raw, size_t(r - raw));
                char * tail = r + regionSize;
                if ( raw + regionSize * 2 > tail ) munmap(tail, size_t(raw + regionSize * 2 - tail));
#if defined(MADV_HUGEPAGE)
                if ( hugepage_hint() ) madvise(r, regionSize, MADV_HUGEPAGE);
#endif
                return r;
#endif
            }
            static void unmapRegion ( char * r ) {
                DAS_LSAN_DROP_ROOT_REGION(r, regionSize);
                DAS_ASAN_UNPOISON(r, regionSize);
#if defined(_WIN32)
                VirtualFree(r, 0, MEM_RELEASE);
#else
                munmap(r, regionSize);
#endif
            }
            bool newRegion () {
                char * r = mapRegion();
                if ( !r ) return false;
                DAS_LSAN_ROOT_REGION(r, regionSize);
                DAS_ASAN_UNPOISON(r, bitmapBytes);
                DAS_ASAN_POISON(r + bitmapBytes, wholeRegion);
                markRange(bitsOf(r), firstGranule, granules - firstGranule, true);
                addFree(r + bitmapBytes, wholeRegion);
                emptyRegions ++;
                return true;
            }
            void * allocate ( size_t size ) {
                uint64_t need = (size + granule - 1) & ~uint64_t(granule - 1);
                lock();
                int bi = findBin(binOf(need));
                if ( bi < 0 ) {
                    if ( !newRegion() ) DAS_FATAL_ERROR("gc_node pool: out of memory allocating %u bytes\n", unsigned(need));
                    bi = findBin(binOf(need));
                }
                char * p = bins[bi];
                uint64_t have = peek<uint64_t>(p + offSize);
                listRemove(p, have);
                if ( have == wholeRegion ) emptyRegions --;
                if ( have > need ) addFree(p + need, have - need);
                char * region = regionOf(p);
                markRange(bitsOf(region), uint64_t(p - region) / granule, need / granule, false);
                unlock();
                DAS_ASAN_UNPOISON(p, size);
                track_alloc_hook(p, size);
                return p;
            }
            void free ( void * ptr, size_t size ) {
                track_free_hook(ptr);
                uint64_t len = (size + granule - 1) & ~uint64_t(granule - 1);
                char * p = (char *) ptr;
                DAS_ASAN_POISON(p, len);
                char * region = regionOf(p);
                uint64_t * bits = bitsOf(region);
                uint64_t g = uint64_t(p - region) / granule;
                uint64_t n = len / granule;
                lock();
                char * start = p;
                if ( g > firstGranule && isFree(bits, g - 1) ) {
                    uint64_t before = peek<uint64_t>(p - 8);
                    start = p - before;
                    dropFree(start, before);
                    len += before;
                }
                if ( g + n < granules && isFree(bits, g + n) ) {
                    uint64_t after = peek<uint64_t>(p + n * granule + offSize);
                    dropFree(p + n * granule, after);
                    len += after;
                }
                markRange(bits, g, n, true);
                if ( len == wholeRegion && emptyRegions ) {
                    unlock();
                    unmapRegion(region);
                    return;
                }
                if ( len == wholeRegion ) emptyRegions ++;
                addFree(start, len);
                unlock();
            }
        };
        GcNodePool g_gc_node_pool;
    }

    void * gc_node::operator new ( size_t size ) {
        if ( size > GcNodePool::maxSize ) return ::operator new(size);
        return g_gc_node_pool.allocate(size);
    }

    void gc_node::operator delete ( void * ptr, size_t size ) {
        if ( size > GcNodePool::maxSize ) {
            ::operator delete(ptr);
            return;
        }
        g_gc_node_pool.free(ptr, size);
    }
#else
    void * gc_node::operator new ( size_t size ) {
        return ::operator new(size);
    }

    void gc_node::operator delete ( void * ptr, size_t ) {
        ::operator delete(ptr);
    }
#endif

    // ---- gc_root statics ----

    static thread_local gc_root     s_gc_thread_root;
    static thread_local gc_root *   s_gc_active_root = &s_gc_thread_root;
    std::atomic<uint64_t>           gc_root::gc_next_id { 1 };

    static void gc_check_break ( uint64_t id );

    gc_root & gc_root::gc_get_thread_root() {
        return s_gc_thread_root;
    }

    gc_root * & gc_root::gc_get_active_root() {
        return s_gc_active_root;
    }

    // ---- gc_root ----

    gc_root::~gc_root() {
        if ( gc_first ) {
            gc_sweep();
        }
    }

    void gc_root::gc_link ( gc_node * node ) {
        DAS_ASSERT(node && "gc_link: null node");
        DAS_ASSERT(node->gc_owner == nullptr && "gc_link: node already on a root");
        // gc_check_break(node->gc_id);
        node->gc_owner = this;
        node->gc_prev = gc_last;
        node->gc_next = nullptr;
        if ( gc_last ) {
            gc_last->gc_next = node;
        } else {
            gc_first = node;
        }
        gc_last = node;
        gc_count++;
    }

    void gc_root::gc_unlink ( gc_node * node ) {
        DAS_ASSERT(node && "gc_unlink: null node");
        DAS_ASSERT(node->gc_owner == this && "gc_unlink: node not on this root");
        // gc_check_break(node->gc_id);
        if ( node->gc_prev ) {
            node->gc_prev->gc_next = node->gc_next;
        } else {
            gc_first = node->gc_next;
        }
        if ( node->gc_next ) {
            node->gc_next->gc_prev = node->gc_prev;
        } else {
            gc_last = node->gc_prev;
        }
        node->gc_prev = nullptr;
        node->gc_next = nullptr;
        node->gc_owner = nullptr;
        DAS_ASSERT(gc_count > 0);
        gc_count--;
    }

    void gc_root::gc_sweep() {
        gc_collecting = true;
        while ( gc_first ) {
            auto node = gc_first;
            gc_unlink(node);
            uint32_t swept_magic = GC_MAGIC_SWEPT_PREFIX | (node->gc_magic & 0xFFFFu);
#if DAS_GC_DEBUG
            // !!! DO NOT REMOVE !!!
            // Memory poisoning mode for debugging use-after-sweep.
            // Destroys the object but keeps memory allocated with 0xCD fill.
            // gc_magic (with type tag) and gc_id are restored so crashed nodes can be identified.
            // Set DAS_GC_DEBUG=1 to enable, then use DAS_GC_BREAK_ON_ID to find the creator.
            {
                uint32_t saved_id = node->gc_id;
                node->~gc_node();
#ifdef _MSC_VER
                auto sz = _msize(node);
#elif defined(__APPLE__)
                auto sz = malloc_size(node);
#else
                auto sz = malloc_usable_size(node);
#endif
                memset(node, 0xCD, sz);
                node->gc_magic = swept_magic;
                node->gc_id = saved_id;
            }
#else
            node->gc_magic = swept_magic;
            delete node;
#endif
        }
        gc_collecting = false;
    }

    void gc_root::gc_dump_to_thread_root() {
        auto & threadRoot = gc_get_thread_root();
        while ( gc_first ) {
            auto node = gc_first;
            gc_unlink(node);
            threadRoot.gc_link(node);
        }
    }

    void gc_root::gc_report() const {
        DAS_FATAL_LOG("gc_root %p: count=%" PRIu64 "\n", (const void *)this, gc_count);
        char atbuf[256];
        auto node = gc_first;
        while ( node ) {
            atbuf[0] = 0;
            if ( gc_node_describe_hook ) gc_node_describe_hook(node, atbuf, (int)sizeof(atbuf));
            DAS_FATAL_LOG("  node %p: id=%" PRIu32 " type=%s magic=0x%08x %s\n",
                (const void *)node, node->gc_id, node->gc_type_name(), node->gc_magic, atbuf);
            node = node->gc_next;
        }
    }

    // ---- gc_node debug break ----
    // Set env DAS_GC_BREAK_ON_ID to break
    // when a specific gc_id is assigned. Useful for tracing where a leaked node was born.

    static uint64_t gc_init_break_on_id() {
        if ( auto env = get_dasenv_gc_break_on_id() ) {
            return strtoull(env, nullptr, 0);
        }
        return 0;
    }

    static void gc_check_break ( uint64_t id ) {
        static const uint64_t gc_break_on_id = gc_init_break_on_id();
        if ( gc_break_on_id && id == gc_break_on_id ) {
            DAS_FATAL_LOG("gc_node break: id=%" PRIu64 "\n", id);
            print_current_stack_trace();
            os_debug_break();
        }
    }

    // ---- gc_node ----

    gc_node::gc_node() {
        gc_id = uint32_t(gc_root::gc_next_id.fetch_add(1, std::memory_order_relaxed));
        gc_check_break(gc_id);
        gc_root::gc_get_active_root()->gc_link(this);
    }

    gc_node::gc_node ( const gc_node & ) {
        // New node with new ID, linked to the active root. Does NOT copy list position.
        gc_id = uint32_t(gc_root::gc_next_id.fetch_add(1, std::memory_order_relaxed));
        gc_check_break(gc_id);
        gc_root::gc_get_active_root()->gc_link(this);
    }

    gc_node::gc_node ( gc_node && src ) {
        // Take over source's list position
        gc_magic = src.gc_magic;
        gc_id = src.gc_id;
        gc_prev = src.gc_prev;
        gc_next = src.gc_next;
        gc_owner = src.gc_owner;
        // Patch neighbors to point to us
        if ( gc_prev ) {
            gc_prev->gc_next = this;
        } else if ( gc_owner ) {
            gc_owner->gc_first = this;
        }
        if ( gc_next ) {
            gc_next->gc_prev = this;
        } else if ( gc_owner ) {
            gc_owner->gc_last = this;
        }
        // Detach source
        src.gc_prev = nullptr;
        src.gc_next = nullptr;
        src.gc_owner = nullptr;
        src.gc_magic = GC_MAGIC_DEAD;
    }

    gc_node & gc_node::operator = ( gc_node && src ) {
        if ( this == &src ) return *this;
        // Unlink self from current root
        if ( gc_owner ) {
            gc_owner->gc_unlink(this);
        }
        // Take over source's list position
        gc_magic = src.gc_magic;
        gc_id = src.gc_id;
        gc_prev = src.gc_prev;
        gc_next = src.gc_next;
        gc_owner = src.gc_owner;
        if ( gc_prev ) {
            gc_prev->gc_next = this;
        } else if ( gc_owner ) {
            gc_owner->gc_first = this;
        }
        if ( gc_next ) {
            gc_next->gc_prev = this;
        } else if ( gc_owner ) {
            gc_owner->gc_last = this;
        }
        src.gc_prev = nullptr;
        src.gc_next = nullptr;
        src.gc_owner = nullptr;
        src.gc_magic = GC_MAGIC_DEAD;
        return *this;
    }

    gc_node::~gc_node() {
        gc_check_break(gc_id);
        if ( gc_owner ) {
            // Node is being deleted outside of gc_sweep.
            // During the migration period, this can happen legitimately when old code
            // paths delete TypeDecl. In DAS_GC_DEBUG mode, assert to catch bugs.
#if DAS_GC_DEBUG
            if ( !gc_owner->gc_collecting ) {
                DAS_FATAL_LOG("gc_node id=%" PRIu32 " deleted outside of gc_sweep\n", gc_id);
                DAS_ASSERTF(false, "gc_node id=%" PRIu32 " deleted outside of gc_sweep", gc_id);
            }
#endif
            gc_owner->gc_unlink(this);
        }
        if ( gc_is_alive() ) {
            gc_magic = GC_MAGIC_DEAD;
        }
    }

    void gc_node::gc_unlink() {
        if ( gc_owner ) {
            gc_owner->gc_unlink(this);
        }
    }

    void gc_node::gc_link ( gc_root * root ) {
        DAS_ASSERT(gc_owner == nullptr && "gc_link: already linked");
        root->gc_link(this);
    }

    void gc_node::gc_assign ( gc_root * new_root ) {
        if ( gc_owner == new_root ) return;
        if ( gc_owner ) {
            gc_owner->gc_unlink(this);
        }
        new_root->gc_link(this);
    }

    bool gc_node::gc_claim ( gc_root * target, gc_root * from ) {
        if ( gc_owner == target ) return false;
        if ( from && gc_owner != from ) return false;
        if ( !from && gc_owner == nullptr ) return false;
        gc_assign(target);
        return true;
    }

    const char * gc_node::gc_type_name() const {
        uint16_t tag = gc_magic & 0xFFFFu;
        switch ( tag ) {
            case GC_TAG_TYPEDECL:       return "TypeDecl";
            case GC_TAG_EXPRESSION:     return "Expression";
            case GC_TAG_MAKEFIELDDECL:  return "MakeFieldDecl";
            case GC_TAG_MAKESTRUCT:     return "MakeStruct";
            case GC_TAG_FUNCTION:       return "Function";
            case GC_TAG_ENUMERATION:    return "Enumeration";
            case GC_TAG_STRUCTURE:      return "Structure";
            case GC_TAG_VARIABLE:       return "Variable";
            default:                    return "gc_node";
        }
    }

    void gc_node::gc_verify() const {
        if ( !gc_is_alive() ) {
            const char * typeName = gc_type_name();
            if ( (gc_magic & 0xFFFF0000u) == GC_MAGIC_SWEPT_PREFIX ) {
                DAS_FATAL_ERROR("%s id=%" PRIu32 " was already swept (use-after-sweep)", typeName, gc_id);
            } else if ( gc_magic == GC_MAGIC_DEAD ) {
                DAS_FATAL_ERROR("%s id=%" PRIu32 " was already deleted (use-after-free)", typeName, gc_id);
            } else {
                DAS_FATAL_ERROR("%s id=%" PRIu32 " has corrupt magic=0x%08x", typeName, gc_id, gc_magic);
            }
        }
    }

    // ---- gc_guard ----

    gc_guard::gc_guard() {
        saved_thread_root = gc_root::gc_get_active_root();
        gc_root::gc_get_active_root() = &guard_root;
    }

    gc_guard::~gc_guard() {
        gc_root::gc_get_active_root() = saved_thread_root;
        guard_root.gc_sweep();
    }

    gc_active_scope::gc_active_scope ( gc_root * use ) {
        saved_active = gc_root::gc_get_active_root();
        gc_root::gc_get_active_root() = use;
    }

    gc_active_scope::~gc_active_scope() {
        gc_root::gc_get_active_root() = saved_active;
    }

}

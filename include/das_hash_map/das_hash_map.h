#pragma once

// daslang_hash_map / daslang_hash_set — in-tree open-addressing hashmap.
//
// Modeled on include/daScript/simulate/runtime_table.h. Three parallel arrays
// (hashes, keys, values) in one heap block behind a single pointer, with linear
// probing + tombstones. Default ctor allocates zero heap — unlike ska::flat_hash_map
// whose empty_default_table() allocates on construction and cascades under
// DAS_THREAD_LOCAL wrappers.
//
// Probe hash sentinels match anyhash.h: 0 = EMPTY, 1 = KILLED. User-supplied
// hashes that collide with sentinels are remapped to the FNV-64 prime.
//
// K and V must be default-constructible: rehash default-constructs every slot of the
// new block and erase assigns `K{}` / `V{}` over killed slots. This
// matches runtime_table.h's design and daslang's actual call sites (all AST /
// pointer / primitive types). Supporting non-default-constructible K/V would need
// uninitialized slot storage with placement-new-on-demand — out of scope here.

// This header is pulled in by das_config.h, which already includes <vector>, <utility>,
// <functional>, <string>, <type_traits>, etc. before reaching us. Platform.h's
// __forceinline / NO_ASAN_INLINE / DAS_SUPPRESS_UB are NOT yet defined at this point,
// so we provide a local __forceinline fallback below and inline the FNV-64 hash
// directly (cannot pull in anyhash.h for the same reason). The same constraint
// is why at() routes its missing-key path through das::das_throw (declared by
// das_config.h itself, just above us) rather than raw `throw`: games embedding
// daslang frequently disable C++ exceptions entirely.
#if !defined(_MSC_VER) && !defined(__forceinline)
    #define __forceinline inline __attribute__((always_inline))
#endif

namespace das {

namespace daslang_hash_map_detail {

    static constexpr uint64_t HASH_EMPTY  = 0;
    static constexpr uint64_t HASH_KILLED = 1;
    static constexpr uint64_t HASH_REMAP  = 1099511628211ull;   // FNV-64 prime; matches anyhash.h

    static __forceinline uint64_t to_hash_key ( uint64_t h ) noexcept {
        return h <= HASH_KILLED ? HASH_REMAP : h;
    }

    // default first-grow capacity. Mirrors runtime_table.h::minCapacity.
    static constexpr size_t minCapacity = 8;

    // next_probe_slot — shared increment to keep probe step identical across
    // find/insert/erase/rehash. `mask` must be (capacity - 1) with capacity a power of 2.
    static __forceinline uint64_t next_probe_slot ( uint64_t index, uint64_t mask ) noexcept {
        return (index + 1) & mask;
    }

    // Inline copy of anyhash.h's hash_blockz64 — FNV-64 over a null-terminated byte
    // sequence. Duplicated here because we cannot include anyhash.h (it depends on
    // platform.h macros not yet set up at our inclusion point). Gated on DAS_SAFE_HASH
    // the same way anyhash.h is: safe path breaks on block[0]==0 before touching
    // block[1]; fast path does a 2-byte read and tolerates the 1-byte overread.
    //
    // Under ASAN, default DAS_SAFE_HASH to 1 — the fast path's overread crosses the
    // das::string allocation boundary (heap allocs are sized to chars+null exactly),
    // which ASAN flags. Cannot use NO_ASAN_INLINE here because this header is pulled
    // in before platform.h sets it up.
    //
    // __has_feature is Clang-only; on GCC the preprocessor still has to PARSE the
    // RHS of `&&` even though `defined(__has_feature)` is false (short-circuit is
    // semantic, not lexical), so guard it with the standard portability shim.
    #ifndef __has_feature
        #define __has_feature(x) 0
    #endif
    #ifndef DAS_SAFE_HASH
        #if defined(__SANITIZE_ADDRESS__) || __has_feature(address_sanitizer)
            #define DAS_SAFE_HASH 1
        #else
            #define DAS_SAFE_HASH 0
        #endif
    #endif
    static inline uint64_t hash_blockz64 ( const uint8_t * block ) noexcept {
        const uint64_t FNV_offset_basis = 14695981039346656037ull;
        const uint64_t FNV_prime        = 1099511628211ull;
        if ( !block ) return FNV_offset_basis;
        uint64_t h = FNV_offset_basis;
#if DAS_SAFE_HASH
        while ( true ) {
            uint64_t v = uint64_t(block[0]);
            if ( v == 0 ) break;
            v |= uint64_t(block[1]) << 8;
            h ^= v;
            h *= FNV_prime;
            if ( v < 0x100 ) break;
            block += 2;
        }
#else
        while ( true ) {
            uint64_t v = uint64_t(block[0]) | (uint64_t(block[1]) << 8);
            if ( (v & 0xff) == 0 ) break;
            h ^= v;
            h *= FNV_prime;
            if ( v < 0x100 ) break;
            block += 2;
        }
#endif
        return h <= HASH_KILLED ? HASH_REMAP : h;
    }

    struct no_values {};

    struct alignas(uint64_t) block_header {
        size_t cap;
        size_t size;
        size_t tombstones;
        void * keys;
    };
    struct empty_block_t {
        block_header header;
        uint64_t     hash;
    };
    inline const empty_block_t empty_block = { { 1, 0, 0, nullptr }, HASH_EMPTY };

    template <class K, class VS>
    class slot_block {
        static constexpr bool has_values = !das::is_same<VS, no_values>::value;
        using header = block_header;
        static constexpr size_t kv_align = alignof(K) > alignof(VS) ? alignof(K) : alignof(VS);
        static constexpr size_t block_align = kv_align > alignof(header) ? kv_align : alignof(header);
        struct alignas(block_align) unit { unsigned char bytes[block_align]; };
        static constexpr size_t round_up ( size_t x, size_t a ) { return (x + a - 1) & ~(a - 1); }
        static constexpr size_t keys_offset ( size_t cap ) { return round_up(sizeof(header) + cap * sizeof(uint64_t), alignof(K)); }
        static constexpr size_t values_offset ( size_t cap ) { return round_up(keys_offset(cap) + cap * sizeof(K), alignof(VS)); }
        static constexpr size_t total_bytes ( size_t cap ) { return has_values ? values_offset(cap) + cap * sizeof(VS) : keys_offset(cap) + cap * sizeof(K); }
        static constexpr size_t total_units ( size_t cap ) { return (total_bytes(cap) + sizeof(unit) - 1) / sizeof(unit); }
        static constexpr size_t slot_bytes = sizeof(uint64_t) + sizeof(K) + (has_values ? sizeof(VS) : 0);
        static constexpr size_t fixed_bytes = sizeof(header) + alignof(K) + alignof(VS) + sizeof(unit);

        static constexpr header * empty_header () noexcept { return const_cast<header *>(&empty_block.header); }
        static bool is_empty_block ( const header * h ) noexcept { return h->cap == 1; }

        header * h_ = empty_header();

        static header * make ( size_t cap ) {
            // past max_capacity total_units(cap) wraps around to a too-small block; asking for SIZE_MAX
            // units goes past the allocator's max_size(), so allocate() raises its standard error instead
            const size_t units = cap <= max_capacity ? total_units(cap) : SIZE_MAX;
            auto h = (header *) std::allocator<unit>().allocate(units);
            auto free_block = [units] ( header * p ) { std::allocator<unit>().deallocate((unit *) p, units); };
            std::unique_ptr<header, decltype(free_block)> owned(h, free_block);
            h->cap = cap;
            h->size = 0;
            h->tombstones = 0;
            h->keys = (K *)((char *) h + keys_offset(cap));
            auto pH = (uint64_t *)(h + 1);
            for ( size_t i = 0; i != cap; ++i ) pH[i] = HASH_EMPTY;
            auto pK = (K *)((char *) h + keys_offset(cap));
            if constexpr ( !das::is_trivially_default_constructible<K>::value ) std::uninitialized_value_construct_n(pK, cap);
            auto destroy_keys = [cap] ( K * p ) { std::destroy_n(p, cap); };
            std::unique_ptr<K, decltype(destroy_keys)> keys_owned(pK, destroy_keys);
            if constexpr ( has_values && !das::is_trivially_default_constructible<VS>::value ) {
                std::uninitialized_value_construct_n((VS *)((char *) h + values_offset(cap)), cap);
            }
            keys_owned.release();
            return owned.release();
        }
        static void destroy ( header * h ) noexcept {
            if ( is_empty_block(h) ) return;
            const size_t cap = h->cap;
            auto pK = (K *)((char *) h + keys_offset(cap));
            for ( size_t i = 0; i != cap; ++i ) pK[i].~K();
            if constexpr ( has_values ) {
                auto pV = (VS *)((char *) h + values_offset(cap));
                for ( size_t i = 0; i != cap; ++i ) pV[i].~VS();
            }
            std::allocator<unit>().deallocate((unit *) h, total_units(cap));
        }

    public:
        static constexpr size_t max_capacity = (SIZE_MAX - fixed_bytes) / slot_bytes;
        static constexpr size_t capacity_for ( size_t n ) noexcept {
            size_t needed = minCapacity;
            while ( needed / 2 < n ) {
                if ( needed > max_capacity / 2 ) return SIZE_MAX;
                needed *= 2;
            }
            return needed;
        }

        slot_block () noexcept = default;
        slot_block ( const slot_block & o ) {
            if ( is_empty_block(o.h_) ) return;
            const size_t cap = o.h_->cap;
            slot_block t(cap);
            t.h_->size = o.h_->size;
            t.h_->tombstones = o.h_->tombstones;
            for ( size_t i = 0; i != cap; ++i ) {
                t.hashes()[i] = o.hashes()[i];
                if ( o.hashes()[i] <= HASH_KILLED ) continue;
                t.keys()[i] = o.keys()[i];
                if constexpr ( has_values ) t.values()[i] = o.values()[i];
            }
            swap(t);
        }
        slot_block ( slot_block && o ) noexcept : h_(o.h_) { o.h_ = empty_header(); }
        slot_block & operator = ( const slot_block & o ) {
            if ( this != &o ) {
                slot_block t(o);
                swap(t);
            }
            return *this;
        }
        slot_block & operator = ( slot_block && o ) noexcept {
            if ( this != &o ) {
                destroy(h_);
                h_ = o.h_;
                o.h_ = empty_header();
            }
            return *this;
        }
        ~slot_block () { destroy(h_); }

        explicit slot_block ( size_t cap ) : h_(make(cap)) {}
        void rehash ( size_t new_cap ) {
            slot_block nb(new_cap);
            const size_t live = size();
            const uint64_t * old_hashes = hashes();
            K * old_keys = live ? keys() : nullptr;
            [[maybe_unused]] VS * old_values = live ? values() : nullptr;
            uint64_t * new_hashes = nb.hashes();
            K * new_keys = nb.keys();
            [[maybe_unused]] VS * new_values = nb.values();
            const uint64_t mask = new_cap - 1;
            for ( size_t i = 0, n = cap(); i < n; ++i ) {
                const uint64_t kh = old_hashes[i];
                if ( kh <= HASH_KILLED ) continue;
                size_t j = size_t(kh & mask);
                while ( new_hashes[j] != HASH_EMPTY ) {
                    j = size_t(next_probe_slot(j, mask));
                }
                new_hashes[j] = kh;
                new_keys[j] = das::move(old_keys[i]);
                if constexpr ( has_values ) new_values[j] = das::move(old_values[i]);
            }
            nb.h_->size = live;
            swap(nb);
        }
        void kill ( size_t idx ) {
            hashes()[idx] = HASH_KILLED;
            keys()[idx] = K{};
            if constexpr ( has_values ) values()[idx] = VS{};
            --h_->size;
            ++h_->tombstones;
        }
        void swap ( slot_block & o ) noexcept { auto t = h_; h_ = o.h_; o.h_ = t; }
        void release () noexcept { destroy(h_); h_ = empty_header(); }

        __forceinline size_t cap () const noexcept { return h_->cap; }
        __forceinline size_t buckets () const noexcept { return is_empty_block(h_) ? 0 : h_->cap; }
        __forceinline uint64_t mask () const noexcept {
            const size_t c = h_->cap;
#if defined(_MSC_VER) && !defined(__clang__)
            __assume(c != 0);
#else
            if ( c == 0 ) __builtin_unreachable();
#endif
            return c - 1;
        }
        __forceinline size_t size () const noexcept { return h_->size; }
        __forceinline size_t tombstones () const noexcept { return h_->tombstones; }
        __forceinline size_t & size_ref () noexcept { return h_->size; }
        __forceinline size_t & tombstones_ref () noexcept { return h_->tombstones; }
        __forceinline uint64_t * hashes () const noexcept { return (uint64_t *)(h_ + 1); }
        __forceinline K * keys () const noexcept { return (K *) h_->keys; }
        __forceinline VS * values () const noexcept { return (VS *)((char *) h_ + values_offset(h_->cap)); }
    };

} // namespace daslang_hash_map_detail

#if __has_cpp_attribute(msvc::no_unique_address)
    #define DAS_NO_UNIQUE_ADDRESS [[msvc::no_unique_address]]
#elif __has_cpp_attribute(no_unique_address)
    #define DAS_NO_UNIQUE_ADDRESS [[no_unique_address]]
#else
    #define DAS_NO_UNIQUE_ADDRESS
#endif

//
//  daslang_hash<T> — default hasher for daslang_hash_map / daslang_hash_set.
//
//  * integral types: x + 2 — trivial shift past the EMPTY/KILLED sentinels.
//    AST hash keys are already hash-quality (wyhash outputs used as keys),
//    so no further mixing is needed. to_hash_key still guards collisions
//    with 0/1 just in case.
//  * null-terminated C strings and das::string: hash_blockz64 (FNV-64 from anyhash.h).
//  * anything else: das::hash<T> fallback.
//

template <class T, class Enable = void>
struct daslang_hash {
    size_t operator () ( const T & x ) const { return das::hash<T>{}(x); }
};

template <class T>
struct daslang_hash<T, das::enable_if_t<das::is_integral<T>::value>> {
    __forceinline size_t operator () ( T x ) const noexcept {
        return size_t(x) + 2;
    }
};

// Pointer keys: raw `ptr >> 4` clusters catastrophically on tight-stride
// allocations (1M short heap strings: 36× regression). das::hash<T*> (raw ptr)
// is only mediocre. Fibonacci hashing — shift-out-alignment + golden-ratio
// multiply — is the winner in our benchmarks:
//   N=100: 0.48× ska   N=10k: 0.77× ska   N=1M: 0.87× ska
// Cost: 1 shift + 1 imul (~4 cycles). The multiply scatters sparse low-bit
// entropy (common for freelist-allocated pointers) across all 64 bits so the
// downstream `& (cap-1)` mask selects from well-mixed middle bits.
// Full specializations below (char*, const char*) override this for C strings.
template <class T>
struct daslang_hash<T *, void> {
    __forceinline size_t operator () ( T * p ) const noexcept {
        return (reinterpret_cast<size_t>(p) >> 4) * size_t(0x9E3779B97F4A7C15ull);
    }
};

template <>
struct daslang_hash<das::string> {
    __forceinline size_t operator () ( const das::string & s ) const noexcept {
        return size_t(daslang_hash_map_detail::hash_blockz64(reinterpret_cast<const uint8_t *>(s.c_str())));
    }
};

template <>
struct daslang_hash<const char *> {
    __forceinline size_t operator () ( const char * s ) const noexcept {
        return size_t(daslang_hash_map_detail::hash_blockz64(reinterpret_cast<const uint8_t *>(s)));
    }
};

template <>
struct daslang_hash<char *> {
    __forceinline size_t operator () ( char * s ) const noexcept {
        return size_t(daslang_hash_map_detail::hash_blockz64(reinterpret_cast<const uint8_t *>(s)));
    }
};

//
//  daslang_hash_map
//

template <class K, class V, class Hash = daslang_hash<K>, class KeyEqual = das::equal_to<K>>
class daslang_hash_map {
    daslang_hash_map_detail::slot_block<K, V> blk_;
    DAS_NO_UNIQUE_ADDRESS Hash     hash_;
    DAS_NO_UNIQUE_ADDRESS KeyEqual key_equal_;

    __forceinline V &       val_at ( size_t i )       noexcept { return blk_.values()[i]; }
    __forceinline const V & val_at ( size_t i ) const noexcept { return blk_.values()[i]; }

public:
    using key_type    = K;
    using mapped_type = V;
    using size_type   = size_t;
    using hasher      = Hash;
    using key_equal   = KeyEqual;

    // returned by iterator::operator* — aggregate with two reference members
    // so C++17 structured bindings (`auto [k, v] = *it`) bind directly to the
    // underlying container slots without going through das::tuple_size.
    // `first` is a NON-const K& — matches ska::flat_hash_map's `value_type = das::pair<K,V>`
    // rather than das::unordered_map's `das::pair<const K, V>`. Mutating the key through
    // this reference would corrupt the hash; callers must not do that (matches the
    // ska contract used throughout daslang). Converts implicitly to das::pair<K,V> so
    // code like `auto kv = *it; m2.insert(kv);` still compiles.
    struct reference {
        K & first;
        V & second;
        operator das::pair<K, V> () const { return { first, second }; }
    };
    struct const_reference {
        const K & first;
        const V & second;
        operator das::pair<K, V> () const { return { first, second }; }
    };

    class const_iterator;

    // Iterator caches a `reference` (pair of K&, V&) inside its own storage and
    // returns it by lvalue ref. Necessary because `reference` has reference members
    // and is therefore not assignable — we placement-new into the cache on every
    // operator*() call. Trivially destructible so we never need an explicit dtor.
    // This is what makes `for (auto & kv : map)` and `for (auto & [k,v] : map)` bind
    // under clang; MSVC was lenient about prvalue-to-lvalue-ref.
    class iterator {
    public:
        // Aliases come first so `reference` below refers to the alias, not the
        // enclosing daslang_hash_map::reference via injected-class-name lookup.
        // GCC's [basic.scope.class] diagnostic (-fpermissive) fires otherwise,
        // because the name's meaning would differ between enclosing-scope lookup
        // (outer struct) and complete-class-scope lookup (the alias).
        using iterator_category = das::forward_iterator_tag;
        // das::pair<K, V> (not das::pair<const K, V>): matches ska's value_type contract and
        // matches what operator* actually yields (non-const K& inside reference).
        using value_type        = das::pair<K, V>;
        using difference_type   = ptrdiff_t;
        using pointer           = daslang_hash_map::reference *;
        using reference         = daslang_hash_map::reference;
    private:
        daslang_hash_map * owner_ = nullptr;
        size_t             index_ = 0;
        mutable typename das::aligned_storage<sizeof(reference), alignof(reference)>::type ref_storage_;
        friend class daslang_hash_map;
        friend class const_iterator;
    public:
        iterator () noexcept = default;
        iterator ( daslang_hash_map * o, size_t i ) noexcept : owner_(o), index_(i) {}

        reference & operator *  () const {
            return *::new (static_cast<void*>(&ref_storage_))
                reference{ owner_->blk_.keys()[index_], owner_->val_at(index_) };
        }
        reference * operator -> () const { return &**this; }

        iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] <= daslang_hash_map_detail::HASH_KILLED ) ++index_;
            return *this;
        }
        iterator   operator ++ (int) { iterator t = *this; ++(*this); return t; }

        bool operator == ( const iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const iterator & o ) const noexcept { return !(*this == o); }
    };

    class const_iterator {
    public:
        using iterator_category = das::forward_iterator_tag;
        using value_type        = das::pair<K, V>;
        using difference_type   = ptrdiff_t;
        using pointer           = const daslang_hash_map::const_reference *;
        using reference         = daslang_hash_map::const_reference;
    private:
        const daslang_hash_map * owner_ = nullptr;
        size_t                   index_ = 0;
        mutable typename das::aligned_storage<sizeof(const_reference), alignof(const_reference)>::type ref_storage_;
        friend class daslang_hash_map;
    public:
        const_iterator () noexcept = default;
        const_iterator ( const daslang_hash_map * o, size_t i ) noexcept : owner_(o), index_(i) {}
        const_iterator ( const iterator & it ) noexcept : owner_(it.owner_), index_(it.index_) {}

        reference & operator *  () const {
            return *::new (static_cast<void*>(&ref_storage_))
                const_reference{ owner_->blk_.keys()[index_], owner_->val_at(index_) };
        }
        reference * operator -> () const { return &**this; }

        const_iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] <= daslang_hash_map_detail::HASH_KILLED ) ++index_;
            return *this;
        }
        const_iterator   operator ++ (int) { const_iterator t = *this; ++(*this); return t; }

        bool operator == ( const const_iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const const_iterator & o ) const noexcept { return !(*this == o); }
    };

    daslang_hash_map () = default;
    daslang_hash_map ( const daslang_hash_map & ) = default;
    daslang_hash_map ( daslang_hash_map && ) noexcept = default;
    daslang_hash_map & operator = ( const daslang_hash_map & ) = default;
    daslang_hash_map & operator = ( daslang_hash_map && ) noexcept = default;
    ~ daslang_hash_map () = default;

    daslang_hash_map ( das::initializer_list<das::pair<K, V>> il ) {
        reserve(il.size());
        for ( const auto & kv : il ) insert(kv);
    }

    //
    //  capacity
    //

    bool         empty        () const noexcept { return blk_.size() == 0; }
    size_type    size         () const noexcept { return blk_.size(); }
    size_type    bucket_count () const noexcept { return blk_.buckets(); }

    void reserve ( size_type n ) {
        if ( n == 0 ) return;
        const size_t needed = blk_.capacity_for(n);
        if ( needed > blk_.cap() ) blk_.rehash(needed);
    }

    void clear () noexcept {
        blk_.release();
    }

    void shrink_to_fit () {
    }

    //
    //  iteration (skips EMPTY / KILLED slots)
    //

    iterator       begin ()        { return iterator      {this, first_live_index()}; }
    const_iterator begin () const  { return const_iterator{this, first_live_index()}; }
    const_iterator cbegin () const { return begin(); }
    iterator       end   ()        { return iterator      {this, blk_.cap()}; }
    const_iterator end   () const  { return const_iterator{this, blk_.cap()}; }
    const_iterator cend   () const { return end(); }

    //
    //  lookup
    //

    iterator find ( const K & key ) {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : iterator{this, idx};
    }
    const_iterator find ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : const_iterator{this, idx};
    }
    size_type count    ( const K & key ) const { return find_index(key, hash_(key)) == SIZE_MAX ? 0 : 1; }
    bool      contains ( const K & key ) const { return find_index(key, hash_(key)) != SIZE_MAX; }

    V & at ( const K & key ) {
        const size_t idx = find_index(key, hash_(key));
        if ( idx == SIZE_MAX ) das::das_throw("daslang_hash_map::at");
        return val_at(idx);
    }
    const V & at ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        if ( idx == SIZE_MAX ) das::das_throw("daslang_hash_map::at");
        return val_at(idx);
    }

    V & operator [] ( const K & key ) {
        return val_at(reserve_slot(key, hash_(key)).first);
    }
    V & operator [] ( K && key ) {
        auto h = hash_(key);
        return val_at(reserve_slot(das::move(key), h).first);
    }

    //
    //  modification
    //

    das::pair<iterator, bool> insert ( const das::pair<K, V> & kv ) {
        auto r = reserve_slot(kv.first, hash_(kv.first));
        if ( r.second ) val_at(r.first) = kv.second;
        return { iterator{this, r.first}, r.second };
    }
    das::pair<iterator, bool> insert ( das::pair<K, V> && kv ) {
        auto h = hash_(kv.first);
        auto r = reserve_slot(das::move(kv.first), h);
        if ( r.second ) val_at(r.first) = das::move(kv.second);
        return { iterator{this, r.first}, r.second };
    }

    template <class... Args>
    das::pair<iterator, bool> emplace ( Args &&... args ) {
        das::pair<K, V> kv(das::forward<Args>(args)...);
        return insert(das::move(kv));
    }

    template <class... Args>
    das::pair<iterator, bool> try_emplace ( const K & key, Args &&... args ) {
        auto r = reserve_slot(key, hash_(key));
        if ( r.second ) val_at(r.first) = V(das::forward<Args>(args)...);
        return { iterator{this, r.first}, r.second };
    }
    template <class... Args>
    das::pair<iterator, bool> try_emplace ( K && key, Args &&... args ) {
        auto h = hash_(key);
        auto r = reserve_slot(das::move(key), h);
        if ( r.second ) val_at(r.first) = V(das::forward<Args>(args)...);
        return { iterator{this, r.first}, r.second };
    }

    size_type erase ( const K & key ) {
        return erase_index(key, hash_(key)) ? 1 : 0;
    }
    iterator erase ( const_iterator it ) {
        const size_t idx = it.index_;
        blk_.kill(idx);
        iterator nxt{this, idx};
        ++nxt;
        return nxt;
    }

private:

    size_t first_live_index () const noexcept {
        const size_t cap = blk_.cap();
        const uint64_t * pH = blk_.hashes();
        for ( size_t i = 0; i < cap; ++i ) {
            if ( pH[i] > daslang_hash_map_detail::HASH_KILLED ) return i;
        }
        return cap;
    }

    // returns index of key if present, SIZE_MAX if not. capacity == 0 path returns SIZE_MAX.
    // NOTE: body mirrors runtime_table.h::find — same loop form, same hoisting, same else-if
    // ladder. Keep them parallel so the compiler produces matching codegen.
    __forceinline size_t find_index ( const K & key, uint64_t raw_hash ) const {
        uint64_t mask = blk_.mask();
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                return SIZE_MAX;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return size_t(index);
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    // returns (index, inserted?). Grows/rehashes as needed.
    // NOTE: probe loop mirrors runtime_table.h::reserve.
    template <class KFwd>
    __forceinline das::pair<size_t, bool> reserve_slot ( KFwd && key, uint64_t raw_hash ) {
        if      ( blk_.size() >= blk_.cap() / 2 )                        grow();
        else if ( (blk_.cap() - blk_.size()) / 2 < blk_.tombstones() )         rehash_same_capacity();
        uint64_t mask = blk_.cap() - 1;
        uint64_t index = raw_hash & mask;
        uint64_t insertI = uint64_t(-1);
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                if ( insertI != uint64_t(-1) ) {
                    index = insertI;
                    --blk_.tombstones_ref();
                }
                pHashes[index] = hashKey;
                pKeys  [index] = das::forward<KFwd>(key);
                if constexpr ( das::is_trivially_default_constructible<V>::value ) blk_.values()[index] = V();
                ++blk_.size_ref();
                return { size_t(index), true };
            } else if ( kh == daslang_hash_map_detail::HASH_KILLED ) {
                if ( insertI == uint64_t(-1) ) insertI = index;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return { size_t(index), false };
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    __forceinline bool erase_index ( const K & key, uint64_t raw_hash ) {
        const size_t idx = find_index(key, raw_hash);
        if ( idx == SIZE_MAX ) return false;
        blk_.kill(idx);
        return true;
    }

    void grow () {
        const size_t new_cap = (blk_.cap() < daslang_hash_map_detail::minCapacity)
            ? daslang_hash_map_detail::minCapacity
            : blk_.cap() * 2;
        blk_.rehash(new_cap);
    }
    void rehash_same_capacity () { blk_.rehash(blk_.cap()); }
};

//
//  daslang_insert_only_hash_map — same layout as daslang_hash_map but with NO
//  erase API and NO tombstone tracking. Insertion-only / read-only callers
//  pay strictly less per-op work:
//   * reserve_slot's inner loop drops the HASH_KILLED branch + insertI tracking
//   * iterator skip condition is `== HASH_EMPTY` rather than `<= HASH_KILLED`
//   * no tombstone counting, no rehash_same_capacity path
//   * find_index is identical to the regular version (already terminates on
//     EMPTY only — tombstones never extended probe chains for finds, only
//     for insert collision resolution)
//
//  Load factor cap is still 0.5 to keep find behavior matched with the
//  regular version for apples-to-apples benchmarking. Callers wanting denser
//  packing should use absl::flat_hash_map (0.875 cap) instead.
//

template <class K, class V, class Hash = daslang_hash<K>, class KeyEqual = das::equal_to<K>>
class daslang_insert_only_hash_map {
    daslang_hash_map_detail::slot_block<K, V> blk_;
    DAS_NO_UNIQUE_ADDRESS Hash     hash_;
    DAS_NO_UNIQUE_ADDRESS KeyEqual key_equal_;

    __forceinline V &       val_at ( size_t i )       noexcept { return blk_.values()[i]; }
    __forceinline const V & val_at ( size_t i ) const noexcept { return blk_.values()[i]; }

public:
    using key_type    = K;
    using mapped_type = V;
    using size_type   = size_t;
    using hasher      = Hash;
    using key_equal   = KeyEqual;

    struct reference {
        K & first;
        V & second;
        operator das::pair<K, V> () const { return { first, second }; }
    };
    struct const_reference {
        const K & first;
        const V & second;
        operator das::pair<K, V> () const { return { first, second }; }
    };

    class const_iterator;

    class iterator {
    public:
        using iterator_category = das::forward_iterator_tag;
        using value_type        = das::pair<K, V>;
        using difference_type   = ptrdiff_t;
        using pointer           = daslang_insert_only_hash_map::reference *;
        using reference         = daslang_insert_only_hash_map::reference;
    private:
        daslang_insert_only_hash_map * owner_ = nullptr;
        size_t                         index_ = 0;
        mutable typename das::aligned_storage<sizeof(reference), alignof(reference)>::type ref_storage_;
        friend class daslang_insert_only_hash_map;
        friend class const_iterator;
    public:
        iterator () noexcept = default;
        iterator ( daslang_insert_only_hash_map * o, size_t i ) noexcept : owner_(o), index_(i) {}

        reference & operator *  () const {
            return *::new (static_cast<void*>(&ref_storage_))
                reference{ owner_->blk_.keys()[index_], owner_->val_at(index_) };
        }
        reference * operator -> () const { return &**this; }

        iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] == daslang_hash_map_detail::HASH_EMPTY ) ++index_;
            return *this;
        }
        iterator   operator ++ (int) { iterator t = *this; ++(*this); return t; }

        bool operator == ( const iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const iterator & o ) const noexcept { return !(*this == o); }
    };

    class const_iterator {
    public:
        using iterator_category = das::forward_iterator_tag;
        using value_type        = das::pair<K, V>;
        using difference_type   = ptrdiff_t;
        using pointer           = const daslang_insert_only_hash_map::const_reference *;
        using reference         = daslang_insert_only_hash_map::const_reference;
    private:
        const daslang_insert_only_hash_map * owner_ = nullptr;
        size_t                               index_ = 0;
        mutable typename das::aligned_storage<sizeof(const_reference), alignof(const_reference)>::type ref_storage_;
        friend class daslang_insert_only_hash_map;
    public:
        const_iterator () noexcept = default;
        const_iterator ( const daslang_insert_only_hash_map * o, size_t i ) noexcept : owner_(o), index_(i) {}
        const_iterator ( const iterator & it ) noexcept : owner_(it.owner_), index_(it.index_) {}

        reference & operator *  () const {
            return *::new (static_cast<void*>(&ref_storage_))
                const_reference{ owner_->blk_.keys()[index_], owner_->val_at(index_) };
        }
        reference * operator -> () const { return &**this; }

        const_iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] == daslang_hash_map_detail::HASH_EMPTY ) ++index_;
            return *this;
        }
        const_iterator   operator ++ (int) { const_iterator t = *this; ++(*this); return t; }

        bool operator == ( const const_iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const const_iterator & o ) const noexcept { return !(*this == o); }
    };

    daslang_insert_only_hash_map () = default;
    daslang_insert_only_hash_map ( const daslang_insert_only_hash_map & ) = default;
    daslang_insert_only_hash_map ( daslang_insert_only_hash_map && ) noexcept = default;
    daslang_insert_only_hash_map & operator = ( const daslang_insert_only_hash_map & ) = default;
    daslang_insert_only_hash_map & operator = ( daslang_insert_only_hash_map && ) noexcept = default;
    ~ daslang_insert_only_hash_map () = default;

    daslang_insert_only_hash_map ( das::initializer_list<das::pair<K, V>> il ) {
        reserve(il.size());
        for ( const auto & kv : il ) insert(kv);
    }

    bool         empty        () const noexcept { return blk_.size() == 0; }
    size_type    size         () const noexcept { return blk_.size(); }
    size_type    bucket_count () const noexcept { return blk_.buckets(); }

    void reserve ( size_type n ) {
        if ( n == 0 ) return;
        const size_t needed = blk_.capacity_for(n);
        if ( needed > blk_.cap() ) blk_.rehash(needed);
    }

    void clear () noexcept {
        blk_.release();
    }

    void shrink_to_fit () {
    }

    iterator       begin ()        { return iterator      {this, first_live_index()}; }
    const_iterator begin () const  { return const_iterator{this, first_live_index()}; }
    const_iterator cbegin () const { return begin(); }
    iterator       end   ()        { return iterator      {this, blk_.cap()}; }
    const_iterator end   () const  { return const_iterator{this, blk_.cap()}; }
    const_iterator cend   () const { return end(); }

    iterator find ( const K & key ) {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : iterator{this, idx};
    }
    const_iterator find ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : const_iterator{this, idx};
    }
    size_type count    ( const K & key ) const { return find_index(key, hash_(key)) == SIZE_MAX ? 0 : 1; }
    bool      contains ( const K & key ) const { return find_index(key, hash_(key)) != SIZE_MAX; }

    V & at ( const K & key ) {
        const size_t idx = find_index(key, hash_(key));
        if ( idx == SIZE_MAX ) das::das_throw("daslang_insert_only_hash_map::at");
        return val_at(idx);
    }
    const V & at ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        if ( idx == SIZE_MAX ) das::das_throw("daslang_insert_only_hash_map::at");
        return val_at(idx);
    }

    V & operator [] ( const K & key ) {
        return val_at(reserve_slot(key, hash_(key)).first);
    }
    V & operator [] ( K && key ) {
        auto h = hash_(key);
        return val_at(reserve_slot(das::move(key), h).first);
    }

    das::pair<iterator, bool> insert ( const das::pair<K, V> & kv ) {
        auto r = reserve_slot(kv.first, hash_(kv.first));
        if ( r.second ) val_at(r.first) = kv.second;
        return { iterator{this, r.first}, r.second };
    }
    das::pair<iterator, bool> insert ( das::pair<K, V> && kv ) {
        auto h = hash_(kv.first);
        auto r = reserve_slot(das::move(kv.first), h);
        if ( r.second ) val_at(r.first) = das::move(kv.second);
        return { iterator{this, r.first}, r.second };
    }

    template <class... Args>
    das::pair<iterator, bool> emplace ( Args &&... args ) {
        das::pair<K, V> kv(das::forward<Args>(args)...);
        return insert(das::move(kv));
    }

    template <class... Args>
    das::pair<iterator, bool> try_emplace ( const K & key, Args &&... args ) {
        auto r = reserve_slot(key, hash_(key));
        if ( r.second ) val_at(r.first) = V(das::forward<Args>(args)...);
        return { iterator{this, r.first}, r.second };
    }
    template <class... Args>
    das::pair<iterator, bool> try_emplace ( K && key, Args &&... args ) {
        auto h = hash_(key);
        auto r = reserve_slot(das::move(key), h);
        if ( r.second ) val_at(r.first) = V(das::forward<Args>(args)...);
        return { iterator{this, r.first}, r.second };
    }

    // NOTE: no erase(). By design.

private:

    size_t first_live_index () const noexcept {
        const size_t cap = blk_.cap();
        const uint64_t * pH = blk_.hashes();
        for ( size_t i = 0; i < cap; ++i ) {
            if ( pH[i] != daslang_hash_map_detail::HASH_EMPTY ) return i;
        }
        return cap;
    }

    __forceinline size_t find_index ( const K & key, uint64_t raw_hash ) const {
        uint64_t mask = blk_.mask();
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                return SIZE_MAX;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return size_t(index);
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    // Simpler than the tombstone-aware version: no insertI tracking, no
    // HASH_KILLED branch in the inner loop. One fewer compare per probe step.
    template <class KFwd>
    __forceinline das::pair<size_t, bool> reserve_slot ( KFwd && key, uint64_t raw_hash ) {
        if ( blk_.size() >= blk_.cap() / 2 ) grow();
        uint64_t mask = blk_.cap() - 1;
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                pHashes[index] = hashKey;
                pKeys  [index] = das::forward<KFwd>(key);
                if constexpr ( das::is_trivially_default_constructible<V>::value ) blk_.values()[index] = V();
                ++blk_.size_ref();
                return { size_t(index), true };
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return { size_t(index), false };
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    void grow () {
        const size_t new_cap = (blk_.cap() < daslang_hash_map_detail::minCapacity)
            ? daslang_hash_map_detail::minCapacity
            : blk_.cap() * 2;
        blk_.rehash(new_cap);
    }
};

//
//  daslang_hash_set
//

template <class K, class Hash = daslang_hash<K>, class KeyEqual = das::equal_to<K>>
class daslang_hash_set {
    daslang_hash_map_detail::slot_block<K, daslang_hash_map_detail::no_values> blk_;
    DAS_NO_UNIQUE_ADDRESS Hash     hash_;
    DAS_NO_UNIQUE_ADDRESS KeyEqual key_equal_;

public:
    using key_type  = K;
    using size_type = size_t;
    using hasher    = Hash;
    using key_equal = KeyEqual;

    class const_iterator {
        const daslang_hash_set * owner_ = nullptr;
        size_t                   index_ = 0;
        friend class daslang_hash_set;
    public:
        using iterator_category = das::forward_iterator_tag;
        using value_type        = K;
        using difference_type   = ptrdiff_t;
        using pointer           = const K *;
        using reference         = const K &;

        const_iterator () noexcept = default;
        const_iterator ( const daslang_hash_set * o, size_t i ) noexcept : owner_(o), index_(i) {}

        reference operator *  () const { return owner_->blk_.keys()[index_]; }
        pointer   operator -> () const { return &owner_->blk_.keys()[index_]; }

        const_iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] <= daslang_hash_map_detail::HASH_KILLED ) ++index_;
            return *this;
        }
        const_iterator   operator ++ (int) { const_iterator t = *this; ++(*this); return t; }

        bool operator == ( const const_iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const const_iterator & o ) const noexcept { return !(*this == o); }
    };

    // set iteration never exposes a mutable key — iterator is const_iterator
    using iterator = const_iterator;

    daslang_hash_set () = default;
    daslang_hash_set ( const daslang_hash_set & ) = default;
    daslang_hash_set ( daslang_hash_set && ) noexcept = default;
    daslang_hash_set & operator = ( const daslang_hash_set & ) = default;
    daslang_hash_set & operator = ( daslang_hash_set && ) noexcept = default;
    ~ daslang_hash_set () = default;

    daslang_hash_set ( das::initializer_list<K> il ) {
        reserve(il.size());
        for ( const auto & k : il ) insert(k);
    }

    bool      empty        () const noexcept { return blk_.size() == 0; }
    size_type size         () const noexcept { return blk_.size(); }
    size_type bucket_count () const noexcept { return blk_.buckets(); }

    void reserve ( size_type n ) {
        if ( n == 0 ) return;
        const size_t needed = blk_.capacity_for(n);
        if ( needed > blk_.cap() ) blk_.rehash(needed);
    }

    void clear () noexcept {
        blk_.release();
    }

    void shrink_to_fit () {
    }

    iterator       begin () const  { return const_iterator{this, first_live_index()}; }
    const_iterator cbegin () const { return begin(); }
    iterator       end   () const  { return const_iterator{this, blk_.cap()}; }
    const_iterator cend   () const { return end(); }

    const_iterator find ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : const_iterator{this, idx};
    }
    size_type count    ( const K & key ) const { return find_index(key, hash_(key)) == SIZE_MAX ? 0 : 1; }
    bool      contains ( const K & key ) const { return find_index(key, hash_(key)) != SIZE_MAX; }

    das::pair<iterator, bool> insert ( const K & key ) {
        auto r = reserve_slot(key, hash_(key));
        return { const_iterator{this, r.first}, r.second };
    }
    das::pair<iterator, bool> insert ( K && key ) {
        auto h = hash_(key);
        auto r = reserve_slot(das::move(key), h);
        return { const_iterator{this, r.first}, r.second };
    }
    template <class... Args>
    das::pair<iterator, bool> emplace ( Args &&... args ) {
        K key(das::forward<Args>(args)...);
        return insert(das::move(key));
    }

    size_type erase ( const K & key ) { return erase_index(key, hash_(key)) ? 1 : 0; }
    iterator  erase ( const_iterator it ) {
        const size_t idx = it.index_;
        blk_.kill(idx);
        const_iterator nxt{this, idx};
        ++nxt;
        return nxt;
    }

private:
    size_t first_live_index () const noexcept {
        const size_t cap = blk_.cap();
        const uint64_t * pH = blk_.hashes();
        for ( size_t i = 0; i < cap; ++i ) {
            if ( pH[i] > daslang_hash_map_detail::HASH_KILLED ) return i;
        }
        return cap;
    }

    __forceinline size_t find_index ( const K & key, uint64_t raw_hash ) const {
        uint64_t mask = blk_.mask();
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                return SIZE_MAX;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return size_t(index);
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    template <class KFwd>
    __forceinline das::pair<size_t, bool> reserve_slot ( KFwd && key, uint64_t raw_hash ) {
        if      ( blk_.size() >= blk_.cap() / 2 )                        grow();
        else if ( (blk_.cap() - blk_.size()) / 2 < blk_.tombstones() )         rehash_same_capacity();
        uint64_t mask = blk_.cap() - 1;
        uint64_t index = raw_hash & mask;
        uint64_t insertI = uint64_t(-1);
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                if ( insertI != uint64_t(-1) ) {
                    index = insertI;
                    --blk_.tombstones_ref();
                }
                pHashes[index] = hashKey;
                pKeys  [index] = das::forward<KFwd>(key);
                ++blk_.size_ref();
                return { size_t(index), true };
            } else if ( kh == daslang_hash_map_detail::HASH_KILLED ) {
                if ( insertI == uint64_t(-1) ) insertI = index;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return { size_t(index), false };
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    __forceinline bool erase_index ( const K & key, uint64_t raw_hash ) {
        const size_t idx = find_index(key, raw_hash);
        if ( idx == SIZE_MAX ) return false;
        blk_.kill(idx);
        return true;
    }

    void grow () {
        const size_t new_cap = (blk_.cap() < daslang_hash_map_detail::minCapacity)
            ? daslang_hash_map_detail::minCapacity
            : blk_.cap() * 2;
        blk_.rehash(new_cap);
    }
    void rehash_same_capacity () { blk_.rehash(blk_.cap()); }
};

//
//  daslang_insert_only_hash_set — set sibling of daslang_insert_only_hash_map.
//  Same rationale: drops erase + tombstone bookkeeping, simpler probe loop.
//

template <class K, class Hash = daslang_hash<K>, class KeyEqual = das::equal_to<K>>
class daslang_insert_only_hash_set {
    daslang_hash_map_detail::slot_block<K, daslang_hash_map_detail::no_values> blk_;
    DAS_NO_UNIQUE_ADDRESS Hash     hash_;
    DAS_NO_UNIQUE_ADDRESS KeyEqual key_equal_;

public:
    using key_type  = K;
    using size_type = size_t;
    using hasher    = Hash;
    using key_equal = KeyEqual;

    class const_iterator {
        const daslang_insert_only_hash_set * owner_ = nullptr;
        size_t                               index_ = 0;
        friend class daslang_insert_only_hash_set;
    public:
        using iterator_category = das::forward_iterator_tag;
        using value_type        = K;
        using difference_type   = ptrdiff_t;
        using pointer           = const K *;
        using reference         = const K &;

        const_iterator () noexcept = default;
        const_iterator ( const daslang_insert_only_hash_set * o, size_t i ) noexcept : owner_(o), index_(i) {}

        reference operator *  () const { return owner_->blk_.keys()[index_]; }
        pointer   operator -> () const { return &owner_->blk_.keys()[index_]; }

        const_iterator & operator ++ () {
            const size_t cap = owner_->blk_.cap();
            const uint64_t * pH = owner_->blk_.hashes();
            ++index_;
            while ( index_ < cap && pH[index_] == daslang_hash_map_detail::HASH_EMPTY ) ++index_;
            return *this;
        }
        const_iterator   operator ++ (int) { const_iterator t = *this; ++(*this); return t; }

        bool operator == ( const const_iterator & o ) const noexcept { return index_ == o.index_ && owner_ == o.owner_; }
        bool operator != ( const const_iterator & o ) const noexcept { return !(*this == o); }
    };

    using iterator = const_iterator;

    daslang_insert_only_hash_set () = default;
    daslang_insert_only_hash_set ( const daslang_insert_only_hash_set & ) = default;
    daslang_insert_only_hash_set ( daslang_insert_only_hash_set && ) noexcept = default;
    daslang_insert_only_hash_set & operator = ( const daslang_insert_only_hash_set & ) = default;
    daslang_insert_only_hash_set & operator = ( daslang_insert_only_hash_set && ) noexcept = default;
    ~ daslang_insert_only_hash_set () = default;

    daslang_insert_only_hash_set ( das::initializer_list<K> il ) {
        reserve(il.size());
        for ( const auto & k : il ) insert(k);
    }

    bool      empty        () const noexcept { return blk_.size() == 0; }
    size_type size         () const noexcept { return blk_.size(); }
    size_type bucket_count () const noexcept { return blk_.buckets(); }

    void reserve ( size_type n ) {
        if ( n == 0 ) return;
        const size_t needed = blk_.capacity_for(n);
        if ( needed > blk_.cap() ) blk_.rehash(needed);
    }

    void clear () noexcept {
        blk_.release();
    }

    void shrink_to_fit () {
    }

    iterator       begin () const  { return const_iterator{this, first_live_index()}; }
    const_iterator cbegin () const { return begin(); }
    iterator       end   () const  { return const_iterator{this, blk_.cap()}; }
    const_iterator cend   () const { return end(); }

    const_iterator find ( const K & key ) const {
        const size_t idx = find_index(key, hash_(key));
        return idx == SIZE_MAX ? end() : const_iterator{this, idx};
    }
    size_type count    ( const K & key ) const { return find_index(key, hash_(key)) == SIZE_MAX ? 0 : 1; }
    bool      contains ( const K & key ) const { return find_index(key, hash_(key)) != SIZE_MAX; }

    das::pair<iterator, bool> insert ( const K & key ) {
        auto r = reserve_slot(key, hash_(key));
        return { const_iterator{this, r.first}, r.second };
    }
    das::pair<iterator, bool> insert ( K && key ) {
        auto h = hash_(key);
        auto r = reserve_slot(das::move(key), h);
        return { const_iterator{this, r.first}, r.second };
    }
    template <class... Args>
    das::pair<iterator, bool> emplace ( Args &&... args ) {
        K key(das::forward<Args>(args)...);
        return insert(das::move(key));
    }

    // NOTE: no erase(). By design.

private:
    size_t first_live_index () const noexcept {
        const size_t cap = blk_.cap();
        const uint64_t * pH = blk_.hashes();
        for ( size_t i = 0; i < cap; ++i ) {
            if ( pH[i] != daslang_hash_map_detail::HASH_EMPTY ) return i;
        }
        return cap;
    }

    __forceinline size_t find_index ( const K & key, uint64_t raw_hash ) const {
        uint64_t mask = blk_.mask();
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                return SIZE_MAX;
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return size_t(index);
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    template <class KFwd>
    __forceinline das::pair<size_t, bool> reserve_slot ( KFwd && key, uint64_t raw_hash ) {
        if ( blk_.size() >= blk_.cap() / 2 ) grow();
        uint64_t mask = blk_.cap() - 1;
        uint64_t index = raw_hash & mask;
        auto pKeys   = blk_.keys();
        auto pHashes = blk_.hashes();
        auto hashKey = daslang_hash_map_detail::to_hash_key(raw_hash);
        while ( true ) {
            auto kh = pHashes[index];
            if ( kh == daslang_hash_map_detail::HASH_EMPTY ) {
                pHashes[index] = hashKey;
                pKeys  [index] = das::forward<KFwd>(key);
                ++blk_.size_ref();
                return { size_t(index), true };
            } else if ( kh == hashKey && key_equal_(pKeys[index], key) ) {
                return { size_t(index), false };
            }
            index = daslang_hash_map_detail::next_probe_slot(index, mask);
        }
    }

    void grow () {
        const size_t new_cap = (blk_.cap() < daslang_hash_map_detail::minCapacity)
            ? daslang_hash_map_detail::minCapacity
            : blk_.cap() * 2;
        blk_.rehash(new_cap);
    }
};

} // namespace das

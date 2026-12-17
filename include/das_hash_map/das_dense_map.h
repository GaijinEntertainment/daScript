#pragma once

namespace das {

template <class K, class V, class Hash = daslang_hash<K>, class KeyEqual = das::equal_to<K>>
class daslang_dense_map {
public:
    void clear () {
        for ( auto i : used_ ) slots_[i].key = K();
        used_.clear();
    }
    V * lookup ( const K & key ) {
        if ( slots_.empty() ) return nullptr;
        size_t mask = slots_.size() - 1;
        for ( size_t i = hash_(key) & mask; !is_empty(i); i = (i + 1) & mask ) {
            if ( eq_(slots_[i].key, key) ) return &slots_[i].value;
        }
        return nullptr;
    }
    void insert_or_assign ( const K & key, V value ) {
        if ( (used_.size() + 1) * 2 > slots_.size() ) grow();
        size_t mask = slots_.size() - 1;
        size_t i = hash_(key) & mask;
        while ( !is_empty(i) && !eq_(slots_[i].key, key) ) i = (i + 1) & mask;
        if ( is_empty(i) ) used_.push_back(uint32_t(i));
        slots_[i] = Slot{key, das::move(value)};
    }
    template <typename Fn>
    void foreach ( Fn && fn ) const {
        for ( auto i : used_ ) fn(slots_[i].key, slots_[i].value);
    }
private:
    struct Slot { K key; V value; };
    bool is_empty ( size_t i ) const { return eq_(slots_[i].key, K()); }
    void grow () {
        das::vector<Slot> old(slots_.empty() ? size_t(64) : slots_.size() * 2);
        old.swap(slots_);
        size_t mask = slots_.size() - 1;
        for ( auto & i : used_ ) {
            auto & sl = old[i];
            size_t at = hash_(sl.key) & mask;
            while ( !is_empty(at) ) at = (at + 1) & mask;
            slots_[at] = das::move(sl);
            i = uint32_t(at);
        }
    }
    das::vector<Slot>     slots_;
    das::vector<uint32_t> used_;
    Hash                  hash_;
    KeyEqual              eq_;
};

} // namespace das

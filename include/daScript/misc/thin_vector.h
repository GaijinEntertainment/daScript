#pragma once

namespace das {

    template <typename T>
    class thin_vector {
    public:
        using vector_type = vector<T>;
        using value_type = T;
        using size_type = typename vector_type::size_type;
        using reference = T &;
        using const_reference = const T &;
        using iterator = T *;
        using const_iterator = const T *;

        thin_vector () = default;
        thin_vector ( const thin_vector & o ) : p(o.empty() ? nullptr : new vector_type(*o.p)) {}
        thin_vector ( thin_vector && o ) noexcept : p(o.p) { o.p = nullptr; }
        thin_vector ( const vector_type & v ) : p(v.empty() ? nullptr : new vector_type(v)) {}
        thin_vector ( vector_type && v ) : p(v.empty() ? nullptr : new vector_type(das::move(v))) {}
        thin_vector ( std::initializer_list<T> il ) : p(il.size() ? new vector_type(il) : nullptr) {}
        ~thin_vector () { delete p; }

        thin_vector & operator = ( const thin_vector & o ) {
            if ( this != &o ) assign_from(o.empty() ? nullptr : o.p);
            return *this;
        }
        thin_vector & operator = ( thin_vector && o ) noexcept {
            if ( this != &o ) { delete p; p = o.p; o.p = nullptr; }
            return *this;
        }
        thin_vector & operator = ( std::initializer_list<T> il ) {
            if ( !il.size() ) { if ( p ) p->clear(); }
            else if ( p ) *p = il;
            else p = new vector_type(il);
            return *this;
        }
        thin_vector & operator = ( const vector_type & v ) { assign_from(v.empty() ? nullptr : &v); return *this; }
        thin_vector & operator = ( vector_type && v ) {
            if ( v.empty() ) { if ( p ) p->clear(); }
            else if ( p ) *p = das::move(v);
            else p = new vector_type(das::move(v));
            return *this;
        }

        const vector_type & get () const { return p ? *p : empty_vector(); }
        vector_type & get () { if ( !p ) p = new vector_type(); return *p; }
        operator const vector_type & () const { return get(); }

        size_type size () const { return p ? p->size() : 0; }
        bool empty () const { return !p || p->empty(); }
        size_type capacity () const { return p ? p->capacity() : 0; }

        T * data () { return p ? p->data() : nullptr; }
        const T * data () const { return p ? p->data() : nullptr; }
        iterator begin () { return data(); }
        iterator end () { return p ? p->data() + p->size() : nullptr; }
        const_iterator begin () const { return data(); }
        const_iterator end () const { return p ? p->data() + p->size() : nullptr; }
        const_iterator cbegin () const { return begin(); }
        const_iterator cend () const { return end(); }

        T & operator [] ( size_type i ) { return (*p)[i]; }
        const T & operator [] ( size_type i ) const { return (*p)[i]; }
        T & front () { return p->front(); }
        const T & front () const { return p->front(); }
        T & back () { return p->back(); }
        const T & back () const { return p->back(); }

        void push_back ( const T & v ) { get().push_back(v); }
        void push_back ( T && v ) { get().push_back(das::move(v)); }
        template <typename... Args>
        T & emplace_back ( Args &&... args ) { return get().emplace_back(das::forward<Args>(args)...); }
        void pop_back () { p->pop_back(); }
        void reserve ( size_type n ) { if ( n ) get().reserve(n); }
        void resize ( size_type n ) { if ( n || p ) get().resize(n); }
        void resize ( size_type n, const T & v ) { if ( n || p ) get().resize(n, v); }
        void clear () { if ( p ) p->clear(); }
        void swap ( thin_vector & o ) noexcept { auto t = p; p = o.p; o.p = t; }

        iterator insert ( const_iterator pos, const T & v ) {
            auto i = index_of(pos);
            auto & v_ = get();
            return v_.data() + (v_.insert(v_.begin() + i, v) - v_.begin());
        }
        iterator insert ( const_iterator pos, T && v ) {
            auto i = index_of(pos);
            auto & v_ = get();
            return v_.data() + (v_.insert(v_.begin() + i, das::move(v)) - v_.begin());
        }
        template <typename It>
        iterator insert ( const_iterator pos, It first, It last ) {
            auto i = index_of(pos);
            auto & v_ = get();
            return v_.data() + (v_.insert(v_.begin() + i, first, last) - v_.begin());
        }
        iterator erase ( const_iterator pos ) {
            auto i = index_of(pos);
            return p->data() + (p->erase(p->begin() + i) - p->begin());
        }
        iterator erase ( const_iterator first, const_iterator last ) {
            auto i = index_of(first), j = index_of(last);
            if ( i == j ) return begin() + i;
            return p->data() + (p->erase(p->begin() + i, p->begin() + j) - p->begin());
        }

        bool operator == ( const thin_vector & o ) const { return get() == o.get(); }
        bool operator != ( const thin_vector & o ) const { return get() != o.get(); }

    private:
        static const vector_type & empty_vector () {
            static const vector_type e;
            return e;
        }
        ptrdiff_t index_of ( const_iterator it ) const { return p ? it - p->data() : 0; }
        void assign_from ( const vector_type * src ) {
            if ( !src ) { if ( p ) p->clear(); }
            else if ( p ) *p = *src;
            else p = new vector_type(*src);
        }
        vector_type * p = nullptr;
    };

}

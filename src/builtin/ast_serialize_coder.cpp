#include "daScript/misc/platform.h"

#include "ast_serialize_coder.h"

#include <vecmath/dag_vecMathDecl.h>
#if defined(_TARGET_SIMD_SSE)
#include <emmintrin.h>
#endif

namespace das {

    namespace {

        struct NibbleTargets {
            alignas(16) uint16_t row[16][16] = {};
            constexpr NibbleTargets () {
                for ( uint32_t s = 0; s != 16; ++s ) {
                    for ( uint32_t j = 0; j != 16; ++j ) {
                        row[s][j] = uint16_t(j + (j > s ? (1u << 15) - 16 : 0));
                    }
                }
            }
        };

        constexpr NibbleTargets nibbleTargets{};

        struct NibbleModel {
            static constexpr uint32_t ProbBits = 15;
            static constexpr uint32_t ProbTotal = 1u << ProbBits;
            static constexpr uint32_t RateMax = 5;
            alignas(16) uint16_t    cdf[17];
            uint16_t                seen;

            void reset () {
                seen = 0;
                for ( uint32_t j = 0; j != 17; ++j ) cdf[j] = uint16_t(j * (ProbTotal / 16));
            }

            uint32_t startOf ( uint32_t sym ) const { return cdf[sym]; }
            uint32_t freqOf ( uint32_t sym ) const { return uint32_t(cdf[sym + 1]) - cdf[sym]; }

            uint32_t nextRate () {
                static constexpr uint8_t rates[32] = {1,1,2,2,2,2,3,3,3,3,3,3,3,3,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,RateMax,RateMax};
                uint32_t rate = rates[seen];
                seen = uint16_t(seen + (seen < 30 ? 1 : 0));
                return rate;
            }

#if defined(_TARGET_SIMD_SSE)
            uint32_t find ( uint32_t slot ) const {
                __m128i a = _mm_load_si128((const __m128i *) cdf);
                __m128i b = _mm_load_si128((const __m128i *) (cdf + 8));
                __m128i sv = _mm_set1_epi16(int16_t(slot));
                uint32_t gt = uint32_t(_mm_movemask_epi8(_mm_packs_epi16(_mm_cmpgt_epi16(a, sv), _mm_cmpgt_epi16(b, sv))));
                return das_ctz(gt | 0x10000u) - 1;
            }

            void update ( uint32_t sym ) {
                uint32_t rate = nextRate();
                const uint16_t * target = nibbleTargets.row[sym];
                __m128i ta = _mm_load_si128((const __m128i *) target);
                __m128i tb = _mm_load_si128((const __m128i *) (target + 8));
                __m128i a = _mm_load_si128((const __m128i *) cdf);
                __m128i b = _mm_load_si128((const __m128i *) (cdf + 8));
                __m128i sh = _mm_cvtsi32_si128(int(rate));
                a = _mm_add_epi16(a, _mm_sra_epi16(_mm_sub_epi16(ta, a), sh));
                b = _mm_add_epi16(b, _mm_sra_epi16(_mm_sub_epi16(tb, b), sh));
                _mm_store_si128((__m128i *) cdf, a);
                _mm_store_si128((__m128i *) (cdf + 8), b);
            }
#else
            uint32_t find ( uint32_t slot ) const {
                uint32_t sym = 0;
                for ( uint32_t j = 1; j != 16; ++j ) sym += cdf[j] <= slot ? 1 : 0;
                return sym;
            }

            void update ( uint32_t sym ) {
                uint32_t rate = nextRate();
                for ( uint32_t j = 1; j != 16; ++j ) {
                    int32_t target = nibbleTargets.row[sym][j];
                    int32_t c = cdf[j];
                    cdf[j] = uint16_t(c + ((target - c) >> rate));
                }
            }
#endif
        };

        constexpr uint32_t MetaBits = NibbleModel::ProbBits;
        constexpr uint32_t HeadExact = 14;
        constexpr uint32_t MidExact = HeadExact + 16;
        constexpr uint32_t EntryTable = (1u << 23) - 1;
        constexpr uint32_t EntryRaw = 1u << 31;
        constexpr uint32_t RawSpan = EntryTable;
        constexpr uint32_t RawSpanMax = 1u << 30;
        constexpr uint32_t LongText = 4096;

        uint32_t ceilLog2 ( uint64_t n ) {
            uint32_t b = 0;
            while ( (uint64_t(1) << b) < n ) b ++;
            return b;
        }

    }

    struct SerializeCoder::MetaValue {
        NibbleModel head;
        NibbleModel mid;
        NibbleModel bits;
        void reset () { head.reset(); mid.reset(); bits.reset(); }
    };

    struct SerializeCoder::Meta {
        MetaValue count;
        MetaValue bits;
        MetaValue token;
        MetaValue freq;
        void reset () { count.reset(); bits.reset(); token.reset(); freq.reset(); }
    };

    struct SerializeCoder::Table {
        vector<uint16_t>    tokens;
        vector<uint32_t>    counts;
        vector<uint16_t>    start;
        vector<uint16_t>    freq;
        uint32_t            bits = 0;
        bool                written = false;
        size_t              first = 0;
        size_t              metaBegin = 0;
        size_t              metaEnd = 0;

        void quantize () {
            uint32_t k = uint32_t(tokens.size());
            for ( uint32_t i = 1; i < k; ++i ) {
                uint16_t tok = tokens[i];
                uint32_t cnt = counts[i];
                uint32_t j = i;
                while ( j && tokens[j - 1] > tok ) {
                    tokens[j] = tokens[j - 1];
                    counts[j] = counts[j - 1];
                    j --;
                }
                tokens[j] = tok;
                counts[j] = cnt;
            }
            start.resize(k);
            freq.resize(k);
            bits = 0;
            if ( k == 1 ) return;
            uint64_t n = 0;
            for ( auto c : counts ) n += c;
            uint32_t b = ceilLog2(n) > 2 ? ceilLog2(n) - 2 : 0;
            uint32_t minBits = ceilLog2(k);
            if ( b < minBits ) b = minBits;
            if ( b > TableBits ) b = TableBits;
            bits = b;
            uint32_t total = 1u << b;
            uint32_t used = 0;
            uint32_t largest = 0;
            for ( uint32_t i = 0; i != k; ++i ) {
                uint32_t f = uint32_t((uint64_t(counts[i]) * total) / n);
                if ( f == 0 ) f = 1;
                freq[i] = uint16_t(f);
                used += f;
                if ( counts[i] > counts[largest] ) largest = i;
            }
            if ( used < total ) {
                freq[largest] = uint16_t(freq[largest] + total - used);
            } else {
                uint32_t over = used - total;
                while ( over ) {
                    for ( uint32_t i = 0; i != k && over; ++i ) {
                        if ( freq[i] > 1 ) { freq[i] --; over --; }
                    }
                }
            }
            uint32_t s = 0;
            for ( uint32_t i = 0; i != k; ++i ) {
                start[i] = uint16_t(s);
                s += freq[i];
            }
        }
    };

    struct SerializeCoder::Writer {
        vector<uint32_t>    entries;
        vector<uint64_t>    raws;
        vector<Table>       tables;
        uint32_t            tableCount = 0;
        vector<uint64_t>    symbols;
        vector<uint8_t>     rawBytes;
        vector<uint8_t>     spans;
        uint64_t            rawAcc = 0;
        uint32_t            rawCount = 0;

        void clear () {
            entries.clear();
            raws.clear();
            tableCount = 0;
            symbols.clear();
            rawBytes.clear();
            spans.clear();
            rawAcc = 0;
            rawCount = 0;
        }

        void pushSymbol ( uint32_t start, uint32_t freq, uint32_t bits ) {
            symbols.push_back((uint64_t(start) << 32) | (uint64_t(freq) << 8) | bits);
        }
    };

    SerializeCoder::SerializeCoder () : writer(new Writer()), meta(new Meta()) {
    }

    SerializeCoder::~SerializeCoder () {
    }

    void SerializeCoder::fail ( const char * message ) {
        if ( !failure ) failure = message;
    }

    void SerializeCoder::failTable ( Context & ctx, const char * message ) {
        fail(message);
        ctx.single = 1;
        ctx.token = 0;
    }

    void SerializeCoder::growFrames () {
        size_t depth = frames ? size_t(frameTop - frames.get()) : 0;
        size_t capacity = frames ? size_t(frameEnd - frames.get()) * 2 : 256;
        unique_ptr<Frame[]> grown(new Frame[capacity]);
        if ( frames ) memcpy(grown.get(), frames.get(), (depth + 1) * sizeof(Frame));
        frames = das::move(grown);
        frameTop = frames.get() + depth;
        frameEnd = frames.get() + capacity;
    }

    SerializeCoder::Scope * SerializeCoder::enterMiss ( Scope * parent, uint32_t parentName, uint32_t at, uint32_t name ) {
        auto & last = parent->last[at];
        auto & prev = parent->prev[at];
        Scope * scope;
        if ( prev.scope && prev.name == name ) {
            scope = prev.scope;
        } else {
            uint64_t key = (uint64_t(name) << 32) ^ (uint64_t(parentName) * 0x9E3779B1u) ^ (uint64_t(at) << 27);
            auto & slot = scopes[key];
            if ( !slot ) slot = make_unique<Scope>();
            scope = slot.get();
        }
        prev = last;
        last.name = name;
        last.scope = scope;
        return scope;
    }

    void SerializeCoder::beginWrite () {
        gen ++;
        if ( !frames ) growFrames();
        frameTop = frames.get();
        *frameTop = {&root, 0, 0};
        writer->clear();
        meta->reset();
    }

    void SerializeCoder::putToken ( Context & ctx, uint32_t token, uint64_t raw, uint32_t width ) {
        auto & w = *writer;
        if ( ctx.gen != gen ) {
            ctx.gen = gen;
            ctx.index = w.tableCount ++;
            if ( w.tables.size() < w.tableCount ) w.tables.resize(w.tableCount);
            auto & fresh = w.tables[ctx.index];
            fresh.tokens.clear();
            fresh.counts.clear();
            fresh.written = false;
        }
        auto & t = w.tables[ctx.index];
        uint32_t i = 0, n = uint32_t(t.tokens.size());
        while ( i != n && t.tokens[i] != token ) i ++;
        if ( i == n ) {
            t.tokens.push_back(uint16_t(token));
            t.counts.push_back(0);
        }
        t.counts[i] ++;
        w.entries.push_back(ctx.index | (token << 23) | (width ? EntryRaw : 0));
        if ( width ) w.raws.push_back(raw);
    }

    void SerializeCoder::putText ( const char * data, uint32_t length ) {
        if ( length >= LongText ) {
            putBytes((const uint8_t *) data, length);
            return;
        }
        uint32_t prev = 0;
        for ( uint32_t i = 0; i != length; ++i ) {
            uint32_t ch = uint8_t(data[i]);
            putToken(text[prev], ch, 0, 0);
            prev = ch;
        }
    }

    void SerializeCoder::putBytes ( const uint8_t * data, size_t size ) {
        auto & w = *writer;
        while ( size ) {
            uint32_t take = size < RawSpanMax ? uint32_t(size) : RawSpanMax;
            w.entries.push_back(RawSpan);
            w.raws.push_back(w.spans.size());
            w.raws.push_back(take);
            w.spans.insert(w.spans.end(), data, data + take);
            data += take;
            size -= take;
        }
    }

    void SerializeCoder::emitRaw ( uint64_t value, uint32_t width ) {
        auto & w = *writer;
        while ( width ) {
            uint32_t take = width < 32 ? width : 32;
            w.rawAcc |= (value & ((uint64_t(1) << take) - 1)) << w.rawCount;
            w.rawCount += take;
            value >>= take;
            width -= take;
            while ( w.rawCount >= 8 ) {
                w.rawBytes.push_back(uint8_t(w.rawAcc));
                w.rawAcc >>= 8;
                w.rawCount -= 8;
            }
        }
    }

    void SerializeCoder::metaPut ( MetaValue & m, uint64_t value ) {
        auto nibble = [&]( NibbleModel & model, uint32_t sym ) {
            writer->pushSymbol(model.startOf(sym), model.freqOf(sym), MetaBits);
            model.update(sym);
        };
        if ( value < HeadExact ) {
            nibble(m.head, uint32_t(value));
        } else if ( value < MidExact ) {
            nibble(m.head, HeadExact);
            nibble(m.mid, uint32_t(value - HeadExact));
        } else {
            nibble(m.head, HeadExact + 1);
            uint64_t u = value - MidExact + 1;
            uint32_t bits = 64 - uint32_t(das_clz64(u));
            nibble(m.bits, bits - 1);
            emitRaw(u, bits - 1);
        }
    }

    void SerializeCoder::writeTable ( Table & t ) {
        uint32_t k = uint32_t(t.tokens.size());
        metaPut(meta->count, k - 1);
        metaPut(meta->token, t.tokens[0]);
        for ( uint32_t i = 1; i != k; ++i ) metaPut(meta->token, t.tokens[i] - t.tokens[i - 1] - 1);
        if ( k == 1 ) return;
        metaPut(meta->bits, t.bits);
        for ( uint32_t i = 0; i + 1 != k; ++i ) metaPut(meta->freq, t.freq[i] - 1);
    }

    void SerializeCoder::endWrite ( vector<uint8_t> & rans, vector<uint8_t> & raw ) {
        auto & w = *writer;
        for ( uint32_t i = 0; i != w.tableCount; ++i ) w.tables[i].quantize();
        size_t r = 0;
        for ( size_t n = 0, ns = w.entries.size(); n != ns; ++n ) {
            uint32_t e = w.entries[n];
            uint32_t table = e & EntryTable;
            if ( table == RawSpan ) {
                emitRaw(0, (8 - w.rawCount) & 7);
                auto from = w.spans.begin() + w.raws[r];
                w.rawBytes.insert(w.rawBytes.end(), from, from + w.raws[r + 1]);
                r += 2;
                continue;
            }
            auto & t = w.tables[table];
            if ( !t.written ) {
                t.written = true;
                t.first = n;
                t.metaBegin = w.symbols.size();
                writeTable(t);
                t.metaEnd = w.symbols.size();
            }
            if ( e & EntryRaw ) emitRaw(w.raws[r++], ((e >> 23) & 0xFF) - TokenExact - 1);
        }
        if ( w.rawCount ) w.rawBytes.push_back(uint8_t(w.rawAcc));
        raw.assign(w.rawBytes.begin(), w.rawBytes.end());
        rans.clear();
        rans.reserve(w.entries.size() / 4 + 16);
        uint32_t x = RansLow;
        auto put = [&]( uint32_t start, uint32_t freq, uint32_t bits ) {
            uint32_t xmax = ((RansLow >> bits) << 8) * freq;
            while ( x >= xmax ) {
                rans.push_back(uint8_t(x));
                x >>= 8;
            }
            x = ((x / freq) << bits) + (x % freq) + start;
        };
        for ( size_t n = w.entries.size(); n != 0; --n ) {
            uint32_t e = w.entries[n - 1];
            uint32_t table = e & EntryTable;
            if ( table == RawSpan ) continue;
            auto & t = w.tables[table];
            if ( t.tokens.size() > 1 ) {
                uint32_t token = (e >> 23) & 0xFF;
                uint32_t i = 0;
                while ( t.tokens[i] != token ) i ++;
                put(t.start[i], t.freq[i], t.bits);
            }
            if ( t.first == n - 1 ) {
                for ( size_t m = t.metaEnd; m != t.metaBegin; --m ) {
                    uint64_t sym = w.symbols[m - 1];
                    put(uint32_t(sym >> 32), uint32_t(sym >> 8) & 0xFFFFFF, uint32_t(sym) & 0xFF);
                }
            }
        }
        rans.push_back(uint8_t(x));
        rans.push_back(uint8_t(x >> 8));
        rans.push_back(uint8_t(x >> 16));
        rans.push_back(uint8_t(x >> 24));
        for ( size_t i = 0, j = rans.size(); i + 1 < j; ++i, --j ) {
            uint8_t byte = rans[i];
            rans[i] = rans[j - 1];
            rans[j - 1] = byte;
        }
    }

    void SerializeCoder::beginRead ( const uint8_t * ransData, size_t ransLength, const uint8_t * raw, size_t rawLength ) {
        gen ++;
        if ( !frames ) growFrames();
        frameTop = frames.get();
        *frameTop = {&root, 0, 0};
        meta->reset();
        lookupSize = 0;
        rawAcc = 0;
        rawCount = 0;
        failure = nullptr;
        rawPtr = raw;
        rawEnd = raw + rawLength;
        if ( ransLength < 4 ) {
            fail("corrupt stream: coded symbols too short");
            ransState = RansLow;
            ransPtr = ransEnd = ransData;
            return;
        }
        ransState = (uint32_t(ransData[0]) << 24) | (uint32_t(ransData[1]) << 16) | (uint32_t(ransData[2]) << 8) | uint32_t(ransData[3]);
        ransPtr = ransData + 4;
        ransEnd = ransData + ransLength;
    }

    uint64_t SerializeCoder::getLarge ( uint32_t token ) {
        uint32_t bits = token - TokenExact;
        if ( bits == 0 ) {
            fail("corrupt stream: bad value token");
            return 0;
        }
        return (uint64_t(1) << (bits - 1)) | getRaw(bits - 1);
    }

    void SerializeCoder::refillRaw ( uint32_t width ) {
        if ( rawEnd - rawPtr >= 8 ) {
            uint64_t word;
            memcpy(&word, rawPtr, sizeof(word));
            rawAcc |= word << rawCount;
            uint32_t take = (63 - rawCount) >> 3;
            rawPtr += take;
            rawCount += take * 8;
        } else {
            while ( rawCount < width ) {
                if ( rawPtr >= rawEnd ) {
                    fail("corrupt stream: raw bits run past the record");
                    rawCount = width;
                    return;
                }
                rawAcc |= uint64_t(*rawPtr++) << rawCount;
                rawCount += 8;
            }
        }
    }

    uint64_t SerializeCoder::metaGet ( MetaValue & m ) {
        auto nibble = [&]( NibbleModel & model ) {
            uint32_t sym = model.find(ransState & (NibbleModel::ProbTotal - 1));
            ransState = model.freqOf(sym) * (ransState >> MetaBits) + (ransState & (NibbleModel::ProbTotal - 1)) - model.startOf(sym);
            renormalize();
            model.update(sym);
            return sym;
        };
        uint32_t head = nibble(m.head);
        if ( head < HeadExact ) return head;
        if ( head == HeadExact ) return HeadExact + nibble(m.mid);
        uint32_t bits = nibble(m.bits) + 1;
        uint64_t u = (uint64_t(1) << (bits - 1)) | getRaw(bits - 1);
        return u + MidExact - 1;
    }

    void SerializeCoder::readTable ( Context & ctx, uint32_t limit ) {
        ctx.gen = gen;
        uint64_t k = metaGet(meta->count) + 1;
        if ( k > limit ) return failTable(ctx, "corrupt stream: bad table size");
        uint16_t tokens[256];
        uint64_t tok = metaGet(meta->token);
        if ( tok >= limit ) return failTable(ctx, "corrupt stream: bad table token");
        tokens[0] = uint16_t(tok);
        for ( uint32_t i = 1; i != k; ++i ) {
            tok += metaGet(meta->token) + 1;
            if ( tok >= limit ) return failTable(ctx, "corrupt stream: bad table token");
            tokens[i] = uint16_t(tok);
        }
        if ( k == 1 ) {
            ctx.single = 1;
            ctx.token = tokens[0];
            return;
        }
        uint64_t bits = metaGet(meta->bits);
        if ( bits > TableBits || (uint64_t(1) << bits) < k ) return failTable(ctx, "corrupt stream: bad table bits");
        uint32_t total = 1u << bits;
        ctx.single = 0;
        ctx.bits = uint8_t(bits);
        ctx.index = lookupSize;
        if ( lookupSize + total > lookupCapacity ) {
            uint32_t capacity = lookupCapacity ? lookupCapacity * 2 : 65536;
            while ( capacity < lookupSize + total ) capacity *= 2;
            unique_ptr<uint32_t[]> grown(new uint32_t[capacity]);
            if ( lookupSize ) memcpy(grown.get(), lookup.get(), lookupSize * sizeof(uint32_t));
            lookup = das::move(grown);
            lookupCapacity = capacity;
        }
        lookupSize += total;
        uint32_t * slots = lookup.get() + ctx.index;
        uint32_t s = 0;
        for ( uint32_t i = 0; i != k; ++i ) {
            uint64_t f = total - s;
            if ( i + 1 != k ) {
                f = metaGet(meta->freq) + 1;
                if ( s + f + (k - i - 1) > total ) return failTable(ctx, "corrupt stream: bad table frequency");
            }
            uint32_t entry = (uint32_t(tokens[i]) << 24) | (uint32_t(f) << 12) | s;
            for ( uint32_t j = 0; j != f; ++j ) slots[s + j] = entry;
            s += uint32_t(f);
        }
    }

    void SerializeCoder::getText ( char * data, uint32_t length ) {
        if ( failure ) {
            memset(data, 0, length);
            return;
        }
        if ( length >= LongText ) {
            getBytes((uint8_t *) data, length);
            return;
        }
        uint32_t prev = 0;
        for ( uint32_t i = 0; i != length; ++i ) {
            uint32_t ch = getToken(text[prev], 256);
            data[i] = char(ch);
            prev = ch;
        }
    }

    void SerializeCoder::getBytes ( uint8_t * data, size_t size ) {
        if ( failure ) {
            memset(data, 0, size);
            return;
        }
        uint32_t pad = rawCount & 7;
        rawAcc >>= pad;
        rawCount -= pad;
        size_t i = 0;
        for ( ; i != size && rawCount; ++i ) {
            data[i] = uint8_t(rawAcc);
            rawAcc >>= 8;
            rawCount -= 8;
        }
        if ( !rawCount ) rawAcc = 0;
        size_t rest = size - i;
        if ( rest > size_t(rawEnd - rawPtr) ) {
            fail("corrupt stream: raw bytes run past the record");
            memset(data + i, 0, rest);
            return;
        }
        memcpy(data + i, rawPtr, rest);
        rawPtr += rest;
    }

}

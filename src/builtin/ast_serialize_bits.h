#pragma once

#include "daScript/ast/ast_serializer.h"

namespace das {

    class SerializeBits {
    public:
        explicit SerializeBits ( AstSerializer & s ) : ser(s) {}
        ~SerializeBits () { finish(); }
        SerializeBits ( const SerializeBits & ) = delete;
        SerializeBits & operator = ( const SerializeBits & ) = delete;

        bool writing () const { return ser.writing; }

        template <typename T>
        void fixed ( T & value, uint32_t width ) {
            if ( ser.writing ) {
                bits(uint64_t(value), width);
            } else {
                value = T(bits(0, width));
            }
        }

        void flag ( bool & value ) {
            if ( ser.writing ) {
                bits(value ? 1 : 0, 1);
            } else {
                value = bits(0, 1) != 0;
            }
        }

        template <typename T>
        void flagBit ( T & mask, T bit ) {
            bool on = (mask & bit) != 0;
            flag(on);
            if ( !ser.writing ) mask = on ? T(mask | bit) : T(mask & ~bit);
        }

        template <typename T>
        void vbr ( T & value, uint32_t width ) {
            const uint32_t payload = width - 1;
            const uint64_t high = uint64_t(1) << payload;
            if ( ser.writing ) {
                uint64_t v = uint64_t(value);
                while ( v >= high ) {
                    bits((v & (high - 1)) | high, width);
                    v >>= payload;
                }
                bits(v, width);
            } else {
                uint64_t v = 0;
                for ( uint32_t shift = 0; ; shift += payload ) {
                    if ( shift >= 64 ) throw dasException{"corrupt stream: vbr field runs past 64 bits", LineInfo()};
                    uint64_t chunk = bits(0, width);
                    v |= (chunk & (high - 1)) << shift;
                    if ( !(chunk & high) ) break;
                }
                value = T(v);
            }
        }

        template <typename T>
        void svbr ( T & value, uint32_t width ) {
            int64_t s = int64_t(value);
            uint64_t z = ser.writing ? ((uint64_t(s) << 1) ^ uint64_t(s >> 63)) : 0;
            vbr(z, width);
            if ( !ser.writing ) value = T(int64_t(z >> 1) ^ -int64_t(z & 1));
        }

        void finish () {
            if ( ser.writing && count ) {
                uint8_t b = uint8_t(acc);
                ser << b;
            }
            acc = 0;
            count = 0;
        }

    private:
        uint64_t bits ( uint64_t value, uint32_t width ) {
            const uint64_t mask = (uint64_t(1) << width) - 1;
            if ( ser.writing ) {
                acc |= (value & mask) << count;
                count += width;
                while ( count >= 8 ) {
                    uint8_t b = uint8_t(acc);
                    ser << b;
                    acc >>= 8;
                    count -= 8;
                }
                return value;
            }
            while ( count < width ) {
                uint8_t b = 0;
                ser << b;
                acc |= uint64_t(b) << count;
                count += 8;
            }
            uint64_t v = acc & mask;
            acc >>= width;
            count -= width;
            return v;
        }

        AstSerializer & ser;
        uint64_t acc = 0;
        uint32_t count = 0;
    };

}

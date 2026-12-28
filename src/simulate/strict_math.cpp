#include "daScript/misc/platform.h"

#include "daScript/simulate/aot_builtin_strict_math.h"

#include <limits>

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-source-flags
#if defined(_MSC_VER) && !defined(__clang__)
    #pragma float_control(precise, on)
    #pragma fp_contract(off)
    #if defined(_M_IX86) && _M_IX86_FP < 2
        #error "build this file with /arch:SSE2"
    #endif
#elif defined(__FAST_MATH__)
    #error "build this file with -fno-fast-math -ffp-contract=off"
#elif defined(__i386__) && !defined(__SSE2_MATH__)
    #error "build this file with -msse2 -mfpmath=sse"
#elif defined(__clang__)
    #pragma clang fp contract(off)
#endif

// include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-elementary
namespace das { namespace strict {

    struct dd {
        double hi, lo;
    };

    struct scaled {
        dd value;
        int exponent;
    };

    struct quadrant {
        dd angle;
        int index;
    };

    static const double INF = std::numeric_limits<double>::infinity();
    static const double NOT_A_NUMBER = std::numeric_limits<double>::quiet_NaN();
    static const double SQRT_2 = 1.4142135623730951;
    static const double TWO_54 = 18014398509481984.0;
    static const double SMALLEST_NORMAL = 2.2250738585072014e-308;

    static const double LN2_HEAD = 0.6931471804855391;
    static const double LN2_TAIL = 7.440617110012397e-11;
    static const dd LN2 = { 0.6931471805599453, 2.3190468138462996e-17 };
    static const dd INV_LN2 = { 1.4426950408889634, 2.0355273740931033e-17 };
    static const dd INV_LN10 = { 0.4342944819032518, 1.098319650216765e-17 };
    static const dd LOG10_2 = { 0.3010299956639812, -2.8037281277851704e-18 };
    static const dd HALF_PI = { 1.5707963267948966, 6.123233995736766e-17 };
    static const dd PI = { 3.141592653589793, 1.2246467991473532e-16 };
    static const dd TWO_THIRDS = { 0.6666666666666666, 3.700743415417188e-17 };
    static const dd TWO_FIFTHS = { 0.4, -2.2204460492503132e-17 };
    static const dd ATAN_0_5 = { 0.4636476090008061, 2.2698777452961687e-17 };
    static const dd ATAN_1 = { 0.7853981633974483, 3.061616997868383e-17 };
    static const dd ATAN_1_5 = { 0.982793723247329, 1.3903311031230998e-17 };

    static const double TWO_OVER_PI = 0.6366197723675814;
    static const double HALF_PI_1 = 1.5707963267341256;
    static const double HALF_PI_2 = 6.077100506303966e-11;
    static const double HALF_PI_3 = 2.0222662487111665e-21;
    static const double HALF_PI_4 = 8.4784276603689e-32;
    static const double HALF_PI_1_TAIL = 6.077100506506192e-11;
    static const double SHORT_REDUCTION_LIMIT = 1647099.0;

    static const uint32_t TWO_OVER_PI_BITS[38] = {
        0xA2F9836E, 0x4E441529, 0xFC2757D1, 0xF534DDC0, 0xDB629599, 0x3C439041, 0xFE5163AB,
        0xDEBBC561, 0xB7246E3A, 0x424DD2E0, 0x06492EEA, 0x09D1921C, 0xFE1DEB1C, 0xB129A73E,
        0xE88235F5, 0x2EBB4484, 0xE99C7026, 0xB45F7E41, 0x3991D639, 0x835339F4, 0x9C845F8B,
        0xBDF9283B, 0x1FF897FF, 0xDE05980F, 0xEF2F118B, 0x5A0A6D1F, 0x6D367ECF, 0x27CB09B7,
        0x4F463F66, 0x9E5FEA2D, 0x7527BAC7, 0xEBE5F17B, 0x3D0739F7, 0x8A5292EA, 0x6BFB5FB1,
        0x1F8D5D08, 0x56033046, 0xFC7B6BAB
    };

    static const double EXP_C[11] = {
        0.5, 0.16666666666666685, 0.04166666666666673, 0.00833333333331674, 0.0013888888888858577,
        0.00019841269897056017, 2.4801587373552857e-05, 2.7557234239101937e-06,
        2.755723348842504e-07, 2.5112239195179532e-08, 2.092690830465654e-09
    };
    static const double EXP_FLOAT_C[6] = {
        0.5000000077909141, 0.1666666686225913, 0.041666269926925716, 0.008333264052183795,
        0.0013946074472676326, 0.00019918529173403802
    };
    static const double SIN_C[6] = {
        -0.16666666666666632, 0.00833333333332242, -0.00019841269829812727, 2.7557313693598763e-06,
        -2.505075837767918e-08, 1.5896810930035655e-10
    };
    static const double COS_C[6] = {
        0.0416666666666666, -0.0013888888888874133, 2.4801587289488395e-05,
        -2.7557314354187497e-07, 2.087572353345975e-09, -1.135966167320952e-11
    };
    static const double SIN_FLOAT_C[4] = {
        -0.166666666416234, 0.008333329385186262, -0.00019839334554601993, 2.7183084862759802e-06
    };
    static const double COS_FLOAT_C[3] = {
        0.041666646859950376, -0.0013887367202422677, 2.4438415034585278e-05
    };
    static const double LOG_C[7] = {
        0.2857142857143316, 0.22222222220013282, 0.18181818605310943, 0.15384572909006225,
        0.13335762698115652, 0.11685050806521988, 0.11910895435173219
    };
    static const double LOG_FLOAT_C[5] = {
        0.6666666667580213, 0.39999995621284934, 0.2857210922449932, 0.2217618572689814,
        0.19584196235726284
    };
    static const double ASIN_C[14] = {
        0.1666666666666666, 0.07500000000002545, 0.04464285713967553, 0.030381944645321683,
        0.022372151583278217, 0.017352945612500795, 0.013961870532602297, 0.011585992896199503,
        0.00948192823709939, 0.010019431439341357, 0.0006500862535461347, 0.024896138087001574,
        -0.026238869650097234, 0.033694959408139276
    };
    static const double ATAN_C[11] = {
        -0.33333333333332926, 0.19999999999875603, -0.1428571427242753, 0.11111110402131019,
        -0.09090887048332635, 0.07691874850870008, -0.06661059311192284, 0.058334795390999956,
        -0.04976509794042248, 0.03652312567256349, -0.016277461608964868
    };
    static const double SINH_C[8] = {
        0.16666666666666666, 0.008333333333333333, 0.0001984126984126959, 2.7557319224120312e-06,
        2.505210834562395e-08, 1.6059050708182184e-10, 7.646476204574269e-13, 2.84840254587436e-15
    };
    static const double CBRT_C[4] = {
        0.6816813954893725, 0.36453129345980423, -0.04331110641408388, 0.002313298494909309
    };

    template <int n>
    static inline double polynomial ( const double (&c)[n], double x ) {
        double r = c[n - 1];
        for ( int i=n-2; i>=0; --i ) r = r * x + c[i];
        return r;
    }

    static inline uint64_t to_bits ( double x ) { uint64_t u; memcpy(&u, &x, sizeof(u)); return u; }
    static inline double from_bits ( uint64_t u ) { double x; memcpy(&x, &u, sizeof(x)); return x; }
    static inline double power_of_2 ( int k ) { return from_bits(uint64_t(k + 1023) << 52); }
    static inline double magnitude ( double x ) { return from_bits(to_bits(x) & ~(1ull << 63)); }
    static inline double with_sign_of ( double x, double from ) {
        return from_bits((to_bits(x) & ~(1ull << 63)) | (to_bits(from) & (1ull << 63)));
    }

    static inline double scale ( double x, int k ) {
        if ( k > 1023 ) return x * power_of_2(1023) * power_of_2(k > 2046 ? 1023 : k - 1023);
        if ( k < -1021 ) return x * power_of_2(k < -1085 ? -1021 : k + 64) * power_of_2(-64);
        return x * power_of_2(k);
    }

    static inline dd quick_sum ( double a, double b ) {
        double s = a + b;
        return { s, b - (s - a) };
    }
    static inline dd sum ( double a, double b ) {
        double s = a + b, t = s - a;
        return { s, (a - (s - t)) + (b - t) };
    }
    static inline dd product ( double a, double b ) {
        const double SPLIT = 134217729.0;
        double p = a * b;
        double sa = a * SPLIT, sb = b * SPLIT;
        double ah = sa - (sa - a), bh = sb - (sb - b);
        double al = a - ah, bl = b - bh;
        return { p, ((ah * bh - p) + ah * bl + al * bh) + al * bl };
    }
    static inline dd negated ( dd a ) { return { -a.hi, -a.lo }; }
    static inline dd doubled ( dd a ) { return { a.hi * 2.0, a.lo * 2.0 }; }
    static inline dd add ( dd a, double b ) {
        dd s = sum(a.hi, b);
        return quick_sum(s.hi, s.lo + a.lo);
    }
    static inline dd add ( dd a, dd b ) {
        dd s = sum(a.hi, b.hi);
        return quick_sum(s.hi, s.lo + (a.lo + b.lo));
    }
    static inline dd multiply ( dd a, double b ) {
        dd p = product(a.hi, b);
        return quick_sum(p.hi, p.lo + a.lo * b);
    }
    static inline dd multiply ( dd a, dd b ) {
        dd p = product(a.hi, b.hi);
        return quick_sum(p.hi, p.lo + (a.hi * b.lo + a.lo * b.hi));
    }
    static inline dd divide ( dd a, dd b ) {
        double q = a.hi / b.hi;
        dd p = product(q, b.hi);
        double rest = ((a.hi - p.hi) - p.lo) + a.lo - q * b.lo;
        return quick_sum(q, rest / b.hi);
    }
    static inline dd root ( dd a ) {
        double s = ::sqrt(a.hi);
        dd p = product(s, s);
        return quick_sum(s, (((a.hi - p.hi) - p.lo) + a.lo) / (2.0 * s));
    }

    static inline double split_at_sqrt_2 ( double x, int & k ) {
        uint64_t u = to_bits(x);
        k += int(u >> 52) - 1023;
        double m = from_bits((u & 0x000FFFFFFFFFFFFFull) | 0x3FF0000000000000ull);
        if ( m <= SQRT_2 ) return m;
        k ++;
        return m * 0.5;
    }

    static scaled exp_scaled ( dd x ) {
        double k = ::floor(x.hi * INV_LN2.hi + 0.5);
        dd r = sum(x.hi - k * LN2_HEAD, x.lo - k * LN2_TAIL);
        dd one = quick_sum(1.0, r.hi);
        double rest = r.lo + r.hi * r.hi * polynomial(EXP_C, r.hi);
        return { quick_sum(one.hi, one.lo + rest), int(k) };
    }

    static double exp_rounded ( dd x ) {
        if ( x.hi > 709.8 ) return INF;
        if ( x.hi < -745.2 ) return 0.0;
        scaled e = exp_scaled(x);
        return scale(e.value.hi, e.exponent);
    }

    static dd exp_minus_1 ( double x ) {
        if ( magnitude(x) < 0.34 ) return quick_sum(x, x * x * polynomial(EXP_C, x));
        scaled e = exp_scaled({ x, 0.0 });
        double unit = power_of_2(e.exponent);
        return add(sum(e.value.hi * unit, -1.0), e.value.lo * unit);
    }

    static dd log_of ( dd x ) {
        int k = 0;
        if ( x.hi < SMALLEST_NORMAL ) {
            x.hi *= TWO_54;
            x.lo *= TWO_54;
            k = -54;
        }
        double m = split_at_sqrt_2(x.hi, k);
        double tail = x.lo * (m / x.hi);
        dd s = divide({ m - 1.0, tail }, add(sum(2.0, m - 1.0), tail));
        dd z = multiply(s, s);
        dd series = add(TWO_FIFTHS, z.hi * polynomial(LOG_C, z.hi));
        series = multiply(z, add(multiply(z, series), TWO_THIRDS));
        dd log_m = add(doubled(s), multiply(s, series));
        return add(quick_sum(k * LN2_HEAD, k * LN2_TAIL), log_m);
    }

    static bool log_is_special ( double x, double & result ) {
        if ( x > 0.0 && x < INF ) return false;
        result = x == 0.0 ? -INF : (x > 0.0 ? x : NOT_A_NUMBER);
        return true;
    }

    static dd log_of_mantissa ( double x, int & k ) {
        k = 0;
        if ( x < SMALLEST_NORMAL ) {
            x *= TWO_54;
            k = -54;
        }
        double f = split_at_sqrt_2(x, k) - 1.0;
        double s = f / (2.0 + f), z = s * s, half = 0.5 * f * f;
        double series = z * (TWO_THIRDS.hi + z * (TWO_FIFTHS.hi + z * polynomial(LOG_C, z)));
        return { f, s * (half + series) - half };
    }

    static quadrant reduce_long_angle ( double x ) {
        uint64_t u = to_bits(x);
        uint64_t mantissa = (u & 0x000FFFFFFFFFFFFFull) | 0x0010000000000000ull;
        int first = int((u >> 52) & 0x7FF) - 1075 - 2;
        uint32_t window[6];
        for ( int i=0; i!=6; ++i ) {
            int bit = first + i * 32;
            int word = (bit + 64) / 32 - 2, shift = (bit + 64) % 32;
            uint64_t two = word >= 0 ? uint64_t(TWO_OVER_PI_BITS[word]) << 32 : 0ull;
            if ( word + 1 >= 0 ) two |= TWO_OVER_PI_BITS[word + 1];
            window[i] = uint32_t((two << shift) >> 32);
        }
        uint32_t limb[6] = {};
        const uint64_t half[2] = { mantissa & 0xFFFFFFFFull, mantissa >> 32 };
        for ( int part=0; part!=2; ++part ) {
            uint64_t carry = 0;
            for ( int i=5; i-part>=0; --i ) {
                carry += window[i] * half[part] + limb[i - part];
                limb[i - part] = uint32_t(carry);
                carry >>= 32;
            }
        }
        int index = int(limb[0] >> 30);
        bool negative = (limb[0] & 0x20000000u) != 0;
        if ( negative ) {
            index ++;
            uint64_t carry = 1;
            for ( int i=5; i>=0; --i ) {
                carry += uint32_t(~limb[i]);
                limb[i] = uint32_t(carry);
                carry >>= 32;
            }
        }
        limb[0] &= 0x3FFFFFFFu;
        dd turn = { 0.0, 0.0 };
        for ( int i=0; i!=6; ++i ) turn = add(turn, limb[i] * power_of_2(-30 - 32 * i));
        dd angle = multiply(turn, HALF_PI);
        return { negative ? negated(angle) : angle, index };
    }

    static quadrant reduce_angle ( double x ) {
        double a = magnitude(x);
        if ( a <= ATAN_1.hi ) return { { x, 0.0 }, 0 };
        if ( a < SHORT_REDUCTION_LIMIT ) {
            double n = ::floor(x * TWO_OVER_PI + 0.5);
            dd angle = sum(x - n * HALF_PI_1, -(n * HALF_PI_2));
            angle = add(add(angle, -(n * HALF_PI_3)), -(n * HALF_PI_4));
            return { angle, int(n) & 3 };
        }
        quadrant q = reduce_long_angle(a);
        if ( x < 0.0 ) return { negated(q.angle), -q.index & 3 };
        return { q.angle, q.index & 3 };
    }

    static dd sin_near_0 ( dd x ) {
        double z = x.hi * x.hi;
        return quick_sum(x.hi, x.hi * z * polynomial(SIN_C, z) + x.lo * (1.0 - z * 0.5));
    }

    static dd cos_near_0 ( dd x ) {
        dd z = product(x.hi, x.hi);
        dd one = quick_sum(1.0, -0.5 * z.hi);
        double rest = z.hi * z.hi * polynomial(COS_C, z.hi) - 0.5 * z.lo - x.hi * x.lo;
        return quick_sum(one.hi, one.lo + rest);
    }

    static dd sin_of ( quadrant q ) {
        dd r = (q.index & 1) ? cos_near_0(q.angle) : sin_near_0(q.angle);
        return (q.index & 2) ? negated(r) : r;
    }

    static dd cos_of ( quadrant q ) { return sin_of({ q.angle, q.index + 1 }); }

    static dd atan_of ( double a ) {
        dd base = { 0.0, 0.0 };
        double t = a;
        if ( a >= 2.4375 ) {
            base = HALF_PI;
            t = -1.0 / a;
        } else if ( a >= 1.1875 ) {
            base = ATAN_1_5;
            t = (a - 1.5) / (1.0 + 1.5 * a);
        } else if ( a >= 0.6875 ) {
            base = ATAN_1;
            t = (a - 1.0) / (a + 1.0);
        } else if ( a >= 0.4375 ) {
            base = ATAN_0_5;
            t = (2.0 * a - 1.0) / (2.0 + a);
        }
        double z = t * t;
        dd r = sum(base.hi, t);
        return { r.hi, r.lo + (t * z * polynomial(ATAN_C, z) + base.lo) };
    }

    static dd asin_near_0 ( double x ) {
        double z = x * x;
        return quick_sum(x, x * z * polynomial(ASIN_C, z));
    }

    static dd asin_of_root ( double z ) {
        if ( z == 0.0 ) return { 0.0, 0.0 };
        dd s = root({ z, 0.0 });
        return quick_sum(s.hi, s.lo + s.hi * z * polynomial(ASIN_C, z));
    }

    enum class Parity { not_whole, odd, even };

    static Parity parity ( double y ) {
        double a = magnitude(y);
        if ( a >= 9007199254740992.0 ) return Parity::even;
        if ( a != ::floor(a) ) return Parity::not_whole;
        return (uint64_t(a) & 1) ? Parity::odd : Parity::even;
    }

    template <typename Core>
    static inline double pow_with ( double x, double y, Core core ) {
        if ( y == 0.0 || x == 1.0 ) return 1.0;
        if ( x != x || y != y ) return NOT_A_NUMBER;
        double a = magnitude(x), result;
        bool negative = false;
        if ( to_bits(x) >> 63 ) {
            Parity kind = parity(y);
            if ( kind == Parity::not_whole && a != 0.0 && a != INF ) return NOT_A_NUMBER;
            negative = kind == Parity::odd;
        }
        if ( a == 1.0 ) result = 1.0;
        else if ( a == 0.0 || a == INF || magnitude(y) > 1e19 ) result = (a > 1.0) == (y > 0.0) ? INF : 0.0;
        else result = core(a, y);
        return negative ? -result : result;
    }

    double sin ( double x ) {
        if ( x - x != 0.0 ) return NOT_A_NUMBER;
        return magnitude(x) < 1e-8 ? x : sin_of(reduce_angle(x)).hi;
    }

    double cos ( double x ) { return x - x != 0.0 ? NOT_A_NUMBER : cos_of(reduce_angle(x)).hi; }

    double tan ( double x ) {
        if ( x - x != 0.0 ) return NOT_A_NUMBER;
        if ( magnitude(x) < 1e-9 ) return x;
        quadrant q = reduce_angle(x);
        return divide(sin_of(q), cos_of(q)).hi;
    }

    void sincos ( double x, double & s, double & c ) {
        s = sin(x);
        c = cos(x);
    }

    double asin ( double x ) {
        double a = magnitude(x);
        if ( a <= 0.5 ) return asin_near_0(x).hi;
        if ( !(a <= 1.0) ) return NOT_A_NUMBER;
        return with_sign_of(add(HALF_PI, negated(doubled(asin_of_root((1.0 - a) * 0.5)))).hi, x);
    }

    double acos ( double x ) {
        double a = magnitude(x);
        if ( a <= 0.5 ) return add(HALF_PI, negated(asin_near_0(x))).hi;
        if ( !(a <= 1.0) ) return NOT_A_NUMBER;
        dd half = asin_of_root((1.0 - a) * 0.5);
        return x > 0.0 ? half.hi * 2.0 : add(PI, negated(doubled(half))).hi;
    }

    double atan ( double x ) {
        if ( x != x ) return NOT_A_NUMBER;
        double a = magnitude(x);
        if ( a < 1e-8 ) return x;
        if ( a > 1e17 ) return with_sign_of(HALF_PI.hi, x);
        dd r = atan_of(a);
        return with_sign_of(r.hi + r.lo, x);
    }

    double atan2 ( double y, double x ) {
        if ( x != x || y != y ) return NOT_A_NUMBER;
        double ay = magnitude(y), ax = magnitude(x);
        bool left = (to_bits(x) >> 63) != 0;
        dd r = { 0.0, 0.0 };
        if ( ay == ax && (ax == 0.0 || ax == INF) ) {
            if ( ax != 0.0 ) r = ATAN_1;
        } else {
            double q = ay / ax;
            if ( q > 1e17 ) return with_sign_of(HALF_PI.hi, y);
            r = q < 1e-8 ? dd{ q, 0.0 } : atan_of(q);
        }
        double angle = r.hi + r.lo;
        if ( left ) angle = PI.hi - ((r.hi - PI.lo) + r.lo);
        return with_sign_of(angle, y);
    }

    double exp ( double x ) { return x != x ? NOT_A_NUMBER : exp_rounded({ x, 0.0 }); }

    double exp2 ( double x ) {
        if ( x != x ) return NOT_A_NUMBER;
        if ( x >= 1024.0 ) return INF;
        if ( x < -1076.0 ) return 0.0;
        double k = ::floor(x + 0.5);
        scaled e = exp_scaled(multiply(LN2, x - k));
        return scale(e.value.hi, e.exponent + int(k));
    }

    double expm1 ( double x ) {
        if ( x != x ) return NOT_A_NUMBER;
        if ( x < -40.0 ) return -1.0;
        if ( x > 40.0 ) return exp_rounded({ x, 0.0 });
        return x == 0.0 ? x : exp_minus_1(x).hi;
    }

    double log ( double x ) {
        double r;
        int k;
        if ( log_is_special(x, r) ) return r;
        dd m = log_of_mantissa(x, k);
        return k * LN2_HEAD + (m.hi + (m.lo + k * LN2_TAIL));
    }

    double log2 ( double x ) {
        double r;
        int k;
        if ( log_is_special(x, r) ) return r;
        dd m = log_of_mantissa(x, k);
        return k + multiply(quick_sum(m.hi, m.lo), INV_LN2).hi;
    }

    double log10 ( double x ) {
        double r;
        int k;
        if ( log_is_special(x, r) ) return r;
        dd m = log_of_mantissa(x, k);
        return add(multiply(LOG10_2, k), multiply(quick_sum(m.hi, m.lo), INV_LN10)).hi;
    }

    double log1p ( double x ) {
        double r;
        if ( magnitude(x) < 1e-9 ) return x - x * x * 0.5;
        return log_is_special(1.0 + x, r) ? r : log_of(sum(1.0, x)).hi;
    }

    double pow ( double x, double y ) {
        return pow_with(x, y, []( double a, double p ) {
            return exp_rounded(multiply(log_of({ a, 0.0 }), p));
        });
    }

    static double mean_of_exps ( double a, double sign ) {
        scaled e = exp_scaled({ a, 0.0 });
        if ( a > 40.0 ) return scale(e.value.hi, e.exponent - 1);
        dd up = multiply(e.value, power_of_2(e.exponent));
        return add(up, divide({ sign, 0.0 }, up)).hi * 0.5;
    }

    double sinh ( double x ) {
        double a = magnitude(x);
        if ( a < 1.0 ) return x + x * (x * x) * polynomial(SINH_C, x * x);
        if ( !(a < 711.0) ) return x != x ? NOT_A_NUMBER : x * INF;
        return with_sign_of(mean_of_exps(a, -1.0), x);
    }

    double cosh ( double x ) {
        double a = magnitude(x);
        if ( !(a < 711.0) ) return x != x ? NOT_A_NUMBER : INF;
        return mean_of_exps(a, 1.0);
    }

    double tanh ( double x ) {
        double a = magnitude(x);
        if ( x != x ) return NOT_A_NUMBER;
        if ( a < 1e-9 ) return x;
        if ( a > 22.0 ) return with_sign_of(1.0, x);
        dd e = exp_minus_1(a * 2.0);
        return with_sign_of(divide(e, add(e, 2.0)).hi, x);
    }

    static double log_of_root_plus ( double a, double sign ) {
        if ( a > 1e9 ) return add(log_of({ a, 0.0 }), LN2).hi;
        return log_of(add(root(add(product(a, a), sign)), a)).hi;
    }

    double asinh ( double x ) {
        double a = magnitude(x);
        if ( !(a < INF) ) return x != x ? NOT_A_NUMBER : x;
        if ( a < 1e-8 ) return x * (1.0 - x * x * TWO_THIRDS.hi * 0.25);
        return with_sign_of(log_of_root_plus(a, 1.0), x);
    }

    double acosh ( double x ) {
        if ( !(x >= 1.0) ) return NOT_A_NUMBER;
        if ( x == 1.0 ) return 0.0;
        return x == INF ? x : log_of_root_plus(x, -1.0);
    }

    double atanh ( double x ) {
        double a = magnitude(x);
        if ( !(a <= 1.0) ) return NOT_A_NUMBER;
        if ( a < 1e-8 ) return x + x * (x * x) * TWO_THIRDS.hi * 0.5;
        if ( a == 1.0 ) return with_sign_of(INF, x);
        return with_sign_of(log_of(divide(sum(1.0, a), sum(1.0, -a))).hi * 0.5, x);
    }

    double cbrt ( double x ) {
        double a = magnitude(x);
        if ( a == 0.0 || a == INF ) return x;
        if ( x != x ) return NOT_A_NUMBER;
        int third = 0;
        if ( a < SMALLEST_NORMAL ) {
            a *= TWO_54;
            third = -18;
        }
        uint64_t u = to_bits(a);
        int k = int(u >> 52) - 1023 + 1023 * 3;
        double m = from_bits((u & 0x000FFFFFFFFFFFFFull) | 0x3FF0000000000000ull) * power_of_2(k % 3);
        double t = polynomial(CBRT_C, m);
        for ( int i=0; i!=2; ++i ) {
            double c = t * t * t;
            t = t * (c + 2.0 * m) / (2.0 * c + m);
        }
        dd c = multiply(product(t, t), t);
        t = t + ((m - c.hi) - c.lo) / (3.0 * t * t);
        return with_sign_of(t * power_of_2(k / 3 - 1023 + third), x);
    }

    double hypot ( double x, double y ) {
        double a = magnitude(x), b = magnitude(y);
        if ( a == INF || b == INF ) return INF;
        if ( a != a || b != b ) return NOT_A_NUMBER;
        if ( a < b ) {
            double t = a;
            a = b;
            b = t;
        }
        if ( b == 0.0 || a > b * 1e20 ) return a;
        int k = a > 1e150 ? 600 : (a < 1e-150 ? -600 : 0);
        double unit = power_of_2(-k);
        a *= unit;
        b *= unit;
        return root(add(product(a, a), product(b, b))).hi * power_of_2(k);
    }

    template <typename T>
    static inline T within_unit ( T x ) { return x >= T(-1) ? (x <= T(1) ? x : T(1)) : T(-1); }

    double safe_asin ( double x ) { return asin(within_unit(x)); }
    double safe_acos ( double x ) { return acos(within_unit(x)); }

    static inline double float_sin_of ( double r, int index ) {
        double z = r * r;
        double v = (index & 1) ? 1.0 + z * (-0.5 + z * polynomial(COS_FLOAT_C, z))
            : r + r * z * polynomial(SIN_FLOAT_C, z);
        return (index & 2) ? -v : v;
    }

    static inline int float_reduce_angle ( double x, double & r ) {
        if ( magnitude(x) < SHORT_REDUCTION_LIMIT ) {
            double n = ::floor(x * TWO_OVER_PI + 0.5);
            r = (x - n * HALF_PI_1) - n * HALF_PI_1_TAIL;
            return int(n);
        }
        quadrant q = reduce_angle(x);
        r = q.angle.hi;
        return q.index;
    }

    static inline double float_exp_of ( double x, int exponent ) {
        double k = ::floor(x * INV_LN2.hi + 0.5);
        double r = x - k * LN2.hi;
        return (1.0 + (r + r * r * polynomial(EXP_FLOAT_C, r))) * power_of_2(int(k) + exponent);
    }

    static inline double float_log_of ( double x, int & k ) {
        k = 0;
        double m = split_at_sqrt_2(x, k);
        double s = (m - 1.0) / (m + 1.0), z = s * s;
        return 2.0 * s + s * z * polynomial(LOG_FLOAT_C, z);
    }

    float sin ( float x ) {
        double v = x, r;
        if ( v - v != 0.0 ) return float(NOT_A_NUMBER);
        if ( v == 0.0 ) return x;
        int index = float_reduce_angle(v, r);
        return float(float_sin_of(r, index));
    }

    float cos ( float x ) {
        double v = x, r;
        if ( v - v != 0.0 ) return float(NOT_A_NUMBER);
        int index = float_reduce_angle(v, r);
        return float(float_sin_of(r, index + 1));
    }

    float tan ( float x ) {
        double v = x, r;
        if ( v - v != 0.0 ) return float(NOT_A_NUMBER);
        if ( v == 0.0 ) return x;
        int index = float_reduce_angle(v, r);
        return float(float_sin_of(r, index) / float_sin_of(r, index + 1));
    }

    void sincos ( float x, float & s, float & c ) {
        s = sin(x);
        c = cos(x);
    }

    float exp ( float x ) {
        if ( x != x ) return float(NOT_A_NUMBER);
        double v = x > 200.0f ? 200.0 : (x < -200.0f ? -200.0 : double(x));
        return float(float_exp_of(v, 0));
    }

    float exp2 ( float x ) {
        if ( x != x ) return float(NOT_A_NUMBER);
        double v = x > 300.0f ? 300.0 : (x < -300.0f ? -300.0 : double(x));
        double k = ::floor(v + 0.5);
        return float(float_exp_of((v - k) * LN2.hi, int(k)));
    }

    float log ( float x ) {
        double r;
        int k;
        if ( log_is_special(x, r) ) return float(r);
        r = float_log_of(x, k);
        return float(k * LN2.hi + r);
    }

    float log2 ( float x ) {
        double r;
        int k;
        if ( log_is_special(x, r) ) return float(r);
        r = float_log_of(x, k);
        return float(k + r * INV_LN2.hi);
    }

    float pow ( float x, float y ) {
        return float(pow_with(x, y, []( double a, double p ) {
            int k;
            double r = float_log_of(a, k);
            double v = p * (k * LN2.hi + r);
            return float_exp_of(v > 200.0 ? 200.0 : (v < -200.0 ? -200.0 : v), 0);
        }));
    }

    float asin ( float x ) { return float(asin(double(x))); }
    float acos ( float x ) { return float(acos(double(x))); }
    float atan ( float x ) { return float(atan(double(x))); }
    float atan2 ( float y, float x ) { return float(atan2(double(y), double(x))); }
    float expm1 ( float x ) { return float(expm1(double(x))); }
    float log10 ( float x ) { return float(log10(double(x))); }
    float log1p ( float x ) { return float(log1p(double(x))); }
    float sinh ( float x ) { return float(sinh(double(x))); }
    float cosh ( float x ) { return float(cosh(double(x))); }
    float tanh ( float x ) { return float(tanh(double(x))); }
    float asinh ( float x ) { return float(asinh(double(x))); }
    float acosh ( float x ) { return float(acosh(double(x))); }
    float atanh ( float x ) { return float(atanh(double(x))); }
    float cbrt ( float x ) { return float(cbrt(double(x))); }
    float hypot ( float x, float y ) { return float(hypot(double(x), double(y))); }
    float safe_asin ( float x ) { return asin(within_unit(x)); }
    float safe_acos ( float x ) { return acos(within_unit(x)); }

    static inline float sum_of_quarter ( const float * a, int n ) {
        if ( n == 2 ) return a[0] + a[1];
        if ( n == 3 ) return (a[0] + a[1]) + a[2];
        return (a[0] + a[1]) + (a[2] + a[3]);
    }

    float hadd ( const float * a, int n ) {
        float r = sum_of_quarter(a, n);
        for ( int i=4; i<n; i+=4 ) r += sum_of_quarter(a + i, 4);
        return r;
    }

    float hmin ( const float * a, int n ) {
        float r = a[0];
        for ( int i=1; i!=n; ++i ) r = r < a[i] ? r : a[i];
        return r;
    }

    float hmax ( const float * a, int n ) {
        float r = a[0];
        for ( int i=1; i!=n; ++i ) r = r > a[i] ? r : a[i];
        return r;
    }

    float dot ( const float * a, const float * b, int n ) {
        float m[16];
        for ( int i=0; i!=n; ++i ) m[i] = a[i] * b[i];
        return hadd(m, n);
    }

    float distance_sq ( const float * a, const float * b, int n ) {
        float d[16];
        for ( int i=0; i!=n; ++i ) d[i] = a[i] - b[i];
        return dot(d, d, n);
    }

    float square_root ( float x ) { return ::sqrtf(x); }
    float reciprocal ( float x ) { return 1.0f / x; }

    static inline void normalize_above ( float * r, const float * a, int n, float smallest_square ) {
        float square = dot(a, a, n), length = ::sqrtf(square);
        for ( int i=0; i!=n; ++i ) r[i] = square < smallest_square ? 0.0f : a[i] / length;
    }

    void normalize ( float * r, const float * a, int n ) { normalize_above(r, a, n, 4e-19f); }
    void fast_normalize ( float * r, const float * a, int n ) { normalize_above(r, a, n, 0.0f); }

    void reflect ( float * r, const float * v, const float * normal, int n ) {
        float d = dot(v, normal, n);
        for ( int i=0; i!=n; ++i ) {
            float t = d * normal[i];
            r[i] = v[i] - (t + t);
        }
    }

    void refract ( float * r, const float * v, const float * normal, float ratio, int n ) {
        float d = dot(v, normal, n);
        float rest = 1.0f - ratio * ratio * (1.0f - d * d);
        float depth = ::sqrtf(rest);
        for ( int i=0; i!=n; ++i ) {
            r[i] = rest >= 0.0f ? ratio * (v[i] - normal[i] * d) - normal[i] * depth : 0.0f;
        }
    }

    static inline float smooth_curve ( float t ) { return t * t * (-2.0f * t + 3.0f); }

    // include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-twins
    float smoothstep ( float from, float to, float x ) {
        float t = (x - from) / (to - from);
        return smooth_curve(t < 0.0f ? 0.0f : (t > 1.0f ? 1.0f : t));
    }

    float smoothstep_lane ( float from, float to, float x ) {
        float t = (x - from) / (to - from);
        t = t < 1.0f ? t : 1.0f;
        return smooth_curve(t > 0.0f ? t : 0.0f);
    }

    // include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-source-flags
    static inline float rounded_product ( float a, float b ) {
        return v_extract_x(v_mul_x(v_set_x(a), v_set_x(b)));
    }

    float mad ( float a, float b, float c ) { return rounded_product(a, b) + c; }
    double mad ( double a, double b, double c ) { return a * b + c; }
    float lerp ( float a, float b, float t ) { return rounded_product(b - a, t) + a; }
    double lerp ( double a, double b, double t ) { return (b - a) * t + a; }

    vec4f vec_cross ( vec4f a, vec4f b ) {
        lanes<float3> r(a);
        cross(r.f, lanes<float3>(a).f, lanes<float3>(b).f);
        return r.get();
    }

    template <typename VT, int n> static inline const float * floats ( const Matrix<VT,n> & a ) { return &a.m[0].x; }
    template <typename VT, int n> static inline float * floats ( Matrix<VT,n> & a ) { return &a.m[0].x; }

    #define DAS_STRICT_RESULT(TYPE, CALL) TYPE r; CALL; return r

    float4x4 matrix_mul ( const float4x4 & a, const float4x4 & b ) {
        DAS_STRICT_RESULT(float4x4, mul_44_44(floats(r), floats(a), floats(b)));
    }
    float3x4 matrix_mul ( const float3x4 & a, const float3x4 & b ) {
        DAS_STRICT_RESULT(float3x4, mul_43_43(floats(r), floats(a), floats(b)));
    }
    float3x3 matrix_mul ( const float3x3 & a, const float3x3 & b ) {
        DAS_STRICT_RESULT(float3x3, mul_33_33(floats(r), floats(a), floats(b)));
    }
    float4 matrix_mul ( const float4x4 & a, float4 v ) { DAS_STRICT_RESULT(float4, mul_44_4(&r.x, floats(a), &v.x)); }
    float3 matrix_mul ( const float3x4 & a, float3 v ) { DAS_STRICT_RESULT(float3, mul_43_3(&r.x, floats(a), &v.x)); }
    float3 matrix_mul ( const float3x3 & a, float3 v ) { DAS_STRICT_RESULT(float3, mul_33_3(&r.x, floats(a), &v.x)); }
    float3 matrix_rotate ( const float3x4 & a, float3 v ) { DAS_STRICT_RESULT(float3, rotate_43_3(&r.x, floats(a), &v.x)); }
    float matrix_determinant ( const float4x4 & a ) { return determinant_44(floats(a)); }
    float matrix_determinant ( const float3x4 & a ) { return determinant_43(floats(a)); }
    float matrix_determinant ( const float3x3 & a ) { return determinant_33(floats(a)); }
    float4x4 matrix_inverse ( const float4x4 & a ) { DAS_STRICT_RESULT(float4x4, inverse_44(floats(r), floats(a))); }
    float3x4 matrix_inverse ( const float3x4 & a ) { DAS_STRICT_RESULT(float3x4, inverse_43(floats(r), floats(a))); }
    float3x4 matrix_orthonormal_inverse ( const float3x4 & a ) {
        DAS_STRICT_RESULT(float3x4, orthonormal_inverse_43(floats(r), floats(a)));
    }
    float4x4 matrix_persp_forward ( float wk, float hk, float zn, float zf ) {
        DAS_STRICT_RESULT(float4x4, persp_forward_44(floats(r), wk, hk, zn, zf));
    }
    float4x4 matrix_persp_reverse ( float wk, float hk, float zn, float zf ) {
        DAS_STRICT_RESULT(float4x4, persp_reverse_44(floats(r), wk, hk, zn, zf));
    }
    float4x4 matrix_look_at ( float3 eye, float3 at, float3 up ) {
        DAS_STRICT_RESULT(float4x4, look_at_44(floats(r), &eye.x, &at.x, &up.x));
    }
    float4x4 matrix_compose ( float3 pos, float4 rot, float3 scale ) {
        DAS_STRICT_RESULT(float4x4, compose_44(floats(r), &pos.x, &rot.x, &scale.x));
    }
    void matrix_decompose ( const float4x4 & a, float3 & pos, float4 & rot, float3 & scale ) {
        decompose_44(floats(a), &pos.x, &rot.x, &scale.x);
    }

    float4 quat_from_unit_arc ( float3 v0, float3 v1 ) { DAS_STRICT_RESULT(float4, quat_from_unit_arc(&r.x, &v0.x, &v1.x)); }
    float4 quat_from_unit_vec_ang ( float3 v, float ang ) { DAS_STRICT_RESULT(float4, quat_from_unit_vec_ang(&r.x, &v.x, ang)); }
    float4 quat_from_euler ( float x, float y, float z ) { DAS_STRICT_RESULT(float4, quat_from_euler(&r.x, x, y, z)); }
    float4 quat_from_euler ( float3 angles ) { return quat_from_euler(angles.x, angles.y, angles.z); }
    float3 euler_from_quat ( float4 q ) { DAS_STRICT_RESULT(float3, euler_from_quat(&r.x, &q.x)); }
    float4 quat_from_matrix ( const float3x3 & a ) { DAS_STRICT_RESULT(float4, quat_from_33(&r.x, floats(a))); }
    float4 quat_from_matrix ( const float3x4 & a ) { DAS_STRICT_RESULT(float4, quat_from_43(&r.x, floats(a))); }
    float4 quat_from_matrix ( const float4x4 & a ) { DAS_STRICT_RESULT(float4, quat_from_44(&r.x, floats(a))); }
    float4 quat_mul ( float4 a, float4 b ) { DAS_STRICT_RESULT(float4, quat_mul_quat(&r.x, &a.x, &b.x)); }
    float3 quat_mul_vec ( float4 q, float3 v ) { DAS_STRICT_RESULT(float3, quat_mul_vec3(&r.x, &q.x, &v.x)); }
    float4 quat_slerp ( float t, float4 a, float4 b ) { DAS_STRICT_RESULT(float4, quat_slerp_4(&r.x, t, &a.x, &b.x)); }

    #undef DAS_STRICT_RESULT
}}

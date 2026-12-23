#include "daScript/misc/platform.h"

#include "daScript/simulate/runtime_string.h"
#include "daScript/simulate/aot_builtin_string.h"
#include "daScript/simulate/simulate.h"
#include "daScript/simulate/aot.h"
#include "daScript/simulate/debug_print.h"
#include "daScript/simulate/runtime_string_delete.h"
#include "daScript/simulate/simulate_nodes.h"
#include "daScript/simulate/sim_policy.h"
#include "misc/include_fmt.h"
#include "daScript/misc/float2string.h"

namespace das
{

    #if (!defined(DAS_ENABLE_EXCEPTIONS)) || (!DAS_ENABLE_EXCEPTIONS)

    DAS_THREAD_LOCAL(jmp_buf *) g_throwBuf;
    DAS_THREAD_LOCAL(string) g_throwMsg;

    void das_stash_throw(const char * msg) {
        *g_throwMsg = msg ? msg : "";
    }

    void das_throw_stashed() {
        if ( *g_throwBuf ) {
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Walign-mismatch"  // mingw jmp_buf alignment
#endif
            das_longjmp(**g_throwBuf,1);
#if defined(__clang__)
#pragma clang diagnostic pop
#endif
        } else {
            DAS_FATAL_ERROR("unhandled das_throw (no active das_trycatch): %s\n", g_throwMsg->c_str());
        }
    }

    void das_throw(const char * msg) {
        das_stash_throw(msg);
        das_throw_stashed();
    }

#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable:4611)  // setjmp + C++ object destruction
#endif
    void das_trycatch(callable<void()> tryBody, callable<void(const char * msg)> catchBody) {
        // re-entrant: save/restore the outer frame so das_trycatch can nest (e.g. a fmt
        // error raised while already formatting another value) — #2570. prevBuf is set
        // before setjmp and never touched after, so it survives the longjmp.
        jmp_buf * prevBuf = *g_throwBuf;
        jmp_buf ev;
        *g_throwBuf = &ev;
        if ( !das_setjmp(ev) ) {
            tryBody();
            *g_throwBuf = prevBuf;
        } else {
            *g_throwBuf = prevBuf;
            catchBody(g_throwMsg->c_str());
        }
    }
#if defined(_MSC_VER)
#pragma warning(pop)
#endif
    #else

    // DAS_ENABLE_EXCEPTIONS=1: route das_throw through the project's exception class
    // so catch (dasException&) handlers picked up by simulate_exceptions.cpp catch
    // C++-side throws from low-level headers (daslang_hash_map::at, etc.) too.
    void das_throw(const char * msg) {
        throw dasException(msg ? msg : "", LineInfo());
    }
    #endif

    template <typename TT>
    __forceinline fmt::format_to_n_result<char *> format_value ( char * buf, size_t size, const char * ffmt, TT value ) {
        return fmt::format_to_n(buf, size, fmt::runtime(ffmt), value);
    }

#if (defined(__FINITE_MATH_ONLY__) && __FINITE_MATH_ONLY__) || defined(_M_FP_FAST)

    static bool isAlign ( char ch ) { return ch=='<' || ch=='>' || ch=='^'; }

    static size_t utf8Length ( char ch ) {
        auto byte = uint8_t(ch);
        return byte<0xC0 ? 1 : byte<0xE0 ? 2 : byte<0xF0 ? 3 : 4;
    }

    static fmt::format_to_n_result<char *> format_nonfinite ( char * buf, size_t size, const char * ffmt, bool nan, bool negative ) {
        format_value<double>(buf, size, ffmt, 0.0);
        const char * colon = strchr(ffmt, ':');
        const char * spec = colon ? colon + 1 : "}";
        const char * end = spec + strcspn(spec, "}");
        char layout[80] = "{:";
        char * to = layout + 2;
        size_t fill = min(utf8Length(*spec), size_t(end - spec));
        bool aligned = true;
        if ( isAlign(spec[fill]) ) {
            if ( *spec!='0' ) to = copy(spec, spec + fill, to);
            *to++ = spec[fill];
            spec += fill + 1;
        } else if ( isAlign(*spec) ) {
            *to++ = *spec++;
        } else {
            aligned = false;
        }
        char text[5];
        char * name = text;
        if ( negative ) *name++ = '-';
        else if ( *spec=='+' || *spec==' ' ) *name++ = *spec;
        if ( *spec=='+' || *spec=='-' || *spec==' ' ) ++spec;
        if ( *spec=='#' ) ++spec;
        if ( *spec=='0' ) {
            if ( !aligned ) *to++ = '>';
            ++spec;
        }
        while ( *spec>='0' && *spec<='9' ) *to++ = *spec++;
        *to++ = '}'; *to = 0;
        bool upper = end>spec && strchr("AEFG", end[-1]);
        strcpy(name, nan ? (upper ? "NAN" : "nan") : (upper ? "INF" : "inf"));
        return fmt::format_to_n(buf, size, fmt::runtime(layout), (const char *) text);
    }

    __forceinline fmt::format_to_n_result<char *> format_value ( char * buf, size_t size, const char * ffmt, float value ) {
        volatile float laundered = value;
        if ( !fisfinite(value) ) return format_nonfinite(buf, size, ffmt, fisnan(value), wide_bits<int32_t,float>(laundered)<0);
        return format_value<float>(buf, size, ffmt, value);
    }

    __forceinline fmt::format_to_n_result<char *> format_value ( char * buf, size_t size, const char * ffmt, double value ) {
        volatile double laundered = value;
        if ( !disfinite(value) ) return format_nonfinite(buf, size, ffmt, disnan(value), wide_bits<int64_t,double>(laundered)<0);
        return format_value<double>(buf, size, ffmt, value);
    }

#endif

    template <typename TT>
    __forceinline StringBuilderWriter & fmt_and_write_T ( StringBuilderWriter & writer, const char * fmt, TT value, Context * context, LineInfoArg * at ) {
        char ffmt[64] = "{";
        char buf[256];
        char * head = ffmt + 1;
        if ( fmt ) {
            char * tail = ffmt + 61;
            while ( head<tail && *fmt ) *head++ = *fmt++;
        }
        *head++ = '}'; *head = 0;
#if DAS_ENABLE_EXCEPTIONS
        try {
            auto result = format_value(buf, sizeof(buf)-1, ffmt, value);
            auto len = result.size < sizeof(buf) ? result.size : sizeof(buf)-1;
            buf[len] = 0;
            writer.writeStr(buf, len);
            if ( result.size >= sizeof(buf) ) {
                context->throw_error_at(at, "fmt overflow, output truncated to %d characters", int(sizeof(buf)-1));
            }
        } catch ( const std::exception & e ) {
            context->throw_error_at(at, "fmt error: %s", e.what());
        }
#else
        das_trycatch([&]{
            auto result = format_value(buf, sizeof(buf)-1, ffmt, value);
            auto len = result.size < sizeof(buf) ? result.size : sizeof(buf)-1;
            buf[len] = 0;
            writer.writeStr(buf, len);
            if ( result.size >= sizeof(buf) ) {
                context->throw_error_at(at, "fmt overflow, output truncated to %d characters", int(sizeof(buf)-1));
            }
        },[&](const char * e){
            context->throw_error_at(at, "fmt error: %s", e);
        });
#endif
        return writer;
    }

    StringBuilderWriter & fmt_and_write_i8 ( StringBuilderWriter & writer, const char * fmt, int8_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_u8 ( StringBuilderWriter & writer, const char * fmt, uint8_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_i16 ( StringBuilderWriter & writer, const char * fmt, int16_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_u16 ( StringBuilderWriter & writer, const char * fmt, uint16_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_i32 ( StringBuilderWriter & writer, const char * fmt, int32_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_u32 ( StringBuilderWriter & writer, const char * fmt, uint32_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_i64 ( StringBuilderWriter & writer, const char * fmt, int64_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_u64 ( StringBuilderWriter & writer, const char * fmt, uint64_t value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_f ( StringBuilderWriter & writer, const char * fmt, float value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }
    StringBuilderWriter & fmt_and_write_d ( StringBuilderWriter & writer, const char * fmt, double value, Context * context, LineInfoArg * at ) {
        return fmt_and_write_T(writer, fmt, value, context, at);
    }

    template <typename TT>
    __forceinline char * fmt_T ( const char * fmt, TT value, Context * context, LineInfoArg * at ) {
        char ffmt[64] = "{";
        char buf[256];
        char * head = ffmt + 1;
        if ( fmt ) {
            char * tail = ffmt + 61;
            while ( head<tail && *fmt ) *head++ = *fmt++;
        }
        *head++ = '}'; *head = 0;
#if DAS_ENABLE_EXCEPTIONS
        try {
            auto result = format_value(buf, sizeof(buf)-1, ffmt, value);
            auto len = result.size < sizeof(buf) ? result.size : sizeof(buf)-1;
            buf[len] = 0;
            if ( result.size >= sizeof(buf) ) {
                context->throw_error_at(at, "fmt overflow, output truncated to %d characters", int(sizeof(buf)-1));
            }
            return context->allocateMaybeTempString(buf, uint32_t(len), at);
        } catch (const std::exception & e) {
            context->throw_error_at(at, "fmt error: %s", e.what());
            return nullptr;
        }
#else
    char * return_value = nullptr;
    das_trycatch([&]{
        auto result = format_value(buf, sizeof(buf)-1, ffmt, value);
        auto len = result.size < sizeof(buf) ? result.size : sizeof(buf)-1;
        buf[len] = 0;
        if ( result.size >= sizeof(buf) ) {
            context->throw_error_at(at, "fmt overflow, output truncated to %d characters", int(sizeof(buf)-1));
        }
        return_value = context->allocateMaybeTempString(buf, uint32_t(len), at);
    },[&](const char * e){
        context->throw_error_at(at, "fmt error: %s", e);
    });
    return return_value;
#endif
    }

    char * fmt_i8 ( const char * fmt, int8_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_u8 ( const char * fmt, uint8_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_i16 ( const char * fmt, int16_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_u16 ( const char * fmt, uint16_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_i32 ( const char * fmt, int32_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_u32 ( const char * fmt, uint32_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_i64 ( const char * fmt, int64_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_u64 ( const char * fmt, uint64_t value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_f ( const char * fmt, float value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }
    char * fmt_d ( const char * fmt, double value, Context * context, LineInfoArg * at ) {
        return fmt_T(fmt, value, context, at);
    }

    template <typename TT>
    __forceinline char * print_int_T ( char * buffer, TT x, bool hex ) {
        if ( hex ) {
            return fmt::format_to(buffer,FMT_STRING("{:#x}"),x);
        } else {
            return fmt::format_to(buffer,FMT_STRING("{}"),x);
        }
    }

    enum { DAS_INT2S_BUFFER_SIZE = 32 };

    template <int bufferSize, typename Print>
    __forceinline char * das_lexical_cast_print_T ( Print && print, Context * __context__, LineInfoArg * at ) {
        constexpr bool inPlace = bufferSize<=DAS_TEMP_STRING_BUFFER_SIZE;
        if constexpr ( inPlace ) {
            if ( char * temp = __context__->takeTempStringBuffer() ) {
                *print(temp) = 0;
                return temp;
            }
        }
        char buffer[bufferSize];
        char * result = print(buffer);
        *result = 0;
        auto length = uint32_t(result-buffer);
        if constexpr ( inPlace ) {
            return __context__->allocateString(buffer,length,at);
        } else {
            return __context__->allocateMaybeTempString(buffer,length,at);
        }
    }

    template <typename TT>
    __forceinline char * das_lexical_cast_int_T ( TT x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_print_T<DAS_INT2S_BUFFER_SIZE>([&]( char * buffer ) {
            return print_int_T(buffer, x, hex);
        }, __context__, at);
    }

    char * das_lexical_cast_int_i8 ( int8_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_u8 ( uint8_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_i16 ( int16_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_u16 ( uint16_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_i32 ( int32_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_u32 ( uint32_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_i64 ( int64_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }
    char * das_lexical_cast_int_u64 ( uint64_t x, bool hex, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_int_T(x, hex, __context__, at);
    }

    char * das_lexical_cast_fp_f ( float x, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_print_T<DAS_F2S_BUFFER_SIZE>([&]( char * buffer ) {
            return float2string(buffer, x);
        }, __context__, at);
    }
    char * das_lexical_cast_fp_d ( double x, Context * __context__, LineInfoArg * at ) {
        return das_lexical_cast_print_T<DAS_F2S_BUFFER_SIZE>([&]( char * buffer ) {
            return double2string(buffer, x);
        }, __context__, at);
    }

    // temp-string reclaim wrapper: the compiler inserts this around a [temp_string_result] call
    // whose result dies in the consuming call - the fresh string rides the 1-slot dispose queue
    char * das_temp_string_result ( char * str, Context * __context__, LineInfoArg * at ) {
        __context__->freeTempString(str, at);
        return str;
    }

    char * das_temp_string_buffered ( char * str, Context * __context__, LineInfoArg * at ) {
        return __context__->finishTempString(str, at);
    }

    // string operations

    vec4f SimPolicy_String::Add ( vec4f a, vec4f b, Context & context, LineInfo * at ) {
        const char *  sA = to_rts(a);
        auto la = stringLength(context, sA);
        const char *  sB = to_rts(b);
        auto lb = stringLength(context, sB);
        uint32_t commonLength = la + lb;
        if ( !commonLength ) {
            return v_zero();
        } else if ( char * sAB = (char * ) context.allocateString(nullptr, commonLength, at) ) {
            memcpy ( sAB, sA, la );
            memcpy ( sAB+la, sB, lb+1 );
            context.stringHeap->recognize(sAB);
            return cast<char *>::from(sAB);
        } else {
            context.throw_out_of_memory(true, commonLength, at);
            return v_zero();
        }
    }

    void SimPolicy_String::SetAdd ( char * a, vec4f b, Context & context, LineInfo * at ) {
        char ** pA = (char **)a;
        const char *  sA = *pA ? *pA : rts_null;
        auto la = stringLength(context, sA);
        const char *  sB = to_rts(b);
        auto lb = stringLength(context, sB);
        uint32_t commonLength = la + lb;
        if ( !commonLength ) {
            // *pA = nullptr; is unnecessary, because its already nullptr
            return;
        } else if ( char * sAB = (char * ) context.allocateString(nullptr, commonLength, at) ) {
            memcpy ( sAB, sA, la );
            memcpy ( sAB+la, sB, lb+1 );
            *pA = sAB;
            context.stringHeap->recognize(sAB);
        } else {
            context.throw_out_of_memory(true, commonLength, at);
        }
    }

    // helper functions

    DAS_API const char * rts_null = "";

    static int hexChar ( char ch ) {
        if ( ch>='a' && ch<='f' ) {
            return ch - 'a' + 10;
        } else if ( ch>='A' && ch<='F' ) {
            return ch - 'A' + 10;
        } else if ( ch>='0' && ch<='9' ) {
            return ch - '0';
        } else {
            return -1;
        }
    }


    static bool encodeUtf8Char(uint32_t ch, char * result) {

      if (ch <= 0x7F) {
          result[0] = char(ch);
          result[1] = 0;
          return true;
      }

      if (ch <= 0x7FF) {
          result[0] = char((ch >> 6) | 0xC0);
          result[1] = char((ch & 0x3F) | 0x80);
          result[2] = 0;
          return true;
      }

      if (ch <= 0xFFFF) {
          result[0] = char((ch >> 12) | 0xE0);
          result[1] = char(((ch >> 6) & 0x3F) | 0x80);
          result[2] = char(((ch >> 0) & 0x3F) | 0x80);
          result[3] = 0;
          return true;
      }

      if (ch <= 0x1FFFFF) {
          result[0] = char((ch >> 18) | 0xF0);
          result[1] = char(((ch >> 12) & 0x3F) | 0x80);
          result[2] = char(((ch >>  6) & 0x3F) | 0x80);
          result[3] = char(((ch >>  0) & 0x3F) | 0x80);
          result[4] = 0;
          return true;
      }

      if (ch <= 0x3FFFFFF) {
          result[0] = char((ch >> 24) | 0xF8);
          result[1] = char(((ch >> 18) & 0x3F) | 0x80);
          result[2] = char(((ch >> 12) & 0x3F) | 0x80);
          result[3] = char(((ch >>  6) & 0x3F) | 0x80);
          result[4] = char(((ch >>  0) & 0x3F) | 0x80);
          result[5] = 0;
          return true;
      }

      if (ch <= 0x7FFFFFFF) {
          result[0] = char((ch >> 30) | 0xFC);
          result[1] = char(((ch >> 24) & 0x3F) | 0x80);
          result[2] = char(((ch >> 18) & 0x3F) | 0x80);
          result[3] = char(((ch >> 12) & 0x3F) | 0x80);
          result[4] = char(((ch >>  6) & 0x3F) | 0x80);
          result[5] = char(((ch >>  0) & 0x3F) | 0x80);
          result[6] = 0;
          return true;
      }

      result[0] = '?';
      result[1] = 0;

      return false;
    }

    static int octalEscapeLength ( const char * digits ) {
        int limit = digits[0]<='3' ? 3 : 2;
        int length = 0;
        while ( length<limit && digits[length]>='0' && digits[length]<='7' ) length ++;
        return length;
    }

    CharacterEscape decodeCharacterEscape ( const char * backslash ) {
        char kind = backslash[1];
        switch ( kind ) {
            case 'a':   return { '\a', 2 };
            case 'b':   return { '\b', 2 };
            case 'f':   return { '\f', 2 };
            case 'n':   return { '\n', 2 };
            case 'r':   return { '\r', 2 };
            case 't':   return { '\t', 2 };
            case 'v':   return { '\v', 2 };
            case '\\': case '\'': case '"': case '?':
                        return { kind, 2 };
            case 'x': {
                    int32_t value = 0, i = 2;
                    for ( ; i!=4 && hexChar(backslash[i])>=0; ++i ) value = value * 16 + hexChar(backslash[i]);
                    return i==2 ? CharacterEscape{ 0, 0 } : CharacterEscape{ value, i };
                }
            default:
                if ( kind>='0' && kind<='7' ) {
                    int32_t value = 0, n = octalEscapeLength(backslash + 1);
                    for ( int i=0; i!=n; ++i ) value = value * 8 + (backslash[1 + i] - '0');
                    return { value, n + 1 };
                }
                return { 0, 0 };
        }
    }

    string unescapeString ( const string & input, bool * error, bool das_escape ) {
        if ( error ) *error = false;
        const char* str = input.c_str();
        const char* strEnd = str + input.length();
        string result;
        result.reserve(input.size());
        for( ; str < strEnd; ++str ) {
            if ( *str=='\\' ) {
                if ( das_escape ) {
                    auto esc = decodeCharacterEscape(str);
                    if ( esc.length ) {
                        result += char(esc.value);
                        str += esc.length - 1;
                        continue;
                    }
                }
                ++str;
                if ( str == strEnd ) {
                    if ( error ) *error = true;
                    return result; // invalid escape sequence
                }
                switch ( *str ) {
                    case '"':
                    case '/':
                    case '\\':  result += *str;    break;
                    case 'b':   result += '\b';    break;
                    case 'f':   result += '\f';    break;
                    case 'n':   result += '\n';    break;
                    case 'r':   result += '\r';    break;
                    case 't':   result += '\t';    break;
                    case 'v':   result += '\v';    break;
                    case '\n':  break;  // skip LF
                    case '{':   result += '{';    break;
                    case '}':   result += '}';    break;
                    case '\r':  if ( str+1!=strEnd && str[1]=='\n' ) str++; break;  // skip CR LF or just CR
                    case 'x':
                    case 'u':
                    case 'U': {
                            int symbols = (*str == 'x') ? 2 : (*str == 'u') ? 4 : 8;
                            uint32_t charCode = 0;
                            int x = 0;
                            str++;
                            for (; x < symbols && str != strEnd; x++, str++) {
                                int h = hexChar(*str);
                                if (h < 0)
                                    break;
                                charCode = charCode * 16 + h;
                            }
                            str--;

                            if (symbols == 2) { // \xNN
                                if (!x) {
                                    if (error) *error = true;
                                }
                                else
                                    result += char(charCode);
                            }
                            else if (x != symbols) { // \u \U requires exactly 4 or 8 hex symbols
                                if (error) *error = true;
                            }
                            else {
                                char buf[8];
                                if (!encodeUtf8Char(charCode, buf) && error)
                                    *error = true;
                                if ( charCode == 0 ) result += char(0);
                                else result += buf;
                            }
                        }
                        break;
                    default:    result += *str; if ( error ) *error = true; break;  // invalid escape character
                }
            } else
                result += *str;
        }
        return result;
    }

    static string getFewLines ( const char* st, uint32_t stlen, int COL, int LCOL, int TAB ) {
        TextWriter text;
        int col=0;
        auto it = st;
        auto itend = st + stlen;
        auto beginOfLine = it;
        for (;;) {
            if (it == itend || *it == 0)
            {
                text << "\n";
                break;
            }
            auto CH = *it++;
            if ( CH=='\t' ) {
                int tcol = (col + TAB) & ~(TAB-1);
                while ( col < tcol ) {
                    text << " ";
                    col ++;
                }
                continue;
            } else if ( CH=='\n' ) {
                text << "\n";
                break;
            } else {
                text << CH;
            }
            col ++;
        }
        it = beginOfLine;
        col = 0;
        const char * tail = it + COL;
        while ( it!=tail && it!=itend && *it ) {
            auto CH = *it++;
            if ( CH=='\t' ) {
                int tcol = (col + TAB) & ~(TAB-1);
                while ( col < tcol ) {
                    text << " ";
                    col ++;
                }
                continue;
            } else if ( CH=='\n' ) {
                break;
            } else {
                text << " ";
            }
            col ++;
        }
        text << string(das::max(LCOL-COL,1),'^') << "\n";
        return text.str();
    }

    string to_cpp_double ( double val ) {
        if ( !disfinite(val) ) {
            char buf[64];
            auto result = fmt::format_to(buf, FMT_STRING("wide_bits<double>(UINT64_C(0x{:016x}))"), wide_bits<uint64_t>(val));
            *result = 0;
            return buf;
        }
        else if ( val==DBL_MIN ) return "DBL_MIN";
        else if ( val==-DBL_MIN ) return "(-DBL_MIN)";
        else if ( val==DBL_MAX ) return "DBL_MAX";
        else if ( val==-DBL_MAX ) return "(-DBL_MAX)";
        else {
            char buf[256];
            auto result = fmt::format_to(buf, FMT_STRING("{:.17e}"), val);
            *result = 0;
            return buf;
        }
    }

    int32_t levenshtein_distance ( const char * s1, const char * s2 ) {
        int len1 = int(strlen(s1));
        int len2 = int(strlen(s2));
        if ( len1==0 ) return len2;
        if ( len2==0 ) return len1;
        int * v0 = (int *) alloca(sizeof(int)*(len2+1));
        int * v1 = (int *) alloca(sizeof(int)*(len2+1));
        for ( int i=0; i<=len2; ++i ) v0[i] = i;
        for ( int i=0; i<len1; ++i ) {
            v1[0] = i+1;
            for ( int j=0; j<len2; ++j ) {
                int cost = s1[i]==s2[j] ? 0 : 1;
                v1[j+1] = min(v1[j]+1, min(v0[j+1]+1, v0[j]+cost));
            }
            for ( int j=0; j<=len2; ++j ) v0[j] = v1[j];
        }
        return v1[len2];
    }

    string to_cpp_float ( float val ) {
        if ( !fisfinite(val) ) {
            char buf[64];
            auto result = fmt::format_to(buf, FMT_STRING("wide_bits<float>(0x{:08x}u)"), wide_bits<uint32_t>(val));
            *result = 0;
            return buf;
        }
        else if ( val==FLT_MIN ) return "FLT_MIN";
        else if ( val==-FLT_MIN ) return "(-FLT_MIN)";
        else if ( val==FLT_MAX ) return "FLT_MAX";
        else if ( val==-FLT_MAX ) return "(-FLT_MAX)";
        else {
            char buf[256];
            // {:e} defaults to %e semantics (6 digits after decimal = 7 sig figs
            // total), which is below FLT_DECIMAL_DIG=9 — the minimum precision
            // C++ guarantees for an exact float→text→float roundtrip. Without
            // 9 sig figs the AOT-emitted literal can parse back to a float that
            // differs from the value the interpreter/JIT computes at runtime,
            // shifting boundary cases by 1 ULP. Surfaced as a tests/language/
            // random_numbers.das failure on the mingw AOT worker: emitting
            // 1.0f/32767.0f as "3.051851e-05f" reparses slightly high, so
            // 32767.0f * F rounds to exactly 1.0f and the test's f < 1.0
            // assertion flips. {:.8e} gives 9 sig figs, matching to_cpp_double's
            // {:.17e} (= DBL_DECIMAL_DIG=17).
            auto result = fmt::format_to(buf, FMT_STRING("{:.8e}f"), val);
            *result = 0;
            return buf;
        }
    }

    static string formatError ( const char * line, uint32_t lineLen, const char * fileName,
        int row, int col, int lcol, int tabSize, const string & message,
        const string & extra, const string & fixme, CompilationError erc ) {
        TextWriter ssw;
        if (erc != CompilationError::unspecified)
            ssw << "error[" << int(erc) << "]: ";
        else
            ssw << "error: ";
        if ( row ) {
            auto text = line ? getFewLines(line, lineLen, col, lcol, tabSize) : "";
            ssw << message << "\n" << fileName << ":" << row << ":" << col << "\n" << text;
        } else {
            ssw << message << "\n";
        }
        if (!extra.empty()) ssw << extra << "\n";
        if (!fixme.empty()) ssw << "\t" << fixme << "\n";
        return ssw.str();
    }

    string reportError(const struct LineInfo & at, const string & message,
        const string & extra, const string & fixme, CompilationError erc) {
        const char * line = nullptr;
        uint32_t lineLen = 0;
        if ( at.fileInfo ) at.fileInfo->getLine(at.line, line, lineLen);
        return formatError(
                line, lineLen,
                at.fileInfo ? at.fileInfo->name.c_str() : nullptr,
                at.line, at.column, at.last_column,
                at.fileInfo ? at.fileInfo->tabSize : 4,
                message, extra, fixme, erc );
    }

    string reportError ( const char * st, uint32_t stlen, const char * fileName,
        int row, int col, int, int lcol, int tabSize, const string & message,
        const string & extra, const string & fixme, CompilationError erc ) {
        const char * line = nullptr;
        if ( st ) {
            auto it = st;
            auto itend = st + stlen;
            int r = 1;
            while ( r<row && it!=itend && *it ) {
                if ( *it++=='\n' ) r++;
            }
            if ( r==row ) line = it;
        }
        return formatError(line, line ? uint32_t(st + stlen - line) : 0, fileName, row, col, lcol, tabSize, message, extra, fixme, erc);
    }

    // string iteration

    bool StringIterator::first ( Context &, char * _value )  {
        if ( str==nullptr || *str==0 ) return false;
        int32_t * value = (int32_t *) _value;
        *value = uint8_t(*str++);
        return true;
    }

    bool StringIterator::next  ( Context &, char * _value )  {
        int32_t * value = (int32_t *) _value;
        *value = uint8_t(*str++);
        return *value != 0;
    }

    void StringIterator::close ( Context & context, char * _value )  {
        if ( _value ) {
            int32_t * value = (int32_t *) _value;
            *value = 0;
        }
        context.freeIterator((char *)this, debugInfo);
    }

}

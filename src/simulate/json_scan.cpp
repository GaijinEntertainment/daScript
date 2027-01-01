#include "daScript/misc/platform.h"

#include "daScript/simulate/debug_print.h"
#include "daScript/simulate/debug_info.h"
#include "daScript/simulate/aot_builtin.h"
#include "daScript/simulate/aot_builtin_string.h"
#include "daScript/misc/arraytype.h"
#include "daScript/simulate/runtime_table.h"

namespace das {

    // ---- TypeInfo-driven single-pass JSON scanner ----
    // No intermediate DOM. The JSON cursor and TypeInfo drive parsing together.
    // At each point we know what type we expect, parse the JSON token directly
    // into the target memory, and advance the cursor.

    struct JsonScanner {
        const char * cur;
        const char * end;
        Context & ctx;
        LineInfo * at;

        JsonScanner(const char * str, uint32_t len, Context & _ctx, LineInfo * _at)
            : cur(str), end(str + len), ctx(_ctx), at(_at) {}

        // ---- whitespace & helpers ----

        void skipWS() {
            while (cur < end && (*cur == ' ' || *cur == '\t' || *cur == '\n' || *cur == '\r'))
                cur++;
        }

        bool expect(char ch) {
            skipWS();
            if (cur < end && *cur == ch) { cur++; return true; }
            return false;
        }

        char peek() {
            skipWS();
            return cur < end ? *cur : 0;
        }

        // ---- skip any JSON value (for unknown keys) ----

        bool skipValue() {
            skipWS();
            if (cur >= end) return false;
            char ch = *cur;
            if (ch == '"') return skipString();
            if (ch == '{') return skipObject();
            if (ch == '[') return skipArray();
            if (ch == 't') { if (end - cur >= 4 && memcmp(cur,"true",4)==0) { cur+=4; return true; } return false; }
            if (ch == 'f') { if (end - cur >= 5 && memcmp(cur,"false",5)==0) { cur+=5; return true; } return false; }
            if (ch == 'n') { if (end - cur >= 4 && memcmp(cur,"null",4)==0) { cur+=4; return true; } return false; }
            if (ch == 'N') { if (end - cur >= 3 && memcmp(cur,"NaN",3)==0) { cur+=3; return true; } return false; }
            if (ch == 'I') { if (end - cur >= 8 && memcmp(cur,"Infinity",8)==0) { cur+=8; return true; } return false; }
            if (ch == '-' && end - cur >= 9 && memcmp(cur,"-Infinity",9)==0) { cur+=9; return true; }
            if (ch == '-' || (ch >= '0' && ch <= '9')) return skipNumber();
            return false;
        }

        bool skipString() {
            if (cur >= end || *cur != '"') return false;
            cur++;
            while (cur < end) {
                char ch = *cur++;
                if (ch == '"') return true;
                if (ch == '\\') { if (cur >= end) return false; cur++; }
            }
            return false;
        }

        bool skipNumber() {
            if (cur < end && *cur == '-') cur++;
            if (cur >= end || (*cur < '0' || *cur > '9')) return false;
            while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            if (cur < end && *cur == '.') {
                cur++;
                while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            }
            if (cur < end && (*cur == 'e' || *cur == 'E')) {
                cur++;
                if (cur < end && (*cur == '+' || *cur == '-')) cur++;
                while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            }
            return true;
        }

        bool skipArray() {
            if (!expect('[')) return false;
            if (peek() == ']') { cur++; return true; }
            while (true) {
                if (!skipValue()) return false;
                skipWS();
                if (cur >= end) return false;
                if (*cur == ']') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        bool skipObject() {
            if (!expect('{')) return false;
            if (peek() == '}') { cur++; return true; }
            while (true) {
                skipWS();
                if (!skipString()) return false;
                if (!expect(':')) return false;
                if (!skipValue()) return false;
                skipWS();
                if (cur >= end) return false;
                if (*cur == '}') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- parse JSON string into std::string ----

        bool readString(string & out) {
            skipWS();
            if (cur >= end || *cur != '"') return false;
            cur++;
            out.clear();
            while (cur < end) {
                char ch = *cur++;
                if (ch == '"') return true;
                if (ch == '\\') {
                    if (cur >= end) return false;
                    ch = *cur++;
                    switch (ch) {
                        case '"':  out += '"'; break;
                        case '\\': out += '\\'; break;
                        case '/':  out += '/'; break;
                        case 'b':  out += '\b'; break;
                        case 'f':  out += '\f'; break;
                        case 'n':  out += '\n'; break;
                        case 'r':  out += '\r'; break;
                        case 't':  out += '\t'; break;
                        case 'u': {
                            uint32_t cp = 0;
                            for (int i = 0; i < 4; i++) {
                                if (cur >= end) return false;
                                cp <<= 4;
                                ch = *cur++;
                                if (ch >= '0' && ch <= '9') cp |= uint32_t(ch - '0');
                                else if (ch >= 'a' && ch <= 'f') cp |= uint32_t(ch - 'a' + 10);
                                else if (ch >= 'A' && ch <= 'F') cp |= uint32_t(ch - 'A' + 10);
                                else return false;
                            }
                            if (cp >= 0xD800 && cp <= 0xDBFF) {
                                if (cur + 1 < end && cur[0] == '\\' && cur[1] == 'u') {
                                    cur += 2;
                                    uint32_t lo = 0;
                                    for (int i = 0; i < 4; i++) {
                                        if (cur >= end) return false;
                                        lo <<= 4;
                                        ch = *cur++;
                                        if (ch >= '0' && ch <= '9') lo |= uint32_t(ch - '0');
                                        else if (ch >= 'a' && ch <= 'f') lo |= uint32_t(ch - 'a' + 10);
                                        else if (ch >= 'A' && ch <= 'F') lo |= uint32_t(ch - 'A' + 10);
                                        else return false;
                                    }
                                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                                }
                            }
                            if (cp < 0x80) {
                                out += char(cp);
                            } else if (cp < 0x800) {
                                out += char(0xC0 | (cp >> 6));
                                out += char(0x80 | (cp & 0x3F));
                            } else if (cp < 0x10000) {
                                out += char(0xE0 | (cp >> 12));
                                out += char(0x80 | ((cp >> 6) & 0x3F));
                                out += char(0x80 | (cp & 0x3F));
                            } else {
                                out += char(0xF0 | (cp >> 18));
                                out += char(0x80 | ((cp >> 12) & 0x3F));
                                out += char(0x80 | ((cp >> 6) & 0x3F));
                                out += char(0x80 | (cp & 0x3F));
                            }
                            break;
                        }
                        default: return false;
                    }
                } else {
                    out += ch;
                }
            }
            return false;
        }

        // ---- parse number directly to int64 or double ----

        bool readInt64(int64_t & out, bool isUnsigned = false) {
            skipWS();
            if (cur >= end) return false;
            const char * start = cur;
            if (*cur == '-') cur++;
            if (cur >= end || *cur < '0' || *cur > '9') { cur = start; return false; }
            while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            // if there's a dot or exponent, it's a float — parse as double and convert
            if (cur < end && (*cur == '.' || *cur == 'e' || *cur == 'E')) {
                double d;
                cur = start;
                if (!readDouble(d)) return false;
                const bool asUnsigned = isUnsigned && d >= 0;
                const bool fits = asUnsigned ? d < 18446744073709551616.0
                    : d >= -9223372036854775808.0 && d < 9223372036854775808.0;
                if ( !fits ) {
                    cur = start;
                    return false;
                }
                out = asUnsigned ? int64_t(uint64_t(d)) : int64_t(d);
                return true;
            }
            string numStr(start, cur);
            ConversionResult conversion;
            int32_t consumed;
            out = isUnsigned && *start != '-'
                ? int64_t(convert_from_string_uint64(numStr.c_str(), conversion, consumed, false))
                : convert_from_string_int64(numStr.c_str(), conversion, consumed, false);
            if ( conversion != ConversionResult::ok ) {
                cur = start;
                return false;
            }
            return true;
        }

        bool readDouble(double & out) {
            skipWS();
            if (cur >= end) return false;
            const char * start = cur;
            bool neg = *cur == '-';
            if (neg) cur++;
            if (end - cur >= 8 && memcmp(cur, "Infinity", 8) == 0) {
                cur += 8;
                out = wide_bits<double>(neg ? UINT64_C(0xFFF0000000000000) : UINT64_C(0x7FF0000000000000));
                return true;
            }
            if (!neg && end - cur >= 3 && memcmp(cur, "NaN", 3) == 0) {
                cur += 3;
                out = wide_bits<double>(UINT64_C(0x7FF8000000000000));
                return true;
            }
            if (cur >= end || *cur < '0' || *cur > '9') { cur = start; return false; }
            while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            if (cur < end && *cur == '.') {
                cur++;
                while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            }
            if (cur < end && (*cur == 'e' || *cur == 'E')) {
                cur++;
                if (cur < end && (*cur == '+' || *cur == '-')) cur++;
                while (cur < end && *cur >= '0' && *cur <= '9') cur++;
            }
            string numStr(start, cur);
            out = atof(numStr.c_str());
            return true;
        }

        bool readBool(bool & out) {
            skipWS();
            if (end - cur >= 4 && memcmp(cur, "true", 4) == 0) {
                cur += 4; out = true; return true;
            }
            if (end - cur >= 5 && memcmp(cur, "false", 5) == 0) {
                cur += 5; out = false; return true;
            }
            return false;
        }

        bool isNull() {
            skipWS();
            if (end - cur >= 4 && memcmp(cur, "null", 4) == 0) {
                cur += 4; return true;
            }
            return false;
        }

        // ---- get effective field name (handle @rename) ----

        static string getFieldName(VarInfo * vi) {
            string name = vi->name ? vi->name : "";
            for (uint32_t ai = 0, ais = vi->annotation_argument_count; ai != ais; ++ai) {
                const auto & arg = vi->annotation_arguments[ai];
                if (strcmp(arg.name, "rename") == 0) {
                    if (arg.type == Type::tString) {
                        name = arg.sValue;
                    } else if (arg.type == Type::tBool && !name.empty() && name[0] == '_') {
                        // @rename _field — strip leading underscore
                        name = name.substr(1);
                    }
                    break;
                }
            }
            return name;
        }

        // ---- find field by JSON key ----

        static VarInfo * findField(StructInfo * si, const string & key) {
            for (uint32_t f = 0; f < si->count; f++) {
                VarInfo * vi = si->fields[f];
                string fname = getFieldName(vi);
                if (fname == key) return vi;
            }
            return nullptr;
        }

        SimFunction * initOf(TypeInfo * ti) {
            return ti->type == Type::tStructure && ti->structType ? ctx.fnByMangledName(ti->structType->init_mnh) : nullptr;
        }

        bool needsConstruct(TypeInfo * ti) {
            if (initOf(ti)) return true;
            if (ti->type == Type::tVariant) return needsConstruct(ti->argTypes[0]);
            if (ti->type == Type::tTuple) {
                for (uint32_t i = 0; i < ti->argCount; i++) {
                    if (needsConstruct(ti->argTypes[i])) return true;
                }
            }
            return false;
        }

        void construct(char * dst, TypeInfo * ti, SimFunction * init) {
            if (!init && ti->type != Type::tVariant && ti->type != Type::tTuple) return;
            int size = getTypeSize(ti);
            int stride = getTypeBaseSize(ti);
            for (int ofs = 0; ofs < size; ofs += stride) {
                if (init) ctx.callWithCopyOnReturn(init, nullptr, dst + ofs, at);
                else if (ti->type == Type::tVariant) construct(dst + ofs + getVariantFieldOffset(ti, 0), ti->argTypes[0], initOf(ti->argTypes[0]));
                else for (uint32_t i = 0; i < ti->argCount; i++) construct(dst + ofs + getTupleFieldOffset(ti, i), ti->argTypes[i], initOf(ti->argTypes[i]));
            }
        }

        // ---- main: scan JSON value guided by TypeInfo ----

        bool scanValue(char * dst, TypeInfo * ti) {
            // null is valid for any type — leave default
            if (isNull()) return true;
            // handle fixed-size arrays (dim > 0)
            if (ti->dimSize > 0) {
                return scanFixedArray(dst, ti);
            }
            switch (ti->type) {
                case Type::tBool: {
                    bool v;
                    if (!readBool(v)) return false;
                    *(bool*)dst = v;
                    return true;
                }
                case Type::tInt8: case Type::tUInt8:
                case Type::tInt16: case Type::tUInt16:
                case Type::tInt: case Type::tUInt:
                case Type::tInt64: case Type::tUInt64: {
                    int64_t v;
                    if (!readInt64(v, ti->type == Type::tUInt64)) return false;
                    switch (ti->type) {
                        case Type::tInt8:   *(int8_t*)dst = int8_t(v); break;
                        case Type::tUInt8:  *(uint8_t*)dst = uint8_t(v); break;
                        case Type::tInt16:  *(int16_t*)dst = int16_t(v); break;
                        case Type::tUInt16: *(uint16_t*)dst = uint16_t(v); break;
                        case Type::tInt:    *(int32_t*)dst = int32_t(v); break;
                        case Type::tUInt:   *(uint32_t*)dst = uint32_t(v); break;
                        case Type::tInt64:  *(int64_t*)dst = v; break;
                        case Type::tUInt64: *(uint64_t*)dst = uint64_t(v); break;
                        default: break;
                    }
                    return true;
                }
                case Type::tFloat: {
                    double v;
                    if (!readDouble(v)) return false;
                    *(float*)dst = float(v);
                    return true;
                }
                case Type::tDouble: {
                    double v;
                    if (!readDouble(v)) return false;
                    *(double*)dst = v;
                    return true;
                }
                case Type::tString: {
                    string v;
                    if (!readString(v)) return false;
                    *(char**)dst = ctx.allocateString(v, at);
                    return true;
                }
                case Type::tStructure:
                    return ti->structType ? scanStruct(dst, ti->structType) : false;
                case Type::tPointer:
                    return scanPointer(dst, ti);
                case Type::tArray:
                    return ti->firstType ? scanArray(dst, ti->firstType) : false;
                case Type::tEnumeration:
                case Type::tEnumeration8:
                case Type::tEnumeration16:
                case Type::tEnumeration64:
                    return scanEnum(dst, ti);
                case Type::tTuple:
                    return scanTuple(dst, ti);
                case Type::tVariant:
                    return scanVariant(dst, ti);
                case Type::tTable:
                    return scanTable(dst, ti);
                // vector types — JSON arrays
                case Type::tInt2:   return scanVec<int32_t>(dst, 2);
                case Type::tInt3:   return scanVec<int32_t>(dst, 3);
                case Type::tInt4:   return scanVec<int32_t>(dst, 4);
                case Type::tUInt2:  return scanVec<uint32_t>(dst, 2);
                case Type::tUInt3:  return scanVec<uint32_t>(dst, 3);
                case Type::tUInt4:  return scanVec<uint32_t>(dst, 4);
                case Type::tFloat2: return scanVecF(dst, 2);
                case Type::tFloat3: return scanVecF(dst, 3);
                case Type::tFloat4: return scanVecF(dst, 4);
                case Type::tFloat16: {
                    double v;
                    if (!readDouble(v)) return false;
                    *(float16_t*)dst = float16_t(float(v));
                    return true;
                }
                case Type::tHalf2:  return scanVecH(dst, 2);
                case Type::tHalf3:  return scanVecH(dst, 3);
                case Type::tHalf4:  return scanVecH(dst, 4);
                case Type::tHalf8:  return scanVecH(dst, 8);
                case Type::tShort2: return scanVec<int16_t>(dst, 2);
                case Type::tShort3: return scanVec<int16_t>(dst, 3);
                case Type::tShort4: return scanVec<int16_t>(dst, 4);
                case Type::tShort8: return scanVec<int16_t>(dst, 8);
                case Type::tUShort2: return scanVec<uint16_t>(dst, 2);
                case Type::tUShort3: return scanVec<uint16_t>(dst, 3);
                case Type::tUShort4: return scanVec<uint16_t>(dst, 4);
                case Type::tUShort8: return scanVec<uint16_t>(dst, 8);
                case Type::tByte2:  return scanVec<int8_t>(dst, 2);
                case Type::tByte3:  return scanVec<int8_t>(dst, 3);
                case Type::tByte4:  return scanVec<int8_t>(dst, 4);
                case Type::tByte8:  return scanVec<int8_t>(dst, 8);
                case Type::tByte16: return scanVec<int8_t>(dst, 16);
                case Type::tUByte2:  return scanVec<uint8_t>(dst, 2);
                case Type::tUByte3:  return scanVec<uint8_t>(dst, 3);
                case Type::tUByte4:  return scanVec<uint8_t>(dst, 4);
                case Type::tUByte8:  return scanVec<uint8_t>(dst, 8);
                case Type::tUByte16: return scanVec<uint8_t>(dst, 16);
                case Type::tVFloat8:  return scanVecF(dst, 8);
                case Type::tVFloat16: return scanVecF(dst, 16);
                case Type::tVInt8:    return scanVec<int32_t>(dst, 8);
                case Type::tVInt16:   return scanVec<int32_t>(dst, 16);
                case Type::tVUInt8:   return scanVec<uint32_t>(dst, 8);
                case Type::tVUInt16:  return scanVec<uint32_t>(dst, 16);
                case Type::tByte32: return scanVec<int8_t>(dst, 32);
                case Type::tByte64: return scanVec<int8_t>(dst, 64);
                case Type::tUByte32: return scanVec<uint8_t>(dst, 32);
                case Type::tUByte64: return scanVec<uint8_t>(dst, 64);
                case Type::tShort16: return scanVec<int16_t>(dst, 16);
                case Type::tShort32: return scanVec<int16_t>(dst, 32);
                case Type::tUShort16: return scanVec<uint16_t>(dst, 16);
                case Type::tUShort32: return scanVec<uint16_t>(dst, 32);
                case Type::tHalf16: return scanVecH(dst, 16);
                case Type::tHalf32: return scanVecH(dst, 32);
                case Type::tRange:    return scanRange<int32_t>(dst);
                case Type::tURange:   return scanRange<uint32_t>(dst);
                case Type::tRange64:  return scanRange<int64_t>(dst);
                case Type::tURange64: return scanRange<uint64_t>(dst);
                // bitfields — just integers
                case Type::tBitfield: {
                    int64_t v; if (!readInt64(v)) return false;
                    *(uint32_t*)dst = uint32_t(v); return true;
                }
                case Type::tBitfield8: {
                    int64_t v; if (!readInt64(v)) return false;
                    *(uint8_t*)dst = uint8_t(v); return true;
                }
                case Type::tBitfield16: {
                    int64_t v; if (!readInt64(v)) return false;
                    *(uint16_t*)dst = uint16_t(v); return true;
                }
                case Type::tBitfield64: {
                    int64_t v; if (!readInt64(v, true)) return false;
                    *(uint64_t*)dst = uint64_t(v); return true;
                }
                // void pointer — only null (already handled above)
                case Type::tVoid:
                    return skipValue();
                case Type::tHandle:
                    ctx.throw_error_at(at, "sscan_json: handled types are not supported");
                    return false;
                default:
                    // unsupported type — skip the JSON value
                    return skipValue();
            }
        }

        // ---- scan JSON object into struct ----

        bool scanStruct(char * dst, StructInfo * si) {
            if (!expect('{')) return false;
            if (peek() == '}') { cur++; return true; }
            while (true) {
                // read key
                string key;
                if (!readString(key)) return false;
                if (!expect(':')) return false;
                // find matching field
                VarInfo * vi = findField(si, key);
                if (vi) {
                    // skip class internals
                    string vname = vi->name ? vi->name : "";
                    if ((si->flags & StructInfo::flag_class) && (vname == "__rtti" || vname == "__finalize")) {
                        if (!skipValue()) return false;
                    } else {
                        char * pf = dst + vi->offset;
                        if (!scanValue(pf, vi)) return false;
                    }
                } else {
                    // unknown key — skip value
                    if (!skipValue()) return false;
                }
                skipWS();
                if (cur >= end) return false;
                if (*cur == '}') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- scan pointer (struct pointer) ----

        bool scanPointer(char * dst, TypeInfo * ti) {
            if (isNull()) {
                *(char**)dst = nullptr;
                return true;
            }
            if (ti->firstType && ti->firstType->type == Type::tStructure && ti->firstType->structType) {
                auto si = ti->firstType->structType;
                char * ptr = ctx.allocate(si->size, at);
                if (!ptr) return false;
                memset(ptr, 0, si->size);
                construct(ptr, ti->firstType, initOf(ti->firstType));
                if (!scanStruct(ptr, si)) return false;
                *(char**)dst = ptr;
                return true;
            }
            // unsupported pointer type — skip
            return skipValue();
        }

        // ---- scan dynamic array ----

        bool scanArray(char * dst, TypeInfo * elemTi) {
            if (!expect('[')) return false;
            Array * arr = (Array*)dst;
            int stride = getTypeSize(elemTi);
            // clear existing content
            if (arr->size) {
                array_resize(ctx, *arr, 0, stride, false, at);
            }
            if (peek() == ']') { cur++; return true; }
            SimFunction * init = initOf(elemTi);
            bool needsInit = needsConstruct(elemTi);
            while (true) {
                // grow array by one, zero-initialized
                uint64_t idx = uint64_t(builtin_array_push_back_zero(*arr, stride, &ctx, (LineInfoArg*)at));
                char * elem = arr->data + idx * stride;
                if (needsInit) construct(elem, elemTi, init);
                if (!scanValue(elem, elemTi)) return false;
                skipWS();
                if (cur >= end) return false;
                if (*cur == ']') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- scan fixed-size array ----

        bool scanFixedArray(char * dst, TypeInfo * ti) {
            if (!expect('[')) return false;
            TypeInfo elemTi = *ti;
            elemTi.dimSize--;
            elemTi.dim = ti->dim + 1;
            int elemSize = getTypeSize(&elemTi);
            uint32_t maxCount = ti->dim[0];
            uint32_t idx = 0;
            if (peek() == ']') { cur++; return true; }
            while (true) {
                if (idx < maxCount) {
                    if (!scanValue(dst + idx * elemSize, &elemTi)) return false;
                } else {
                    if (!skipValue()) return false;
                }
                idx++;
                skipWS();
                if (cur >= end) return false;
                if (*cur == ']') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- scan enumeration ----

        static bool findEnumValue(EnumInfo * info, const string & name, int64_t & value) {
            for (uint32_t e = 0; e < info->count; e++) {
                if (info->fields[e]->name && name == info->fields[e]->name) {
                    value = info->fields[e]->value;
                    return true;
                }
            }
            return false;
        }

        static int64_t enumKey(EnumInfo * info, const string & key) {
            int64_t value = 0;
            if (info && findEnumValue(info, key, value)) return value;
            return key[0] == '-' ? atoll(key.c_str()) : int64_t(strtoull(key.c_str(), nullptr, 10));
        }

        bool scanEnum(char * dst, TypeInfo * ti) {
            if (!ti->enumType) return skipValue();
            int64_t eVal = 0;
            skipWS();
            if (cur < end && *cur == '"') {
                // string enum value — match by name
                string name;
                if (!readString(name)) return false;
                findEnumValue(ti->enumType, name, eVal);
            } else {
                // numeric enum value
                if (!readInt64(eVal, (ti->enumType->flags & EnumInfo::flag_unsigned) != 0)) return false;
            }
            switch (ti->type) {
                case Type::tEnumeration:   *(int32_t*)dst = int32_t(eVal); break;
                case Type::tEnumeration8:  *(int8_t*)dst = int8_t(eVal); break;
                case Type::tEnumeration16: *(int16_t*)dst = int16_t(eVal); break;
                case Type::tEnumeration64: *(int64_t*)dst = eVal; break;
                default: break;
            }
            return true;
        }

        // ---- scan tuple: {"_0":val, "_1":val, ...} ----

        bool scanTuple(char * dst, TypeInfo * ti) {
            if (!expect('{')) return false;
            if (peek() == '}') { cur++; return true; }
            while (true) {
                string key;
                if (!readString(key)) return false;
                if (!expect(':')) return false;
                // key is "_0", "_1", etc.
                int idx = -1;
                if (key.length() >= 2 && key[0] == '_') {
                    idx = atoi(key.c_str() + 1);
                }
                if (idx >= 0 && uint32_t(idx) < ti->argCount) {
                    int offset = getTupleFieldOffset(ti, idx);
                    if (!scanValue(dst + offset, ti->argTypes[idx])) return false;
                } else {
                    if (!skipValue()) return false;
                }
                skipWS();
                if (cur >= end) return false;
                if (*cur == '}') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- scan variant: {"fieldName":val} (single key) ----

        bool scanVariant(char * dst, TypeInfo * ti) {
            if (!expect('{')) return false;
            if (peek() == '}') { cur++; return true; }
            // read the single key
            string key;
            if (!readString(key)) return false;
            if (!expect(':')) return false;
            // find matching variant field
            int fidx = -1;
            for (uint32_t i = 0; i < ti->argCount; i++) {
                if (ti->argNames[i] && key == ti->argNames[i]) {
                    fidx = int(i);
                    break;
                }
            }
            if (fidx >= 0) {
                int offset = getVariantFieldOffset(ti, fidx);
                if (*(int32_t*)dst != fidx) {
                    memset(dst, 0, getTypeSize(ti));
                    *(int32_t*)dst = fidx;
                    construct(dst + offset, ti->argTypes[fidx], initOf(ti->argTypes[fidx]));
                }
                if (!scanValue(dst + offset, ti->argTypes[fidx])) return false;
            } else {
                if (!skipValue()) return false;
            }
            // consume remaining entries (should be just the closing brace)
            skipWS();
            if (cur < end && *cur == ',') {
                cur++;
                // skip any extra key-value pairs
                while (true) {
                    if (!skipString()) return false;
                    if (!expect(':')) return false;
                    if (!skipValue()) return false;
                    skipWS();
                    if (cur >= end) return false;
                    if (*cur == '}') { cur++; return true; }
                    if (*cur != ',') return false;
                    cur++;
                }
            }
            if (!expect('}')) return false;
            return true;
        }

        // ---- scan table: {"key":val, ...} ----

        // Parse a value from a string by temporarily redirecting the scanner
        bool scanFromStr(const string & str, char * dst, TypeInfo * ti) {
            const char * saveCur = cur;
            const char * saveEnd = end;
            cur = str.c_str();
            end = cur + str.size();
            bool ok = scanValue(dst, ti);
            cur = saveCur;
            end = saveEnd;
            return ok;
        }

        // Reserve a key in the table and return the index
        template <typename KeyT>
        int64_t tableReserve(Table * tab, const KeyT & key, uint32_t valueTypeSize) {
            auto hfn = hash_function(ctx, key);
            TableHash<KeyT> thh(&ctx, valueTypeSize);
            return thh.reserve(*tab, key, hfn, at);
        }

        // Parse key from string and reserve in table (for compound key types)
        template <typename KeyT>
        bool scanKeyAndReserve(Table * tab, const string & keyStr, TypeInfo * keyTi,
                               uint32_t valueTypeSize, int64_t & index) {
            KeyT key;
            memset(&key, 0, sizeof(key));
            if (!scanFromStr(keyStr, (char*)&key, keyTi)) return false;
            index = tableReserve<KeyT>(tab, key, valueTypeSize);
            return true;
        }

        bool scanTable(char * dst, TypeInfo * ti) {
            if (!ti->firstType || !ti->secondType) return skipValue();
            if (!expect('{')) return false;
            Table * tab = (Table*)dst;
            uint32_t valueTypeSize = ti->secondType->size;
            // clear existing content
            if (tab->size) {
                table_clear(ctx, *tab, at);
            }
            if (peek() == '}') { cur++; return true; }
            SimFunction * init = initOf(ti->secondType);
            bool needsInit = needsConstruct(ti->secondType);
            while (true) {
                // read key as string (JSON keys are always strings)
                string keyStr;
                if (!readString(keyStr)) return false;
                if (!expect(':')) return false;
                // insert key into table based on key type
                int64_t index = -1;
                bool keyOk = true;
                switch (ti->firstType->type) {
                    // string key
                    case Type::tString: {
                        char * key = ctx.allocateString(keyStr, at);
                        index = tableReserve<char*>(tab, key, valueTypeSize);
                        break;
                    }
                    // integer key types — parse from string
                    case Type::tBool: {
                        bool key = keyStr == "true";
                        index = tableReserve<bool>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tInt8: {
                        int8_t key = int8_t(atoll(keyStr.c_str()));
                        index = tableReserve<int8_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tUInt8: {
                        uint8_t key = uint8_t(strtoull(keyStr.c_str(), nullptr, 10));
                        index = tableReserve<uint8_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tInt16: {
                        int16_t key = int16_t(atoll(keyStr.c_str()));
                        index = tableReserve<int16_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tUInt16: {
                        uint16_t key = uint16_t(strtoull(keyStr.c_str(), nullptr, 10));
                        index = tableReserve<uint16_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tInt: {
                        int32_t key = int32_t(atoll(keyStr.c_str()));
                        index = tableReserve<int32_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tUInt:
                    case Type::tBitfield: {
                        uint32_t key = uint32_t(strtoull(keyStr.c_str(), nullptr, 10));
                        index = tableReserve<uint32_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tInt64: {
                        int64_t key = atoll(keyStr.c_str());
                        index = tableReserve<int64_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tUInt64:
                    case Type::tBitfield64: {
                        uint64_t key = strtoull(keyStr.c_str(), nullptr, 10);
                        index = tableReserve<uint64_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tBitfield8: {
                        uint8_t key = uint8_t(strtoull(keyStr.c_str(), nullptr, 10));
                        index = tableReserve<uint8_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tBitfield16: {
                        uint16_t key = uint16_t(strtoull(keyStr.c_str(), nullptr, 10));
                        index = tableReserve<uint16_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tFloat: {
                        float key = float(strtod(keyStr.c_str(), nullptr));
                        index = tableReserve<float>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tDouble: {
                        double key = strtod(keyStr.c_str(), nullptr);
                        index = tableReserve<double>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tEnumeration: {
                        int32_t key = int32_t(enumKey(ti->firstType->enumType, keyStr));
                        index = tableReserve<int32_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tEnumeration8: {
                        int8_t key = int8_t(enumKey(ti->firstType->enumType, keyStr));
                        index = tableReserve<int8_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tEnumeration16: {
                        int16_t key = int16_t(enumKey(ti->firstType->enumType, keyStr));
                        index = tableReserve<int16_t>(tab, key, valueTypeSize);
                        break;
                    }
                    case Type::tEnumeration64: {
                        int64_t key = enumKey(ti->firstType->enumType, keyStr);
                        index = tableReserve<int64_t>(tab, key, valueTypeSize);
                        break;
                    }
                    // vector key types — parse "[x,y,...]" from string
                    case Type::tInt2:   keyOk = scanKeyAndReserve<int2>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tInt3:   keyOk = scanKeyAndReserve<int3>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tInt4:   keyOk = scanKeyAndReserve<int4>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tUInt2:  keyOk = scanKeyAndReserve<uint2>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tUInt3:  keyOk = scanKeyAndReserve<uint3>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tUInt4:  keyOk = scanKeyAndReserve<uint4>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tFloat2: keyOk = scanKeyAndReserve<float2>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tFloat3: keyOk = scanKeyAndReserve<float3>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tFloat4: keyOk = scanKeyAndReserve<float4>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    // range key types — parse "[x,y]" from string
                    case Type::tRange:    keyOk = scanKeyAndReserve<range>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tURange:   keyOk = scanKeyAndReserve<urange>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tRange64:  keyOk = scanKeyAndReserve<range64>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tURange64: keyOk = scanKeyAndReserve<urange64>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tVFloat8:
                    case Type::tVInt8:
                    case Type::tVUInt8:   keyOk = scanKeyAndReserve<vuint8>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    case Type::tVFloat16:
                    case Type::tVInt16:
                    case Type::tVUInt16:  keyOk = scanKeyAndReserve<vuint16>(tab, keyStr, ti->firstType, valueTypeSize, index); break;
                    // pointer key — always null
                    case Type::tPointer: {
                        void * key = nullptr;
                        index = tableReserve<void*>(tab, key, valueTypeSize);
                        break;
                    }
                    default:
                        keyOk = false;
                        break;
                }
                if (!keyOk) {
                    // key parse failed — skip the value
                    if (!skipValue()) return false;
                } else if (index >= 0) {
                    char * val = tab->data + index * valueTypeSize;
                    memset(val, 0, valueTypeSize);
                    if (needsInit) construct(val, ti->secondType, init);
                    if (!scanValue(val, ti->secondType)) return false;
                } else {
                    if (!skipValue()) return false;
                }
                skipWS();
                if (cur >= end) return false;
                if (*cur == '}') { cur++; return true; }
                if (*cur != ',') return false;
                cur++;
            }
        }

        // ---- scan vector types: [x,y,z,w] (legacy) or {"x":,"y":,"z":,"w":} (canonical) ----
        //
        // sprint_json emits the object form ``{"x":..,"y":..}`` for vec types
        // (matching daslib JV<vecN> in json_boost). The legacy array form
        // ``[x,y,z]`` is still accepted on the scan side so manually-crafted
        // payloads and older-emit JSON continue to round-trip.

        // Map a single-char vec field key to its component index (-1 if not
        // x/y/z/w or if the string isn't a 1-char key). Object-form vecs use
        // these field names exclusively.
        static int vecFieldIndex(const string & key) {
            if (key.size() != 1) return -1;
            switch (key[0]) {
                case 'x': return 0;
                case 'y': return 1;
                case 'z': return 2;
                case 'w': return 3;
                default:  return -1;
            }
        }

        template <typename T>
        bool scanVec(char * dst, int count) {
            skipWS();
            T * vals = (T*)dst;
            if (peek() == '{') {
                // object form names lanes x/y/z/w only — >4-lane vectors are
                // array-only (matches the printer; anything else parses lossy)
                if (count > 4) return false;
                // object form: zero-init then fill by field name
                cur++;
                for (int i = 0; i < count; i++) vals[i] = T(0);
                if (expect('}')) return true;
                while (true) {
                    string key;
                    if (!readString(key)) return false;
                    if (!expect(':')) return false;
                    int64_t v;
                    if (!readInt64(v)) return false;
                    int idx = vecFieldIndex(key);
                    if (idx >= 0 && idx < count) vals[idx] = T(v);
                    if (!expect(',')) break;
                }
                return expect('}');
            }
            // legacy array form
            if (!expect('[')) return false;
            for (int i = 0; i < count; i++) {
                if (i > 0 && !expect(',')) return false;
                int64_t v;
                if (!readInt64(v)) return false;
                vals[i] = T(v);
            }
            return expect(']');
        }

        bool scanVecF(char * dst, int count) {
            skipWS();
            float * vals = (float*)dst;
            if (peek() == '{') {
                if (count > 4) return false;
                cur++;
                for (int i = 0; i < count; i++) vals[i] = 0.f;
                if (expect('}')) return true;
                while (true) {
                    string key;
                    if (!readString(key)) return false;
                    if (!expect(':')) return false;
                    double v;
                    if (!readDouble(v)) return false;
                    int idx = vecFieldIndex(key);
                    if (idx >= 0 && idx < count) vals[idx] = float(v);
                    if (!expect(',')) break;
                }
                return expect('}');
            }
            if (!expect('[')) return false;
            for (int i = 0; i < count; i++) {
                if (i > 0 && !expect(',')) return false;
                double v;
                if (!readDouble(v)) return false;
                vals[i] = float(v);
            }
            return expect(']');
        }

        // half vectors — scanVecF shape, narrowing each lane to fp16
        bool scanVecH(char * dst, int count) {
            skipWS();
            float16_t * vals = (float16_t*)dst;
            if (peek() == '{') {
                if (count > 4) return false;
                cur++;
                for (int i = 0; i < count; i++) vals[i].bits = 0;
                if (expect('}')) return true;
                while (true) {
                    string key;
                    if (!readString(key)) return false;
                    if (!expect(':')) return false;
                    double v;
                    if (!readDouble(v)) return false;
                    int idx = vecFieldIndex(key);
                    if (idx >= 0 && idx < count) vals[idx] = float16_t(float(v));
                    if (!expect(',')) break;
                }
                return expect('}');
            }
            if (!expect('[')) return false;
            for (int i = 0; i < count; i++) {
                if (i > 0 && !expect(',')) return false;
                double v;
                if (!readDouble(v)) return false;
                vals[i] = float16_t(float(v));
            }
            return expect(']');
        }

        // ---- scan range types: [x,y] ----

        template <typename T>
        bool scanRange(char * dst) {
            if (!expect('[')) return false;
            T * vals = (T*)dst;
            int64_t v;
            if (!readInt64(v, is_unsigned<T>::value)) return false;
            vals[0] = T(v);
            if (!expect(',')) return false;
            if (!readInt64(v, is_unsigned<T>::value)) return false;
            vals[1] = T(v);
            return expect(']');
        }
    };

    // ---- Entry point ----

    bool debug_json_scan(Context & ctx, char * dst, TypeInfo * info, const char * json, uint32_t jsonLen, LineInfo * at) {
        if (!json || jsonLen == 0) return false;
        JsonScanner scanner(json, jsonLen, ctx, at);
        if (!scanner.scanValue(dst, info)) return false;
        scanner.skipWS();
        return scanner.cur == scanner.end;
    }
}

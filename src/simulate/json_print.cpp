#include "daScript/misc/platform.h"

#include "daScript/simulate/debug_print.h"
#include "daScript/misc/fpe.h"


namespace das {

    static bool hasCustomDefaults ( const StructInfo * st ) {
        return (st->flags & (StructInfo::flag_class | StructInfo::flag_preserveFields)) != 0;
    }

    static bool usesStructDefaults ( const VarInfo & field ) {
        return field.type == Type::tStructure && !field.dimSize && field.structType
            && !hasCustomDefaults(field.structType)
            && ((field.flags & TypeInfo::flag_defaultStruct)
                || ((field.flags & TypeInfo::flag_defaultZero) && !field.structType->init_mnh));
    }

    static bool overridden ( const VarInfo * parent, uint32_t index ) {
        if ( !parent || index >= sizeof(parent->value) * 8 ) return false;
        return (((const uint8_t *)&parent->value)[index / 8] & (1u << (index % 8))) != 0;
    }

    // src/simulate/ARCHITECTURE.md#json-default-omission
    static bool matchesDefault ( const char * data, const VarInfo & field ) {
        for ( uint32_t i = 0; i < field.annotation_argument_count; ++i ) {
            const auto & arg = field.annotation_arguments[i];
            if ( arg.type == Type::tBool && arg.bValue && strcmp(arg.name, "always") == 0 ) return false;
        }
        if ( field.dimSize || (field.flags & TypeInfo::flag_refValue) ) return false;
        if ( usesStructDefaults(field) ) {
            auto st = field.structType;
            for ( uint32_t i = 0; i != st->count; ++i ) {
                auto member = st->fields[i];
                if ( overridden(&field, i) || !matchesDefault(data + member->offset, *member) ) return false;
            }
            return true;
        }
        const bool zero = (field.flags & TypeInfo::flag_defaultZero) != 0;
        if ( !zero && !(field.flags & TypeInfo::flag_hasInitValue) ) return false;
        switch ( field.type ) {
            case Type::tArray: return zero && ((const Array *)data)->size == 0;
            case Type::tTable: return zero && ((const Table *)data)->size == 0;
            case Type::tString: {
                auto value = *(char * const *)data;
                auto initial = zero ? nullptr : field.sValue;
                return strcmp(value ? value : "", initial ? initial : "") == 0;
            }
            case Type::tBool:
            case Type::tInt8: case Type::tUInt8: case Type::tInt16: case Type::tUInt16:
            case Type::tInt: case Type::tUInt: case Type::tInt64: case Type::tUInt64:
            case Type::tBitfield: case Type::tBitfield8: case Type::tBitfield16: case Type::tBitfield64:
            case Type::tEnumeration: case Type::tEnumeration8: case Type::tEnumeration16: case Type::tEnumeration64:
            case Type::tFloat: case Type::tDouble:
            case Type::tInt2: case Type::tInt3: case Type::tInt4:
            case Type::tUInt2: case Type::tUInt3: case Type::tUInt4:
            case Type::tFloat2: case Type::tFloat3: case Type::tFloat4:
            case Type::tRange: case Type::tURange: case Type::tRange64: case Type::tURange64:
                return field.size && field.size <= sizeof(field.value)
                    && memcmp(data, &field.value, field.size) == 0;
            default: return false;
        }
    }

    struct JsonWriter : DataWalker {
        explicit JsonWriter ( JsonPrintFlags flags )
            : omitDefaults((uint32_t(flags) & uint32_t(JsonPrintFlags::omit_defaults)) != 0) { ss << FIXEDFP; }
        const bool omitDefaults;
        bool skipNext = false;
        bool preserve = false;
        using DataWalker::walk;
        // src/simulate/ARCHITECTURE.md#json-default-omission
        void walk ( char * data, TypeInfo * type ) override {
            if ( skipNext ) {
                skipNext = false;
                return;
            }
            const bool outer = preserve;
            if ( omitDefaults && (type->dimSize || type->type == Type::tTuple || type->type == Type::tVariant
                    || (type->type == Type::tStructure && type->structType && hasCustomDefaults(type->structType))) )
                preserve = true;
            DataWalker::walk(data, type);
            preserve = outer;
        }
        TextWriter ss;
        bool enumAsInt = false;
        bool unescape = false;
        bool embed = false;
        bool optional = false; // if true, we do not write zero values, only non-zero ones
        bool inTableKey = false; // vec/range emit as array form here to fit inside the outer "..." quote
        struct Frame {
            const VarInfo * parent;
            uint32_t index;
            bool any;
            bool preserveMembers;
        };
        vector<Frame> frames;
        const VarInfo * nested = nullptr;
    // data structures
        virtual void beforeStructure ( char *, StructInfo * ) override {
            ss << "{";
            frames.push_back({nested, 0, false, preserve});
            nested = nullptr;
        }
        virtual void afterStructure ( char *, StructInfo * ) override {
            ss << "}";
            frames.pop_back();
        }
        virtual void beforeStructureField ( char * /*ps*/, StructInfo *si, char * pf, VarInfo * vi, bool ) override {
            enumAsInt = false;
            unescape = false;
            embed = false;
            optional = false;
            string name = vi->name ? vi->name : "";
            for ( uint32_t ai=0, ais=vi->annotation_argument_count; ai!=ais; ++ai ) {
                const auto & arg = vi->annotation_arguments[ai];
                if ( strcmp(arg.name,"enum_as_int")==0 && arg.type==Type::tBool ) {
                    enumAsInt = arg.bValue;
                } else if ( strcmp(arg.name,"unescape")==0 && arg.type==Type::tBool ) {
                    unescape = arg.bValue;
                } else if ( strcmp(arg.name,"embed")==0 && arg.type==Type::tBool ) {
                    embed = arg.bValue;
                } else if ( strcmp(arg.name,"optional")==0 && arg.type==Type::tBool ) {
                    optional = arg.bValue;
                } else if ( strcmp(arg.name,"rename")==0 ) {
                    if ( arg.type==Type::tString ) {
                        name = arg.sValue;
                    } else if ( arg.type==Type::tBool && !name.empty() && name[0]=='_' ) {
                        name = name.substr(1);
                    }
                }
            }
            bool ignoreNextField = false;
            if ( si->flags & StructInfo::flag_class ) {
                // A class carries its methods as function-pointer fields. They aren't data —
                // skip them entirely (rather than emit "kek":null) along with the class plumbing.
                if (name == "__rtti" || name == "__finalize" || (vi->flags & TypeInfo::flag_classMethod)) {
                    ignoreNextField = true;
                }
            }
            auto & frame = frames.back();
            const uint32_t index = frame.index++;
            if ( omitDefaults && !preserve && !ignoreNextField ) {
                const bool keep = overridden(frame.parent, index);
                ignoreNextField = !keep && matchesDefault(pf, *vi);
                if ( !ignoreNextField && vi->type == Type::tStructure ) {
                    if ( !keep && usesStructDefaults(*vi) ) nested = vi;
                    else preserve = true;
                }
            }
            if ( !omitDefaults && optional && !ignoreNextField ) {
                if ( vi->type==Type::tInt || vi->type==Type::tUInt ) {
                    auto val = *((uint32_t *)pf);
                    ignoreNextField = val == 0;
                } else if ( vi->type==Type::tInt8 || vi->type==Type::tUInt8 ) {
                    auto val = *((uint8_t *)pf);
                    ignoreNextField = val == 0;
                } else if ( vi->type==Type::tInt16 || vi->type==Type::tUInt16 ) {
                    auto val = *((uint16_t *)pf);
                    ignoreNextField = val == 0;
                } else if ( vi->type==Type::tInt64 || vi->type==Type::tUInt64 ) {
                    auto val = *((uint64_t *)pf);
                    ignoreNextField = val == 0;
                } else if ( vi->type==Type::tFloat ) {
                    auto val = *((float *)pf);
                    ignoreNextField = val == 0.f;
                } else if ( vi->type==Type::tDouble ) {
                    auto val = *((double *)pf);
                    ignoreNextField = val == 0.0;
                } else if ( vi->type==Type::tBool ) {
                    auto val = *((bool *)pf);
                    ignoreNextField = !val;
                } else if ( vi->type==Type::tString && vi->dimSize==0 ) {
                    auto st = *((char **) pf);
                    ignoreNextField = st==nullptr || strlen(st)==0;
                } else if ( vi->type==Type::tPointer ) {
                    auto ptr = *((void **) pf);
                    ignoreNextField = ptr==nullptr;
                } else if ( vi->type==Type::tArray && vi->dimSize==0 ) {
                    auto arr = (Array *) pf;
                    ignoreNextField = arr->size==0;
                } else if ( vi->type==Type::tTable && vi->dimSize==0 ) {
                    auto tab = (Table *) pf;
                    ignoreNextField = tab->size==0;
                }
            }
            if ( !ignoreNextField ) {
                if ( frame.any ) ss << ",";
                ss << "\"" << name << "\":";
                frame.any = true;
            }
            skipNext = ignoreNextField;
        }
        virtual void afterStructureField ( char *, StructInfo *, char *, VarInfo *, bool ) override {
            enumAsInt = false;
            unescape = false;
            embed = false;
            optional = false;
            preserve = frames.back().preserveMembers;
        }
        virtual void beforeTuple ( char *, TypeInfo * ) override {
            ss << "{";
        }
        virtual void afterTuple ( char *, TypeInfo * ) override {
            ss << "}";
        }
        virtual void beforeTupleEntry ( char *, TypeInfo * /*ti*/, char *, int idx, bool ) override {
            ss << "\"_" << idx << "\":";
        }
        virtual void afterTupleEntry ( char *, TypeInfo *, char *, int, bool last ) override {
            if ( !last ) ss << ",";
        }
        virtual void beforeVariant ( char * ps, TypeInfo * ti ) override {
            int32_t fidx = *((int32_t *)ps);
            ss << "{\"" << ti->argNames[fidx] << "\":";
            if ( ti->argTypes[fidx]->type == Type::tVoid ) ss << "null";
        }
        virtual void afterVariant ( char *, TypeInfo * ) override {
            ss << "}";
        }
        virtual void beforeArrayData ( char *, uint32_t, uint64_t, TypeInfo * ) override {
            ss << "[";
        }
        virtual void afterArrayData ( char *, uint32_t, uint64_t, TypeInfo * ) override {
            ss << "]";
        }
        virtual void afterArrayElement ( char *, TypeInfo *, char *, uint64_t, bool last ) override {
            if ( !last ) ss << ",";
        }
        virtual void beforeTable ( Table *, TypeInfo * ) override {
            ss << "{";
        }
        virtual void beforeTableKey ( Table *, TypeInfo *, char *, TypeInfo * ki, uint64_t, bool ) override {
            if ( ki->type!=Type::tString ) {
                ss << "\"";
                inTableKey = true;
            }
        }
        virtual void afterTableKey ( Table *, TypeInfo *, char *, TypeInfo * ki, uint64_t, bool ) override {
            if ( ki->type!=Type::tString ) {
                ss << "\":";
                inTableKey = false;
            } else {
                ss << ":";
            }
        }
        virtual void afterTableValue ( Table *, TypeInfo *, char *, TypeInfo *, uint64_t, bool last ) override {
            if ( !last ) ss << ",";
        }
        virtual void afterTable ( Table *, TypeInfo * ) override {
            ss << "}";
        }
    // types
        virtual void Null ( TypeInfo * ) override {
            ss << "null";
        }
        virtual void Bool ( bool & value ) override {
            ss << (value ? "true" : "false");
        }
        virtual void Int8 ( int8_t & value ) override {
            ss << int32_t(value);
        }
        virtual void UInt8 ( uint8_t & value ) override {
            ss << int32_t(value);
        }
        virtual void Int16 ( int16_t & value ) override {
            ss << int32_t(value);
        }
        virtual void UInt16 ( uint16_t & value ) override {
            ss << int32_t(value);
        }
        virtual void Int64 ( int64_t & value ) override {
            ss << value;
        }
        virtual void UInt64 ( uint64_t & value ) override {
            ss << int64_t(value);
        }
        virtual void String ( char * & value ) override {
            if ( unescape ) {
                ss << "\"" << value << "\"";
            } else if ( embed ) {
                ss << value;
            } else {
                ss << "\"" << escapeString(value ? value : "",false) << "\"";
            }
        }
        template <typename TT>
        void printReal ( TT value ) {
            if ( disnan(double(value)) ) ss << "NaN";
            else if ( !disfinite(double(value)) )
                ss << (value > 0 ? "Infinity" : "-Infinity");
            else ss << value;
        }
        void printFVec ( const float * value, int count ) {
            ss << (inTableKey ? "[" : "{");
            for ( int i = 0; i != count; ++i ) {
                if ( i ) ss << ",";
                if ( !inTableKey ) ss << "\"" << "xyzw"[i] << "\":";
                printReal(value[i]);
            }
            ss << (inTableKey ? "]" : "}");
        }
        virtual void Double ( double & value ) override {
            printReal(value);
        }
        virtual void Float ( float & value ) override {
            printReal(value);
        }
        virtual void Int ( int32_t & value ) override {
            ss << value;
        }
        virtual void UInt ( uint32_t & value ) override {
            ss << int64_t(value);
        }
        virtual void Bitfield ( uint32_t & value, TypeInfo * ) override {
            ss << value;
        }
        virtual void Bitfield8 ( uint8_t & value, TypeInfo * ) override {
            ss << int32_t(value);
        }
        virtual void Bitfield16 ( uint16_t & value, TypeInfo * ) override {
            ss << int32_t(value);
        }
        virtual void Bitfield64 ( uint64_t & value, TypeInfo * ) override {
            ss << int64_t(value);
        }
        virtual void Int2 ( int2 & value ) override {
            if ( inTableKey ) ss << "[" << value.x << "," << value.y << "]";
            else ss << "{\"x\":" << value.x << ",\"y\":" << value.y << "}";
        }
        virtual void Int3 ( int3 & value ) override {
            if ( inTableKey ) ss << "[" << value.x << "," << value.y << "," << value.z << "]";
            else ss << "{\"x\":" << value.x << ",\"y\":" << value.y << ",\"z\":" << value.z << "}";
        }
        virtual void Int4 ( int4 & value ) override {
            if ( inTableKey ) ss << "[" << value.x << "," << value.y << "," << value.z << "," << value.w << "]";
            else ss << "{\"x\":" << value.x << ",\"y\":" << value.y << ",\"z\":" << value.z << ",\"w\":" << value.w << "}";
        }
        virtual void UInt2 ( uint2 & value ) override {
            if ( inTableKey ) ss << "[" << int64_t(value.x) << "," << int64_t(value.y) << "]";
            else ss << "{\"x\":" << int64_t(value.x) << ",\"y\":" << int64_t(value.y) << "}";
        }
        virtual void UInt3 ( uint3 & value ) override {
            if ( inTableKey ) ss << "[" << int64_t(value.x) << "," << int64_t(value.y) << "," << int64_t(value.z) << "]";
            else ss << "{\"x\":" << int64_t(value.x) << ",\"y\":" << int64_t(value.y) << ",\"z\":" << int64_t(value.z) << "}";
        }
        virtual void UInt4 ( uint4 & value ) override {
            if ( inTableKey ) ss << "[" << int64_t(value.x) << "," << int64_t(value.y) << "," << int64_t(value.z) << "," << int64_t(value.w) << "]";
            else ss << "{\"x\":" << int64_t(value.x) << ",\"y\":" << int64_t(value.y) << ",\"z\":" << int64_t(value.z) << ",\"w\":" << int64_t(value.w) << "}";
        }
        virtual void Float2 ( float2 & value ) override {
            printFVec(&value.x, 2);
        }
        virtual void Float3 ( float3 & value ) override {
            printFVec(&value.x, 3);
        }
        virtual void Float4 ( float4 & value ) override {
            printFVec(&value.x, 4);
        }
        // 16/8-bit lattice: arity <=4 mirrors the xyzw object/array form of Float2..4;
        // 8/16-lane forms are always JSON arrays (no field names past w)
        template <typename TT, typename PT>
        void printSVec2 ( const TT & value ) {
            if ( inTableKey ) ss << "[" << PT(value.x) << "," << PT(value.y) << "]";
            else ss << "{\"x\":" << PT(value.x) << ",\"y\":" << PT(value.y) << "}";
        }
        template <typename TT, typename PT>
        void printSVec3 ( const TT & value ) {
            if ( inTableKey ) ss << "[" << PT(value.x) << "," << PT(value.y) << "," << PT(value.z) << "]";
            else ss << "{\"x\":" << PT(value.x) << ",\"y\":" << PT(value.y) << ",\"z\":" << PT(value.z) << "}";
        }
        template <typename TT, typename PT>
        void printSVec4 ( const TT & value ) {
            if ( inTableKey ) ss << "[" << PT(value.x) << "," << PT(value.y) << "," << PT(value.z) << "," << PT(value.w) << "]";
            else ss << "{\"x\":" << PT(value.x) << ",\"y\":" << PT(value.y) << ",\"z\":" << PT(value.z) << ",\"w\":" << PT(value.w) << "}";
        }
        template <typename TT, typename PT, int N>
        void printSVecN ( const TT & value ) {
            ss << "[";
            for ( int i = 0; i != N; ++i ) {
                if ( i ) ss << ",";
                ss << PT(value.s[i]);
            }
            ss << "]";
        }
        static __forceinline float f16v ( const float16_t & h ) { return h.toFloat(); }
        virtual void Float16 ( float16_t & value ) override {
            printReal(value.toFloat());
        }
        virtual void Half2 ( half2 & value ) override {
            float v[] = { f16v(value.x), f16v(value.y) };
            printFVec(v, 2);
        }
        virtual void Half3 ( half3 & value ) override {
            float v[] = { f16v(value.x), f16v(value.y), f16v(value.z) };
            printFVec(v, 3);
        }
        virtual void Half4 ( half4 & value ) override {
            float v[] = { f16v(value.x), f16v(value.y), f16v(value.z),
                f16v(value.w) };
            printFVec(v, 4);
        }
        virtual void Half8 ( half8 & value ) override {
            ss << "[";
            for ( int i = 0; i != 8; ++i ) {
                if ( i ) ss << ",";
                printReal(value.s[i].toFloat());
            }
            ss << "]";
        }
        virtual void Short2 ( short2 & value ) override { printSVec2<short2, int32_t>(value); }
        virtual void Short3 ( short3 & value ) override { printSVec3<short3, int32_t>(value); }
        virtual void Short4 ( short4 & value ) override { printSVec4<short4, int32_t>(value); }
        virtual void Short8 ( short8 & value ) override { printSVecN<short8, int32_t, 8>(value); }
        virtual void UShort2 ( ushort2 & value ) override { printSVec2<ushort2, uint32_t>(value); }
        virtual void UShort3 ( ushort3 & value ) override { printSVec3<ushort3, uint32_t>(value); }
        virtual void UShort4 ( ushort4 & value ) override { printSVec4<ushort4, uint32_t>(value); }
        virtual void UShort8 ( ushort8 & value ) override { printSVecN<ushort8, uint32_t, 8>(value); }
        virtual void Byte2 ( byte2 & value ) override { printSVec2<byte2, int32_t>(value); }
        virtual void Byte3 ( byte3 & value ) override { printSVec3<byte3, int32_t>(value); }
        virtual void Byte4 ( byte4 & value ) override { printSVec4<byte4, int32_t>(value); }
        virtual void Byte8 ( byte8 & value ) override { printSVecN<byte8, int32_t, 8>(value); }
        virtual void Byte16 ( byte16 & value ) override { printSVecN<byte16, int32_t, 16>(value); }
        virtual void UByte2 ( ubyte2 & value ) override { printSVec2<ubyte2, uint32_t>(value); }
        virtual void UByte3 ( ubyte3 & value ) override { printSVec3<ubyte3, uint32_t>(value); }
        virtual void UByte4 ( ubyte4 & value ) override { printSVec4<ubyte4, uint32_t>(value); }
        virtual void UByte8 ( ubyte8 & value ) override { printSVecN<ubyte8, uint32_t, 8>(value); }
        virtual void UByte16 ( ubyte16 & value ) override { printSVecN<ubyte16, uint32_t, 16>(value); }
        template <typename TT, int N>
        void printWVecF ( const TT & value ) {
            ss << "[";
            for ( int i = 0; i != N; ++i ) {
                if ( i ) ss << ",";
                printReal(value.s[i]);
            }
            ss << "]";
        }
        virtual void VFloat8 ( vfloat8 & value ) override { printWVecF<vfloat8, 8>(value); }
        virtual void VFloat16 ( vfloat16 & value ) override { printWVecF<vfloat16, 16>(value); }
        virtual void VInt8 ( vint8 & value ) override { printSVecN<vint8, int32_t, 8>(value); }
        virtual void VInt16 ( vint16 & value ) override { printSVecN<vint16, int32_t, 16>(value); }
        virtual void VUInt8 ( vuint8 & value ) override { printSVecN<vuint8, int64_t, 8>(value); }
        virtual void VUInt16 ( vuint16 & value ) override { printSVecN<vuint16, int64_t, 16>(value); }
        virtual void Byte32 ( byte32 & value ) override { printSVecN<byte32, int32_t, 32>(value); }
        virtual void Byte64 ( byte64 & value ) override { printSVecN<byte64, int32_t, 64>(value); }
        virtual void UByte32 ( ubyte32 & value ) override { printSVecN<ubyte32, uint32_t, 32>(value); }
        virtual void UByte64 ( ubyte64 & value ) override { printSVecN<ubyte64, uint32_t, 64>(value); }
        virtual void Short16 ( short16 & value ) override { printSVecN<short16, int32_t, 16>(value); }
        virtual void Short32 ( short32 & value ) override { printSVecN<short32, int32_t, 32>(value); }
        virtual void UShort16 ( ushort16 & value ) override { printSVecN<ushort16, uint32_t, 16>(value); }
        virtual void UShort32 ( ushort32 & value ) override { printSVecN<ushort32, uint32_t, 32>(value); }
        virtual void Half16 ( half16 & value ) override {
            ss << "[";
            for ( int i = 0; i != 16; ++i ) {
                if ( i ) ss << ",";
                printReal(value.s[i].toFloat());
            }
            ss << "]";
        }
        virtual void Half32 ( half32 & value ) override {
            ss << "[";
            for ( int i = 0; i != 32; ++i ) {
                if ( i ) ss << ",";
                printReal(value.s[i].toFloat());
            }
            ss << "]";
        }
        virtual void Range ( range & value ) override {
            ss << "[" << value.x << "," << value.y << "]";
        }
        virtual void URange ( urange & value ) override {
            ss << "[" << int64_t(value.x) << "," << int64_t(value.y) << "]";
        }
        virtual void Range64 ( range64 & value ) override {
            ss << "[" << value.x << "," << value.y << "]";
        }
        virtual void URange64 ( urange64 & value ) override {
            ss << "[" << int64_t(value.x) << "," << int64_t(value.y) << "]";
        }
        virtual void VoidPtr ( void * & ) override {
            ss << "null";
        }
        void Enum ( int64_t value, EnumInfo * info ) {
            if ( enumAsInt ) {
                ss << value;
            } else {
                for ( uint32_t t=0; t!=info->count; ++t ) {
                    if ( info->fields[t]->value==value ) {
                        if ( auto name = info->fields[t]->name ) {
                            ss << "\"" << name << "\"";
                        } else {
                            ss << value;
                        }
                        return;
                    }
                }
                // No enumerator matches this value (e.g. an OR-combined flag enum like
                // `OpenOnArrow | DefaultOpen`). Emit the number rather than nothing — emitting
                // nothing produced invalid JSON ({"flags": ,...}) and dropped the whole object.
                // The numeric form round-trips: scanEnum already accepts a bare integer.
                ss << value;
            }
        }
        virtual void WalkEnumeration ( int32_t & value, EnumInfo * info ) override {
            // Same sign-extension trap as the 8/16-bit walkers: uint32-backed values > INT32_MAX
            // come in as negative int32_t, promote to negative int64_t, and miss the lookup against
            // the positive int64_t-stored field value.
            int64_t v = (info && (info->flags & EnumInfo::flag_unsigned))
                ? int64_t(uint32_t(value)) : int64_t(value);
            Enum(v,info);
        }
        virtual void WalkEnumeration8  ( int8_t & value, EnumInfo * info ) override {
            // For uint8-backed enums the byte represents an unsigned value; promoting via int8_t
            // sign-extends so the lookup against the int64_t-stored field value would miss.
            int64_t v = (info && (info->flags & EnumInfo::flag_unsigned))
                ? int64_t(uint8_t(value)) : int64_t(value);
            Enum(v,info);
        }
        virtual void WalkEnumeration16 ( int16_t & value, EnumInfo * info ) override {
            int64_t v = (info && (info->flags & EnumInfo::flag_unsigned))
                ? int64_t(uint16_t(value)) : int64_t(value);
            Enum(v,info);
        }
        virtual void WalkEnumeration64 ( int64_t & value, EnumInfo * info ) override {
            // No promotion happens here — int64_t reads at its native width, so signedness can't
            // wrap during the implicit conversion to Enum()'s int64_t parameter. The lookup against
            // uint64_t-backed values with the top bit set will compare bit-for-bit equal because the
            // stored value already round-tripped through int64_t at EnumValueInfo build time.
            Enum(value,info);
        }
        // A function pointer / block isn't JSON data. Emit `null` rather than nothing so the output
        // stays valid JSON. Class methods are dropped earlier (flag_classMethod); this still guards
        // the __lambda/__finalize fields inside a lambda's capture struct and any function-typed
        // field, which otherwise left a dangling `:` and produced invalid JSON.
        virtual void WalkFunction ( Func * ) override {
            ss << "null";
        }
        virtual void WalkBlock ( Block * ) override {
            ss << "null";
        }

        virtual bool revisitStructure ( char * /*ps*/, StructInfo * /*si*/ ) override {
            ss << "null";
            return false;
        }
        virtual bool revisitHandle ( char * /*ps*/, TypeInfo * /*ti*/ ) override {
            ss << "null";
            return false;
        }
    };

    string human_readable_json ( const string & str ) {
        string result;
        string tab;
        auto it = str.begin();
        auto tail = str.end();
        bool inString = false;
        bool nextIsEscape = false;
        while ( it != tail ) {
            while ( it!=tail && *it==' ') {
                it ++;
            }
            while ( it!=tail && *it!='\n' ) {
                auto Ch = *it;
                if ( !inString && (Ch=='[' || Ch=='{') ) {
                    result += Ch;
                    tab += "  ";
                    result += '\n';
                    result += tab;
                } else if ( !inString && (Ch==']' || Ch=='}') ) {
                    result += '\n';
                    if ( tab.size()>=2 ) tab.resize(tab.size()-2);
                    result += tab;
                    result += Ch;
                } else if ( !inString && Ch==',' ) {
                    result += Ch;
                    result += '\n';
                    result += tab;
                } else if ( inString && Ch=='\\' && !nextIsEscape ) {
                    result += Ch;
                    nextIsEscape = true;
                } else if ( Ch=='"' ) {
                    result += Ch;
                    if ( nextIsEscape ) {
                        nextIsEscape = false;
                    } else {
                        inString = !inString;
                    }
                } else {
                    result += Ch;
                    nextIsEscape = false;
                }
                it ++;
            }
            if ( it == tail ) break;
            while ( it!=tail && *it=='\n' ) {
                it ++;
            }
            result += "\n";
            result += tab;
        }
        return result;
    }
    template <typename T>
    static string writeJson ( T value, TypeInfo * info, JsonPrintFlags flags ) {
        JsonWriter walker(flags);
        walker.walk(value, info);
        if ( uint32_t(flags) & uint32_t(JsonPrintFlags::human_readable) )
            return human_readable_json(walker.ss.str());
        return walker.ss.str();
    }

    string debug_json_value ( void * pX, TypeInfo * info, JsonPrintFlags flags ) {
        return writeJson((char *)pX, info, flags);
    }

    string debug_json_value ( vec4f value, TypeInfo * info, JsonPrintFlags flags ) {
        return writeJson(value, info, flags);
    }

    string debug_json_value ( void * pX, TypeInfo * info, bool humanReadable ) {
        return debug_json_value(pX, info, humanReadable ? JsonPrintFlags::human_readable : JsonPrintFlags::none);
    }

    string debug_json_value ( vec4f value, TypeInfo * info, bool humanReadable ) {
        return debug_json_value(value, info, humanReadable ? JsonPrintFlags::human_readable : JsonPrintFlags::none);
    }
}

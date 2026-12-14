#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/ast.h"
using namespace das;

namespace {

template <typename TT>
void checkWideVectorType ( Type bt, int size, int dim, Type laneType, const char * name, int laneSize = 4, bool tableKey = true ) {
    CHECK_EQ(sizeof(TT), size_t(size));
    CHECK_EQ(alignof(TT), size_t(16));
    CHECK_EQ(Type(ToBasicType<TT>::type), bt);
    auto t = new TypeDecl(bt, cppBindingLineInfo());
    CHECK_EQ(t->getSizeOf(), size);
    CHECK_EQ(t->getAlignOf(), 16);
    CHECK_FALSE(t->isRefType());
    CHECK_FALSE(t->isWorkhorseType());
    CHECK_EQ(t->isTableKeyType(), tableKey);
    CHECK_FALSE(t->isFoldable());
    CHECK(t->isPod());
    CHECK(t->isRawPod());
    CHECK(t->canCopy());
    CHECK(t->canMove());
    CHECK(t->canClone());
    CHECK(t->isLocal());
    CHECK(t->isNoHeapType());
    CHECK(t->canInitWithZero());
    CHECK(t->isWideVectorType());
    CHECK(t->isVectorType());
    CHECK_EQ(t->getVectorDim(), dim);
    CHECK_EQ(t->getVectorBaseType(), laneType);
    CHECK_EQ(TypeDecl::getVectorType(laneType, dim), bt);
    CHECK_EQ(t->getVectorFieldOffset(dim - 1), (dim - 1) * laneSize);
    CHECK_EQ(t->describe(), string(name));
    CHECK_EQ(nameToBasicType(name), bt);
    auto mangled = t->getMangledName();
    ModuleLibrary lib;
    MangledNameParser parser(cppBindingLineInfo());
    const char * ch = mangled.c_str();
    auto parsed = parser.parseTypeFromMangledName(ch, lib, nullptr);
    CHECK_EQ(*ch, 0);
    CHECK_EQ(parsed->baseType, bt);
}

}

TEST_CASE("wide vector base types") {
    gc_guard guard;
    SUBCASE("vfloat8")  { checkWideVectorType<vfloat8>(Type::tVFloat8, 32, 8, Type::tFloat, "vfloat8"); }
    SUBCASE("vfloat16") { checkWideVectorType<vfloat16>(Type::tVFloat16, 64, 16, Type::tFloat, "vfloat16"); }
    SUBCASE("vint8")    { checkWideVectorType<vint8>(Type::tVInt8, 32, 8, Type::tInt, "vint8"); }
    SUBCASE("vint16")   { checkWideVectorType<vint16>(Type::tVInt16, 64, 16, Type::tInt, "vint16"); }
    SUBCASE("vuint8")   { checkWideVectorType<vuint8>(Type::tVUInt8, 32, 8, Type::tUInt, "vuint8"); }
    SUBCASE("vuint16")  { checkWideVectorType<vuint16>(Type::tVUInt16, 64, 16, Type::tUInt, "vuint16"); }
    SUBCASE("byte32") { checkWideVectorType<byte32>(Type::tByte32, 32, 32, Type::tInt8, "byte32", 1, false); }
    SUBCASE("byte64") { checkWideVectorType<byte64>(Type::tByte64, 64, 64, Type::tInt8, "byte64", 1, false); }
    SUBCASE("ubyte32") { checkWideVectorType<ubyte32>(Type::tUByte32, 32, 32, Type::tUInt8, "ubyte32", 1, false); }
    SUBCASE("ubyte64") { checkWideVectorType<ubyte64>(Type::tUByte64, 64, 64, Type::tUInt8, "ubyte64", 1, false); }
    SUBCASE("short16") { checkWideVectorType<short16>(Type::tShort16, 32, 16, Type::tInt16, "short16", 2, false); }
    SUBCASE("short32") { checkWideVectorType<short32>(Type::tShort32, 64, 32, Type::tInt16, "short32", 2, false); }
    SUBCASE("ushort16") { checkWideVectorType<ushort16>(Type::tUShort16, 32, 16, Type::tUInt16, "ushort16", 2, false); }
    SUBCASE("ushort32") { checkWideVectorType<ushort32>(Type::tUShort32, 64, 32, Type::tUInt16, "ushort32", 2, false); }
    SUBCASE("half16") { checkWideVectorType<half16>(Type::tHalf16, 32, 16, Type::tFloat16, "half16", 2, false); }
    SUBCASE("half32") { checkWideVectorType<half32>(Type::tHalf32, 64, 32, Type::tFloat16, "half32", 2, false); }
}

TEST_CASE("isWideVectorType is exactly the wide vector tags") {
    gc_guard guard;
    CHECK_FALSE((new TypeDecl(Type::tFloat4, cppBindingLineInfo()))->isWideVectorType());
    CHECK_FALSE((new TypeDecl(Type::tUByte16, cppBindingLineInfo()))->isWideVectorType());
    CHECK_FALSE((new TypeDecl(Type::tHalf8, cppBindingLineInfo()))->isWideVectorType());
    CHECK_EQ(nameToBasicType("float4"), Type::tFloat4);
}

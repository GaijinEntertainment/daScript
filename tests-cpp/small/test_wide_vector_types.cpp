#include <doctest/doctest.h>
#include "daScript/daScript.h"
#include "daScript/ast/ast.h"
using namespace das;

namespace {

template <typename TT>
void checkWideVectorType ( Type bt, int size, int dim, Type laneType, const char * name ) {
    CHECK_EQ(sizeof(TT), size_t(size));
    CHECK_EQ(alignof(TT), size_t(16));
    CHECK_EQ(Type(ToBasicType<TT>::type), bt);
    auto t = new TypeDecl(bt, cppBindingLineInfo());
    CHECK_EQ(t->getSizeOf(), size);
    CHECK_EQ(t->getAlignOf(), 16);
    CHECK_FALSE(t->isRefType());
    CHECK_FALSE(t->isWorkhorseType());
    CHECK_FALSE(t->isTableKeyType());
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
    CHECK_EQ(t->getVectorFieldOffset(dim - 1), (dim - 1) * 4);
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
}

TEST_CASE("isWideVectorType is exactly the wide vector tags") {
    gc_guard guard;
    CHECK_FALSE((new TypeDecl(Type::tFloat4, cppBindingLineInfo()))->isWideVectorType());
    CHECK_FALSE((new TypeDecl(Type::tUByte16, cppBindingLineInfo()))->isWideVectorType());
    CHECK_FALSE((new TypeDecl(Type::tHalf8, cppBindingLineInfo()))->isWideVectorType());
    CHECK_EQ(nameToBasicType("float4"), Type::tFloat4);
}

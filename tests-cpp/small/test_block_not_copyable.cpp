#include "daScript/daScript.h"
#include <type_traits>

using namespace das;

static_assert(!std::is_copy_constructible<Block>::value, "a Block is valid only during the call it was passed to");
static_assert(!std::is_constructible<TBlock<void,int32_t>, const Block &>::value, "a Block is valid only during the call it was passed to");

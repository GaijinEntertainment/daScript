One of the fundamental (base) types of any type object.
No type specified (not void, not anything).
Auto-inferred type (auto)
Type alias.
Optional type (foo|bar|...)
Type declaration typedecl(expr...)
Type macro. $type_macro_name(args...)
Fake context type (used for internal purposes to pass context as argument to C++ functions)
Fake line info type (used for internal purposes to pass line info as argument to C++ functions)
Any argument type (only available for C++ interop functions, TypeInfo is provided)
Void type.
Boolean type.
8-bit integer type.
8-bit unsigned integer type.
16-bit integer type.
16-bit unsigned integer type.
64-bit integer type.
64-bit unsigned integer type.
32-bit integer type.
vector of 2 32-bit integers.
vector of 3 32-bit integers.
vector of 4 32-bit integers.
32-bit unsigned integer type.
vector of 2 32-bit unsigned integers.
vector of 3 32-bit unsigned integers.
vector of 4 32-bit unsigned integers.
32-bit floating point type.
vector of 2 32-bit floating point numbers.
vector of 3 32-bit floating point numbers.
vector of 4 32-bit floating point numbers.
64-bit floating point type.
32-bit range type, similar to vector of two 32-bit integers.
32-bit unsigned range type, similar to vector of two 32-bit unsigned integers.
64-bit range type, similar to vector of two 64-bit integers.
64-bit unsigned range type, similar to vector of two 64-bit unsigned integers.
String type.
Structure type.
Handle type (C++ type specified via annotation).
32-bit enumeration type.
8-bit enumeration type.
16-bit enumeration type.
64-bit enumeration type.
32-bit bitfield type.
8-bit bitfield type.
16-bit bitfield type.
64-bit bitfield type.
Pointer type.
Function type.
Lambda type.
Iterator type.
Array type.
Table type.
Block type.
Tuple type.
Variant type.
Fixed size array type (e.g. int[10]); element type in firstType, size in fixedDim.
Distinct nominal type (distinct Foo = int); AST-only, underlying type in firstType, entity in annotation.
IEEE-754 binary16 (fp16) scalar; the das name is float16, half is a builtin alias.
Packed fp16 vector of 2 lanes.
Packed fp16 vector of 3 lanes.
Packed fp16 vector of 4 lanes.
Packed fp16 vector of 8 lanes.
Packed int16 vector of 2 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed int16 vector of 3 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed int16 vector of 4 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed int16 vector of 8 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint16 vector of 2 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint16 vector of 3 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint16 vector of 4 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint16 vector of 8 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed int8 vector of 2 lanes (byte is signed; wrapping add, subtract and multiply, bit operations, converts).
Packed int8 vector of 3 lanes (byte is signed; wrapping add, subtract and multiply, bit operations, converts).
Packed int8 vector of 4 lanes (byte is signed; wrapping add, subtract and multiply, bit operations, converts).
Packed int8 vector of 8 lanes (byte is signed; wrapping add, subtract and multiply, bit operations, converts).
Packed int8 vector of 16 lanes (byte is signed; wrapping add, subtract and multiply, bit operations, converts).
Packed uint8 vector of 2 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint8 vector of 3 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint8 vector of 4 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint8 vector of 8 lanes (wrapping add, subtract and multiply, bit operations, converts).
Packed uint8 vector of 16 lanes (wrapping add, subtract and multiply, bit operations, converts).
Wide float vector of 8 lanes (32 bytes, passed by value).
Wide float vector of 16 lanes (64 bytes, passed by value).
Wide int vector of 8 lanes (32 bytes, passed by value).
Wide int vector of 16 lanes (64 bytes, passed by value).
Wide uint vector of 8 lanes (32 bytes, passed by value).
Wide uint vector of 16 lanes (64 bytes, passed by value).
Wide int8 vector of 32 lanes (32 bytes, passed by value; byte is signed).
Wide int8 vector of 64 lanes (64 bytes, passed by value; byte is signed).
Wide uint8 vector of 32 lanes (32 bytes, passed by value).
Wide uint8 vector of 64 lanes (64 bytes, passed by value).
Wide int16 vector of 16 lanes (32 bytes, passed by value).
Wide int16 vector of 32 lanes (64 bytes, passed by value).
Wide uint16 vector of 16 lanes (32 bytes, passed by value).
Wide uint16 vector of 32 lanes (64 bytes, passed by value).
Wide fp16 vector of 16 lanes (32 bytes, passed by value).
Wide fp16 vector of 32 lanes (64 bytes, passed by value).

# Module-cache records

## What a module-cache record's bytes are {#module-cache-record-bytes}

`module_builtin_ast_serialize.cpp` writes and reads one record per module. Every table below is
per record: it clears in `AstSerializer::clearNodeIds` at the end of each program, so no record
points into another and a reader that skipped one can still read the next. The file, module and
expression-class tables number from 1 and keep 0 for null, a fresh entry taking its number from
the table's size after its own insert; the string table numbers from 0, since a string is never
null; the type table's entries start at 3, after its three tags.

**Sizes.** A 32-bit value streams as an adaptive size - seven bits a byte, low bits first, the
high bit saying another byte follows, so one byte below 128, two below 16384, at most five
(`encodeAdaptiveSize32`, `serializeAdaptiveSize32`). Flags, offsets, indices, counts and table
numbers are all small, so a `uint32_t` and a zigzagged `int32_t` both stream that way, and a
64-bit value and a pair's halves stream as varints of the same kind, at most ten bytes
(`serializeAdaptiveUInt64`); only a record header's payload size keeps eight raw bytes, since the
writer backpatches it; a 32-bit
hash keeps a raw four-byte write, since a hash has no small end - an expression class's first
mention is the one. A record holds no `tag()` fields: the serializer's tags are `dtag`, which
only a debug build streams. Reading takes the bytes straight off the vector
storage while five are in reach and falls back to a checked byte-at-a-time read at the end of the
buffer. A field group encodes into one local buffer and writes once.

**Coding.** Inside a record those values do not stream as bytes. Three layers write a record,
each knowing only the one below it:

- `AstSerializer` (`module_builtin_ast_serialize.cpp`) walks the AST, keeps the record's tables
  described below and turns every field into a number: a node's distance, a string's or a type's
  rank among the last 256 used, a line info's few values. Every `DAS_SER_PROFILE` scope it opens
  is a scope in the coder too.
- `SerializeBits` (`ast_serialize_bits.h`) packs a group of small fields into one number first.
- `SerializeCoder` (`ast_serialize_coder.h`, `.cpp`) knows nothing of the AST: it codes numbers,
  string text and raw bytes inside named scopes. On a corrupt record it reads zeros from then on
  and reports the error through `error()`, which the serializer checks before it allocates from a
  read length, before it patches references and when the record ends. The record header in
  `ast_parse.cpp` stays plain bytes, outside the coder.

The coder codes each number with rANS against a static table picked by where it is written: its
position in its scope, under the scope's name, its parent's name and the scope's position in the
parent; an expression's scope is named by its class number. A number below 64 is its own symbol,
and a larger one its bit length and the bits below the leading one, raw. The writer counts each
context's symbols over the whole record and writes the context's table where the context is first
used: its symbols and their frequencies, at most 4096 slots, coded with small adaptive models. A
context with one symbol takes no coded bits after its table. The reader turns a table into a
lookup array, so a number is one lookup and one rANS step. Tables start fresh with every record, so
a reader that skipped one can still read the next. A string's first mention is 0, its length and
its bytes, each byte under the context of the byte before it; text of 4096 bytes or more goes to
the raw bits as is. A raw value of four bytes or more,
such as a hash or a float, goes to the raw bits as is. The record starts with the coded symbols'
length and the raw bits' length; the symbols follow, then the raw bits.

**Nodes.** Nodes are numbered in the order the record first mentions them, so a new node always
takes the next free number. A node number streams as its distance back from that next free number,
plus one: 0 is null, 1 is a new node, 2 the newest node so far, 3 the one before it. A reference to
a recent node takes one byte.

**Strings.** A string streams as its number in a per-record table, numbered from 0 in
first-mention order; a first mention is that number followed by the bytes. The table holds pointers to strings
that live in process memory for the record - the AST's own fields, which nothing changes while a
record is written or read - so neither side copies them and neither side looks into the storage.
A string with no home past the call goes through `serializeTemp`, which parks one copy in the
record's arena for the table to point at; the same name on any other type is the ordinary
operator, so a container element or a field of a local record streams through `serializeTemp`
whatever its type. The empty string is most of the occurrences, every unaliased `TypeDecl`
carrying one, so it answers from its own slot without hashing.

**Types.** A `TypeDecl` reference streams as 0 null, 1 a payload, 2 a shape reference, or 3 and up
a node the record already streamed, which the reader answers with the same pointer - a record reads back with the
sharing its writer had (`src/ast/ARCHITECTURE_GC.md#type-remap`). A node takes its number before
its payload: an inline same-module structure can hold that very node. Many types in
a record are copies of each other that differ only in where they were written - every `int`
argument, every `Foo` local. Two such types have the same shape: everything the
`TypeDecl` copy constructor copies except the line infos. A type
whose shape the record already wrote streams as 2, then how many types back the last one of that
shape is (counting every type written as 1 or 2, each after its own children), then its own line
infos. The reader copies that earlier type and sets the line infos
(`typeShapes`). Only a type with no child types and no expression in it streams as 2: the copy
of a child would be a new node, and a child its writer shared with another place would lose
that sharing on read, which a JIT library built from the parsed program depends on. A module
the reader builds
carries `fromModuleCache`, and `daslib/ast_verify` skips it, since its types are shared.

**Files and lines.** A `FileInfo` streams as its per-record number, the first mention carrying
the payload after the number; a record names its own few files, so the number is one byte. A file name under the
das root - a file info's and a module's own - streams as a 0x01 byte and the rest of the path from
the separator after the root: `/home/me/daslang/daslib/json.das` streams as `\x01/daslib/json.das`, and the reader puts
its own das root back in front. A record then names the same files wherever the root is. A
one-entry cache sits in front of the writer's map, because `LineInfo`s come in runs from one
file. A `LineInfo` codes as a few values against the previous line info of the record. The first
says how it relates to the previous one:

- 0, the same line info again - nothing follows;
- 1, the same line, and the span stays on it - the column's change and the span
  (`last_column - column`) follow;
- 2, the same file - the line's change, the extra line count, the column and the span follow;
- 3, another file - a flag for an empty line info, else the same fields as 2, and the file's
  number last.

A constant's value streams as the smallest of six shapes that hold its 16
bytes exactly - zero, one 32-bit lane, one lane repeated four times, the low 64 bits, one 64-bit
half repeated twice, or all four lanes - beside its four flags.

**Modules, expression classes, functions.** A `Module` and an expression class each stream as a
per-record number, the first mention carrying the module's name hash or the class's rtti hash and
every later one a byte; the reader keeps the hash beside the module it resolved, so a later
mention of a module the library lacks names it. Under `ignoreEmptyExternal` a module the library lacks reads as null;
outside that context a module the library cannot resolve fails the record. A reference to another
module's function, structure, enumeration or variable carries the way to find it - its module and
its name, or its name's hash - only at the record's first mention of it. A later mention is just
the node number, and the reader reuses what it found the first time (`readExternals`). A function
is found by the hash of its mangled name. A module parsed nameless renames itself on read, which
changes its mangled names, so its functions stream the full name instead.
A module's own function tables stream no keys: the reader computes each function's mangled
name from the function it has just read, again except in a module parsed nameless.
A function the module holds that is no das function - the proxy of an `[extern]` - has no
payload. The module's functions are followed by a list of registrations, each the place of a
function in the module's function table, the place of the annotation on it that registered the
proxy, and the proxy's node number; a reference to the proxy from the module's own record is the
node number (`src/ast/ARCHITECTURE.md#module-cache-read`).

**The storage.** The vector storage (`SerializationStorageVector`, `ast_serializer.h`) backs
every in-process stream. Writing grows the vector by doubling and counts the bytes in `writePos`,
so a field write is a bounds check and a store rather than a resize, and the serializer writes
and reads through it directly when the storage is that one. `flush()` trims the vector to the
bytes written and `serializeProgram` calls it at the end of every program, so `buffer` is exactly
the stream at a quiescent point; a storage that buffers ahead settles what it holds in its own
`flush()`.

/* A Bison parser, made by GNU Bison 3.8.2.  */

/* Bison implementation for Yacc-like parsers in C

   Copyright (C) 1984, 1989-1990, 2000-2015, 2018-2021 Free Software Foundation,
   Inc.

   This program is free software: you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation, either version 3 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program.  If not, see <https://www.gnu.org/licenses/>.  */

/* As a special exception, you may create a larger work that contains
   part or all of the Bison parser skeleton and distribute that work
   under terms of your choice, so long as that work isn't itself a
   parser generator using the skeleton or a modified version thereof
   as a parser skeleton.  Alternatively, if you modify or redistribute
   the parser skeleton itself, you may (at your option) remove this
   special exception, which will cause the skeleton and the resulting
   Bison output files to be licensed under the GNU General Public
   License without this special exception.

   This special exception was added by the Free Software Foundation in
   version 2.2 of Bison.  */

/* C LALR(1) parser skeleton written by Richard Stallman, by
   simplifying the original so-called "semantic" parser.  */

/* DO NOT RELY ON FEATURES THAT ARE NOT DOCUMENTED in the manual,
   especially those whose name start with YY_ or yy_.  They are
   private implementation details that can be changed or removed.  */

/* All symbols defined below should begin with yy or YY, to avoid
   infringing on user name space.  This should be done even for local
   variables, as they might otherwise be expanded by user macros.
   There are some unavoidable exceptions within include files to
   define necessary library symbols; they are noted "INFRINGES ON
   USER NAME SPACE" below.  */

/* Identify Bison output, and Bison version.  */
#define YYBISON 30802

/* Bison version string.  */
#define YYBISON_VERSION "3.8.2"

/* Skeleton name.  */
#define YYSKELETON_NAME "yacc.c"

/* Pure parsers.  */
#define YYPURE 2

/* Push parsers.  */
#define YYPUSH 0

/* Pull parsers.  */
#define YYPULL 1

/* Substitute the type names.  */
#define YYSTYPE         DAS_YYSTYPE
#define YYLTYPE         DAS_YYLTYPE
/* Substitute the variable and function names.  */
#define yyparse         das_yyparse
#define yylex           das_yylex
#define yyerror         das_yyerror
#define yydebug         das_yydebug
#define yynerrs         das_yynerrs

/* First part of user prologue.  */

    #include "daScript/misc/platform.h"
    #include "daScript/simulate/debug_info.h"
    #include "daScript/ast/compilation_errors.h"

    #ifdef _MSC_VER
    #pragma warning(disable:4262)
    #pragma warning(disable:4127)
    #pragma warning(disable:4702)
    #endif

    using namespace das;

    union DAS_YYSTYPE;
    struct DAS_YYLTYPE;

    #define YY_NO_UNISTD_H
    #include "lex.yy.h"

    #define yyalloc das_yyalloc
    #define yypcontext_t das_yypcontext_t
    #define yysymbol_kind_t das_yysymbol_kind_t

    void das_yyerror ( DAS_YYLTYPE * lloc, yyscan_t scanner, const string & error );
    void das_yyfatalerror ( DAS_YYLTYPE * lloc, yyscan_t scanner, const string & error, CompilationError cerr );
    int yylex ( DAS_YYSTYPE *lvalp, DAS_YYLTYPE *llocp, yyscan_t scanner );
    void yybegin ( const char * str );

    void das_yybegin_reader ( yyscan_t yyscanner );
    void das_yyend_reader ( yyscan_t yyscanner );
    void das_accept_sequence ( yyscan_t yyscanner, const char * seq, size_t seqLen, int lineNo, FileInfo * info );

    namespace das { class Module; }
    void das_collect_keywords ( das::Module * mod, yyscan_t yyscanner );

    void das_strfmt ( yyscan_t yyscanner );

    #undef yyextra
    #define yyextra (*((das::DasParserState **)(scanner)))


# ifndef YY_CAST
#  ifdef __cplusplus
#   define YY_CAST(Type, Val) static_cast<Type> (Val)
#   define YY_REINTERPRET_CAST(Type, Val) reinterpret_cast<Type> (Val)
#  else
#   define YY_CAST(Type, Val) ((Type) (Val))
#   define YY_REINTERPRET_CAST(Type, Val) ((Type) (Val))
#  endif
# endif
# ifndef YY_NULLPTR
#  if defined __cplusplus
#   if 201103L <= __cplusplus
#    define YY_NULLPTR nullptr
#   else
#    define YY_NULLPTR 0
#   endif
#  else
#   define YY_NULLPTR ((void*)0)
#  endif
# endif

#include "ds_parser.hpp"
/* Symbol kind.  */
enum yysymbol_kind_t
{
  YYSYMBOL_YYEMPTY = -2,
  YYSYMBOL_YYEOF = 0,                      /* "end of file"  */
  YYSYMBOL_YYerror = 1,                    /* error  */
  YYSYMBOL_YYUNDEF = 2,                    /* "invalid token"  */
  YYSYMBOL_LEXER_ERROR = 3,                /* "lexer error"  */
  YYSYMBOL_DAS_CAPTURE = 4,                /* "capture"  */
  YYSYMBOL_DAS_STRUCT = 5,                 /* "struct"  */
  YYSYMBOL_DAS_CLASS = 6,                  /* "class"  */
  YYSYMBOL_DAS_LET = 7,                    /* "let"  */
  YYSYMBOL_DAS_DEF = 8,                    /* "def"  */
  YYSYMBOL_DAS_WHILE = 9,                  /* "while"  */
  YYSYMBOL_DAS_IF = 10,                    /* "if"  */
  YYSYMBOL_DAS_STATIC_IF = 11,             /* "static_if"  */
  YYSYMBOL_DAS_ELSE = 12,                  /* "else"  */
  YYSYMBOL_DAS_FOR = 13,                   /* "for"  */
  YYSYMBOL_DAS_CATCH = 14,                 /* "recover"  */
  YYSYMBOL_DAS_TRUE = 15,                  /* "true"  */
  YYSYMBOL_DAS_FALSE = 16,                 /* "false"  */
  YYSYMBOL_DAS_NEWT = 17,                  /* "new"  */
  YYSYMBOL_DAS_TYPEINFO = 18,              /* "typeinfo"  */
  YYSYMBOL_DAS_TYPE = 19,                  /* "type"  */
  YYSYMBOL_DAS_IN = 20,                    /* "in"  */
  YYSYMBOL_DAS_IS = 21,                    /* "is"  */
  YYSYMBOL_DAS_AS = 22,                    /* "as"  */
  YYSYMBOL_DAS_ELIF = 23,                  /* "elif"  */
  YYSYMBOL_DAS_STATIC_ELIF = 24,           /* "static_elif"  */
  YYSYMBOL_DAS_ARRAY = 25,                 /* "array"  */
  YYSYMBOL_DAS_RETURN = 26,                /* "return"  */
  YYSYMBOL_DAS_NULL = 27,                  /* "null"  */
  YYSYMBOL_DAS_BREAK = 28,                 /* "break"  */
  YYSYMBOL_DAS_TRY = 29,                   /* "try"  */
  YYSYMBOL_DAS_OPTIONS = 30,               /* "options"  */
  YYSYMBOL_DAS_TABLE = 31,                 /* "table"  */
  YYSYMBOL_DAS_EXPECT = 32,                /* "expect"  */
  YYSYMBOL_DAS_CONST = 33,                 /* "const"  */
  YYSYMBOL_DAS_REQUIRE = 34,               /* "require"  */
  YYSYMBOL_DAS_OPERATOR = 35,              /* "operator"  */
  YYSYMBOL_DAS_ENUM = 36,                  /* "enum"  */
  YYSYMBOL_DAS_FINALLY = 37,               /* "finally"  */
  YYSYMBOL_DAS_DELETE = 38,                /* "delete"  */
  YYSYMBOL_DAS_DEREF = 39,                 /* "deref"  */
  YYSYMBOL_DAS_TYPEDEF = 40,               /* "typedef"  */
  YYSYMBOL_DAS_TYPEDECL = 41,              /* "typedecl"  */
  YYSYMBOL_DAS_WITH = 42,                  /* "with"  */
  YYSYMBOL_DAS_AKA = 43,                   /* "aka"  */
  YYSYMBOL_DAS_ASSUME = 44,                /* "assume"  */
  YYSYMBOL_DAS_CAST = 45,                  /* "cast"  */
  YYSYMBOL_DAS_OVERRIDE = 46,              /* "override"  */
  YYSYMBOL_DAS_ABSTRACT = 47,              /* "abstract"  */
  YYSYMBOL_DAS_UPCAST = 48,                /* "upcast"  */
  YYSYMBOL_DAS_ITERATOR = 49,              /* "iterator"  */
  YYSYMBOL_DAS_VAR = 50,                   /* "var"  */
  YYSYMBOL_DAS_ADDR = 51,                  /* "addr"  */
  YYSYMBOL_DAS_CONTINUE = 52,              /* "continue"  */
  YYSYMBOL_DAS_WHERE = 53,                 /* "where"  */
  YYSYMBOL_DAS_PASS = 54,                  /* "pass"  */
  YYSYMBOL_DAS_REINTERPRET = 55,           /* "reinterpret"  */
  YYSYMBOL_DAS_MODULE = 56,                /* "module"  */
  YYSYMBOL_DAS_PUBLIC = 57,                /* "public"  */
  YYSYMBOL_DAS_LABEL = 58,                 /* "label"  */
  YYSYMBOL_DAS_GOTO = 59,                  /* "goto"  */
  YYSYMBOL_DAS_IMPLICIT = 60,              /* "implicit"  */
  YYSYMBOL_DAS_EXPLICIT = 61,              /* "explicit"  */
  YYSYMBOL_DAS_SHARED = 62,                /* "shared"  */
  YYSYMBOL_DAS_PRIVATE = 63,               /* "private"  */
  YYSYMBOL_DAS_SMART_PTR = 64,             /* "smart_ptr"  */
  YYSYMBOL_DAS_UNSAFE = 65,                /* "unsafe"  */
  YYSYMBOL_DAS_INSCOPE = 66,               /* "inscope"  */
  YYSYMBOL_DAS_STATIC = 67,                /* "static"  */
  YYSYMBOL_DAS_FIXED_ARRAY = 68,           /* "fixed_array"  */
  YYSYMBOL_DAS_DEFAULT = 69,               /* "default"  */
  YYSYMBOL_DAS_UNINITIALIZED = 70,         /* "uninitialized"  */
  YYSYMBOL_DAS_TBOOL = 71,                 /* "bool"  */
  YYSYMBOL_DAS_TVOID = 72,                 /* "void"  */
  YYSYMBOL_DAS_TSTRING = 73,               /* "string"  */
  YYSYMBOL_DAS_TAUTO = 74,                 /* "auto"  */
  YYSYMBOL_DAS_TINT = 75,                  /* "int"  */
  YYSYMBOL_DAS_TINT2 = 76,                 /* "int2"  */
  YYSYMBOL_DAS_TINT3 = 77,                 /* "int3"  */
  YYSYMBOL_DAS_TINT4 = 78,                 /* "int4"  */
  YYSYMBOL_DAS_TUINT = 79,                 /* "uint"  */
  YYSYMBOL_DAS_TBITFIELD = 80,             /* "bitfield"  */
  YYSYMBOL_DAS_TUINT2 = 81,                /* "uint2"  */
  YYSYMBOL_DAS_TUINT3 = 82,                /* "uint3"  */
  YYSYMBOL_DAS_TUINT4 = 83,                /* "uint4"  */
  YYSYMBOL_DAS_TFLOAT = 84,                /* "float"  */
  YYSYMBOL_DAS_TFLOAT2 = 85,               /* "float2"  */
  YYSYMBOL_DAS_TFLOAT3 = 86,               /* "float3"  */
  YYSYMBOL_DAS_TFLOAT4 = 87,               /* "float4"  */
  YYSYMBOL_DAS_TRANGE = 88,                /* "range"  */
  YYSYMBOL_DAS_TURANGE = 89,               /* "urange"  */
  YYSYMBOL_DAS_TRANGE64 = 90,              /* "range64"  */
  YYSYMBOL_DAS_TURANGE64 = 91,             /* "urange64"  */
  YYSYMBOL_DAS_TBLOCK = 92,                /* "block"  */
  YYSYMBOL_DAS_TINT64 = 93,                /* "int64"  */
  YYSYMBOL_DAS_TUINT64 = 94,               /* "uint64"  */
  YYSYMBOL_DAS_TDOUBLE = 95,               /* "double"  */
  YYSYMBOL_DAS_TFUNCTION = 96,             /* "function"  */
  YYSYMBOL_DAS_TLAMBDA = 97,               /* "lambda"  */
  YYSYMBOL_DAS_TINT8 = 98,                 /* "int8"  */
  YYSYMBOL_DAS_TUINT8 = 99,                /* "uint8"  */
  YYSYMBOL_DAS_TINT16 = 100,               /* "int16"  */
  YYSYMBOL_DAS_TUINT16 = 101,              /* "uint16"  */
  YYSYMBOL_DAS_TFLOAT16 = 102,             /* "float16"  */
  YYSYMBOL_DAS_THALF2 = 103,               /* "half2"  */
  YYSYMBOL_DAS_THALF3 = 104,               /* "half3"  */
  YYSYMBOL_DAS_THALF4 = 105,               /* "half4"  */
  YYSYMBOL_DAS_THALF8 = 106,               /* "half8"  */
  YYSYMBOL_DAS_TSHORT2 = 107,              /* "short2"  */
  YYSYMBOL_DAS_TSHORT3 = 108,              /* "short3"  */
  YYSYMBOL_DAS_TSHORT4 = 109,              /* "short4"  */
  YYSYMBOL_DAS_TSHORT8 = 110,              /* "short8"  */
  YYSYMBOL_DAS_TUSHORT2 = 111,             /* "ushort2"  */
  YYSYMBOL_DAS_TUSHORT3 = 112,             /* "ushort3"  */
  YYSYMBOL_DAS_TUSHORT4 = 113,             /* "ushort4"  */
  YYSYMBOL_DAS_TUSHORT8 = 114,             /* "ushort8"  */
  YYSYMBOL_DAS_TBYTE2 = 115,               /* "byte2"  */
  YYSYMBOL_DAS_TBYTE3 = 116,               /* "byte3"  */
  YYSYMBOL_DAS_TBYTE4 = 117,               /* "byte4"  */
  YYSYMBOL_DAS_TBYTE8 = 118,               /* "byte8"  */
  YYSYMBOL_DAS_TBYTE16 = 119,              /* "byte16"  */
  YYSYMBOL_DAS_TUBYTE2 = 120,              /* "ubyte2"  */
  YYSYMBOL_DAS_TUBYTE3 = 121,              /* "ubyte3"  */
  YYSYMBOL_DAS_TUBYTE4 = 122,              /* "ubyte4"  */
  YYSYMBOL_DAS_TUBYTE8 = 123,              /* "ubyte8"  */
  YYSYMBOL_DAS_TUBYTE16 = 124,             /* "ubyte16"  */
  YYSYMBOL_DAS_TVFLOAT8 = 125,             /* "vfloat8"  */
  YYSYMBOL_DAS_TVFLOAT16 = 126,            /* "vfloat16"  */
  YYSYMBOL_DAS_TVINT8 = 127,               /* "vint8"  */
  YYSYMBOL_DAS_TVINT16 = 128,              /* "vint16"  */
  YYSYMBOL_DAS_TVUINT8 = 129,              /* "vuint8"  */
  YYSYMBOL_DAS_TVUINT16 = 130,             /* "vuint16"  */
  YYSYMBOL_DAS_TBYTE32 = 131,              /* "byte32"  */
  YYSYMBOL_DAS_TBYTE64 = 132,              /* "byte64"  */
  YYSYMBOL_DAS_TUBYTE32 = 133,             /* "ubyte32"  */
  YYSYMBOL_DAS_TUBYTE64 = 134,             /* "ubyte64"  */
  YYSYMBOL_DAS_TSHORT16 = 135,             /* "short16"  */
  YYSYMBOL_DAS_TSHORT32 = 136,             /* "short32"  */
  YYSYMBOL_DAS_TUSHORT16 = 137,            /* "ushort16"  */
  YYSYMBOL_DAS_TUSHORT32 = 138,            /* "ushort32"  */
  YYSYMBOL_DAS_THALF16 = 139,              /* "half16"  */
  YYSYMBOL_DAS_THALF32 = 140,              /* "half32"  */
  YYSYMBOL_DAS_TTUPLE = 141,               /* "tuple"  */
  YYSYMBOL_DAS_TVARIANT = 142,             /* "variant"  */
  YYSYMBOL_DAS_GENERATOR = 143,            /* "generator"  */
  YYSYMBOL_DAS_YIELD = 144,                /* "yield"  */
  YYSYMBOL_DAS_SEALED = 145,               /* "sealed"  */
  YYSYMBOL_DAS_TEMPLATE = 146,             /* "template"  */
  YYSYMBOL_ADDEQU = 147,                   /* "+="  */
  YYSYMBOL_SUBEQU = 148,                   /* "-="  */
  YYSYMBOL_DIVEQU = 149,                   /* "/="  */
  YYSYMBOL_MULEQU = 150,                   /* "*="  */
  YYSYMBOL_MODEQU = 151,                   /* "%="  */
  YYSYMBOL_ANDEQU = 152,                   /* "&="  */
  YYSYMBOL_OREQU = 153,                    /* "|="  */
  YYSYMBOL_XOREQU = 154,                   /* "^="  */
  YYSYMBOL_SHL = 155,                      /* "<<"  */
  YYSYMBOL_SHR = 156,                      /* ">>"  */
  YYSYMBOL_ADDADD = 157,                   /* "++"  */
  YYSYMBOL_SUBSUB = 158,                   /* "--"  */
  YYSYMBOL_LEEQU = 159,                    /* "<="  */
  YYSYMBOL_SHLEQU = 160,                   /* "<<="  */
  YYSYMBOL_SHREQU = 161,                   /* ">>="  */
  YYSYMBOL_GREQU = 162,                    /* ">="  */
  YYSYMBOL_EQUEQU = 163,                   /* "=="  */
  YYSYMBOL_NOTEQU = 164,                   /* "!="  */
  YYSYMBOL_RARROW = 165,                   /* "->"  */
  YYSYMBOL_LARROW = 166,                   /* "<-"  */
  YYSYMBOL_QQ = 167,                       /* "??"  */
  YYSYMBOL_QDOT = 168,                     /* "?."  */
  YYSYMBOL_QBRA = 169,                     /* "?["  */
  YYSYMBOL_LPIPE = 170,                    /* "<|"  */
  YYSYMBOL_LBPIPE = 171,                   /* " <|"  */
  YYSYMBOL_LLPIPE = 172,                   /* "$ <|"  */
  YYSYMBOL_LAPIPE = 173,                   /* "@ <|"  */
  YYSYMBOL_LFPIPE = 174,                   /* "@@ <|"  */
  YYSYMBOL_RPIPE = 175,                    /* "|>"  */
  YYSYMBOL_CLONEEQU = 176,                 /* ":="  */
  YYSYMBOL_ROTL = 177,                     /* "<<<"  */
  YYSYMBOL_ROTR = 178,                     /* ">>>"  */
  YYSYMBOL_ROTLEQU = 179,                  /* "<<<="  */
  YYSYMBOL_ROTREQU = 180,                  /* ">>>="  */
  YYSYMBOL_MAPTO = 181,                    /* "=>"  */
  YYSYMBOL_COLCOL = 182,                   /* "::"  */
  YYSYMBOL_ANDAND = 183,                   /* "&&"  */
  YYSYMBOL_OROR = 184,                     /* "||"  */
  YYSYMBOL_XORXOR = 185,                   /* "^^"  */
  YYSYMBOL_ANDANDEQU = 186,                /* "&&="  */
  YYSYMBOL_OROREQU = 187,                  /* "||="  */
  YYSYMBOL_XORXOREQU = 188,                /* "^^="  */
  YYSYMBOL_DOTDOT = 189,                   /* ".."  */
  YYSYMBOL_MTAG_E = 190,                   /* "$$"  */
  YYSYMBOL_MTAG_I = 191,                   /* "$i"  */
  YYSYMBOL_MTAG_V = 192,                   /* "$v"  */
  YYSYMBOL_MTAG_B = 193,                   /* "$b"  */
  YYSYMBOL_MTAG_A = 194,                   /* "$a"  */
  YYSYMBOL_MTAG_T = 195,                   /* "$t"  */
  YYSYMBOL_MTAG_C = 196,                   /* "$c"  */
  YYSYMBOL_MTAG_F = 197,                   /* "$f"  */
  YYSYMBOL_MTAG_DOTDOTDOT = 198,           /* "..."  */
  YYSYMBOL_BRABRAB = 199,                  /* "[["  */
  YYSYMBOL_BRACBRB = 200,                  /* "[{"  */
  YYSYMBOL_CBRCBRB = 201,                  /* "{{"  */
  YYSYMBOL_OPEN_BRACE = 202,               /* "new scope"  */
  YYSYMBOL_CLOSE_BRACE = 203,              /* "close scope"  */
  YYSYMBOL_SEMICOLON = 204,                /* "end of line"  */
  YYSYMBOL_INTEGER = 205,                  /* "integer constant"  */
  YYSYMBOL_LONG_INTEGER = 206,             /* "long integer constant"  */
  YYSYMBOL_LONG_INTEGER_MIN = 207,         /* "int64 minimum magnitude (requires minus)"  */
  YYSYMBOL_UNSIGNED_INTEGER = 208,         /* "unsigned integer constant"  */
  YYSYMBOL_UNSIGNED_LONG_INTEGER = 209,    /* "unsigned long integer constant"  */
  YYSYMBOL_UNSIGNED_INT8 = 210,            /* "unsigned int8 constant"  */
  YYSYMBOL_DAS_FLOAT = 211,                /* "floating point constant"  */
  YYSYMBOL_DAS_FLOAT16_CONST = 212,        /* "float16 constant"  */
  YYSYMBOL_DOUBLE = 213,                   /* "double constant"  */
  YYSYMBOL_NAME = 214,                     /* "name"  */
  YYSYMBOL_KEYWORD = 215,                  /* "keyword"  */
  YYSYMBOL_TYPE_FUNCTION = 216,            /* "type function"  */
  YYSYMBOL_BEGIN_STRING = 217,             /* "start of the string"  */
  YYSYMBOL_STRING_CHARACTER = 218,         /* STRING_CHARACTER  */
  YYSYMBOL_STRING_CHARACTER_ESC = 219,     /* STRING_CHARACTER_ESC  */
  YYSYMBOL_END_STRING = 220,               /* "end of the string"  */
  YYSYMBOL_BEGIN_STRING_EXPR = 221,        /* "{"  */
  YYSYMBOL_END_STRING_EXPR = 222,          /* "}"  */
  YYSYMBOL_END_OF_READ = 223,              /* "end of failed eader macro"  */
  YYSYMBOL_224_begin_of_code_block_ = 224, /* "begin of code block"  */
  YYSYMBOL_225_end_of_code_block_ = 225,   /* "end of code block"  */
  YYSYMBOL_226_end_of_expression_ = 226,   /* "end of expression"  */
  YYSYMBOL_SEMICOLON_CUR_CUR = 227,        /* ";}}"  */
  YYSYMBOL_SEMICOLON_CUR_SQR = 228,        /* ";}]"  */
  YYSYMBOL_SEMICOLON_SQR_SQR = 229,        /* ";]]"  */
  YYSYMBOL_COMMA_SQR_SQR = 230,            /* ",]]"  */
  YYSYMBOL_COMMA_CUR_SQR = 231,            /* ",}]"  */
  YYSYMBOL_232_ = 232,                     /* ','  */
  YYSYMBOL_233_ = 233,                     /* '='  */
  YYSYMBOL_234_ = 234,                     /* '?'  */
  YYSYMBOL_235_ = 235,                     /* ':'  */
  YYSYMBOL_236_ = 236,                     /* '|'  */
  YYSYMBOL_237_ = 237,                     /* '^'  */
  YYSYMBOL_238_ = 238,                     /* '&'  */
  YYSYMBOL_239_ = 239,                     /* '<'  */
  YYSYMBOL_240_ = 240,                     /* '>'  */
  YYSYMBOL_241_ = 241,                     /* '-'  */
  YYSYMBOL_242_ = 242,                     /* '+'  */
  YYSYMBOL_243_ = 243,                     /* '*'  */
  YYSYMBOL_244_ = 244,                     /* '/'  */
  YYSYMBOL_245_ = 245,                     /* '%'  */
  YYSYMBOL_UNARY_MINUS = 246,              /* UNARY_MINUS  */
  YYSYMBOL_UNARY_PLUS = 247,               /* UNARY_PLUS  */
  YYSYMBOL_248_ = 248,                     /* '~'  */
  YYSYMBOL_249_ = 249,                     /* '!'  */
  YYSYMBOL_PRE_INC = 250,                  /* PRE_INC  */
  YYSYMBOL_PRE_DEC = 251,                  /* PRE_DEC  */
  YYSYMBOL_POST_INC = 252,                 /* POST_INC  */
  YYSYMBOL_POST_DEC = 253,                 /* POST_DEC  */
  YYSYMBOL_DEREF = 254,                    /* DEREF  */
  YYSYMBOL_255_ = 255,                     /* '.'  */
  YYSYMBOL_256_ = 256,                     /* '['  */
  YYSYMBOL_257_ = 257,                     /* ']'  */
  YYSYMBOL_258_ = 258,                     /* '('  */
  YYSYMBOL_259_ = 259,                     /* ')'  */
  YYSYMBOL_260_ = 260,                     /* '$'  */
  YYSYMBOL_261_ = 261,                     /* '@'  */
  YYSYMBOL_262_ = 262,                     /* '#'  */
  YYSYMBOL_YYACCEPT = 263,                 /* $accept  */
  YYSYMBOL_program = 264,                  /* program  */
  YYSYMBOL_top_level_reader_macro = 265,   /* top_level_reader_macro  */
  YYSYMBOL_optional_public_or_private_module = 266, /* optional_public_or_private_module  */
  YYSYMBOL_module_name = 267,              /* module_name  */
  YYSYMBOL_optional_not_required = 268,    /* optional_not_required  */
  YYSYMBOL_module_declaration = 269,       /* module_declaration  */
  YYSYMBOL_character_sequence = 270,       /* character_sequence  */
  YYSYMBOL_string_constant = 271,          /* string_constant  */
  YYSYMBOL_format_string = 272,            /* format_string  */
  YYSYMBOL_optional_format_string = 273,   /* optional_format_string  */
  YYSYMBOL_274_1 = 274,                    /* $@1  */
  YYSYMBOL_string_builder_body = 275,      /* string_builder_body  */
  YYSYMBOL_string_builder = 276,           /* string_builder  */
  YYSYMBOL_reader_character_sequence = 277, /* reader_character_sequence  */
  YYSYMBOL_expr_reader = 278,              /* expr_reader  */
  YYSYMBOL_279_2 = 279,                    /* $@2  */
  YYSYMBOL_options_declaration = 280,      /* options_declaration  */
  YYSYMBOL_require_declaration = 281,      /* require_declaration  */
  YYSYMBOL_keyword_or_name = 282,          /* keyword_or_name  */
  YYSYMBOL_require_module_name = 283,      /* require_module_name  */
  YYSYMBOL_require_module = 284,           /* require_module  */
  YYSYMBOL_is_public_module = 285,         /* is_public_module  */
  YYSYMBOL_expect_declaration = 286,       /* expect_declaration  */
  YYSYMBOL_expect_list = 287,              /* expect_list  */
  YYSYMBOL_expect_error = 288,             /* expect_error  */
  YYSYMBOL_expression_label = 289,         /* expression_label  */
  YYSYMBOL_expression_goto = 290,          /* expression_goto  */
  YYSYMBOL_elif_or_static_elif = 291,      /* elif_or_static_elif  */
  YYSYMBOL_expression_else = 292,          /* expression_else  */
  YYSYMBOL_semicolon = 293,                /* semicolon  */
  YYSYMBOL_if_or_static_if = 294,          /* if_or_static_if  */
  YYSYMBOL_expression_else_one_liner = 295, /* expression_else_one_liner  */
  YYSYMBOL_296_3 = 296,                    /* $@3  */
  YYSYMBOL_expression_if_one_liner = 297,  /* expression_if_one_liner  */
  YYSYMBOL_expression_if_then_else = 298,  /* expression_if_then_else  */
  YYSYMBOL_299_4 = 299,                    /* $@4  */
  YYSYMBOL_expression_for_loop = 300,      /* expression_for_loop  */
  YYSYMBOL_301_5 = 301,                    /* $@5  */
  YYSYMBOL_expression_unsafe = 302,        /* expression_unsafe  */
  YYSYMBOL_expression_while_loop = 303,    /* expression_while_loop  */
  YYSYMBOL_expression_with = 304,          /* expression_with  */
  YYSYMBOL_expression_with_alias = 305,    /* expression_with_alias  */
  YYSYMBOL_306_6 = 306,                    /* $@6  */
  YYSYMBOL_307_7 = 307,                    /* $@7  */
  YYSYMBOL_annotation_argument_value = 308, /* annotation_argument_value  */
  YYSYMBOL_annotation_argument_value_list = 309, /* annotation_argument_value_list  */
  YYSYMBOL_annotation_argument_name = 310, /* annotation_argument_name  */
  YYSYMBOL_annotation_argument = 311,      /* annotation_argument  */
  YYSYMBOL_annotation_argument_list = 312, /* annotation_argument_list  */
  YYSYMBOL_metadata_argument_list = 313,   /* metadata_argument_list  */
  YYSYMBOL_annotation_declaration_name = 314, /* annotation_declaration_name  */
  YYSYMBOL_annotation_declaration_basic = 315, /* annotation_declaration_basic  */
  YYSYMBOL_annotation_declaration = 316,   /* annotation_declaration  */
  YYSYMBOL_annotation_list = 317,          /* annotation_list  */
  YYSYMBOL_optional_annotation_list = 318, /* optional_annotation_list  */
  YYSYMBOL_optional_function_argument_list = 319, /* optional_function_argument_list  */
  YYSYMBOL_optional_function_type = 320,   /* optional_function_type  */
  YYSYMBOL_function_name = 321,            /* function_name  */
  YYSYMBOL_optional_template = 322,        /* optional_template  */
  YYSYMBOL_global_function_declaration = 323, /* global_function_declaration  */
  YYSYMBOL_optional_public_or_private_function = 324, /* optional_public_or_private_function  */
  YYSYMBOL_function_declaration_header = 325, /* function_declaration_header  */
  YYSYMBOL_function_declaration = 326,     /* function_declaration  */
  YYSYMBOL_327_8 = 327,                    /* $@8  */
  YYSYMBOL_open_block = 328,               /* open_block  */
  YYSYMBOL_close_block = 329,              /* close_block  */
  YYSYMBOL_expression_block = 330,         /* expression_block  */
  YYSYMBOL_expr_call_pipe = 331,           /* expr_call_pipe  */
  YYSYMBOL_expression_any = 332,           /* expression_any  */
  YYSYMBOL_expressions = 333,              /* expressions  */
  YYSYMBOL_expr_keyword = 334,             /* expr_keyword  */
  YYSYMBOL_optional_expr_list = 335,       /* optional_expr_list  */
  YYSYMBOL_optional_expr_list_in_braces = 336, /* optional_expr_list_in_braces  */
  YYSYMBOL_optional_expr_map_tuple_list = 337, /* optional_expr_map_tuple_list  */
  YYSYMBOL_type_declaration_no_options_list = 338, /* type_declaration_no_options_list  */
  YYSYMBOL_expression_keyword = 339,       /* expression_keyword  */
  YYSYMBOL_340_9 = 340,                    /* $@9  */
  YYSYMBOL_341_10 = 341,                   /* $@10  */
  YYSYMBOL_342_11 = 342,                   /* $@11  */
  YYSYMBOL_343_12 = 343,                   /* $@12  */
  YYSYMBOL_expr_pipe = 344,                /* expr_pipe  */
  YYSYMBOL_name_in_namespace = 345,        /* name_in_namespace  */
  YYSYMBOL_expression_delete = 346,        /* expression_delete  */
  YYSYMBOL_new_type_declaration = 347,     /* new_type_declaration  */
  YYSYMBOL_348_13 = 348,                   /* $@13  */
  YYSYMBOL_349_14 = 349,                   /* $@14  */
  YYSYMBOL_expr_new = 350,                 /* expr_new  */
  YYSYMBOL_expression_break = 351,         /* expression_break  */
  YYSYMBOL_expression_continue = 352,      /* expression_continue  */
  YYSYMBOL_expression_return_no_pipe = 353, /* expression_return_no_pipe  */
  YYSYMBOL_expression_return = 354,        /* expression_return  */
  YYSYMBOL_expression_yield_no_pipe = 355, /* expression_yield_no_pipe  */
  YYSYMBOL_expression_yield = 356,         /* expression_yield  */
  YYSYMBOL_expression_try_catch = 357,     /* expression_try_catch  */
  YYSYMBOL_kwd_let_var_or_nothing = 358,   /* kwd_let_var_or_nothing  */
  YYSYMBOL_kwd_let = 359,                  /* kwd_let  */
  YYSYMBOL_optional_in_scope = 360,        /* optional_in_scope  */
  YYSYMBOL_tuple_expansion = 361,          /* tuple_expansion  */
  YYSYMBOL_tuple_expansion_variable_declaration = 362, /* tuple_expansion_variable_declaration  */
  YYSYMBOL_expression_let = 363,           /* expression_let  */
  YYSYMBOL_expr_cast = 364,                /* expr_cast  */
  YYSYMBOL_365_15 = 365,                   /* $@15  */
  YYSYMBOL_366_16 = 366,                   /* $@16  */
  YYSYMBOL_367_17 = 367,                   /* $@17  */
  YYSYMBOL_368_18 = 368,                   /* $@18  */
  YYSYMBOL_369_19 = 369,                   /* $@19  */
  YYSYMBOL_370_20 = 370,                   /* $@20  */
  YYSYMBOL_expr_type_decl = 371,           /* expr_type_decl  */
  YYSYMBOL_372_21 = 372,                   /* $@21  */
  YYSYMBOL_373_22 = 373,                   /* $@22  */
  YYSYMBOL_expr_type_info = 374,           /* expr_type_info  */
  YYSYMBOL_expr_list = 375,                /* expr_list  */
  YYSYMBOL_block_or_simple_block = 376,    /* block_or_simple_block  */
  YYSYMBOL_block_or_lambda = 377,          /* block_or_lambda  */
  YYSYMBOL_capture_entry = 378,            /* capture_entry  */
  YYSYMBOL_capture_list = 379,             /* capture_list  */
  YYSYMBOL_optional_capture_list = 380,    /* optional_capture_list  */
  YYSYMBOL_expr_block = 381,               /* expr_block  */
  YYSYMBOL_expr_full_block = 382,          /* expr_full_block  */
  YYSYMBOL_expr_full_block_assumed_piped = 383, /* expr_full_block_assumed_piped  */
  YYSYMBOL_384_23 = 384,                   /* $@23  */
  YYSYMBOL_expr_numeric_const = 385,       /* expr_numeric_const  */
  YYSYMBOL_expr_assign = 386,              /* expr_assign  */
  YYSYMBOL_expr_assign_pipe_right = 387,   /* expr_assign_pipe_right  */
  YYSYMBOL_expr_assign_pipe = 388,         /* expr_assign_pipe  */
  YYSYMBOL_expr_named_call = 389,          /* expr_named_call  */
  YYSYMBOL_expr_method_call = 390,         /* expr_method_call  */
  YYSYMBOL_func_addr_name = 391,           /* func_addr_name  */
  YYSYMBOL_func_addr_expr = 392,           /* func_addr_expr  */
  YYSYMBOL_393_24 = 393,                   /* $@24  */
  YYSYMBOL_394_25 = 394,                   /* $@25  */
  YYSYMBOL_395_26 = 395,                   /* $@26  */
  YYSYMBOL_396_27 = 396,                   /* $@27  */
  YYSYMBOL_expr_field = 397,               /* expr_field  */
  YYSYMBOL_398_28 = 398,                   /* $@28  */
  YYSYMBOL_399_29 = 399,                   /* $@29  */
  YYSYMBOL_expr_call = 400,                /* expr_call  */
  YYSYMBOL_expr = 401,                     /* expr  */
  YYSYMBOL_402_30 = 402,                   /* $@30  */
  YYSYMBOL_403_31 = 403,                   /* $@31  */
  YYSYMBOL_404_32 = 404,                   /* $@32  */
  YYSYMBOL_405_33 = 405,                   /* $@33  */
  YYSYMBOL_406_34 = 406,                   /* $@34  */
  YYSYMBOL_407_35 = 407,                   /* $@35  */
  YYSYMBOL_expr_mtag = 408,                /* expr_mtag  */
  YYSYMBOL_optional_field_annotation = 409, /* optional_field_annotation  */
  YYSYMBOL_optional_override = 410,        /* optional_override  */
  YYSYMBOL_optional_constant = 411,        /* optional_constant  */
  YYSYMBOL_optional_public_or_private_member_variable = 412, /* optional_public_or_private_member_variable  */
  YYSYMBOL_optional_static_member_variable = 413, /* optional_static_member_variable  */
  YYSYMBOL_structure_variable_declaration = 414, /* structure_variable_declaration  */
  YYSYMBOL_struct_variable_declaration_list = 415, /* struct_variable_declaration_list  */
  YYSYMBOL_416_36 = 416,                   /* $@36  */
  YYSYMBOL_417_37 = 417,                   /* $@37  */
  YYSYMBOL_418_38 = 418,                   /* $@38  */
  YYSYMBOL_419_39 = 419,                   /* $@39  */
  YYSYMBOL_function_argument_declaration_no_type = 420, /* function_argument_declaration_no_type  */
  YYSYMBOL_function_argument_declaration_type = 421, /* function_argument_declaration_type  */
  YYSYMBOL_function_argument_list = 422,   /* function_argument_list  */
  YYSYMBOL_tuple_type = 423,               /* tuple_type  */
  YYSYMBOL_tuple_type_list = 424,          /* tuple_type_list  */
  YYSYMBOL_tuple_alias_type_list = 425,    /* tuple_alias_type_list  */
  YYSYMBOL_variant_type = 426,             /* variant_type  */
  YYSYMBOL_variant_type_list = 427,        /* variant_type_list  */
  YYSYMBOL_variant_alias_type_list = 428,  /* variant_alias_type_list  */
  YYSYMBOL_copy_or_move = 429,             /* copy_or_move  */
  YYSYMBOL_variable_declaration_no_type = 430, /* variable_declaration_no_type  */
  YYSYMBOL_variable_declaration_type = 431, /* variable_declaration_type  */
  YYSYMBOL_variable_declaration = 432,     /* variable_declaration  */
  YYSYMBOL_copy_or_move_or_clone = 433,    /* copy_or_move_or_clone  */
  YYSYMBOL_optional_ref = 434,             /* optional_ref  */
  YYSYMBOL_let_variable_name_with_pos_list = 435, /* let_variable_name_with_pos_list  */
  YYSYMBOL_let_variable_declaration = 436, /* let_variable_declaration  */
  YYSYMBOL_global_variable_declaration_list = 437, /* global_variable_declaration_list  */
  YYSYMBOL_438_40 = 438,                   /* $@40  */
  YYSYMBOL_optional_shared = 439,          /* optional_shared  */
  YYSYMBOL_optional_public_or_private_variable = 440, /* optional_public_or_private_variable  */
  YYSYMBOL_global_let = 441,               /* global_let  */
  YYSYMBOL_442_41 = 442,                   /* $@41  */
  YYSYMBOL_enum_list = 443,                /* enum_list  */
  YYSYMBOL_optional_public_or_private_alias = 444, /* optional_public_or_private_alias  */
  YYSYMBOL_single_alias = 445,             /* single_alias  */
  YYSYMBOL_446_42 = 446,                   /* $@42  */
  YYSYMBOL_alias_list = 447,               /* alias_list  */
  YYSYMBOL_alias_declaration = 448,        /* alias_declaration  */
  YYSYMBOL_449_43 = 449,                   /* $@43  */
  YYSYMBOL_optional_public_or_private_enum = 450, /* optional_public_or_private_enum  */
  YYSYMBOL_enum_name = 451,                /* enum_name  */
  YYSYMBOL_enum_declaration = 452,         /* enum_declaration  */
  YYSYMBOL_453_44 = 453,                   /* $@44  */
  YYSYMBOL_454_45 = 454,                   /* $@45  */
  YYSYMBOL_455_46 = 455,                   /* $@46  */
  YYSYMBOL_456_47 = 456,                   /* $@47  */
  YYSYMBOL_optional_structure_parent = 457, /* optional_structure_parent  */
  YYSYMBOL_optional_sealed = 458,          /* optional_sealed  */
  YYSYMBOL_structure_name = 459,           /* structure_name  */
  YYSYMBOL_class_or_struct = 460,          /* class_or_struct  */
  YYSYMBOL_optional_public_or_private_structure = 461, /* optional_public_or_private_structure  */
  YYSYMBOL_optional_struct_variable_declaration_list = 462, /* optional_struct_variable_declaration_list  */
  YYSYMBOL_structure_declaration = 463,    /* structure_declaration  */
  YYSYMBOL_464_48 = 464,                   /* $@48  */
  YYSYMBOL_465_49 = 465,                   /* $@49  */
  YYSYMBOL_variable_name_with_pos_list = 466, /* variable_name_with_pos_list  */
  YYSYMBOL_basic_type_declaration = 467,   /* basic_type_declaration  */
  YYSYMBOL_enum_basic_type_declaration = 468, /* enum_basic_type_declaration  */
  YYSYMBOL_structure_type_declaration = 469, /* structure_type_declaration  */
  YYSYMBOL_auto_type_declaration = 470,    /* auto_type_declaration  */
  YYSYMBOL_bitfield_bits = 471,            /* bitfield_bits  */
  YYSYMBOL_bitfield_alias_bits = 472,      /* bitfield_alias_bits  */
  YYSYMBOL_bitfield_basic_type_declaration = 473, /* bitfield_basic_type_declaration  */
  YYSYMBOL_bitfield_type_declaration = 474, /* bitfield_type_declaration  */
  YYSYMBOL_475_50 = 475,                   /* $@50  */
  YYSYMBOL_476_51 = 476,                   /* $@51  */
  YYSYMBOL_c_or_s = 477,                   /* c_or_s  */
  YYSYMBOL_table_type_pair = 478,          /* table_type_pair  */
  YYSYMBOL_dim_list = 479,                 /* dim_list  */
  YYSYMBOL_type_declaration_no_options = 480, /* type_declaration_no_options  */
  YYSYMBOL_481_52 = 481,                   /* $@52  */
  YYSYMBOL_482_53 = 482,                   /* $@53  */
  YYSYMBOL_483_54 = 483,                   /* $@54  */
  YYSYMBOL_484_55 = 484,                   /* $@55  */
  YYSYMBOL_485_56 = 485,                   /* $@56  */
  YYSYMBOL_486_57 = 486,                   /* $@57  */
  YYSYMBOL_487_58 = 487,                   /* $@58  */
  YYSYMBOL_488_59 = 488,                   /* $@59  */
  YYSYMBOL_489_60 = 489,                   /* $@60  */
  YYSYMBOL_490_61 = 490,                   /* $@61  */
  YYSYMBOL_491_62 = 491,                   /* $@62  */
  YYSYMBOL_492_63 = 492,                   /* $@63  */
  YYSYMBOL_493_64 = 493,                   /* $@64  */
  YYSYMBOL_494_65 = 494,                   /* $@65  */
  YYSYMBOL_495_66 = 495,                   /* $@66  */
  YYSYMBOL_496_67 = 496,                   /* $@67  */
  YYSYMBOL_497_68 = 497,                   /* $@68  */
  YYSYMBOL_498_69 = 498,                   /* $@69  */
  YYSYMBOL_499_70 = 499,                   /* $@70  */
  YYSYMBOL_500_71 = 500,                   /* $@71  */
  YYSYMBOL_501_72 = 501,                   /* $@72  */
  YYSYMBOL_502_73 = 502,                   /* $@73  */
  YYSYMBOL_503_74 = 503,                   /* $@74  */
  YYSYMBOL_504_75 = 504,                   /* $@75  */
  YYSYMBOL_505_76 = 505,                   /* $@76  */
  YYSYMBOL_506_77 = 506,                   /* $@77  */
  YYSYMBOL_507_78 = 507,                   /* $@78  */
  YYSYMBOL_508_79 = 508,                   /* $@79  */
  YYSYMBOL_type_declaration = 509,         /* type_declaration  */
  YYSYMBOL_tuple_alias_declaration = 510,  /* tuple_alias_declaration  */
  YYSYMBOL_511_80 = 511,                   /* $@80  */
  YYSYMBOL_512_81 = 512,                   /* $@81  */
  YYSYMBOL_513_82 = 513,                   /* $@82  */
  YYSYMBOL_514_83 = 514,                   /* $@83  */
  YYSYMBOL_variant_alias_declaration = 515, /* variant_alias_declaration  */
  YYSYMBOL_516_84 = 516,                   /* $@84  */
  YYSYMBOL_517_85 = 517,                   /* $@85  */
  YYSYMBOL_518_86 = 518,                   /* $@86  */
  YYSYMBOL_519_87 = 519,                   /* $@87  */
  YYSYMBOL_bitfield_alias_declaration = 520, /* bitfield_alias_declaration  */
  YYSYMBOL_521_88 = 521,                   /* $@88  */
  YYSYMBOL_522_89 = 522,                   /* $@89  */
  YYSYMBOL_523_90 = 523,                   /* $@90  */
  YYSYMBOL_524_91 = 524,                   /* $@91  */
  YYSYMBOL_make_decl = 525,                /* make_decl  */
  YYSYMBOL_make_struct_fields = 526,       /* make_struct_fields  */
  YYSYMBOL_make_variant_dim = 527,         /* make_variant_dim  */
  YYSYMBOL_make_struct_single = 528,       /* make_struct_single  */
  YYSYMBOL_make_struct_dim = 529,          /* make_struct_dim  */
  YYSYMBOL_make_struct_dim_list = 530,     /* make_struct_dim_list  */
  YYSYMBOL_make_struct_dim_decl = 531,     /* make_struct_dim_decl  */
  YYSYMBOL_optional_make_struct_dim_decl = 532, /* optional_make_struct_dim_decl  */
  YYSYMBOL_optional_block = 533,           /* optional_block  */
  YYSYMBOL_optional_trailing_semicolon_cur_cur = 534, /* optional_trailing_semicolon_cur_cur  */
  YYSYMBOL_optional_trailing_semicolon_cur_sqr = 535, /* optional_trailing_semicolon_cur_sqr  */
  YYSYMBOL_optional_trailing_semicolon_sqr_sqr = 536, /* optional_trailing_semicolon_sqr_sqr  */
  YYSYMBOL_optional_trailing_delim_sqr_sqr = 537, /* optional_trailing_delim_sqr_sqr  */
  YYSYMBOL_optional_trailing_delim_cur_sqr = 538, /* optional_trailing_delim_cur_sqr  */
  YYSYMBOL_use_initializer = 539,          /* use_initializer  */
  YYSYMBOL_make_struct_decl = 540,         /* make_struct_decl  */
  YYSYMBOL_541_92 = 541,                   /* $@92  */
  YYSYMBOL_542_93 = 542,                   /* $@93  */
  YYSYMBOL_543_94 = 543,                   /* $@94  */
  YYSYMBOL_544_95 = 544,                   /* $@95  */
  YYSYMBOL_545_96 = 545,                   /* $@96  */
  YYSYMBOL_546_97 = 546,                   /* $@97  */
  YYSYMBOL_547_98 = 547,                   /* $@98  */
  YYSYMBOL_548_99 = 548,                   /* $@99  */
  YYSYMBOL_make_tuple = 549,               /* make_tuple  */
  YYSYMBOL_make_map_tuple = 550,           /* make_map_tuple  */
  YYSYMBOL_make_tuple_call = 551,          /* make_tuple_call  */
  YYSYMBOL_552_100 = 552,                  /* $@100  */
  YYSYMBOL_553_101 = 553,                  /* $@101  */
  YYSYMBOL_make_dim = 554,                 /* make_dim  */
  YYSYMBOL_make_dim_decl = 555,            /* make_dim_decl  */
  YYSYMBOL_556_102 = 556,                  /* $@102  */
  YYSYMBOL_557_103 = 557,                  /* $@103  */
  YYSYMBOL_558_104 = 558,                  /* $@104  */
  YYSYMBOL_559_105 = 559,                  /* $@105  */
  YYSYMBOL_560_106 = 560,                  /* $@106  */
  YYSYMBOL_561_107 = 561,                  /* $@107  */
  YYSYMBOL_562_108 = 562,                  /* $@108  */
  YYSYMBOL_563_109 = 563,                  /* $@109  */
  YYSYMBOL_564_110 = 564,                  /* $@110  */
  YYSYMBOL_565_111 = 565,                  /* $@111  */
  YYSYMBOL_make_table = 566,               /* make_table  */
  YYSYMBOL_expr_map_tuple_list = 567,      /* expr_map_tuple_list  */
  YYSYMBOL_make_table_decl = 568,          /* make_table_decl  */
  YYSYMBOL_array_comprehension_where = 569, /* array_comprehension_where  */
  YYSYMBOL_optional_comma = 570,           /* optional_comma  */
  YYSYMBOL_array_comprehension = 571       /* array_comprehension  */
};
typedef enum yysymbol_kind_t yysymbol_kind_t;




#ifdef short
# undef short
#endif

/* On compilers that do not define __PTRDIFF_MAX__ etc., make sure
   <limits.h> and (if available) <stdint.h> are included
   so that the code can choose integer types of a good width.  */

#ifndef __PTRDIFF_MAX__
# include <limits.h> /* INFRINGES ON USER NAME SPACE */
# if defined __STDC_VERSION__ && 199901 <= __STDC_VERSION__
#  include <stdint.h> /* INFRINGES ON USER NAME SPACE */
#  define YY_STDINT_H
# endif
#endif

/* Narrow types that promote to a signed type and that can represent a
   signed or unsigned integer of at least N bits.  In tables they can
   save space and decrease cache pressure.  Promoting to a signed type
   helps avoid bugs in integer arithmetic.  */

#ifdef __INT_LEAST8_MAX__
typedef __INT_LEAST8_TYPE__ yytype_int8;
#elif defined YY_STDINT_H
typedef int_least8_t yytype_int8;
#else
typedef signed char yytype_int8;
#endif

#ifdef __INT_LEAST16_MAX__
typedef __INT_LEAST16_TYPE__ yytype_int16;
#elif defined YY_STDINT_H
typedef int_least16_t yytype_int16;
#else
typedef short yytype_int16;
#endif

/* Work around bug in HP-UX 11.23, which defines these macros
   incorrectly for preprocessor constants.  This workaround can likely
   be removed in 2023, as HPE has promised support for HP-UX 11.23
   (aka HP-UX 11i v2) only through the end of 2022; see Table 2 of
   <https://h20195.www2.hpe.com/V2/getpdf.aspx/4AA4-7673ENW.pdf>.  */
#ifdef __hpux
# undef UINT_LEAST8_MAX
# undef UINT_LEAST16_MAX
# define UINT_LEAST8_MAX 255
# define UINT_LEAST16_MAX 65535
#endif

#if defined __UINT_LEAST8_MAX__ && __UINT_LEAST8_MAX__ <= __INT_MAX__
typedef __UINT_LEAST8_TYPE__ yytype_uint8;
#elif (!defined __UINT_LEAST8_MAX__ && defined YY_STDINT_H \
       && UINT_LEAST8_MAX <= INT_MAX)
typedef uint_least8_t yytype_uint8;
#elif !defined __UINT_LEAST8_MAX__ && UCHAR_MAX <= INT_MAX
typedef unsigned char yytype_uint8;
#else
typedef short yytype_uint8;
#endif

#if defined __UINT_LEAST16_MAX__ && __UINT_LEAST16_MAX__ <= __INT_MAX__
typedef __UINT_LEAST16_TYPE__ yytype_uint16;
#elif (!defined __UINT_LEAST16_MAX__ && defined YY_STDINT_H \
       && UINT_LEAST16_MAX <= INT_MAX)
typedef uint_least16_t yytype_uint16;
#elif !defined __UINT_LEAST16_MAX__ && USHRT_MAX <= INT_MAX
typedef unsigned short yytype_uint16;
#else
typedef int yytype_uint16;
#endif

#ifndef YYPTRDIFF_T
# if defined __PTRDIFF_TYPE__ && defined __PTRDIFF_MAX__
#  define YYPTRDIFF_T __PTRDIFF_TYPE__
#  define YYPTRDIFF_MAXIMUM __PTRDIFF_MAX__
# elif defined PTRDIFF_MAX
#  ifndef ptrdiff_t
#   include <stddef.h> /* INFRINGES ON USER NAME SPACE */
#  endif
#  define YYPTRDIFF_T ptrdiff_t
#  define YYPTRDIFF_MAXIMUM PTRDIFF_MAX
# else
#  define YYPTRDIFF_T long
#  define YYPTRDIFF_MAXIMUM LONG_MAX
# endif
#endif

#ifndef YYSIZE_T
# ifdef __SIZE_TYPE__
#  define YYSIZE_T __SIZE_TYPE__
# elif defined size_t
#  define YYSIZE_T size_t
# elif defined __STDC_VERSION__ && 199901 <= __STDC_VERSION__
#  include <stddef.h> /* INFRINGES ON USER NAME SPACE */
#  define YYSIZE_T size_t
# else
#  define YYSIZE_T unsigned
# endif
#endif

#define YYSIZE_MAXIMUM                                  \
  YY_CAST (YYPTRDIFF_T,                                 \
           (YYPTRDIFF_MAXIMUM < YY_CAST (YYSIZE_T, -1)  \
            ? YYPTRDIFF_MAXIMUM                         \
            : YY_CAST (YYSIZE_T, -1)))

#define YYSIZEOF(X) YY_CAST (YYPTRDIFF_T, sizeof (X))


/* Stored state numbers (used for stacks). */
typedef yytype_int16 yy_state_t;

/* State numbers in computations.  */
typedef int yy_state_fast_t;

#ifndef YY_
# if defined YYENABLE_NLS && YYENABLE_NLS
#  if ENABLE_NLS
#   include <libintl.h> /* INFRINGES ON USER NAME SPACE */
#   define YY_(Msgid) dgettext ("bison-runtime", Msgid)
#  endif
# endif
# ifndef YY_
#  define YY_(Msgid) Msgid
# endif
#endif


#ifndef YY_ATTRIBUTE_PURE
# if defined __GNUC__ && 2 < __GNUC__ + (96 <= __GNUC_MINOR__)
#  define YY_ATTRIBUTE_PURE __attribute__ ((__pure__))
# else
#  define YY_ATTRIBUTE_PURE
# endif
#endif

#ifndef YY_ATTRIBUTE_UNUSED
# if defined __GNUC__ && 2 < __GNUC__ + (7 <= __GNUC_MINOR__)
#  define YY_ATTRIBUTE_UNUSED __attribute__ ((__unused__))
# else
#  define YY_ATTRIBUTE_UNUSED
# endif
#endif

/* Suppress unused-variable warnings by "using" E.  */
#if ! defined lint || defined __GNUC__
# define YY_USE(E) ((void) (E))
#else
# define YY_USE(E) /* empty */
#endif

/* Suppress an incorrect diagnostic about yylval being uninitialized.  */
#if defined __GNUC__ && ! defined __ICC && 406 <= __GNUC__ * 100 + __GNUC_MINOR__
# if __GNUC__ * 100 + __GNUC_MINOR__ < 407
#  define YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN                           \
    _Pragma ("GCC diagnostic push")                                     \
    _Pragma ("GCC diagnostic ignored \"-Wuninitialized\"")
# else
#  define YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN                           \
    _Pragma ("GCC diagnostic push")                                     \
    _Pragma ("GCC diagnostic ignored \"-Wuninitialized\"")              \
    _Pragma ("GCC diagnostic ignored \"-Wmaybe-uninitialized\"")
# endif
# define YY_IGNORE_MAYBE_UNINITIALIZED_END      \
    _Pragma ("GCC diagnostic pop")
#else
# define YY_INITIAL_VALUE(Value) Value
#endif
#ifndef YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
# define YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
# define YY_IGNORE_MAYBE_UNINITIALIZED_END
#endif
#ifndef YY_INITIAL_VALUE
# define YY_INITIAL_VALUE(Value) /* Nothing. */
#endif

#if defined __cplusplus && defined __GNUC__ && ! defined __ICC && 6 <= __GNUC__
# define YY_IGNORE_USELESS_CAST_BEGIN                          \
    _Pragma ("GCC diagnostic push")                            \
    _Pragma ("GCC diagnostic ignored \"-Wuseless-cast\"")
# define YY_IGNORE_USELESS_CAST_END            \
    _Pragma ("GCC diagnostic pop")
#endif
#ifndef YY_IGNORE_USELESS_CAST_BEGIN
# define YY_IGNORE_USELESS_CAST_BEGIN
# define YY_IGNORE_USELESS_CAST_END
#endif


#define YY_ASSERT(E) ((void) (0 && (E)))

#if 1

/* The parser invokes alloca or malloc; define the necessary symbols.  */

# ifdef YYSTACK_USE_ALLOCA
#  if YYSTACK_USE_ALLOCA
#   ifdef __GNUC__
#    define YYSTACK_ALLOC __builtin_alloca
#   elif defined __BUILTIN_VA_ARG_INCR
#    include <alloca.h> /* INFRINGES ON USER NAME SPACE */
#   elif defined _AIX
#    define YYSTACK_ALLOC __alloca
#   elif defined _MSC_VER
#    include <malloc.h> /* INFRINGES ON USER NAME SPACE */
#    define alloca _alloca
#   else
#    define YYSTACK_ALLOC alloca
#    if ! defined _ALLOCA_H && ! defined EXIT_SUCCESS
#     include <stdlib.h> /* INFRINGES ON USER NAME SPACE */
      /* Use EXIT_SUCCESS as a witness for stdlib.h.  */
#     ifndef EXIT_SUCCESS
#      define EXIT_SUCCESS 0
#     endif
#    endif
#   endif
#  endif
# endif

# ifdef YYSTACK_ALLOC
   /* Pacify GCC's 'empty if-body' warning.  */
#  define YYSTACK_FREE(Ptr) do { /* empty */; } while (0)
#  ifndef YYSTACK_ALLOC_MAXIMUM
    /* The OS might guarantee only one guard page at the bottom of the stack,
       and a page size can be as small as 4096 bytes.  So we cannot safely
       invoke alloca (N) if N exceeds 4096.  Use a slightly smaller number
       to allow for a few compiler-allocated temporary stack slots.  */
#   define YYSTACK_ALLOC_MAXIMUM 4032 /* reasonable circa 2006 */
#  endif
# else
#  define YYSTACK_ALLOC YYMALLOC
#  define YYSTACK_FREE YYFREE
#  ifndef YYSTACK_ALLOC_MAXIMUM
#   define YYSTACK_ALLOC_MAXIMUM YYSIZE_MAXIMUM
#  endif
#  if (defined __cplusplus && ! defined EXIT_SUCCESS \
       && ! ((defined YYMALLOC || defined malloc) \
             && (defined YYFREE || defined free)))
#   include <stdlib.h> /* INFRINGES ON USER NAME SPACE */
#   ifndef EXIT_SUCCESS
#    define EXIT_SUCCESS 0
#   endif
#  endif
#  ifndef YYMALLOC
#   define YYMALLOC malloc
#   if ! defined malloc && ! defined EXIT_SUCCESS
void *malloc (YYSIZE_T); /* INFRINGES ON USER NAME SPACE */
#   endif
#  endif
#  ifndef YYFREE
#   define YYFREE free
#   if ! defined free && ! defined EXIT_SUCCESS
void free (void *); /* INFRINGES ON USER NAME SPACE */
#   endif
#  endif
# endif
#endif /* 1 */

#if (! defined yyoverflow \
     && (! defined __cplusplus \
         || (defined DAS_YYLTYPE_IS_TRIVIAL && DAS_YYLTYPE_IS_TRIVIAL \
             && defined DAS_YYSTYPE_IS_TRIVIAL && DAS_YYSTYPE_IS_TRIVIAL)))

/* A type that is properly aligned for any stack member.  */
union yyalloc
{
  yy_state_t yyss_alloc;
  YYSTYPE yyvs_alloc;
  YYLTYPE yyls_alloc;
};

/* The size of the maximum gap between one aligned stack and the next.  */
# define YYSTACK_GAP_MAXIMUM (YYSIZEOF (union yyalloc) - 1)

/* The size of an array large to enough to hold all stacks, each with
   N elements.  */
# define YYSTACK_BYTES(N) \
     ((N) * (YYSIZEOF (yy_state_t) + YYSIZEOF (YYSTYPE) \
             + YYSIZEOF (YYLTYPE)) \
      + 2 * YYSTACK_GAP_MAXIMUM)

# define YYCOPY_NEEDED 1

/* Relocate STACK from its old location to the new one.  The
   local variables YYSIZE and YYSTACKSIZE give the old and new number of
   elements in the stack, and YYPTR gives the new location of the
   stack.  Advance YYPTR to a properly aligned location for the next
   stack.  */
# define YYSTACK_RELOCATE(Stack_alloc, Stack)                           \
    do                                                                  \
      {                                                                 \
        YYPTRDIFF_T yynewbytes;                                         \
        YYCOPY (&yyptr->Stack_alloc, Stack, yysize);                    \
        Stack = &yyptr->Stack_alloc;                                    \
        yynewbytes = yystacksize * YYSIZEOF (*Stack) + YYSTACK_GAP_MAXIMUM; \
        yyptr += yynewbytes / YYSIZEOF (*yyptr);                        \
      }                                                                 \
    while (0)

#endif

#if defined YYCOPY_NEEDED && YYCOPY_NEEDED
/* Copy COUNT objects from SRC to DST.  The source and destination do
   not overlap.  */
# ifndef YYCOPY
#  if defined __GNUC__ && 1 < __GNUC__
#   define YYCOPY(Dst, Src, Count) \
      __builtin_memcpy (Dst, Src, YY_CAST (YYSIZE_T, (Count)) * sizeof (*(Src)))
#  else
#   define YYCOPY(Dst, Src, Count)              \
      do                                        \
        {                                       \
          YYPTRDIFF_T yyi;                      \
          for (yyi = 0; yyi < (Count); yyi++)   \
            (Dst)[yyi] = (Src)[yyi];            \
        }                                       \
      while (0)
#  endif
# endif
#endif /* !YYCOPY_NEEDED */

/* YYFINAL -- State number of the termination state.  */
#define YYFINAL  2
/* YYLAST -- Last index in YYTABLE.  */
#define YYLAST   17900

/* YYNTOKENS -- Number of terminals.  */
#define YYNTOKENS  263
/* YYNNTS -- Number of nonterminals.  */
#define YYNNTS  309
/* YYNRULES -- Number of rules.  */
#define YYNRULES  1063
/* YYNSTATES -- Number of states.  */
#define YYNSTATES  1896

/* YYMAXUTOK -- Last valid token kind.  */
#define YYMAXUTOK   490


/* YYTRANSLATE(TOKEN-NUM) -- Symbol number corresponding to TOKEN-NUM
   as returned by yylex, with out-of-bounds checking.  */
#define YYTRANSLATE(YYX)                                \
  (0 <= (YYX) && (YYX) <= YYMAXUTOK                     \
   ? YY_CAST (yysymbol_kind_t, yytranslate[YYX])        \
   : YYSYMBOL_YYUNDEF)

/* YYTRANSLATE[TOKEN-NUM] -- Symbol number corresponding to TOKEN-NUM
   as returned by yylex.  */
static const yytype_int16 yytranslate[] =
{
       0,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,   249,     2,   262,   260,   245,   238,     2,
     258,   259,   243,   242,   232,   241,   255,   244,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,   235,   226,
     239,   233,   240,   234,   261,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,   256,     2,   257,   237,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,   224,   236,   225,   248,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     1,     2,     3,     4,
       5,     6,     7,     8,     9,    10,    11,    12,    13,    14,
      15,    16,    17,    18,    19,    20,    21,    22,    23,    24,
      25,    26,    27,    28,    29,    30,    31,    32,    33,    34,
      35,    36,    37,    38,    39,    40,    41,    42,    43,    44,
      45,    46,    47,    48,    49,    50,    51,    52,    53,    54,
      55,    56,    57,    58,    59,    60,    61,    62,    63,    64,
      65,    66,    67,    68,    69,    70,    71,    72,    73,    74,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    92,    93,    94,
      95,    96,    97,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,   144,
     145,   146,   147,   148,   149,   150,   151,   152,   153,   154,
     155,   156,   157,   158,   159,   160,   161,   162,   163,   164,
     165,   166,   167,   168,   169,   170,   171,   172,   173,   174,
     175,   176,   177,   178,   179,   180,   181,   182,   183,   184,
     185,   186,   187,   188,   189,   190,   191,   192,   193,   194,
     195,   196,   197,   198,   199,   200,   201,   202,   203,   204,
     205,   206,   207,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,   218,   219,   220,   221,   222,   223,   227,
     228,   229,   230,   231,   246,   247,   250,   251,   252,   253,
     254
};

#if DAS_YYDEBUG
/* YYRLINE[YYN] -- Source line where rule number YYN was defined.  */
static const yytype_int16 yyrline[] =
{
       0,   614,   614,   615,   620,   621,   622,   623,   624,   625,
     626,   627,   628,   629,   630,   631,   632,   636,   642,   643,
     644,   648,   649,   653,   654,   658,   677,   678,   679,   680,
     684,   685,   689,   690,   694,   695,   695,   699,   704,   713,
     728,   744,   749,   757,   757,   802,   832,   836,   837,   838,
     842,   845,   849,   853,   857,   861,   867,   876,   879,   885,
     886,   890,   894,   895,   899,   902,   908,   914,   917,   923,
     924,   928,   929,   930,   939,   940,   944,   945,   949,   950,
     950,   956,   957,   958,   959,   960,   964,   970,   970,   976,
     976,   982,   990,  1000,  1009,  1009,  1013,  1013,  1019,  1020,
    1021,  1022,  1023,  1024,  1025,  1026,  1027,  1028,  1029,  1030,
    1031,  1032,  1033,  1037,  1042,  1050,  1051,  1052,  1056,  1057,
    1058,  1059,  1060,  1061,  1062,  1063,  1064,  1065,  1066,  1067,
    1068,  1069,  1070,  1071,  1072,  1078,  1081,  1087,  1090,  1093,
    1099,  1100,  1101,  1102,  1106,  1123,  1145,  1148,  1158,  1173,
    1188,  1203,  1206,  1213,  1217,  1224,  1225,  1229,  1230,  1231,
    1235,  1239,  1243,  1250,  1254,  1255,  1256,  1257,  1258,  1259,
    1260,  1261,  1262,  1263,  1264,  1265,  1266,  1267,  1268,  1269,
    1270,  1271,  1272,  1273,  1274,  1275,  1276,  1277,  1278,  1279,
    1280,  1281,  1282,  1283,  1284,  1285,  1286,  1287,  1288,  1289,
    1290,  1291,  1292,  1293,  1294,  1295,  1296,  1297,  1298,  1299,
    1300,  1301,  1302,  1303,  1304,  1305,  1306,  1307,  1308,  1309,
    1310,  1311,  1312,  1313,  1314,  1315,  1316,  1317,  1318,  1319,
    1320,  1321,  1322,  1323,  1324,  1325,  1326,  1327,  1328,  1329,
    1330,  1331,  1332,  1333,  1334,  1335,  1336,  1337,  1338,  1339,
    1340,  1341,  1342,  1343,  1344,  1345,  1346,  1347,  1348,  1349,
    1350,  1351,  1352,  1353,  1354,  1355,  1356,  1357,  1358,  1359,
    1360,  1361,  1362,  1363,  1364,  1365,  1366,  1367,  1368,  1369,
    1370,  1371,  1372,  1373,  1374,  1375,  1376,  1377,  1378,  1379,
    1380,  1381,  1382,  1383,  1384,  1385,  1386,  1387,  1388,  1389,
    1390,  1391,  1392,  1393,  1394,  1395,  1396,  1397,  1398,  1399,
    1400,  1404,  1405,  1409,  1428,  1429,  1430,  1434,  1440,  1440,
    1458,  1459,  1462,  1463,  1466,  1470,  1481,  1490,  1499,  1505,
    1506,  1507,  1508,  1509,  1510,  1511,  1512,  1513,  1514,  1515,
    1516,  1517,  1518,  1519,  1520,  1521,  1522,  1523,  1524,  1525,
    1529,  1534,  1540,  1546,  1557,  1558,  1562,  1563,  1567,  1568,
    1572,  1576,  1583,  1583,  1583,  1589,  1589,  1589,  1598,  1632,
    1635,  1638,  1641,  1647,  1648,  1659,  1663,  1666,  1674,  1674,
    1674,  1677,  1683,  1686,  1690,  1694,  1701,  1708,  1714,  1718,
    1722,  1725,  1728,  1736,  1739,  1742,  1750,  1753,  1761,  1764,
    1767,  1775,  1781,  1782,  1783,  1787,  1788,  1792,  1793,  1797,
    1802,  1810,  1816,  1822,  1828,  1834,  1842,  1850,  1858,  1869,
    1872,  1878,  1878,  1878,  1881,  1881,  1881,  1886,  1886,  1886,
    1894,  1894,  1894,  1900,  1910,  1921,  1934,  1944,  1955,  1970,
    1973,  1979,  1980,  1988,  2000,  2001,  2002,  2006,  2007,  2008,
    2009,  2010,  2014,  2019,  2027,  2028,  2029,  2033,  2038,  2045,
    2052,  2052,  2061,  2062,  2063,  2064,  2065,  2066,  2067,  2068,
    2069,  2073,  2074,  2075,  2076,  2077,  2078,  2079,  2080,  2081,
    2082,  2083,  2084,  2085,  2086,  2087,  2088,  2089,  2090,  2091,
    2095,  2096,  2097,  2098,  2103,  2104,  2105,  2106,  2107,  2108,
    2109,  2110,  2111,  2112,  2113,  2114,  2115,  2116,  2117,  2118,
    2119,  2124,  2130,  2141,  2147,  2158,  2162,  2169,  2172,  2172,
    2172,  2177,  2177,  2177,  2190,  2194,  2198,  2204,  2212,  2220,
    2226,  2234,  2234,  2234,  2241,  2245,  2254,  2262,  2270,  2274,
    2277,  2283,  2284,  2285,  2286,  2287,  2288,  2289,  2290,  2291,
    2292,  2293,  2294,  2295,  2296,  2297,  2298,  2299,  2300,  2301,
    2302,  2303,  2304,  2305,  2306,  2307,  2308,  2309,  2310,  2311,
    2312,  2313,  2314,  2315,  2316,  2317,  2318,  2324,  2325,  2326,
    2327,  2328,  2343,  2352,  2353,  2354,  2355,  2356,  2357,  2358,
    2359,  2360,  2361,  2362,  2363,  2366,  2369,  2370,  2373,  2373,
    2373,  2376,  2381,  2385,  2389,  2389,  2389,  2394,  2397,  2401,
    2401,  2401,  2406,  2409,  2410,  2411,  2412,  2413,  2414,  2415,
    2416,  2417,  2419,  2423,  2424,  2429,  2433,  2434,  2435,  2436,
    2437,  2438,  2439,  2443,  2447,  2451,  2455,  2459,  2463,  2467,
    2471,  2475,  2482,  2483,  2484,  2488,  2489,  2490,  2494,  2495,
    2499,  2500,  2501,  2505,  2506,  2510,  2521,  2524,  2527,  2527,
    2531,  2531,  2550,  2549,  2565,  2564,  2578,  2587,  2599,  2608,
    2618,  2619,  2620,  2621,  2622,  2626,  2629,  2638,  2639,  2643,
    2646,  2649,  2664,  2673,  2674,  2678,  2681,  2684,  2697,  2698,
    2702,  2707,  2712,  2720,  2723,  2730,  2733,  2739,  2740,  2741,
    2745,  2746,  2750,  2757,  2762,  2771,  2777,  2781,  2792,  2796,
    2802,  2808,  2816,  2827,  2830,  2833,  2833,  2853,  2854,  2858,
    2859,  2860,  2864,  2867,  2867,  2886,  2889,  2892,  2907,  2926,
    2927,  2928,  2933,  2933,  2959,  2960,  2964,  2965,  2965,  2969,
    2970,  2971,  2975,  2985,  2990,  2985,  3002,  3007,  3002,  3022,
    3023,  3027,  3028,  3032,  3038,  3039,  3040,  3041,  3045,  3046,
    3047,  3051,  3054,  3060,  3065,  3060,  3085,  3092,  3097,  3106,
    3112,  3116,  3127,  3128,  3129,  3130,  3131,  3132,  3133,  3134,
    3135,  3136,  3137,  3138,  3139,  3140,  3141,  3142,  3143,  3144,
    3145,  3146,  3147,  3148,  3149,  3150,  3151,  3152,  3153,  3154,
    3155,  3156,  3157,  3158,  3159,  3160,  3161,  3162,  3163,  3164,
    3165,  3166,  3167,  3168,  3169,  3170,  3171,  3172,  3173,  3174,
    3175,  3176,  3177,  3178,  3179,  3180,  3181,  3182,  3183,  3184,
    3185,  3186,  3187,  3188,  3189,  3190,  3191,  3192,  3196,  3197,
    3198,  3199,  3200,  3201,  3202,  3203,  3207,  3218,  3222,  3229,
    3241,  3248,  3254,  3263,  3268,  3271,  3281,  3294,  3295,  3296,
    3297,  3298,  3302,  3306,  3306,  3306,  3320,  3321,  3325,  3330,
    3337,  3340,  3346,  3347,  3348,  3349,  3350,  3360,  3363,  3363,
    3363,  3367,  3372,  3379,  3379,  3379,  3386,  3390,  3394,  3399,
    3404,  3409,  3414,  3418,  3422,  3427,  3431,  3435,  3441,  3441,
    3441,  3447,  3455,  3455,  3455,  3460,  3460,  3460,  3466,  3466,
    3466,  3471,  3477,  3477,  3477,  3482,  3482,  3482,  3491,  3497,
    3497,  3497,  3502,  3502,  3502,  3511,  3517,  3517,  3517,  3522,
    3522,  3522,  3531,  3531,  3531,  3537,  3537,  3537,  3546,  3549,
    3560,  3576,  3576,  3581,  3586,  3576,  3611,  3611,  3616,  3622,
    3611,  3647,  3647,  3652,  3657,  3647,  3697,  3698,  3699,  3700,
    3701,  3705,  3712,  3719,  3725,  3731,  3738,  3745,  3751,  3760,
    3763,  3769,  3777,  3782,  3789,  3794,  3801,  3806,  3812,  3813,
    3817,  3818,  3823,  3824,  3828,  3829,  3833,  3834,  3838,  3839,
    3840,  3844,  3845,  3846,  3850,  3851,  3855,  3861,  3868,  3876,
    3883,  3891,  3900,  3900,  3900,  3908,  3908,  3908,  3915,  3915,
    3915,  3925,  3925,  3925,  3936,  3939,  3945,  3959,  3965,  3971,
    3977,  3977,  3977,  3990,  3995,  4002,  4021,  4026,  4033,  4033,
    4033,  4043,  4043,  4043,  4056,  4056,  4056,  4069,  4078,  4078,
    4078,  4098,  4105,  4105,  4105,  4115,  4120,  4127,  4130,  4136,
    4155,  4166,  4174,  4194,  4219,  4220,  4224,  4225,  4230,  4233,
    4236,  4239,  4242,  4245
};
#endif

/** Accessing symbol of state STATE.  */
#define YY_ACCESSING_SYMBOL(State) YY_CAST (yysymbol_kind_t, yystos[State])

#if 1
/* The user-facing name of the symbol whose (internal) number is
   YYSYMBOL.  No bounds checking.  */
static const char *yysymbol_name (yysymbol_kind_t yysymbol) YY_ATTRIBUTE_UNUSED;

/* YYTNAME[SYMBOL-NUM] -- String name of the symbol SYMBOL-NUM.
   First, the terminals, then, starting at YYNTOKENS, nonterminals.  */
static const char *const yytname[] =
{
  "\"end of file\"", "error", "\"invalid token\"", "\"lexer error\"",
  "\"capture\"", "\"struct\"", "\"class\"", "\"let\"", "\"def\"",
  "\"while\"", "\"if\"", "\"static_if\"", "\"else\"", "\"for\"",
  "\"recover\"", "\"true\"", "\"false\"", "\"new\"", "\"typeinfo\"",
  "\"type\"", "\"in\"", "\"is\"", "\"as\"", "\"elif\"", "\"static_elif\"",
  "\"array\"", "\"return\"", "\"null\"", "\"break\"", "\"try\"",
  "\"options\"", "\"table\"", "\"expect\"", "\"const\"", "\"require\"",
  "\"operator\"", "\"enum\"", "\"finally\"", "\"delete\"", "\"deref\"",
  "\"typedef\"", "\"typedecl\"", "\"with\"", "\"aka\"", "\"assume\"",
  "\"cast\"", "\"override\"", "\"abstract\"", "\"upcast\"", "\"iterator\"",
  "\"var\"", "\"addr\"", "\"continue\"", "\"where\"", "\"pass\"",
  "\"reinterpret\"", "\"module\"", "\"public\"", "\"label\"", "\"goto\"",
  "\"implicit\"", "\"explicit\"", "\"shared\"", "\"private\"",
  "\"smart_ptr\"", "\"unsafe\"", "\"inscope\"", "\"static\"",
  "\"fixed_array\"", "\"default\"", "\"uninitialized\"", "\"bool\"",
  "\"void\"", "\"string\"", "\"auto\"", "\"int\"", "\"int2\"", "\"int3\"",
  "\"int4\"", "\"uint\"", "\"bitfield\"", "\"uint2\"", "\"uint3\"",
  "\"uint4\"", "\"float\"", "\"float2\"", "\"float3\"", "\"float4\"",
  "\"range\"", "\"urange\"", "\"range64\"", "\"urange64\"", "\"block\"",
  "\"int64\"", "\"uint64\"", "\"double\"", "\"function\"", "\"lambda\"",
  "\"int8\"", "\"uint8\"", "\"int16\"", "\"uint16\"", "\"float16\"",
  "\"half2\"", "\"half3\"", "\"half4\"", "\"half8\"", "\"short2\"",
  "\"short3\"", "\"short4\"", "\"short8\"", "\"ushort2\"", "\"ushort3\"",
  "\"ushort4\"", "\"ushort8\"", "\"byte2\"", "\"byte3\"", "\"byte4\"",
  "\"byte8\"", "\"byte16\"", "\"ubyte2\"", "\"ubyte3\"", "\"ubyte4\"",
  "\"ubyte8\"", "\"ubyte16\"", "\"vfloat8\"", "\"vfloat16\"", "\"vint8\"",
  "\"vint16\"", "\"vuint8\"", "\"vuint16\"", "\"byte32\"", "\"byte64\"",
  "\"ubyte32\"", "\"ubyte64\"", "\"short16\"", "\"short32\"",
  "\"ushort16\"", "\"ushort32\"", "\"half16\"", "\"half32\"", "\"tuple\"",
  "\"variant\"", "\"generator\"", "\"yield\"", "\"sealed\"",
  "\"template\"", "\"+=\"", "\"-=\"", "\"/=\"", "\"*=\"", "\"%=\"",
  "\"&=\"", "\"|=\"", "\"^=\"", "\"<<\"", "\">>\"", "\"++\"", "\"--\"",
  "\"<=\"", "\"<<=\"", "\">>=\"", "\">=\"", "\"==\"", "\"!=\"", "\"->\"",
  "\"<-\"", "\"??\"", "\"?.\"", "\"?[\"", "\"<|\"", "\" <|\"", "\"$ <|\"",
  "\"@ <|\"", "\"@@ <|\"", "\"|>\"", "\":=\"", "\"<<<\"", "\">>>\"",
  "\"<<<=\"", "\">>>=\"", "\"=>\"", "\"::\"", "\"&&\"", "\"||\"", "\"^^\"",
  "\"&&=\"", "\"||=\"", "\"^^=\"", "\"..\"", "\"$$\"", "\"$i\"", "\"$v\"",
  "\"$b\"", "\"$a\"", "\"$t\"", "\"$c\"", "\"$f\"", "\"...\"", "\"[[\"",
  "\"[{\"", "\"{{\"", "\"new scope\"", "\"close scope\"",
  "\"end of line\"", "\"integer constant\"", "\"long integer constant\"",
  "\"int64 minimum magnitude (requires minus)\"",
  "\"unsigned integer constant\"", "\"unsigned long integer constant\"",
  "\"unsigned int8 constant\"", "\"floating point constant\"",
  "\"float16 constant\"", "\"double constant\"", "\"name\"", "\"keyword\"",
  "\"type function\"", "\"start of the string\"", "STRING_CHARACTER",
  "STRING_CHARACTER_ESC", "\"end of the string\"", "\"{\"", "\"}\"",
  "\"end of failed eader macro\"", "\"begin of code block\"",
  "\"end of code block\"", "\"end of expression\"", "\";}}\"", "\";}]\"",
  "\";]]\"", "\",]]\"", "\",}]\"", "','", "'='", "'?'", "':'", "'|'",
  "'^'", "'&'", "'<'", "'>'", "'-'", "'+'", "'*'", "'/'", "'%'",
  "UNARY_MINUS", "UNARY_PLUS", "'~'", "'!'", "PRE_INC", "PRE_DEC",
  "POST_INC", "POST_DEC", "DEREF", "'.'", "'['", "']'", "'('", "')'",
  "'$'", "'@'", "'#'", "$accept", "program", "top_level_reader_macro",
  "optional_public_or_private_module", "module_name",
  "optional_not_required", "module_declaration", "character_sequence",
  "string_constant", "format_string", "optional_format_string", "$@1",
  "string_builder_body", "string_builder", "reader_character_sequence",
  "expr_reader", "$@2", "options_declaration", "require_declaration",
  "keyword_or_name", "require_module_name", "require_module",
  "is_public_module", "expect_declaration", "expect_list", "expect_error",
  "expression_label", "expression_goto", "elif_or_static_elif",
  "expression_else", "semicolon", "if_or_static_if",
  "expression_else_one_liner", "$@3", "expression_if_one_liner",
  "expression_if_then_else", "$@4", "expression_for_loop", "$@5",
  "expression_unsafe", "expression_while_loop", "expression_with",
  "expression_with_alias", "$@6", "$@7", "annotation_argument_value",
  "annotation_argument_value_list", "annotation_argument_name",
  "annotation_argument", "annotation_argument_list",
  "metadata_argument_list", "annotation_declaration_name",
  "annotation_declaration_basic", "annotation_declaration",
  "annotation_list", "optional_annotation_list",
  "optional_function_argument_list", "optional_function_type",
  "function_name", "optional_template", "global_function_declaration",
  "optional_public_or_private_function", "function_declaration_header",
  "function_declaration", "$@8", "open_block", "close_block",
  "expression_block", "expr_call_pipe", "expression_any", "expressions",
  "expr_keyword", "optional_expr_list", "optional_expr_list_in_braces",
  "optional_expr_map_tuple_list", "type_declaration_no_options_list",
  "expression_keyword", "$@9", "$@10", "$@11", "$@12", "expr_pipe",
  "name_in_namespace", "expression_delete", "new_type_declaration", "$@13",
  "$@14", "expr_new", "expression_break", "expression_continue",
  "expression_return_no_pipe", "expression_return",
  "expression_yield_no_pipe", "expression_yield", "expression_try_catch",
  "kwd_let_var_or_nothing", "kwd_let", "optional_in_scope",
  "tuple_expansion", "tuple_expansion_variable_declaration",
  "expression_let", "expr_cast", "$@15", "$@16", "$@17", "$@18", "$@19",
  "$@20", "expr_type_decl", "$@21", "$@22", "expr_type_info", "expr_list",
  "block_or_simple_block", "block_or_lambda", "capture_entry",
  "capture_list", "optional_capture_list", "expr_block", "expr_full_block",
  "expr_full_block_assumed_piped", "$@23", "expr_numeric_const",
  "expr_assign", "expr_assign_pipe_right", "expr_assign_pipe",
  "expr_named_call", "expr_method_call", "func_addr_name",
  "func_addr_expr", "$@24", "$@25", "$@26", "$@27", "expr_field", "$@28",
  "$@29", "expr_call", "expr", "$@30", "$@31", "$@32", "$@33", "$@34",
  "$@35", "expr_mtag", "optional_field_annotation", "optional_override",
  "optional_constant", "optional_public_or_private_member_variable",
  "optional_static_member_variable", "structure_variable_declaration",
  "struct_variable_declaration_list", "$@36", "$@37", "$@38", "$@39",
  "function_argument_declaration_no_type",
  "function_argument_declaration_type", "function_argument_list",
  "tuple_type", "tuple_type_list", "tuple_alias_type_list", "variant_type",
  "variant_type_list", "variant_alias_type_list", "copy_or_move",
  "variable_declaration_no_type", "variable_declaration_type",
  "variable_declaration", "copy_or_move_or_clone", "optional_ref",
  "let_variable_name_with_pos_list", "let_variable_declaration",
  "global_variable_declaration_list", "$@40", "optional_shared",
  "optional_public_or_private_variable", "global_let", "$@41", "enum_list",
  "optional_public_or_private_alias", "single_alias", "$@42", "alias_list",
  "alias_declaration", "$@43", "optional_public_or_private_enum",
  "enum_name", "enum_declaration", "$@44", "$@45", "$@46", "$@47",
  "optional_structure_parent", "optional_sealed", "structure_name",
  "class_or_struct", "optional_public_or_private_structure",
  "optional_struct_variable_declaration_list", "structure_declaration",
  "$@48", "$@49", "variable_name_with_pos_list", "basic_type_declaration",
  "enum_basic_type_declaration", "structure_type_declaration",
  "auto_type_declaration", "bitfield_bits", "bitfield_alias_bits",
  "bitfield_basic_type_declaration", "bitfield_type_declaration", "$@50",
  "$@51", "c_or_s", "table_type_pair", "dim_list",
  "type_declaration_no_options", "$@52", "$@53", "$@54", "$@55", "$@56",
  "$@57", "$@58", "$@59", "$@60", "$@61", "$@62", "$@63", "$@64", "$@65",
  "$@66", "$@67", "$@68", "$@69", "$@70", "$@71", "$@72", "$@73", "$@74",
  "$@75", "$@76", "$@77", "$@78", "$@79", "type_declaration",
  "tuple_alias_declaration", "$@80", "$@81", "$@82", "$@83",
  "variant_alias_declaration", "$@84", "$@85", "$@86", "$@87",
  "bitfield_alias_declaration", "$@88", "$@89", "$@90", "$@91",
  "make_decl", "make_struct_fields", "make_variant_dim",
  "make_struct_single", "make_struct_dim", "make_struct_dim_list",
  "make_struct_dim_decl", "optional_make_struct_dim_decl",
  "optional_block", "optional_trailing_semicolon_cur_cur",
  "optional_trailing_semicolon_cur_sqr",
  "optional_trailing_semicolon_sqr_sqr", "optional_trailing_delim_sqr_sqr",
  "optional_trailing_delim_cur_sqr", "use_initializer", "make_struct_decl",
  "$@92", "$@93", "$@94", "$@95", "$@96", "$@97", "$@98", "$@99",
  "make_tuple", "make_map_tuple", "make_tuple_call", "$@100", "$@101",
  "make_dim", "make_dim_decl", "$@102", "$@103", "$@104", "$@105", "$@106",
  "$@107", "$@108", "$@109", "$@110", "$@111", "make_table",
  "expr_map_tuple_list", "make_table_decl", "array_comprehension_where",
  "optional_comma", "array_comprehension", YY_NULLPTR
};

static const char *
yysymbol_name (yysymbol_kind_t yysymbol)
{
  return yytname[yysymbol];
}
#endif

#define YYPACT_NINF (-1611)

#define yypact_value_is_default(Yyn) \
  ((Yyn) == YYPACT_NINF)

#define YYTABLE_NINF (-930)

#define yytable_value_is_error(Yyn) \
  ((Yyn) == YYTABLE_NINF)

/* YYPACT[STATE-NUM] -- Index in YYTABLE of the portion describing
   STATE-NUM.  */
static const yytype_int16 yypact[] =
{
   -1611,   122, -1611, -1611,    35,   -21,   432,   359, -1611,  -126,
     329,   329,   329, -1611, -1611,    32,   668, -1611, -1611,   323,
   -1611, -1611, -1611, -1611,   229, -1611,   332, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611,    -7, -1611,     8,
     167,   276, -1611,   202, -1611, -1611, -1611,   325,   313, -1611,
      36, -1611, -1611, -1611,   329,   329, -1611, -1611,   332, -1611,
   -1611, -1611, -1611, -1611,   368,   527, -1611, -1611, -1611, -1611,
     668,   668,   668,   362, -1611,   490,    56, -1611, -1611,   479,
     584,   587,   403,   858, -1611,   859,    76,    35,   433,   -21,
     432,   432,   483,   432,   566, -1611,   842,   842, -1611,   581,
     323,    33,   323,   885,   645,   656,   667, -1611,   672,   579,
   -1611, -1611,   -76,    35,   668,   668,   668,   668, -1611, -1611,
   -1611, -1611,   898, -1611, -1611,   681, -1611, -1611, -1611, -1611,
   -1611,   359, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611,   864,   745,   154,   545, -1611, -1611, -1611, -1611,   483,
     483,   483,   868, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
     323, -1611, -1611, -1611,   684, -1611, -1611, -1611, -1611, -1611,
     710, -1611,    43, -1611,   500,   779,   490, -1611, -1611, -1611,
   -1611, -1611,   354,   819, -1611,   -86, -1611, -1611, -1611,   867,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611,   752,   730, -1611, -1611,   347,   762, -1611,
     765, -1611,   944, -1611,   778,   359,   359, -1611, -1611, 17686,
     906, -1611, -1611,   824, -1611,   642,    35,    35,    95,   315,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611,   827,   154, -1611,
   -1611, 12794, -1611,   750,   359, -1611, -1611, 15986, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611,   998,  1008, -1611,   807,   359, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611,   359, -1611,   833,   359, -1611,
   -1611,   -86,    79, -1611,    35, -1611,   818,  1059,   505, -1611,
   -1611, -1611,   865,   869,   870,   845,   871,   877, -1611, -1611,
   -1611,   847, -1611, -1611, -1611, -1611, -1611,  -104, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,   878,
   -1611, -1611, -1611,   883,   888, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,   889,   890,
     872,    32, -1611, -1611, -1611, -1611, -1611,  1205,   896, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611,   921,   922, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,   927,   886,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611,  1120, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611,   930,   892, -1611, -1611,   128,
     -37, -1611, -1611, -1611,   518,    32, -1611, -1611, -1611,   315,
     893, -1611, 11579,   931,   382, 12794, -1611,   -26, -1611, -1611,
   -1611, 11579, -1611, -1611,   932,   912,   -53,   -45,    88, -1611,
   -1611, 11579,   -15, -1611, -1611, -1611,    18, -1611, -1611, -1611,
      77,  6882, -1611,   897, 12412, -1611, 12604,   436, -1611, -1611,
   -1611, -1611,   940,  1898,  1612,   900, -1611,   288,   323,   583,
     901, 12794, 12794, -1611,  2672, -1611,   214, -1611,   655, -1611,
      41, -1611, -1611,   917,   923, -1611, -1611,   376,  -109,   925,
      38, -1611,   487,   907,   929,   934,   908,   935,   911,   547,
     936, -1611,   669,   938,   939, 11579, 11579,   924,   926,   928,
     933,   945,   946, -1611, 12032, 12222,  7131, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611,   948,   949, -1611,  7380,  7627,
   11579, 11579, 11579, 11579,  5894,  7874, -1611,   947, -1611, -1611,
   -1611,  -119, -1611, -1611, -1611, -1611,   905, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611,  2410, -1611,   951, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611,   952,  1140,  1459, -1611, -1611, -1611,
    4404, 12794, 12794, 12794, 13025, 12794, 12794,   957,   965, 12794,
     807, 12794,   807, 12794,   807, 12984,   975, 13136, -1611, 11579,
   -1611, -1611, -1611, -1611, -1611,   950, -1611, -1611, 15536, 11579,
   -1611,  1205,   671,   -64, -1611, -1611,   636, -1611,   896,   655,
     971,   636, -1611,   655, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   11579, -1611, -1611,   390,   -58,   -58,   -58, -1611,   896,   896,
   -1611, 11579, -1611, -1611, -1611,  3663, -1611,   359,  8121, -1611,
   11579,   978, -1611,   323,  1012,  8368,   159,   974,  3910,   204,
     204,   204,  8615,   323,   323, -1611, 11579,  1208, -1611, -1611,
   -1611, -1611, -1611, -1611,  1183, -1611, -1611, -1611,   284, -1611,
     323,   323,   323,   323, -1611,   323, -1611, -1611,  1156, -1611,
      90, -1611,  1799,   518, 11579, -1611, -1611, -1611,   668, -1611,
    1215, -1611,   -86, -1611, -1611, -1611,   966, -1611, -1611,    32,
     673, -1611,   986,   987,   988, -1611, 11579, 12794, 11579, 11579,
   -1611, -1611, 11579, -1611, 11579, -1611, 11579, -1611, -1611, 11579,
   -1611, 12794,   734,   734, 11579, 11579, 11579, 11579, 11579, 11579,
     390,  2919,   390,  3167,   390, 16271, -1611,   866, -1611, -1611,
     853,   390,  1003, -1611,   997, -1611,   734,   734,   -44,   734,
     734,   390,  1217,   976,   999, 16566,   983,   -29,   999,  1000,
     977,   402, -1611,  4651,    74, 17107, 17247, 11579, 11579, -1611,
   -1611, 11579, 11579, 11579, 11579,  1020, 11579,   106, 11579, 11579,
   11579, 11579, 11579, 11579, 11579, 11579, 11579,  8862, 11579, 11579,
   11579, 11579, 11579, 11579, 11579, 11579, 11579, 11579, 17527, 11579,
   -1611,  9109, 11579,  1030, -1611,  4404, -1611,  1075,  2127,  -110,
     222,  1007,   143, -1611,   590,   648, -1611, -1611,  1034,   743,
     -37,   746,   -37,   775,   -37, -1611,   173, -1611,   475, -1611,
   12794,  1017, -1611, -1611, 15575,   384, -1611,   655, 12794, -1611,
   -1611, 12794, -1611, -1611, 13175,   995,  1213, -1611, -1611,   -87,
   -1611, -1611, -1611, 16081,   390,  4404, -1611,  1025, 12985,  1244,
   11579, 16566,  1047, 16081,  1029, -1611,  1028,  1062, 16566, -1611,
   12794,  4404, -1611, 12985,  1009, -1611,   905, -1611, -1611, -1611,
   16081, -1611, -1611, 16081, -1611,   359, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611,   205,   204, -1611,  4898,  4898,  4898,
    4898,  4898,  4898,  4898,  4898,  4898,  4898,  4898, 11579,  4898,
    4898,  4898,  4898,  4898,  4898, -1611,   655, 16176,  1050,   269,
     903,  1201,   323, 12794, 12794, 12794,  6141,  9356,  1061, 11579,
   12794, -1611, -1611, -1611, 12794,   999,  1182,  1014, 13286, 12794,
   12794, 13325, 12794, 13436, 12794,   999, 12794, 12984,   999,   975,
      14, 13475, 13586, 13625, 13736, 13775, 13886,    28,   204,  3415,
    5147,  6388, 16306,  1044,     3,   281,  1045,   274,    30,  6635,
       3,   794,    37, 11579,  1056, 11579, -1611, -1611, 12794, 12794,
   -1611, 11579,   373,    39, -1611, 11579, -1611,    42,   390, -1611,
   11579, -1611, 11579, -1611, 11579, -1611, 11579,  1023,   127, -1611,
   -1611,  1026,  1027,   145, -1611, -1611,   -91,  5396, -1611,   395,
    1024,  1033,   176,   807,  1049,  1035, -1611, -1611,  1053,  1037,
   -1611, -1611,   592,   592,  1150,  1150,  1755,  1755,  1040,   608,
    1043, -1611, 15686,   -82,   -82,   951,   592,   592,  2179, 16791,
   16826, 16661, 17387, 16401, 16921,   956, 12025,  1150,  1150,    63,
      63,   608,   608,   608,   299, 11579,  1051,  1054,   549, 11579,
    1285,  1063, 15725, -1611,   401, 13925, -1611, -1611,  2127, 11579,
   11579, 11579, 11579, 11579, 11579, 11579, 11579, 11579, 11579, 11579,
   11579, 11579, 11579, 11579, 11579, 11579, -1611, -1611, -1611, -1611,
   12794, -1611, -1611, -1611,   478, -1611,  1074, -1611,  1082, -1611,
    1083, -1611, 12984, -1611,   975,   480,   896, -1611,  1065, -1611,
   11579, -1611, -1611,   896,   896, -1611, 11579,  1088,   443, 12794,
   -1611, 11579, -1611,    46, -1611,  1025, 11579,   359, 16566,  1070,
   -1611, -1611, -1611, -1611,   455, -1611, 12985, -1611,    74, -1611,
     612, 11579, -1611,   905,  1112,  1112, -1611, -1611, -1611,   204,
     204,   204, -1611, -1611,  2373, -1611,  2373, -1611,  2373, -1611,
    2373, -1611,  2373, -1611,  2373, -1611,  2373, -1611,  2373, -1611,
    2373, -1611,  2373, -1611,  2373, 16566, -1611,  2373, -1611,  2373,
   -1611,  2373, -1611,  2373, -1611,  2373, -1611,  2373, -1611, -1611,
    1096,   323, -1611, -1611,   353, -1611,    19, -1611,   631,   731,
     795,   596,   438,  1071,  1073,  1119, 14036,  -107, 14075,   796,
   12794, 12984,   975,  1327,  1077,  1076, 12794, -1611, -1611,  1446,
    1628, -1611,  1839, -1611,  4895,  1078,  5144,   495,  1079,   564,
      74, -1611, -1611, -1611, -1611, -1611,  1081, 11579, -1611,  5645,
   15536,    11, 11579,   127,   596,   281, -1611, -1611,  1084, -1611,
   11579, 11579, -1611,  1085, -1611, 11579,   596,   715,  1086, -1611,
   -1611, 11579, 16566, -1611, -1611,   634,   674, 16436, 11579, -1611,
   11579,    47, 16566, 14186, 16566, 16566, -1611,  1092,   177, 11579,
   11579, 12794,   807,   178, -1611,  1087,   280, 11826, -1611, -1611,
     176,  1126,  1133,  1093,  1139,  1142, -1611,   369,   -37, -1611,
   11579, -1611, 11579,  9603, 11579, -1611,  1122,  1100, -1611, -1611,
   11579,  1101, -1611, 15836, 11579,  9850,  1104, -1611, 15875, -1611,
   10097, -1611, -1611, -1611, -1611, 16566, 16566, 16566, 16566, 16566,
   16566, 16566, 16566, 16566, 16566, 16566, 16566, 16566, 16566, 16566,
   16566, 16566, -1611, -1611, -1611,   896, -1611, -1611,  1149, -1611,
    1151, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, 12794, -1611, 16176, 14225, -1611,  1106,  1323,   -39,
   16566, 11579, -1611, 12794, 11579,    74,   807,   359, -1611, -1611,
   11579, -1611,  1968,  2672,    74, -1611,   380,   439, -1611, -1611,
   -1611, 12794, -1611,  1336,    19, -1611, -1611,   903, -1611, -1611,
   -1611,  1111, -1611, -1611, -1611,   679, -1611,  1157,  1115, -1611,
   -1611,  5393,   692,   697, -1611, -1611, 11579,  5642, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611,  1117, 10344,   741,
       3,   281, 16566,  1044, -1611, -1611, 16566,  1045, -1611,   769,
       3,  1121, -1611, -1611, -1611, -1611,   770, -1611, -1611, -1611,
    1154,   777,   782, 11579,   246, 11579, 11579, 11579, 14336, 14375,
    6879,   -37, -1611,  1123,  5396,   446, -1611, -1611,  1165, -1611,
   -1611,   176,  1127,   164, 12794, 14486, 12794, 14525, -1611,   482,
   14636, -1611, 11579, 16696, 11579, -1611, 14675,  5396, -1611,   492,
   11579, -1611, -1611, -1611,   522, -1611, -1611, -1611, -1611, -1611,
   -1611,  1125,   896, -1611, -1611, 11579,  1166, 11579,   330,   896,
   16566,   803,   -37, -1611, 16081, -1611,   323, -1611,   807,  1171,
    1132,     4,   212, -1611, -1611,  1336,   390,  1138,  1141, -1611,
   -1611, 11579,  1184,  1161, 11579, -1611, -1611, -1611, -1611,  1144,
    1145,  1152, 11579, 11579, 11579,  1153,  1333,  1155,  1159, 10591,
   -1611,   552, 11579,   281, -1611, 11579,   715, -1611, 11579, 11579,
    1125, -1611, -1611, 11579, 11579,   786, 11579, 11579, 14786, 16566,
   16566, -1611, -1611, -1611,  1167, -1611,   410, -1611,  1160, -1611,
   -1611, 10838, -1611, -1611,  7128, -1611,   812, -1611, -1611, -1611,
   12794, 14825, 14936, -1611,   456, -1611, 14975, -1611, -1611, 15086,
   -1611, 16566, -1611, -1611,   164,   612,  4157, -1611,   -37, -1611,
      12, 12794,   -26, -1611, 17686, -1611, -1611, -1611, -1611,  1333,
    1333, 15125,  1169,  1163, 15236,  1168,  1170,  1172, 11579, -1611,
   11579,  1150,  1150,  1150, 11579, -1611, -1611,  1333,  1333, -1611,
   15275, -1611, 16531, -1611, 16531, -1611,  1189,  1150, -1611,  1179,
    1189, 16531, 11579, 16566, 16566,   259,   316, -1611,  1174, -1611,
   11579, 16661, -1611, -1611,   813, -1611, -1611,  1175, -1611, -1611,
   -1611, -1611, 11085, 11332, -1611, -1611, -1611, -1611, -1611, 16566,
     359, 12794,   -26,   914,  4404,   323, 17686,  -103,  -103, -1611,
   11579, 11579, -1611,  1333,  1333,   596,  1176,  1177,   999,  -103,
     596, -1611,  1365,  1190,  1199,  1200, -1611,  1202,  1191, 16531,
   11579, 11579, -1611,   316, -1611, 16696, -1611, -1611, -1611, -1611,
   11579, 11579, 16566, -1611,   914,  4404,  4404, -1611,  2127, -1611,
     359,   596,  1044,  1197, -1611,  1181,  1192, 15386, 15425,  -103,
    -103,  1044,  1193, -1611, -1611,  1194,  1206,  1210, 11579,  1203,
    1207,  1216, -1611, -1611,  1214, 16566, 16566, -1611, -1611, 16566,
    4404, -1611,  2127, -1611,  2127, -1611, -1611,   557,  1212, -1611,
   -1611, -1611, -1611, -1611,  1218,  1219, -1611, -1611, -1611, -1611,
   16566, -1611, -1611, -1611, -1611, -1611,  2127, -1611, -1611, -1611,
     596, -1611, -1611, -1611,   568, -1611
};

/* YYDEFACT[STATE-NUM] -- Default reduction number in state STATE-NUM.
   Performed when YYTABLE does not specify something else to do.  Zero
   means the default is an error.  */
static const yytype_int16 yydefact[] =
{
       2,   155,     1,   405,     0,     0,     0,   737,   406,     0,
     729,   729,   729,    74,    75,     0,     0,    15,     3,     0,
      10,     9,     8,    16,     0,     7,   717,     6,    11,     5,
       4,    13,    12,    14,   116,   117,   115,   133,   135,    45,
      64,    61,    62,     0,    47,    48,    49,     0,     0,    50,
      59,    46,   321,   320,   729,   729,    22,    21,   717,   731,
     730,   951,   941,   946,     0,   373,    43,   141,   142,   143,
       0,     0,     0,   144,   146,   153,     0,   140,    17,   755,
     754,   311,   739,   758,   718,   719,     0,     0,     0,     0,
       0,     0,    51,     0,     0,    60,     0,     0,    57,     0,
       0,   729,     0,    18,     0,     0,     0,   375,     0,     0,
     152,   147,     0,     0,     0,     0,     0,     0,   156,   757,
     756,   312,   314,   741,   740,     0,   760,   759,   763,   721,
     720,   723,   131,   132,   121,   122,   126,   125,   127,   129,
     119,     0,     0,     0,     0,   118,   136,    65,    63,    53,
      54,    52,    59,    56,    55,   732,   734,   323,   322,   736,
       0,   738,    19,    20,    23,   952,   942,   947,   374,    41,
      44,   151,     0,   148,   149,   150,   154,   316,   315,   318,
     313,   742,     0,   751,   713,   642,    26,    27,    31,     0,
     128,   123,   124,   130,   111,   112,   101,   102,   106,   105,
     107,   109,    99,     0,     0,    98,   113,     0,     0,    58,
       0,   735,     0,    25,   857,     0,     0,    42,   145,     0,
       0,   743,   752,     0,   764,   715,     0,     0,   644,     0,
      28,    29,    30,   108,   103,   104,   110,     0,     0,   134,
     120,     0,    24,     0,     0,   943,   948,     0,   247,   248,
     249,   250,   251,   252,   253,   254,   255,   256,   257,   258,
     259,   260,   261,   262,   263,   264,   265,   266,   267,   268,
     269,   270,   271,   272,   273,   274,   275,   276,   277,   278,
     279,   280,   281,   282,   283,   284,   285,   286,   287,   288,
     289,   290,   291,   292,   293,   294,   295,   296,   297,   298,
     299,   300,   301,   302,   303,   304,   305,   306,   307,   308,
     309,   310,     0,     0,   163,   157,     0,   838,   841,   844,
     845,   839,   842,   840,   843,     0,   725,   749,   761,   714,
     722,   642,     0,   137,     0,   139,     0,   702,   700,   724,
     100,   114,     0,     0,     0,     0,     0,     0,   772,   831,
     773,   847,   774,   778,   779,   780,   781,   837,   785,   786,
     787,   788,   789,   790,   791,   832,   833,   834,   835,   911,
     777,   784,   836,   918,   925,   775,   782,   776,   783,   792,
     793,   794,   795,   796,   797,   798,   799,   800,   801,   802,
     803,   804,   805,   806,   807,   808,   809,   810,   811,   812,
     813,   814,   815,   816,   817,   818,   819,   820,   821,   822,
     823,   824,   825,   826,   827,   828,   829,   830,     0,     0,
       0,     0,   846,   872,   875,   873,   874,   938,   733,   860,
     861,   858,   859,   953,   679,   685,   241,   242,   239,   166,
     167,   169,   168,   170,   171,   172,   173,   199,   200,   197,
     198,   190,   201,   202,   191,   188,   189,   240,   223,     0,
     238,   203,   204,   205,   206,   177,   178,   179,   174,   175,
     176,   187,     0,   193,   194,   192,   185,   186,   181,   180,
     182,   183,   184,   165,   164,   222,     0,   195,   196,   642,
     160,   350,   319,   746,   744,     0,   753,   656,   765,     0,
       0,   138,     0,     0,     0,     0,   701,     0,   878,   902,
     905,     0,   908,   898,     0,     0,   912,   919,   926,   932,
     935,     0,   356,   888,   893,   887,     0,   901,   897,   890,
       0,     0,   892,   876,     0,   853,   944,   949,   243,   244,
     237,   221,   245,   224,   207,     0,   158,   404,   670,   671,
       0,     0,     0,   317,     0,   725,     0,   726,     0,   750,
     660,   716,   643,     0,     0,   547,   548,     0,     0,     0,
       0,   541,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   837,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   631,     0,     0,     0,   462,   464,   463,
     466,   467,   468,   469,   470,     0,     0,    37,   358,     0,
       0,     0,     0,     0,   354,     0,   444,   445,   545,   544,
     625,   542,   616,   615,   614,   613,   155,   619,   543,   618,
     617,   589,   549,   590,     0,   550,     0,   546,   956,   960,
     957,   958,   959,   704,     0,   705,     0,   698,   699,   697,
       0,     0,     0,     0,     0,     0,     0,     0,   863,     0,
     157,     0,   157,     0,   157,     0,     0,     0,   883,   354,
     882,   895,   896,   889,   891,     0,   894,   877,     0,     0,
     940,   939,   954,   373,   866,   867,     0,   680,   675,     0,
       0,     0,   686,     0,   246,   226,   227,   229,   228,   230,
     231,   232,   233,   225,   234,   235,   236,   210,   211,   213,
     212,   214,   215,   216,   217,   208,   209,   218,   219,   220,
       0,   402,   403,     0,   642,   642,   642,   159,   162,   161,
     352,     0,    76,    77,    89,   390,   388,     0,     0,    96,
       0,     0,   389,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   329,     0,     0,   345,   340,
     337,   336,   338,   339,   324,   372,   351,   331,   625,   330,
       0,    84,    85,    82,   343,    83,   344,   346,   408,   335,
       0,   332,   471,   747,     0,   727,   745,   658,     0,   657,
       0,   762,   642,  1002,  1005,   378,   382,   381,   387,     0,
       0,   430,     0,     0,     0,  1038,     0,     0,   358,     0,
     421,   424,     0,   427,     0,  1042,     0,  1011,  1020,     0,
    1008,     0,   577,   578,     0,     0,     0,     0,     0,     0,
       0,   980,     0,     0,     0,  1018,  1045,     0,   362,   365,
       0,     0,     0,  1047,  1056,   465,   554,   553,   591,   552,
     551,     0,     0,     0,  1056,   439,     0,   373,  1056,  1056,
       0,   446,   623,     0,   454,     0,     0,     0,     0,   579,
     580,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   531,     0,
     703,     0,     0,     0,   708,     0,   712,     0,   471,     0,
       0,     0,   868,   881,     0,     0,   848,   862,     0,     0,
     160,     0,   160,     0,   160,   677,     0,   683,     0,   849,
       0,  1056,   886,   870,     0,     0,   854,     0,     0,   681,
     945,     0,   687,   950,     0,     0,   766,   667,   668,   690,
     672,   674,   673,     0,     0,     0,   394,   391,   439,     0,
       0,   376,     0,     0,     0,   349,     0,     0,    68,    91,
       0,     0,   399,   396,   445,   457,   155,   371,   369,   370,
       0,   347,   348,     0,    87,     0,   460,   327,   334,   341,
     342,   393,   398,   407,     0,     0,   333,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   326,     0,     0,     0,     0,
     650,   653,     0,     0,     0,     0,   994,     0,     0,     0,
       0,  1028,  1031,  1034,     0,  1056,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1056,     0,     0,  1056,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  1014,   972,   980,     0,  1023,     0,     0,     0,
     980,     0,     0,     0,     0,     0,   983,  1050,     0,     0,
      40,     0,    38,     0,  1049,  1057,   359,     0,     0,  1025,
    1057,   355,     0,   689,     0,   688,     0,     0,  1057,   971,
     582,     0,     0,   518,   515,   517,     0,   354,   534,     0,
       0,     0,     0,   157,     0,     0,   602,   601,     0,     0,
     603,   607,   555,   556,   568,   569,   566,   567,     0,   596,
       0,   587,     0,   620,   621,   622,   557,   558,   573,   574,
     575,   576,     0,     0,   571,   572,   570,   564,   565,   560,
     559,   561,   562,   563,     0,     0,     0,   524,     0,     0,
       0,     0,     0,   539,     0,     0,   707,   710,   471,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   711,   879,   903,   906,
       0,   909,   899,   850,     0,   913,     0,   920,     0,   927,
       0,   933,     0,   936,     0,     0,   360,  1057,     0,   871,
       0,   855,   955,   676,   682,   669,     0,     0,     0,     0,
     691,     0,    92,     0,   395,   392,     0,     0,   377,     0,
      93,    94,    66,    67,     0,   400,   397,   446,   454,   353,
      71,     0,   350,   155,     0,     0,   420,   419,   368,     0,
       0,     0,   493,   502,   481,   503,   482,   505,   484,   504,
     483,   506,   485,   496,   475,   497,   476,   498,   477,   507,
     486,   508,   487,   495,   473,   474,   509,   488,   510,   489,
     499,   478,   500,   479,   501,   480,   494,   472,   748,   728,
       0,   156,   651,   652,   653,   654,   645,   661,     0,     0,
       0,   995,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1051,   592,     0,
       0,   593,     0,   624,     0,     0,     0,     0,     0,     0,
     454,   626,   627,   628,   629,   630,     0,     0,   981,     0,
     439,   980,     0,     0,     0,     0,   989,   990,     0,   997,
       0,     0,   987,     0,  1026,     0,     0,     0,     0,   985,
    1027,     0,  1017,   982,  1046,     0,     0,    34,     0,  1048,
       0,     0,   440,     0,   962,   961,   581,     0,     0,     0,
       0,     0,   157,     0,   535,     0,     0,     0,   538,   536,
       0,     0,     0,     0,     0,     0,   452,     0,   160,   598,
       0,   604,     0,     0,     0,   585,     0,     0,   608,   612,
       0,     0,   588,     0,     0,     0,     0,   525,     0,   532,
       0,   583,   540,   706,   709,   481,   482,   484,   483,   485,
     475,   476,   477,   486,   487,   473,   488,   489,   478,   479,
     480,   472,   880,   904,   907,   869,   910,   900,     0,   864,
       0,   914,   916,   921,   923,   928,   930,   934,   678,   937,
     684,   884,     0,   357,     0,     0,   768,     0,   769,   693,
     692,     0,   401,     0,     0,   454,   157,     0,    69,    70,
       0,    86,    78,     0,   454,   409,     0,     0,   492,   490,
     491,     0,   666,   648,   645,   646,   647,   650,  1003,  1006,
     379,     0,   384,   385,   383,     0,   433,     0,     0,   436,
     431,     0,     0,     0,  1039,  1037,   358,     0,   422,   425,
     428,  1043,  1041,  1012,  1021,  1019,  1009,     0,     0,     0,
     980,     0,  1015,   973,   996,   988,  1016,  1024,   986,     0,
     980,     0,   992,   993,  1000,   984,     0,   363,   366,    35,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   160,   537,     0,   354,     0,   449,   450,     0,   448,
     447,     0,     0,     0,     0,     0,     0,     0,   513,     0,
       0,   609,     0,   597,     0,   586,     0,   354,   526,     0,
       0,   584,   533,   529,     0,   852,   865,   851,   917,   924,
     931,   356,   361,   856,   767,     0,     0,     0,     0,    97,
      95,     0,   160,    72,     0,    79,     0,   325,   157,     0,
       0,   700,     0,   649,   662,   648,     0,     0,     0,   380,
     386,     0,     0,     0,     0,   432,  1029,  1032,  1035,     0,
       0,     0,     0,     0,     0,     0,   994,     0,     0,     0,
     632,     0,     0,     0,   998,     0,     0,   991,     0,     0,
     356,    32,    39,     0,     0,     0,     0,     0,     0,   964,
     963,   516,   641,   519,     0,   511,     0,   456,     0,   453,
     455,     0,   441,   459,     0,   640,     0,   638,   514,   635,
       0,     0,     0,   634,     0,   527,     0,   530,   885,     0,
     771,   694,    90,   328,     0,    71,     0,    88,   160,   410,
     700,     0,     0,   659,     0,   664,   696,   695,   655,   994,
     994,     0,     0,     0,     0,     0,     0,     0,   354,  1052,
     358,   423,   426,   429,     0,   995,  1013,   994,   994,   594,
       0,   633,  1054,   999,  1054,  1001,  1054,   364,   367,    36,
    1054,  1054,     0,   966,   965,     0,     0,   522,     0,   451,
       0,   442,   599,   605,     0,   639,   637,     0,   636,   770,
     458,    73,   390,     0,    80,    84,    85,    82,    83,    81,
       0,     0,     0,     0,     0,     0,     0,   979,   979,   434,
       0,     0,   437,   994,   994,   969,     0,     0,  1056,   979,
     969,   595,     0,     0,     0,     0,    33,     0,     0,  1054,
       0,     0,   520,     0,   512,   443,   600,   606,   610,   528,
       0,     0,   396,   461,     0,     0,     0,   418,   471,   663,
       0,     0,   976,  1056,   978,     0,     0,     0,     0,   979,
     979,   970,     0,  1040,  1053,     0,     0,     0,     0,     0,
       0,     0,  1062,  1058,     0,   968,   967,   523,   611,   397,
       0,   416,   471,   414,   471,   417,   665,     0,  1057,   977,
    1004,  1007,   435,   438,     0,     0,  1036,  1044,  1022,  1010,
    1055,  1060,  1061,  1063,  1059,   412,   471,   415,   413,   974,
       0,  1030,  1033,   411,     0,   975
};

/* YYPGOTO[NTERM-NUM].  */
static const yytype_int16 yypgoto[] =
{
   -1611, -1611, -1611, -1611, -1611, -1611, -1611,   609,  1364, -1611,
   -1611, -1611, -1611, -1611, -1611,  1471, -1611, -1611, -1611,   954,
     481, -1611,  1322, -1611, -1611,  1386, -1611, -1611, -1611,  -229,
      -1, -1611, -1611, -1611,  -226, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611,  1243, -1611, -1611,   -42,   -33,
   -1611, -1611, -1611,   449,   695,  -549,  -624,  -889, -1611, -1611,
   -1611, -1611, -1610, -1611, -1611,     7,  -203,  -314,  -547, -1611,
     242, -1611,  -668, -1469,  -791,  -237,  -529, -1611, -1611, -1611,
   -1611,  -646,     0, -1611, -1611, -1611, -1611, -1611,  -221,  -220,
    -219, -1611,  -213, -1611, -1611, -1611,  1494, -1611,   252, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611,  -116,  -206,   277,   -72,   110, -1186,  -727, -1611,
    -756, -1611, -1611,  -548,   638, -1611, -1611, -1611, -1556, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,   846, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611,  -164,     9,  -124,     5,
     210, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,   371,
    -516, -1010, -1611,  -524, -1008, -1611,  -923,  -121,  -118, -1611,
    -643, -1545, -1611,  -469, -1611, -1611,  1451, -1611, -1611, -1611,
     955,  1089,   108, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611,  -788,  -222, -1611,   962, -1611, -1611, -1611,
    1158, -1611, -1611, -1611,  -476, -1611, -1611,  -437, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611,  -202, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611,   963,  -733,  -289,  -834,  -806, -1611, -1611, -1297,
   -1036, -1611, -1611, -1611, -1313,  -144, -1577, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611,   163,  -588, -1611, -1611,
   -1611,   685, -1611, -1611, -1611, -1611, -1611, -1611, -1611, -1611,
   -1611, -1611, -1611, -1611, -1611, -1611, -1353,  -849, -1611
};

/* YYDEFGOTO[NTERM-NUM].  */
static const yytype_int16 yydefgoto[] =
{
       0,     1,    17,   164,    58,   213,    18,   189,   205,  1749,
    1550,  1661,   840,   618,   170,   619,   109,    20,    21,    49,
      50,    51,    98,    22,    41,    42,   753,   754,  1480,  1481,
     685,   756,  1616,  1706,   757,   758,  1241,   759,   954,   760,
     761,   762,   763,  1474,   962,   206,   207,    37,    38,    39,
     228,    73,    74,    75,    76,    24,   490,   553,   315,   122,
      25,   179,   316,   180,   219,   491,   159,   975,  1252,   766,
     554,   767,   853,   670,   842,  1205,   620,  1078,  1659,  1079,
    1660,   769,   621,   770,   796,  1025,  1629,   622,   771,   772,
     773,   774,   775,   776,   777,   723,   778,   994,  1486,  1246,
     779,   623,  1039,  1642,  1040,  1643,  1042,  1644,   624,  1030,
    1635,   625,   854,  1683,   626,  1396,  1397,  1113,   977,   627,
    1015,  1243,   628,   907,  1253,   781,   629,   630,  1105,   631,
    1381,  1756,  1382,  1813,   632,  1160,  1592,   633,   855,  1574,
    1816,  1576,  1817,  1690,  1858,   635,   547,  1497,  1624,  1294,
    1296,  1022,   560,  1018,   792,  1714,  1786,   548,   549,   550,
     925,   926,   536,   927,   928,   537,  1096,   947,   948,  1718,
     650,   507,   338,   339,   225,   331,    85,   131,    27,   185,
     494,    99,   100,   210,   101,    28,    55,   125,   182,    29,
     326,   558,   555,  1016,   496,   223,   224,    83,   128,   498,
      30,   183,   328,   949,   636,   325,   424,   425,  1194,   682,
     244,   426,   918,  1596,  1202,   911,   533,   427,   651,  1442,
     930,  1601,   656,  1447,   652,  1443,   653,  1444,   655,  1446,
     659,  1451,   660,  1598,   661,  1453,   662,  1599,   663,  1455,
     664,  1600,   665,  1457,   666,  1459,   688,    31,   105,   215,
     434,   689,    32,   106,   216,   435,   693,    33,   104,   214,
     535,   937,   637,   859,  1842,   860,  1064,  1833,  1834,  1835,
    1065,  1077,  1360,  1354,  1349,  1544,  1304,   638,  1023,  1627,
    1024,  1628,  1049,  1648,  1046,  1646,  1066,   843,   639,  1047,
    1647,  1067,   640,  1310,  1725,  1311,  1726,  1312,  1727,  1034,
    1639,  1044,  1645,   837,   844,   641,  1803,  1086,   642
};

/* YYTABLE[YYPACT[STATE-NUM]] -- What to do in state STATE-NUM.  If
   positive, shift that token.  If negative, reduce the rule whose
   number is the opposite.  If YYTABLE_NINF, syntax error.  */
static const yytype_int16 yytable[] =
{
      23,   931,   492,   905,   906,  1091,   780,   765,   836,  1097,
    1099,   790,   987,   691,    54,    66,    77,  1037,    78,   423,
     686,   229,   330,   978,   979,   768,  1221,  1070,  1345,  1110,
     561,  1196,  1534,  1198,  1357,  1200,   920,  1327,   922,   428,
     924,  1329,  1057,   802,  1068,   146,  1072,   523,  1337,  -155,
    1355,   671,  1476,  1083,    34,    35,  1058,  1361,    94,  1368,
     687,   692,  1370,  1087,  1058,  1495,  1471,  1553,   646,  1736,
      77,    77,    77,    64,   524,   525,  1712,   864,  1111,  1093,
     172,   787,  1208,   875,   865,   866,   877,   878,    56,   956,
      59,   132,   133,    95,   856,   862,    60,   681,  1063,   156,
    1063,   161,   972,   765,  1785,    65,   856,   114,   115,   116,
     673,  1383,  -915,   226,    77,    77,    77,    77,   108,  1507,
    -922,   768,     2,  1383,   877,   878,   534,  1093,   551,     3,
    1187,   243,  1698,  1508,    57,  -857,   545,  1093,   184,   863,
     647,   226,  1787,  1788,  1527,  1218,  1095,  1094,  1219,   799,
     648,  1220,     4,   108,     5,  1831,     6,   831,   833,   211,
    1799,  1800,     7,   102,  1496,  1782,  1223,   499,  1384,   194,
     195,   938,     8,   898,   899,   227,  1830,   526,     9,   803,
     804,   527,  -915,   171,    40,   333,  1314,  -915,   765,   221,
    -922,  1748,  1303,   332,  1095,  -922,  1325,   534,   552,  1328,
    1812,   765,    10,   227,  1095,  -915,   768,   649,   856,   160,
     939,   898,   899,  -922,    64,   942,  1839,  1840,  1654,   768,
     869,   870,   245,   246,   668,  1383,    86,   335,   875,  1344,
     876,   877,   878,   879,    79,    80,   157,    81,   880,  1711,
      87,   422,   506,   669,   157,    13,    65,  1781,   528,    36,
     506,   433,   529,  -929,  1330,   530,   672,  1857,   158,  1167,
    1218,   995,  1218,    11,    12,    82,   158,    14,  1248,  1218,
     531,  1218,  1385,  1112,  1218,    87,   532,   805,  1218,  1218,
      96,   134,   135,   423,   136,   137,   138,   139,   117,  1611,
     140,    97,   501,   141,    13,   721,   806,   788,  1618,    13,
    1371,  1512,   218,  1130,  1513,  1531,   895,   896,   897,  1224,
    -521,    87,   423,   118,   423,   674,    14,   142,   898,   899,
    1131,    14,   545,  -929,  1377,  1235,    13,   226,  -929,   423,
     423,  1338,   493,   675,   143,   497,   500,   144,   722,   676,
    1743,  1378,  1391,  1093,  1093,  1681,  -929,    13,    14,   728,
     729,   764,  1392,  1556,  1094,   786,   334,   791,   765,   196,
     197,    52,   198,   199,   200,   201,    52,    15,   202,    14,
    1036,   141,   423,   423,  1386,   684,   768,    13,    16,   534,
    -521,   563,   564,    53,  1050,  -521,    59,   546,    53,   227,
    1393,  1804,    60,  1805,    84,   203,   336,  1807,  1808,    14,
    1493,   570,    88,  -521,  1244,   684,    52,   572,   765,  1394,
    1095,  1095,  1093,  1201,  1395,   204,    13,   814,    13,   337,
    1295,   522,  1666,   959,   765,  1093,   768,  1238,    53,   423,
     423,   423,   969,   423,   423,  1810,  1190,   423,    14,   423,
      14,   423,   768,   423,   579,   580,    90,   784,   534,   909,
     910,   912,  1204,   914,   915,  1557,  1854,   919,   534,   921,
     123,   923,  1188,  1245,   616,   974,   124,  1501,   768,   768,
     768,   768,   768,   768,   768,   768,   768,   768,   768,  1095,
     768,   768,   768,   768,   768,   768,   940,  1364,   523,  1398,
     943,  1836,  1095,   557,  1653,   559,  1411,  1369,    64,   858,
    1351,   117,  1846,  1352,  1656,   422,   336,  1101,    89,  1573,
    1346,  1347,  1343,  1412,    43,   524,   525,   582,   583,   110,
     111,   112,  1488,  1489,  1490,  1247,  1291,    13,    92,   337,
      65,  1353,    52,  1234,   422,  1530,   422,  1563,  1348,    44,
      45,    46,  1874,  1875,   616,   974,  1607,   724,   726,    14,
    1540,   422,   422,   755,    53,   785,    52,    93,    64,   789,
    1316,    52,  1226,   173,   174,   175,   176,   422,   800,    91,
      47,   149,   150,   644,   151,   594,   595,   596,    53,   238,
      48,   945,   107,    53,    64,   423,  1298,  1299,    13,   220,
      65,   230,   231,  1101,   422,   422,   645,  1313,  1102,   423,
     608,  1571,  1319,  1320,   946,  1322,   239,  1324,  1063,  1326,
      14,  1533,  1619,   865,   866,   795,    65,  1210,   526,   957,
     113,    43,   527,  1063,  1477,   119,  1572,  1387,  1021,   865,
     866,  1667,   614,  1226,  1467,  1478,  1479,  1620,   147,  1222,
      13,  1103,  1343,  1117,  1121,   904,    44,    45,    46,  1230,
     690,   422,   422,   422,  1388,   422,   422,  1468,  1135,   422,
    1422,   422,    14,   422,   523,   422,  1239,  1758,   684,  1240,
    1226,  1619,  1674,   114,   115,   116,  1161,    47,  1571,    13,
    1460,   936,    13,   114,    13,   116,  1458,    48,  1343,   528,
    1035,   524,   525,   529,  1484,  1475,   530,  1502,  1621,    13,
    1045,    14,    67,  1048,    14,  1677,    14,   684,   423,   108,
    1448,   531,   684,  1767,  1226,  1203,   423,   532,  1449,   423,
    1461,    14,    13,  1704,  1226,  1640,   807,   684,  1206,  1462,
     120,    68,   556,   121,  1212,  1524,  1213,   504,    97,  1214,
     505,  1688,   965,   506,    14,   808,  1416,  1109,   423,   869,
     870,  1695,   981,   982,  1226,   865,   866,   875,  1561,   876,
     877,   878,   879,  1417,   523,   869,   870,   880,    13,   988,
     989,   990,   991,   875,   992,   876,   877,   878,   879,   996,
     152,  1697,   557,   880,  1226,  1164,   815,    13,    77,  1343,
      14,   524,   525,   856,   526,   155,   684,   169,   527,  1027,
    1343,   423,   423,   423,  1526,   816,   208,   422,   423,    14,
    1383,  1741,   423,  1288,    69,   725,  1889,   423,   423,  1780,
     423,   422,   423,  1300,   423,   423,   534,  1895,  1309,   429,
    1191,  1676,  1811,   893,   894,   895,   896,   897,    13,  1225,
      13,  1365,  1366,    70,   430,   157,   329,   898,   899,   431,
      64,   432,  1612,  1204,  1694,  1703,   423,   423,   157,   165,
      14,  1104,    14,   898,   899,   528,   684,   158,   684,   529,
     166,  1498,   530,  1511,  1547,    13,  1206,  1206,    13,  1517,
     158,   167,    65,    13,   534,   935,   168,   531,  1192,  1462,
    1462,   869,   870,   532,   526,   181,    13,    14,   527,   875,
      14,    13,   877,   878,   879,    14,   684,  1186,   818,   880,
    1302,   684,  1028,  1472,  1548,   126,   129,    71,    14,  1631,
    1409,   127,   130,    14,   684,    95,    72,   819,   217,   684,
     422,  1029,  1637,   212,  1211,   780,   765,  1638,   422,  1797,
    1541,   422,   162,  1542,  1560,   858,  1543,   523,   163,  1845,
     190,   191,   192,   858,   768,   177,   193,   233,   234,   235,
    1292,   178,   114,   236,   222,   528,  1293,  1652,   423,   529,
     422,  1499,   530,  1226,   524,   525,   240,   865,   866,   534,
     423,   317,   534,  1195,  1869,   318,  1197,   531,  1445,   898,
     899,   237,  1242,   532,  1708,  1655,  1658,   423,   241,   319,
     320,  1226,  1226,  1663,   321,   322,   323,   324,  1664,  1226,
     242,   534,  1752,   243,  1226,  1199,  1289,  1469,  1226,  1358,
    1351,  1297,  1359,   422,   422,   422,   976,   976,   976,  1632,
     422,   534,   534,   487,   422,  1500,  1510,  1204,   327,   422,
     422,   340,   422,   488,   422,   986,   422,   422,   534,   534,
     153,   154,  1763,  1818,  1832,  1832,    44,    45,    46,   986,
    1796,  1649,  1841,   616,   974,   489,  1832,  1841,   495,  1784,
    1746,   186,   187,  1080,  1081,  1750,   502,   526,   422,   422,
     647,   527,   186,   187,   188,   230,   231,   232,   423,   423,
     648,  1074,  1075,  1076,   423,   950,   951,   952,  1867,    61,
      62,    63,   503,   511,   508,   514,  1832,  1832,   509,   510,
     512,   867,   868,   869,   870,   871,   513,   516,   872,   873,
     874,   875,   517,   876,   877,   878,   879,   518,   519,   520,
     521,   880,   534,   881,   882,   538,   539,  1684,  1827,  1825,
    1826,   540,   542,   541,   543,   643,   657,   649,   528,   544,
     562,   658,   529,   679,   694,   530,   793,  1894,   720,   423,
     727,    16,   794,  1613,   801,   809,   812,  1424,   810,   814,
     531,   865,   866,   811,   813,   817,   532,   820,   821,  1861,
    1863,  1860,   824,   903,   825,   986,   826,   838,   839,   690,
     422,   827,   964,  1450,   890,   891,   892,   893,   894,   895,
     896,   897,   422,   828,   829,   917,   941,   932,   861,   901,
     902,   898,   899,   970,  1885,   523,   916,   966,   984,   422,
     985,  1529,   993,  1020,  1026,  1031,  1032,  1033,  1084,  1085,
    1088,  1090,  1098,  1089,  1128,   986,  1100,   765,   523,  1539,
     423,  1092,   524,   525,  1166,  1546,   995,  1189,  1193,  1207,
     986,   423,  1551,  1216,  1552,   768,  1217,  1226,  1227,  1682,
    1602,  1229,  1231,  1232,  1290,   524,   525,  1233,  1295,   423,
    1237,  1609,   976,  1317,  1783,  1307,  1343,  1350,   765,   765,
    1617,  1363,  1376,  1389,  1379,  1380,  1419,  1579,  1399,  1622,
    1492,  1390,  1401,  1400,  1702,  1402,   768,   768,  1403,  1589,
    1705,  1404,  1466,  1473,  1594,   867,   868,   869,   870,  1414,
     422,   422,  1415,   765,  1452,   875,   422,   876,   877,   878,
     879,  1420,  1454,  1456,  1463,   880,  1485,   881,   882,  1491,
    1503,   768,  1504,  1505,  1516,   976,  1515,  1522,  1525,  1528,
    1566,  1535,  1538,  1545,  1824,   526,  1562,  1567,   634,   527,
    1555,  1568,   423,  1569,   423,  1608,  1570,   654,  1582,  1584,
     523,  1581,  1590,  1595,  1605,  1597,  1606,   667,   526,  1623,
    1630,  1633,   527,  1634,  1686,  1649,  1662,   678,  1657,  1678,
    1700,   422,  1675,   669,  1680,  1709,    13,   524,   525,  1710,
    1682,   893,   894,   895,   896,   897,  1719,  1806,  1722,  1720,
     782,  1723,  1728,  1735,  1729,   898,   899,  1757,    14,  1790,
    1730,  1734,  1651,  1737,   684,  1802,   528,  1738,  1848,  1759,
     529,  1791,  1315,   530,  1850,  1851,  1793,  1852,  1794,  1868,
    1795,   822,   823,  1814,  1819,  1843,  1844,  1665,   531,   528,
    1870,  1883,   835,   529,   532,   986,   530,  1849,  1853,  1082,
     145,  1871,  1876,  1877,   835,   846,   847,   848,   849,   850,
    1881,   531,   422,  1603,  1882,  1878,  1823,   532,   423,  1879,
    1890,  1884,    19,   422,   209,   148,  1771,  1891,  1892,   523,
    1774,   341,   755,  1019,  1483,  1775,  1776,  1777,  1764,   423,
     526,   422,   523,  1778,   527,    26,   908,  1487,  1770,  1679,
    1565,  1715,  1626,  1625,  1494,  1716,   524,   525,  1717,   103,
     783,  1847,  1745,   986,  1537,   515,  1866,     0,  1071,   524,
     525,     0,     0,     0,     0,   934,   976,   976,   976,   797,
     798,   986,     0,   986,     0,   986,     0,   986,     0,   986,
       0,   986,     0,   986,     0,   986,     0,   986,     0,   986,
       0,   986,     0,     0,   986,     0,   986,     0,   986,   423,
     986,   528,   986,     0,   986,   529,   944,  1514,   530,     0,
       0,     0,     0,     0,   422,     0,   422,   953,     0,     0,
       0,   958,     0,   531,   961,     0,   963,     0,     0,   532,
       0,   968,     0,     0,   973,     0,     0,     0,   980,     0,
       0,     0,   983,     0,     0,     0,     0,     0,     0,   526,
       0,     0,     0,   527,     0,  1707,     0,     0,  1798,     0,
       0,  1713,   526,     0,     0,   647,   527,     0,     0,     0,
    1017,     0,     0,     0,     0,   648,  1255,  1257,  1259,  1261,
    1263,  1265,  1267,  1269,  1271,  1273,     0,  1276,  1278,  1280,
    1282,  1284,  1286,     0,   835,  1038,   957,     0,  1041,     0,
    1043,   523,     0,    13,     0,     0,     0,     0,     0,     0,
    1051,  1052,  1053,  1054,  1055,  1056,     0,  1062,     0,  1062,
     528,     0,     0,     0,   529,    14,  1518,   530,   524,   525,
     422,     0,   649,   528,     0,     0,     0,   529,     0,     0,
     530,     0,   531,     0,  1225,     0,     0,     0,   532,     0,
       0,   422,     0,  1122,  1123,   531,     0,  1124,  1125,  1126,
    1127,   532,  1129,     0,  1132,  1133,  1134,  1136,  1137,  1138,
    1139,  1140,  1141,  1143,  1144,  1145,  1146,  1147,  1148,  1149,
    1150,  1151,  1152,  1153,     0,  1162,     0,     0,  1165,     0,
       0,  1168,     0,     0,     0,     0,  1104,     0,     0,   707,
     708,   709,   710,   711,   712,   713,   714,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   865,   866,   715,     0,
       0,   422,     0,     0,  1829,     0,     0,     0,   716,     0,
       0,   526,     0,     0,     0,   527,     0,     0,   717,   718,
     719,   958,     0,     0,     0,     0,  1228,     0,     0,   -81,
       0,     0,     0,  1104,     0,     0,     0,  1236,     0,     0,
     865,   866,     0,     0,     0,     0,     0,  1865,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1254,  1256,  1258,  1260,  1262,  1264,  1266,
    1268,  1270,  1272,  1274,  1275,  1277,  1279,  1281,  1283,  1285,
    1287,  1887,   528,  1888,     0,     0,   529,     0,  1519,   530,
       0,     0,   523,  1306,     0,  1308,     0,     0,     0,     0,
       0,     0,     0,     0,   531,  1893,     0,     0,   986,     0,
     532,     0,     0,     0,     0,     0,     0,     0,     0,   524,
     525,     0,     0,     0,     0,   846,  1340,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,     0,  1362,
     875,   835,   876,   877,   878,   879,     0,  1367,     0,     0,
     880,   835,   881,   882,     0,     0,  1372,     0,  1373,     0,
    1374,     0,  1375,     0,     0,     0,   997,   998,   999,  1000,
    1001,  1002,  1003,  1004,   867,   868,   869,   870,   871,  1005,
    1006,   872,   873,   874,   875,  1007,   876,   877,   878,   879,
       0,     0,     0,     0,   880,  1008,   881,   882,  1009,  1010,
    1615,     0,   883,   884,   885,  1011,  1012,  1013,   886,   865,
     866,     0,     0,     0,   891,   892,   893,   894,   895,   896,
     897,  1413,   526,     0,     0,  1418,   527,     0,     0,     0,
     898,   899,     0,     0,     0,  1425,  1426,  1427,  1428,  1429,
    1430,  1431,  1432,  1433,  1434,  1435,  1436,  1437,  1438,  1439,
    1440,  1441,  1014,   887,     0,   888,   889,   890,   891,   892,
     893,   894,   895,   896,   897,   695,   696,   697,   698,   699,
     700,   701,   702,     0,   898,   899,  1464,     0,     0,   616,
     974,     0,  1465,     0,     0,     0,     0,  1470,     0,     0,
       0,     0,  1372,   528,   703,     0,     0,   529,     0,  1520,
     530,     0,     0,     0,   704,   705,   706,  1482,     0,     0,
       0,     0,     0,     0,     0,   531,     0,     0,     0,     0,
       0,   532,     0,     0,     0,   986,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   867,   868,   869,   870,   871,     0,     0,
     872,   873,   874,   875,     0,   876,   877,   878,   879,   986,
       0,   986,     0,   880,     0,   881,   882,     0,   865,   866,
       0,   883,   884,   885,     0,     0,     0,   886,     0,     0,
       0,     0,     0,   986,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1532,     0,
       0,     0,     0,     0,     0,     0,  1536,  1062,     0,     0,
     865,   866,   887,     0,   888,   889,   890,   891,   892,   893,
     894,   895,   896,   897,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   898,   899,  1558,  1559,     0,     0,     0,
       0,     0,     0,  1372,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1575,     0,  1577,     0,
    1580,     0,     0,     0,     0,     0,  1583,     0,     0,     0,
    1586,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1169,  1170,  1171,  1172,  1173,  1174,
    1175,  1176,   867,   868,   869,   870,   871,  1177,  1178,   872,
     873,   874,   875,  1179,   876,   877,   878,   879,     0,     0,
       0,     0,   880,  1008,   881,   882,  1180,  1181,     0,     0,
     883,   884,   885,  1182,  1183,  1184,   886,     0,     0,     0,
    1610,     0,     0,     0,     0,     0,  1614,     0,     0,   782,
       0,    13,     0,     0,   867,   868,   869,   870,   871,     0,
       0,   872,   873,   874,   875,     0,   876,   877,   878,   879,
       0,     0,     0,    14,   880,     0,   881,   882,     0,     0,
    1185,   887,   835,   888,   889,   890,   891,   892,   893,   894,
     895,   896,   897,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   898,   899,     0,     0,     0,   616,   974,     0,
       0,     0,     0,     0,   865,   866,     0,     0,     0,     0,
       0,  1668,  1669,  1670,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   888,   889,   890,   891,   892,
     893,   894,   895,   896,   897,     0,     0,     0,  1691,     0,
    1692,   865,   866,     0,   898,   899,  1696,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,  1699,     0,  1701,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1721,     0,     0,
    1724,     0,     0,     0,     0,     0,     0,     0,  1731,  1732,
    1733,     0,     0,     0,     0,  1740,     0,     0,  1742,     0,
       0,  1744,     0,     0,   835,  1747,     0,     0,     0,   835,
    1751,     0,  1753,  1754,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1761,   867,   868,
     869,   870,   871,     0,     0,   872,   873,   874,   875,     0,
     876,   877,   878,   879,     0,     0,     0,     0,   880,     0,
     881,   882,  1779,     0,     0,     0,   883,   884,   885,     0,
       0,     0,   886,     0,     0,   867,   868,   869,   870,   871,
       0,     0,   872,   873,   874,   875,   835,   876,   877,   878,
     879,     0,     0,     0,     0,   880,     0,   881,   882,     0,
       0,     0,     0,   883,   884,   885,     0,     0,  1809,   886,
       0,     0,     0,     0,     0,     0,  1815,   887,     0,   888,
     889,   890,   891,   892,   893,   894,   895,   896,   897,  1822,
       0,     0,     0,     0,     0,     0,     0,     0,   898,   899,
    1828,     0,     0,   616,   974,     0,  1837,  1838,     0,     0,
       0,     0,     0,     0,   887,     0,   888,   889,   890,   891,
     892,   893,   894,   895,   896,   897,  1855,  1856,     0,     0,
       0,     0,     0,     0,     0,   898,   899,  1859,     0,   900,
       0,  1862,  1864,   730,     0,     0,     0,   563,   564,     3,
       0,   731,   732,   733,     0,   734,     0,   565,   566,   567,
     568,   569,     0,     0,  1880,     0,     0,   570,   735,   571,
     736,   737,     0,   572,     0,     0,  1886,     0,     0,     0,
     738,   573,   739,     0,   740,     0,   741,   574,     0,     0,
     575,     0,     8,   576,   742,     0,   743,   577,     0,     0,
     744,   745,     0,     0,     0,     0,     0,   746,     0,     0,
     579,   580,     0,   348,   349,   350,     0,   352,   353,   354,
     355,   356,   581,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,     0,   370,   371,   372,     0,     0,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   582,   583,   747,   748,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   585,
     586,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   749,   750,   751,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   587,   588,   589,   590,   591,     0,   592,     0,
     593,   594,   595,   596,     0,   157,    13,   597,   598,     0,
     599,   600,   601,   602,   603,   604,    65,   752,   606,   607,
       0,     0,     0,     0,     0,     0,   608,   158,    14,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   609,   610,   611,     0,    15,     0,     0,
     612,   613,     0,     0,   563,   564,     0,     0,   614,     0,
     615,     0,   616,   617,   565,   566,   567,   568,   569,     0,
       0,     0,     0,     0,   570,     0,   571,     0,     0,     0,
     572,     0,   523,     0,     0,     0,     0,     0,   573,     0,
       0,     0,     0,     0,   574,     0,     0,   575,     0,     0,
     576,     0,  1058,     0,   577,     0,     0,     0,     0,   524,
     525,     0,     0,     0,   578,     0,     0,   579,   580,     0,
     348,   349,   350,     0,   352,   353,   354,   355,   356,   581,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,     0,   370,   371,   372,     0,     0,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,   400,   401,   402,   403,   404,   405,   406,   407,
     408,   409,   410,   411,   412,   413,   414,   415,   416,   417,
     582,   583,   584,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   585,   586,     0,     0,
       0,     0,   526,     0,     0,     0,   527,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   587,
     588,   589,   590,   591,     0,   592,   856,   593,   594,   595,
     596,     0,     0,     0,   597,   598,     0,   599,   600,   601,
     602,   603,   604,   857,   605,   606,   607,     0,     0,     0,
       0,     0,     0,   608,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   528,     0,     0,     0,   529,     0,     0,
    1059,   610,   611,     0,    15,     0,     0,   612,   613,     0,
       0,     0,   563,   564,     0,  1060,     0,  1061,     0,   616,
     617,   532,   565,   566,   567,   568,   569,     0,     0,     0,
       0,     0,   570,     0,   571,     0,     0,     0,   572,     0,
     523,     0,     0,     0,     0,     0,   573,     0,     0,     0,
       0,     0,   574,     0,     0,   575,     0,     0,   576,     0,
       0,     0,   577,     0,     0,     0,     0,   524,   525,     0,
       0,     0,   578,     0,     0,   579,   580,     0,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,   582,   583,
     584,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   585,   586,     0,     0,     0,     0,
     526,     0,     0,     0,   527,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   587,   588,   589,
     590,   591,     0,   592,   856,   593,   594,   595,   596,     0,
       0,     0,   597,   598,     0,   599,   600,   601,   602,   603,
     604,   857,   605,   606,   607,     0,     0,     0,     0,     0,
       0,   608,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   528,     0,     0,     0,   529,     0,     0,  1059,   610,
     611,     0,    15,     0,     0,   612,   613,     0,     0,     0,
     563,   564,     0,  1060,     0,  1069,     0,   616,   617,   532,
     565,   566,   567,   568,   569,     0,     0,     0,     0,     0,
     570,     0,   571,     0,     0,     0,   572,     0,   673,     0,
       0,     0,     0,     0,   573,     0,     0,     0,     0,     0,
     574,     0,     0,   575,     0,     0,   576,     0,     0,     0,
     577,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,     0,     0,   579,   580,     0,   348,   349,   350,     0,
     352,   353,   354,   355,   356,   581,   358,   359,   360,   361,
     362,   363,   364,   365,   366,   367,   368,     0,   370,   371,
     372,     0,     0,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   398,   399,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,   411,
     412,   413,   414,   415,   416,   417,   582,   583,   584,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   585,   586,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   587,   588,   589,   590,   591,
       0,   592,     0,   593,   594,   595,   596,     0,     0,     0,
     597,   598,   845,   599,   600,   601,   602,   603,   604,    65,
     605,   606,   607,     0,     0,     0,     0,     0,     0,   608,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   674,     0,     0,   609,   610,   611,     0,
      15,     0,     0,   612,   613,     0,     0,     0,   563,   564,
       0,  1339,     0,   615,     0,   616,   617,   676,   565,   566,
     567,   568,   569,     0,     0,     0,     0,     0,   570,     0,
     571,     0,     0,     0,   572,     0,     0,     0,     0,     0,
       0,     0,   573,     0,     0,     0,     0,     0,   574,     0,
       0,   575,     0,     0,   576,     0,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   578,     0,
       0,   579,   580,     0,   348,   349,   350,     0,   352,   353,
     354,   355,   356,   581,   358,   359,   360,   361,   362,   363,
     364,   365,   366,   367,   368,     0,   370,   371,   372,     0,
       0,   375,   376,   377,   378,   379,   380,   381,   382,   383,
     384,   385,   386,   387,   388,   389,   390,   391,   392,   393,
     394,   395,   396,   397,   398,   399,   400,   401,   402,   403,
     404,   405,   406,   407,   408,   409,   410,   411,   412,   413,
     414,   415,   416,   417,   582,   583,   747,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     585,   586,     0,     0,     0,     0,     0,     0,     0,   955,
       0,     0,     0,     0,     0,   749,   750,   751,     0,     0,
       0,     0,     0,     0,     0,    64,     0,     0,     0,     0,
       0,     0,     0,   587,   588,   589,   590,   591,     0,   592,
       0,   593,   594,   595,   596,     0,     0,     0,   597,   598,
       0,   599,   600,   601,   602,   603,   604,    65,   605,   606,
     607,     0,     0,     0,     0,     0,     0,   608,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   609,   610,   611,     0,    15,     0,
       0,   612,   613,     0,     0,   563,   564,     0,     0,   614,
       0,   615,     0,   616,   617,   565,   566,   567,   568,   569,
       0,     0,     0,     0,     0,   570,     0,   571,     0,     0,
       0,   572,     0,     0,     0,     0,     0,     0,     0,   573,
       0,     0,     0,     0,     0,   574,     0,     0,   575,     0,
       0,   576,     0,     0,     0,   577,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   578,     0,     0,   579,   580,
       0,   348,   349,   350,     0,   352,   353,   354,   355,   356,
     581,   358,   359,   360,   361,   362,   363,   364,   365,   366,
     367,   368,     0,   370,   371,   372,     0,     0,   375,   376,
     377,   378,   379,   380,   381,   382,   383,   384,   385,   386,
     387,   388,   389,   390,   391,   392,   393,   394,   395,   396,
     397,   398,   399,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,   411,   412,   413,   414,   415,   416,
     417,   582,   583,   747,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   585,   586,     0,
       0,     0,     0,     0,     0,     0,   971,     0,     0,     0,
       0,     0,   749,   750,   751,     0,     0,     0,     0,     0,
       0,     0,    64,     0,     0,     0,     0,     0,     0,     0,
     587,   588,   589,   590,   591,     0,   592,     0,   593,   594,
     595,   596,     0,     0,     0,   597,   598,     0,   599,   600,
     601,   602,   603,   604,    65,   605,   606,   607,     0,     0,
       0,     0,     0,     0,   608,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   609,   610,   611,     0,    15,     0,     0,   612,   613,
       0,     0,   563,   564,     0,     0,   614,     0,   615,     0,
     616,   617,   565,   566,   567,   568,   569,     0,     0,     0,
       0,     0,   570,  1772,   571,   736,     0,     0,   572,     0,
       0,     0,     0,     0,     0,     0,   573,     0,     0,     0,
       0,     0,   574,     0,     0,   575,     0,     0,   576,   742,
       0,     0,   577,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   578,     0,     0,   579,   580,     0,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,   582,   583,
     584,  1773,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   585,   586,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   587,   588,   589,
     590,   591,     0,   592,     0,   593,   594,   595,   596,     0,
       0,     0,   597,   598,     0,   599,   600,   601,   602,   603,
     604,    65,   605,   606,   607,     0,     0,     0,     0,     0,
       0,   608,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   609,   610,
     611,     0,    15,     0,     0,   612,   613,     0,     0,   563,
     564,     0,     0,   614,     0,   615,     0,   616,   617,   565,
     566,   567,   568,   569,     0,     0,     0,     0,     0,   570,
       0,   571,     0,     0,     0,   572,     0,     0,     0,     0,
       0,     0,     0,   573,     0,     0,     0,     0,     0,   574,
       0,     0,   575,     0,     0,   576,     0,     0,     0,   577,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
       0,     0,   579,   580,     0,   348,   349,   350,     0,   352,
     353,   354,   355,   356,   581,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,     0,   370,   371,   372,
       0,     0,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   582,   583,   747,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   585,   586,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   749,   750,   751,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   587,   588,   589,   590,   591,     0,
     592,     0,   593,   594,   595,   596,     0,     0,     0,   597,
     598,     0,   599,   600,   601,   602,   603,   604,    65,   605,
     606,   607,     0,     0,     0,     0,     0,     0,   608,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   609,   610,   611,     0,    15,
       0,     0,   612,   613,     0,     0,   563,   564,     0,     0,
     614,     0,   615,     0,   616,   617,   565,   566,   567,   568,
     569,     0,     0,     0,     0,     0,   570,     0,   571,     0,
       0,     0,   572,     0,     0,     0,     0,     0,     0,     0,
     573,     0,     0,     0,     0,     0,   574,     0,     0,   575,
       0,     0,   576,     0,     0,     0,   577,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   578,     0,     0,   579,
     580,  1106,   348,   349,   350,     0,   352,   353,   354,   355,
     356,   581,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,     0,   370,   371,   372,     0,     0,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   582,   583,   584,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   585,   586,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   587,   588,   589,   590,   591,     0,   592,   856,   593,
     594,   595,   596,     0,     0,     0,   597,   598,     0,   599,
     600,   601,   602,   603,   604,   857,   605,   606,   607,     0,
       0,     0,     0,     0,     0,   608,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   609,   610,   611,     0,    15,     0,     0,   612,
     613,     0,     0,   563,   564,     0,     0,  1107,     0,   615,
    1108,   616,   617,   565,   566,   567,   568,   569,     0,     0,
       0,     0,     0,   570,     0,   571,     0,     0,   523,   572,
       0,     0,     0,     0,     0,     0,     0,   573,     0,     0,
       0,     0,     0,   574,     0,     0,   575,     0,     0,   576,
       0,     0,     0,   577,     0,   524,   525,     0,     0,     0,
       0,     0,     0,   578,     0,     0,   579,   580,     0,   348,
     349,   350,     0,   352,   353,   354,   355,   356,   581,   358,
     359,   360,   361,   362,   363,   364,   365,   366,   367,   368,
       0,   370,   371,   372,     0,     0,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   398,
     399,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,   411,   412,   413,   414,   415,   416,   417,   582,
     583,   747,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   585,   586,     0,   526,     0,
       0,     0,   527,     0,     0,     0,     0,     0,     0,     0,
    1249,  1250,  1251,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   587,   588,
     589,   590,   591,     0,   592,     0,   593,   594,   595,   596,
       0,     0,     0,   597,   598,     0,   599,   600,   601,   602,
     603,   604,    65,   605,   606,   607,     0,     0,     0,     0,
       0,     0,   608,     0,     0,     0,     0,     0,     0,   528,
       0,     0,     0,   529,     0,  1521,   530,     0,     0,   609,
     610,   611,     0,    15,     0,     0,   612,   613,     0,     0,
       0,   531,   563,   564,   614,     0,   615,   532,   616,   617,
     851,     0,   565,   566,   567,   568,   569,     0,     0,     0,
       0,     0,   570,     0,   571,     0,     0,   523,   572,     0,
       0,     0,     0,     0,     0,     0,   573,     0,     0,     0,
       0,     0,   574,     0,     0,   575,   852,     0,   576,     0,
       0,     0,   577,     0,   524,   525,     0,     0,     0,     0,
       0,     0,   578,     0,     0,   579,   580,     0,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,   582,   583,
     584,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   585,   586,     0,   526,     0,     0,
       0,   527,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   587,   588,   589,
     590,   591,     0,   592,     0,   593,   594,   595,   596,     0,
       0,     0,   597,   598,     0,   599,   600,   601,   602,   603,
     604,    65,   605,   606,   607,     0,     0,     0,     0,     0,
       0,   608,     0,     0,     0,     0,     0,     0,   528,     0,
       0,     0,   529,     0,  1523,   530,     0,     0,   609,   610,
     611,     0,    15,     0,     0,   612,   613,     0,     0,     0,
     531,   563,   564,   614,   677,   615,   532,   616,   617,   851,
       0,   565,   566,   567,   568,   569,     0,     0,     0,     0,
       0,   570,     0,   571,     0,     0,   523,   572,     0,     0,
       0,     0,     0,     0,     0,   573,     0,     0,     0,     0,
       0,   574,     0,     0,   575,   852,     0,   576,     0,     0,
       0,   577,     0,   524,   525,     0,     0,     0,     0,     0,
       0,   578,     0,     0,   579,   580,     0,   348,   349,   350,
       0,   352,   353,   354,   355,   356,   581,   358,   359,   360,
     361,   362,   363,   364,   365,   366,   367,   368,     0,   370,
     371,   372,     0,     0,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   398,   399,   400,
     401,   402,   403,   404,   405,   406,   407,   408,   409,   410,
     411,   412,   413,   414,   415,   416,   417,   582,   583,   584,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   585,   586,     0,   526,     0,     0,     0,
     527,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   587,   588,   589,   590,
     591,     0,   592,   856,   593,   594,   595,   596,     0,     0,
       0,   597,   598,     0,   599,   600,   601,   602,   603,   604,
     857,   605,   606,   607,     0,     0,     0,     0,     0,     0,
     608,     0,     0,     0,     0,     0,     0,   528,     0,     0,
       0,   529,     0,  1636,   530,     0,     0,   609,   610,   611,
       0,    15,     0,     0,   612,   613,     0,     0,     0,   531,
     563,   564,   614,     0,   615,   532,   616,   617,   851,     0,
     565,   566,   567,   568,   569,     0,     0,     0,     0,     0,
     570,     0,   571,     0,     0,   523,   572,     0,     0,     0,
       0,     0,     0,     0,   573,     0,     0,     0,     0,     0,
     574,     0,     0,   575,   852,     0,   576,     0,     0,     0,
     577,     0,   524,   525,     0,     0,     0,     0,     0,     0,
     578,     0,     0,   579,   580,     0,   348,   349,   350,     0,
     352,   353,   354,   355,   356,   581,   358,   359,   360,   361,
     362,   363,   364,   365,   366,   367,   368,     0,   370,   371,
     372,     0,     0,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   398,   399,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,   411,
     412,   413,   414,   415,   416,   417,   582,   583,   584,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   585,   586,     0,   526,     0,     0,     0,   527,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   587,   588,   589,   590,   591,
       0,   592,     0,   593,   594,   595,   596,     0,     0,     0,
     597,   598,     0,   599,   600,   601,   602,   603,   604,    65,
     605,   606,   607,     0,     0,     0,     0,     0,     0,   608,
       0,     0,     0,     0,     0,     0,   528,     0,     0,     0,
     529,     0,  1641,   530,     0,     0,   609,   610,   611,     0,
      15,     0,     0,   612,   613,     0,     0,     0,   531,   563,
     564,   614,   932,   615,   532,   616,   617,   851,     0,   565,
     566,   567,   568,   569,     0,     0,     0,     0,     0,   570,
       0,   571,     0,     0,     0,   572,     0,     0,     0,     0,
       0,     0,     0,   573,     0,     0,     0,     0,     0,   574,
       0,     0,   575,   852,     0,   576,     0,     0,     0,   577,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
       0,     0,   579,   580,     0,   348,   349,   350,     0,   352,
     353,   354,   355,   356,   581,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,     0,   370,   371,   372,
       0,     0,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   582,   583,   584,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   585,   586,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   587,   588,   589,   590,   591,     0,
     592,     0,   593,   594,   595,   596,     0,     0,     0,   597,
     598,     0,   599,   600,   601,   602,   603,   604,    65,   605,
     606,   607,     0,     0,     0,     0,     0,     0,   608,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   609,   610,   611,     0,    15,
       0,     0,   612,   613,     0,     0,   563,   564,     0,     0,
     614,     0,   615,     0,   616,   617,   565,   566,   567,   568,
     569,     0,     0,     0,     0,     0,   570,     0,   571,     0,
       0,     0,   572,     0,     0,     0,     0,     0,     0,     0,
     573,     0,     0,     0,     0,     0,   574,     0,     0,   575,
       0,     0,   576,     0,     0,     0,   577,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   578,     0,     0,   579,
     580,  1301,   348,   349,   350,     0,   352,   353,   354,   355,
     356,   581,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,     0,   370,   371,   372,     0,     0,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   582,   583,   584,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   585,   586,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   587,   588,   589,   590,   591,     0,   592,   856,   593,
     594,   595,   596,     0,     0,     0,   597,   598,     0,   599,
     600,   601,   602,   603,   604,   857,   605,   606,   607,     0,
       0,     0,     0,     0,     0,   608,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   609,   610,   611,     0,    15,     0,     0,   612,
     613,     0,     0,   563,   564,     0,     0,   614,     0,   615,
       0,   616,   617,   565,   566,   567,   568,   569,     0,     0,
       0,     0,     0,   570,     0,   571,     0,     0,     0,   572,
       0,     0,     0,     0,     0,     0,     0,   573,     0,     0,
       0,     0,     0,   574,     0,     0,   575,     0,     0,   576,
       0,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,     0,     0,   579,   580,     0,   348,
     349,   350,     0,   352,   353,   354,   355,   356,   581,   358,
     359,   360,   361,   362,   363,   364,   365,   366,   367,   368,
       0,   370,   371,   372,     0,     0,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   398,
     399,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,   411,   412,   413,   414,   415,   416,   417,   582,
     583,   584,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   585,   586,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   587,   588,
     589,   590,   591,     0,   592,   856,   593,   594,   595,   596,
       0,     0,     0,   597,   598,     0,   599,   600,   601,   602,
     603,   604,   857,   605,   606,   607,     0,     0,     0,     0,
       0,     0,   608,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   609,
     610,   611,     0,    15,     0,     0,   612,   613,     0,     0,
     563,   564,     0,     0,   614,     0,   615,  1341,   616,   617,
     565,   566,   567,   568,   569,     0,     0,     0,     0,     0,
     570,     0,   571,     0,     0,     0,   572,     0,     0,     0,
       0,     0,     0,     0,   573,     0,     0,     0,     0,     0,
     574,     0,     0,   575,     0,     0,   576,     0,     0,     0,
     577,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,     0,     0,   579,   580,     0,   348,   349,   350,     0,
     352,   353,   354,   355,   356,   581,   358,   359,   360,   361,
     362,   363,   364,   365,   366,   367,   368,     0,   370,   371,
     372,     0,     0,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   398,   399,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,   411,
     412,   413,   414,   415,   416,   417,   582,   583,   584,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   585,   586,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   587,   588,   589,   590,   591,
       0,   592,   856,   593,   594,   595,   596,     0,     0,     0,
     597,   598,     0,   599,   600,   601,   602,   603,   604,   857,
     605,   606,   607,     0,     0,     0,     0,     0,     0,   608,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   609,   610,   611,     0,
      15,     0,     0,   612,   613,     0,     0,   563,   564,     0,
       0,   614,     0,   615,  1356,   616,   617,   565,   566,   567,
     568,   569,     0,     0,     0,     0,     0,   570,     0,   571,
       0,     0,   523,   572,     0,     0,     0,     0,     0,     0,
       0,   573,     0,     0,     0,     0,     0,   574,     0,     0,
     575,     0,     0,   576,     0,     0,     0,   577,     0,   524,
     525,     0,     0,     0,     0,     0,     0,   578,     0,     0,
     579,   580,     0,   348,   349,   350,     0,   352,   353,   354,
     355,   356,   581,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,     0,   370,   371,   372,     0,     0,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   582,   583,   584,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   585,
     586,     0,   526,     0,     0,     0,   527,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   587,   588,   589,   590,   591,     0,   592,     0,
     593,   594,   595,   596,     0,     0,     0,   597,   598,     0,
     599,   600,   601,   602,   603,   604,    65,   605,   606,   607,
       0,     0,     0,     0,     0,     0,   608,     0,     0,     0,
       0,     0,     0,   528,     0,     0,     0,   529,     0,  1673,
     530,     0,     0,   609,   610,   611,     0,    15,     0,     0,
     612,   613,     0,     0,     0,   531,   563,   564,   614,   677,
     615,   532,   616,   617,   834,     0,   565,   566,   567,   568,
     569,     0,     0,     0,     0,     0,   570,     0,   571,     0,
       0,   523,   572,     0,     0,     0,     0,     0,     0,     0,
     573,     0,     0,     0,     0,     0,   574,     0,     0,   575,
       0,     0,   576,     0,     0,     0,   577,     0,   524,   525,
       0,     0,     0,     0,     0,     0,   578,     0,     0,   579,
     580,     0,   348,   349,   350,     0,   352,   353,   354,   355,
     356,   581,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,     0,   370,   371,   372,     0,     0,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   582,   583,   584,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   585,   586,
       0,   526,     0,     0,     0,   527,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   587,   588,   589,   590,   591,     0,   592,     0,   593,
     594,   595,   596,     0,     0,     0,   597,   598,     0,   599,
     600,   601,   602,   603,   604,    65,   605,   606,   607,     0,
       0,     0,     0,     0,     0,   608,     0,     0,     0,     0,
       0,     0,   528,     0,     0,     0,   529,     0,  1762,   530,
       0,     0,   609,   610,   611,     0,    15,     0,     0,   612,
     613,     0,     0,     0,   531,   563,   564,   614,     0,   615,
     532,   616,   617,   841,     0,   565,   566,   567,   568,   569,
       0,     0,     0,     0,     0,   570,     0,   571,     0,     0,
       0,   572,     0,     0,     0,     0,     0,     0,     0,   573,
       0,     0,     0,     0,     0,   574,     0,     0,   575,     0,
       0,   576,     0,     0,     0,   577,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   578,     0,     0,   579,   580,
       0,   348,   349,   350,     0,   352,   353,   354,   355,   356,
     581,   358,   359,   360,   361,   362,   363,   364,   365,   366,
     367,   368,     0,   370,   371,   372,     0,     0,   375,   376,
     377,   378,   379,   380,   381,   382,   383,   384,   385,   386,
     387,   388,   389,   390,   391,   392,   393,   394,   395,   396,
     397,   398,   399,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,   411,   412,   413,   414,   415,   416,
     417,   582,   583,   584,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   585,   586,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,    64,     0,     0,     0,     0,     0,     0,     0,
     587,   588,   589,   590,   591,     0,   592,     0,   593,   594,
     595,   596,     0,     0,     0,   597,   598,     0,   599,   600,
     601,   602,   603,   604,    65,   605,   606,   607,     0,     0,
       0,     0,     0,     0,   608,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   609,   610,   611,     0,    15,     0,     0,   612,   613,
       0,     0,   563,   564,     0,     0,   614,     0,   615,     0,
     616,   617,   565,   566,   567,   568,   569,     0,     0,     0,
       0,     0,   570,     0,   571,     0,     0,     0,   572,     0,
       0,     0,     0,     0,     0,     0,   573,     0,     0,     0,
       0,     0,   574,     0,     0,   575,     0,     0,   576,     0,
       0,     0,   577,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   578,     0,     0,   579,   580,     0,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,   582,   583,
     584,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   585,   586,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   587,   588,   589,
     590,   591,     0,   592,     0,   593,   594,   595,   596,     0,
       0,     0,   597,   598,   845,   599,   600,   601,   602,   603,
     604,    65,   605,   606,   607,     0,     0,     0,     0,     0,
       0,   608,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   609,   610,
     611,     0,    15,     0,     0,   612,   613,     0,     0,   563,
     564,     0,     0,   614,     0,   615,     0,   616,   617,   565,
     566,   567,   568,   569,     0,     0,     0,     0,     0,   570,
       0,   571,     0,     0,     0,   572,     0,     0,     0,     0,
       0,     0,     0,   573,     0,     0,     0,     0,     0,   574,
       0,     0,   575,     0,     0,   576,     0,     0,     0,   577,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
       0,     0,   579,   580,     0,   348,   349,   350,     0,   352,
     353,   354,   355,   356,   581,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,     0,   370,   371,   372,
       0,     0,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   582,   583,   584,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   585,   586,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   587,   588,   589,   590,   591,     0,
     592,   856,   593,   594,   595,   596,     0,     0,     0,   597,
     598,     0,   599,   600,   601,   602,   603,   604,   857,   605,
     606,   607,     0,     0,     0,     0,     0,     0,   608,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   609,   610,   611,     0,    15,
       0,     0,   612,   613,     0,     0,   563,   564,     0,     0,
     614,     0,   615,     0,   616,   617,   565,   566,   567,   568,
     569,     0,     0,     0,     0,     0,   570,     0,   571,     0,
       0,     0,   572,     0,     0,     0,     0,     0,     0,     0,
     573,     0,     0,     0,     0,     0,   574,     0,     0,   575,
       0,     0,   576,     0,     0,     0,   577,     0,     0,     0,
       0,     0,   960,     0,     0,     0,   578,     0,     0,   579,
     580,     0,   348,   349,   350,     0,   352,   353,   354,   355,
     356,   581,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,     0,   370,   371,   372,     0,     0,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   582,   583,   584,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   585,   586,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   587,   588,   589,   590,   591,     0,   592,     0,   593,
     594,   595,   596,     0,     0,     0,   597,   598,     0,   599,
     600,   601,   602,   603,   604,    65,   605,   606,   607,     0,
       0,     0,     0,     0,     0,   608,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   609,   610,   611,     0,    15,     0,     0,   612,
     613,     0,     0,   563,   564,     0,     0,   614,     0,   615,
       0,   616,   617,   565,   566,   567,   568,   569,     0,     0,
       0,     0,     0,   570,     0,   571,     0,     0,     0,   572,
       0,     0,     0,     0,     0,     0,     0,   573,     0,     0,
       0,     0,     0,   574,     0,     0,   575,     0,     0,   576,
       0,     0,     0,   577,     0,     0,   967,     0,     0,     0,
       0,     0,     0,   578,     0,     0,   579,   580,     0,   348,
     349,   350,     0,   352,   353,   354,   355,   356,   581,   358,
     359,   360,   361,   362,   363,   364,   365,   366,   367,   368,
       0,   370,   371,   372,     0,     0,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   398,
     399,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,   411,   412,   413,   414,   415,   416,   417,   582,
     583,   584,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   585,   586,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   587,   588,
     589,   590,   591,     0,   592,     0,   593,   594,   595,   596,
       0,     0,     0,   597,   598,     0,   599,   600,   601,   602,
     603,   604,    65,   605,   606,   607,     0,     0,     0,     0,
       0,     0,   608,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   609,
     610,   611,     0,    15,     0,     0,   612,   613,     0,     0,
     563,   564,     0,     0,   614,     0,   615,     0,   616,   617,
     565,   566,   567,   568,   569,     0,     0,     0,     0,     0,
     570,     0,   571,     0,     0,     0,   572,     0,     0,     0,
       0,     0,     0,     0,   573,     0,     0,     0,     0,     0,
     574,     0,     0,   575,     0,     0,   576,     0,     0,     0,
     577,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,     0,     0,   579,   580,     0,   348,   349,   350,     0,
     352,   353,   354,   355,   356,   581,   358,   359,   360,   361,
     362,   363,   364,   365,   366,   367,   368,     0,   370,   371,
     372,     0,     0,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   398,   399,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,   411,
     412,   413,   414,   415,   416,   417,   582,   583,   584,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   585,   586,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   587,   588,   589,   590,   591,
       0,   592,     0,   593,   594,   595,   596,     0,     0,     0,
     597,   598,     0,   599,   600,   601,   602,   603,   604,    65,
     605,   606,   607,     0,     0,     0,     0,     0,     0,   608,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   838,     0,   609,   610,   611,     0,
      15,     0,     0,   612,   613,     0,     0,   563,   564,     0,
       0,   614,     0,   615,     0,   616,   617,   565,   566,   567,
     568,   569,     0,     0,  1142,     0,     0,   570,     0,   571,
       0,     0,     0,   572,     0,     0,     0,     0,     0,     0,
       0,   573,     0,     0,     0,     0,     0,   574,     0,     0,
     575,     0,     0,   576,     0,     0,     0,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   578,     0,     0,
     579,   580,     0,   348,   349,   350,     0,   352,   353,   354,
     355,   356,   581,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,     0,   370,   371,   372,     0,     0,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   582,   583,   584,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   585,
     586,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   587,   588,   589,   590,   591,     0,   592,     0,
     593,   594,   595,   596,     0,     0,     0,   597,   598,     0,
     599,   600,   601,   602,   603,   604,    65,   605,   606,   607,
       0,     0,     0,     0,     0,     0,   608,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   609,   610,   611,     0,    15,     0,     0,
     612,   613,     0,     0,   563,   564,     0,     0,   614,     0,
     615,     0,   616,   617,   565,   566,   567,   568,   569,     0,
       0,     0,     0,     0,   570,     0,   571,     0,     0,     0,
     572,     0,     0,     0,     0,     0,     0,     0,   573,     0,
       0,     0,     0,     0,   574,     0,     0,   575,     0,     0,
     576,     0,     0,     0,   577,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,     0,     0,   579,   580,     0,
     348,   349,   350,     0,   352,   353,   354,   355,   356,   581,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,     0,   370,   371,   372,     0,     0,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,   400,   401,   402,   403,   404,   405,   406,   407,
     408,   409,   410,   411,   412,   413,   414,   415,   416,   417,
     582,   583,   584,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   585,   586,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   587,
     588,   589,   590,   591,     0,   592,     0,   593,   594,   595,
     596,     0,     0,     0,   597,   598,     0,   599,   600,   601,
     602,   603,   604,    65,   605,   606,   607,     0,     0,     0,
       0,     0,     0,   608,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     609,   610,   611,     0,    15,     0,     0,   612,   613,     0,
       0,   563,   564,     0,     0,   614,     0,   615,  1163,   616,
     617,   565,   566,   567,   568,   569,     0,     0,     0,     0,
       0,   570,     0,   571,     0,     0,     0,   572,     0,     0,
       0,     0,     0,     0,     0,   573,     0,     0,     0,     0,
       0,   574,     0,     0,   575,     0,     0,   576,     0,     0,
       0,   577,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   578,     0,     0,   579,   580,     0,   348,   349,   350,
       0,   352,   353,   354,   355,   356,   581,   358,   359,   360,
     361,   362,   363,   364,   365,   366,   367,   368,     0,   370,
     371,   372,     0,     0,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   398,   399,   400,
     401,   402,   403,   404,   405,   406,   407,   408,   409,   410,
     411,   412,   413,   414,   415,   416,   417,   582,   583,   584,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   585,   586,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   587,   588,   589,   590,
     591,     0,   592,     0,   593,   594,   595,   596,     0,     0,
       0,   597,   598,     0,   599,   600,   601,   602,   603,   604,
      65,   605,   606,   607,     0,     0,     0,     0,     0,     0,
     608,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1305,     0,   609,   610,   611,
       0,    15,     0,     0,   612,   613,     0,     0,   563,   564,
       0,     0,   614,     0,   615,     0,   616,   617,   565,   566,
     567,   568,   569,     0,     0,     0,     0,     0,   570,     0,
     571,     0,     0,     0,   572,     0,     0,     0,     0,     0,
       0,     0,   573,     0,     0,     0,     0,     0,   574,     0,
       0,   575,     0,     0,   576,     0,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   578,     0,
       0,   579,   580,     0,   348,   349,   350,     0,   352,   353,
     354,   355,   356,   581,   358,   359,   360,   361,   362,   363,
     364,   365,   366,   367,   368,     0,   370,   371,   372,     0,
       0,   375,   376,   377,   378,   379,   380,   381,   382,   383,
     384,   385,   386,   387,   388,   389,   390,   391,   392,   393,
     394,   395,   396,   397,   398,   399,   400,   401,   402,   403,
     404,   405,   406,   407,   408,   409,   410,   411,   412,   413,
     414,   415,   416,   417,   582,   583,   584,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     585,   586,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    64,     0,     0,     0,     0,
       0,     0,     0,   587,   588,   589,   590,   591,     0,   592,
       0,   593,   594,   595,   596,     0,     0,     0,   597,   598,
       0,   599,   600,   601,   602,   603,   604,    65,   605,   606,
     607,     0,     0,     0,     0,     0,     0,   608,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   609,   610,   611,     0,    15,     0,
       0,   612,   613,     0,     0,   563,   564,     0,     0,   614,
       0,   615,  1578,   616,   617,   565,   566,   567,   568,   569,
       0,     0,     0,     0,     0,   570,     0,   571,     0,     0,
       0,   572,     0,     0,     0,     0,     0,     0,     0,   573,
       0,     0,     0,     0,     0,   574,     0,     0,   575,     0,
       0,   576,     0,     0,     0,   577,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   578,     0,     0,   579,   580,
       0,   348,   349,   350,     0,   352,   353,   354,   355,   356,
     581,   358,   359,   360,   361,   362,   363,   364,   365,   366,
     367,   368,     0,   370,   371,   372,     0,     0,   375,   376,
     377,   378,   379,   380,   381,   382,   383,   384,   385,   386,
     387,   388,   389,   390,   391,   392,   393,   394,   395,   396,
     397,   398,   399,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,   411,   412,   413,   414,   415,   416,
     417,   582,   583,   584,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   585,   586,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,    64,     0,     0,     0,     0,     0,     0,     0,
     587,   588,   589,   590,   591,     0,   592,     0,   593,   594,
     595,   596,     0,     0,     0,   597,   598,     0,   599,   600,
     601,   602,   603,   604,    65,   605,   606,   607,     0,     0,
       0,     0,     0,     0,   608,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   609,   610,   611,     0,    15,     0,     0,   612,   613,
       0,     0,   563,   564,     0,     0,  1587,     0,   615,  1588,
     616,   617,   565,   566,   567,   568,   569,     0,     0,     0,
       0,     0,   570,     0,   571,     0,     0,     0,   572,     0,
       0,     0,     0,     0,     0,     0,   573,     0,     0,     0,
       0,     0,   574,     0,     0,   575,     0,     0,   576,     0,
       0,     0,   577,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   578,     0,     0,   579,   580,     0,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,   582,   583,
     584,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   585,   586,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   587,   588,   589,
     590,   591,     0,   592,     0,   593,   594,   595,   596,     0,
       0,     0,   597,   598,     0,   599,   600,   601,   602,   603,
     604,    65,   605,   606,   607,     0,     0,     0,     0,     0,
       0,   608,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   609,   610,
     611,     0,    15,     0,     0,   612,   613,     0,     0,   563,
     564,     0,     0,   614,     0,   615,  1593,   616,   617,   565,
     566,   567,   568,   569,     0,     0,     0,     0,     0,   570,
       0,   571,     0,     0,     0,   572,     0,     0,     0,     0,
       0,     0,     0,   573,     0,     0,     0,     0,     0,   574,
       0,     0,   575,     0,     0,   576,     0,     0,     0,   577,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
       0,     0,   579,   580,     0,   348,   349,   350,     0,   352,
     353,   354,   355,   356,   581,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,     0,   370,   371,   372,
       0,     0,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   582,   583,   584,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   585,   586,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   587,   588,   589,   590,   591,     0,
     592,     0,   593,   594,   595,   596,     0,     0,     0,   597,
     598,     0,   599,   600,   601,   602,   603,   604,    65,   605,
     606,   607,     0,     0,     0,     0,     0,     0,   608,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   609,   610,   611,     0,    15,
       0,     0,   612,   613,     0,     0,   563,   564,     0,     0,
     614,     0,   615,  1650,   616,   617,   565,   566,   567,   568,
     569,     0,     0,     0,     0,     0,   570,     0,   571,     0,
       0,     0,   572,     0,     0,     0,     0,     0,     0,     0,
     573,     0,     0,     0,     0,     0,   574,     0,     0,   575,
       0,     0,   576,     0,     0,     0,   577,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   578,     0,     0,   579,
     580,     0,   348,   349,   350,     0,   352,   353,   354,   355,
     356,   581,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,     0,   370,   371,   372,     0,     0,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   582,   583,   584,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   585,   586,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   587,   588,   589,   590,   591,     0,   592,     0,   593,
     594,   595,   596,     0,     0,     0,   597,   598,     0,   599,
     600,   601,   602,   603,   604,    65,   605,   606,   607,     0,
       0,     0,     0,     0,     0,   608,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   609,   610,   611,     0,    15,     0,     0,   612,
     613,     0,     0,   563,   564,     0,     0,   614,     0,   615,
    1739,   616,   617,   565,   566,   567,   568,   569,     0,     0,
       0,     0,     0,   570,     0,   571,     0,     0,     0,   572,
       0,     0,     0,     0,     0,     0,     0,   573,     0,     0,
       0,     0,     0,   574,     0,     0,   575,     0,     0,   576,
       0,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,     0,     0,   579,   580,     0,   348,
     349,   350,     0,   352,   353,   354,   355,   356,   581,   358,
     359,   360,   361,   362,   363,   364,   365,   366,   367,   368,
       0,   370,   371,   372,     0,     0,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   398,
     399,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,   411,   412,   413,   414,   415,   416,   417,   582,
     583,   584,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   585,   586,     0,     0,     0,
       0,     0,     0,     0,  1760,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   587,   588,
     589,   590,   591,     0,   592,     0,   593,   594,   595,   596,
       0,     0,     0,   597,   598,     0,   599,   600,   601,   602,
     603,   604,    65,   605,   606,   607,     0,     0,     0,     0,
       0,     0,   608,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   609,
     610,   611,     0,    15,     0,     0,   612,   613,     0,     0,
     563,   564,     0,     0,   614,     0,   615,     0,   616,   617,
     565,   566,   567,   568,   569,     0,     0,     0,     0,     0,
     570,     0,   571,     0,     0,     0,   572,     0,     0,     0,
       0,     0,     0,     0,   573,     0,     0,     0,     0,     0,
     574,     0,     0,   575,     0,     0,   576,     0,     0,     0,
     577,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,     0,     0,   579,   580,     0,   348,   349,   350,     0,
     352,   353,   354,   355,   356,   581,   358,   359,   360,   361,
     362,   363,   364,   365,   366,   367,   368,     0,   370,   371,
     372,     0,     0,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   398,   399,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,   411,
     412,   413,   414,   415,   416,   417,   582,   583,   584,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   585,   586,     0,     0,     0,     0,     0,     0,
       0,  1820,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   587,   588,   589,   590,   591,
       0,   592,     0,   593,   594,   595,   596,     0,     0,     0,
     597,   598,     0,   599,   600,   601,   602,   603,   604,    65,
     605,   606,   607,     0,     0,     0,     0,     0,     0,   608,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   609,   610,   611,     0,
      15,     0,     0,   612,   613,     0,     0,   563,   564,     0,
       0,   614,     0,   615,     0,   616,   617,   565,   566,   567,
     568,   569,     0,     0,     0,     0,     0,   570,     0,   571,
       0,     0,     0,   572,     0,     0,     0,     0,     0,     0,
       0,   573,     0,     0,     0,     0,     0,   574,     0,     0,
     575,     0,     0,   576,     0,     0,     0,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   578,     0,     0,
     579,   580,     0,   348,   349,   350,     0,   352,   353,   354,
     355,   356,   581,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,     0,   370,   371,   372,     0,     0,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   582,   583,   584,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   585,
     586,     0,     0,     0,     0,     0,     0,     0,  1821,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   587,   588,   589,   590,   591,     0,   592,     0,
     593,   594,   595,   596,     0,     0,     0,   597,   598,     0,
     599,   600,   601,   602,   603,   604,    65,   605,   606,   607,
       0,     0,     0,     0,     0,     0,   608,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   609,   610,   611,     0,    15,     0,     0,
     612,   613,     0,     0,   563,   564,     0,     0,   614,     0,
     615,     0,   616,   617,   565,   566,   567,   568,   569,     0,
       0,     0,     0,     0,   570,     0,   571,     0,     0,     0,
     572,     0,     0,     0,     0,     0,     0,     0,   573,     0,
       0,     0,     0,     0,   574,     0,     0,   575,     0,     0,
     576,     0,     0,     0,   577,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,     0,     0,   579,   580,     0,
     348,   349,   350,     0,   352,   353,   354,   355,   356,   581,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,     0,   370,   371,   372,     0,     0,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,   400,   401,   402,   403,   404,   405,   406,   407,
     408,   409,   410,   411,   412,   413,   414,   415,   416,   417,
     582,   583,   584,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   585,   586,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   587,
     588,   589,   590,   591,     0,   592,     0,   593,   594,   595,
     596,     0,     0,     0,   597,   598,     0,   599,   600,   601,
     602,   603,   604,    65,   605,   606,   607,     0,     0,     0,
       0,     0,     0,   608,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     609,   610,   611,     0,    15,     0,     0,   612,   613,     0,
       0,   563,   564,     0,     0,   614,     0,   615,     0,   616,
     617,   565,   566,   567,   568,   569,     0,     0,     0,     0,
       0,   570,     0,   571,     0,     0,     0,   572,     0,     0,
       0,     0,     0,     0,     0,   573,     0,     0,     0,     0,
       0,   574,     0,     0,   575,     0,     0,   576,     0,     0,
       0,   577,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   578,     0,     0,   579,   580,     0,   348,   349,   350,
       0,   352,   353,   354,   355,   356,   581,   358,   359,   360,
     361,   362,   363,   364,   365,   366,   367,   368,     0,   370,
     371,   372,     0,     0,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   398,   399,   400,
     401,   402,   403,   404,   405,   406,   407,   408,   409,   410,
     411,   412,   413,   414,   415,   416,   417,   582,   583,   584,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   585,   586,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   587,   588,   589,   590,
     591,     0,   592,     0,   593,   594,   595,   596,     0,     0,
       0,   597,   598,     0,   599,   600,   601,   602,   603,   604,
      65,   605,   606,   607,     0,   830,   865,   866,     0,     0,
     608,   342,     0,     0,     0,     0,     0,   343,     0,     0,
       0,     0,     0,   344,     0,     0,     0,   609,   610,   611,
       0,    15,     0,   345,   612,   613,     0,     0,     0,     0,
       0,   346,  1564,     0,   615,     0,   616,   617,     0,     0,
       0,     0,     0,     0,     0,     0,   347,     0,     0,     0,
       0,     0,     0,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   418,   419,     0,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,     0,     0,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   420,     0,     0,
       0,     0,     0,     0,     0,   832,     0,     0,     0,     0,
       0,   342,     0,     0,     0,     0,    65,   343,     0,     0,
       0,     0,     0,   344,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   345,   891,   892,   893,   894,   895,   896,
     897,   346,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,     0,     0,   347,     0,     0,     0,
       0,     0,   421,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   418,   419,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   420,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   342,     0,     0,     0,     0,    65,   343,     0,     0,
       0,     0,     0,   344,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   345,     0,     0,     0,     0,     0,     0,
       0,   346,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   347,     0,     0,     0,
       0,     0,   421,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,   359,   360,   361,   362,   363,   364,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   418,   419,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   420,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   342,     0,     0,    65,     0,     0,   343,
       0,     0,     0,     0,     0,   344,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   345,     0,     0,     0,     0,
       0,     0,     0,   346,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   347,     0,
       0,     0,   421,     0,   680,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   418,   419,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   420,
       0,     0,     0,     0,     0,     0,     0,     0,    13,     0,
       0,     0,     0,   342,     0,     0,     0,     0,   683,   343,
       0,     0,     0,     0,     0,   344,     0,     0,     0,     0,
      14,     0,     0,     0,     0,   345,   684,     0,     0,     0,
       0,     0,     0,   346,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   347,     0,
       0,     0,     0,     0,   421,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   418,   419,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   420,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   342,     0,     0,   865,   866,    65,   343,
       0,     0,     0,     0,     0,   344,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   345,     0,     0,     0,     0,
       0,     0,     0,   346,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   865,   866,   347,     0,
       0,     0,     0,     0,   421,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,   359,   360,   361,   362,
     363,   364,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,   411,   412,
     413,   414,   415,   416,   417,   418,   419,     0,     0,     0,
       0,     0,  1169,  1170,  1171,  1172,  1173,  1174,  1175,  1176,
     867,   868,   869,   870,   871,  1177,  1178,   872,   873,   874,
     875,  1179,   876,   877,   878,   879,  -471,   865,   866,     0,
     880,  1008,   881,   882,  1180,  1181,    64,     0,   883,   884,
     885,  1182,  1183,  1184,   886,     0,     0,     0,     0,   420,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,   683,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,  1185,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,   421,   616,   974,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,   913,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,   929,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1215,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1318,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1321,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1323,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1331,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1332,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1333,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1334,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1335,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1336,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1423,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1506,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1509,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1554,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1604,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1671,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1672,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1685,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1687,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1689,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1693,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1755,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1765,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1766,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1768,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1769,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1789,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1792,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1801,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,     0,     0,  1872,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,     0,     0,  1873,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,   933,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,  1209,     0,     0,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   865,   866,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,   865,   866,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,  1405,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,  1421,     0,     0,     0,     0,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,   436,   437,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,   438,   886,     0,     0,     0,     0,
     867,   868,   869,   870,   871,     0,     0,   872,   873,   874,
     875,     0,   876,   877,   878,   879,     0,     0,     0,     0,
     880,     0,   881,   882,     0,     0,     0,     0,   883,   884,
     885,     0,     0,     0,   886,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   898,   899,  1585,     0,     0,     0,     0,     0,     0,
       0,     0,   865,   866,     0,     0,     0,     0,     0,   887,
       0,   888,   889,   890,   891,   892,   893,   894,   895,   896,
     897,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     898,   899,  1591,   439,   440,   441,   442,   443,   444,   445,
     446,   447,   448,   449,   450,   451,   452,   453,   454,   455,
     456,     0,     0,   457,   458,   459,     0,     0,     0,     0,
       0,     0,   460,   461,   462,   463,   464,     0,     0,   465,
     466,   467,   468,   469,   470,   471,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   865,   866,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     472,     0,   473,   474,   475,   476,   477,   478,   479,   480,
     481,   482,     0,     0,   483,   484,   867,   868,   869,   870,
     871,   485,   486,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,   883,   884,   885,     0,     0,     0,
     886,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    52,     0,     0,     0,     0,     0,     0,
       0,     0,   865,   866,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    53,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   887,     0,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,   865,   866,     0,
       0,   867,   868,   869,   870,   871,   898,   899,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      13,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,    14,     0,     0,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,   865,   866,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,  1073,     0,   883,   884,   885,   865,   866,     0,
     886,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,  1342,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   887,     0,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,   865,   866,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,   883,   884,   885,   865,   866,     0,
     886,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   887,  1410,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     887,  1549,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,   865,   866,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,   883,   884,   885,   865,   866,     0,
     886,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,   886,     0,  1802,     0,     0,
       0,     0,     0,     0,     0,   887,     0,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,   865,   866,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,   883,   884,   885,   865,   866,     0,
    -930,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
     884,   885,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   887,     0,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     887,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,   865,   866,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,   883,     0,   885,     0,     0,     0,
       0,   867,   868,   869,   870,   871,     0,     0,   872,   873,
     874,   875,     0,   876,   877,   878,   879,     0,     0,     0,
       0,   880,     0,   881,   882,     0,     0,     0,     0,   883,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   888,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   888,   889,   890,   891,   892,   893,   894,   895,
     896,   897,     0,     0,     0,     0,   867,   868,   869,   870,
     871,   898,   899,   872,   873,   874,   875,     0,   876,   877,
     878,   879,     0,     0,     0,     0,   880,     0,   881,   882,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1114,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   889,   890,
     891,   892,   893,   894,   895,   896,   897,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   898,   899,   348,   349,
     350,     0,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1118,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1115,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   348,   349,
     350,  1116,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1406,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1119,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   348,   349,
     350,  1120,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1407,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   348,   349,
     350,  1408,   352,   353,   354,   355,   356,   581,   358,   359,
     360,   361,   362,   363,   364,   365,   366,   367,   368,     0,
     370,   371,   372,     0,     0,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   398,   399,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,   411,   412,   413,   414,   415,   416,   417,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1154,  1155,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   247,     0,     0,  1156,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,  1157,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   248,     0,   249,
       0,   250,   251,   252,   253,   254,     0,   255,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,     0,   266,
     267,   268,  1158,  1159,   269,   270,   271,   272,   273,   274,
     275,   276,   277,   278,   279,   280,   281,   282,   283,   284,
     285,   286,   287,   288,   289,   290,   291,   292,   293,   294,
     295,   296,   297,   298,   299,   300,   301,   302,   303,   304,
     305,   306,   307,   308,   309,   310,   311,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   312,   313,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     314
};

static const yytype_int16 yycheck[] =
{
       1,   669,   316,   646,   650,   854,   554,   554,   596,   858,
     859,   560,   768,   537,     7,    15,    16,   808,    19,   241,
     536,   185,   225,   750,   751,   554,   949,   833,  1064,   863,
     499,   920,  1345,   922,  1070,   924,   660,  1047,   662,   241,
     664,  1049,   830,     5,   832,    87,   834,    33,    20,     8,
      20,    33,  1238,   841,    19,    20,    53,    20,    22,    20,
     536,   537,    20,   851,    53,    46,    20,    20,   505,  1646,
      70,    71,    72,   182,    60,    61,  1621,   626,     4,   166,
     113,    40,   931,   165,    21,    22,   168,   169,   214,   735,
      57,    15,    16,    57,   197,   214,    63,   534,   831,   100,
     833,   102,   748,   650,  1714,   214,   197,   183,   184,   185,
      33,   214,   165,   199,   114,   115,   116,   117,   182,   226,
     165,   650,     0,   214,   168,   169,   236,   166,   165,     7,
     240,   235,  1601,   240,   260,   239,   194,   166,   131,   258,
     166,   199,  1719,  1720,  1330,   232,   233,   176,   235,   258,
     176,   238,    30,   182,    32,   258,    34,   594,   595,   160,
    1737,  1738,    40,    55,   145,  1710,   954,   331,   259,    15,
      16,   235,    50,   255,   256,   261,  1786,   163,    56,   141,
     142,   167,   235,   259,   205,   227,  1035,   240,   735,   182,
     235,  1660,  1026,   226,   233,   240,  1045,   236,   235,  1048,
    1756,   748,    80,   261,   233,   258,   735,   233,   197,   101,
     686,   255,   256,   258,   182,   691,  1793,  1794,  1531,   748,
     157,   158,   215,   216,   239,   214,   233,   228,   165,   226,
     167,   168,   169,   170,     5,     6,   203,     8,   175,   235,
     232,   241,   238,   258,   203,   204,   214,   235,   234,   214,
     238,   244,   238,   165,   240,   241,   238,  1813,   225,   905,
     232,   171,   232,   141,   142,    36,   225,   226,   995,   232,
     256,   232,  1106,   199,   232,   232,   262,   239,   232,   232,
     244,   205,   206,   505,   208,   209,   210,   211,   232,  1475,
     214,   255,   334,   217,   204,     7,   258,   256,  1484,   204,
    1088,  1311,   259,   197,  1312,  1341,   243,   244,   245,   955,
     165,   232,   534,   257,   536,   238,   226,   241,   255,   256,
     214,   226,   194,   235,   197,   971,   204,   199,   240,   551,
     552,  1058,   325,   256,   258,   328,   257,   261,    50,   262,
    1653,   214,   166,   166,   166,   181,   258,   204,   226,   551,
     552,   554,   176,   176,   176,   558,   261,   560,   905,   205,
     206,   202,   208,   209,   210,   211,   202,   245,   214,   226,
     807,   217,   594,   595,  1107,   232,   905,   204,   256,   236,
     235,     5,     6,   224,   821,   240,    57,   259,   224,   261,
     214,  1744,    63,  1746,    62,   241,   191,  1750,  1751,   226,
      47,    25,   235,   258,   199,   232,   202,    31,   955,   233,
     233,   233,   166,   240,   238,   261,   204,   258,   204,   214,
      67,   421,   176,   737,   971,   166,   955,   976,   224,   651,
     652,   653,   746,   655,   656,   176,   912,   659,   226,   661,
     226,   663,   971,   665,    68,    69,   244,   233,   236,   651,
     652,   653,   928,   655,   656,  1378,  1809,   659,   236,   661,
      57,   663,   240,   258,   260,   261,    63,  1301,   997,   998,
     999,  1000,  1001,  1002,  1003,  1004,  1005,  1006,  1007,   233,
    1009,  1010,  1011,  1012,  1013,  1014,   689,  1075,    33,  1113,
     693,  1788,   233,   494,  1530,   495,   197,  1085,   182,   615,
     226,   232,  1799,   229,  1540,   505,   191,   191,   232,  1398,
     229,   230,   232,   214,   189,    60,    61,   141,   142,    70,
      71,    72,  1249,  1250,  1251,   994,   257,   204,    47,   214,
     214,   257,   202,   970,   534,  1341,   536,   257,   257,   214,
     215,   216,  1839,  1840,   260,   261,  1469,   548,   549,   226,
    1356,   551,   552,   554,   224,   556,   202,   244,   182,   560,
    1036,   202,   232,   114,   115,   116,   117,   567,   568,   244,
     245,    90,    91,   191,    93,   199,   200,   201,   224,   232,
     255,   191,   214,   224,   182,   807,  1023,  1024,   204,   235,
     214,   218,   219,   191,   594,   595,   214,  1034,   196,   821,
     224,   232,  1039,  1040,   214,  1042,   259,  1044,  1341,  1046,
     226,  1344,   232,    21,    22,   239,   214,   233,   163,   735,
     258,   189,   167,  1356,    12,   146,   257,   232,   792,    21,
      22,  1554,   256,   232,   191,    23,    24,   257,   205,   953,
     204,   239,   232,   865,   866,   646,   214,   215,   216,   963,
     214,   651,   652,   653,   259,   655,   656,   214,   880,   659,
     259,   661,   226,   663,    33,   665,   980,   257,   232,   983,
     232,   232,  1561,   183,   184,   185,   898,   245,   232,   204,
    1204,   682,   204,   183,   204,   185,  1202,   255,   232,   234,
     806,    60,    61,   238,  1243,   240,   241,   259,   259,   204,
     816,   226,    34,   819,   226,   259,   226,   232,   930,   182,
     232,   256,   232,   257,   232,   240,   938,   262,   240,   941,
     240,   226,   204,  1612,   232,  1516,   239,   232,   930,  1205,
     146,    63,   214,   146,   937,   240,   938,   232,   255,   941,
     235,   259,   743,   238,   226,   258,   197,   863,   970,   157,
     158,   259,   753,   754,   232,    21,    22,   165,  1382,   167,
     168,   169,   170,   214,    33,   157,   158,   175,   204,   770,
     771,   772,   773,   165,   775,   167,   168,   169,   170,   780,
     214,   259,   783,   175,   232,   901,   239,   204,   788,   232,
     226,    60,    61,   197,   163,   214,   232,   218,   167,   799,
     232,  1023,  1024,  1025,   240,   258,   261,   807,  1030,   226,
     214,   259,  1034,  1016,   146,   232,   259,  1039,  1040,  1708,
    1042,   821,  1044,  1025,  1046,  1047,   236,   259,  1030,    79,
     240,  1564,  1755,   241,   242,   243,   244,   245,   204,   955,
     204,  1078,  1079,   175,    94,   203,   204,   255,   256,    99,
     182,   101,  1476,  1329,  1587,  1611,  1078,  1079,   203,   214,
     226,   861,   226,   255,   256,   234,   232,   225,   232,   238,
     214,   240,   241,  1310,   240,   204,  1078,  1079,   204,  1316,
     225,   214,   214,   204,   236,   214,   214,   256,   240,  1365,
    1366,   157,   158,   262,   163,   214,   204,   226,   167,   165,
     226,   204,   168,   169,   170,   226,   232,   908,   239,   175,
    1026,   232,   239,  1227,   240,    57,    57,   249,   226,   240,
    1142,    63,    63,   226,   232,    57,   258,   258,   218,   232,
     930,   258,   240,   249,   935,  1483,  1483,   240,   938,  1730,
     225,   941,    57,   228,  1381,  1061,   231,    33,    63,  1798,
     205,   206,   207,  1069,  1483,    57,   211,   205,   206,   207,
      57,    63,   183,   211,   145,   234,    63,   226,  1190,   238,
     970,   240,   241,   232,    60,    61,   214,    21,    22,   236,
    1202,    75,   236,   240,  1833,    79,   240,   256,  1190,   255,
     256,   261,   985,   262,  1618,   226,   226,  1219,   233,    93,
      94,   232,   232,   226,    98,    99,   100,   101,   226,   232,
      66,   236,   226,   235,   232,   240,  1017,  1219,   232,   225,
     226,  1022,   228,  1023,  1024,  1025,   749,   750,   751,  1505,
    1030,   236,   236,    35,  1034,   240,   240,  1513,   214,  1039,
    1040,   214,  1042,    35,  1044,   768,  1046,  1047,   236,   236,
      96,    97,   240,   240,  1787,  1788,   214,   215,   216,   782,
    1728,   258,  1795,   260,   261,   258,  1799,  1800,   235,  1712,
    1658,   218,   219,   220,   221,  1663,   258,   163,  1078,  1079,
     166,   167,   218,   219,   220,   218,   219,   220,  1310,  1311,
     176,   225,   226,   227,  1316,   724,   725,   726,  1831,    10,
      11,    12,    43,   258,   239,   258,  1839,  1840,   239,   239,
     239,   155,   156,   157,   158,   159,   239,   239,   162,   163,
     164,   165,   239,   167,   168,   169,   170,   239,   239,   239,
     258,   175,   236,   177,   178,   214,   214,  1574,  1784,  1782,
    1783,   214,    22,   257,   214,   214,   214,   233,   234,   257,
     257,   239,   238,   256,   214,   241,   239,  1890,   258,  1381,
     259,   256,   239,  1477,   239,   258,   258,  1168,   239,   258,
     256,    21,    22,   239,   239,   239,   262,   239,   239,  1825,
    1826,  1824,   258,    43,   258,   908,   258,   239,   239,   214,
    1190,   258,   214,  1194,   238,   239,   240,   241,   242,   243,
     244,   245,  1202,   258,   258,   240,   235,   257,   261,   258,
     258,   255,   256,   239,  1860,    33,   259,   205,    10,  1219,
      37,  1337,    66,     8,   258,   239,   239,   239,   225,   232,
      13,   232,   232,   257,   214,   958,   259,  1784,    33,  1355,
    1462,   258,    60,    61,   214,  1361,   171,   240,   214,   232,
     973,  1473,  1368,   258,  1370,  1784,    43,   232,    14,  1573,
    1462,   214,   233,   235,   214,    60,    61,   205,    67,  1491,
     261,  1473,   995,   259,  1711,   214,   232,   232,  1825,  1826,
    1483,   225,   259,   259,   258,   258,     1,  1403,   239,  1491,
    1291,   258,   239,   258,  1608,   258,  1825,  1826,   258,  1415,
    1614,   258,   214,   233,  1420,   155,   156,   157,   158,   258,
    1310,  1311,   258,  1860,   240,   165,  1316,   167,   168,   169,
     170,   258,   240,   240,   259,   175,   214,   177,   178,   233,
     259,  1860,   259,   214,   258,  1058,   259,   259,   259,   258,
     214,   257,   257,   257,  1781,   163,   259,   214,   502,   167,
     258,   258,  1574,   214,  1576,  1471,   214,   511,   258,   258,
      33,   239,   258,   214,   258,   214,    43,   521,   163,    33,
     259,   214,   167,   258,  1576,   258,   222,   531,   257,   214,
     214,  1381,   259,   258,   257,   214,   204,    60,    61,   257,
    1704,   241,   242,   243,   244,   245,   258,   218,   214,   258,
     554,   240,   258,    70,   259,   255,   256,   240,   226,   240,
     258,   258,  1528,   258,   232,   226,   234,   258,    53,   259,
     238,   258,   240,   241,   225,   225,   258,   225,   258,   232,
     258,   585,   586,   259,   259,   259,   259,  1553,   256,   234,
     259,   225,   596,   238,   262,  1168,   241,   257,   257,   840,
      86,   259,   259,   259,   608,   609,   610,   611,   612,   613,
     257,   256,  1462,  1464,   257,   259,  1780,   262,  1690,   259,
     258,   257,     1,  1473,   152,    89,  1705,   259,   259,    33,
    1706,   238,  1483,   788,  1242,  1706,  1706,  1706,  1690,  1711,
     163,  1491,    33,  1706,   167,     1,   650,  1245,  1704,  1571,
    1390,  1625,  1497,  1494,  1294,  1626,    60,    61,  1626,    58,
     555,  1800,  1656,  1236,  1351,   357,  1830,    -1,   833,    60,
      61,    -1,    -1,    -1,    -1,   679,  1249,  1250,  1251,   567,
     567,  1254,    -1,  1256,    -1,  1258,    -1,  1260,    -1,  1262,
      -1,  1264,    -1,  1266,    -1,  1268,    -1,  1270,    -1,  1272,
      -1,  1274,    -1,    -1,  1277,    -1,  1279,    -1,  1281,  1781,
    1283,   234,  1285,    -1,  1287,   238,   720,   240,   241,    -1,
      -1,    -1,    -1,    -1,  1574,    -1,  1576,   731,    -1,    -1,
      -1,   735,    -1,   256,   738,    -1,   740,    -1,    -1,   262,
      -1,   745,    -1,    -1,   748,    -1,    -1,    -1,   752,    -1,
      -1,    -1,   756,    -1,    -1,    -1,    -1,    -1,    -1,   163,
      -1,    -1,    -1,   167,    -1,  1616,    -1,    -1,  1734,    -1,
      -1,  1622,   163,    -1,    -1,   166,   167,    -1,    -1,    -1,
     784,    -1,    -1,    -1,    -1,   176,   998,   999,  1000,  1001,
    1002,  1003,  1004,  1005,  1006,  1007,    -1,  1009,  1010,  1011,
    1012,  1013,  1014,    -1,   808,   809,  1772,    -1,   812,    -1,
     814,    33,    -1,   204,    -1,    -1,    -1,    -1,    -1,    -1,
     824,   825,   826,   827,   828,   829,    -1,   831,    -1,   833,
     234,    -1,    -1,    -1,   238,   226,   240,   241,    60,    61,
    1690,    -1,   233,   234,    -1,    -1,    -1,   238,    -1,    -1,
     241,    -1,   256,    -1,  1820,    -1,    -1,    -1,   262,    -1,
      -1,  1711,    -1,   867,   868,   256,    -1,   871,   872,   873,
     874,   262,   876,    -1,   878,   879,   880,   881,   882,   883,
     884,   885,   886,   887,   888,   889,   890,   891,   892,   893,
     894,   895,   896,   897,    -1,   899,    -1,    -1,   902,    -1,
      -1,   905,    -1,    -1,    -1,    -1,  1756,    -1,    -1,   147,
     148,   149,   150,   151,   152,   153,   154,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    21,    22,   166,    -1,
      -1,  1781,    -1,    -1,  1785,    -1,    -1,    -1,   176,    -1,
      -1,   163,    -1,    -1,    -1,   167,    -1,    -1,   186,   187,
     188,   955,    -1,    -1,    -1,    -1,   960,    -1,    -1,    10,
      -1,    -1,    -1,  1813,    -1,    -1,    -1,   971,    -1,    -1,
      21,    22,    -1,    -1,    -1,    -1,    -1,  1828,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   997,   998,   999,  1000,  1001,  1002,  1003,
    1004,  1005,  1006,  1007,  1008,  1009,  1010,  1011,  1012,  1013,
    1014,  1862,   234,  1864,    -1,    -1,   238,    -1,   240,   241,
      -1,    -1,    33,  1027,    -1,  1029,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   256,  1886,    -1,    -1,  1611,    -1,
     262,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    60,
      61,    -1,    -1,    -1,    -1,  1059,  1060,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,    -1,  1073,
     165,  1075,   167,   168,   169,   170,    -1,  1081,    -1,    -1,
     175,  1085,   177,   178,    -1,    -1,  1090,    -1,  1092,    -1,
    1094,    -1,  1096,    -1,    -1,    -1,   147,   148,   149,   150,
     151,   152,   153,   154,   155,   156,   157,   158,   159,   160,
     161,   162,   163,   164,   165,   166,   167,   168,   169,   170,
      -1,    -1,    -1,    -1,   175,   176,   177,   178,   179,   180,
      12,    -1,   183,   184,   185,   186,   187,   188,   189,    21,
      22,    -1,    -1,    -1,   239,   240,   241,   242,   243,   244,
     245,  1155,   163,    -1,    -1,  1159,   167,    -1,    -1,    -1,
     255,   256,    -1,    -1,    -1,  1169,  1170,  1171,  1172,  1173,
    1174,  1175,  1176,  1177,  1178,  1179,  1180,  1181,  1182,  1183,
    1184,  1185,   233,   234,    -1,   236,   237,   238,   239,   240,
     241,   242,   243,   244,   245,   147,   148,   149,   150,   151,
     152,   153,   154,    -1,   255,   256,  1210,    -1,    -1,   260,
     261,    -1,  1216,    -1,    -1,    -1,    -1,  1221,    -1,    -1,
      -1,    -1,  1226,   234,   176,    -1,    -1,   238,    -1,   240,
     241,    -1,    -1,    -1,   186,   187,   188,  1241,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   256,    -1,    -1,    -1,    -1,
      -1,   262,    -1,    -1,    -1,  1828,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   155,   156,   157,   158,   159,    -1,    -1,
     162,   163,   164,   165,    -1,   167,   168,   169,   170,  1862,
      -1,  1864,    -1,   175,    -1,   177,   178,    -1,    21,    22,
      -1,   183,   184,   185,    -1,    -1,    -1,   189,    -1,    -1,
      -1,    -1,    -1,  1886,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,  1342,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,  1350,  1351,    -1,    -1,
      21,    22,   234,    -1,   236,   237,   238,   239,   240,   241,
     242,   243,   244,   245,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   255,   256,  1379,  1380,    -1,    -1,    -1,
      -1,    -1,    -1,  1387,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,  1400,    -1,  1402,    -1,
    1404,    -1,    -1,    -1,    -1,    -1,  1410,    -1,    -1,    -1,
    1414,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   147,   148,   149,   150,   151,   152,
     153,   154,   155,   156,   157,   158,   159,   160,   161,   162,
     163,   164,   165,   166,   167,   168,   169,   170,    -1,    -1,
      -1,    -1,   175,   176,   177,   178,   179,   180,    -1,    -1,
     183,   184,   185,   186,   187,   188,   189,    -1,    -1,    -1,
    1474,    -1,    -1,    -1,    -1,    -1,  1480,    -1,    -1,  1483,
      -1,   204,    -1,    -1,   155,   156,   157,   158,   159,    -1,
      -1,   162,   163,   164,   165,    -1,   167,   168,   169,   170,
      -1,    -1,    -1,   226,   175,    -1,   177,   178,    -1,    -1,
     233,   234,  1516,   236,   237,   238,   239,   240,   241,   242,
     243,   244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   255,   256,    -1,    -1,    -1,   260,   261,    -1,
      -1,    -1,    -1,    -1,    21,    22,    -1,    -1,    -1,    -1,
      -1,  1555,  1556,  1557,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   236,   237,   238,   239,   240,
     241,   242,   243,   244,   245,    -1,    -1,    -1,  1582,    -1,
    1584,    21,    22,    -1,   255,   256,  1590,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,  1605,    -1,  1607,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,  1631,    -1,    -1,
    1634,    -1,    -1,    -1,    -1,    -1,    -1,    -1,  1642,  1643,
    1644,    -1,    -1,    -1,    -1,  1649,    -1,    -1,  1652,    -1,
      -1,  1655,    -1,    -1,  1658,  1659,    -1,    -1,    -1,  1663,
    1664,    -1,  1666,  1667,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,  1681,   155,   156,
     157,   158,   159,    -1,    -1,   162,   163,   164,   165,    -1,
     167,   168,   169,   170,    -1,    -1,    -1,    -1,   175,    -1,
     177,   178,  1706,    -1,    -1,    -1,   183,   184,   185,    -1,
      -1,    -1,   189,    -1,    -1,   155,   156,   157,   158,   159,
      -1,    -1,   162,   163,   164,   165,  1730,   167,   168,   169,
     170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,    -1,
      -1,    -1,    -1,   183,   184,   185,    -1,    -1,  1752,   189,
      -1,    -1,    -1,    -1,    -1,    -1,  1760,   234,    -1,   236,
     237,   238,   239,   240,   241,   242,   243,   244,   245,  1773,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   255,   256,
    1784,    -1,    -1,   260,   261,    -1,  1790,  1791,    -1,    -1,
      -1,    -1,    -1,    -1,   234,    -1,   236,   237,   238,   239,
     240,   241,   242,   243,   244,   245,  1810,  1811,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   255,   256,  1821,    -1,   259,
      -1,  1825,  1826,     1,    -1,    -1,    -1,     5,     6,     7,
      -1,     9,    10,    11,    -1,    13,    -1,    15,    16,    17,
      18,    19,    -1,    -1,  1848,    -1,    -1,    25,    26,    27,
      28,    29,    -1,    31,    -1,    -1,  1860,    -1,    -1,    -1,
      38,    39,    40,    -1,    42,    -1,    44,    45,    -1,    -1,
      48,    -1,    50,    51,    52,    -1,    54,    55,    -1,    -1,
      58,    59,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,   144,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   172,   173,   174,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   190,   191,   192,   193,   194,    -1,   196,    -1,
     198,   199,   200,   201,    -1,   203,   204,   205,   206,    -1,
     208,   209,   210,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,    -1,    -1,    -1,    -1,   224,   225,   226,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,
     248,   249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,
     258,    -1,   260,   261,    15,    16,    17,    18,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,
      31,    -1,    33,    -1,    -1,    -1,    -1,    -1,    39,    -1,
      -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,
      51,    -1,    53,    -1,    55,    -1,    -1,    -1,    -1,    60,
      61,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
     141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,
      -1,    -1,   163,    -1,    -1,    -1,   167,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,
     191,   192,   193,   194,    -1,   196,   197,   198,   199,   200,
     201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,
     211,   212,   213,   214,   215,   216,   217,    -1,    -1,    -1,
      -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   234,    -1,    -1,    -1,   238,    -1,    -1,
     241,   242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,
      -1,    -1,     5,     6,    -1,   256,    -1,   258,    -1,   260,
     261,   262,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      33,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,
      -1,    -1,    55,    -1,    -1,    -1,    -1,    60,    61,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,
     163,    -1,    -1,    -1,   167,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,
     193,   194,    -1,   196,   197,   198,   199,   200,   201,    -1,
      -1,    -1,   205,   206,    -1,   208,   209,   210,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   234,    -1,    -1,    -1,   238,    -1,    -1,   241,   242,
     243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,    -1,
       5,     6,    -1,   256,    -1,   258,    -1,   260,   261,   262,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    -1,    31,    -1,    33,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,
      -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,
     205,   206,   207,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   238,    -1,    -1,   241,   242,   243,    -1,
     245,    -1,    -1,   248,   249,    -1,    -1,    -1,     5,     6,
      -1,   256,    -1,   258,    -1,   260,   261,   262,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,
      -1,    68,    69,    -1,    71,    72,    73,    -1,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
      -1,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,   141,   142,   143,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   166,
      -1,    -1,    -1,    -1,    -1,   172,   173,   174,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,   196,
      -1,   198,   199,   200,   201,    -1,    -1,    -1,   205,   206,
      -1,   208,   209,   210,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,    -1,
      -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,   256,
      -1,   258,    -1,   260,   261,    15,    16,    17,    18,    19,
      -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,
      -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,
      -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,
      -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,
      -1,    71,    72,    73,    -1,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    -1,    93,    94,    95,    -1,    -1,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   166,    -1,    -1,    -1,
      -1,    -1,   172,   173,   174,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     190,   191,   192,   193,   194,    -1,   196,    -1,   198,   199,
     200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,
     210,   211,   212,   213,   214,   215,   216,   217,    -1,    -1,
      -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,   249,
      -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,    -1,
     260,   261,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    26,    27,    28,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    52,
      -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,   144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,
     193,   194,    -1,   196,    -1,   198,   199,   200,   201,    -1,
      -1,    -1,   205,   206,    -1,   208,   209,   210,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,   242,
     243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,     5,
       6,    -1,    -1,   256,    -1,   258,    -1,   260,   261,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,   143,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   172,   173,   174,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,
     196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,   205,
     206,    -1,   208,   209,   210,   211,   212,   213,   214,   215,
     216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,
      -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,
     256,    -1,   258,    -1,   260,   261,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,
      69,    70,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   190,   191,   192,   193,   194,    -1,   196,   197,   198,
     199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,
     249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,
     259,   260,   261,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    33,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    60,    61,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   157,   158,    -1,   163,    -1,
      -1,    -1,   167,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,   173,   174,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,
     192,   193,   194,    -1,   196,    -1,   198,   199,   200,   201,
      -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,    -1,    -1,   238,    -1,   240,   241,    -1,    -1,   241,
     242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,
      -1,   256,     5,     6,   256,    -1,   258,   262,   260,   261,
      13,    -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    33,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    49,    -1,    51,    -1,
      -1,    -1,    55,    -1,    60,    61,    -1,    -1,    -1,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,   163,    -1,    -1,
      -1,   167,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,
     193,   194,    -1,   196,    -1,   198,   199,   200,   201,    -1,
      -1,    -1,   205,   206,    -1,   208,   209,   210,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,   234,    -1,
      -1,    -1,   238,    -1,   240,   241,    -1,    -1,   241,   242,
     243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,    -1,
     256,     5,     6,   256,   257,   258,   262,   260,   261,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    -1,    27,    -1,    -1,    33,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,
      -1,    45,    -1,    -1,    48,    49,    -1,    51,    -1,    -1,
      -1,    55,    -1,    60,    61,    -1,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,   163,    -1,    -1,    -1,
     167,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,
     194,    -1,   196,   197,   198,   199,   200,   201,    -1,    -1,
      -1,   205,   206,    -1,   208,   209,   210,   211,   212,   213,
     214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,
     224,    -1,    -1,    -1,    -1,    -1,    -1,   234,    -1,    -1,
      -1,   238,    -1,   240,   241,    -1,    -1,   241,   242,   243,
      -1,   245,    -1,    -1,   248,   249,    -1,    -1,    -1,   256,
       5,     6,   256,    -1,   258,   262,   260,   261,    13,    -1,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    33,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    49,    -1,    51,    -1,    -1,    -1,
      55,    -1,    60,    61,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   157,   158,    -1,   163,    -1,    -1,    -1,   167,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,
      -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,
     205,   206,    -1,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,    -1,    -1,    -1,    -1,    -1,   234,    -1,    -1,    -1,
     238,    -1,   240,   241,    -1,    -1,   241,   242,   243,    -1,
     245,    -1,    -1,   248,   249,    -1,    -1,    -1,   256,     5,
       6,   256,   257,   258,   262,   260,   261,    13,    -1,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    49,    -1,    51,    -1,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,   143,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,
     196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,   205,
     206,    -1,   208,   209,   210,   211,   212,   213,   214,   215,
     216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,
      -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,
     256,    -1,   258,    -1,   260,   261,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,
      69,    70,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   190,   191,   192,   193,   194,    -1,   196,   197,   198,
     199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,
     249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,
      -1,   260,   261,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,
     192,   193,   194,    -1,   196,   197,   198,   199,   200,   201,
      -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,
     242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,
       5,     6,    -1,    -1,   256,    -1,   258,   259,   260,   261,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,
      -1,   196,   197,   198,   199,   200,   201,    -1,    -1,    -1,
     205,   206,    -1,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,
     245,    -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,
      -1,   256,    -1,   258,   259,   260,   261,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    33,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    60,
      61,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,
     158,    -1,   163,    -1,    -1,    -1,   167,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   190,   191,   192,   193,   194,    -1,   196,    -1,
     198,   199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,
     208,   209,   210,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,
      -1,    -1,    -1,   234,    -1,    -1,    -1,   238,    -1,   240,
     241,    -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,
     248,   249,    -1,    -1,    -1,   256,     5,     6,   256,   257,
     258,   262,   260,   261,    13,    -1,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    33,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    60,    61,
      -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,
      69,    -1,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,   163,    -1,    -1,    -1,   167,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   190,   191,   192,   193,   194,    -1,   196,    -1,   198,
     199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,   234,    -1,    -1,    -1,   238,    -1,   240,   241,
      -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,
     249,    -1,    -1,    -1,   256,     5,     6,   256,    -1,   258,
     262,   260,   261,    13,    -1,    15,    16,    17,    18,    19,
      -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,
      -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,
      -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,
      -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,
      -1,    71,    72,    73,    -1,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    -1,    93,    94,    95,    -1,    -1,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     190,   191,   192,   193,   194,    -1,   196,    -1,   198,   199,
     200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,
     210,   211,   212,   213,   214,   215,   216,   217,    -1,    -1,
      -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,   249,
      -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,    -1,
     260,   261,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,
      -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,
     193,   194,    -1,   196,    -1,   198,   199,   200,   201,    -1,
      -1,    -1,   205,   206,   207,   208,   209,   210,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,   242,
     243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,     5,
       6,    -1,    -1,   256,    -1,   258,    -1,   260,   261,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,   143,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,
     196,   197,   198,   199,   200,   201,    -1,    -1,    -1,   205,
     206,    -1,   208,   209,   210,   211,   212,   213,   214,   215,
     216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,
      -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,
     256,    -1,   258,    -1,   260,   261,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,
      -1,    -1,    61,    -1,    -1,    -1,    65,    -1,    -1,    68,
      69,    -1,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   190,   191,   192,   193,   194,    -1,   196,    -1,   198,
     199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,
     249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,
      -1,   260,   261,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    -1,    58,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,
     192,   193,   194,    -1,   196,    -1,   198,   199,   200,   201,
      -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,
     242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,
       5,     6,    -1,    -1,   256,    -1,   258,    -1,   260,   261,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,
      -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,
     205,   206,    -1,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   239,    -1,   241,   242,   243,    -1,
     245,    -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,
      -1,   256,    -1,   258,    -1,   260,   261,    15,    16,    17,
      18,    19,    -1,    -1,    22,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   190,   191,   192,   193,   194,    -1,   196,    -1,
     198,   199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,
     208,   209,   210,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,
     248,   249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,
     258,    -1,   260,   261,    15,    16,    17,    18,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,
      -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,
      51,    -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
     141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,
     191,   192,   193,   194,    -1,   196,    -1,   198,   199,   200,
     201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,
     211,   212,   213,   214,   215,   216,   217,    -1,    -1,    -1,
      -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     241,   242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,
      -1,     5,     6,    -1,    -1,   256,    -1,   258,   259,   260,
     261,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,
      -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,
      -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,
     194,    -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,
      -1,   205,   206,    -1,   208,   209,   210,   211,   212,   213,
     214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,
     224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   239,    -1,   241,   242,   243,
      -1,   245,    -1,    -1,   248,   249,    -1,    -1,     5,     6,
      -1,    -1,   256,    -1,   258,    -1,   260,   261,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,
      -1,    68,    69,    -1,    71,    72,    73,    -1,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
      -1,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,   141,   142,   143,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,   196,
      -1,   198,   199,   200,   201,    -1,    -1,    -1,   205,   206,
      -1,   208,   209,   210,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,    -1,
      -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,   256,
      -1,   258,   259,   260,   261,    15,    16,    17,    18,    19,
      -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,
      -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,
      -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,
      -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,
      -1,    71,    72,    73,    -1,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    -1,    93,    94,    95,    -1,    -1,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     190,   191,   192,   193,   194,    -1,   196,    -1,   198,   199,
     200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,
     210,   211,   212,   213,   214,   215,   216,   217,    -1,    -1,
      -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,   249,
      -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,   259,
     260,   261,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,
      -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,
     193,   194,    -1,   196,    -1,   198,   199,   200,   201,    -1,
      -1,    -1,   205,   206,    -1,   208,   209,   210,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,   242,
     243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,     5,
       6,    -1,    -1,   256,    -1,   258,   259,   260,   261,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,   143,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,    -1,
     196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,   205,
     206,    -1,   208,   209,   210,   211,   212,   213,   214,   215,
     216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,   245,
      -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,    -1,
     256,    -1,   258,   259,   260,   261,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,    68,
      69,    -1,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   190,   191,   192,   193,   194,    -1,   196,    -1,   198,
     199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,   248,
     249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,   258,
     259,   260,   261,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,   191,
     192,   193,   194,    -1,   196,    -1,   198,   199,   200,   201,
      -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   241,
     242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,    -1,
       5,     6,    -1,    -1,   256,    -1,   258,    -1,   260,   261,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   143,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,   194,
      -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,    -1,
     205,   206,    -1,   208,   209,   210,   211,   212,   213,   214,
     215,   216,   217,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   241,   242,   243,    -1,
     245,    -1,    -1,   248,   249,    -1,    -1,     5,     6,    -1,
      -1,   256,    -1,   258,    -1,   260,   261,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   166,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   190,   191,   192,   193,   194,    -1,   196,    -1,
     198,   199,   200,   201,    -1,    -1,    -1,   205,   206,    -1,
     208,   209,   210,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   241,   242,   243,    -1,   245,    -1,    -1,
     248,   249,    -1,    -1,     5,     6,    -1,    -1,   256,    -1,
     258,    -1,   260,   261,    15,    16,    17,    18,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,
      -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,
      51,    -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
     141,   142,   143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   182,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   190,
     191,   192,   193,   194,    -1,   196,    -1,   198,   199,   200,
     201,    -1,    -1,    -1,   205,   206,    -1,   208,   209,   210,
     211,   212,   213,   214,   215,   216,   217,    -1,    -1,    -1,
      -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     241,   242,   243,    -1,   245,    -1,    -1,   248,   249,    -1,
      -1,     5,     6,    -1,    -1,   256,    -1,   258,    -1,   260,
     261,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,
      -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,
      -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   190,   191,   192,   193,
     194,    -1,   196,    -1,   198,   199,   200,   201,    -1,    -1,
      -1,   205,   206,    -1,   208,   209,   210,   211,   212,   213,
     214,   215,   216,   217,    -1,    13,    21,    22,    -1,    -1,
     224,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    -1,
      -1,    -1,    -1,    31,    -1,    -1,    -1,   241,   242,   243,
      -1,   245,    -1,    41,   248,   249,    -1,    -1,    -1,    -1,
      -1,    49,   256,    -1,   258,    -1,   260,   261,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,
      -1,    -1,    -1,    71,    72,    73,    74,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    92,    93,    94,    95,    96,    97,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,    -1,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   195,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    13,    -1,    -1,    -1,    -1,
      -1,    19,    -1,    -1,    -1,    -1,   214,    25,    -1,    -1,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    41,   239,   240,   241,   242,   243,   244,
     245,    49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,
      -1,    -1,   260,    71,    72,    73,    74,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    92,    93,    94,    95,    96,    97,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   195,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    19,    -1,    -1,    -1,    -1,   214,    25,    -1,    -1,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    41,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,
      -1,    -1,   260,    71,    72,    73,    74,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    92,    93,    94,    95,    96,    97,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   195,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    19,    -1,    -1,   214,    -1,    -1,    25,
      -1,    -1,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    41,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,
      -1,    -1,   260,    -1,   262,    71,    72,    73,    74,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    92,    93,    94,    95,
      96,    97,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   195,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   204,    -1,
      -1,    -1,    -1,    19,    -1,    -1,    -1,    -1,   214,    25,
      -1,    -1,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
     226,    -1,    -1,    -1,    -1,    41,   232,    -1,    -1,    -1,
      -1,    -1,    -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,
      -1,    -1,    -1,    -1,   260,    71,    72,    73,    74,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    92,    93,    94,    95,
      96,    97,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   182,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   195,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    19,    -1,    -1,    21,    22,   214,    25,
      -1,    -1,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    41,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    21,    22,    64,    -1,
      -1,    -1,    -1,    -1,   260,    71,    72,    73,    74,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    92,    93,    94,    95,
      96,    97,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,    -1,    -1,    -1,
      -1,    -1,   147,   148,   149,   150,   151,   152,   153,   154,
     155,   156,   157,   158,   159,   160,   161,   162,   163,   164,
     165,   166,   167,   168,   169,   170,   171,    21,    22,    -1,
     175,   176,   177,   178,   179,   180,   182,    -1,   183,   184,
     185,   186,   187,   188,   189,    -1,    -1,    -1,    -1,   195,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,   214,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,   233,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   260,   260,   261,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,    -1,    -1,   259,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,   257,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,   257,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    21,    22,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,   257,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,   257,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    21,    22,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    38,   189,    -1,    -1,    -1,    -1,
     155,   156,   157,   158,   159,    -1,    -1,   162,   163,   164,
     165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,    -1,
     175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,   184,
     185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   255,   256,   257,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    21,    22,    -1,    -1,    -1,    -1,    -1,   234,
      -1,   236,   237,   238,   239,   240,   241,   242,   243,   244,
     245,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     255,   256,   257,   147,   148,   149,   150,   151,   152,   153,
     154,   155,   156,   157,   158,   159,   160,   161,   162,   163,
     164,    -1,    -1,   167,   168,   169,    -1,    -1,    -1,    -1,
      -1,    -1,   176,   177,   178,   179,   180,    -1,    -1,   183,
     184,   185,   186,   187,   188,   189,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    21,    22,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,   248,   249,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,   183,   184,   185,    -1,    -1,    -1,
     189,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   202,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    21,    22,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   234,    -1,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    21,    22,    -1,
      -1,   155,   156,   157,   158,   159,   255,   256,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     204,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   226,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    21,    22,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,   181,    -1,   183,   184,   185,    21,    22,    -1,
     189,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,   181,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   234,    -1,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    21,    22,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,   183,   184,   185,    21,    22,    -1,
     189,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   234,   235,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,   235,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    21,    22,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,   183,   184,   185,    21,    22,    -1,
     189,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,   189,    -1,   226,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   234,    -1,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    21,    22,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,   183,   184,   185,    21,    22,    -1,
     189,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
     184,   185,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   234,    -1,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     234,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    21,    22,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,   183,    -1,   185,    -1,    -1,    -1,
      -1,   155,   156,   157,   158,   159,    -1,    -1,   162,   163,
     164,   165,    -1,   167,   168,   169,   170,    -1,    -1,    -1,
      -1,   175,    -1,   177,   178,    -1,    -1,    -1,    -1,   183,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,   239,   240,   241,   242,   243,
     244,   245,    -1,    -1,    -1,    -1,   155,   156,   157,   158,
     159,   255,   256,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,    -1,    -1,    -1,    -1,   175,    -1,   177,   178,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   237,   238,
     239,   240,   241,   242,   243,   244,   245,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   255,   256,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   197,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,
      73,   214,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   197,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,
      73,   214,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   197,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,
      73,   214,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   168,   169,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    35,    -1,    -1,   197,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    -1,    73,
      -1,    75,    76,    77,    78,    79,    -1,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,   255,   256,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     214
};

/* YYSTOS[STATE-NUM] -- The symbol kind of the accessing symbol of
   state STATE-NUM.  */
static const yytype_int16 yystos[] =
{
       0,   264,     0,     7,    30,    32,    34,    40,    50,    56,
      80,   141,   142,   204,   226,   245,   256,   265,   269,   278,
     280,   281,   286,   293,   318,   323,   359,   441,   448,   452,
     463,   510,   515,   520,    19,    20,   214,   310,   311,   312,
     205,   287,   288,   189,   214,   215,   216,   245,   255,   282,
     283,   284,   202,   224,   328,   449,   214,   260,   267,    57,
      63,   444,   444,   444,   182,   214,   345,    34,    63,   146,
     175,   249,   258,   314,   315,   316,   317,   345,   293,     5,
       6,     8,    36,   460,    62,   439,   233,   232,   235,   232,
     244,   244,   283,   244,    22,    57,   244,   255,   285,   444,
     445,   447,   445,   439,   521,   511,   516,   214,   182,   279,
     316,   316,   316,   258,   183,   184,   185,   232,   257,   146,
     146,   146,   322,    57,    63,   450,    57,    63,   461,    57,
      63,   440,    15,    16,   205,   206,   208,   209,   210,   211,
     214,   217,   241,   258,   261,   271,   311,   205,   288,   283,
     283,   283,   214,   282,   282,   214,   293,   203,   225,   329,
     445,   293,    57,    63,   266,   214,   214,   214,   214,   218,
     277,   259,   312,   316,   316,   316,   316,    57,    63,   324,
     326,   214,   451,   464,   328,   442,   218,   219,   220,   270,
     205,   206,   207,   211,    15,    16,   205,   206,   208,   209,
     210,   211,   214,   241,   261,   271,   308,   309,   261,   285,
     446,   293,   249,   268,   522,   512,   517,   218,   259,   327,
     235,   328,   145,   458,   459,   437,   199,   261,   313,   409,
     218,   219,   220,   205,   206,   207,   211,   261,   232,   259,
     214,   233,    66,   235,   473,   328,   328,    35,    71,    73,
      75,    76,    77,    78,    79,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    93,    94,    95,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   157,   158,   214,   321,   325,    75,    79,    93,
      94,    98,    99,   100,   101,   468,   453,   214,   465,   204,
     329,   438,   312,   311,   261,   293,   191,   214,   435,   436,
     214,   308,    19,    25,    31,    41,    49,    64,    71,    72,
      73,    74,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    92,
      93,    94,    95,    96,    97,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     195,   260,   345,   467,   469,   470,   474,   480,   509,    79,
      94,    99,   101,   328,   513,   518,    21,    22,    38,   147,
     148,   149,   150,   151,   152,   153,   154,   155,   156,   157,
     158,   159,   160,   161,   162,   163,   164,   167,   168,   169,
     176,   177,   178,   179,   180,   183,   184,   185,   186,   187,
     188,   189,   234,   236,   237,   238,   239,   240,   241,   242,
     243,   244,   245,   248,   249,   255,   256,    35,    35,   258,
     319,   328,   330,   328,   443,   235,   457,   328,   462,   409,
     257,   311,   258,    43,   232,   235,   238,   434,   239,   239,
     239,   258,   239,   239,   258,   473,   239,   239,   239,   239,
     239,   258,   345,    33,    60,    61,   163,   167,   234,   238,
     241,   256,   262,   479,   236,   523,   425,   428,   214,   214,
     214,   257,    22,   214,   257,   194,   259,   409,   420,   421,
     422,   165,   235,   320,   333,   455,   214,   293,   454,   345,
     415,   436,   257,     5,     6,    15,    16,    17,    18,    19,
      25,    27,    31,    39,    45,    48,    51,    55,    65,    68,
      69,    80,   141,   142,   143,   157,   158,   190,   191,   192,
     193,   194,   196,   198,   199,   200,   201,   205,   206,   208,
     209,   210,   211,   212,   213,   215,   216,   217,   224,   241,
     242,   243,   248,   249,   256,   258,   260,   261,   276,   278,
     339,   345,   350,   364,   371,   374,   377,   382,   385,   389,
     390,   392,   397,   400,   401,   408,   467,   525,   540,   551,
     555,   568,   571,   214,   191,   214,   480,   166,   176,   233,
     433,   481,   487,   489,   401,   491,   485,   214,   239,   493,
     495,   497,   499,   501,   503,   505,   507,   401,   239,   258,
     336,    33,   238,    33,   238,   256,   262,   257,   401,   256,
     262,   480,   472,   214,   232,   293,   423,   477,   509,   514,
     214,   426,   477,   519,   214,   147,   148,   149,   150,   151,
     152,   153,   154,   176,   186,   187,   188,   147,   148,   149,
     150,   151,   152,   153,   154,   166,   176,   186,   187,   188,
     258,     7,    50,   358,   293,   232,   293,   259,   509,   509,
       1,     9,    10,    11,    13,    26,    28,    29,    38,    40,
      42,    44,    52,    54,    58,    59,    65,   143,   144,   172,
     173,   174,   215,   289,   290,   293,   294,   297,   298,   300,
     302,   303,   304,   305,   329,   331,   332,   334,   339,   344,
     346,   351,   352,   353,   354,   355,   356,   357,   359,   363,
     386,   388,   401,   443,   233,   293,   329,    40,   256,   293,
     318,   329,   417,   239,   239,   239,   347,   469,   525,   258,
     345,   239,     5,   141,   142,   239,   258,   239,   258,   258,
     239,   239,   258,   239,   258,   239,   258,   239,   239,   258,
     239,   239,   401,   401,   258,   258,   258,   258,   258,   258,
      13,   480,    13,   480,    13,   401,   550,   566,   239,   239,
     275,    13,   337,   550,   567,   207,   401,   401,   401,   401,
     401,    13,    49,   335,   375,   401,   197,   214,   375,   526,
     528,   261,   214,   258,   318,    21,    22,   155,   156,   157,
     158,   159,   162,   163,   164,   165,   167,   168,   169,   170,
     175,   177,   178,   183,   184,   185,   189,   234,   236,   237,
     238,   239,   240,   241,   242,   243,   244,   245,   255,   256,
     259,   258,   258,    43,   293,   433,   344,   386,   401,   509,
     509,   478,   509,   259,   509,   509,   259,   240,   475,   509,
     319,   509,   319,   509,   319,   423,   424,   426,   427,   259,
     483,   335,   257,   257,   401,   214,   293,   524,   235,   477,
     329,   235,   477,   329,   401,   191,   214,   430,   431,   466,
     422,   422,   422,   401,   301,   166,   344,   375,   401,   330,
      61,   401,   307,   401,   214,   293,   205,    58,   401,   330,
     239,   166,   344,   401,   261,   330,   377,   381,   381,   381,
     401,   293,   293,   401,    10,    37,   377,   383,   293,   293,
     293,   293,   293,    66,   360,   171,   293,   147,   148,   149,
     150,   151,   152,   153,   154,   160,   161,   166,   176,   179,
     180,   186,   187,   188,   233,   383,   456,   401,   416,   317,
       8,   409,   414,   541,   543,   348,   258,   345,   239,   258,
     372,   239,   239,   239,   562,   375,   480,   337,   401,   365,
     367,   401,   369,   401,   564,   375,   547,   552,   375,   545,
     480,   401,   401,   401,   401,   401,   401,   466,    53,   241,
     256,   258,   401,   526,   529,   533,   549,   554,   466,   258,
     529,   554,   466,   181,   225,   226,   227,   534,   340,   342,
     220,   221,   270,   466,   225,   232,   570,   466,    13,   257,
     232,   570,   258,   166,   176,   233,   429,   570,   232,   570,
     259,   191,   196,   239,   345,   391,    70,   256,   259,   375,
     528,     4,   199,   380,    19,   197,   214,   467,    19,   197,
     214,   467,   401,   401,   401,   401,   401,   401,   214,   401,
     197,   214,   401,   401,   401,   467,   401,   401,   401,   401,
     401,   401,    22,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   168,   169,   197,   214,   255,   256,
     398,   467,   401,   259,   375,   401,   214,   344,   401,   147,
     148,   149,   150,   151,   152,   153,   154,   160,   161,   166,
     179,   180,   186,   187,   188,   233,   293,   240,   240,   240,
     477,   240,   240,   214,   471,   240,   320,   240,   320,   240,
     320,   240,   477,   240,   477,   338,   509,   232,   570,   257,
     233,   293,   329,   509,   509,   259,   258,    43,   232,   235,
     238,   429,   330,   466,   344,   375,   232,    14,   401,   214,
     330,   233,   235,   205,   480,   344,   401,   261,   318,   330,
     330,   299,   328,   384,   199,   258,   362,   436,   381,   172,
     173,   174,   331,   387,   401,   387,   401,   387,   401,   387,
     401,   387,   401,   387,   401,   387,   401,   387,   401,   387,
     401,   387,   401,   387,   401,   401,   387,   401,   387,   401,
     387,   401,   387,   401,   387,   401,   387,   401,   329,   293,
     214,   257,    57,    63,   412,    67,   413,   293,   480,   480,
     509,    70,   375,   528,   539,   239,   401,   214,   401,   509,
     556,   558,   560,   480,   570,   240,   477,   259,   259,   480,
     480,   259,   480,   259,   480,   570,   480,   424,   570,   427,
     240,   259,   259,   259,   259,   259,   259,    20,   381,   256,
     401,   259,   181,   232,   226,   533,   229,   230,   257,   537,
     232,   226,   229,   257,   536,    20,   259,   533,   225,   228,
     535,    20,   401,   225,   550,   338,   338,   401,    20,   550,
      20,   466,   401,   401,   401,   401,   259,   197,   214,   258,
     258,   393,   395,   214,   259,   528,   526,   232,   259,   259,
     258,   166,   176,   214,   233,   238,   378,   379,   319,   239,
     258,   239,   258,   258,   258,   257,    19,   197,   214,   467,
     235,   197,   214,   401,   258,   258,   197,   214,   401,     1,
     258,   257,   259,   259,   293,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   482,   488,   490,   509,   492,   486,   232,   240,
     293,   494,   240,   498,   240,   502,   240,   506,   423,   508,
     426,   240,   477,   259,   401,   401,   214,   191,   214,   509,
     401,    20,   330,   233,   306,   240,   380,    12,    23,    24,
     291,   292,   401,   333,   318,   214,   361,   361,   381,   381,
     381,   233,   293,    47,   413,    46,   145,   410,   240,   240,
     240,   528,   259,   259,   259,   214,   259,   226,   240,   259,
     240,   480,   424,   427,   240,   259,   258,   480,   240,   240,
     240,   240,   259,   240,   240,   259,   240,   380,   258,   375,
     529,   533,   401,   526,   537,   257,   401,   549,   257,   375,
     529,   225,   228,   231,   538,   257,   375,   240,   240,   235,
     273,   375,   375,    20,   259,   258,   176,   429,   401,   401,
     480,   319,   259,   257,   256,   379,   214,   214,   258,   214,
     214,   232,   257,   320,   402,   401,   404,   401,   259,   375,
     401,   239,   258,   401,   258,   257,   401,   256,   259,   375,
     258,   257,   399,   259,   375,   214,   476,   214,   496,   500,
     504,   484,   509,   293,   259,   258,    43,   429,   375,   509,
     401,   380,   319,   330,   401,    12,   295,   329,   380,   232,
     257,   259,   509,    33,   411,   410,   412,   542,   544,   349,
     259,   240,   477,   214,   258,   373,   240,   240,   240,   563,
     337,   240,   366,   368,   370,   565,   548,   553,   546,   258,
     259,   375,   226,   533,   537,   226,   533,   257,   226,   341,
     343,   274,   222,   226,   226,   375,   176,   429,   401,   401,
     401,   259,   259,   240,   320,   259,   526,   259,   214,   378,
     257,   181,   330,   376,   480,   259,   509,   259,   259,   259,
     406,   401,   401,   259,   526,   259,   401,   259,   336,   401,
     214,   401,   330,   383,   320,   330,   296,   293,   319,   214,
     257,   235,   434,   293,   418,   411,   430,   431,   432,   258,
     258,   401,   214,   240,   401,   557,   559,   561,   258,   259,
     258,   401,   401,   401,   258,    70,   539,   258,   258,   259,
     401,   259,   401,   537,   401,   538,   550,   401,   336,   272,
     550,   401,   226,   401,   401,   259,   394,   240,   257,   259,
     166,   401,   240,   240,   509,   259,   259,   257,   259,   259,
     376,   292,    26,   144,   297,   351,   352,   353,   355,   401,
     320,   235,   434,   480,   433,   325,   419,   539,   539,   259,
     240,   258,   259,   258,   258,   258,   335,   337,   375,   539,
     539,   259,   226,   569,   569,   569,   218,   569,   569,   401,
     176,   429,   391,   396,   259,   401,   403,   405,   240,   259,
     166,   166,   401,   330,   480,   433,   433,   344,   401,   293,
     325,   258,   526,   530,   531,   532,   532,   401,   401,   539,
     539,   526,   527,   259,   259,   570,   532,   527,    53,   257,
     225,   225,   225,   257,   569,   401,   401,   391,   407,   401,
     433,   344,   401,   344,   401,   293,   330,   526,   232,   570,
     259,   259,   259,   259,   532,   532,   259,   259,   259,   259,
     401,   257,   257,   225,   257,   344,   401,   293,   293,   259,
     258,   259,   259,   293,   526,   259
};

/* YYR1[RULE-NUM] -- Symbol kind of the left-hand side of rule RULE-NUM.  */
static const yytype_int16 yyr1[] =
{
       0,   263,   264,   264,   264,   264,   264,   264,   264,   264,
     264,   264,   264,   264,   264,   264,   264,   265,   266,   266,
     266,   267,   267,   268,   268,   269,   270,   270,   270,   270,
     271,   271,   272,   272,   273,   274,   273,   275,   275,   275,
     276,   277,   277,   279,   278,   280,   281,   282,   282,   282,
     283,   283,   283,   283,   283,   283,   283,   284,   284,   285,
     285,   286,   287,   287,   288,   288,   289,   290,   290,   291,
     291,   292,   292,   292,   293,   293,   294,   294,   295,   296,
     295,   297,   297,   297,   297,   297,   298,   299,   298,   301,
     300,   302,   303,   304,   306,   305,   307,   305,   308,   308,
     308,   308,   308,   308,   308,   308,   308,   308,   308,   308,
     308,   308,   308,   309,   309,   310,   310,   310,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   312,   312,   313,   313,   313,
     314,   314,   314,   314,   315,   315,   316,   316,   316,   316,
     316,   316,   316,   317,   317,   318,   318,   319,   319,   319,
     320,   320,   320,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   321,   321,   321,   321,   321,   321,   321,   321,   321,
     321,   322,   322,   323,   324,   324,   324,   325,   327,   326,
     328,   328,   329,   329,   330,   330,   331,   331,   331,   332,
     332,   332,   332,   332,   332,   332,   332,   332,   332,   332,
     332,   332,   332,   332,   332,   332,   332,   332,   332,   332,
     333,   333,   333,   334,   335,   335,   336,   336,   337,   337,
     338,   338,   340,   341,   339,   342,   343,   339,   344,   344,
     344,   344,   344,   345,   345,   345,   346,   346,   348,   349,
     347,   347,   350,   350,   350,   350,   350,   350,   351,   352,
     353,   353,   353,   354,   354,   354,   355,   355,   356,   356,
     356,   357,   358,   358,   358,   359,   359,   360,   360,   361,
     361,   362,   362,   362,   362,   362,   362,   362,   362,   363,
     363,   365,   366,   364,   367,   368,   364,   369,   370,   364,
     372,   373,   371,   374,   374,   374,   374,   374,   374,   375,
     375,   376,   376,   376,   377,   377,   377,   378,   378,   378,
     378,   378,   379,   379,   380,   380,   380,   381,   381,   382,
     384,   383,   385,   385,   385,   385,   385,   385,   385,   385,
     385,   386,   386,   386,   386,   386,   386,   386,   386,   386,
     386,   386,   386,   386,   386,   386,   386,   386,   386,   386,
     387,   387,   387,   387,   388,   388,   388,   388,   388,   388,
     388,   388,   388,   388,   388,   388,   388,   388,   388,   388,
     388,   389,   389,   390,   390,   391,   391,   392,   393,   394,
     392,   395,   396,   392,   397,   397,   397,   397,   397,   397,
     397,   398,   399,   397,   400,   400,   400,   400,   400,   400,
     400,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   402,   403,
     401,   401,   401,   401,   404,   405,   401,   401,   401,   406,
     407,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   408,   408,   408,   408,
     408,   408,   408,   408,   408,   408,   408,   408,   408,   408,
     408,   408,   409,   409,   409,   410,   410,   410,   411,   411,
     412,   412,   412,   413,   413,   414,   415,   415,   416,   415,
     417,   415,   418,   415,   419,   415,   415,   420,   421,   421,
     422,   422,   422,   422,   422,   423,   423,   424,   424,   425,
     425,   425,   426,   427,   427,   428,   428,   428,   429,   429,
     430,   430,   430,   431,   431,   432,   432,   433,   433,   433,
     434,   434,   435,   435,   435,   435,   435,   435,   436,   436,
     436,   436,   436,   437,   437,   438,   437,   439,   439,   440,
     440,   440,   441,   442,   441,   443,   443,   443,   443,   444,
     444,   444,   446,   445,   447,   447,   448,   449,   448,   450,
     450,   450,   451,   453,   454,   452,   455,   456,   452,   457,
     457,   458,   458,   459,   460,   460,   460,   460,   461,   461,
     461,   462,   462,   464,   465,   463,   466,   466,   466,   466,
     466,   466,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   467,   467,
     467,   467,   467,   467,   467,   467,   467,   467,   468,   468,
     468,   468,   468,   468,   468,   468,   469,   470,   470,   470,
     471,   471,   471,   472,   472,   472,   472,   473,   473,   473,
     473,   473,   474,   475,   476,   474,   477,   477,   478,   478,
     479,   479,   480,   480,   480,   480,   480,   480,   481,   482,
     480,   480,   480,   483,   484,   480,   480,   480,   480,   480,
     480,   480,   480,   480,   480,   480,   480,   480,   485,   486,
     480,   480,   487,   488,   480,   489,   490,   480,   491,   492,
     480,   480,   493,   494,   480,   495,   496,   480,   480,   497,
     498,   480,   499,   500,   480,   480,   501,   502,   480,   503,
     504,   480,   505,   506,   480,   507,   508,   480,   509,   509,
     509,   511,   512,   513,   514,   510,   516,   517,   518,   519,
     515,   521,   522,   523,   524,   520,   525,   525,   525,   525,
     525,   526,   526,   526,   526,   526,   526,   526,   526,   527,
     527,   528,   529,   529,   530,   530,   531,   531,   532,   532,
     533,   533,   534,   534,   535,   535,   536,   536,   537,   537,
     537,   538,   538,   538,   539,   539,   540,   540,   540,   540,
     540,   540,   541,   542,   540,   543,   544,   540,   545,   546,
     540,   547,   548,   540,   549,   549,   549,   550,   550,   551,
     552,   553,   551,   554,   554,   555,   555,   555,   556,   557,
     555,   558,   559,   555,   560,   561,   555,   555,   562,   563,
     555,   555,   564,   565,   555,   566,   566,   567,   567,   568,
     568,   568,   568,   568,   569,   569,   570,   570,   571,   571,
     571,   571,   571,   571
};

/* YYR2[RULE-NUM] -- Number of symbols on the right-hand side of rule RULE-NUM.  */
static const yytype_int8 yyr2[] =
{
       0,     2,     0,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     0,     1,
       1,     1,     1,     0,     2,     5,     1,     1,     2,     2,
       3,     2,     0,     2,     0,     0,     3,     0,     2,     5,
       3,     1,     2,     0,     4,     2,     2,     1,     1,     1,
       1,     2,     3,     3,     3,     3,     3,     2,     4,     0,
       1,     2,     1,     3,     1,     3,     3,     3,     2,     1,
       1,     0,     2,     4,     1,     1,     1,     1,     0,     0,
       3,     1,     1,     1,     1,     1,     4,     0,     6,     0,
       6,     2,     3,     3,     0,     5,     0,     5,     1,     1,
       3,     1,     1,     2,     2,     1,     1,     1,     2,     1,
       2,     1,     1,     1,     3,     1,     1,     1,     3,     3,
       5,     3,     3,     4,     4,     3,     3,     3,     4,     3,
       4,     3,     3,     1,     5,     1,     3,     2,     3,     2,
       1,     1,     1,     1,     1,     4,     1,     2,     3,     3,
       3,     3,     2,     1,     3,     0,     3,     0,     2,     3,
       0,     2,     2,     1,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     3,     4,     4,
       4,     4,     4,     4,     4,     4,     4,     4,     4,     4,
       4,     3,     2,     2,     3,     4,     4,     4,     4,     4,
       4,     4,     4,     4,     4,     4,     4,     3,     2,     2,
       2,     2,     2,     3,     3,     3,     4,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     0,     1,     4,     0,     1,     1,     3,     0,     4,
       1,     1,     1,     1,     3,     7,     2,     2,     6,     1,
       1,     1,     1,     2,     2,     1,     1,     1,     1,     1,
       1,     2,     2,     1,     1,     1,     1,     2,     2,     2,
       0,     2,     2,     3,     0,     2,     0,     4,     0,     2,
       1,     3,     0,     0,     7,     0,     0,     7,     3,     2,
       2,     2,     1,     1,     3,     2,     2,     3,     0,     0,
       5,     1,     2,     5,     5,     5,     6,     2,     1,     1,
       1,     2,     3,     2,     2,     3,     2,     3,     2,     2,
       3,     4,     1,     1,     0,     1,     1,     1,     0,     1,
       3,     9,     8,     8,     7,     8,     7,     7,     6,     3,
       3,     0,     0,     7,     0,     0,     7,     0,     0,     7,
       0,     0,     6,     5,     8,    10,     5,     8,    10,     1,
       3,     1,     2,     3,     1,     1,     2,     2,     2,     2,
       2,     4,     1,     3,     0,     4,     4,     1,     6,     6,
       0,     7,     1,     1,     1,     2,     1,     1,     1,     1,
       1,     1,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       2,     2,     2,     1,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     6,     8,     5,     6,     1,     4,     3,     0,     0,
       8,     0,     0,     9,     3,     4,     5,     6,     8,     5,
       6,     0,     0,     5,     3,     4,     4,     5,     4,     3,
       4,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     2,     2,     2,     2,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     2,     2,     2,
       2,     4,     3,     4,     5,     4,     5,     3,     4,     1,
       1,     2,     4,     4,     7,     8,     3,     5,     0,     0,
       8,     3,     3,     3,     0,     0,     8,     3,     4,     0,
       0,     9,     4,     1,     1,     1,     1,     1,     1,     1,
       3,     3,     3,     2,     4,     1,     4,     4,     4,     4,
       4,     1,     6,     7,     6,     6,     7,     7,     6,     7,
       6,     6,     0,     4,     1,     0,     1,     1,     0,     1,
       0,     1,     1,     0,     1,     5,     0,     2,     0,     7,
       0,     4,     0,     9,     0,    10,     5,     3,     3,     4,
       1,     1,     3,     3,     3,     1,     3,     1,     3,     0,
       2,     3,     3,     1,     3,     0,     2,     3,     1,     1,
       1,     2,     3,     3,     5,     1,     1,     1,     1,     1,
       0,     1,     1,     4,     3,     3,     6,     5,     4,     6,
       5,     5,     4,     0,     2,     0,     4,     0,     1,     0,
       1,     1,     6,     0,     6,     0,     2,     3,     5,     0,
       1,     1,     0,     5,     2,     3,     4,     0,     4,     0,
       1,     1,     1,     0,     0,     9,     0,     0,    11,     0,
       2,     0,     1,     3,     1,     1,     2,     2,     0,     1,
       1,     0,     3,     0,     0,     7,     1,     4,     3,     3,
       6,     5,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     4,     4,
       1,     3,     3,     0,     2,     3,     5,     0,     2,     2,
       2,     2,     4,     0,     0,     7,     1,     1,     1,     3,
       3,     4,     1,     1,     1,     1,     2,     3,     0,     0,
       6,     4,     3,     0,     0,     8,     4,     2,     2,     3,
       2,     3,     2,     2,     3,     3,     3,     2,     0,     0,
       6,     2,     0,     0,     6,     0,     0,     6,     0,     0,
       6,     1,     0,     0,     6,     0,     0,     7,     1,     0,
       0,     6,     0,     0,     7,     1,     0,     0,     6,     0,
       0,     7,     0,     0,     6,     0,     0,     6,     1,     3,
       3,     0,     0,     0,     0,    10,     0,     0,     0,     0,
      10,     0,     0,     0,     0,    11,     1,     1,     1,     1,
       1,     3,     3,     5,     5,     6,     6,     8,     8,     0,
       1,     2,     1,     3,     3,     5,     1,     2,     1,     0,
       0,     2,     2,     1,     2,     1,     2,     1,     2,     1,
       1,     2,     1,     1,     0,     1,     5,     4,     6,     7,
       5,     7,     0,     0,    10,     0,     0,    10,     0,     0,
      10,     0,     0,     7,     1,     3,     3,     3,     1,     5,
       0,     0,    10,     1,     3,     3,     4,     4,     0,     0,
      11,     0,     0,    11,     0,     0,    10,     5,     0,     0,
       9,     5,     0,     0,    10,     1,     3,     1,     3,     3,
       3,     4,     7,     9,     0,     3,     0,     1,     9,    10,
      10,    10,     9,    10
};


enum { YYENOMEM = -2 };

#define yyerrok         (yyerrstatus = 0)
#define yyclearin       (yychar = DAS_YYEMPTY)

#define YYACCEPT        goto yyacceptlab
#define YYABORT         goto yyabortlab
#define YYERROR         goto yyerrorlab
#define YYNOMEM         goto yyexhaustedlab


#define YYRECOVERING()  (!!yyerrstatus)

#define YYBACKUP(Token, Value)                                    \
  do                                                              \
    if (yychar == DAS_YYEMPTY)                                        \
      {                                                           \
        yychar = (Token);                                         \
        yylval = (Value);                                         \
        YYPOPSTACK (yylen);                                       \
        yystate = *yyssp;                                         \
        goto yybackup;                                            \
      }                                                           \
    else                                                          \
      {                                                           \
        yyerror (&yylloc, scanner, YY_("syntax error: cannot back up")); \
        YYERROR;                                                  \
      }                                                           \
  while (0)

/* Backward compatibility with an undocumented macro.
   Use DAS_YYerror or DAS_YYUNDEF. */
#define YYERRCODE DAS_YYUNDEF

/* YYLLOC_DEFAULT -- Set CURRENT to span from RHS[1] to RHS[N].
   If N is 0, then set CURRENT to the empty location which ends
   the previous symbol: RHS[0] (always defined).  */

#ifndef YYLLOC_DEFAULT
# define YYLLOC_DEFAULT(Current, Rhs, N)                                \
    do                                                                  \
      if (N)                                                            \
        {                                                               \
          (Current).first_line   = YYRHSLOC (Rhs, 1).first_line;        \
          (Current).first_column = YYRHSLOC (Rhs, 1).first_column;      \
          (Current).last_line    = YYRHSLOC (Rhs, N).last_line;         \
          (Current).last_column  = YYRHSLOC (Rhs, N).last_column;       \
        }                                                               \
      else                                                              \
        {                                                               \
          (Current).first_line   = (Current).last_line   =              \
            YYRHSLOC (Rhs, 0).last_line;                                \
          (Current).first_column = (Current).last_column =              \
            YYRHSLOC (Rhs, 0).last_column;                              \
        }                                                               \
    while (0)
#endif

#define YYRHSLOC(Rhs, K) ((Rhs)[K])


/* Enable debugging if requested.  */
#if DAS_YYDEBUG

# ifndef YYFPRINTF
#  include <stdio.h> /* INFRINGES ON USER NAME SPACE */
#  define YYFPRINTF fprintf
# endif

# define YYDPRINTF(Args)                        \
do {                                            \
  if (yydebug)                                  \
    YYFPRINTF Args;                             \
} while (0)


/* YYLOCATION_PRINT -- Print the location on the stream.
   This macro was not mandated originally: define only if we know
   we won't break user code: when these are the locations we know.  */

# ifndef YYLOCATION_PRINT

#  if defined YY_LOCATION_PRINT

   /* Temporary convenience wrapper in case some people defined the
      undocumented and private YY_LOCATION_PRINT macros.  */
#   define YYLOCATION_PRINT(File, Loc)  YY_LOCATION_PRINT(File, *(Loc))

#  elif defined DAS_YYLTYPE_IS_TRIVIAL && DAS_YYLTYPE_IS_TRIVIAL

/* Print *YYLOCP on YYO.  Private, do not rely on its existence. */

YY_ATTRIBUTE_UNUSED
static int
yy_location_print_ (FILE *yyo, YYLTYPE const * const yylocp)
{
  int res = 0;
  int end_col = 0 != yylocp->last_column ? yylocp->last_column - 1 : 0;
  if (0 <= yylocp->first_line)
    {
      res += YYFPRINTF (yyo, "%d", yylocp->first_line);
      if (0 <= yylocp->first_column)
        res += YYFPRINTF (yyo, ".%d", yylocp->first_column);
    }
  if (0 <= yylocp->last_line)
    {
      if (yylocp->first_line < yylocp->last_line)
        {
          res += YYFPRINTF (yyo, "-%d", yylocp->last_line);
          if (0 <= end_col)
            res += YYFPRINTF (yyo, ".%d", end_col);
        }
      else if (0 <= end_col && yylocp->first_column < end_col)
        res += YYFPRINTF (yyo, "-%d", end_col);
    }
  return res;
}

#   define YYLOCATION_PRINT  yy_location_print_

    /* Temporary convenience wrapper in case some people defined the
       undocumented and private YY_LOCATION_PRINT macros.  */
#   define YY_LOCATION_PRINT(File, Loc)  YYLOCATION_PRINT(File, &(Loc))

#  else

#   define YYLOCATION_PRINT(File, Loc) ((void) 0)
    /* Temporary convenience wrapper in case some people defined the
       undocumented and private YY_LOCATION_PRINT macros.  */
#   define YY_LOCATION_PRINT  YYLOCATION_PRINT

#  endif
# endif /* !defined YYLOCATION_PRINT */


# define YY_SYMBOL_PRINT(Title, Kind, Value, Location)                    \
do {                                                                      \
  if (yydebug)                                                            \
    {                                                                     \
      YYFPRINTF (stderr, "%s ", Title);                                   \
      yy_symbol_print (stderr,                                            \
                  Kind, Value, Location, scanner); \
      YYFPRINTF (stderr, "\n");                                           \
    }                                                                     \
} while (0)


/*-----------------------------------.
| Print this symbol's value on YYO.  |
`-----------------------------------*/

static void
yy_symbol_value_print (FILE *yyo,
                       yysymbol_kind_t yykind, YYSTYPE const * const yyvaluep, YYLTYPE const * const yylocationp, yyscan_t scanner)
{
  FILE *yyoutput = yyo;
  YY_USE (yyoutput);
  YY_USE (yylocationp);
  YY_USE (scanner);
  if (!yyvaluep)
    return;
  YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
  YY_USE (yykind);
  YY_IGNORE_MAYBE_UNINITIALIZED_END
}


/*---------------------------.
| Print this symbol on YYO.  |
`---------------------------*/

static void
yy_symbol_print (FILE *yyo,
                 yysymbol_kind_t yykind, YYSTYPE const * const yyvaluep, YYLTYPE const * const yylocationp, yyscan_t scanner)
{
  YYFPRINTF (yyo, "%s %s (",
             yykind < YYNTOKENS ? "token" : "nterm", yysymbol_name (yykind));

  YYLOCATION_PRINT (yyo, yylocationp);
  YYFPRINTF (yyo, ": ");
  yy_symbol_value_print (yyo, yykind, yyvaluep, yylocationp, scanner);
  YYFPRINTF (yyo, ")");
}

/*------------------------------------------------------------------.
| yy_stack_print -- Print the state stack from its BOTTOM up to its |
| TOP (included).                                                   |
`------------------------------------------------------------------*/

static void
yy_stack_print (yy_state_t *yybottom, yy_state_t *yytop)
{
  YYFPRINTF (stderr, "Stack now");
  for (; yybottom <= yytop; yybottom++)
    {
      int yybot = *yybottom;
      YYFPRINTF (stderr, " %d", yybot);
    }
  YYFPRINTF (stderr, "\n");
}

# define YY_STACK_PRINT(Bottom, Top)                            \
do {                                                            \
  if (yydebug)                                                  \
    yy_stack_print ((Bottom), (Top));                           \
} while (0)


/*------------------------------------------------.
| Report that the YYRULE is going to be reduced.  |
`------------------------------------------------*/

static void
yy_reduce_print (yy_state_t *yyssp, YYSTYPE *yyvsp, YYLTYPE *yylsp,
                 int yyrule, yyscan_t scanner)
{
  int yylno = yyrline[yyrule];
  int yynrhs = yyr2[yyrule];
  int yyi;
  YYFPRINTF (stderr, "Reducing stack by rule %d (line %d):\n",
             yyrule - 1, yylno);
  /* The symbols being reduced.  */
  for (yyi = 0; yyi < yynrhs; yyi++)
    {
      YYFPRINTF (stderr, "   $%d = ", yyi + 1);
      yy_symbol_print (stderr,
                       YY_ACCESSING_SYMBOL (+yyssp[yyi + 1 - yynrhs]),
                       &yyvsp[(yyi + 1) - (yynrhs)],
                       &(yylsp[(yyi + 1) - (yynrhs)]), scanner);
      YYFPRINTF (stderr, "\n");
    }
}

# define YY_REDUCE_PRINT(Rule)          \
do {                                    \
  if (yydebug)                          \
    yy_reduce_print (yyssp, yyvsp, yylsp, Rule, scanner); \
} while (0)

/* Nonzero means print parse trace.  It is left uninitialized so that
   multiple parsers can coexist.  */
int yydebug;
#else /* !DAS_YYDEBUG */
# define YYDPRINTF(Args) ((void) 0)
# define YY_SYMBOL_PRINT(Title, Kind, Value, Location)
# define YY_STACK_PRINT(Bottom, Top)
# define YY_REDUCE_PRINT(Rule)
#endif /* !DAS_YYDEBUG */


/* YYINITDEPTH -- initial size of the parser's stacks.  */
#ifndef YYINITDEPTH
# define YYINITDEPTH 200
#endif

/* YYMAXDEPTH -- maximum size the stacks can grow to (effective only
   if the built-in stack extension method is used).

   Do not make this value too large; the results are undefined if
   YYSTACK_ALLOC_MAXIMUM < YYSTACK_BYTES (YYMAXDEPTH)
   evaluated with infinite-precision integer arithmetic.  */

#ifndef YYMAXDEPTH
# define YYMAXDEPTH 10000
#endif


/* Context of a parse error.  */
typedef struct
{
  yy_state_t *yyssp;
  yysymbol_kind_t yytoken;
  YYLTYPE *yylloc;
} yypcontext_t;

/* Put in YYARG at most YYARGN of the expected tokens given the
   current YYCTX, and return the number of tokens stored in YYARG.  If
   YYARG is null, return the number of expected tokens (guaranteed to
   be less than YYNTOKENS).  Return YYENOMEM on memory exhaustion.
   Return 0 if there are more than YYARGN expected tokens, yet fill
   YYARG up to YYARGN. */
static int
yypcontext_expected_tokens (const yypcontext_t *yyctx,
                            yysymbol_kind_t yyarg[], int yyargn)
{
  /* Actual size of YYARG. */
  int yycount = 0;
  int yyn = yypact[+*yyctx->yyssp];
  if (!yypact_value_is_default (yyn))
    {
      /* Start YYX at -YYN if negative to avoid negative indexes in
         YYCHECK.  In other words, skip the first -YYN actions for
         this state because they are default actions.  */
      int yyxbegin = yyn < 0 ? -yyn : 0;
      /* Stay within bounds of both yycheck and yytname.  */
      int yychecklim = YYLAST - yyn + 1;
      int yyxend = yychecklim < YYNTOKENS ? yychecklim : YYNTOKENS;
      int yyx;
      for (yyx = yyxbegin; yyx < yyxend; ++yyx)
        if (yycheck[yyx + yyn] == yyx && yyx != YYSYMBOL_YYerror
            && !yytable_value_is_error (yytable[yyx + yyn]))
          {
            if (!yyarg)
              ++yycount;
            else if (yycount == yyargn)
              return 0;
            else
              yyarg[yycount++] = YY_CAST (yysymbol_kind_t, yyx);
          }
    }
  if (yyarg && yycount == 0 && 0 < yyargn)
    yyarg[0] = YYSYMBOL_YYEMPTY;
  return yycount;
}




#ifndef yystrlen
# if defined __GLIBC__ && defined _STRING_H
#  define yystrlen(S) (YY_CAST (YYPTRDIFF_T, strlen (S)))
# else
/* Return the length of YYSTR.  */
static YYPTRDIFF_T
yystrlen (const char *yystr)
{
  YYPTRDIFF_T yylen;
  for (yylen = 0; yystr[yylen]; yylen++)
    continue;
  return yylen;
}
# endif
#endif

#ifndef yystpcpy
# if defined __GLIBC__ && defined _STRING_H && defined _GNU_SOURCE
#  define yystpcpy stpcpy
# else
/* Copy YYSRC to YYDEST, returning the address of the terminating '\0' in
   YYDEST.  */
static char *
yystpcpy (char *yydest, const char *yysrc)
{
  char *yyd = yydest;
  const char *yys = yysrc;

  while ((*yyd++ = *yys++) != '\0')
    continue;

  return yyd - 1;
}
# endif
#endif

#ifndef yytnamerr
/* Copy to YYRES the contents of YYSTR after stripping away unnecessary
   quotes and backslashes, so that it's suitable for yyerror.  The
   heuristic is that double-quoting is unnecessary unless the string
   contains an apostrophe, a comma, or backslash (other than
   backslash-backslash).  YYSTR is taken from yytname.  If YYRES is
   null, do not copy; instead, return the length of what the result
   would have been.  */
static YYPTRDIFF_T
yytnamerr (char *yyres, const char *yystr)
{
  if (*yystr == '"')
    {
      YYPTRDIFF_T yyn = 0;
      char const *yyp = yystr;
      for (;;)
        switch (*++yyp)
          {
          case '\'':
          case ',':
            goto do_not_strip_quotes;

          case '\\':
            if (*++yyp != '\\')
              goto do_not_strip_quotes;
            else
              goto append;

          append:
          default:
            if (yyres)
              yyres[yyn] = *yyp;
            yyn++;
            break;

          case '"':
            if (yyres)
              yyres[yyn] = '\0';
            return yyn;
          }
    do_not_strip_quotes: ;
    }

  if (yyres)
    return yystpcpy (yyres, yystr) - yyres;
  else
    return yystrlen (yystr);
}
#endif


static int
yy_syntax_error_arguments (const yypcontext_t *yyctx,
                           yysymbol_kind_t yyarg[], int yyargn)
{
  /* Actual size of YYARG. */
  int yycount = 0;
  /* There are many possibilities here to consider:
     - If this state is a consistent state with a default action, then
       the only way this function was invoked is if the default action
       is an error action.  In that case, don't check for expected
       tokens because there are none.
     - The only way there can be no lookahead present (in yychar) is if
       this state is a consistent state with a default action.  Thus,
       detecting the absence of a lookahead is sufficient to determine
       that there is no unexpected or expected token to report.  In that
       case, just report a simple "syntax error".
     - Don't assume there isn't a lookahead just because this state is a
       consistent state with a default action.  There might have been a
       previous inconsistent state, consistent state with a non-default
       action, or user semantic action that manipulated yychar.
     - Of course, the expected token list depends on states to have
       correct lookahead information, and it depends on the parser not
       to perform extra reductions after fetching a lookahead from the
       scanner and before detecting a syntax error.  Thus, state merging
       (from LALR or IELR) and default reductions corrupt the expected
       token list.  However, the list is correct for canonical LR with
       one exception: it will still contain any token that will not be
       accepted due to an error action in a later state.
  */
  if (yyctx->yytoken != YYSYMBOL_YYEMPTY)
    {
      int yyn;
      if (yyarg)
        yyarg[yycount] = yyctx->yytoken;
      ++yycount;
      yyn = yypcontext_expected_tokens (yyctx,
                                        yyarg ? yyarg + 1 : yyarg, yyargn - 1);
      if (yyn == YYENOMEM)
        return YYENOMEM;
      else
        yycount += yyn;
    }
  return yycount;
}

/* Copy into *YYMSG, which is of size *YYMSG_ALLOC, an error message
   about the unexpected token YYTOKEN for the state stack whose top is
   YYSSP.

   Return 0 if *YYMSG was successfully written.  Return -1 if *YYMSG is
   not large enough to hold the message.  In that case, also set
   *YYMSG_ALLOC to the required number of bytes.  Return YYENOMEM if the
   required number of bytes is too large to store.  */
static int
yysyntax_error (YYPTRDIFF_T *yymsg_alloc, char **yymsg,
                const yypcontext_t *yyctx)
{
  enum { YYARGS_MAX = 5 };
  /* Internationalized format string. */
  const char *yyformat = YY_NULLPTR;
  /* Arguments of yyformat: reported tokens (one for the "unexpected",
     one per "expected"). */
  yysymbol_kind_t yyarg[YYARGS_MAX];
  /* Cumulated lengths of YYARG.  */
  YYPTRDIFF_T yysize = 0;

  /* Actual size of YYARG. */
  int yycount = yy_syntax_error_arguments (yyctx, yyarg, YYARGS_MAX);
  if (yycount == YYENOMEM)
    return YYENOMEM;

  switch (yycount)
    {
#define YYCASE_(N, S)                       \
      case N:                               \
        yyformat = S;                       \
        break
    default: /* Avoid compiler warnings. */
      YYCASE_(0, YY_("syntax error"));
      YYCASE_(1, YY_("syntax error, unexpected %s"));
      YYCASE_(2, YY_("syntax error, unexpected %s, expecting %s"));
      YYCASE_(3, YY_("syntax error, unexpected %s, expecting %s or %s"));
      YYCASE_(4, YY_("syntax error, unexpected %s, expecting %s or %s or %s"));
      YYCASE_(5, YY_("syntax error, unexpected %s, expecting %s or %s or %s or %s"));
#undef YYCASE_
    }

  /* Compute error message size.  Don't count the "%s"s, but reserve
     room for the terminator.  */
  yysize = yystrlen (yyformat) - 2 * yycount + 1;
  {
    int yyi;
    for (yyi = 0; yyi < yycount; ++yyi)
      {
        YYPTRDIFF_T yysize1
          = yysize + yytnamerr (YY_NULLPTR, yytname[yyarg[yyi]]);
        if (yysize <= yysize1 && yysize1 <= YYSTACK_ALLOC_MAXIMUM)
          yysize = yysize1;
        else
          return YYENOMEM;
      }
  }

  if (*yymsg_alloc < yysize)
    {
      *yymsg_alloc = 2 * yysize;
      if (! (yysize <= *yymsg_alloc
             && *yymsg_alloc <= YYSTACK_ALLOC_MAXIMUM))
        *yymsg_alloc = YYSTACK_ALLOC_MAXIMUM;
      return -1;
    }

  /* Avoid sprintf, as that infringes on the user's name space.
     Don't have undefined behavior even if the translation
     produced a string with the wrong number of "%s"s.  */
  {
    char *yyp = *yymsg;
    int yyi = 0;
    while ((*yyp = *yyformat) != '\0')
      if (*yyp == '%' && yyformat[1] == 's' && yyi < yycount)
        {
          yyp += yytnamerr (yyp, yytname[yyarg[yyi++]]);
          yyformat += 2;
        }
      else
        {
          ++yyp;
          ++yyformat;
        }
  }
  return 0;
}


/*-----------------------------------------------.
| Release the memory associated to this symbol.  |
`-----------------------------------------------*/

static void
yydestruct (const char *yymsg,
            yysymbol_kind_t yykind, YYSTYPE *yyvaluep, YYLTYPE *yylocationp, yyscan_t scanner)
{
  YY_USE (yyvaluep);
  YY_USE (yylocationp);
  YY_USE (scanner);
  if (!yymsg)
    yymsg = "Deleting";
  YY_SYMBOL_PRINT (yymsg, yykind, yyvaluep, yylocationp);

  YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
  switch (yykind)
    {
    case YYSYMBOL_NAME: /* "name"  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_KEYWORD: /* "keyword"  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_TYPE_FUNCTION: /* "type function"  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_module_name: /* module_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_character_sequence: /* character_sequence  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_string_constant: /* string_constant  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_format_string: /* format_string  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_optional_format_string: /* optional_format_string  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_string_builder_body: /* string_builder_body  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_string_builder: /* string_builder  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_reader: /* expr_reader  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_keyword_or_name: /* keyword_or_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_require_module_name: /* require_module_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_expression_label: /* expression_label  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_goto: /* expression_goto  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_else: /* expression_else  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_else_one_liner: /* expression_else_one_liner  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_one_liner: /* expression_if_one_liner  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_then_else: /* expression_if_then_else  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_for_loop: /* expression_for_loop  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_unsafe: /* expression_unsafe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_while_loop: /* expression_while_loop  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_with: /* expression_with  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_with_alias: /* expression_with_alias  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_annotation_argument_value: /* annotation_argument_value  */
            { delete ((*yyvaluep).aa); }
        break;

    case YYSYMBOL_annotation_argument_value_list: /* annotation_argument_value_list  */
            { delete ((*yyvaluep).aaList); }
        break;

    case YYSYMBOL_annotation_argument_name: /* annotation_argument_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_annotation_argument: /* annotation_argument  */
            { delete ((*yyvaluep).aa); }
        break;

    case YYSYMBOL_annotation_argument_list: /* annotation_argument_list  */
            { delete ((*yyvaluep).aaList); }
        break;

    case YYSYMBOL_metadata_argument_list: /* metadata_argument_list  */
            { delete ((*yyvaluep).aaList); }
        break;

    case YYSYMBOL_annotation_declaration_name: /* annotation_declaration_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_annotation_declaration_basic: /* annotation_declaration_basic  */
            { /* gc owns AnnotationDeclaration */ }
        break;

    case YYSYMBOL_annotation_declaration: /* annotation_declaration  */
            { /* gc owns AnnotationDeclaration */ }
        break;

    case YYSYMBOL_annotation_list: /* annotation_list  */
            { delete ((*yyvaluep).faList); }
        break;

    case YYSYMBOL_optional_annotation_list: /* optional_annotation_list  */
            { delete ((*yyvaluep).faList); }
        break;

    case YYSYMBOL_optional_function_argument_list: /* optional_function_argument_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_optional_function_type: /* optional_function_type  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_function_name: /* function_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_function_declaration_header: /* function_declaration_header  */
            { ((*yyvaluep).pFuncDecl)->delRef(); }
        break;

    case YYSYMBOL_function_declaration: /* function_declaration  */
            { ((*yyvaluep).pFuncDecl)->delRef(); }
        break;

    case YYSYMBOL_expression_block: /* expression_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_call_pipe: /* expr_call_pipe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_any: /* expression_any  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expressions: /* expressions  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_keyword: /* expr_keyword  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_expr_list: /* optional_expr_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_expr_list_in_braces: /* optional_expr_list_in_braces  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_expr_map_tuple_list: /* optional_expr_map_tuple_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_type_declaration_no_options_list: /* type_declaration_no_options_list  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_expression_keyword: /* expression_keyword  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_pipe: /* expr_pipe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_name_in_namespace: /* name_in_namespace  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_expression_delete: /* expression_delete  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_new_type_declaration: /* new_type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_expr_new: /* expr_new  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_break: /* expression_break  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_continue: /* expression_continue  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_return_no_pipe: /* expression_return_no_pipe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_return: /* expression_return  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_yield_no_pipe: /* expression_yield_no_pipe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_yield: /* expression_yield  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_try_catch: /* expression_try_catch  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_tuple_expansion: /* tuple_expansion  */
            { delete ((*yyvaluep).pNameList); }
        break;

    case YYSYMBOL_tuple_expansion_variable_declaration: /* tuple_expansion_variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_expression_let: /* expression_let  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_cast: /* expr_cast  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_type_decl: /* expr_type_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_type_info: /* expr_type_info  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_list: /* expr_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_block_or_simple_block: /* block_or_simple_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_capture_entry: /* capture_entry  */
            { delete ((*yyvaluep).pCapt); }
        break;

    case YYSYMBOL_capture_list: /* capture_list  */
            { delete ((*yyvaluep).pCaptList); }
        break;

    case YYSYMBOL_optional_capture_list: /* optional_capture_list  */
            { delete ((*yyvaluep).pCaptList); }
        break;

    case YYSYMBOL_expr_block: /* expr_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_full_block: /* expr_full_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_full_block_assumed_piped: /* expr_full_block_assumed_piped  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_numeric_const: /* expr_numeric_const  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_assign: /* expr_assign  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_assign_pipe_right: /* expr_assign_pipe_right  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_assign_pipe: /* expr_assign_pipe  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_named_call: /* expr_named_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_method_call: /* expr_method_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_func_addr_name: /* func_addr_name  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_func_addr_expr: /* func_addr_expr  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_field: /* expr_field  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_call: /* expr_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr: /* expr  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_mtag: /* expr_mtag  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_field_annotation: /* optional_field_annotation  */
            { delete ((*yyvaluep).aaList); }
        break;

    case YYSYMBOL_structure_variable_declaration: /* structure_variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_struct_variable_declaration_list: /* struct_variable_declaration_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_function_argument_declaration_no_type: /* function_argument_declaration_no_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_function_argument_declaration_type: /* function_argument_declaration_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_function_argument_list: /* function_argument_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_tuple_type: /* tuple_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_tuple_type_list: /* tuple_type_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_tuple_alias_type_list: /* tuple_alias_type_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_variant_type: /* variant_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_variant_type_list: /* variant_type_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_variant_alias_type_list: /* variant_alias_type_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_variable_declaration_no_type: /* variable_declaration_no_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_variable_declaration_type: /* variable_declaration_type  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_variable_declaration: /* variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_let_variable_name_with_pos_list: /* let_variable_name_with_pos_list  */
            { delete ((*yyvaluep).pNameWithPosList); }
        break;

    case YYSYMBOL_let_variable_declaration: /* let_variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_global_variable_declaration_list: /* global_variable_declaration_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_enum_list: /* enum_list  */
            { /* gc owns Enumeration */ }
        break;

    case YYSYMBOL_enum_name: /* enum_name  */
            { /* $$->delRef(); // if enum rule returns, module already has the link */ }
        break;

    case YYSYMBOL_optional_structure_parent: /* optional_structure_parent  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_optional_struct_variable_declaration_list: /* optional_struct_variable_declaration_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_variable_name_with_pos_list: /* variable_name_with_pos_list  */
            { delete ((*yyvaluep).pNameWithPosList); }
        break;

    case YYSYMBOL_structure_type_declaration: /* structure_type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_auto_type_declaration: /* auto_type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_bitfield_bits: /* bitfield_bits  */
            { delete ((*yyvaluep).pNameList); }
        break;

    case YYSYMBOL_bitfield_alias_bits: /* bitfield_alias_bits  */
            { deleteNameExprList(((*yyvaluep).pNameExprList)); }
        break;

    case YYSYMBOL_bitfield_type_declaration: /* bitfield_type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_table_type_pair: /* table_type_pair  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_dim_list: /* dim_list  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_type_declaration_no_options: /* type_declaration_no_options  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_type_declaration: /* type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_make_decl: /* make_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_fields: /* make_struct_fields  */
            { /* gc owns MakeStruct */ }
        break;

    case YYSYMBOL_make_variant_dim: /* make_variant_dim  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_single: /* make_struct_single  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_dim: /* make_struct_dim  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_dim_list: /* make_struct_dim_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_dim_decl: /* make_struct_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_make_struct_dim_decl: /* optional_make_struct_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_block: /* optional_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_decl: /* make_struct_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_tuple: /* make_tuple  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_map_tuple: /* make_map_tuple  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_tuple_call: /* make_tuple_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_dim: /* make_dim  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_dim_decl: /* make_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_table: /* make_table  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_map_tuple_list: /* expr_map_tuple_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_table_decl: /* make_table_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_array_comprehension_where: /* array_comprehension_where  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_array_comprehension: /* array_comprehension  */
            { /* gc_node; */ }
        break;

      default:
        break;
    }
  YY_IGNORE_MAYBE_UNINITIALIZED_END
}






/*----------.
| yyparse.  |
`----------*/

int
yyparse (yyscan_t scanner)
{
/* Lookahead token kind.  */
int yychar;


/* The semantic value of the lookahead symbol.  */
/* Default value used for initialization, for pacifying older GCCs
   or non-GCC compilers.  */
YY_INITIAL_VALUE (static YYSTYPE yyval_default;)
YYSTYPE yylval YY_INITIAL_VALUE (= yyval_default);

/* Location data for the lookahead symbol.  */
static YYLTYPE yyloc_default
# if defined DAS_YYLTYPE_IS_TRIVIAL && DAS_YYLTYPE_IS_TRIVIAL
  = { 1, 1, 1, 1 }
# endif
;
YYLTYPE yylloc = yyloc_default;

    /* Number of syntax errors so far.  */
    int yynerrs = 0;

    yy_state_fast_t yystate = 0;
    /* Number of tokens to shift before error messages enabled.  */
    int yyerrstatus = 0;

    /* Refer to the stacks through separate pointers, to allow yyoverflow
       to reallocate them elsewhere.  */

    /* Their size.  */
    YYPTRDIFF_T yystacksize = YYINITDEPTH;

    /* The state stack: array, bottom, top.  */
    yy_state_t yyssa[YYINITDEPTH];
    yy_state_t *yyss = yyssa;
    yy_state_t *yyssp = yyss;

    /* The semantic value stack: array, bottom, top.  */
    YYSTYPE yyvsa[YYINITDEPTH];
    YYSTYPE *yyvs = yyvsa;
    YYSTYPE *yyvsp = yyvs;

    /* The location stack: array, bottom, top.  */
    YYLTYPE yylsa[YYINITDEPTH];
    YYLTYPE *yyls = yylsa;
    YYLTYPE *yylsp = yyls;

  int yyn;
  /* The return value of yyparse.  */
  int yyresult;
  /* Lookahead symbol kind.  */
  yysymbol_kind_t yytoken = YYSYMBOL_YYEMPTY;
  /* The variables used to return semantic value and location from the
     action routines.  */
  YYSTYPE yyval;
  YYLTYPE yyloc;

  /* The locations where the error started and ended.  */
  YYLTYPE yyerror_range[3];

  /* Buffer for error messages, and its allocated size.  */
  char yymsgbuf[128];
  char *yymsg = yymsgbuf;
  YYPTRDIFF_T yymsg_alloc = sizeof yymsgbuf;

#define YYPOPSTACK(N)   (yyvsp -= (N), yyssp -= (N), yylsp -= (N))

  /* The number of symbols on the RHS of the reduced rule.
     Keep to zero when no symbol should be popped.  */
  int yylen = 0;

  YYDPRINTF ((stderr, "Starting parse\n"));

  yychar = DAS_YYEMPTY; /* Cause a token to be read.  */

  yylsp[0] = yylloc;
  goto yysetstate;


/*------------------------------------------------------------.
| yynewstate -- push a new state, which is found in yystate.  |
`------------------------------------------------------------*/
yynewstate:
  /* In all cases, when you get here, the value and location stacks
     have just been pushed.  So pushing a state here evens the stacks.  */
  yyssp++;


/*--------------------------------------------------------------------.
| yysetstate -- set current state (the top of the stack) to yystate.  |
`--------------------------------------------------------------------*/
yysetstate:
  YYDPRINTF ((stderr, "Entering state %d\n", yystate));
  YY_ASSERT (0 <= yystate && yystate < YYNSTATES);
  YY_IGNORE_USELESS_CAST_BEGIN
  *yyssp = YY_CAST (yy_state_t, yystate);
  YY_IGNORE_USELESS_CAST_END
  YY_STACK_PRINT (yyss, yyssp);

  if (yyss + yystacksize - 1 <= yyssp)
#if !defined yyoverflow && !defined YYSTACK_RELOCATE
    YYNOMEM;
#else
    {
      /* Get the current used size of the three stacks, in elements.  */
      YYPTRDIFF_T yysize = yyssp - yyss + 1;

# if defined yyoverflow
      {
        /* Give user a chance to reallocate the stack.  Use copies of
           these so that the &'s don't force the real ones into
           memory.  */
        yy_state_t *yyss1 = yyss;
        YYSTYPE *yyvs1 = yyvs;
        YYLTYPE *yyls1 = yyls;

        /* Each stack pointer address is followed by the size of the
           data in use in that stack, in bytes.  This used to be a
           conditional around just the two extra args, but that might
           be undefined if yyoverflow is a macro.  */
        yyoverflow (YY_("memory exhausted"),
                    &yyss1, yysize * YYSIZEOF (*yyssp),
                    &yyvs1, yysize * YYSIZEOF (*yyvsp),
                    &yyls1, yysize * YYSIZEOF (*yylsp),
                    &yystacksize);
        yyss = yyss1;
        yyvs = yyvs1;
        yyls = yyls1;
      }
# else /* defined YYSTACK_RELOCATE */
      /* Extend the stack our own way.  */
      if (YYMAXDEPTH <= yystacksize)
        YYNOMEM;
      yystacksize *= 2;
      if (YYMAXDEPTH < yystacksize)
        yystacksize = YYMAXDEPTH;

      {
        yy_state_t *yyss1 = yyss;
        union yyalloc *yyptr =
          YY_CAST (union yyalloc *,
                   YYSTACK_ALLOC (YY_CAST (YYSIZE_T, YYSTACK_BYTES (yystacksize))));
        if (! yyptr)
          YYNOMEM;
        YYSTACK_RELOCATE (yyss_alloc, yyss);
        YYSTACK_RELOCATE (yyvs_alloc, yyvs);
        YYSTACK_RELOCATE (yyls_alloc, yyls);
#  undef YYSTACK_RELOCATE
        if (yyss1 != yyssa)
          YYSTACK_FREE (yyss1);
      }
# endif

      yyssp = yyss + yysize - 1;
      yyvsp = yyvs + yysize - 1;
      yylsp = yyls + yysize - 1;

      YY_IGNORE_USELESS_CAST_BEGIN
      YYDPRINTF ((stderr, "Stack size increased to %ld\n",
                  YY_CAST (long, yystacksize)));
      YY_IGNORE_USELESS_CAST_END

      if (yyss + yystacksize - 1 <= yyssp)
        YYABORT;
    }
#endif /* !defined yyoverflow && !defined YYSTACK_RELOCATE */


  if (yystate == YYFINAL)
    YYACCEPT;

  goto yybackup;


/*-----------.
| yybackup.  |
`-----------*/
yybackup:
  /* Do appropriate processing given the current state.  Read a
     lookahead token if we need one and don't already have one.  */

  /* First try to decide what to do without reference to lookahead token.  */
  yyn = yypact[yystate];
  if (yypact_value_is_default (yyn))
    goto yydefault;

  /* Not known => get a lookahead token if don't already have one.  */

  /* YYCHAR is either empty, or end-of-input, or a valid lookahead.  */
  if (yychar == DAS_YYEMPTY)
    {
      YYDPRINTF ((stderr, "Reading a token\n"));
      yychar = yylex (&yylval, &yylloc, scanner);
    }

  if (yychar <= DAS_YYEOF)
    {
      yychar = DAS_YYEOF;
      yytoken = YYSYMBOL_YYEOF;
      YYDPRINTF ((stderr, "Now at end of input.\n"));
    }
  else if (yychar == DAS_YYerror)
    {
      /* The scanner already issued an error message, process directly
         to error recovery.  But do not keep the error token as
         lookahead, it is too special and may lead us to an endless
         loop in error recovery. */
      yychar = DAS_YYUNDEF;
      yytoken = YYSYMBOL_YYerror;
      yyerror_range[1] = yylloc;
      goto yyerrlab1;
    }
  else
    {
      yytoken = YYTRANSLATE (yychar);
      YY_SYMBOL_PRINT ("Next token is", yytoken, &yylval, &yylloc);
    }

  /* If the proper action on seeing token YYTOKEN is to reduce or to
     detect an error, take that action.  */
  yyn += yytoken;
  if (yyn < 0 || YYLAST < yyn || yycheck[yyn] != yytoken)
    goto yydefault;
  yyn = yytable[yyn];
  if (yyn <= 0)
    {
      if (yytable_value_is_error (yyn))
        goto yyerrlab;
      yyn = -yyn;
      goto yyreduce;
    }

  /* Count tokens shifted since error; after three, turn off error
     status.  */
  if (yyerrstatus)
    yyerrstatus--;

  /* Shift the lookahead token.  */
  YY_SYMBOL_PRINT ("Shifting", yytoken, &yylval, &yylloc);
  yystate = yyn;
  YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
  *++yyvsp = yylval;
  YY_IGNORE_MAYBE_UNINITIALIZED_END
  *++yylsp = yylloc;

  /* Discard the shifted token.  */
  yychar = DAS_YYEMPTY;
  goto yynewstate;


/*-----------------------------------------------------------.
| yydefault -- do the default action for the current state.  |
`-----------------------------------------------------------*/
yydefault:
  yyn = yydefact[yystate];
  if (yyn == 0)
    goto yyerrlab;
  goto yyreduce;


/*-----------------------------.
| yyreduce -- do a reduction.  |
`-----------------------------*/
yyreduce:
  /* yyn is the number of a rule to reduce with.  */
  yylen = yyr2[yyn];

  /* If YYLEN is nonzero, implement the default value of the action:
     '$$ = $1'.

     Otherwise, the following line sets YYVAL to garbage.
     This behavior is undocumented and Bison
     users should not rely upon it.  Assigning to YYVAL
     unconditionally makes the parser a bit smaller, and it avoids a
     GCC warning that YYVAL may be used uninitialized.  */
  yyval = yyvsp[1-yylen];

  /* Default location. */
  YYLLOC_DEFAULT (yyloc, (yylsp - yylen), yylen);
  yyerror_range[1] = yyloc;
  YY_REDUCE_PRINT (yyn);
  switch (yyn)
    {
  case 3: /* program: program module_declaration  */
                                   {
            if ( yyextra->das_has_type_declarations ) {
                das_yyerror(scanner,"module name has to be first declaration",tokAt(scanner,(yylsp[0])), CompilationError::invalid_module);
            }
        }
    break;

  case 4: /* program: program structure_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 5: /* program: program enum_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 6: /* program: program global_let  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 7: /* program: program global_function_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 11: /* program: program alias_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 12: /* program: program variant_alias_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 13: /* program: program tuple_alias_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 14: /* program: program bitfield_alias_declaration  */
                                                { yyextra->das_has_type_declarations = true; }
    break;

  case 17: /* top_level_reader_macro: expr_reader semicolon  */
                                   {
        (void)(yyvsp[-1].pExpression); // gc_node — Expression, don't delete
    }
    break;

  case 18: /* optional_public_or_private_module: %empty  */
                        { (yyval.b) = yyextra->g_Program->policies.default_module_public; }
    break;

  case 19: /* optional_public_or_private_module: "public"  */
                        { (yyval.b) = true; }
    break;

  case 20: /* optional_public_or_private_module: "private"  */
                        { (yyval.b) = false; }
    break;

  case 21: /* module_name: '$'  */
                    { (yyval.s) = new string("$"); }
    break;

  case 22: /* module_name: "name"  */
                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 23: /* optional_not_required: %empty  */
        { (yyval.b) = false; }
    break;

  case 24: /* optional_not_required: '!' "inscope"  */
                        { (yyval.b) = true; }
    break;

  case 25: /* module_declaration: "module" module_name optional_shared optional_public_or_private_module optional_not_required  */
                                                                                                                                    {
        yyextra->g_Program->thisModuleName = *(yyvsp[-3].s);
        yyextra->g_Program->thisModule->isPublic = (yyvsp[-1].b);
        yyextra->g_Program->thisModule->isModule = true;
        yyextra->g_Program->thisModule->visibleEverywhere = (yyvsp[0].b);
        if ( yyextra->g_Program->thisModule->name.empty() ) {
            yyextra->g_Program->library.renameModule(yyextra->g_Program->thisModule.get(),*(yyvsp[-3].s));
        } else if ( yyextra->g_Program->thisModule->name != *(yyvsp[-3].s) ){
            das_yyerror(scanner,"this module already has a name " + yyextra->g_Program->thisModule->name,tokAt(scanner,(yylsp[-3])),
                CompilationError::already_declared_module_name);
        }
        if ( !yyextra->g_Program->policies.ignore_shared_modules ) {
            yyextra->g_Program->promoteToBuiltin = (yyvsp[-2].b);
        }
        delete (yyvsp[-3].s);
    }
    break;

  case 26: /* character_sequence: STRING_CHARACTER  */
                                                                                  { (yyval.s) = new string(); *(yyval.s) += (yyvsp[0].ch); }
    break;

  case 27: /* character_sequence: STRING_CHARACTER_ESC  */
                                                                                  { (yyval.s) = new string(); *(yyval.s) += "\\\\"; }
    break;

  case 28: /* character_sequence: character_sequence STRING_CHARACTER  */
                                                                                  { (yyval.s) = (yyvsp[-1].s); *(yyvsp[-1].s) += (yyvsp[0].ch); }
    break;

  case 29: /* character_sequence: character_sequence STRING_CHARACTER_ESC  */
                                                                                  { (yyval.s) = (yyvsp[-1].s); *(yyvsp[-1].s) += "\\\\"; }
    break;

  case 30: /* string_constant: "start of the string" character_sequence "end of the string"  */
                                                           { (yyval.s) = (yyvsp[-1].s); }
    break;

  case 31: /* string_constant: "start of the string" "end of the string"  */
                                                           { (yyval.s) = new string(); }
    break;

  case 32: /* format_string: %empty  */
        { (yyval.s) = new string(); }
    break;

  case 33: /* format_string: format_string STRING_CHARACTER  */
                                                 { (yyval.s) = (yyvsp[-1].s); (yyvsp[-1].s)->push_back((yyvsp[0].ch)); }
    break;

  case 34: /* optional_format_string: %empty  */
        { (yyval.s) = new string(""); }
    break;

  case 35: /* $@1: %empty  */
            { das_strfmt(scanner); }
    break;

  case 36: /* optional_format_string: ':' $@1 format_string  */
                                                        { (yyval.s) = (yyvsp[0].s); }
    break;

  case 37: /* string_builder_body: %empty  */
        {
        (yyval.pExpression) = new ExprStringBuilder();
        (yyval.pExpression)->at = LineInfo(yyextra->g_FileAccessStack.back(),
            yylloc.first_column,yylloc.first_line,yylloc.last_column,yylloc.last_line);
    }
    break;

  case 38: /* string_builder_body: string_builder_body character_sequence  */
                                                                                  {
        bool err;
        auto esconst = unescapeString(*(yyvsp[0].s),&err);
        if ( err ) das_yyerror(scanner,"invalid escape sequence",tokAt(scanner,(yylsp[-1])), CompilationError::invalid_escape);
        auto sc = new ExprConstString(tokAt(scanner,(yylsp[0])),esconst);
        delete (yyvsp[0].s);
        static_cast<ExprStringBuilder *>((yyvsp[-1].pExpression))->elements.push_back(sc);
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 39: /* string_builder_body: string_builder_body "{" expr optional_format_string "}"  */
                                                                                                                                     {
        auto se = (yyvsp[-2].pExpression);
        if ( !(yyvsp[-1].s)->empty() ) {
            auto call_fmt = new ExprCall(tokAt(scanner,(yylsp[-1])), "_::fmt");
            call_fmt->arguments.push_back(new ExprConstString(tokAt(scanner,(yylsp[-1])),":" + *(yyvsp[-1].s)));
            call_fmt->arguments.push_back(se);
            se = call_fmt;
        }
        static_cast<ExprStringBuilder *>((yyvsp[-4].pExpression))->elements.push_back(se);
        (yyval.pExpression) = (yyvsp[-4].pExpression);
        delete (yyvsp[-1].s);
    }
    break;

  case 40: /* string_builder: "start of the string" string_builder_body "end of the string"  */
                                                                   {
        auto strb = static_cast<ExprStringBuilder *>((yyvsp[-1].pExpression));
        if ( strb->elements.size()==0 ) {
            (yyval.pExpression) = new ExprConstString(tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),"");
            // gc_node — don't delete $sb
        } else if ( strb->elements.size()==1 && strb->elements[0]->rtti_isStringConstant() ) {
            auto sconst = static_cast<ExprConstString*>(strb->elements[0]);
            (yyval.pExpression) = new ExprConstString(tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),sconst->text);
            // gc_node — don't delete $sb
        } else {
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    }
    break;

  case 41: /* reader_character_sequence: STRING_CHARACTER  */
                               {
        if ( !yyextra->g_ReaderMacro->accept(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, (yyvsp[0].ch), tokAt(scanner,(yylsp[0]))) ) {
            das_yyend_reader(scanner);
        }
    }
    break;

  case 42: /* reader_character_sequence: reader_character_sequence STRING_CHARACTER  */
                                                                {
        if ( !yyextra->g_ReaderMacro->accept(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, (yyvsp[0].ch), tokAt(scanner,(yylsp[0]))) ) {
            das_yyend_reader(scanner);
        }
    }
    break;

  case 43: /* $@2: %empty  */
                                        {
        auto macros = yyextra->g_Program->getReaderMacro(*(yyvsp[0].s));
        if ( macros.size()==0 ) {
            das_yyerror(scanner,"reader macro " + *(yyvsp[0].s) + " not found",tokAt(scanner,(yylsp[0])),
                CompilationError::lookup_macro);
            if ( yychar == '~' ) {
                yyextra->g_ReaderMacro = das_unknown_reader_macro();
                yyextra->g_ReaderExpr = new ExprReader(tokAt(scanner,(yylsp[-1])),yyextra->g_ReaderMacro);
                yyclearin ;
                das_yybegin_reader(scanner);
            }
        } else if ( macros.size()>1 ) {
            string options;
            for ( auto & x : macros ) {
                options += "\t" + x->module->name + "::" + x->name + "\n";
            }
            das_yyerror(scanner,"too many options for the reader macro " + *(yyvsp[0].s) +  "\n" + options, tokAt(scanner,(yylsp[0])),
                CompilationError::ambiguous_macro);
        } else if ( yychar != '~' ) {
            das_yyerror(scanner,"expecting ~ after the reader macro", tokAt(scanner,(yylsp[0])),
                CompilationError::invalid_macro);
        } else {
            yyextra->g_ReaderMacro = macros.back();
            yyextra->g_ReaderExpr = new ExprReader(tokAt(scanner,(yylsp[-1])),yyextra->g_ReaderMacro);
            yyclearin ;
            das_yybegin_reader(scanner);
        }
    }
    break;

  case 44: /* expr_reader: '%' name_in_namespace $@2 reader_character_sequence  */
                                     {
        yyextra->g_ReaderExpr->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[0]));
        (yyval.pExpression) = yyextra->g_ReaderExpr;
        int thisLine = 0;
        FileInfo * info = nullptr;
        if ( auto seqt = yyextra->g_ReaderMacro->suffix(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, thisLine, info, tokAt(scanner,(yylsp[0]))) ) {
            das_accept_sequence(scanner,seqt,strlen(seqt),thisLine,info);
            yylloc.first_column = (yylsp[0]).first_column;
            yylloc.first_line = (yylsp[0]).first_line;
            yylloc.last_column = (yylsp[0]).last_column;
            yylloc.last_line = (yylsp[0]).last_line;
        }
        delete (yyvsp[-2].s);
        yyextra->g_ReaderMacro = nullptr;
        yyextra->g_ReaderExpr = nullptr;
    }
    break;

  case 45: /* options_declaration: "options" annotation_argument_list  */
                                                   {
        for ( auto & opt : *(yyvsp[0].aaList) ) {
            if ( opt.name=="indenting" && opt.type==Type::tInt ) {
                if (opt.iValue != 0 && opt.iValue != 2 && opt.iValue != 4 && opt.iValue != 8) { //this is error
                    yyextra->das_tab_size = yyextra->das_def_tab_size;
                } else {
                    yyextra->das_tab_size = opt.iValue ? opt.iValue : yyextra->das_def_tab_size;//0 is default
                }
                yyextra->g_FileAccessStack.back()->tabSize = yyextra->das_tab_size;
            } else if ( opt.name=="gen2_make_syntax" && opt.type==Type::tBool ) {
                yyextra->das_gen2_make_syntax = opt.bValue;
            }
        }
        for ( auto & opt : *(yyvsp[0].aaList) ) {
            if ( yyextra->g_Access->isOptionAllowed(opt.name, yyextra->g_Program->thisModule->fileName) ) {
                if ( yyextra->g_Access->isOptionBlocked(opt.name, yyextra->g_Program->thisModule->fileName) ) {
                    // blocked: ok to write, silently ignored (not applied)
                } else {
                    yyextra->g_Program->options.push_back(opt);
                }
            } else {
                das_yyerror(scanner,"option " + opt.name + " is not allowed here",
                    tokAt(scanner,(yylsp[0])), CompilationError::invalid_options);
            }
        }
        delete (yyvsp[0].aaList);
    }
    break;

  case 47: /* keyword_or_name: "name"  */
                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 48: /* keyword_or_name: "keyword"  */
                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 49: /* keyword_or_name: "type function"  */
                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 50: /* require_module_name: keyword_or_name  */
                              {
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 51: /* require_module_name: '%' require_module_name  */
                                     {
        *(yyvsp[0].s) = "%" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 52: /* require_module_name: '.' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "./" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 53: /* require_module_name: ".." '/' require_module_name  */
                                            {
        *(yyvsp[0].s) = "../" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 54: /* require_module_name: '%' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "%/" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 55: /* require_module_name: require_module_name '.' keyword_or_name  */
                                                           {
        *(yyvsp[-2].s) += ".";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 56: /* require_module_name: require_module_name '/' keyword_or_name  */
                                                           {
        *(yyvsp[-2].s) += "/";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 57: /* require_module: require_module_name is_public_module  */
                                                         {
        ast_requireModule(scanner,(yyvsp[-1].s),nullptr,(yyvsp[0].b),tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 58: /* require_module: require_module_name "as" "name" is_public_module  */
                                                                              {
        ast_requireModule(scanner,(yyvsp[-3].s),(yyvsp[-1].s),(yyvsp[0].b),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 59: /* is_public_module: %empty  */
                    { (yyval.b) = false; }
    break;

  case 60: /* is_public_module: "public"  */
                    { (yyval.b) = true; }
    break;

  case 64: /* expect_error: "integer constant"  */
                   {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[0].i))] ++;
    }
    break;

  case 65: /* expect_error: "integer constant" ':' "integer constant"  */
                                      {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[-2].i))] += (yyvsp[0].i);
    }
    break;

  case 66: /* expression_label: "label" "integer constant" ':'  */
                                          {
        (yyval.pExpression) = new ExprLabel(tokAt(scanner,(yylsp[-2])),(yyvsp[-1].i));
    }
    break;

  case 67: /* expression_goto: "goto" "label" "integer constant"  */
                                                {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yylsp[-2])),(yyvsp[0].i));
    }
    break;

  case 68: /* expression_goto: "goto" expr  */
                               {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 69: /* elif_or_static_elif: "elif"  */
                          { (yyval.b) = false; }
    break;

  case 70: /* elif_or_static_elif: "static_elif"  */
                          { (yyval.b) = true; }
    break;

  case 71: /* expression_else: %empty  */
                                                           { (yyval.pExpression) = nullptr; }
    break;

  case 72: /* expression_else: "else" expression_block  */
                                                           { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 73: /* expression_else: elif_or_static_elif expr expression_block expression_else  */
                                                                                          {
        auto eite = new ExprIfThenElse(tokAt(scanner,(yylsp[-3])),(yyvsp[-2].pExpression),
            (yyvsp[-1].pExpression),(yyvsp[0].pExpression));
        eite->isStatic = (yyvsp[-3].b);
        (yyval.pExpression) = eite;
    }
    break;

  case 74: /* semicolon: "end of line"  */
                       {}
    break;

  case 75: /* semicolon: "end of expression"  */
          {}
    break;

  case 76: /* if_or_static_if: "if"  */
                        { (yyval.b) = false; }
    break;

  case 77: /* if_or_static_if: "static_if"  */
                        { (yyval.b) = true; }
    break;

  case 78: /* expression_else_one_liner: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 79: /* $@3: %empty  */
                      { yyextra->das_need_oxford_comma = true; }
    break;

  case 80: /* expression_else_one_liner: "else" $@3 expression_if_one_liner  */
                                                                                                 {
            (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 81: /* expression_if_one_liner: expr  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 82: /* expression_if_one_liner: expression_return_no_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 83: /* expression_if_one_liner: expression_yield_no_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 84: /* expression_if_one_liner: expression_break  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 85: /* expression_if_one_liner: expression_continue  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 86: /* expression_if_then_else: if_or_static_if expr expression_block expression_else  */
                                                                                      {
        auto eite = new ExprIfThenElse(tokAt(scanner,(yylsp[-3])),(yyvsp[-2].pExpression),
            (yyvsp[-1].pExpression),(yyvsp[0].pExpression));
        eite->isStatic = (yyvsp[-3].b);
        (yyval.pExpression) = eite;
    }
    break;

  case 87: /* $@4: %empty  */
                                                     { yyextra->das_need_oxford_comma = true; }
    break;

  case 88: /* expression_if_then_else: expression_if_one_liner "if" $@4 expr expression_else_one_liner semicolon  */
                                                                                                                                                         {
        (yyval.pExpression) = new ExprIfThenElse(tokAt(scanner,(yylsp[-4])),(yyvsp[-2].pExpression),ast_wrapInBlock((yyvsp[-5].pExpression)),(yyvsp[-1].pExpression) ? ast_wrapInBlock((yyvsp[-1].pExpression)) : nullptr);
    }
    break;

  case 89: /* $@5: %empty  */
                     { yyextra->das_need_oxford_comma=false; }
    break;

  case 90: /* expression_for_loop: "for" $@5 variable_name_with_pos_list "in" expr_list expression_block  */
                                                                                                                                                 {
        (yyval.pExpression) = ast_forLoop(scanner,(yyvsp[-3].pNameWithPosList),(yyvsp[-1].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 91: /* expression_unsafe: "unsafe" expression_block  */
                                                 {
        auto pUnsafe = new ExprUnsafe(tokAt(scanner,(yylsp[-1])));
        pUnsafe->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pUnsafe;
    }
    break;

  case 92: /* expression_while_loop: "while" expr expression_block  */
                                                               {
        auto pWhile = new ExprWhile(tokAt(scanner,(yylsp[-2])));
        pWhile->cond = (yyvsp[-1].pExpression);
        pWhile->body = (yyvsp[0].pExpression);
        ((ExprBlock *)(yyvsp[0].pExpression))->inTheLoop = true;
        (yyval.pExpression) = pWhile;
    }
    break;

  case 93: /* expression_with: "with" expr expression_block  */
                                                         {
        auto pWith = new ExprWith(tokAt(scanner,(yylsp[-2])));
        pWith->with = (yyvsp[-1].pExpression);
        pWith->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pWith;
    }
    break;

  case 94: /* $@6: %empty  */
                                        { yyextra->das_need_oxford_comma=true; }
    break;

  case 95: /* expression_with_alias: "assume" "name" '=' $@6 expr  */
                                                                                               {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yylsp[-4])), *(yyvsp[-3].s), ExpressionPtr((yyvsp[0].pExpression)));
        delete (yyvsp[-3].s);
    }
    break;

  case 96: /* $@7: %empty  */
                         { yyextra->das_force_oxford_comma=true;}
    break;

  case 97: /* expression_with_alias: "typedef" $@7 "name" '=' type_declaration  */
                                                                                                         {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yylsp[-4])), *(yyvsp[-2].s), TypeDeclPtr((yyvsp[0].pTypeDecl)));
    }
    break;

  case 98: /* annotation_argument_value: string_constant  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 99: /* annotation_argument_value: "name"  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 100: /* annotation_argument_value: '@' '@' "name"  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 101: /* annotation_argument_value: "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",(yyvsp[0].i)); }
    break;

  case 102: /* annotation_argument_value: "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t((yyvsp[0].i64))); }
    break;

  case 103: /* annotation_argument_value: '-' "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(0ull - uint64_t((yyvsp[0].i64)))); }
    break;

  case 104: /* annotation_argument_value: '-' "int64 minimum magnitude (requires minus)"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(INT64_MIN)); }
    break;

  case 105: /* annotation_argument_value: "unsigned long integer constant"  */
                                     { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui64))); }
    break;

  case 106: /* annotation_argument_value: "unsigned integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 107: /* annotation_argument_value: "unsigned int8 constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 108: /* annotation_argument_value: '-' "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int32_t(0u - uint32_t((yyvsp[0].i)))); }
    break;

  case 109: /* annotation_argument_value: "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",float((yyvsp[0].fd))); }
    break;

  case 110: /* annotation_argument_value: '-' "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",-float((yyvsp[0].fd))); }
    break;

  case 111: /* annotation_argument_value: "true"  */
                                 { (yyval.aa) = new AnnotationArgument("",true); }
    break;

  case 112: /* annotation_argument_value: "false"  */
                                 { (yyval.aa) = new AnnotationArgument("",false); }
    break;

  case 113: /* annotation_argument_value_list: annotation_argument_value  */
                                       {
        (yyval.aaList) = new AnnotationArgumentList();
        (yyval.aaList)->push_back(*(yyvsp[0].aa));
        delete (yyvsp[0].aa);
    }
    break;

  case 114: /* annotation_argument_value_list: annotation_argument_value_list ',' annotation_argument_value  */
                                                                                {
            (yyval.aaList) = (yyvsp[-2].aaList);
            (yyval.aaList)->push_back(*(yyvsp[0].aa));
            delete (yyvsp[0].aa);
    }
    break;

  case 115: /* annotation_argument_name: "name"  */
                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 116: /* annotation_argument_name: "type"  */
                    { (yyval.s) = new string("type"); }
    break;

  case 117: /* annotation_argument_name: "in"  */
                    { (yyval.s) = new string("in"); }
    break;

  case 118: /* annotation_argument: annotation_argument_name '=' string_constant  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 119: /* annotation_argument: annotation_argument_name '=' "name"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 120: /* annotation_argument: annotation_argument_name '=' '@' '@' "name"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-4].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-4]))); delete (yyvsp[0].s); delete (yyvsp[-4].s); }
    break;

  case 121: /* annotation_argument: annotation_argument_name '=' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),(yyvsp[0].i),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 122: /* annotation_argument: annotation_argument_name '=' "long integer constant"  */
                                                               { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),int64_t((yyvsp[0].i64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 123: /* annotation_argument: annotation_argument_name '=' '-' "long integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(0ull - uint64_t((yyvsp[0].i64))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 124: /* annotation_argument: annotation_argument_name '=' '-' "int64 minimum magnitude (requires minus)"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(INT64_MIN),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 125: /* annotation_argument: annotation_argument_name '=' "unsigned long integer constant"  */
                                                                        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 126: /* annotation_argument: annotation_argument_name '=' "unsigned integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 127: /* annotation_argument: annotation_argument_name '=' "unsigned int8 constant"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 128: /* annotation_argument: annotation_argument_name '=' '-' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int32_t(0u - uint32_t((yyvsp[0].i))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 129: /* annotation_argument: annotation_argument_name '=' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 130: /* annotation_argument: annotation_argument_name '=' '-' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),-float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 131: /* annotation_argument: annotation_argument_name '=' "true"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),true,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 132: /* annotation_argument: annotation_argument_name '=' "false"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),false,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 133: /* annotation_argument: annotation_argument_name  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[0].s),true,tokAt(scanner,(yylsp[0]))); delete (yyvsp[0].s); }
    break;

  case 134: /* annotation_argument: annotation_argument_name '=' '(' annotation_argument_value_list ')'  */
                                                                                          {
        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-4].s),(yyvsp[-1].aaList),tokAt(scanner,(yylsp[-4]))); delete (yyvsp[-4].s); }
    }
    break;

  case 135: /* annotation_argument_list: annotation_argument  */
                                  {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[0].aa));
    }
    break;

  case 136: /* annotation_argument_list: annotation_argument_list ',' annotation_argument  */
                                                                    {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-2].aaList),(yyvsp[0].aa));
    }
    break;

  case 137: /* metadata_argument_list: '@' annotation_argument  */
                                      {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[0].aa));
    }
    break;

  case 138: /* metadata_argument_list: metadata_argument_list '@' annotation_argument  */
                                                                  {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-2].aaList),(yyvsp[0].aa));
    }
    break;

  case 139: /* metadata_argument_list: metadata_argument_list semicolon  */
                                               {
        (yyval.aaList) = (yyvsp[-1].aaList);
    }
    break;

  case 140: /* annotation_declaration_name: name_in_namespace  */
                                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 141: /* annotation_declaration_name: "require"  */
                                    { (yyval.s) = new string("require"); }
    break;

  case 142: /* annotation_declaration_name: "private"  */
                                    { (yyval.s) = new string("private"); }
    break;

  case 143: /* annotation_declaration_name: "template"  */
                                    { (yyval.s) = new string("template"); }
    break;

  case 144: /* annotation_declaration_basic: annotation_declaration_name  */
                                          {
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner,(yylsp[0]));
        if ( yyextra->g_Access->isAnnotationAllowed(*(yyvsp[0].s), yyextra->g_Program->thisModuleName) ) {
            if ( auto ann = findAnnotation(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0]))) ) {
                (yyval.fa)->annotation = ann;
            } else {
                (yyval.fa)->annotation = new Annotation(*(yyvsp[0].s));
                das2_yyerror(scanner,"annotation " + *(yyvsp[0].s) + " is not found",
                            tokAt(scanner,(yylsp[0])), CompilationError::lookup_annotation);
            }
        } else {
            das_yyerror(scanner,"annotation " + *(yyvsp[0].s) + " is not allowed here",
                        tokAt(scanner,(yylsp[0])), CompilationError::invalid_annotation);
        }
        delete (yyvsp[0].s);
    }
    break;

  case 145: /* annotation_declaration_basic: annotation_declaration_name '(' annotation_argument_list ')'  */
                                                                                 {
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner,(yylsp[-3]));
        if ( yyextra->g_Access->isAnnotationAllowed(*(yyvsp[-3].s), yyextra->g_Program->thisModuleName) ) {
            if ( auto ann = findAnnotation(scanner,*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3]))) ) {
                (yyval.fa)->annotation = ann;
            } else {
                (yyval.fa)->annotation = new Annotation(*(yyvsp[-3].s));
                das2_yyerror(scanner,"annotation " + *(yyvsp[-3].s) + " is not found",
                            tokAt(scanner,(yylsp[-3])), CompilationError::lookup_annotation);
            }
        } else {
            das_yyerror(scanner,"annotation " + *(yyvsp[-3].s) + " is not allowed here",
                        tokAt(scanner,(yylsp[-3])), CompilationError::invalid_annotation);
        }
        swap ( (yyval.fa)->arguments, *(yyvsp[-1].aaList) );
        delete (yyvsp[-1].aaList);
        delete (yyvsp[-3].s);
    }
    break;

  case 146: /* annotation_declaration: annotation_declaration_basic  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
    }
    break;

  case 147: /* annotation_declaration: '!' annotation_declaration  */
                                              {
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Not,(yyvsp[0].fa),nullptr);
    }
    break;

  case 148: /* annotation_declaration: annotation_declaration "&&" annotation_declaration  */
                                                                              {
        if ( !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::And,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 149: /* annotation_declaration: annotation_declaration "||" annotation_declaration  */
                                                                            {
        if ( !(yyvsp[-2].fa)->annotation || !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation || !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Or,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 150: /* annotation_declaration: annotation_declaration "^^" annotation_declaration  */
                                                                              {
        if ( !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Xor,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 151: /* annotation_declaration: '(' annotation_declaration ')'  */
                                            {
        (yyval.fa) = (yyvsp[-1].fa);
    }
    break;

  case 152: /* annotation_declaration: "|>" annotation_declaration  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
        (yyvsp[0].fa)->inherited = true;
    }
    break;

  case 153: /* annotation_list: annotation_declaration  */
                                    {
            (yyval.faList) = new AnnotationList();
            (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 154: /* annotation_list: annotation_list ',' annotation_declaration  */
                                                              {
        (yyval.faList) = (yyvsp[-2].faList);
        (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 155: /* optional_annotation_list: %empty  */
                                        { (yyval.faList) = nullptr; }
    break;

  case 156: /* optional_annotation_list: '[' annotation_list ']'  */
                                        { (yyval.faList) = (yyvsp[-1].faList); }
    break;

  case 157: /* optional_function_argument_list: %empty  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 158: /* optional_function_argument_list: '(' ')'  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 159: /* optional_function_argument_list: '(' function_argument_list ')'  */
                                                { (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList); }
    break;

  case 160: /* optional_function_type: %empty  */
        {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yyloc));
    }
    break;

  case 161: /* optional_function_type: ':' type_declaration  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 162: /* optional_function_type: "->" type_declaration  */
                                           {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 163: /* function_name: "name"  */
                          {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 164: /* function_name: "operator" '!'  */
                             { (yyval.s) = new string("!"); }
    break;

  case 165: /* function_name: "operator" '~'  */
                             { (yyval.s) = new string("~"); }
    break;

  case 166: /* function_name: "operator" "+="  */
                             { (yyval.s) = new string("+="); }
    break;

  case 167: /* function_name: "operator" "-="  */
                             { (yyval.s) = new string("-="); }
    break;

  case 168: /* function_name: "operator" "*="  */
                             { (yyval.s) = new string("*="); }
    break;

  case 169: /* function_name: "operator" "/="  */
                             { (yyval.s) = new string("/="); }
    break;

  case 170: /* function_name: "operator" "%="  */
                             { (yyval.s) = new string("%="); }
    break;

  case 171: /* function_name: "operator" "&="  */
                             { (yyval.s) = new string("&="); }
    break;

  case 172: /* function_name: "operator" "|="  */
                             { (yyval.s) = new string("|="); }
    break;

  case 173: /* function_name: "operator" "^="  */
                             { (yyval.s) = new string("^="); }
    break;

  case 174: /* function_name: "operator" "&&="  */
                                { (yyval.s) = new string("&&="); }
    break;

  case 175: /* function_name: "operator" "||="  */
                                { (yyval.s) = new string("||="); }
    break;

  case 176: /* function_name: "operator" "^^="  */
                                { (yyval.s) = new string("^^="); }
    break;

  case 177: /* function_name: "operator" "&&"  */
                             { (yyval.s) = new string("&&"); }
    break;

  case 178: /* function_name: "operator" "||"  */
                             { (yyval.s) = new string("||"); }
    break;

  case 179: /* function_name: "operator" "^^"  */
                             { (yyval.s) = new string("^^"); }
    break;

  case 180: /* function_name: "operator" '+'  */
                             { (yyval.s) = new string("+"); }
    break;

  case 181: /* function_name: "operator" '-'  */
                             { (yyval.s) = new string("-"); }
    break;

  case 182: /* function_name: "operator" '*'  */
                             { (yyval.s) = new string("*"); }
    break;

  case 183: /* function_name: "operator" '/'  */
                             { (yyval.s) = new string("/"); }
    break;

  case 184: /* function_name: "operator" '%'  */
                             { (yyval.s) = new string("%"); }
    break;

  case 185: /* function_name: "operator" '<'  */
                             { (yyval.s) = new string("<"); }
    break;

  case 186: /* function_name: "operator" '>'  */
                             { (yyval.s) = new string(">"); }
    break;

  case 187: /* function_name: "operator" ".."  */
                             { (yyval.s) = new string("interval"); }
    break;

  case 188: /* function_name: "operator" "=="  */
                             { (yyval.s) = new string("=="); }
    break;

  case 189: /* function_name: "operator" "!="  */
                             { (yyval.s) = new string("!="); }
    break;

  case 190: /* function_name: "operator" "<="  */
                             { (yyval.s) = new string("<="); }
    break;

  case 191: /* function_name: "operator" ">="  */
                             { (yyval.s) = new string(">="); }
    break;

  case 192: /* function_name: "operator" '&'  */
                             { (yyval.s) = new string("&"); }
    break;

  case 193: /* function_name: "operator" '|'  */
                             { (yyval.s) = new string("|"); }
    break;

  case 194: /* function_name: "operator" '^'  */
                             { (yyval.s) = new string("^"); }
    break;

  case 195: /* function_name: "++" "operator"  */
                             { (yyval.s) = new string("++"); }
    break;

  case 196: /* function_name: "--" "operator"  */
                             { (yyval.s) = new string("--"); }
    break;

  case 197: /* function_name: "operator" "++"  */
                             { (yyval.s) = new string("+++"); }
    break;

  case 198: /* function_name: "operator" "--"  */
                             { (yyval.s) = new string("---"); }
    break;

  case 199: /* function_name: "operator" "<<"  */
                             { (yyval.s) = new string("<<"); }
    break;

  case 200: /* function_name: "operator" ">>"  */
                             { (yyval.s) = new string(">>"); }
    break;

  case 201: /* function_name: "operator" "<<="  */
                             { (yyval.s) = new string("<<="); }
    break;

  case 202: /* function_name: "operator" ">>="  */
                             { (yyval.s) = new string(">>="); }
    break;

  case 203: /* function_name: "operator" "<<<"  */
                             { (yyval.s) = new string("<<<"); }
    break;

  case 204: /* function_name: "operator" ">>>"  */
                             { (yyval.s) = new string(">>>"); }
    break;

  case 205: /* function_name: "operator" "<<<="  */
                             { (yyval.s) = new string("<<<="); }
    break;

  case 206: /* function_name: "operator" ">>>="  */
                             { (yyval.s) = new string(">>>="); }
    break;

  case 207: /* function_name: "operator" '[' ']'  */
                             { (yyval.s) = new string("[]"); }
    break;

  case 208: /* function_name: "operator" '[' ']' "<-"  */
                                    { (yyval.s) = new string("[]<-"); }
    break;

  case 209: /* function_name: "operator" '[' ']' ":="  */
                                      { (yyval.s) = new string("[]:="); }
    break;

  case 210: /* function_name: "operator" '[' ']' "+="  */
                                     { (yyval.s) = new string("[]+="); }
    break;

  case 211: /* function_name: "operator" '[' ']' "-="  */
                                     { (yyval.s) = new string("[]-="); }
    break;

  case 212: /* function_name: "operator" '[' ']' "*="  */
                                     { (yyval.s) = new string("[]*="); }
    break;

  case 213: /* function_name: "operator" '[' ']' "/="  */
                                     { (yyval.s) = new string("[]/="); }
    break;

  case 214: /* function_name: "operator" '[' ']' "%="  */
                                     { (yyval.s) = new string("[]%="); }
    break;

  case 215: /* function_name: "operator" '[' ']' "&="  */
                                     { (yyval.s) = new string("[]&="); }
    break;

  case 216: /* function_name: "operator" '[' ']' "|="  */
                                     { (yyval.s) = new string("[]|="); }
    break;

  case 217: /* function_name: "operator" '[' ']' "^="  */
                                     { (yyval.s) = new string("[]^="); }
    break;

  case 218: /* function_name: "operator" '[' ']' "&&="  */
                                        { (yyval.s) = new string("[]&&="); }
    break;

  case 219: /* function_name: "operator" '[' ']' "||="  */
                                        { (yyval.s) = new string("[]||="); }
    break;

  case 220: /* function_name: "operator" '[' ']' "^^="  */
                                        { (yyval.s) = new string("[]^^="); }
    break;

  case 221: /* function_name: "operator" "?[" ']'  */
                                { (yyval.s) = new string("?[]"); }
    break;

  case 222: /* function_name: "operator" '.'  */
                             { (yyval.s) = new string("."); }
    break;

  case 223: /* function_name: "operator" "?."  */
                             { (yyval.s) = new string("?."); }
    break;

  case 224: /* function_name: "operator" '.' "name"  */
                                       { (yyval.s) = new string(".`"+*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 225: /* function_name: "operator" '.' "name" ":="  */
                                             { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`clone"); delete (yyvsp[-1].s); }
    break;

  case 226: /* function_name: "operator" '.' "name" "+="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`+="); delete (yyvsp[-1].s); }
    break;

  case 227: /* function_name: "operator" '.' "name" "-="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`-="); delete (yyvsp[-1].s); }
    break;

  case 228: /* function_name: "operator" '.' "name" "*="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`*="); delete (yyvsp[-1].s); }
    break;

  case 229: /* function_name: "operator" '.' "name" "/="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`/="); delete (yyvsp[-1].s); }
    break;

  case 230: /* function_name: "operator" '.' "name" "%="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`%="); delete (yyvsp[-1].s); }
    break;

  case 231: /* function_name: "operator" '.' "name" "&="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&="); delete (yyvsp[-1].s); }
    break;

  case 232: /* function_name: "operator" '.' "name" "|="  */
                                          { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`|="); delete (yyvsp[-1].s); }
    break;

  case 233: /* function_name: "operator" '.' "name" "^="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^="); delete (yyvsp[-1].s); }
    break;

  case 234: /* function_name: "operator" '.' "name" "&&="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&&="); delete (yyvsp[-1].s); }
    break;

  case 235: /* function_name: "operator" '.' "name" "||="  */
                                            { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`||="); delete (yyvsp[-1].s); }
    break;

  case 236: /* function_name: "operator" '.' "name" "^^="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^^="); delete (yyvsp[-1].s); }
    break;

  case 237: /* function_name: "operator" "?." "name"  */
                                       { (yyval.s) = new string("?.`"+*(yyvsp[0].s)); delete (yyvsp[0].s);}
    break;

  case 238: /* function_name: "operator" ":="  */
                                { (yyval.s) = new string("clone"); }
    break;

  case 239: /* function_name: "operator" "delete"  */
                                { (yyval.s) = new string("finalize"); }
    break;

  case 240: /* function_name: "operator" "??"  */
                           { (yyval.s) = new string("??"); }
    break;

  case 241: /* function_name: "operator" "is"  */
                            { (yyval.s) = new string("`is"); }
    break;

  case 242: /* function_name: "operator" "as"  */
                            { (yyval.s) = new string("`as"); }
    break;

  case 243: /* function_name: "operator" "is" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`is`" + *(yyvsp[0].s); }
    break;

  case 244: /* function_name: "operator" "as" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`as`" + *(yyvsp[0].s); }
    break;

  case 245: /* function_name: "operator" '?' "as"  */
                                { (yyval.s) = new string("?as"); }
    break;

  case 246: /* function_name: "operator" '?' "as" "name"  */
                                           { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "?as`" + *(yyvsp[0].s); }
    break;

  case 247: /* function_name: "bool"  */
                     { (yyval.s) = new string("bool"); }
    break;

  case 248: /* function_name: "string"  */
                     { (yyval.s) = new string("string"); }
    break;

  case 249: /* function_name: "int"  */
                     { (yyval.s) = new string("int"); }
    break;

  case 250: /* function_name: "int2"  */
                     { (yyval.s) = new string("int2"); }
    break;

  case 251: /* function_name: "int3"  */
                     { (yyval.s) = new string("int3"); }
    break;

  case 252: /* function_name: "int4"  */
                     { (yyval.s) = new string("int4"); }
    break;

  case 253: /* function_name: "uint"  */
                     { (yyval.s) = new string("uint"); }
    break;

  case 254: /* function_name: "uint2"  */
                     { (yyval.s) = new string("uint2"); }
    break;

  case 255: /* function_name: "uint3"  */
                     { (yyval.s) = new string("uint3"); }
    break;

  case 256: /* function_name: "uint4"  */
                     { (yyval.s) = new string("uint4"); }
    break;

  case 257: /* function_name: "float"  */
                     { (yyval.s) = new string("float"); }
    break;

  case 258: /* function_name: "float2"  */
                     { (yyval.s) = new string("float2"); }
    break;

  case 259: /* function_name: "float3"  */
                     { (yyval.s) = new string("float3"); }
    break;

  case 260: /* function_name: "float4"  */
                     { (yyval.s) = new string("float4"); }
    break;

  case 261: /* function_name: "range"  */
                     { (yyval.s) = new string("range"); }
    break;

  case 262: /* function_name: "urange"  */
                     { (yyval.s) = new string("urange"); }
    break;

  case 263: /* function_name: "range64"  */
                     { (yyval.s) = new string("range64"); }
    break;

  case 264: /* function_name: "urange64"  */
                     { (yyval.s) = new string("urange64"); }
    break;

  case 265: /* function_name: "int64"  */
                     { (yyval.s) = new string("int64"); }
    break;

  case 266: /* function_name: "uint64"  */
                     { (yyval.s) = new string("uint64"); }
    break;

  case 267: /* function_name: "double"  */
                     { (yyval.s) = new string("double"); }
    break;

  case 268: /* function_name: "int8"  */
                     { (yyval.s) = new string("int8"); }
    break;

  case 269: /* function_name: "uint8"  */
                     { (yyval.s) = new string("uint8"); }
    break;

  case 270: /* function_name: "int16"  */
                     { (yyval.s) = new string("int16"); }
    break;

  case 271: /* function_name: "uint16"  */
                     { (yyval.s) = new string("uint16"); }
    break;

  case 272: /* function_name: "float16"  */
                     { (yyval.s) = new string("float16"); }
    break;

  case 273: /* function_name: "half2"  */
                     { (yyval.s) = new string("half2"); }
    break;

  case 274: /* function_name: "half3"  */
                     { (yyval.s) = new string("half3"); }
    break;

  case 275: /* function_name: "half4"  */
                     { (yyval.s) = new string("half4"); }
    break;

  case 276: /* function_name: "half8"  */
                     { (yyval.s) = new string("half8"); }
    break;

  case 277: /* function_name: "short2"  */
                     { (yyval.s) = new string("short2"); }
    break;

  case 278: /* function_name: "short3"  */
                     { (yyval.s) = new string("short3"); }
    break;

  case 279: /* function_name: "short4"  */
                     { (yyval.s) = new string("short4"); }
    break;

  case 280: /* function_name: "short8"  */
                     { (yyval.s) = new string("short8"); }
    break;

  case 281: /* function_name: "ushort2"  */
                     { (yyval.s) = new string("ushort2"); }
    break;

  case 282: /* function_name: "ushort3"  */
                     { (yyval.s) = new string("ushort3"); }
    break;

  case 283: /* function_name: "ushort4"  */
                     { (yyval.s) = new string("ushort4"); }
    break;

  case 284: /* function_name: "ushort8"  */
                     { (yyval.s) = new string("ushort8"); }
    break;

  case 285: /* function_name: "byte2"  */
                     { (yyval.s) = new string("byte2"); }
    break;

  case 286: /* function_name: "byte3"  */
                     { (yyval.s) = new string("byte3"); }
    break;

  case 287: /* function_name: "byte4"  */
                     { (yyval.s) = new string("byte4"); }
    break;

  case 288: /* function_name: "byte8"  */
                     { (yyval.s) = new string("byte8"); }
    break;

  case 289: /* function_name: "byte16"  */
                     { (yyval.s) = new string("byte16"); }
    break;

  case 290: /* function_name: "ubyte2"  */
                     { (yyval.s) = new string("ubyte2"); }
    break;

  case 291: /* function_name: "ubyte3"  */
                     { (yyval.s) = new string("ubyte3"); }
    break;

  case 292: /* function_name: "ubyte4"  */
                     { (yyval.s) = new string("ubyte4"); }
    break;

  case 293: /* function_name: "ubyte8"  */
                     { (yyval.s) = new string("ubyte8"); }
    break;

  case 294: /* function_name: "ubyte16"  */
                     { (yyval.s) = new string("ubyte16"); }
    break;

  case 295: /* function_name: "vfloat8"  */
                     { (yyval.s) = new string("vfloat8"); }
    break;

  case 296: /* function_name: "vfloat16"  */
                      { (yyval.s) = new string("vfloat16"); }
    break;

  case 297: /* function_name: "vint8"  */
                   { (yyval.s) = new string("vint8"); }
    break;

  case 298: /* function_name: "vint16"  */
                    { (yyval.s) = new string("vint16"); }
    break;

  case 299: /* function_name: "vuint8"  */
                    { (yyval.s) = new string("vuint8"); }
    break;

  case 300: /* function_name: "vuint16"  */
                     { (yyval.s) = new string("vuint16"); }
    break;

  case 301: /* function_name: "byte32"  */
                    { (yyval.s) = new string("byte32"); }
    break;

  case 302: /* function_name: "byte64"  */
                    { (yyval.s) = new string("byte64"); }
    break;

  case 303: /* function_name: "ubyte32"  */
                     { (yyval.s) = new string("ubyte32"); }
    break;

  case 304: /* function_name: "ubyte64"  */
                     { (yyval.s) = new string("ubyte64"); }
    break;

  case 305: /* function_name: "short16"  */
                     { (yyval.s) = new string("short16"); }
    break;

  case 306: /* function_name: "short32"  */
                     { (yyval.s) = new string("short32"); }
    break;

  case 307: /* function_name: "ushort16"  */
                      { (yyval.s) = new string("ushort16"); }
    break;

  case 308: /* function_name: "ushort32"  */
                      { (yyval.s) = new string("ushort32"); }
    break;

  case 309: /* function_name: "half16"  */
                    { (yyval.s) = new string("half16"); }
    break;

  case 310: /* function_name: "half32"  */
                    { (yyval.s) = new string("half32"); }
    break;

  case 311: /* optional_template: %empty  */
                                        { (yyval.b) = false; }
    break;

  case 312: /* optional_template: "template"  */
                                        { (yyval.b) = true; }
    break;

  case 313: /* global_function_declaration: optional_annotation_list "def" optional_template function_declaration  */
                                                                                                              {
        (yyvsp[0].pFuncDecl)->atDecl = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
        (yyvsp[0].pFuncDecl)->isTemplate = (yyvsp[-1].b);
        assignDefaultArguments((yyvsp[0].pFuncDecl));
        runFunctionAnnotations(scanner, yyextra, (yyvsp[0].pFuncDecl), (yyvsp[-3].faList), tokAt(scanner,(yylsp[-3])));
        if ( (yyvsp[0].pFuncDecl)->isGeneric() ) {
            implAddGenericFunction(scanner,(yyvsp[0].pFuncDecl));
        } else {
            if ( !yyextra->g_Program->addFunction((yyvsp[0].pFuncDecl)) ) {
                das_yyerror(scanner,"function is already defined " +
                    (yyvsp[0].pFuncDecl)->getMangledName(),(yyvsp[0].pFuncDecl)->at,
                        CompilationError::already_declared_function);
            }
        }
        (yyvsp[0].pFuncDecl)->delRef();
    }
    break;

  case 314: /* optional_public_or_private_function: %empty  */
                        { (yyval.b) = yyextra->g_thisStructure ? !yyextra->g_thisStructure->privateStructure : yyextra->g_Program->thisModule->isPublic; }
    break;

  case 315: /* optional_public_or_private_function: "private"  */
                        { (yyval.b) = false; }
    break;

  case 316: /* optional_public_or_private_function: "public"  */
                        { (yyval.b) = true; }
    break;

  case 317: /* function_declaration_header: function_name optional_function_argument_list optional_function_type  */
                                                                                                {
        (yyval.pFuncDecl) = ast_functionDeclarationHeader(scanner,(yyvsp[-2].s),(yyvsp[-1].pVarDeclList),(yyvsp[0].pTypeDecl),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 318: /* $@8: %empty  */
                                                     {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
        }
    }
    break;

  case 319: /* function_declaration: optional_public_or_private_function $@8 function_declaration_header expression_block  */
                                                                {
        (yyvsp[-1].pFuncDecl)->body = (yyvsp[0].pExpression);
        (yyvsp[-1].pFuncDecl)->privateFunction = !(yyvsp[-3].b);
        (yyval.pFuncDecl) = (yyvsp[-1].pFuncDecl);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
        }
    }
    break;

  case 324: /* expression_block: open_block expressions close_block  */
                                                                  {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
    }
    break;

  case 325: /* expression_block: open_block expressions close_block "finally" open_block expressions close_block  */
                                                                                                                        {
        auto pB = (ExprBlock *) (yyvsp[-5].pExpression);
        auto pF = (ExprBlock *) (yyvsp[-1].pExpression);
        swap ( pB->finalList, pF->list );
        (yyval.pExpression) = (yyvsp[-5].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-6]),(yylsp[0]));
        // gc_node — don't delete Expression
    }
    break;

  case 326: /* expr_call_pipe: expr expr_full_block_assumed_piped  */
                                                      {
        if ( (yyvsp[-1].pExpression)->rtti_isCallLikeExpr() ) {
            ((ExprLooksLikeCall *)(yyvsp[-1].pExpression))->arguments.push_back((yyvsp[0].pExpression));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else {
            (yyval.pExpression) = (yyvsp[-1].pExpression);
            // gc_node — don't delete Expression
        }
    }
    break;

  case 327: /* expr_call_pipe: expression_keyword expr_full_block_assumed_piped  */
                                                                    {
        if ( (yyvsp[-1].pExpression)->rtti_isCallLikeExpr() ) {
            ((ExprLooksLikeCall *)(yyvsp[-1].pExpression))->arguments.push_back((yyvsp[0].pExpression));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else {
            (yyval.pExpression) = (yyvsp[-1].pExpression);
            // gc_node — don't delete Expression
        }
    }
    break;

  case 328: /* expr_call_pipe: "generator" '<' type_declaration_no_options '>' optional_capture_list expr_full_block_assumed_piped  */
                                                                                                                                             {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-3].pTypeDecl),(yyvsp[-1].pCaptList),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 329: /* expression_any: semicolon  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 330: /* expression_any: expr_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 331: /* expression_any: expr_keyword  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 332: /* expression_any: expr_assign_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 333: /* expression_any: expr_assign semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 334: /* expression_any: expression_delete semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 335: /* expression_any: expression_let  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 336: /* expression_any: expression_while_loop  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 337: /* expression_any: expression_unsafe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 338: /* expression_any: expression_with  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 339: /* expression_any: expression_with_alias  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 340: /* expression_any: expression_for_loop  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 341: /* expression_any: expression_break semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 342: /* expression_any: expression_continue semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 343: /* expression_any: expression_return  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 344: /* expression_any: expression_yield  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 345: /* expression_any: expression_if_then_else  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 346: /* expression_any: expression_try_catch  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 347: /* expression_any: expression_label semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 348: /* expression_any: expression_goto semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 349: /* expression_any: "pass" semicolon  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 350: /* expressions: %empty  */
        {
        (yyval.pExpression) = new ExprBlock();
        (yyval.pExpression)->at = LineInfo(yyextra->g_FileAccessStack.back(),
            yylloc.first_column,yylloc.first_line,yylloc.last_column,yylloc.last_line);
    }
    break;

  case 351: /* expressions: expressions expression_any  */
                                                        {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        if ( (yyvsp[0].pExpression) ) {
            static_cast<ExprBlock*>((yyvsp[-1].pExpression))->list.push_back((yyvsp[0].pExpression));
        }
    }
    break;

  case 352: /* expressions: expressions error  */
                                 {
        (void)(yyvsp[-1].pExpression); /* gc_node — don't delete Expression */ (yyval.pExpression) = nullptr; YYABORT;
    }
    break;

  case 353: /* expr_keyword: "keyword" expr expression_block  */
                                                           {
        auto pCall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s));
        pCall->arguments.push_back((yyvsp[-1].pExpression));
        auto resT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        auto blk = ast_makeBlock(scanner,0,nullptr,nullptr,nullptr,resT,(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),LineInfo());
        pCall->arguments.push_back(blk);
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pCall;
    }
    break;

  case 354: /* optional_expr_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 355: /* optional_expr_list: expr_list optional_comma  */
                                            { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 356: /* optional_expr_list_in_braces: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 357: /* optional_expr_list_in_braces: '(' optional_expr_list optional_comma ')'  */
                                                             { (yyval.pExpression) = (yyvsp[-2].pExpression); }
    break;

  case 358: /* optional_expr_map_tuple_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 359: /* optional_expr_map_tuple_list: expr_map_tuple_list optional_comma  */
                                                      { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 360: /* type_declaration_no_options_list: type_declaration  */
                               {
        (yyval.pTypeDeclList) = new vector<Expression *>();
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 361: /* type_declaration_no_options_list: type_declaration_no_options_list c_or_s type_declaration  */
                                                                              {
        (yyval.pTypeDeclList) = (yyvsp[-2].pTypeDeclList);
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 362: /* $@9: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 363: /* $@10: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 364: /* expression_keyword: "keyword" '<' $@9 type_declaration_no_options_list '>' $@10 expr  */
                                                                                                                                                                                         {
        auto pCall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),*(yyvsp[-6].s));
        pCall->arguments = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        delete (yyvsp[-6].s);
        (yyval.pExpression) = pCall;
    }
    break;

  case 365: /* $@11: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 366: /* $@12: %empty  */
                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 367: /* expression_keyword: "type function" '<' $@11 type_declaration_no_options_list '>' $@12 optional_expr_list_in_braces  */
                                                                                                                                                                                                                       {
        auto pCall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),*(yyvsp[-6].s));
        pCall->arguments = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        delete (yyvsp[-6].s);
        (yyval.pExpression) = pCall;
    }
    break;

  case 368: /* expr_pipe: expr_assign " <|" expr_block  */
                                                        {
        Expression * pipeCall = (yyvsp[-2].pExpression)->tail();
        if ( pipeCall->rtti_isCallLikeExpr() ) {
            auto pCall = (ExprLooksLikeCall *) pipeCall;
            pCall->arguments.push_back((yyvsp[0].pExpression));
            (yyval.pExpression) = (yyvsp[-2].pExpression);
        } else if ( pipeCall->rtti_isVar() ) {
            // a += b <| c
            auto pVar = (ExprVar *) pipeCall;
            auto pCall = yyextra->g_Program->makeCall(pVar->at,pVar->name);
            pCall->arguments.push_back((yyvsp[0].pExpression));
            if ( !(yyvsp[-2].pExpression)->swap_tail(pVar,pCall) ) {
                delete pVar;
                (yyval.pExpression) = pCall;
            } else {
                (yyval.pExpression) = (yyvsp[-2].pExpression);
            }
        } else if ( pipeCall->rtti_isMakeStruct() ) {
            auto pMS = (ExprMakeStruct *) pipeCall;
            if ( pMS->block ) {
                das_yyerror(scanner,"can't pipe into [[ make structure ]]. it already has where closure",
                    tokAt(scanner,(yylsp[-1])),CompilationError::cant_expression);
                delete (yyvsp[0].pExpression);
            } else {
                pMS->block = (yyvsp[0].pExpression);
            }
            (yyval.pExpression) = (yyvsp[-2].pExpression);
        } else {
            das_yyerror(scanner,"can only pipe into function call or [[ make structure ]]",
                tokAt(scanner,(yylsp[-1])),CompilationError::cant_expression);
            delete (yyvsp[0].pExpression);
            (yyval.pExpression) = (yyvsp[-2].pExpression);
        }
    }
    break;

  case 369: /* expr_pipe: "@ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 370: /* expr_pipe: "@@ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 371: /* expr_pipe: "$ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 372: /* expr_pipe: expr_call_pipe  */
                             {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 373: /* name_in_namespace: "name"  */
                                               { (yyval.s) = (yyvsp[0].s); }
    break;

  case 374: /* name_in_namespace: "name" "::" "name"  */
                                               {
            auto ita = yyextra->das_module_alias.find(*(yyvsp[-2].s));
            if ( ita == yyextra->das_module_alias.end() ) {
                *(yyvsp[-2].s) += "::";
            } else {
                *(yyvsp[-2].s) = ita->second + "::";
            }
            *(yyvsp[-2].s) += *(yyvsp[0].s);
            delete (yyvsp[0].s);
            (yyval.s) = (yyvsp[-2].s);
        }
    break;

  case 375: /* name_in_namespace: "::" "name"  */
                                               { *(yyvsp[0].s) = "::" + *(yyvsp[0].s); (yyval.s) = (yyvsp[0].s); }
    break;

  case 376: /* expression_delete: "delete" expr  */
                                      {
        (yyval.pExpression) = new ExprDelete(tokAt(scanner,(yylsp[-1])), (yyvsp[0].pExpression));
    }
    break;

  case 377: /* expression_delete: "delete" "explicit" expr  */
                                                   {
        auto delExpr = new ExprDelete(tokAt(scanner,(yylsp[-2])), (yyvsp[0].pExpression));
        delExpr->native = true;
        (yyval.pExpression) = delExpr;
    }
    break;

  case 378: /* $@13: %empty  */
           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 379: /* $@14: %empty  */
                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 380: /* new_type_declaration: '<' $@13 type_declaration '>' $@14  */
                                                                                                                                                {
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 381: /* new_type_declaration: structure_type_declaration  */
                                               {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 382: /* expr_new: "new" new_type_declaration  */
                                                       {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pTypeDecl),false);
    }
    break;

  case 383: /* expr_new: "new" new_type_declaration '(' use_initializer ')'  */
                                                                                     {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yylsp[-4])),(yyvsp[-3].pTypeDecl),true);
        ((ExprNew *)(yyval.pExpression))->initializer = (yyvsp[-1].b);
    }
    break;

  case 384: /* expr_new: "new" new_type_declaration '(' expr_list ')'  */
                                                                                    {
        auto pNew = new ExprNew(tokAt(scanner,(yylsp[-4])),(yyvsp[-3].pTypeDecl),true);
        (yyval.pExpression) = parseFunctionArguments(pNew,(yyvsp[-1].pExpression));
    }
    break;

  case 385: /* expr_new: "new" new_type_declaration '(' make_struct_single ')'  */
                                                                                      {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-3]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-4])),(yyvsp[-1].pExpression));
    }
    break;

  case 386: /* expr_new: "new" new_type_declaration '(' "uninitialized" make_struct_single ')'  */
                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-4]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-4].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-5])),(yyvsp[-1].pExpression));
    }
    break;

  case 387: /* expr_new: "new" make_decl  */
                                    {
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 388: /* expression_break: "break"  */
                       { (yyval.pExpression) = new ExprBreak(tokAt(scanner,(yylsp[0]))); }
    break;

  case 389: /* expression_continue: "continue"  */
                          { (yyval.pExpression) = new ExprContinue(tokAt(scanner,(yylsp[0]))); }
    break;

  case 390: /* expression_return_no_pipe: "return"  */
                        {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[0])),nullptr);
    }
    break;

  case 391: /* expression_return_no_pipe: "return" expr_list  */
                                           {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[-1])),sequenceToTuple((yyvsp[0].pExpression)));
    }
    break;

  case 392: /* expression_return_no_pipe: "return" "<-" expr_list  */
                                                  {
        auto pRet = new ExprReturn(tokAt(scanner,(yylsp[-2])),sequenceToTuple((yyvsp[0].pExpression)));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 393: /* expression_return: expression_return_no_pipe semicolon  */
                                                    {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 394: /* expression_return: "return" expr_pipe  */
                                           {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 395: /* expression_return: "return" "<-" expr_pipe  */
                                                  {
        auto pRet = new ExprReturn(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 396: /* expression_yield_no_pipe: "yield" expr  */
                                     {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 397: /* expression_yield_no_pipe: "yield" "<-" expr  */
                                            {
        auto pRet = new ExprYield(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 398: /* expression_yield: expression_yield_no_pipe semicolon  */
                                                   {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 399: /* expression_yield: "yield" expr_pipe  */
                                          {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 400: /* expression_yield: "yield" "<-" expr_pipe  */
                                                 {
        auto pRet = new ExprYield(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 401: /* expression_try_catch: "try" expression_block "recover" expression_block  */
                                                                                       {
        (yyval.pExpression) = new ExprTryCatch(tokAt(scanner,(yylsp[-3])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 402: /* kwd_let_var_or_nothing: "let"  */
                 { (yyval.b) = true; }
    break;

  case 403: /* kwd_let_var_or_nothing: "var"  */
                 { (yyval.b) = false; }
    break;

  case 404: /* kwd_let_var_or_nothing: %empty  */
                    { (yyval.b) = true; }
    break;

  case 405: /* kwd_let: "let"  */
                 { (yyval.b) = true; }
    break;

  case 406: /* kwd_let: "var"  */
                 { (yyval.b) = false; }
    break;

  case 407: /* optional_in_scope: "inscope"  */
                    { (yyval.b) = true; }
    break;

  case 408: /* optional_in_scope: %empty  */
                     { (yyval.b) = false; }
    break;

  case 409: /* tuple_expansion: "name"  */
                    {
        (yyval.pNameList) = new vector<string>();
        (yyval.pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 410: /* tuple_expansion: tuple_expansion ',' "name"  */
                                             {
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
        (yyval.pNameList) = (yyvsp[-2].pNameList);
    }
    break;

  case 411: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-7].pNameList),tokAt(scanner,(yylsp[-7])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 412: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                                   {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 413: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 414: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                           {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 415: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-6])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 416: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                           {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-5])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 417: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                        {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-5])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 418: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                   {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameList),tokAt(scanner,(yylsp[-4])),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 419: /* expression_let: kwd_let optional_in_scope let_variable_declaration  */
                                                                 {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 420: /* expression_let: kwd_let optional_in_scope tuple_expansion_variable_declaration  */
                                                                             {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 421: /* $@15: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 422: /* $@16: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 423: /* expr_cast: "cast" '<' $@15 type_declaration_no_options '>' $@16 expr  */
                                                                                                                                                                                    {
        (yyval.pExpression) = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
    }
    break;

  case 424: /* $@17: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 425: /* $@18: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 426: /* expr_cast: "upcast" '<' $@17 type_declaration_no_options '>' $@18 expr  */
                                                                                                                                                                                      {
        auto pCast = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
        pCast->upcast = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 427: /* $@19: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 428: /* $@20: %empty  */
                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 429: /* expr_cast: "reinterpret" '<' $@19 type_declaration_no_options '>' $@20 expr  */
                                                                                                                                                                                           {
        auto pCast = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
        pCast->reinterpret = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 430: /* $@21: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 431: /* $@22: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 432: /* expr_type_decl: "type" '<' $@21 type_declaration '>' $@22  */
                                                                                                                                                          {
        (yyval.pExpression) = new ExprTypeDecl(tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 433: /* expr_type_info: "typeinfo" '(' name_in_namespace expr ')'  */
                                                                         {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-4])),*(yyvsp[-2].s),ptd->typeexpr);
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-4])),*(yyvsp[-2].s),(yyvsp[-1].pExpression));
            }
            delete (yyvsp[-2].s);
    }
    break;

  case 434: /* expr_type_info: "typeinfo" '(' name_in_namespace '<' "name" '>' expr ')'  */
                                                                                                {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-7])),*(yyvsp[-5].s),ptd->typeexpr,*(yyvsp[-3].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-7])),*(yyvsp[-5].s),(yyvsp[-1].pExpression),*(yyvsp[-3].s));
            }
            delete (yyvsp[-5].s);
            delete (yyvsp[-3].s);
    }
    break;

  case 435: /* expr_type_info: "typeinfo" '(' name_in_namespace '<' "name" c_or_s "name" '>' expr ')'  */
                                                                                                                        {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-9])),*(yyvsp[-7].s),ptd->typeexpr,*(yyvsp[-5].s),*(yyvsp[-3].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-9])),*(yyvsp[-7].s),(yyvsp[-1].pExpression),*(yyvsp[-5].s),*(yyvsp[-3].s));
            }
            delete (yyvsp[-7].s);
            delete (yyvsp[-5].s);
            delete (yyvsp[-3].s);
    }
    break;

  case 436: /* expr_type_info: "typeinfo" name_in_namespace '(' expr ')'  */
                                                                          {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-4])),*(yyvsp[-3].s),ptd->typeexpr);
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-4])),*(yyvsp[-3].s),(yyvsp[-1].pExpression));
            }
            delete (yyvsp[-3].s);
    }
    break;

  case 437: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" '>' '(' expr ')'  */
                                                                                                {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-7])),*(yyvsp[-6].s),ptd->typeexpr,*(yyvsp[-4].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-7])),*(yyvsp[-6].s),(yyvsp[-1].pExpression),*(yyvsp[-4].s));
            }
            delete (yyvsp[-6].s);
            delete (yyvsp[-4].s);
    }
    break;

  case 438: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" "end of expression" "name" '>' '(' expr ')'  */
                                                                                                                     {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-9])),*(yyvsp[-8].s),ptd->typeexpr,*(yyvsp[-6].s),*(yyvsp[-4].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yylsp[-9])),*(yyvsp[-8].s),(yyvsp[-1].pExpression),*(yyvsp[-6].s),*(yyvsp[-4].s));
            }
            delete (yyvsp[-8].s);
            delete (yyvsp[-6].s);
            delete (yyvsp[-4].s);
    }
    break;

  case 439: /* expr_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 440: /* expr_list: expr_list ',' expr  */
                                            {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yylsp[-2])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 441: /* block_or_simple_block: expression_block  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 442: /* block_or_simple_block: "=>" expr  */
                                        {
            auto retE = new ExprReturn(tokAt(scanner,(yylsp[-1])), (yyvsp[0].pExpression));
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yylsp[-1]));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 443: /* block_or_simple_block: "=>" "<-" expr  */
                                               {
            auto retE = new ExprReturn(tokAt(scanner,(yylsp[-2])), (yyvsp[0].pExpression));
            retE->moveSemantics = true;
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yylsp[-2]));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 444: /* block_or_lambda: '$'  */
                { (yyval.i) = 0;   /* block */  }
    break;

  case 445: /* block_or_lambda: '@'  */
                { (yyval.i) = 1;   /* lambda */ }
    break;

  case 446: /* block_or_lambda: '@' '@'  */
                { (yyval.i) = 2;   /* local function */ }
    break;

  case 447: /* capture_entry: '&' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_reference); delete (yyvsp[0].s); }
    break;

  case 448: /* capture_entry: '=' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_copy); delete (yyvsp[0].s); }
    break;

  case 449: /* capture_entry: "<-" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_move); delete (yyvsp[0].s); }
    break;

  case 450: /* capture_entry: ":=" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_clone); delete (yyvsp[0].s); }
    break;

  case 451: /* capture_entry: "name" '(' "name" ')'  */
                                    { (yyval.pCapt) = ast_makeCaptureEntry(scanner,tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s),*(yyvsp[-1].s)); delete (yyvsp[-3].s); delete (yyvsp[-1].s); }
    break;

  case 452: /* capture_list: capture_entry  */
                         {
        (yyval.pCaptList) = new vector<CaptureEntry>();
        (yyval.pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
    }
    break;

  case 453: /* capture_list: capture_list ',' capture_entry  */
                                               {
        (yyvsp[-2].pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
        (yyval.pCaptList) = (yyvsp[-2].pCaptList);
    }
    break;

  case 454: /* optional_capture_list: %empty  */
        { (yyval.pCaptList) = nullptr; }
    break;

  case 455: /* optional_capture_list: "[[" capture_list ']' ']'  */
                                         { (yyval.pCaptList) = (yyvsp[-2].pCaptList); }
    break;

  case 456: /* optional_capture_list: "capture" '(' capture_list ')'  */
                                             { (yyval.pCaptList) = (yyvsp[-1].pCaptList); }
    break;

  case 457: /* expr_block: expression_block  */
                                            {
        ExprBlock * closure = (ExprBlock *) (yyvsp[0].pExpression);
        (yyval.pExpression) = new ExprMakeBlock(tokAt(scanner,(yylsp[0])),(yyvsp[0].pExpression));
        closure->returnType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
    }
    break;

  case 458: /* expr_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type block_or_simple_block  */
                                                                                            {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-5].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 459: /* expr_full_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type block_or_simple_block  */
                                                                                            {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-5].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 460: /* $@23: %empty  */
                             {  yyextra->das_need_oxford_comma = false; }
    break;

  case 461: /* expr_full_block_assumed_piped: block_or_lambda $@23 optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type expression_block  */
                                                                                       {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 462: /* expr_numeric_const: "integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt>(tokAt(scanner,(yylsp[0])),(int32_t)(yyvsp[0].i)); }
    break;

  case 463: /* expr_numeric_const: "unsigned integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt>(tokAt(scanner,(yylsp[0])),(uint32_t)(yyvsp[0].ui)); }
    break;

  case 464: /* expr_numeric_const: "long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),(int64_t)(yyvsp[0].i64)); }
    break;

  case 465: /* expr_numeric_const: '-' "int64 minimum magnitude (requires minus)"  */
                                             { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),int64_t(INT64_MIN)); }
    break;

  case 466: /* expr_numeric_const: "unsigned long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt64>(tokAt(scanner,(yylsp[0])),(uint64_t)(yyvsp[0].ui64)); }
    break;

  case 467: /* expr_numeric_const: "unsigned int8 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt8>(tokAt(scanner,(yylsp[0])),(uint8_t)(yyvsp[0].ui)); }
    break;

  case 468: /* expr_numeric_const: "floating point constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 469: /* expr_numeric_const: "float16 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat16>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 470: /* expr_numeric_const: "double constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstDouble>(tokAt(scanner,(yylsp[0])),(double)(yyvsp[0].d)); }
    break;

  case 471: /* expr_assign: expr  */
                                             { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 472: /* expr_assign: expr '=' expr  */
                                             { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 473: /* expr_assign: expr "<-" expr  */
                                             { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 474: /* expr_assign: expr ":=" expr  */
                                             { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 475: /* expr_assign: expr "&=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 476: /* expr_assign: expr "|=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 477: /* expr_assign: expr "^=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 478: /* expr_assign: expr "&&=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 479: /* expr_assign: expr "||=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 480: /* expr_assign: expr "^^=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 481: /* expr_assign: expr "+=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 482: /* expr_assign: expr "-=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 483: /* expr_assign: expr "*=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 484: /* expr_assign: expr "/=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 485: /* expr_assign: expr "%=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 486: /* expr_assign: expr "<<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 487: /* expr_assign: expr ">>=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 488: /* expr_assign: expr "<<<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 489: /* expr_assign: expr ">>>=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 490: /* expr_assign_pipe_right: "@ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 491: /* expr_assign_pipe_right: "@@ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 492: /* expr_assign_pipe_right: "$ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 493: /* expr_assign_pipe_right: expr_call_pipe  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 494: /* expr_assign_pipe: expr '=' expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 495: /* expr_assign_pipe: expr "<-" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 496: /* expr_assign_pipe: expr "&=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 497: /* expr_assign_pipe: expr "|=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 498: /* expr_assign_pipe: expr "^=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 499: /* expr_assign_pipe: expr "&&=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 500: /* expr_assign_pipe: expr "||=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 501: /* expr_assign_pipe: expr "^^=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 502: /* expr_assign_pipe: expr "+=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 503: /* expr_assign_pipe: expr "-=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 504: /* expr_assign_pipe: expr "*=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 505: /* expr_assign_pipe: expr "/=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 506: /* expr_assign_pipe: expr "%=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 507: /* expr_assign_pipe: expr "<<=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 508: /* expr_assign_pipe: expr ">>=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 509: /* expr_assign_pipe: expr "<<<=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 510: /* expr_assign_pipe: expr ">>>=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 511: /* expr_named_call: name_in_namespace '(' '[' make_struct_fields ']' ')'  */
                                                                         {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-5])),*(yyvsp[-5].s));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 512: /* expr_named_call: name_in_namespace '(' expr_list ',' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-7])),*(yyvsp[-7].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-5].pExpression));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-7].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 513: /* expr_method_call: expr "->" "name" '(' ')'  */
                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 514: /* expr_method_call: expr "->" "name" '(' expr_list ')'  */
                                                                              {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 515: /* func_addr_name: name_in_namespace  */
                                    {
        (yyval.pExpression) = new ExprAddr(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 516: /* func_addr_name: "$i" '(' expr ')'  */
                                          {
        auto expr = new ExprAddr(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression), expr, "i");
    }
    break;

  case 517: /* func_addr_expr: '@' '@' func_addr_name  */
                                          {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 518: /* $@24: %empty  */
                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 519: /* $@25: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 520: /* func_addr_expr: '@' '@' '<' $@24 type_declaration_no_options '>' $@25 func_addr_name  */
                                                                                                                                                                                           {
        auto expr = (ExprAddr *) ((yyvsp[0].pExpression)->rtti_isAddr() ? (yyvsp[0].pExpression) : (((ExprTag *) (yyvsp[0].pExpression))->value));
        expr->funcType = (yyvsp[-3].pTypeDecl);
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 521: /* $@26: %empty  */
                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 522: /* $@27: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 523: /* func_addr_expr: '@' '@' '<' $@26 optional_function_argument_list optional_function_type '>' $@27 func_addr_name  */
                                                                                                                                                                                                                         {
        auto expr = (ExprAddr *) ((yyvsp[0].pExpression)->rtti_isAddr() ? (yyvsp[0].pExpression) : (((ExprTag *) (yyvsp[0].pExpression))->value));
        expr->funcType = new TypeDecl(Type::tFunction, expr->at);
        expr->funcType->firstType = (yyvsp[-3].pTypeDecl);
        if ( (yyvsp[-4].pVarDeclList) ) {
            varDeclToTypeDecl(scanner, expr->funcType, (yyvsp[-4].pVarDeclList));
            deleteVariableDeclarationList((yyvsp[-4].pVarDeclList));
        }
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 524: /* expr_field: expr '.' "name"  */
                                              {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 525: /* expr_field: expr '.' '.' "name"  */
                                                  {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 526: /* expr_field: expr '.' "name" '(' ')'  */
                                                      {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 527: /* expr_field: expr '.' "name" '(' expr_list ')'  */
                                                                           {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 528: /* expr_field: expr '.' "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                       {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-5])),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 529: /* expr_field: expr '.' basic_type_declaration '(' ')'  */
                                                                        {
        auto method_name = das_to_string((yyvsp[-2].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 530: /* expr_field: expr '.' basic_type_declaration '(' expr_list ')'  */
                                                                                             {
        auto method_name = das_to_string((yyvsp[-3].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 531: /* $@28: %empty  */
                               { yyextra->das_suppress_errors=true; }
    break;

  case 532: /* $@29: %empty  */
                                                                            { yyextra->das_suppress_errors=false; }
    break;

  case 533: /* expr_field: expr '.' $@28 error $@29  */
                                                                                                                    {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-4].pExpression), "");
        yyerrok;
    }
    break;

  case 534: /* expr_call: name_in_namespace '(' ')'  */
                                               {
            (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])),*(yyvsp[-2].s));
            delete (yyvsp[-2].s);
    }
    break;

  case 535: /* expr_call: name_in_namespace '(' "uninitialized" ')'  */
                                                          {
            auto dd = new ExprMakeStruct(tokAt(scanner,(yylsp[-3])));
            dd->at = tokAt(scanner,(yylsp[-3]));
            dd->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            dd->useInitializer = false;
            dd->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = dd;
    }
    break;

  case 536: /* expr_call: name_in_namespace '(' make_struct_single ')'  */
                                                               {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-3]));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 537: /* expr_call: name_in_namespace '(' "uninitialized" make_struct_single ')'  */
                                                                                 {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-4]));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-4])),*(yyvsp[-4].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-4].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 538: /* expr_call: name_in_namespace '(' expr_list ')'  */
                                                                    {
            (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])),*(yyvsp[-3].s)),(yyvsp[-1].pExpression));
            delete (yyvsp[-3].s);
    }
    break;

  case 539: /* expr_call: basic_type_declaration '(' ')'  */
                                                    {
        (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-2].type)));
    }
    break;

  case 540: /* expr_call: basic_type_declaration '(' expr_list ')'  */
                                                                         {
        (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-3].type))),(yyvsp[-1].pExpression));
    }
    break;

  case 541: /* expr: "null"  */
                                              { (yyval.pExpression) = new ExprConstPtr(tokAt(scanner,(yylsp[0])),nullptr); }
    break;

  case 542: /* expr: name_in_namespace  */
                                              { (yyval.pExpression) = new ExprVar(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 543: /* expr: expr_numeric_const  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 544: /* expr: expr_reader  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 545: /* expr: string_builder  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 546: /* expr: make_decl  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 547: /* expr: "true"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),true); }
    break;

  case 548: /* expr: "false"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),false); }
    break;

  case 549: /* expr: expr_field  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 550: /* expr: expr_mtag  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 551: /* expr: '!' expr  */
                                              { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"!",(yyvsp[0].pExpression)); }
    break;

  case 552: /* expr: '~' expr  */
                                              { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"~",(yyvsp[0].pExpression)); }
    break;

  case 553: /* expr: '+' expr  */
                                                  { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"+",(yyvsp[0].pExpression)); }
    break;

  case 554: /* expr: '-' expr  */
                                                  { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"-",(yyvsp[0].pExpression)); }
    break;

  case 555: /* expr: expr "<<" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 556: /* expr: expr ">>" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 557: /* expr: expr "<<<" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 558: /* expr: expr ">>>" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 559: /* expr: expr '+' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 560: /* expr: expr '-' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 561: /* expr: expr '*' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 562: /* expr: expr '/' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 563: /* expr: expr '%' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 564: /* expr: expr '<' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 565: /* expr: expr '>' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 566: /* expr: expr "==" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"==", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 567: /* expr: expr "!=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"!=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 568: /* expr: expr "<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 569: /* expr: expr ">=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 570: /* expr: expr '&' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 571: /* expr: expr '|' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 572: /* expr: expr '^' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 573: /* expr: expr "&&" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 574: /* expr: expr "||" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 575: /* expr: expr "^^" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 576: /* expr: expr ".." expr  */
                                             {
        auto itv = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-1])),"interval");
        itv->arguments.push_back((yyvsp[-2].pExpression));
        itv->arguments.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = itv;
    }
    break;

  case 577: /* expr: "++" expr  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"++", (yyvsp[0].pExpression)); }
    break;

  case 578: /* expr: "--" expr  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"--", (yyvsp[0].pExpression)); }
    break;

  case 579: /* expr: expr "++"  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[0])),"+++", (yyvsp[-1].pExpression)); }
    break;

  case 580: /* expr: expr "--"  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[0])),"---", (yyvsp[-1].pExpression)); }
    break;

  case 581: /* expr: '(' expr_list optional_comma ')'  */
                                                         {
            if ( (yyvsp[-2].pExpression)->rtti_isSequence() ) {
                auto mkt = new ExprMakeTuple(tokAt(scanner,(yylsp[-2])));
                mkt->values = sequenceToList((yyvsp[-2].pExpression));
                mkt->shorthandRecordNames = ast_tupleCollectShorthandNames(mkt->values);
                (yyval.pExpression) = mkt;
            } else if ( (yyvsp[-1].b) ) {
                auto mkt = new ExprMakeTuple(tokAt(scanner,(yylsp[-2])));
                mkt->values.push_back((yyvsp[-2].pExpression));
                mkt->shorthandRecordNames = ast_tupleCollectShorthandNames(mkt->values);
                (yyval.pExpression) = mkt;
            } else {
                (yyval.pExpression) = (yyvsp[-2].pExpression);
            }
        }
    break;

  case 582: /* expr: '(' make_struct_single ')'  */
                                      {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yylsp[-1])));
        for ( auto & arg : *(((ExprMakeStruct *)(yyvsp[-1].pExpression))->structs.back()) ) {
            mkt->values.push_back(arg->value);
            mkt->recordNames.push_back(arg->name);
        }
        // gc_node — don't delete Expression
        (yyval.pExpression) = mkt;
    }
    break;

  case 583: /* expr: expr '[' expr ']'  */
                                                 { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 584: /* expr: expr '.' '[' expr ']'  */
                                                     { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 585: /* expr: expr "?[" expr ']'  */
                                                 { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 586: /* expr: expr '.' "?[" expr ']'  */
                                                     { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 587: /* expr: expr "?." "name"  */
                                                 { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 588: /* expr: expr '.' "?." "name"  */
                                                     { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 589: /* expr: func_addr_expr  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 590: /* expr: expr_call  */
                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 591: /* expr: '*' expr  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression)); }
    break;

  case 592: /* expr: "deref" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression)); }
    break;

  case 593: /* expr: "addr" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprRef2Ptr(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression)); }
    break;

  case 594: /* expr: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' ')'  */
                                                                                                              {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),nullptr,tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 595: /* expr: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' expr ')'  */
                                                                                                                            {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-5].pTypeDecl),(yyvsp[-3].pCaptList),(yyvsp[-1].pExpression),tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 596: /* expr: expr "??" expr  */
                                                   { (yyval.pExpression) = new ExprNullCoalescing(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 597: /* expr: expr '?' expr ':' expr  */
                                                          {
            (yyval.pExpression) = new ExprOp3(tokAt(scanner,(yylsp[-3])),"?",(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        }
    break;

  case 598: /* $@30: %empty  */
                                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 599: /* $@31: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 600: /* expr: expr "is" "type" '<' $@30 type_declaration_no_options '>' $@31  */
                                                                                                                                                                                           {
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yylsp[-6])),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 601: /* expr: expr "is" basic_type_declaration  */
                                                               {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),vdecl);
    }
    break;

  case 602: /* expr: expr "is" "name"  */
                                              {
        (yyval.pExpression) = new ExprIsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 603: /* expr: expr "as" "name"  */
                                              {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 604: /* $@32: %empty  */
                                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 605: /* $@33: %empty  */
                                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 606: /* expr: expr "as" "type" '<' $@32 type_declaration '>' $@33  */
                                                                                                                                                                                {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-6])),(yyvsp[-7].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 607: /* expr: expr "as" basic_type_declaration  */
                                                               {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 608: /* expr: expr '?' "as" "name"  */
                                                  {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-3].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 609: /* $@34: %empty  */
                                                   { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 610: /* $@35: %empty  */
                                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 611: /* expr: expr '?' "as" "type" '<' $@34 type_declaration '>' $@35  */
                                                                                                                                                                                    {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-6])),(yyvsp[-8].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 612: /* expr: expr '?' "as" basic_type_declaration  */
                                                                   {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-3].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 613: /* expr: expr_type_info  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 614: /* expr: expr_type_decl  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 615: /* expr: expr_cast  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 616: /* expr: expr_new  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 617: /* expr: expr_method_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 618: /* expr: expr_named_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 619: /* expr: expr_full_block  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 620: /* expr: expr "<|" expr  */
                                                { (yyval.pExpression) = ast_lpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 621: /* expr: expr "|>" expr  */
                                                { (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 622: /* expr: expr "|>" basic_type_declaration  */
                                                          {
        auto fncall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[0].type)));
        (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),fncall,tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 623: /* expr: name_in_namespace "name"  */
                                                { (yyval.pExpression) = ast_NameName(scanner,(yyvsp[-1].s),(yyvsp[0].s),tokAt(scanner,(yylsp[-1])),tokAt(scanner,(yylsp[0]))); }
    break;

  case 624: /* expr: "unsafe" '(' expr ')'  */
                                         {
        (yyvsp[-1].pExpression)->alwaysSafe = true;
        (yyvsp[-1].pExpression)->userSaidItsSafe = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 625: /* expr: expression_keyword  */
                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 626: /* expr_mtag: "$$" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"e"); }
    break;

  case 627: /* expr_mtag: "$i" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"i"); }
    break;

  case 628: /* expr_mtag: "$v" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"v"); }
    break;

  case 629: /* expr_mtag: "$b" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"b"); }
    break;

  case 630: /* expr_mtag: "$a" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"a"); }
    break;

  case 631: /* expr_mtag: "..."  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[0])),nullptr,"..."); }
    break;

  case 632: /* expr_mtag: "$c" '(' expr ')' '(' ')'  */
                                                            {
            auto ccall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``");
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-5])),(yyvsp[-3].pExpression),ccall,"c");
        }
    break;

  case 633: /* expr_mtag: "$c" '(' expr ')' '(' expr_list ')'  */
                                                                                {
            auto ccall = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``"),(yyvsp[-1].pExpression));
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-6])),(yyvsp[-4].pExpression),ccall,"c");
        }
    break;

  case 634: /* expr_mtag: expr '.' "$f" '(' expr ')'  */
                                                                {
        auto cfield = new ExprField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 635: /* expr_mtag: expr "?." "$f" '(' expr ')'  */
                                                                 {
        auto cfield = new ExprSafeField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 636: /* expr_mtag: expr '.' '.' "$f" '(' expr ')'  */
                                                                    {
        auto cfield = new ExprField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 637: /* expr_mtag: expr '.' "?." "$f" '(' expr ')'  */
                                                                     {
        auto cfield = new ExprSafeField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 638: /* expr_mtag: expr "as" "$f" '(' expr ')'  */
                                                                   {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 639: /* expr_mtag: expr '?' "as" "$f" '(' expr ')'  */
                                                                       {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-6].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 640: /* expr_mtag: expr "is" "$f" '(' expr ')'  */
                                                                   {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 641: /* expr_mtag: '@' '@' "$c" '(' expr ')'  */
                                                         {
        auto ccall = new ExprAddr(tokAt(scanner,(yylsp[-4])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression),ccall,"c");
    }
    break;

  case 642: /* optional_field_annotation: %empty  */
                                                        { (yyval.aaList) = nullptr; }
    break;

  case 643: /* optional_field_annotation: "[[" annotation_argument_list ']' ']'  */
                                                        { (yyval.aaList) = (yyvsp[-2].aaList); /*this one is gone when BRABRA is disabled*/ }
    break;

  case 644: /* optional_field_annotation: metadata_argument_list  */
                                                        { (yyval.aaList) = (yyvsp[0].aaList); }
    break;

  case 645: /* optional_override: %empty  */
                      { (yyval.i) = OVERRIDE_NONE; }
    break;

  case 646: /* optional_override: "override"  */
                      { (yyval.i) = OVERRIDE_OVERRIDE; }
    break;

  case 647: /* optional_override: "sealed"  */
                      { (yyval.i) = OVERRIDE_SEALED; }
    break;

  case 648: /* optional_constant: %empty  */
                        { (yyval.b) = false; }
    break;

  case 649: /* optional_constant: "const"  */
                        { (yyval.b) = true; }
    break;

  case 650: /* optional_public_or_private_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 651: /* optional_public_or_private_member_variable: "public"  */
                        { (yyval.b) = false; }
    break;

  case 652: /* optional_public_or_private_member_variable: "private"  */
                        { (yyval.b) = true; }
    break;

  case 653: /* optional_static_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 654: /* optional_static_member_variable: "static"  */
                        { (yyval.b) = true; }
    break;

  case 655: /* structure_variable_declaration: optional_field_annotation optional_static_member_variable optional_override optional_public_or_private_member_variable variable_declaration  */
                                                                                                                                                                                      {
        (yyvsp[0].pVarDecl)->override = (yyvsp[-2].i) == OVERRIDE_OVERRIDE;
        (yyvsp[0].pVarDecl)->sealed = (yyvsp[-2].i) == OVERRIDE_SEALED;
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-4].aaList);
        (yyvsp[0].pVarDecl)->isPrivate = (yyvsp[-1].b);
        (yyvsp[0].pVarDecl)->isStatic = (yyvsp[-3].b);
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 656: /* struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 657: /* struct_variable_declaration_list: struct_variable_declaration_list semicolon  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 658: /* $@36: %empty  */
                                                               { yyextra->das_force_oxford_comma=true;}
    break;

  case 659: /* struct_variable_declaration_list: struct_variable_declaration_list "typedef" $@36 "name" '=' type_declaration semicolon  */
                                                                                                                                                         {
        (yyval.pVarDeclList) = (yyvsp[-6].pVarDeclList);
        ast_structureAlias(scanner,(yyvsp[-3].s),(yyvsp[-1].pTypeDecl),tokAt(scanner,(yylsp[-5])));
    }
    break;

  case 660: /* $@37: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructureFields(tak);
        }
    }
    break;

  case 661: /* struct_variable_declaration_list: struct_variable_declaration_list $@37 structure_variable_declaration semicolon  */
                                                     {
        (yyval.pVarDeclList) = (yyvsp[-3].pVarDeclList);
        if ( (yyvsp[-1].pVarDecl) ) (yyvsp[-3].pVarDeclList)->push_back((yyvsp[-1].pVarDecl));
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) {
                for ( const auto & nl : *((yyvsp[-1].pVarDecl)->pNameList) ) {
                    crd->afterStructureField(nl.name.c_str(), nl.at);
                }
            }
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterStructureFields(tak);
        }
    }
    break;

  case 662: /* $@38: %empty  */
                                                                                                                     {
                yyextra->das_force_oxford_comma=true;
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-2]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 663: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list "def" optional_public_or_private_member_variable "abstract" optional_constant $@38 function_declaration_header semicolon  */
                                                          {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-1]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDefAbstract(scanner,(yyvsp[-8].pVarDeclList),(yyvsp[-7].faList),(yyvsp[-5].b),(yyvsp[-3].b), (yyvsp[-1].pFuncDecl));
            }
    break;

  case 664: /* $@39: %empty  */
                                                                                                                                                                         {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 665: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list "def" optional_public_or_private_member_variable optional_static_member_variable optional_override optional_constant $@39 function_declaration_header expression_block  */
                                                                        {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDef(scanner,(yyvsp[-9].pVarDeclList),(yyvsp[-8].faList),(yyvsp[-5].b),(yyvsp[-6].b),(yyvsp[-4].i),(yyvsp[-3].b),(yyvsp[-1].pFuncDecl),(yyvsp[0].pExpression),tokRangeAt(scanner,(yylsp[-7]),(yylsp[0])),tokAt(scanner,(yylsp[-8])));
            }
    break;

  case 666: /* struct_variable_declaration_list: struct_variable_declaration_list '[' annotation_list ']' semicolon  */
                                                                                       {
        das_yyerror(scanner,"structure field or class method annotation expected to remain on the same line with the field or the class",
            tokAt(scanner,(yylsp[-2])), CompilationError::invalid_annotation);
        delete (yyvsp[-2].faList);
        (yyval.pVarDeclList) = (yyvsp[-4].pVarDeclList);
    }
    break;

  case 667: /* function_argument_declaration_no_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_no_type  */
                                                                                                          {
            (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
            if ( (yyvsp[-1].b) ) {
                (yyvsp[0].pVarDecl)->pTypeDecl->constant = true;
            } else {
                (yyvsp[0].pVarDecl)->pTypeDecl->removeConstant = true;
            }
            (yyvsp[0].pVarDecl)->annotation = (yyvsp[-2].aaList);
        }
    break;

  case 668: /* function_argument_declaration_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_type  */
                                                                                                       {
            (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
            if ( (yyvsp[-1].b) ) {
                (yyvsp[0].pVarDecl)->pTypeDecl->constant = true;
            } else {
                (yyvsp[0].pVarDecl)->pTypeDecl->removeConstant = true;
            }
            (yyvsp[0].pVarDecl)->annotation = (yyvsp[-2].aaList);
        }
    break;

  case 669: /* function_argument_declaration_type: "$a" '(' expr ')'  */
                                     {
            auto na = new vector<VariableNameAndPosition>();
            na->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1]))));
            auto decl = new VariableDeclaration(na, new TypeDecl(Type::none, tokAt(scanner,(yyloc))), (yyvsp[-1].pExpression));
            decl->pTypeDecl->isTag = true;
            (yyval.pVarDecl) = decl;
        }
    break;

  case 670: /* function_argument_list: function_argument_declaration_no_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 671: /* function_argument_list: function_argument_declaration_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 672: /* function_argument_list: function_argument_declaration_no_type semicolon function_argument_list  */
                                                                                            { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 673: /* function_argument_list: function_argument_declaration_type semicolon function_argument_list  */
                                                                                            { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 674: /* function_argument_list: function_argument_declaration_type ',' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 675: /* tuple_type: type_declaration  */
                                    {
        (yyval.pVarDecl) = new VariableDeclaration(nullptr,(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 676: /* tuple_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 677: /* tuple_type_list: tuple_type  */
                                                       { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 678: /* tuple_type_list: tuple_type_list c_or_s tuple_type  */
                                                          { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 679: /* tuple_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 680: /* tuple_alias_type_list: tuple_alias_type_list c_or_s  */
                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 681: /* tuple_alias_type_list: tuple_alias_type_list tuple_type c_or_s  */
                                                            {
        (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[-1].pVarDecl));
        /*
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                for ( const auto & nl : *($decl->pNameList) ) {
                    crd->afterVariantEntry(nl.name.c_str(), nl.at);
                }
            }
        }
        */
    }
    break;

  case 682: /* variant_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 683: /* variant_type_list: variant_type  */
                                                         { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 684: /* variant_type_list: variant_type_list c_or_s variant_type  */
                                                            { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 685: /* variant_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 686: /* variant_alias_type_list: variant_alias_type_list c_or_s  */
                                           {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 687: /* variant_alias_type_list: variant_alias_type_list variant_type c_or_s  */
                                                                {
        (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[-1].pVarDecl));
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                for ( const auto & nl : *((yyvsp[-1].pVarDecl)->pNameList) ) {
                    crd->afterVariantEntry(nl.name.c_str(), nl.at);
                }
            }
        }
    }
    break;

  case 688: /* copy_or_move: '='  */
                    { (yyval.b) = false; }
    break;

  case 689: /* copy_or_move: "<-"  */
                    { (yyval.b) = true; }
    break;

  case 690: /* variable_declaration_no_type: variable_name_with_pos_list  */
                                          {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
        autoT->ref = false;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[0].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 691: /* variable_declaration_no_type: variable_name_with_pos_list '&'  */
                                              {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-1])));
        autoT->ref = true;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-1].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 692: /* variable_declaration_no_type: variable_name_with_pos_list copy_or_move expr  */
                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-2])));
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 693: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration  */
                                                                          {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 694: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration copy_or_move expr  */
                                                                                                      {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 695: /* variable_declaration: variable_declaration_type  */
                                        {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 696: /* variable_declaration: variable_declaration_no_type  */
                                           {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 697: /* copy_or_move_or_clone: '='  */
                    { (yyval.i) = CorM_COPY; }
    break;

  case 698: /* copy_or_move_or_clone: "<-"  */
                    { (yyval.i) = CorM_MOVE; }
    break;

  case 699: /* copy_or_move_or_clone: ":="  */
                    { (yyval.i) = CorM_CLONE; }
    break;

  case 700: /* optional_ref: %empty  */
            { (yyval.b) = false; }
    break;

  case 701: /* optional_ref: '&'  */
            { (yyval.b) = true; }
    break;

  case 702: /* let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 703: /* let_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 704: /* let_variable_name_with_pos_list: "name" "aka" "name"  */
                                         {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 705: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 706: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 707: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 708: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options semicolon  */
                                                                                                  {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 709: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 710: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                                   {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 711: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 712: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                           {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-3])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 713: /* global_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 714: /* global_variable_declaration_list: global_variable_declaration_list "end of line"  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 715: /* $@40: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 716: /* global_variable_declaration_list: global_variable_declaration_list $@40 optional_field_annotation let_variable_declaration  */
                                                                      {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders )
                for ( auto & nl : *((yyvsp[0].pVarDecl)->pNameList) )
                    crd->afterGlobalVariable(nl.name.c_str(),tak);
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterGlobalVariables(tak);
        }
        (yyval.pVarDeclList) = (yyvsp[-3].pVarDeclList);
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-1].aaList);
        (yyvsp[-3].pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 717: /* optional_shared: %empty  */
                     { (yyval.b) = false; }
    break;

  case 718: /* optional_shared: "shared"  */
                     { (yyval.b) = true; }
    break;

  case 719: /* optional_public_or_private_variable: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 720: /* optional_public_or_private_variable: "private"  */
                     { (yyval.b) = false; }
    break;

  case 721: /* optional_public_or_private_variable: "public"  */
                     { (yyval.b) = true; }
    break;

  case 722: /* global_let: kwd_let optional_shared optional_public_or_private_variable open_block global_variable_declaration_list close_block  */
                                                                                                                                                      {
        ast_globalLetList(scanner,(yyvsp[-5].b),(yyvsp[-4].b),(yyvsp[-3].b),(yyvsp[-1].pVarDeclList));
    }
    break;

  case 723: /* $@41: %empty  */
                                                                                        {
        yyextra->das_force_oxford_comma=true;
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 724: /* global_let: kwd_let optional_shared optional_public_or_private_variable $@41 optional_field_annotation let_variable_declaration  */
                                                                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders )
                for ( auto & nl : *((yyvsp[0].pVarDecl)->pNameList) )
                    crd->afterGlobalVariable(nl.name.c_str(),tak);
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterGlobalVariables(tak);
        }
        ast_globalLet(scanner,(yyvsp[-5].b),(yyvsp[-4].b),(yyvsp[-3].b),(yyvsp[-1].aaList),(yyvsp[0].pVarDecl));
    }
    break;

  case 725: /* enum_list: %empty  */
        {
        (yyval.pEnumList) = new Enumeration();
    }
    break;

  case 726: /* enum_list: enum_list semicolon  */
                                {
        (yyval.pEnumList) = (yyvsp[-1].pEnumList);
    }
    break;

  case 727: /* enum_list: enum_list "name" semicolon  */
                                           {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        if ( !(yyvsp[-2].pEnumList)->add(*(yyvsp[-1].s),nullptr,tokAt(scanner,(yylsp[-1]))) ) {
            das_yyerror(scanner,"enumeration already declared " + *(yyvsp[-1].s), tokAt(scanner,(yylsp[-1])),
                CompilationError::already_declared_enumerator);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tokName = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) {
                crd->afterEnumerationEntry((yyvsp[-1].s)->c_str(), tokName);
            }
        }
        delete (yyvsp[-1].s);
        (yyval.pEnumList) = (yyvsp[-2].pEnumList);
    }
    break;

  case 728: /* enum_list: enum_list "name" '=' expr semicolon  */
                                                           {
        das_checkName(scanner,*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])));
        if ( !(yyvsp[-4].pEnumList)->add(*(yyvsp[-3].s),(yyvsp[-1].pExpression),tokAt(scanner,(yylsp[-3]))) ) {
            das_yyerror(scanner,"enumeration value already declared " + *(yyvsp[-3].s), tokAt(scanner,(yylsp[-3])),
                CompilationError::already_declared_enumerator);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tokName = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) {
                crd->afterEnumerationEntry((yyvsp[-3].s)->c_str(), tokName);
            }
        }
        delete (yyvsp[-3].s);
        (yyval.pEnumList) = (yyvsp[-4].pEnumList);
    }
    break;

  case 729: /* optional_public_or_private_alias: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 730: /* optional_public_or_private_alias: "private"  */
                     { (yyval.b) = false; }
    break;

  case 731: /* optional_public_or_private_alias: "public"  */
                     { (yyval.b) = true; }
    break;

  case 732: /* $@42: %empty  */
                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 733: /* single_alias: optional_public_or_private_alias "name" $@42 '=' type_declaration  */
                                  {
        das_checkName(scanner,*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])));
        (yyvsp[0].pTypeDecl)->isPrivateAlias = !(yyvsp[-4].b);
        if ( (yyvsp[0].pTypeDecl)->baseType == Type::alias ) {
            das_yyerror(scanner,"alias cannot be defined in terms of another alias "+*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])),
                CompilationError::invalid_type_alias);
        }
        (yyvsp[0].pTypeDecl)->alias = *(yyvsp[-3].s);
        if ( !yyextra->g_Program->addAlias((yyvsp[0].pTypeDecl)) ) {
            das_yyerror(scanner,"type alias is already defined "+*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterAlias((yyvsp[-3].s)->c_str(),pubename);
        }
        delete (yyvsp[-3].s);
    }
    break;

  case 737: /* $@43: %empty  */
                    { yyextra->das_force_oxford_comma=true;}
    break;

  case 739: /* optional_public_or_private_enum: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 740: /* optional_public_or_private_enum: "private"  */
                     { (yyval.b) = false; }
    break;

  case 741: /* optional_public_or_private_enum: "public"  */
                     { (yyval.b) = true; }
    break;

  case 742: /* enum_name: "name"  */
                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumeration(pubename);
        }
        (yyval.pEnum) = ast_addEmptyEnum(scanner, (yyvsp[0].s), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 743: /* $@44: %empty  */
                                                                                                                       {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 744: /* $@45: %empty  */
                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
    }
    break;

  case 745: /* enum_declaration: optional_annotation_list "enum" optional_public_or_private_enum enum_name open_block $@44 enum_list $@45 close_block  */
                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-5].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-8].faList),tokAt(scanner,(yylsp[-8])),(yyvsp[-6].b),(yyvsp[-5].pEnum),(yyvsp[-2].pEnumList),Type::tInt);
    }
    break;

  case 746: /* $@46: %empty  */
                                                                                                                                                            {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 747: /* $@47: %empty  */
                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
    }
    break;

  case 748: /* enum_declaration: optional_annotation_list "enum" optional_public_or_private_enum enum_name ':' enum_basic_type_declaration open_block $@46 enum_list $@47 close_block  */
                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-7].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-10].faList),tokAt(scanner,(yylsp[-10])),(yyvsp[-8].b),(yyvsp[-7].pEnum),(yyvsp[-2].pEnumList),(yyvsp[-5].type));
    }
    break;

  case 749: /* optional_structure_parent: %empty  */
                                        { (yyval.s) = nullptr; }
    break;

  case 750: /* optional_structure_parent: ':' name_in_namespace  */
                                        { (yyval.s) = (yyvsp[0].s); }
    break;

  case 751: /* optional_sealed: %empty  */
                        { (yyval.b) = false; }
    break;

  case 752: /* optional_sealed: "sealed"  */
                        { (yyval.b) = true; }
    break;

  case 753: /* structure_name: optional_sealed "name" optional_structure_parent  */
                                                                           {
        (yyval.pStructure) = ast_structureName(scanner,(yyvsp[-2].b),(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])),(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 754: /* class_or_struct: "class"  */
                    { (yyval.i) = CorS_Class; }
    break;

  case 755: /* class_or_struct: "struct"  */
                    { (yyval.i) = CorS_Struct; }
    break;

  case 756: /* class_or_struct: "class" "template"  */
                                 { (yyval.i) = CorS_ClassTemplate; }
    break;

  case 757: /* class_or_struct: "struct" "template"  */
                                 { (yyval.i) = CorS_StructTemplate; }
    break;

  case 758: /* optional_public_or_private_structure: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 759: /* optional_public_or_private_structure: "private"  */
                     { (yyval.b) = false; }
    break;

  case 760: /* optional_public_or_private_structure: "public"  */
                     { (yyval.b) = true; }
    break;

  case 761: /* optional_struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 762: /* optional_struct_variable_declaration_list: open_block struct_variable_declaration_list close_block  */
                                                                      {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 763: /* $@48: %empty  */
                                                                                                        {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructure(tak);
        }
    }
    break;

  case 764: /* $@49: %empty  */
                         {
        if ( (yyvsp[0].pStructure) ) {
            (yyvsp[0].pStructure)->isClass = (yyvsp[-3].i)==CorS_Class || (yyvsp[-3].i)==CorS_ClassTemplate;
            (yyvsp[0].pStructure)->isTemplate = (yyvsp[-3].i)==CorS_ClassTemplate || (yyvsp[-3].i)==CorS_StructTemplate;
            (yyvsp[0].pStructure)->privateStructure = !(yyvsp[-2].b);
        }
    }
    break;

  case 765: /* structure_declaration: optional_annotation_list class_or_struct optional_public_or_private_structure $@48 structure_name $@49 optional_struct_variable_declaration_list  */
                                                      {
        if ( (yyvsp[-2].pStructure) ) {
            ast_structureDeclaration ( scanner, (yyvsp[-6].faList), tokAt(scanner,(yylsp[-5])), (yyvsp[-2].pStructure), tokAt(scanner,(yylsp[-2])), (yyvsp[0].pVarDeclList) );
            if ( !yyextra->g_CommentReaders.empty() ) {
                auto tak = tokAt(scanner,(yylsp[-5]));
                for ( auto & crd : yyextra->g_CommentReaders ) crd->afterStructure((yyvsp[-2].pStructure),tak);
            }
        } else {
            deleteVariableDeclarationList((yyvsp[0].pVarDeclList));
        }
    }
    break;

  case 766: /* variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 767: /* variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 768: /* variable_name_with_pos_list: "name" "aka" "name"  */
                                         {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 769: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name"  */
                                                         {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 770: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                           {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 771: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                               {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 772: /* basic_type_declaration: "bool"  */
                        { (yyval.type) = Type::tBool; }
    break;

  case 773: /* basic_type_declaration: "string"  */
                        { (yyval.type) = Type::tString; }
    break;

  case 774: /* basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 775: /* basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 776: /* basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 777: /* basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 778: /* basic_type_declaration: "int2"  */
                        { (yyval.type) = Type::tInt2; }
    break;

  case 779: /* basic_type_declaration: "int3"  */
                        { (yyval.type) = Type::tInt3; }
    break;

  case 780: /* basic_type_declaration: "int4"  */
                        { (yyval.type) = Type::tInt4; }
    break;

  case 781: /* basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 782: /* basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 783: /* basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 784: /* basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 785: /* basic_type_declaration: "uint2"  */
                        { (yyval.type) = Type::tUInt2; }
    break;

  case 786: /* basic_type_declaration: "uint3"  */
                        { (yyval.type) = Type::tUInt3; }
    break;

  case 787: /* basic_type_declaration: "uint4"  */
                        { (yyval.type) = Type::tUInt4; }
    break;

  case 788: /* basic_type_declaration: "float"  */
                        { (yyval.type) = Type::tFloat; }
    break;

  case 789: /* basic_type_declaration: "float2"  */
                        { (yyval.type) = Type::tFloat2; }
    break;

  case 790: /* basic_type_declaration: "float3"  */
                        { (yyval.type) = Type::tFloat3; }
    break;

  case 791: /* basic_type_declaration: "float4"  */
                        { (yyval.type) = Type::tFloat4; }
    break;

  case 792: /* basic_type_declaration: "float16"  */
                        { (yyval.type) = Type::tFloat16; }
    break;

  case 793: /* basic_type_declaration: "half2"  */
                        { (yyval.type) = Type::tHalf2; }
    break;

  case 794: /* basic_type_declaration: "half3"  */
                        { (yyval.type) = Type::tHalf3; }
    break;

  case 795: /* basic_type_declaration: "half4"  */
                        { (yyval.type) = Type::tHalf4; }
    break;

  case 796: /* basic_type_declaration: "half8"  */
                        { (yyval.type) = Type::tHalf8; }
    break;

  case 797: /* basic_type_declaration: "short2"  */
                        { (yyval.type) = Type::tShort2; }
    break;

  case 798: /* basic_type_declaration: "short3"  */
                        { (yyval.type) = Type::tShort3; }
    break;

  case 799: /* basic_type_declaration: "short4"  */
                        { (yyval.type) = Type::tShort4; }
    break;

  case 800: /* basic_type_declaration: "short8"  */
                        { (yyval.type) = Type::tShort8; }
    break;

  case 801: /* basic_type_declaration: "ushort2"  */
                        { (yyval.type) = Type::tUShort2; }
    break;

  case 802: /* basic_type_declaration: "ushort3"  */
                        { (yyval.type) = Type::tUShort3; }
    break;

  case 803: /* basic_type_declaration: "ushort4"  */
                        { (yyval.type) = Type::tUShort4; }
    break;

  case 804: /* basic_type_declaration: "ushort8"  */
                        { (yyval.type) = Type::tUShort8; }
    break;

  case 805: /* basic_type_declaration: "byte2"  */
                        { (yyval.type) = Type::tByte2; }
    break;

  case 806: /* basic_type_declaration: "byte3"  */
                        { (yyval.type) = Type::tByte3; }
    break;

  case 807: /* basic_type_declaration: "byte4"  */
                        { (yyval.type) = Type::tByte4; }
    break;

  case 808: /* basic_type_declaration: "byte8"  */
                        { (yyval.type) = Type::tByte8; }
    break;

  case 809: /* basic_type_declaration: "byte16"  */
                        { (yyval.type) = Type::tByte16; }
    break;

  case 810: /* basic_type_declaration: "ubyte2"  */
                        { (yyval.type) = Type::tUByte2; }
    break;

  case 811: /* basic_type_declaration: "ubyte3"  */
                        { (yyval.type) = Type::tUByte3; }
    break;

  case 812: /* basic_type_declaration: "ubyte4"  */
                        { (yyval.type) = Type::tUByte4; }
    break;

  case 813: /* basic_type_declaration: "ubyte8"  */
                        { (yyval.type) = Type::tUByte8; }
    break;

  case 814: /* basic_type_declaration: "ubyte16"  */
                        { (yyval.type) = Type::tUByte16; }
    break;

  case 815: /* basic_type_declaration: "vfloat8"  */
                        { (yyval.type) = Type::tVFloat8; }
    break;

  case 816: /* basic_type_declaration: "vfloat16"  */
                        { (yyval.type) = Type::tVFloat16; }
    break;

  case 817: /* basic_type_declaration: "vint8"  */
                        { (yyval.type) = Type::tVInt8; }
    break;

  case 818: /* basic_type_declaration: "vint16"  */
                        { (yyval.type) = Type::tVInt16; }
    break;

  case 819: /* basic_type_declaration: "vuint8"  */
                        { (yyval.type) = Type::tVUInt8; }
    break;

  case 820: /* basic_type_declaration: "vuint16"  */
                        { (yyval.type) = Type::tVUInt16; }
    break;

  case 821: /* basic_type_declaration: "byte32"  */
                         { (yyval.type) = Type::tByte32; }
    break;

  case 822: /* basic_type_declaration: "byte64"  */
                         { (yyval.type) = Type::tByte64; }
    break;

  case 823: /* basic_type_declaration: "ubyte32"  */
                         { (yyval.type) = Type::tUByte32; }
    break;

  case 824: /* basic_type_declaration: "ubyte64"  */
                         { (yyval.type) = Type::tUByte64; }
    break;

  case 825: /* basic_type_declaration: "short16"  */
                         { (yyval.type) = Type::tShort16; }
    break;

  case 826: /* basic_type_declaration: "short32"  */
                         { (yyval.type) = Type::tShort32; }
    break;

  case 827: /* basic_type_declaration: "ushort16"  */
                         { (yyval.type) = Type::tUShort16; }
    break;

  case 828: /* basic_type_declaration: "ushort32"  */
                         { (yyval.type) = Type::tUShort32; }
    break;

  case 829: /* basic_type_declaration: "half16"  */
                         { (yyval.type) = Type::tHalf16; }
    break;

  case 830: /* basic_type_declaration: "half32"  */
                         { (yyval.type) = Type::tHalf32; }
    break;

  case 831: /* basic_type_declaration: "void"  */
                        { (yyval.type) = Type::tVoid; }
    break;

  case 832: /* basic_type_declaration: "range"  */
                        { (yyval.type) = Type::tRange; }
    break;

  case 833: /* basic_type_declaration: "urange"  */
                        { (yyval.type) = Type::tURange; }
    break;

  case 834: /* basic_type_declaration: "range64"  */
                        { (yyval.type) = Type::tRange64; }
    break;

  case 835: /* basic_type_declaration: "urange64"  */
                        { (yyval.type) = Type::tURange64; }
    break;

  case 836: /* basic_type_declaration: "double"  */
                        { (yyval.type) = Type::tDouble; }
    break;

  case 837: /* basic_type_declaration: "bitfield"  */
                        { (yyval.type) = Type::tBitfield; }
    break;

  case 838: /* enum_basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 839: /* enum_basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 840: /* enum_basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 841: /* enum_basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 842: /* enum_basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 843: /* enum_basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 844: /* enum_basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 845: /* enum_basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 846: /* structure_type_declaration: name_in_namespace  */
                                 {
        (yyval.pTypeDecl) = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        if ( !(yyval.pTypeDecl) ) {
            (yyval.pTypeDecl) = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        }
        delete (yyvsp[0].s);
    }
    break;

  case 847: /* auto_type_declaration: "auto"  */
                       {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 848: /* auto_type_declaration: "auto" '(' "name" ')'  */
                                            {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pTypeDecl)->alias = *(yyvsp[-1].s);
        delete (yyvsp[-1].s);
    }
    break;

  case 849: /* auto_type_declaration: "$t" '(' expr ')'  */
                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::alias, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pTypeDecl)->alias = "``MACRO``TAG``";
        (yyval.pTypeDecl)->isTag = true;
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner, (yylsp[-1]));
        (yyval.pTypeDecl)->firstType->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 850: /* bitfield_bits: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<string>();
        pSL->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 851: /* bitfield_bits: bitfield_bits semicolon "name"  */
                                                 {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 852: /* bitfield_bits: bitfield_bits ',' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 853: /* bitfield_alias_bits: %empty  */
        {
        auto pSL = new vector<tuple<string,Expression *>>();
        (yyval.pNameExprList) = pSL;

    }
    break;

  case 854: /* bitfield_alias_bits: bitfield_alias_bits semicolon  */
                                            {
        (yyval.pNameExprList) = (yyvsp[-1].pNameExprList);
    }
    break;

  case 855: /* bitfield_alias_bits: bitfield_alias_bits "name" semicolon  */
                                                       {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        (yyval.pNameExprList) = (yyvsp[-2].pNameExprList);
        (yyval.pNameExprList)->emplace_back(*(yyvsp[-1].s),nullptr);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[-1].s)->c_str(),atvname);
        }
        delete (yyvsp[-1].s);
    }
    break;

  case 856: /* bitfield_alias_bits: bitfield_alias_bits "name" '=' expr semicolon  */
                                                                       {
        das_checkName(scanner,*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])));
        (yyval.pNameExprList) = (yyvsp[-4].pNameExprList);
        (yyval.pNameExprList)->emplace_back(*(yyvsp[-3].s),(yyvsp[-1].pExpression));
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[-3].s)->c_str(),atvname);
        }
        delete (yyvsp[-3].s);
    }
    break;

  case 857: /* bitfield_basic_type_declaration: %empty  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 858: /* bitfield_basic_type_declaration: ':' "uint8"  */
                             { (yyval.type) = Type::tBitfield8; }
    break;

  case 859: /* bitfield_basic_type_declaration: ':' "uint16"  */
                             { (yyval.type) = Type::tBitfield16; }
    break;

  case 860: /* bitfield_basic_type_declaration: ':' "uint"  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 861: /* bitfield_basic_type_declaration: ':' "uint64"  */
                             { (yyval.type) = Type::tBitfield64; }
    break;

  case 862: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' '>'  */
                                                                          {
            (yyval.pTypeDecl) = new TypeDecl((yyvsp[-2].type), tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-2]));
    }
    break;

  case 863: /* $@50: %empty  */
                                                                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 864: /* $@51: %empty  */
                                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 865: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' $@50 bitfield_bits '>' $@51  */
                                                                                                                                                                                                 {
            (yyval.pTypeDecl) = new TypeDecl((yyvsp[-5].type), tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->argNames = *(yyvsp[-2].pNameList);
            auto maxBits = (yyval.pTypeDecl)->maxBitfieldBits();
            if ( (yyval.pTypeDecl)->argNames.size()>maxBits ) {
                das_yyerror(scanner,"only " + to_string(maxBits) + " different bits are allowed in a bitfield",tokAt(scanner,(yylsp[-5])),
                    CompilationError::exceeds_bitfield);
            }
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
            delete (yyvsp[-2].pNameList);
    }
    break;

  case 868: /* table_type_pair: type_declaration  */
                                      {
        (yyval.aTypePair).firstType = (yyvsp[0].pTypeDecl);
        (yyval.aTypePair).secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.aTypePair).secondType->at = (yyval.aTypePair).firstType->at;
    }
    break;

  case 869: /* table_type_pair: type_declaration c_or_s type_declaration  */
                                                                             {
        (yyval.aTypePair).firstType = (yyvsp[-2].pTypeDecl);
        (yyval.aTypePair).secondType = (yyvsp[0].pTypeDecl);
    }
    break;

  case 870: /* dim_list: '[' expr ']'  */
                             {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 871: /* dim_list: dim_list '[' expr ']'  */
                                            {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-3].pTypeDecl), (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 872: /* type_declaration_no_options: basic_type_declaration  */
                                                            { (yyval.pTypeDecl) = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc))); (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0])); }
    break;

  case 873: /* type_declaration_no_options: auto_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 874: /* type_declaration_no_options: bitfield_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 875: /* type_declaration_no_options: structure_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 876: /* type_declaration_no_options: type_declaration_no_options dim_list  */
                                                                {
        if ( (yyvsp[-1].pTypeDecl)->baseType==Type::typeDecl ) {
            das_yyerror(scanner,"type declaration can`t be used as array base type",tokAt(scanner,(yylsp[-1])),
                CompilationError::invalid_array_type);
        } else if ( (yyvsp[-1].pTypeDecl)->baseType==Type::typeMacro ) {
            das_yyerror(scanner,"macro can`t be used as array base type",tokAt(scanner,(yylsp[-1])),
                CompilationError::invalid_array_type);
        }
        (yyval.pTypeDecl) = attachDimChain((yyvsp[0].pTypeDecl), (yyvsp[-1].pTypeDecl));
    }
    break;

  case 877: /* type_declaration_no_options: type_declaration_no_options '[' ']'  */
                                                      {
        (yyval.pTypeDecl) = appendAutoDim((yyvsp[-2].pTypeDecl), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 878: /* $@52: %empty  */
                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 879: /* $@53: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 880: /* type_declaration_no_options: "type" '<' $@52 type_declaration '>' $@53  */
                                                                                                                                                          {
        (yyvsp[-2].pTypeDecl)->autoToAlias = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 881: /* type_declaration_no_options: "typedecl" '(' expr ')'  */
                                               {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeDecl, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 882: /* type_declaration_no_options: '$' name_in_namespace optional_expr_list_in_braces  */
                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-1]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-1])), *(yyvsp[-1].s)));
        delete (yyvsp[-1].s);
    }
    break;

  case 883: /* $@54: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 884: /* $@55: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 885: /* type_declaration_no_options: '$' name_in_namespace '<' $@54 type_declaration_no_options_list '>' $@55 optional_expr_list_in_braces  */
                                                                                                                                                                                                                                  {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 886: /* type_declaration_no_options: type_declaration_no_options '-' '[' ']'  */
                                                          {
        (yyvsp[-3].pTypeDecl)->removeDim = true;
        (yyval.pTypeDecl) = (yyvsp[-3].pTypeDecl);
    }
    break;

  case 887: /* type_declaration_no_options: type_declaration_no_options "explicit"  */
                                                           {
        (yyvsp[-1].pTypeDecl)->isExplicit = true;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 888: /* type_declaration_no_options: type_declaration_no_options "const"  */
                                                        {
        (yyvsp[-1].pTypeDecl)->constant = true;
        (yyvsp[-1].pTypeDecl)->removeConstant = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 889: /* type_declaration_no_options: type_declaration_no_options '-' "const"  */
                                                            {
        (yyvsp[-2].pTypeDecl)->constant = false;
        (yyvsp[-2].pTypeDecl)->removeConstant = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 890: /* type_declaration_no_options: type_declaration_no_options '&'  */
                                                  {
        (yyvsp[-1].pTypeDecl)->ref = true;
        (yyvsp[-1].pTypeDecl)->removeRef = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 891: /* type_declaration_no_options: type_declaration_no_options '-' '&'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->ref = false;
        (yyvsp[-2].pTypeDecl)->removeRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 892: /* type_declaration_no_options: type_declaration_no_options '#'  */
                                                  {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->temporary = true;
    }
    break;

  case 893: /* type_declaration_no_options: type_declaration_no_options "implicit"  */
                                                           {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->implicit = true;
    }
    break;

  case 894: /* type_declaration_no_options: type_declaration_no_options '-' '#'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->temporary = false;
        (yyvsp[-2].pTypeDecl)->removeTemporary = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 895: /* type_declaration_no_options: type_declaration_no_options "==" "const"  */
                                                               {
        (yyvsp[-2].pTypeDecl)->explicitConst = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 896: /* type_declaration_no_options: type_declaration_no_options "==" '&'  */
                                                         {
        (yyvsp[-2].pTypeDecl)->explicitRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 897: /* type_declaration_no_options: type_declaration_no_options '?'  */
                                                  {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),1,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 898: /* $@56: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 899: /* $@57: %empty  */
                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 900: /* type_declaration_no_options: "smart_ptr" '<' $@56 type_declaration '>' $@57  */
                                                                                                                                                                    {
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->smartPtr = true;
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 901: /* type_declaration_no_options: type_declaration_no_options "??"  */
                                                 {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),2,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 902: /* $@58: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 903: /* $@59: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 904: /* type_declaration_no_options: "array" '<' $@58 type_declaration '>' $@59  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tArray, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 905: /* $@60: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 906: /* $@61: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 907: /* type_declaration_no_options: "table" '<' $@60 table_type_pair '>' $@61  */
                                                                                                                                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].aTypePair).firstType;
        (yyval.pTypeDecl)->secondType = (yyvsp[-2].aTypePair).secondType;
    }
    break;

  case 908: /* $@62: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 909: /* $@63: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 910: /* type_declaration_no_options: "iterator" '<' $@62 type_declaration '>' $@63  */
                                                                                                                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::tIterator, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 911: /* type_declaration_no_options: "block"  */
                        {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 912: /* $@64: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 913: /* $@65: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 914: /* type_declaration_no_options: "block" '<' $@64 type_declaration '>' $@65  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 915: /* $@66: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 916: /* $@67: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 917: /* type_declaration_no_options: "block" '<' $@66 optional_function_argument_list optional_function_type '>' $@67  */
                                                                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-6]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
        if ( (yyvsp[-3].pVarDeclList) ) {
            varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-3].pVarDeclList));
            deleteVariableDeclarationList((yyvsp[-3].pVarDeclList));
        }
    }
    break;

  case 918: /* type_declaration_no_options: "function"  */
                           {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 919: /* $@68: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 920: /* $@69: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 921: /* type_declaration_no_options: "function" '<' $@68 type_declaration '>' $@69  */
                                                                                                                                                                     {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 922: /* $@70: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 923: /* $@71: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 924: /* type_declaration_no_options: "function" '<' $@70 optional_function_argument_list optional_function_type '>' $@71  */
                                                                                                                                                                                                              {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-6]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
        if ( (yyvsp[-3].pVarDeclList) ) {
            varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-3].pVarDeclList));
            deleteVariableDeclarationList((yyvsp[-3].pVarDeclList));
        }
    }
    break;

  case 925: /* type_declaration_no_options: "lambda"  */
                         {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 926: /* $@72: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 927: /* $@73: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 928: /* type_declaration_no_options: "lambda" '<' $@72 type_declaration '>' $@73  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 929: /* $@74: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 930: /* $@75: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 931: /* type_declaration_no_options: "lambda" '<' $@74 optional_function_argument_list optional_function_type '>' $@75  */
                                                                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-6]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
        if ( (yyvsp[-3].pVarDeclList) ) {
            varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-3].pVarDeclList));
            deleteVariableDeclarationList((yyvsp[-3].pVarDeclList));
        }
    }
    break;

  case 932: /* $@76: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 933: /* $@77: %empty  */
                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 934: /* type_declaration_no_options: "tuple" '<' $@76 tuple_type_list '>' $@77  */
                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 935: /* $@78: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 936: /* $@79: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 937: /* type_declaration_no_options: "variant" '<' $@78 variant_type_list '>' $@79  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 938: /* type_declaration: type_declaration_no_options  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 939: /* type_declaration: type_declaration '|' type_declaration_no_options  */
                                                                     {
        if ( (yyvsp[-2].pTypeDecl)->baseType==Type::option ) {
            (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
            (yyval.pTypeDecl)->argTypes.push_back((yyvsp[0].pTypeDecl));
        } else {
            (yyval.pTypeDecl) = new TypeDecl(Type::option, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
            (yyval.pTypeDecl)->argTypes.push_back((yyvsp[-2].pTypeDecl));
            (yyval.pTypeDecl)->argTypes.push_back((yyvsp[0].pTypeDecl));
        }
    }
    break;

  case 940: /* type_declaration: type_declaration '|' '#'  */
                                             {
        if ( (yyvsp[-2].pTypeDecl)->baseType==Type::option ) {
            (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
            (yyval.pTypeDecl)->argTypes.push_back(new TypeDecl(*(yyvsp[-2].pTypeDecl)->argTypes.back()));
            (yyvsp[-2].pTypeDecl)->argTypes.back()->temporary ^= true;
        } else {
            (yyval.pTypeDecl) = new TypeDecl(Type::option, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
            (yyval.pTypeDecl)->argTypes.push_back((yyvsp[-2].pTypeDecl));
            (yyval.pTypeDecl)->argTypes.push_back(new TypeDecl(*(yyvsp[-2].pTypeDecl)));
            (yyval.pTypeDecl)->argTypes.back()->temporary ^= true;
        }
    }
    break;

  case 941: /* $@80: %empty  */
                                                          { yyextra->das_need_oxford_comma=false; }
    break;

  case 942: /* $@81: %empty  */
                                                                                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTuple(atvname);
        }
    }
    break;

  case 943: /* $@82: %empty  */
                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTupleEntries(atvname);
        }
    }
    break;

  case 944: /* $@83: %empty  */
                                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTupleEntries(atvname);
        }
    }
    break;

  case 945: /* tuple_alias_declaration: "tuple" optional_public_or_private_alias $@80 "name" $@81 open_block $@82 tuple_alias_type_list $@83 close_block  */
                  {
        auto vtype = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        vtype->alias = *(yyvsp[-6].s);
        vtype->at = tokAt(scanner,(yylsp[-6]));
        vtype->isPrivateAlias = !(yyvsp[-8].b);
        varDeclToTypeDecl(scanner, vtype, (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
        if ( !yyextra->g_Program->addAlias(vtype) ) {
            das_yyerror(scanner,"type alias is already defined "+*(yyvsp[-6].s),tokAt(scanner,(yylsp[-6])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTuple((yyvsp[-6].s)->c_str(),atvname);
        }
        delete (yyvsp[-6].s);
    }
    break;

  case 946: /* $@84: %empty  */
                                                            { yyextra->das_need_oxford_comma=false; }
    break;

  case 947: /* $@85: %empty  */
                                                                                                                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariant(atvname);
        }
    }
    break;

  case 948: /* $@86: %empty  */
                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariantEntries(atvname);
        }

    }
    break;

  case 949: /* $@87: %empty  */
                                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariantEntries(atvname);
        }
    }
    break;

  case 950: /* variant_alias_declaration: "variant" optional_public_or_private_alias $@84 "name" $@85 open_block $@86 variant_alias_type_list $@87 close_block  */
                  {
        auto vtype = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        vtype->alias = *(yyvsp[-6].s);
        vtype->at = tokAt(scanner,(yylsp[-6]));
        vtype->isPrivateAlias = !(yyvsp[-8].b);
        varDeclToTypeDecl(scanner, vtype, (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
        if ( !yyextra->g_Program->addAlias(vtype) ) {
            das_yyerror(scanner,"type alias is already defined "+*(yyvsp[-6].s),tokAt(scanner,(yylsp[-6])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariant((yyvsp[-6].s)->c_str(),atvname);
        }
        delete (yyvsp[-6].s);
    }
    break;

  case 951: /* $@88: %empty  */
                                                             { yyextra->das_need_oxford_comma=false; }
    break;

  case 952: /* $@89: %empty  */
                                                                                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfield(atvname);
        }
    }
    break;

  case 953: /* $@90: %empty  */
                                                            {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfieldEntries(atvname);
        }
    }
    break;

  case 954: /* $@91: %empty  */
                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-5]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntries(atvname);
        }
    }
    break;

  case 955: /* bitfield_alias_declaration: "bitfield" optional_public_or_private_alias $@88 "name" $@89 bitfield_basic_type_declaration open_block $@90 bitfield_alias_bits $@91 close_block  */
                  {
        auto btype = new TypeDecl((yyvsp[-5].type), tokAt(scanner,(yyloc)));
        btype->alias = *(yyvsp[-7].s);
        btype->at = tokAt(scanner,(yylsp[-7]));
        btype->isPrivateAlias = !(yyvsp[-9].b);
        for ( auto & p : *(yyvsp[-2].pNameExprList) ) {
            if ( !get<1>(p) ) {
                btype->argNames.push_back(get<0>(p));
            }
        }
        auto maxBits = btype->maxBitfieldBits();
        if ( btype->argNames.size()>maxBits ) {
            das_yyerror(scanner,"only " + to_string(maxBits) + " different bits are allowed in a bitfield",tokAt(scanner,(yylsp[-7])),
                CompilationError::exceeds_bitfield);
        }
        for ( auto & p : *(yyvsp[-2].pNameExprList) ) {
            if ( get<1>(p) ) {
                ast_globalBitfieldConst ( scanner, btype, (yyvsp[-9].b), get<0>(p), get<1>(p) );
            }
        }
        if ( !yyextra->g_Program->addAlias(btype) ) {
            das_yyerror(scanner,"type alias is already defined "+*(yyvsp[-7].s),tokAt(scanner,(yylsp[-7])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-7]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfield((yyvsp[-7].s)->c_str(),atvname);
        }
        delete (yyvsp[-7].s);
        delete (yyvsp[-2].pNameExprList);
    }
    break;

  case 956: /* make_decl: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 957: /* make_decl: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 958: /* make_decl: make_table_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 959: /* make_decl: array_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 960: /* make_decl: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 961: /* make_struct_fields: "name" copy_or_move expr  */
                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 962: /* make_struct_fields: "name" ":=" expr  */
                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 963: /* make_struct_fields: make_struct_fields ',' "name" copy_or_move expr  */
                                                                           {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 964: /* make_struct_fields: make_struct_fields ',' "name" ":=" expr  */
                                                                  {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 965: /* make_struct_fields: "$f" '(' expr ')' copy_or_move expr  */
                                                                   {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 966: /* make_struct_fields: "$f" '(' expr ')' ":=" expr  */
                                                          {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 967: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' copy_or_move expr  */
                                                                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 968: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' ":=" expr  */
                                                                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 969: /* make_variant_dim: %empty  */
       {
        (yyval.pExpression) = ast_makeStructToMakeVariant(nullptr, LineInfo());
    }
    break;

  case 970: /* make_variant_dim: make_struct_fields  */
                              {
        (yyval.pExpression) = ast_makeStructToMakeVariant((yyvsp[0].pMakeStruct), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 971: /* make_struct_single: make_struct_fields optional_comma  */
                                               {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 972: /* make_struct_dim: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 973: /* make_struct_dim: make_struct_dim "end of expression" make_struct_fields  */
                                                         {
        ((ExprMakeStruct *) (yyvsp[-2].pExpression))->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 974: /* make_struct_dim_list: '(' make_struct_fields ')'  */
                                        {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 975: /* make_struct_dim_list: make_struct_dim_list ',' '(' make_struct_fields ')'  */
                                                                     {
        ((ExprMakeStruct *) (yyvsp[-4].pExpression))->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-4].pExpression);
    }
    break;

  case 976: /* make_struct_dim_decl: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 977: /* make_struct_dim_decl: make_struct_dim_list optional_comma  */
                                                 {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 978: /* optional_make_struct_dim_decl: make_struct_dim_decl  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression);  }
    break;

  case 979: /* optional_make_struct_dim_decl: %empty  */
        {   (yyval.pExpression) = new ExprMakeStruct(); }
    break;

  case 980: /* optional_block: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 981: /* optional_block: "where" expr_block  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 994: /* use_initializer: %empty  */
                            { (yyval.b) = true; }
    break;

  case 995: /* use_initializer: "uninitialized"  */
                            { (yyval.b) = false; }
    break;

  case 996: /* make_struct_decl: "[[" type_declaration_no_options make_struct_dim optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                                {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-4]));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 997: /* make_struct_decl: "[[" type_declaration_no_options optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                           {
        auto msd = new ExprMakeStruct();
        msd->makeType = (yyvsp[-2].pTypeDecl);
        msd->block = (yyvsp[-1].pExpression);
        msd->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pExpression) = msd;
    }
    break;

  case 998: /* make_struct_decl: "[[" type_declaration_no_options '(' ')' optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                   {
        auto msd = new ExprMakeStruct();
        msd->makeType = (yyvsp[-4].pTypeDecl);
        msd->useInitializer = true;
        msd->block = (yyvsp[-1].pExpression);
        msd->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pExpression) = msd;
    }
    break;

  case 999: /* make_struct_decl: "[[" type_declaration_no_options '(' ')' make_struct_dim optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-5].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->useInitializer = true;
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-6]));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 1000: /* make_struct_decl: "[{" type_declaration_no_options make_struct_dim optional_block optional_trailing_delim_cur_sqr  */
                                                                                                                                {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-4]));
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-4])),"to_array_move");
        tam->arguments.push_back((yyvsp[-2].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1001: /* make_struct_decl: "[{" type_declaration_no_options '(' ')' make_struct_dim optional_block optional_trailing_delim_cur_sqr  */
                                                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-5].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->useInitializer = true;
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-6]));
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),"to_array_move");
        tam->arguments.push_back((yyvsp[-2].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1002: /* $@92: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1003: /* $@93: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 1004: /* make_struct_decl: "struct" '<' $@92 type_declaration_no_options '>' $@93 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                                {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1005: /* $@94: %empty  */
                            { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1006: /* $@95: %empty  */
                                                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 1007: /* make_struct_decl: "class" '<' $@94 type_declaration_no_options '>' $@95 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                               {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceClass = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1008: /* $@96: %empty  */
                               { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1009: /* $@97: %empty  */
                                                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1010: /* make_struct_decl: "variant" '<' $@96 variant_type_list '>' $@97 '(' use_initializer make_variant_dim ')'  */
                                                                                                                                                                                                                                                            {
        auto mkt = new TypeDecl(Type::tVariant, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1011: /* $@98: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1012: /* $@99: %empty  */
                                                                                                                                        { yyextra->das_arrow_depth --; }
    break;

  case 1013: /* make_struct_decl: "default" '<' $@98 type_declaration_no_options '>' $@99 use_initializer  */
                                                                                                                                                                                               {
        auto msd = new ExprMakeStruct();
        msd->at = tokAt(scanner,(yylsp[-6]));
        msd->makeType = (yyvsp[-3].pTypeDecl);
        msd->useInitializer = (yyvsp[0].b);
        msd->alwaysUseInitializer = true;
        (yyval.pExpression) = msd;
    }
    break;

  case 1014: /* make_tuple: expr  */
                  {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1015: /* make_tuple: expr "=>" expr  */
                                         {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yylsp[-1])));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 1016: /* make_tuple: make_tuple ',' expr  */
                                      {
        ExprMakeTuple * mt;
        if ( (yyvsp[-2].pExpression)->rtti_isMakeTuple() ) {
            mt = static_cast<ExprMakeTuple *>((yyvsp[-2].pExpression));
        } else {
            mt = new ExprMakeTuple(tokAt(scanner,(yylsp[-2])));
            mt->values.push_back((yyvsp[-2].pExpression));
        }
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 1017: /* make_map_tuple: expr "=>" expr  */
                                         {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yylsp[-1])));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 1018: /* make_map_tuple: expr  */
                 {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1019: /* make_tuple_call: "tuple" '(' expr_list optional_comma ')'  */
                                                                    {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yylsp[-4])));
        mkt->values = sequenceToList((yyvsp[-2].pExpression));
        mkt->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = mkt;
    }
    break;

  case 1020: /* $@100: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1021: /* $@101: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1022: /* make_tuple_call: "tuple" '<' $@100 tuple_type_list '>' $@101 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                     {
        auto mkt = new TypeDecl(Type::tTuple, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceTuple = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1023: /* make_dim: make_tuple  */
                        {
        auto mka = new ExprMakeArray();
        mka->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mka;
    }
    break;

  case 1024: /* make_dim: make_dim "end of expression" make_tuple  */
                                          {
        ((ExprMakeArray *) (yyvsp[-2].pExpression))->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 1025: /* make_dim_decl: '[' optional_expr_list ']'  */
                                                    {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-2])));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
            mka->gen2 = true;
            auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),"to_array_move");
            tam->arguments.push_back(mka);
            (yyval.pExpression) = tam;
        } else {
            auto mks = new ExprMakeStruct();
            mks->at = tokAt(scanner,(yylsp[-2]));
            mks->makeType = new TypeDecl(Type::tArray, mks->at);
            mks->makeType->firstType = new TypeDecl(Type::autoinfer, mks->at);
            mks->useInitializer = true;
            mks->alwaysUseInitializer = true;
            (yyval.pExpression) = mks;
        }
    }
    break;

  case 1026: /* make_dim_decl: "[[" type_declaration_no_options make_dim optional_trailing_semicolon_sqr_sqr  */
                                                                                                         {
        ((ExprMakeArray *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-2].pTypeDecl);
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1027: /* make_dim_decl: "[{" type_declaration_no_options make_dim optional_trailing_semicolon_cur_sqr  */
                                                                                                         {
        ((ExprMakeArray *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-2].pTypeDecl);
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-3]));
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1028: /* $@102: %empty  */
                                       { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1029: /* $@103: %empty  */
                                                                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 1030: /* make_dim_decl: "array" "struct" '<' $@102 type_declaration_no_options '>' $@103 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                                          {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-10]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-10])),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1031: /* $@104: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1032: /* $@105: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1033: /* make_dim_decl: "array" "tuple" '<' $@104 tuple_type_list '>' $@105 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                         {
        auto mkt = new TypeDecl(Type::tTuple, tokAt(scanner,(yylsp[-10])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-10]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceTuple = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-10])),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1034: /* $@106: %empty  */
                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1035: /* $@107: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 1036: /* make_dim_decl: "array" "variant" '<' $@106 variant_type_list '>' $@107 '(' make_variant_dim ')'  */
                                                                                                                                                                                                          {
        auto mkt = new TypeDecl(Type::tVariant, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-5].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-5].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-9])),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1037: /* make_dim_decl: "array" '(' expr_list optional_comma ')'  */
                                                                   {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-4])));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-4])),"to_array_move");
        tam->arguments.push_back(mka);
        (yyval.pExpression) = tam;
    }
    break;

  case 1038: /* $@108: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1039: /* $@109: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1040: /* make_dim_decl: "array" '<' $@108 type_declaration_no_options '>' $@109 '(' optional_expr_list ')'  */
                                                                                                                                                                                                            {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-8])));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = (yyvsp[-5].pTypeDecl);
            mka->gen2 = true;
            auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-8])),"to_array_move");
            tam->arguments.push_back(mka);
            (yyval.pExpression) = tam;
        } else {
            auto msd = new ExprMakeStruct();
            msd->at = tokAt(scanner,(yylsp[-8]));
            msd->makeType = new TypeDecl(Type::tArray, msd->at);
            msd->makeType->firstType = (yyvsp[-5].pTypeDecl);
            msd->at = tokAt(scanner,(yylsp[-5]));
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1041: /* make_dim_decl: "fixed_array" '(' expr_list optional_comma ')'  */
                                                                         {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-4])));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1042: /* $@110: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1043: /* $@111: %empty  */
                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1044: /* make_dim_decl: "fixed_array" '<' $@110 type_declaration_no_options '>' $@111 '(' expr_list optional_comma ')'  */
                                                                                                                                                                                                                        {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-9])));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = (yyvsp[-6].pTypeDecl);
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1045: /* make_table: make_map_tuple  */
                            {
        auto mka = new ExprMakeArray();
        mka->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mka;
    }
    break;

  case 1046: /* make_table: make_table "end of expression" make_map_tuple  */
                                                {
        ((ExprMakeArray *) (yyvsp[-2].pExpression))->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 1047: /* expr_map_tuple_list: make_map_tuple  */
                                {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1048: /* expr_map_tuple_list: expr_map_tuple_list ',' make_map_tuple  */
                                                                {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yylsp[-2])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 1049: /* make_table_decl: "begin of code block" optional_expr_map_tuple_list "end of code block"  */
                                                              {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-2])));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto mks = new ExprMakeStruct();
            mks->at = tokAt(scanner,(yylsp[-2]));
            mks->makeType = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
            mks->makeType->firstType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-2])));
            mks->makeType->secondType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
            mks->useInitializer = true;
            mks->alwaysUseInitializer = true;
            (yyval.pExpression) = mks;
        }
    }
    break;

  case 1050: /* make_table_decl: "{{" make_table optional_trailing_semicolon_cur_cur  */
                                                                          {
        auto mkt = new TypeDecl(Type::tFixedArray, tokAt(scanner,(yyloc)));
        mkt->fixedDim = TypeDecl::dimAuto;
        mkt->at = tokAt(scanner,(yylsp[-2]));
        mkt->firstType = new TypeDecl(Type::autoinfer, mkt->at);
        ((ExprMakeArray *)(yyvsp[-1].pExpression))->makeType = mkt;
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-2]));
        auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),"to_table_move");
        ttm->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = ttm;
    }
    break;

  case 1051: /* make_table_decl: "table" '(' optional_expr_map_tuple_list ')'  */
                                                                       {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-3])));
        mka->values = sequenceToList((yyvsp[-1].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),"to_table_move");
        ttm->arguments.push_back(mka);
        (yyval.pExpression) = ttm;
    }
    break;

  case 1052: /* make_table_decl: "table" '<' type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                 {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-6])));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = (yyvsp[-4].pTypeDecl);
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto msd = new ExprMakeStruct();
            msd->at = tokAt(scanner,(yylsp[-6]));
            msd->makeType = new TypeDecl(Type::tTable, msd->at);
            msd->makeType->firstType = (yyvsp[-4].pTypeDecl);
            msd->makeType->secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yylsp[-6])));
            msd->at = tokAt(scanner,(yylsp[-6]));
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1053: /* make_table_decl: "table" '<' type_declaration_no_options c_or_s type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                                                             {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-8])));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
            mka->makeType->argTypes.push_back((yyvsp[-6].pTypeDecl));
            mka->makeType->argTypes.push_back((yyvsp[-4].pTypeDecl));
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-8])),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto msd = new ExprMakeStruct();
            msd->at = tokAt(scanner,(yylsp[-8]));
            msd->makeType = new TypeDecl(Type::tTable, msd->at);
            msd->makeType->firstType = (yyvsp[-6].pTypeDecl);
            msd->makeType->secondType = (yyvsp[-4].pTypeDecl);
            msd->at = tokAt(scanner,(yylsp[-8]));
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1054: /* array_comprehension_where: %empty  */
                                    { (yyval.pExpression) = nullptr; }
    break;

  case 1055: /* array_comprehension_where: "end of expression" "where" expr  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1056: /* optional_comma: %empty  */
                { (yyval.b) = false; }
    break;

  case 1057: /* optional_comma: ','  */
                { (yyval.b) = true; }
    break;

  case 1058: /* array_comprehension: '[' "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']'  */
                                                                                                                                                    {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,false);
    }
    break;

  case 1059: /* array_comprehension: '[' "iterator" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']'  */
                                                                                                                                                                 {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),true,false);
    }
    break;

  case 1060: /* array_comprehension: "[[" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']' ']'  */
                                                                                                                                                            {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-8])),tokAt(scanner,(yylsp[-8])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-3].pExpression),(yyvsp[-2].pExpression),tokRangeAt(scanner,(yylsp[-3]),(yylsp[0])),true,false);
    }
    break;

  case 1061: /* array_comprehension: "[{" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where "end of code block" ']'  */
                                                                                                                                                            {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-8])),tokAt(scanner,(yylsp[-8])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-3].pExpression),(yyvsp[-2].pExpression),tokRangeAt(scanner,(yylsp[-3]),(yylsp[0])),false,false);
    }
    break;

  case 1062: /* array_comprehension: "begin of code block" "for" variable_name_with_pos_list "in" expr_list "end of expression" make_map_tuple array_comprehension_where "end of code block"  */
                                                                                                                                                              {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,true);
    }
    break;

  case 1063: /* array_comprehension: "{{" "for" variable_name_with_pos_list "in" expr_list "end of expression" make_map_tuple array_comprehension_where "end of code block" "end of code block"  */
                                                                                                                                                                    {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-8])),tokAt(scanner,(yylsp[-8])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-3].pExpression),(yyvsp[-2].pExpression),tokRangeAt(scanner,(yylsp[-3]),(yylsp[0])),true,true);
    }
    break;



      default: break;
    }
  /* User semantic actions sometimes alter yychar, and that requires
     that yytoken be updated with the new translation.  We take the
     approach of translating immediately before every use of yytoken.
     One alternative is translating here after every semantic action,
     but that translation would be missed if the semantic action invokes
     YYABORT, YYACCEPT, or YYERROR immediately after altering yychar or
     if it invokes YYBACKUP.  In the case of YYABORT or YYACCEPT, an
     incorrect destructor might then be invoked immediately.  In the
     case of YYERROR or YYBACKUP, subsequent parser actions might lead
     to an incorrect destructor call or verbose syntax error message
     before the lookahead is translated.  */
  YY_SYMBOL_PRINT ("-> $$ =", YY_CAST (yysymbol_kind_t, yyr1[yyn]), &yyval, &yyloc);

  YYPOPSTACK (yylen);
  yylen = 0;

  *++yyvsp = yyval;
  *++yylsp = yyloc;

  /* Now 'shift' the result of the reduction.  Determine what state
     that goes to, based on the state we popped back to and the rule
     number reduced by.  */
  {
    const int yylhs = yyr1[yyn] - YYNTOKENS;
    const int yyi = yypgoto[yylhs] + *yyssp;
    yystate = (0 <= yyi && yyi <= YYLAST && yycheck[yyi] == *yyssp
               ? yytable[yyi]
               : yydefgoto[yylhs]);
  }

  goto yynewstate;


/*--------------------------------------.
| yyerrlab -- here on detecting error.  |
`--------------------------------------*/
yyerrlab:
  /* Make sure we have latest lookahead translation.  See comments at
     user semantic actions for why this is necessary.  */
  yytoken = yychar == DAS_YYEMPTY ? YYSYMBOL_YYEMPTY : YYTRANSLATE (yychar);
  /* If not already recovering from an error, report this error.  */
  if (!yyerrstatus)
    {
      ++yynerrs;
      {
        yypcontext_t yyctx
          = {yyssp, yytoken, &yylloc};
        char const *yymsgp = YY_("syntax error");
        int yysyntax_error_status;
        yysyntax_error_status = yysyntax_error (&yymsg_alloc, &yymsg, &yyctx);
        if (yysyntax_error_status == 0)
          yymsgp = yymsg;
        else if (yysyntax_error_status == -1)
          {
            if (yymsg != yymsgbuf)
              YYSTACK_FREE (yymsg);
            yymsg = YY_CAST (char *,
                             YYSTACK_ALLOC (YY_CAST (YYSIZE_T, yymsg_alloc)));
            if (yymsg)
              {
                yysyntax_error_status
                  = yysyntax_error (&yymsg_alloc, &yymsg, &yyctx);
                yymsgp = yymsg;
              }
            else
              {
                yymsg = yymsgbuf;
                yymsg_alloc = sizeof yymsgbuf;
                yysyntax_error_status = YYENOMEM;
              }
          }
        yyerror (&yylloc, scanner, yymsgp);
        if (yysyntax_error_status == YYENOMEM)
          YYNOMEM;
      }
    }

  yyerror_range[1] = yylloc;
  if (yyerrstatus == 3)
    {
      /* If just tried and failed to reuse lookahead token after an
         error, discard it.  */

      if (yychar <= DAS_YYEOF)
        {
          /* Return failure if at end of input.  */
          if (yychar == DAS_YYEOF)
            YYABORT;
        }
      else
        {
          yydestruct ("Error: discarding",
                      yytoken, &yylval, &yylloc, scanner);
          yychar = DAS_YYEMPTY;
        }
    }

  /* Else will try to reuse lookahead token after shifting the error
     token.  */
  goto yyerrlab1;


/*---------------------------------------------------.
| yyerrorlab -- error raised explicitly by YYERROR.  |
`---------------------------------------------------*/
yyerrorlab:
  /* Pacify compilers when the user code never invokes YYERROR and the
     label yyerrorlab therefore never appears in user code.  */
  if (0)
    YYERROR;
  ++yynerrs;

  /* Do not reclaim the symbols of the rule whose action triggered
     this YYERROR.  */
  YYPOPSTACK (yylen);
  yylen = 0;
  YY_STACK_PRINT (yyss, yyssp);
  yystate = *yyssp;
  goto yyerrlab1;


/*-------------------------------------------------------------.
| yyerrlab1 -- common code for both syntax error and YYERROR.  |
`-------------------------------------------------------------*/
yyerrlab1:
  yyerrstatus = 3;      /* Each real token shifted decrements this.  */

  /* Pop stack until we find a state that shifts the error token.  */
  for (;;)
    {
      yyn = yypact[yystate];
      if (!yypact_value_is_default (yyn))
        {
          yyn += YYSYMBOL_YYerror;
          if (0 <= yyn && yyn <= YYLAST && yycheck[yyn] == YYSYMBOL_YYerror)
            {
              yyn = yytable[yyn];
              if (0 < yyn)
                break;
            }
        }

      /* Pop the current state because it cannot handle the error token.  */
      if (yyssp == yyss)
        YYABORT;

      yyerror_range[1] = *yylsp;
      yydestruct ("Error: popping",
                  YY_ACCESSING_SYMBOL (yystate), yyvsp, yylsp, scanner);
      YYPOPSTACK (1);
      yystate = *yyssp;
      YY_STACK_PRINT (yyss, yyssp);
    }

  YY_IGNORE_MAYBE_UNINITIALIZED_BEGIN
  *++yyvsp = yylval;
  YY_IGNORE_MAYBE_UNINITIALIZED_END

  yyerror_range[2] = yylloc;
  ++yylsp;
  YYLLOC_DEFAULT (*yylsp, yyerror_range, 2);

  /* Shift the error token.  */
  YY_SYMBOL_PRINT ("Shifting", YY_ACCESSING_SYMBOL (yyn), yyvsp, yylsp);

  yystate = yyn;
  goto yynewstate;


/*-------------------------------------.
| yyacceptlab -- YYACCEPT comes here.  |
`-------------------------------------*/
yyacceptlab:
  yyresult = 0;
  goto yyreturnlab;


/*-----------------------------------.
| yyabortlab -- YYABORT comes here.  |
`-----------------------------------*/
yyabortlab:
  yyresult = 1;
  goto yyreturnlab;


/*-----------------------------------------------------------.
| yyexhaustedlab -- YYNOMEM (memory exhaustion) comes here.  |
`-----------------------------------------------------------*/
yyexhaustedlab:
  yyerror (&yylloc, scanner, YY_("memory exhausted"));
  yyresult = 2;
  goto yyreturnlab;


/*----------------------------------------------------------.
| yyreturnlab -- parsing is finished, clean up and return.  |
`----------------------------------------------------------*/
yyreturnlab:
  if (yychar != DAS_YYEMPTY)
    {
      /* Make sure we have latest lookahead translation.  See comments at
         user semantic actions for why this is necessary.  */
      yytoken = YYTRANSLATE (yychar);
      yydestruct ("Cleanup: discarding lookahead",
                  yytoken, &yylval, &yylloc, scanner);
    }
  /* Do not reclaim the symbols of the rule whose action triggered
     this YYABORT or YYACCEPT.  */
  YYPOPSTACK (yylen);
  YY_STACK_PRINT (yyss, yyssp);
  while (yyssp != yyss)
    {
      yydestruct ("Cleanup: popping",
                  YY_ACCESSING_SYMBOL (+*yyssp), yyvsp, yylsp, scanner);
      YYPOPSTACK (1);
    }
#ifndef yyoverflow
  if (yyss != yyssa)
    YYSTACK_FREE (yyss);
#endif
  if (yymsg != yymsgbuf)
    YYSTACK_FREE (yymsg);
  return yyresult;
}



void das_yyfatalerror ( DAS_YYLTYPE * lloc, yyscan_t scanner, const string & error, CompilationError cerr ) {
    yyextra->g_Program->error(error,"","",LineInfo(yyextra->g_FileAccessStack.back(),
        lloc->first_column,lloc->first_line,lloc->last_column,lloc->last_line),cerr);
}

void das_yyerror ( DAS_YYLTYPE * lloc, yyscan_t scanner, const string & error ) {
    if ( !yyextra->das_suppress_errors ) {
        yyextra->g_Program->error(error,"","",LineInfo(yyextra->g_FileAccessStack.back(),
            lloc->first_column,lloc->first_line,lloc->last_column,lloc->last_line),
                CompilationError::invalid_expression);
    }
}

LineInfo tokAt ( yyscan_t scanner, const struct DAS_YYLTYPE & li ) {
    return LineInfo(yyextra->g_FileAccessStack.back(),
        li.first_column,li.first_line,
        li.last_column,li.last_line);
}

LineInfo tokRangeAt ( yyscan_t scanner, const struct DAS_YYLTYPE & li, const struct DAS_YYLTYPE & lie ) {
    return LineInfo(yyextra->g_FileAccessStack.back(),
        li.first_column,li.first_line,
        lie.last_column,lie.last_line);
}

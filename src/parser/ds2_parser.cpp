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
#define YYSTYPE         DAS2_YYSTYPE
#define YYLTYPE         DAS2_YYLTYPE
/* Substitute the variable and function names.  */
#define yyparse         das2_yyparse
#define yylex           das2_yylex
#define yyerror         das2_yyerror
#define yydebug         das2_yydebug
#define yynerrs         das2_yynerrs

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

    union DAS2_YYSTYPE;
    struct DAS2_YYLTYPE;

    #define YY_NO_UNISTD_H
    #include "lex2.yy.h"

    #define yyalloc das2_yyalloc
    #define yypcontext_t das2_yypcontext_t
    #define yysymbol_kind_t das2_yysymbol_kind_t

    void das2_yyerror ( DAS2_YYLTYPE * lloc, yyscan_t scanner, const string & error );
    void das2_yyfatalerror ( DAS2_YYLTYPE * lloc, yyscan_t scanner, const string & error, CompilationError cerr );
    int yylex ( DAS2_YYSTYPE *lvalp, DAS2_YYLTYPE *llocp, yyscan_t scanner );
    void yybegin ( const char * str );

    void das2_yybegin_reader ( yyscan_t yyscanner );
    void das2_yyend_reader ( yyscan_t yyscanner );
    void das2_accept_sequence ( yyscan_t yyscanner, const char * seq, size_t seqLen, int lineNo, FileInfo * info, const LineInfo & macroAt );
    void das2_strfmt ( yyscan_t yyscanner );

    namespace das { class Module; }
    void das2_collect_keywords ( das::Module * mod, yyscan_t yyscanner );

    #undef yyextra
    #define yyextra (*((das::DasParserState **)(scanner)))

    #define DAS2_LOC_EMPTY(L) ((L).first_line == (L).last_line && (L).first_column == (L).last_column)
    #define YYLLOC_DEFAULT(Current, Rhs, N) do {                                        \
        int lo_ = 1, hi_ = int(N);                                                      \
        while ( lo_ < hi_ && DAS2_LOC_EMPTY(YYRHSLOC(Rhs, lo_)) ) lo_++;                \
        while ( hi_ > lo_ && DAS2_LOC_EMPTY(YYRHSLOC(Rhs, hi_)) ) hi_--;                \
        if ( N ) {                                                                      \
            (Current).first_line   = YYRHSLOC(Rhs, lo_).first_line;                     \
            (Current).first_column = YYRHSLOC(Rhs, lo_).first_column;                   \
            (Current).last_line    = YYRHSLOC(Rhs, hi_).last_line;                      \
            (Current).last_column  = YYRHSLOC(Rhs, hi_).last_column;                    \
        } else {                                                                        \
            (Current).first_line   = (Current).last_line   = YYRHSLOC(Rhs, 0).last_line;    \
            (Current).first_column = (Current).last_column = YYRHSLOC(Rhs, 0).last_column;  \
        }                                                                               \
    } while (0)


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

#include "ds2_parser.hpp"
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
  YYSYMBOL_NOTDOT = 170,                   /* "!."  */
  YYSYMBOL_NOTQDOT = 171,                  /* "!?."  */
  YYSYMBOL_NOTBRA = 172,                   /* "!["  */
  YYSYMBOL_NOTQBRA = 173,                  /* "!?["  */
  YYSYMBOL_NOTQQ = 174,                    /* "!??"  */
  YYSYMBOL_NOTEQUEQU = 175,                /* "!=="  */
  YYSYMBOL_NOTLARROW = 176,                /* "!<-"  */
  YYSYMBOL_NOTCLONEEQU = 177,              /* "!:="  */
  YYSYMBOL_NOTIS = 178,                    /* "!is"  */
  YYSYMBOL_NOTAS = 179,                    /* "!as"  */
  YYSYMBOL_NOTQAS = 180,                   /* "!?as"  */
  YYSYMBOL_LPIPE = 181,                    /* "<|"  */
  YYSYMBOL_RPIPE = 182,                    /* "|>"  */
  YYSYMBOL_CLONEEQU = 183,                 /* ":="  */
  YYSYMBOL_ROTL = 184,                     /* "<<<"  */
  YYSYMBOL_ROTR = 185,                     /* ">>>"  */
  YYSYMBOL_ROTLEQU = 186,                  /* "<<<="  */
  YYSYMBOL_ROTREQU = 187,                  /* ">>>="  */
  YYSYMBOL_MAPTO = 188,                    /* "=>"  */
  YYSYMBOL_DOUBLE_AT = 189,                /* "@@"  */
  YYSYMBOL_AT_FIELD = 190,                 /* "@field"  */
  YYSYMBOL_COLCOL = 191,                   /* "::"  */
  YYSYMBOL_ANDAND = 192,                   /* "&&"  */
  YYSYMBOL_OROR = 193,                     /* "||"  */
  YYSYMBOL_XORXOR = 194,                   /* "^^"  */
  YYSYMBOL_ANDANDEQU = 195,                /* "&&="  */
  YYSYMBOL_OROREQU = 196,                  /* "||="  */
  YYSYMBOL_XORXOREQU = 197,                /* "^^="  */
  YYSYMBOL_DOTDOT = 198,                   /* ".."  */
  YYSYMBOL_MTAG_E = 199,                   /* "$$"  */
  YYSYMBOL_MTAG_I = 200,                   /* "$i"  */
  YYSYMBOL_MTAG_V = 201,                   /* "$v"  */
  YYSYMBOL_MTAG_B = 202,                   /* "$b"  */
  YYSYMBOL_MTAG_A = 203,                   /* "$a"  */
  YYSYMBOL_MTAG_T = 204,                   /* "$t"  */
  YYSYMBOL_MTAG_C = 205,                   /* "$c"  */
  YYSYMBOL_MTAG_F = 206,                   /* "$f"  */
  YYSYMBOL_MTAG_DOTDOTDOT = 207,           /* "..."  */
  YYSYMBOL_INTEGER = 208,                  /* "integer constant"  */
  YYSYMBOL_LONG_INTEGER = 209,             /* "long integer constant"  */
  YYSYMBOL_LONG_INTEGER_MIN = 210,         /* "int64 minimum magnitude (requires minus)"  */
  YYSYMBOL_UNSIGNED_INTEGER = 211,         /* "unsigned integer constant"  */
  YYSYMBOL_UNSIGNED_LONG_INTEGER = 212,    /* "unsigned long integer constant"  */
  YYSYMBOL_UNSIGNED_INT8 = 213,            /* "unsigned int8 constant"  */
  YYSYMBOL_DAS_FLOAT = 214,                /* "floating point constant"  */
  YYSYMBOL_DAS_FLOAT16_CONST = 215,        /* "float16 constant"  */
  YYSYMBOL_DOUBLE = 216,                   /* "double constant"  */
  YYSYMBOL_NAME = 217,                     /* "name"  */
  YYSYMBOL_DAS_EMIT_COMMA = 218,           /* "new line, comma"  */
  YYSYMBOL_DAS_EMIT_SEMICOLON = 219,       /* "new line, semicolon"  */
  YYSYMBOL_BEGIN_STRING = 220,             /* "start of the string"  */
  YYSYMBOL_STRING_CHARACTER = 221,         /* STRING_CHARACTER  */
  YYSYMBOL_STRING_CHARACTER_ESC = 222,     /* STRING_CHARACTER_ESC  */
  YYSYMBOL_END_STRING = 223,               /* "end of the string"  */
  YYSYMBOL_BEGIN_STRING_EXPR = 224,        /* "{"  */
  YYSYMBOL_END_STRING_EXPR = 225,          /* "}"  */
  YYSYMBOL_END_OF_READ = 226,              /* "end of failed eader macro"  */
  YYSYMBOL_227_ = 227,                     /* ','  */
  YYSYMBOL_228_ = 228,                     /* '='  */
  YYSYMBOL_229_ = 229,                     /* '?'  */
  YYSYMBOL_230_ = 230,                     /* ':'  */
  YYSYMBOL_231_ = 231,                     /* '|'  */
  YYSYMBOL_232_ = 232,                     /* '^'  */
  YYSYMBOL_233_ = 233,                     /* '&'  */
  YYSYMBOL_234_ = 234,                     /* '<'  */
  YYSYMBOL_235_ = 235,                     /* '>'  */
  YYSYMBOL_236_ = 236,                     /* '-'  */
  YYSYMBOL_237_ = 237,                     /* '+'  */
  YYSYMBOL_238_ = 238,                     /* '*'  */
  YYSYMBOL_239_ = 239,                     /* '/'  */
  YYSYMBOL_240_ = 240,                     /* '%'  */
  YYSYMBOL_UNARY_MINUS = 241,              /* UNARY_MINUS  */
  YYSYMBOL_UNARY_PLUS = 242,               /* UNARY_PLUS  */
  YYSYMBOL_243_ = 243,                     /* '~'  */
  YYSYMBOL_244_ = 244,                     /* '!'  */
  YYSYMBOL_PRE_INC = 245,                  /* PRE_INC  */
  YYSYMBOL_PRE_DEC = 246,                  /* PRE_DEC  */
  YYSYMBOL_LLPIPE = 247,                   /* LLPIPE  */
  YYSYMBOL_POST_INC = 248,                 /* POST_INC  */
  YYSYMBOL_POST_DEC = 249,                 /* POST_DEC  */
  YYSYMBOL_DEREF = 250,                    /* DEREF  */
  YYSYMBOL_251_ = 251,                     /* '.'  */
  YYSYMBOL_252_ = 252,                     /* '['  */
  YYSYMBOL_253_ = 253,                     /* ']'  */
  YYSYMBOL_254_ = 254,                     /* '('  */
  YYSYMBOL_255_ = 255,                     /* ')'  */
  YYSYMBOL_256_ = 256,                     /* '$'  */
  YYSYMBOL_257_ = 257,                     /* '@'  */
  YYSYMBOL_258_ = 258,                     /* ';'  */
  YYSYMBOL_259_ = 259,                     /* '{'  */
  YYSYMBOL_260_ = 260,                     /* '}'  */
  YYSYMBOL_261_ = 261,                     /* '#'  */
  YYSYMBOL_YYACCEPT = 262,                 /* $accept  */
  YYSYMBOL_program = 263,                  /* program  */
  YYSYMBOL_COMMA = 264,                    /* COMMA  */
  YYSYMBOL_SEMICOLON = 265,                /* SEMICOLON  */
  YYSYMBOL_top_level_reader_macro = 266,   /* top_level_reader_macro  */
  YYSYMBOL_optional_public_or_private_module = 267, /* optional_public_or_private_module  */
  YYSYMBOL_module_name = 268,              /* module_name  */
  YYSYMBOL_optional_not_required = 269,    /* optional_not_required  */
  YYSYMBOL_module_declaration = 270,       /* module_declaration  */
  YYSYMBOL_character_sequence = 271,       /* character_sequence  */
  YYSYMBOL_string_constant = 272,          /* string_constant  */
  YYSYMBOL_format_string = 273,            /* format_string  */
  YYSYMBOL_optional_format_string = 274,   /* optional_format_string  */
  YYSYMBOL_275_1 = 275,                    /* $@1  */
  YYSYMBOL_string_builder_body = 276,      /* string_builder_body  */
  YYSYMBOL_string_builder = 277,           /* string_builder  */
  YYSYMBOL_reader_character_sequence = 278, /* reader_character_sequence  */
  YYSYMBOL_expr_reader = 279,              /* expr_reader  */
  YYSYMBOL_280_2 = 280,                    /* $@2  */
  YYSYMBOL_options_declaration = 281,      /* options_declaration  */
  YYSYMBOL_require_declaration = 282,      /* require_declaration  */
  YYSYMBOL_require_name_piece = 283,       /* require_name_piece  */
  YYSYMBOL_require_module_name = 284,      /* require_module_name  */
  YYSYMBOL_optional_require_guard = 285,   /* optional_require_guard  */
  YYSYMBOL_require_module = 286,           /* require_module  */
  YYSYMBOL_is_public_module = 287,         /* is_public_module  */
  YYSYMBOL_expect_declaration = 288,       /* expect_declaration  */
  YYSYMBOL_expect_list = 289,              /* expect_list  */
  YYSYMBOL_expect_error = 290,             /* expect_error  */
  YYSYMBOL_expression_label = 291,         /* expression_label  */
  YYSYMBOL_expression_goto = 292,          /* expression_goto  */
  YYSYMBOL_elif_or_static_elif = 293,      /* elif_or_static_elif  */
  YYSYMBOL_emit_semis = 294,               /* emit_semis  */
  YYSYMBOL_optional_emit_semis = 295,      /* optional_emit_semis  */
  YYSYMBOL_expression_else = 296,          /* expression_else  */
  YYSYMBOL_expression_final_else = 297,    /* expression_final_else  */
  YYSYMBOL_298_3 = 298,                    /* $@3  */
  YYSYMBOL_expression_elifs = 299,         /* expression_elifs  */
  YYSYMBOL_300_4 = 300,                    /* $@4  */
  YYSYMBOL_if_or_static_if = 301,          /* if_or_static_if  */
  YYSYMBOL_expression_else_one_liner = 302, /* expression_else_one_liner  */
  YYSYMBOL_expression_if_one_liner = 303,  /* expression_if_one_liner  */
  YYSYMBOL_semis = 304,                    /* semis  */
  YYSYMBOL_optional_semis = 305,           /* optional_semis  */
  YYSYMBOL_expression_if_block = 306,      /* expression_if_block  */
  YYSYMBOL_307_5 = 307,                    /* $@5  */
  YYSYMBOL_308_6 = 308,                    /* $@6  */
  YYSYMBOL_309_7 = 309,                    /* $@7  */
  YYSYMBOL_expression_else_block = 310,    /* expression_else_block  */
  YYSYMBOL_311_8 = 311,                    /* $@8  */
  YYSYMBOL_312_9 = 312,                    /* $@9  */
  YYSYMBOL_313_10 = 313,                   /* $@10  */
  YYSYMBOL_expression_if_then_else = 314,  /* expression_if_then_else  */
  YYSYMBOL_315_11 = 315,                   /* $@11  */
  YYSYMBOL_316_12 = 316,                   /* $@12  */
  YYSYMBOL_expression_if_then_else_oneliner = 317, /* expression_if_then_else_oneliner  */
  YYSYMBOL_for_variable_name_with_pos_list = 318, /* for_variable_name_with_pos_list  */
  YYSYMBOL_expression_for_loop = 319,      /* expression_for_loop  */
  YYSYMBOL_320_13 = 320,                   /* $@13  */
  YYSYMBOL_expression_unsafe = 321,        /* expression_unsafe  */
  YYSYMBOL_expression_while_loop = 322,    /* expression_while_loop  */
  YYSYMBOL_323_14 = 323,                   /* $@14  */
  YYSYMBOL_with_keyword_on = 324,          /* with_keyword_on  */
  YYSYMBOL_expression_with = 325,          /* expression_with  */
  YYSYMBOL_expression_with_alias = 326,    /* expression_with_alias  */
  YYSYMBOL_annotation_argument_value = 327, /* annotation_argument_value  */
  YYSYMBOL_annotation_argument_value_list = 328, /* annotation_argument_value_list  */
  YYSYMBOL_annotation_argument_name = 329, /* annotation_argument_name  */
  YYSYMBOL_annotation_argument = 330,      /* annotation_argument  */
  YYSYMBOL_annotation_argument_list = 331, /* annotation_argument_list  */
  YYSYMBOL_metadata_argument_list = 332,   /* metadata_argument_list  */
  YYSYMBOL_optional_for_annotations = 333, /* optional_for_annotations  */
  YYSYMBOL_annotation_declaration_name = 334, /* annotation_declaration_name  */
  YYSYMBOL_annotation_declaration_basic = 335, /* annotation_declaration_basic  */
  YYSYMBOL_annotation_declaration = 336,   /* annotation_declaration  */
  YYSYMBOL_annotation_list = 337,          /* annotation_list  */
  YYSYMBOL_optional_annotation_list = 338, /* optional_annotation_list  */
  YYSYMBOL_optional_annotation_list_with_emit_semis = 339, /* optional_annotation_list_with_emit_semis  */
  YYSYMBOL_optional_function_argument_list = 340, /* optional_function_argument_list  */
  YYSYMBOL_optional_function_type = 341,   /* optional_function_type  */
  YYSYMBOL_function_name = 342,            /* function_name  */
  YYSYMBOL_das_type_name = 343,            /* das_type_name  */
  YYSYMBOL_optional_template = 344,        /* optional_template  */
  YYSYMBOL_global_function_declaration = 345, /* global_function_declaration  */
  YYSYMBOL_optional_public_or_private_function = 346, /* optional_public_or_private_function  */
  YYSYMBOL_function_declaration_header = 347, /* function_declaration_header  */
  YYSYMBOL_function_declaration = 348,     /* function_declaration  */
  YYSYMBOL_349_15 = 349,                   /* $@15  */
  YYSYMBOL_expression_block_finally = 350, /* expression_block_finally  */
  YYSYMBOL_351_16 = 351,                   /* $@16  */
  YYSYMBOL_352_17 = 352,                   /* $@17  */
  YYSYMBOL_expression_block = 353,         /* expression_block  */
  YYSYMBOL_354_18 = 354,                   /* $@18  */
  YYSYMBOL_355_19 = 355,                   /* $@19  */
  YYSYMBOL_expr_call_pipe_no_bracket = 356, /* expr_call_pipe_no_bracket  */
  YYSYMBOL_expression_any = 357,           /* expression_any  */
  YYSYMBOL_358_20 = 358,                   /* $@20  */
  YYSYMBOL_359_21 = 359,                   /* $@21  */
  YYSYMBOL_expressions = 360,              /* expressions  */
  YYSYMBOL_optional_expr_list = 361,       /* optional_expr_list  */
  YYSYMBOL_optional_expr_map_tuple_list = 362, /* optional_expr_map_tuple_list  */
  YYSYMBOL_type_declaration_no_options_list = 363, /* type_declaration_no_options_list  */
  YYSYMBOL_name_in_namespace = 364,        /* name_in_namespace  */
  YYSYMBOL_expression_delete = 365,        /* expression_delete  */
  YYSYMBOL_new_type_declaration = 366,     /* new_type_declaration  */
  YYSYMBOL_367_22 = 367,                   /* $@22  */
  YYSYMBOL_368_23 = 368,                   /* $@23  */
  YYSYMBOL_expr_new = 369,                 /* expr_new  */
  YYSYMBOL_expression_break = 370,         /* expression_break  */
  YYSYMBOL_expression_continue = 371,      /* expression_continue  */
  YYSYMBOL_expression_return = 372,        /* expression_return  */
  YYSYMBOL_expression_yield = 373,         /* expression_yield  */
  YYSYMBOL_expression_try_catch = 374,     /* expression_try_catch  */
  YYSYMBOL_kwd_let_var_or_nothing = 375,   /* kwd_let_var_or_nothing  */
  YYSYMBOL_kwd_let = 376,                  /* kwd_let  */
  YYSYMBOL_optional_in_scope = 377,        /* optional_in_scope  */
  YYSYMBOL_tuple_expansion = 378,          /* tuple_expansion  */
  YYSYMBOL_tuple_expansion_variable_declaration = 379, /* tuple_expansion_variable_declaration  */
  YYSYMBOL_expression_let = 380,           /* expression_let  */
  YYSYMBOL_expr_cast = 381,                /* expr_cast  */
  YYSYMBOL_382_24 = 382,                   /* $@24  */
  YYSYMBOL_383_25 = 383,                   /* $@25  */
  YYSYMBOL_384_26 = 384,                   /* $@26  */
  YYSYMBOL_385_27 = 385,                   /* $@27  */
  YYSYMBOL_386_28 = 386,                   /* $@28  */
  YYSYMBOL_387_29 = 387,                   /* $@29  */
  YYSYMBOL_expr_type_decl = 388,           /* expr_type_decl  */
  YYSYMBOL_389_30 = 389,                   /* $@30  */
  YYSYMBOL_390_31 = 390,                   /* $@31  */
  YYSYMBOL_expr_type_info = 391,           /* expr_type_info  */
  YYSYMBOL_expr_list = 392,                /* expr_list  */
  YYSYMBOL_block_or_simple_block = 393,    /* block_or_simple_block  */
  YYSYMBOL_block_or_lambda = 394,          /* block_or_lambda  */
  YYSYMBOL_capture_entry = 395,            /* capture_entry  */
  YYSYMBOL_capture_list = 396,             /* capture_list  */
  YYSYMBOL_optional_capture_list = 397,    /* optional_capture_list  */
  YYSYMBOL_expr_full_block = 398,          /* expr_full_block  */
  YYSYMBOL_expr_full_block_assumed_piped = 399, /* expr_full_block_assumed_piped  */
  YYSYMBOL_expr_numeric_const = 400,       /* expr_numeric_const  */
  YYSYMBOL_expr_assign_no_bracket = 401,   /* expr_assign_no_bracket  */
  YYSYMBOL_expr_named_call = 402,          /* expr_named_call  */
  YYSYMBOL_expr_method_call_no_bracket = 403, /* expr_method_call_no_bracket  */
  YYSYMBOL_func_addr_name = 404,           /* func_addr_name  */
  YYSYMBOL_func_addr_expr = 405,           /* func_addr_expr  */
  YYSYMBOL_406_32 = 406,                   /* $@32  */
  YYSYMBOL_407_33 = 407,                   /* $@33  */
  YYSYMBOL_408_34 = 408,                   /* $@34  */
  YYSYMBOL_409_35 = 409,                   /* $@35  */
  YYSYMBOL_expr_field_no_bracket = 410,    /* expr_field_no_bracket  */
  YYSYMBOL_411_36 = 411,                   /* $@36  */
  YYSYMBOL_412_37 = 412,                   /* $@37  */
  YYSYMBOL_expr_call = 413,                /* expr_call  */
  YYSYMBOL_expr = 414,                     /* expr  */
  YYSYMBOL_expr_no_bracket = 415,          /* expr_no_bracket  */
  YYSYMBOL_416_38 = 416,                   /* $@38  */
  YYSYMBOL_417_39 = 417,                   /* $@39  */
  YYSYMBOL_418_40 = 418,                   /* $@40  */
  YYSYMBOL_419_41 = 419,                   /* $@41  */
  YYSYMBOL_420_42 = 420,                   /* $@42  */
  YYSYMBOL_421_43 = 421,                   /* $@43  */
  YYSYMBOL_422_44 = 422,                   /* $@44  */
  YYSYMBOL_423_45 = 423,                   /* $@45  */
  YYSYMBOL_424_46 = 424,                   /* $@46  */
  YYSYMBOL_425_47 = 425,                   /* $@47  */
  YYSYMBOL_426_48 = 426,                   /* $@48  */
  YYSYMBOL_427_49 = 427,                   /* $@49  */
  YYSYMBOL_428_50 = 428,                   /* $@50  */
  YYSYMBOL_429_51 = 429,                   /* $@51  */
  YYSYMBOL_expr_generator = 430,           /* expr_generator  */
  YYSYMBOL_expr_mtag_no_bracket = 431,     /* expr_mtag_no_bracket  */
  YYSYMBOL_optional_field_annotation = 432, /* optional_field_annotation  */
  YYSYMBOL_optional_override = 433,        /* optional_override  */
  YYSYMBOL_optional_constant = 434,        /* optional_constant  */
  YYSYMBOL_optional_public_or_private_member_variable = 435, /* optional_public_or_private_member_variable  */
  YYSYMBOL_optional_static_member_variable = 436, /* optional_static_member_variable  */
  YYSYMBOL_structure_variable_declaration = 437, /* structure_variable_declaration  */
  YYSYMBOL_struct_variable_declaration_list = 438, /* struct_variable_declaration_list  */
  YYSYMBOL_439_52 = 439,                   /* $@52  */
  YYSYMBOL_440_53 = 440,                   /* $@53  */
  YYSYMBOL_441_54 = 441,                   /* $@54  */
  YYSYMBOL_function_argument_declaration_no_type = 442, /* function_argument_declaration_no_type  */
  YYSYMBOL_function_argument_declaration_type = 443, /* function_argument_declaration_type  */
  YYSYMBOL_function_argument_list = 444,   /* function_argument_list  */
  YYSYMBOL_tuple_type = 445,               /* tuple_type  */
  YYSYMBOL_tuple_type_list = 446,          /* tuple_type_list  */
  YYSYMBOL_tuple_alias_type_list = 447,    /* tuple_alias_type_list  */
  YYSYMBOL_variant_type = 448,             /* variant_type  */
  YYSYMBOL_variant_type_list = 449,        /* variant_type_list  */
  YYSYMBOL_variant_alias_type_list = 450,  /* variant_alias_type_list  */
  YYSYMBOL_copy_or_move = 451,             /* copy_or_move  */
  YYSYMBOL_variable_declaration_no_type = 452, /* variable_declaration_no_type  */
  YYSYMBOL_variable_declaration_type = 453, /* variable_declaration_type  */
  YYSYMBOL_variable_declaration = 454,     /* variable_declaration  */
  YYSYMBOL_copy_or_move_or_clone = 455,    /* copy_or_move_or_clone  */
  YYSYMBOL_optional_ref = 456,             /* optional_ref  */
  YYSYMBOL_let_variable_name_with_pos_list = 457, /* let_variable_name_with_pos_list  */
  YYSYMBOL_global_let_variable_name_with_pos_list = 458, /* global_let_variable_name_with_pos_list  */
  YYSYMBOL_variable_declaration_list = 459, /* variable_declaration_list  */
  YYSYMBOL_let_variable_declaration = 460, /* let_variable_declaration  */
  YYSYMBOL_global_let_variable_declaration = 461, /* global_let_variable_declaration  */
  YYSYMBOL_optional_shared = 462,          /* optional_shared  */
  YYSYMBOL_optional_public_or_private_variable = 463, /* optional_public_or_private_variable  */
  YYSYMBOL_global_variable_declaration_list = 464, /* global_variable_declaration_list  */
  YYSYMBOL_465_55 = 465,                   /* $@55  */
  YYSYMBOL_global_let = 466,               /* global_let  */
  YYSYMBOL_467_56 = 467,                   /* $@56  */
  YYSYMBOL_enum_expression = 468,          /* enum_expression  */
  YYSYMBOL_commas = 469,                   /* commas  */
  YYSYMBOL_enum_list = 470,                /* enum_list  */
  YYSYMBOL_optional_public_or_private_alias = 471, /* optional_public_or_private_alias  */
  YYSYMBOL_single_alias = 472,             /* single_alias  */
  YYSYMBOL_473_57 = 473,                   /* $@57  */
  YYSYMBOL_alias_declaration = 474,        /* alias_declaration  */
  YYSYMBOL_distinct_alias = 475,           /* distinct_alias  */
  YYSYMBOL_476_58 = 476,                   /* $@58  */
  YYSYMBOL_optional_public_or_private_enum = 477, /* optional_public_or_private_enum  */
  YYSYMBOL_enum_name = 478,                /* enum_name  */
  YYSYMBOL_optional_enum_basic_type_declaration = 479, /* optional_enum_basic_type_declaration  */
  YYSYMBOL_optional_commas = 480,          /* optional_commas  */
  YYSYMBOL_emit_commas = 481,              /* emit_commas  */
  YYSYMBOL_optional_emit_commas = 482,     /* optional_emit_commas  */
  YYSYMBOL_enum_declaration = 483,         /* enum_declaration  */
  YYSYMBOL_484_59 = 484,                   /* $@59  */
  YYSYMBOL_485_60 = 485,                   /* $@60  */
  YYSYMBOL_486_61 = 486,                   /* $@61  */
  YYSYMBOL_optional_structure_parent = 487, /* optional_structure_parent  */
  YYSYMBOL_optional_sealed = 488,          /* optional_sealed  */
  YYSYMBOL_structure_name = 489,           /* structure_name  */
  YYSYMBOL_class_or_struct = 490,          /* class_or_struct  */
  YYSYMBOL_optional_public_or_private_structure = 491, /* optional_public_or_private_structure  */
  YYSYMBOL_optional_struct_variable_declaration_list = 492, /* optional_struct_variable_declaration_list  */
  YYSYMBOL_structure_declaration = 493,    /* structure_declaration  */
  YYSYMBOL_494_62 = 494,                   /* $@62  */
  YYSYMBOL_495_63 = 495,                   /* $@63  */
  YYSYMBOL_496_64 = 496,                   /* $@64  */
  YYSYMBOL_variable_name_with_pos_list = 497, /* variable_name_with_pos_list  */
  YYSYMBOL_basic_type_declaration = 498,   /* basic_type_declaration  */
  YYSYMBOL_enum_basic_type_declaration = 499, /* enum_basic_type_declaration  */
  YYSYMBOL_structure_type_declaration = 500, /* structure_type_declaration  */
  YYSYMBOL_auto_type_declaration = 501,    /* auto_type_declaration  */
  YYSYMBOL_bitfield_bits = 502,            /* bitfield_bits  */
  YYSYMBOL_bitfield_alias_bits = 503,      /* bitfield_alias_bits  */
  YYSYMBOL_bitfield_basic_type_declaration = 504, /* bitfield_basic_type_declaration  */
  YYSYMBOL_bitfield_type_declaration = 505, /* bitfield_type_declaration  */
  YYSYMBOL_506_65 = 506,                   /* $@65  */
  YYSYMBOL_507_66 = 507,                   /* $@66  */
  YYSYMBOL_c_or_s = 508,                   /* c_or_s  */
  YYSYMBOL_table_type_pair = 509,          /* table_type_pair  */
  YYSYMBOL_dim_list = 510,                 /* dim_list  */
  YYSYMBOL_type_declaration_no_options = 511, /* type_declaration_no_options  */
  YYSYMBOL_optional_expr_list_in_braces = 512, /* optional_expr_list_in_braces  */
  YYSYMBOL_type_declaration_no_options_no_dim = 513, /* type_declaration_no_options_no_dim  */
  YYSYMBOL_514_67 = 514,                   /* $@67  */
  YYSYMBOL_515_68 = 515,                   /* $@68  */
  YYSYMBOL_516_69 = 516,                   /* $@69  */
  YYSYMBOL_517_70 = 517,                   /* $@70  */
  YYSYMBOL_518_71 = 518,                   /* $@71  */
  YYSYMBOL_519_72 = 519,                   /* $@72  */
  YYSYMBOL_520_73 = 520,                   /* $@73  */
  YYSYMBOL_521_74 = 521,                   /* $@74  */
  YYSYMBOL_522_75 = 522,                   /* $@75  */
  YYSYMBOL_523_76 = 523,                   /* $@76  */
  YYSYMBOL_524_77 = 524,                   /* $@77  */
  YYSYMBOL_525_78 = 525,                   /* $@78  */
  YYSYMBOL_526_79 = 526,                   /* $@79  */
  YYSYMBOL_527_80 = 527,                   /* $@80  */
  YYSYMBOL_528_81 = 528,                   /* $@81  */
  YYSYMBOL_529_82 = 529,                   /* $@82  */
  YYSYMBOL_530_83 = 530,                   /* $@83  */
  YYSYMBOL_531_84 = 531,                   /* $@84  */
  YYSYMBOL_532_85 = 532,                   /* $@85  */
  YYSYMBOL_533_86 = 533,                   /* $@86  */
  YYSYMBOL_534_87 = 534,                   /* $@87  */
  YYSYMBOL_535_88 = 535,                   /* $@88  */
  YYSYMBOL_536_89 = 536,                   /* $@89  */
  YYSYMBOL_537_90 = 537,                   /* $@90  */
  YYSYMBOL_538_91 = 538,                   /* $@91  */
  YYSYMBOL_539_92 = 539,                   /* $@92  */
  YYSYMBOL_540_93 = 540,                   /* $@93  */
  YYSYMBOL_541_94 = 541,                   /* $@94  */
  YYSYMBOL_542_95 = 542,                   /* $@95  */
  YYSYMBOL_543_96 = 543,                   /* $@96  */
  YYSYMBOL_type_declaration = 544,         /* type_declaration  */
  YYSYMBOL_tuple_alias_declaration = 545,  /* tuple_alias_declaration  */
  YYSYMBOL_546_97 = 546,                   /* $@97  */
  YYSYMBOL_547_98 = 547,                   /* $@98  */
  YYSYMBOL_548_99 = 548,                   /* $@99  */
  YYSYMBOL_549_100 = 549,                  /* $@100  */
  YYSYMBOL_variant_alias_declaration = 550, /* variant_alias_declaration  */
  YYSYMBOL_551_101 = 551,                  /* $@101  */
  YYSYMBOL_552_102 = 552,                  /* $@102  */
  YYSYMBOL_553_103 = 553,                  /* $@103  */
  YYSYMBOL_554_104 = 554,                  /* $@104  */
  YYSYMBOL_bitfield_alias_declaration = 555, /* bitfield_alias_declaration  */
  YYSYMBOL_556_105 = 556,                  /* $@105  */
  YYSYMBOL_557_106 = 557,                  /* $@106  */
  YYSYMBOL_558_107 = 558,                  /* $@107  */
  YYSYMBOL_559_108 = 559,                  /* $@108  */
  YYSYMBOL_make_decl = 560,                /* make_decl  */
  YYSYMBOL_make_decl_no_bracket = 561,     /* make_decl_no_bracket  */
  YYSYMBOL_make_struct_fields = 562,       /* make_struct_fields  */
  YYSYMBOL_make_variant_dim = 563,         /* make_variant_dim  */
  YYSYMBOL_make_struct_single = 564,       /* make_struct_single  */
  YYSYMBOL_make_struct_dim_list = 565,     /* make_struct_dim_list  */
  YYSYMBOL_make_struct_dim_decl = 566,     /* make_struct_dim_decl  */
  YYSYMBOL_optional_make_struct_dim_decl = 567, /* optional_make_struct_dim_decl  */
  YYSYMBOL_use_initializer = 568,          /* use_initializer  */
  YYSYMBOL_make_struct_decl = 569,         /* make_struct_decl  */
  YYSYMBOL_570_109 = 570,                  /* $@109  */
  YYSYMBOL_571_110 = 571,                  /* $@110  */
  YYSYMBOL_572_111 = 572,                  /* $@111  */
  YYSYMBOL_573_112 = 573,                  /* $@112  */
  YYSYMBOL_574_113 = 574,                  /* $@113  */
  YYSYMBOL_575_114 = 575,                  /* $@114  */
  YYSYMBOL_576_115 = 576,                  /* $@115  */
  YYSYMBOL_577_116 = 577,                  /* $@116  */
  YYSYMBOL_578_117 = 578,                  /* $@117  */
  YYSYMBOL_579_118 = 579,                  /* $@118  */
  YYSYMBOL_make_tuple_call = 580,          /* make_tuple_call  */
  YYSYMBOL_581_119 = 581,                  /* $@119  */
  YYSYMBOL_582_120 = 582,                  /* $@120  */
  YYSYMBOL_make_dim_decl = 583,            /* make_dim_decl  */
  YYSYMBOL_584_121 = 584,                  /* $@121  */
  YYSYMBOL_585_122 = 585,                  /* $@122  */
  YYSYMBOL_586_123 = 586,                  /* $@123  */
  YYSYMBOL_587_124 = 587,                  /* $@124  */
  YYSYMBOL_588_125 = 588,                  /* $@125  */
  YYSYMBOL_589_126 = 589,                  /* $@126  */
  YYSYMBOL_590_127 = 590,                  /* $@127  */
  YYSYMBOL_591_128 = 591,                  /* $@128  */
  YYSYMBOL_592_129 = 592,                  /* $@129  */
  YYSYMBOL_593_130 = 593,                  /* $@130  */
  YYSYMBOL_expr_map_tuple_list = 594,      /* expr_map_tuple_list  */
  YYSYMBOL_push_table_nesting = 595,       /* push_table_nesting  */
  YYSYMBOL_make_table_decl = 596,          /* make_table_decl  */
  YYSYMBOL_make_table_call = 597,          /* make_table_call  */
  YYSYMBOL_comprehension_element = 598,    /* comprehension_element  */
  YYSYMBOL_array_comprehension_where = 599, /* array_comprehension_where  */
  YYSYMBOL_optional_comma = 600,           /* optional_comma  */
  YYSYMBOL_table_comprehension = 601,      /* table_comprehension  */
  YYSYMBOL_array_comprehension = 602       /* array_comprehension  */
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
         || (defined DAS2_YYLTYPE_IS_TRIVIAL && DAS2_YYLTYPE_IS_TRIVIAL \
             && defined DAS2_YYSTYPE_IS_TRIVIAL && DAS2_YYSTYPE_IS_TRIVIAL)))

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
#define YYLAST   15398

/* YYNTOKENS -- Number of terminals.  */
#define YYNTOKENS  262
/* YYNNTS -- Number of nonterminals.  */
#define YYNNTS  341
/* YYNRULES -- Number of rules.  */
#define YYNRULES  1253
/* YYNSTATES -- Number of states.  */
#define YYNSTATES  2081

/* YYMAXUTOK -- Last valid token kind.  */
#define YYMAXUTOK   489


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
       2,     2,     2,   244,     2,   261,   256,   240,   233,     2,
     254,   255,   238,   237,   227,   236,   251,   239,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,   230,   258,
     234,   228,   235,   229,   257,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,   252,     2,   253,   232,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,   259,   231,   260,   243,     2,     2,     2,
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
     215,   216,   217,   218,   219,   220,   221,   222,   223,   224,
     225,   226,   241,   242,   245,   246,   247,   248,   249,   250
};

#if DAS2_YYDEBUG
/* YYRLINE[YYN] -- Source line where rule number YYN was defined.  */
static const yytype_int16 yyrline[] =
{
       0,   646,   646,   647,   652,   653,   654,   655,   656,   657,
     658,   659,   660,   661,   662,   663,   664,   668,   669,   673,
     674,   678,   684,   685,   686,   690,   691,   695,   696,   700,
     719,   720,   721,   722,   726,   727,   731,   732,   736,   737,
     737,   741,   744,   753,   768,   785,   790,   798,   798,   843,
     861,   865,   866,   867,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,   878,   879,   880,   881,   882,   883,
     884,   885,   886,   887,   888,   889,   890,   891,   892,   893,
     894,   895,   896,   897,   898,   899,   900,   901,   902,   903,
     904,   905,   906,   907,   908,   909,   910,   911,   912,   913,
     914,   915,   916,   917,   918,   919,   920,   921,   922,   923,
     924,   925,   926,   927,   928,   929,   930,   931,   932,   933,
     934,   935,   936,   937,   938,   939,   940,   941,   942,   943,
     944,   945,   946,   947,   948,   949,   950,   951,   952,   953,
     954,   955,   956,   957,   958,   959,   960,   961,   962,   963,
     964,   965,   966,   967,   968,   969,   970,   971,   972,   973,
     974,   975,   976,   977,   978,   979,   980,   981,   982,   983,
     984,   985,   986,   987,   988,   989,   990,   991,   992,   993,
     994,   995,   996,   997,   998,   999,  1000,  1001,  1002,  1003,
    1004,  1005,  1006,  1007,  1008,  1012,  1015,  1019,  1023,  1027,
    1031,  1037,  1046,  1047,  1051,  1054,  1057,  1063,  1064,  1068,
    1072,  1073,  1077,  1080,  1086,  1092,  1095,  1101,  1102,  1106,
    1107,  1111,  1112,  1116,  1129,  1130,  1130,  1137,  1138,  1138,
    1148,  1149,  1153,  1154,  1160,  1161,  1162,  1163,  1164,  1168,
    1169,  1173,  1174,  1178,  1180,  1178,  1192,  1192,  1201,  1203,
    1201,  1215,  1215,  1224,  1226,  1224,  1237,  1244,  1251,  1256,
    1265,  1273,  1279,  1283,  1291,  1301,  1301,  1310,  1318,  1318,
    1334,  1340,  1347,  1366,  1370,  1377,  1378,  1379,  1380,  1381,
    1382,  1383,  1384,  1385,  1386,  1387,  1388,  1389,  1390,  1394,
    1399,  1407,  1408,  1409,  1410,  1414,  1415,  1416,  1417,  1418,
    1419,  1420,  1421,  1422,  1423,  1424,  1425,  1426,  1427,  1428,
    1429,  1430,  1436,  1439,  1445,  1448,  1454,  1457,  1460,  1466,
    1467,  1468,  1469,  1473,  1491,  1514,  1517,  1527,  1542,  1557,
    1572,  1575,  1582,  1586,  1593,  1594,  1598,  1599,  1603,  1604,
    1605,  1609,  1613,  1617,  1624,  1628,  1629,  1630,  1631,  1632,
    1633,  1634,  1635,  1636,  1637,  1638,  1639,  1640,  1641,  1642,
    1643,  1644,  1645,  1646,  1647,  1648,  1649,  1650,  1651,  1652,
    1653,  1654,  1655,  1656,  1657,  1658,  1659,  1660,  1661,  1662,
    1663,  1664,  1665,  1666,  1667,  1668,  1669,  1670,  1671,  1672,
    1673,  1674,  1675,  1676,  1677,  1678,  1679,  1680,  1681,  1682,
    1683,  1684,  1685,  1686,  1687,  1688,  1689,  1690,  1691,  1692,
    1693,  1694,  1695,  1696,  1697,  1698,  1699,  1700,  1701,  1702,
    1703,  1704,  1705,  1706,  1707,  1708,  1709,  1710,  1711,  1712,
    1713,  1714,  1715,  1716,  1717,  1721,  1722,  1723,  1724,  1725,
    1726,  1727,  1728,  1729,  1730,  1731,  1732,  1733,  1734,  1735,
    1736,  1737,  1738,  1739,  1740,  1741,  1742,  1743,  1744,  1745,
    1746,  1747,  1748,  1749,  1750,  1751,  1752,  1753,  1754,  1755,
    1756,  1757,  1758,  1759,  1760,  1761,  1762,  1763,  1764,  1765,
    1766,  1767,  1768,  1769,  1770,  1771,  1772,  1773,  1774,  1775,
    1776,  1777,  1778,  1779,  1780,  1781,  1782,  1783,  1784,  1788,
    1789,  1793,  1812,  1813,  1814,  1818,  1824,  1824,  1841,  1844,
    1846,  1844,  1858,  1860,  1858,  1875,  1895,  1915,  1935,  1947,
    1948,  1949,  1950,  1951,  1952,  1953,  1954,  1955,  1956,  1957,
    1958,  1959,  1960,  1961,  1962,  1963,  1964,  1965,  1966,  1968,
    1966,  1983,  1988,  1994,  2000,  2001,  2005,  2006,  2010,  2014,
    2021,  2022,  2033,  2037,  2040,  2048,  2048,  2048,  2051,  2057,
    2060,  2064,  2068,  2075,  2082,  2088,  2092,  2096,  2099,  2102,
    2110,  2113,  2121,  2127,  2128,  2129,  2133,  2134,  2138,  2139,
    2143,  2148,  2156,  2163,  2175,  2179,  2182,  2192,  2192,  2192,
    2195,  2195,  2195,  2200,  2200,  2200,  2208,  2208,  2208,  2214,
    2224,  2235,  2250,  2253,  2256,  2259,  2265,  2266,  2274,  2286,
    2287,  2288,  2292,  2293,  2294,  2295,  2296,  2300,  2305,  2313,
    2314,  2318,  2325,  2329,  2336,  2337,  2338,  2339,  2340,  2341,
    2342,  2343,  2344,  2348,  2349,  2350,  2351,  2352,  2353,  2354,
    2355,  2356,  2357,  2358,  2359,  2360,  2361,  2362,  2363,  2364,
    2365,  2366,  2367,  2368,  2369,  2370,  2371,  2372,  2373,  2377,
    2383,  2390,  2402,  2408,  2416,  2424,  2435,  2447,  2451,  2458,
    2461,  2461,  2461,  2466,  2466,  2466,  2479,  2483,  2487,  2491,
    2497,  2505,  2511,  2519,  2527,  2538,  2547,  2553,  2561,  2561,
    2561,  2568,  2572,  2580,  2588,  2596,  2600,  2603,  2611,  2612,
    2613,  2620,  2621,  2622,  2623,  2624,  2625,  2626,  2627,  2628,
    2629,  2630,  2631,  2632,  2633,  2634,  2635,  2636,  2637,  2638,
    2639,  2640,  2641,  2642,  2643,  2644,  2645,  2646,  2647,  2648,
    2649,  2650,  2651,  2652,  2653,  2654,  2655,  2661,  2662,  2663,
    2664,  2665,  2680,  2689,  2690,  2691,  2692,  2693,  2694,  2695,
    2696,  2697,  2698,  2699,  2700,  2701,  2702,  2703,  2703,  2703,
    2711,  2712,  2713,  2718,  2721,  2721,  2721,  2724,  2729,  2733,
    2733,  2733,  2738,  2745,  2751,  2755,  2755,  2755,  2760,  2763,
    2769,  2769,  2769,  2776,  2781,  2785,  2785,  2785,  2790,  2793,
    2799,  2799,  2799,  2806,  2811,  2812,  2813,  2814,  2815,  2816,
    2817,  2818,  2819,  2821,  2825,  2826,  2831,  2837,  2843,  2849,
    2858,  2861,  2864,  2873,  2874,  2875,  2876,  2877,  2878,  2879,
    2883,  2887,  2891,  2895,  2899,  2903,  2907,  2911,  2915,  2920,
    2924,  2929,  2933,  2938,  2945,  2946,  2950,  2951,  2952,  2956,
    2957,  2961,  2962,  2963,  2967,  2968,  2972,  2984,  2987,  2988,
    2992,  2992,  3011,  3010,  3025,  3024,  3041,  3053,  3062,  3072,
    3073,  3074,  3075,  3076,  3080,  3083,  3092,  3093,  3097,  3100,
    3104,  3117,  3123,  3132,  3133,  3137,  3140,  3144,  3157,  3158,
    3162,  3167,  3172,  3180,  3183,  3190,  3193,  3199,  3200,  3201,
    3205,  3206,  3210,  3217,  3222,  3231,  3237,  3241,  3252,  3259,
    3268,  3271,  3274,  3281,  3285,  3291,  3302,  3305,  3310,  3321,
    3322,  3326,  3327,  3328,  3332,  3335,  3338,  3338,  3358,  3361,
    3361,  3379,  3384,  3392,  3393,  3397,  3400,  3413,  3430,  3431,
    3432,  3437,  3437,  3463,  3464,  3471,  3471,  3493,  3494,  3495,
    3499,  3509,  3512,  3518,  3519,  3523,  3524,  3528,  3529,  3533,
    3535,  3540,  3533,  3556,  3557,  3561,  3562,  3566,  3572,  3573,
    3574,  3575,  3579,  3580,  3581,  3585,  3588,  3594,  3596,  3601,
    3594,  3622,  3629,  3634,  3643,  3649,  3653,  3664,  3665,  3666,
    3667,  3668,  3669,  3670,  3671,  3672,  3673,  3674,  3675,  3676,
    3677,  3678,  3679,  3680,  3681,  3682,  3683,  3684,  3685,  3686,
    3687,  3688,  3689,  3690,  3691,  3692,  3693,  3694,  3695,  3696,
    3697,  3698,  3699,  3700,  3701,  3702,  3703,  3704,  3705,  3706,
    3707,  3708,  3709,  3710,  3711,  3712,  3713,  3714,  3715,  3716,
    3717,  3718,  3719,  3720,  3721,  3722,  3723,  3724,  3725,  3726,
    3727,  3728,  3729,  3733,  3734,  3735,  3736,  3737,  3738,  3739,
    3740,  3744,  3755,  3759,  3766,  3777,  3784,  3790,  3799,  3804,
    3814,  3824,  3834,  3847,  3848,  3849,  3850,  3851,  3855,  3859,
    3859,  3859,  3873,  3874,  3878,  3883,  3890,  3893,  3896,  3899,
    3905,  3908,  3922,  3923,  3927,  3928,  3929,  3930,  3931,  3931,
    3931,  3935,  3940,  3947,  3954,  3954,  3954,  3961,  3961,  3961,
    3968,  3972,  3976,  3981,  3986,  3991,  3996,  4000,  4004,  4009,
    4013,  4017,  4023,  4023,  4023,  4029,  4037,  4037,  4037,  4042,
    4042,  4042,  4048,  4048,  4048,  4053,  4059,  4059,  4059,  4064,
    4064,  4064,  4073,  4079,  4079,  4079,  4084,  4084,  4084,  4093,
    4099,  4099,  4099,  4104,  4104,  4104,  4113,  4113,  4113,  4119,
    4119,  4119,  4128,  4131,  4142,  4158,  4160,  4165,  4170,  4158,
    4196,  4198,  4203,  4209,  4196,  4235,  4237,  4242,  4247,  4235,
    4288,  4289,  4290,  4291,  4292,  4293,  4294,  4298,  4299,  4300,
    4301,  4302,  4306,  4313,  4320,  4326,  4332,  4339,  4346,  4352,
    4361,  4364,  4370,  4378,  4383,  4390,  4395,  4401,  4402,  4406,
    4407,  4411,  4411,  4411,  4419,  4419,  4419,  4426,  4426,  4426,
    4436,  4436,  4436,  4443,  4443,  4443,  4453,  4459,  4459,  4459,
    4472,  4490,  4490,  4490,  4500,  4500,  4500,  4513,  4513,  4513,
    4526,  4535,  4535,  4535,  4553,  4560,  4560,  4560,  4570,  4573,
    4584,  4590,  4613,  4622,  4641,  4665,  4666,  4670,  4671,  4675,
    4676,  4681,  4684,  4694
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
  "\"<-\"", "\"??\"", "\"?.\"", "\"?[\"", "\"!.\"", "\"!?.\"", "\"![\"",
  "\"!?[\"", "\"!??\"", "\"!==\"", "\"!<-\"", "\"!:=\"", "\"!is\"",
  "\"!as\"", "\"!?as\"", "\"<|\"", "\"|>\"", "\":=\"", "\"<<<\"",
  "\">>>\"", "\"<<<=\"", "\">>>=\"", "\"=>\"", "\"@@\"", "\"@field\"",
  "\"::\"", "\"&&\"", "\"||\"", "\"^^\"", "\"&&=\"", "\"||=\"", "\"^^=\"",
  "\"..\"", "\"$$\"", "\"$i\"", "\"$v\"", "\"$b\"", "\"$a\"", "\"$t\"",
  "\"$c\"", "\"$f\"", "\"...\"", "\"integer constant\"",
  "\"long integer constant\"",
  "\"int64 minimum magnitude (requires minus)\"",
  "\"unsigned integer constant\"", "\"unsigned long integer constant\"",
  "\"unsigned int8 constant\"", "\"floating point constant\"",
  "\"float16 constant\"", "\"double constant\"", "\"name\"",
  "\"new line, comma\"", "\"new line, semicolon\"",
  "\"start of the string\"", "STRING_CHARACTER", "STRING_CHARACTER_ESC",
  "\"end of the string\"", "\"{\"", "\"}\"",
  "\"end of failed eader macro\"", "','", "'='", "'?'", "':'", "'|'",
  "'^'", "'&'", "'<'", "'>'", "'-'", "'+'", "'*'", "'/'", "'%'",
  "UNARY_MINUS", "UNARY_PLUS", "'~'", "'!'", "PRE_INC", "PRE_DEC",
  "LLPIPE", "POST_INC", "POST_DEC", "DEREF", "'.'", "'['", "']'", "'('",
  "')'", "'$'", "'@'", "';'", "'{'", "'}'", "'#'", "$accept", "program",
  "COMMA", "SEMICOLON", "top_level_reader_macro",
  "optional_public_or_private_module", "module_name",
  "optional_not_required", "module_declaration", "character_sequence",
  "string_constant", "format_string", "optional_format_string", "$@1",
  "string_builder_body", "string_builder", "reader_character_sequence",
  "expr_reader", "$@2", "options_declaration", "require_declaration",
  "require_name_piece", "require_module_name", "optional_require_guard",
  "require_module", "is_public_module", "expect_declaration",
  "expect_list", "expect_error", "expression_label", "expression_goto",
  "elif_or_static_elif", "emit_semis", "optional_emit_semis",
  "expression_else", "expression_final_else", "$@3", "expression_elifs",
  "$@4", "if_or_static_if", "expression_else_one_liner",
  "expression_if_one_liner", "semis", "optional_semis",
  "expression_if_block", "$@5", "$@6", "$@7", "expression_else_block",
  "$@8", "$@9", "$@10", "expression_if_then_else", "$@11", "$@12",
  "expression_if_then_else_oneliner", "for_variable_name_with_pos_list",
  "expression_for_loop", "$@13", "expression_unsafe",
  "expression_while_loop", "$@14", "with_keyword_on", "expression_with",
  "expression_with_alias", "annotation_argument_value",
  "annotation_argument_value_list", "annotation_argument_name",
  "annotation_argument", "annotation_argument_list",
  "metadata_argument_list", "optional_for_annotations",
  "annotation_declaration_name", "annotation_declaration_basic",
  "annotation_declaration", "annotation_list", "optional_annotation_list",
  "optional_annotation_list_with_emit_semis",
  "optional_function_argument_list", "optional_function_type",
  "function_name", "das_type_name", "optional_template",
  "global_function_declaration", "optional_public_or_private_function",
  "function_declaration_header", "function_declaration", "$@15",
  "expression_block_finally", "$@16", "$@17", "expression_block", "$@18",
  "$@19", "expr_call_pipe_no_bracket", "expression_any", "$@20", "$@21",
  "expressions", "optional_expr_list", "optional_expr_map_tuple_list",
  "type_declaration_no_options_list", "name_in_namespace",
  "expression_delete", "new_type_declaration", "$@22", "$@23", "expr_new",
  "expression_break", "expression_continue", "expression_return",
  "expression_yield", "expression_try_catch", "kwd_let_var_or_nothing",
  "kwd_let", "optional_in_scope", "tuple_expansion",
  "tuple_expansion_variable_declaration", "expression_let", "expr_cast",
  "$@24", "$@25", "$@26", "$@27", "$@28", "$@29", "expr_type_decl", "$@30",
  "$@31", "expr_type_info", "expr_list", "block_or_simple_block",
  "block_or_lambda", "capture_entry", "capture_list",
  "optional_capture_list", "expr_full_block",
  "expr_full_block_assumed_piped", "expr_numeric_const",
  "expr_assign_no_bracket", "expr_named_call",
  "expr_method_call_no_bracket", "func_addr_name", "func_addr_expr",
  "$@32", "$@33", "$@34", "$@35", "expr_field_no_bracket", "$@36", "$@37",
  "expr_call", "expr", "expr_no_bracket", "$@38", "$@39", "$@40", "$@41",
  "$@42", "$@43", "$@44", "$@45", "$@46", "$@47", "$@48", "$@49", "$@50",
  "$@51", "expr_generator", "expr_mtag_no_bracket",
  "optional_field_annotation", "optional_override", "optional_constant",
  "optional_public_or_private_member_variable",
  "optional_static_member_variable", "structure_variable_declaration",
  "struct_variable_declaration_list", "$@52", "$@53", "$@54",
  "function_argument_declaration_no_type",
  "function_argument_declaration_type", "function_argument_list",
  "tuple_type", "tuple_type_list", "tuple_alias_type_list", "variant_type",
  "variant_type_list", "variant_alias_type_list", "copy_or_move",
  "variable_declaration_no_type", "variable_declaration_type",
  "variable_declaration", "copy_or_move_or_clone", "optional_ref",
  "let_variable_name_with_pos_list",
  "global_let_variable_name_with_pos_list", "variable_declaration_list",
  "let_variable_declaration", "global_let_variable_declaration",
  "optional_shared", "optional_public_or_private_variable",
  "global_variable_declaration_list", "$@55", "global_let", "$@56",
  "enum_expression", "commas", "enum_list",
  "optional_public_or_private_alias", "single_alias", "$@57",
  "alias_declaration", "distinct_alias", "$@58",
  "optional_public_or_private_enum", "enum_name",
  "optional_enum_basic_type_declaration", "optional_commas", "emit_commas",
  "optional_emit_commas", "enum_declaration", "$@59", "$@60", "$@61",
  "optional_structure_parent", "optional_sealed", "structure_name",
  "class_or_struct", "optional_public_or_private_structure",
  "optional_struct_variable_declaration_list", "structure_declaration",
  "$@62", "$@63", "$@64", "variable_name_with_pos_list",
  "basic_type_declaration", "enum_basic_type_declaration",
  "structure_type_declaration", "auto_type_declaration", "bitfield_bits",
  "bitfield_alias_bits", "bitfield_basic_type_declaration",
  "bitfield_type_declaration", "$@65", "$@66", "c_or_s", "table_type_pair",
  "dim_list", "type_declaration_no_options",
  "optional_expr_list_in_braces", "type_declaration_no_options_no_dim",
  "$@67", "$@68", "$@69", "$@70", "$@71", "$@72", "$@73", "$@74", "$@75",
  "$@76", "$@77", "$@78", "$@79", "$@80", "$@81", "$@82", "$@83", "$@84",
  "$@85", "$@86", "$@87", "$@88", "$@89", "$@90", "$@91", "$@92", "$@93",
  "$@94", "$@95", "$@96", "type_declaration", "tuple_alias_declaration",
  "$@97", "$@98", "$@99", "$@100", "variant_alias_declaration", "$@101",
  "$@102", "$@103", "$@104", "bitfield_alias_declaration", "$@105",
  "$@106", "$@107", "$@108", "make_decl", "make_decl_no_bracket",
  "make_struct_fields", "make_variant_dim", "make_struct_single",
  "make_struct_dim_list", "make_struct_dim_decl",
  "optional_make_struct_dim_decl", "use_initializer", "make_struct_decl",
  "$@109", "$@110", "$@111", "$@112", "$@113", "$@114", "$@115", "$@116",
  "$@117", "$@118", "make_tuple_call", "$@119", "$@120", "make_dim_decl",
  "$@121", "$@122", "$@123", "$@124", "$@125", "$@126", "$@127", "$@128",
  "$@129", "$@130", "expr_map_tuple_list", "push_table_nesting",
  "make_table_decl", "make_table_call", "comprehension_element",
  "array_comprehension_where", "optional_comma", "table_comprehension",
  "array_comprehension", YY_NULLPTR
};

static const char *
yysymbol_name (yysymbol_kind_t yysymbol)
{
  return yytname[yysymbol];
}
#endif

#define YYPACT_NINF (-1913)

#define yypact_value_is_default(Yyn) \
  ((Yyn) == YYPACT_NINF)

#define YYTABLE_NINF (-1144)

#define yytable_value_is_error(Yyn) \
  ((Yyn) == YYTABLE_NINF)

/* YYPACT[STATE-NUM] -- Index in YYTABLE of the portion describing
   STATE-NUM.  */
static const yytype_int16 yypact[] =
{
   -1913,   374, -1913, -1913,    44,   -97,   -19,   292, -1913,  -136,
   -1913, -1913, -1913, -1913,    17,   458, -1913, -1913, -1913, -1913,
    -125,  -125,  -125, -1913,    95, -1913,   156, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,     0, -1913,
       8,    53,    71, -1913, 12080, 11583, -1913, -1913, -1913,   123,
    -125,  -125, -1913, -1913,   156,   292,   292,   292,   130,   200,
   -1913, -1913, -1913, -1913,   458,   458,   458,   155, -1913,   844,
     126, -1913, -1913, -1913, -1913,   313, -1913,   947, -1913,   614,
     149,    44,   245,   -97, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913,   246, -1913, 11832,
     297, -1913,  -122,   276,    14,   324, -1913, -1913,   646,   356,
     379,   389, -1913,   446,   250, -1913, -1913,   -86,    44,   458,
     458,   458,   458,   482, -1913,   779,   821,   403,   438,   908,
   -1913, -1913,   468, -1913, -1913,   500, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913,   835,   708,   185, -1913, -1913, -1913, -1913,
   12080, 12080,   508, 12080, 13768, 13768,   518,   576, -1913, -1913,
   -1913,   507, -1913, -1913,   532,   570,   482,   482, -1913, -1913,
     582, -1913,  -118, -1913,   574,   621,   844, -1913,   643, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913,   615, -1913, -1913, -1913,
   -1913, -1913, -1913,   721, -1913, -1913, -1913, -1913,   867, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,   711, -1913, -1913,   -22,   508,   508,   508, -1913,
   -1913,   838,   838,   681, 12673,   857, -1913,   666,   788, -1913,
   -1913, -1913, -1913, -1913, 14763, -1913,   696,   858,   113,    44,
     825,   811, -1913, -1913, -1913, -1913, -1913, -1913, -1913,   185,
   -1913, -1913, -1913, 12673,   805,   809,   816,   798,   826,   830,
   -1913, -1913, -1913,   812, -1913, -1913, -1913, -1913, -1913,  -120,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913,   834, -1913, -1913, -1913,   842,   852, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
     861,   886,   818,    17,     6, -1913, -1913, -1913, -1913,  1775,
     781,   847, -1913, -1913, -1913, -1913, -1913, -1913,   911, -1913,
     872,   878, 12861, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913,  1103,  1105, -1913,
     887, -1913,   482,  1000,   788, -1913,   926,   482, -1913, -1913,
     721,   482,    44, -1913,   598, -1913, -1913,   847, -1913, -1913,
   -1913, 10112, -1913, -1913,   930,   916,   -92,   -47,   -31, -1913,
   -1913, 10112,   146, -1913,  6927, -1913, -1913, -1913,    29, -1913,
   -1913, -1913,    21, -1913,  7172,   899, 12261, -1913,   903, -1913,
   -1913, 15038, 15108, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913,   946,   912, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,  1142,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,   949,   914, -1913, -1913,  -103,   -76,  -113, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,   910,   948,
   -1913,   343, -1913,   482,   963, 12673, -1913,    15, 12673, 12673,
   12673,   952,   955, -1913, -1913,   116,    17,   957,    35, -1913,
     405,   940,   965,   966,   509,   967,   942,   516,   971, -1913,
     541,    18,   973, 11329, 11329,   279,   958,   959,   961,   964,
     968,   970, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, 10600, 11329, 11329, 11329, 11329,  4232,  5212, -1913,
   -1913, -1913, -1913, -1913, -1913,   972, -1913, -1913, -1913, -1913,
     975, -1913, -1913,   -98,   -98, -1913,   -98,   -98,   954, 13081,
   -1913, -1913,   974, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, 12673, 12673,   977,   984, 12673,   887, 12673,   887, 12673,
     887, 12860,  1012,   978, -1913,  6927, -1913, 12673, 10112,   979,
     993, -1913, -1913, -1913, -1913, -1913,   982, -1913, -1913,   985,
    7417, -1913,  1775, -1913, 12860,  1012, -1913, -1913, -1913, -1913,
   -1913, -1913, 15181,   717,   962,   986, -1913,    73,   983,    23,
     988, 12673, 12673, -1913, 10843, -1913, -1913, -1913, -1913,    17,
   -1913,   705,   995,  1204,   786, -1913, -1913, -1913,   362, -1913,
   -1913, -1913, 10112,   302,   455,  1016,   281, -1913, -1913, -1913,
   -1913,  1002, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913,   551, -1913,  1026,  1027,  1028, -1913,  6927, 12673, 10112,
   10112, -1913, -1913, -1913, 10112, -1913, 10112, -1913,  6927, -1913,
   -1913,  6927,  1030, -1913, 12673,  1354,  1354,  1011,  1013,   180,
   -1913, -1913, 10112, 10112, 10112, 10112, 10112, 10112,   751, -1913,
    1354,  1354,   651,  1354,  1354,  1014,  1253,  1017,  1018,   118,
     993,  1044,  1019,   482,  3742,   458,  1271, -1913, -1913,   975,
   -1913, -1913, -1913, -1913, -1913, 13911, 14054, 11329, 11329, -1913,
   -1913, 11329, 11329, 11329, 11329,  1059, 11329,   -91, 10112,    87,
     142, 10112, 10112, 11329, 14197, 14340, 14483, 11329, 11329, 11329,
   11329,  7662, 11329, 11329, 11329, 11329, 11086, 11329, 11329, 11329,
   11329, 11329, 11329, 11329, 11329, 11329, 11329, 14883, 10112,  5457,
     526,   613, -1913, -1913,  1063,   642,   -76,   675,   -76,   693,
     -76,   -75, -1913,   259,   847,  1051, -1913,   406, -1913, 12673,
     993,   479,   847, -1913, -1913,  7907, -1913, -1913, -1913, -1913,
    1029,  1066, -1913,  -125, -1913,  -125, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, 10112, -1913, -1913,   421,   332,   332,
     332, -1913,   847,   847, 11329, 13172, -1913,  1068, -1913, -1913,
   -1913, -1913, 10112,  1069,   444, 12673,    15, -1913, 10112,  -125,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, 12673, 12673, 12673,
   12673,  4477,  1071, 10112, 12673, -1913, -1913, -1913, 12673,   993,
     511, -1913,  1060,  1039, 12673, 12673, 12673,  1040, 12673,  1045,
   12673,   993, 12673, 12860,   993, -1913,  1012,   490, 10112, 10112,
   12673,   887,  1056,  1062,  1067,  1075,  1077,  1080, -1913, 10112,
     796,     2,  1072, -1913, 10112, -1913, 10112, -1913, 10112,  1081,
     238, -1913, -1913,  8152,   -82,  3987, -1913,    75,  1086,   186,
    1074,   887,  2186,  1271,  1087,  1088, -1913, -1913,  1089,  1090,
   -1913, -1913,  1531,  1531,  1742,  1742, 12668, 12668,  1091,  1003,
    1092, -1913,  1094,  1095,  1096,  1097, -1913,  1100,  1106,  1003,
    1109,  1107, -1913, -1913,  1129,  1110, -1913, -1913,  1131,  1112,
   -1913, -1913,   296,   296,   974,  1531,  1531, 11329, 13172, -1913,
   -1913, 13392, 13263, 13354, 13172, 14626, 12982, 13483, 13519,  1134,
    1742,  1742,   396,   396,  1003,  1003,  1003,   536, 10112,  1123,
    1124,   595, 10112,  1323,  1125,  1128, -1913,   271, -1913, -1913,
   -1913,   225, -1913,  1147, -1913,  1148, -1913,  1152, 12673, -1913,
   12860, 12673, -1913,  1012,   559,  1133, -1913, 12673, 10112, -1913,
   -1913,  1161,     4, -1913, 12484, -1913,   232, -1913,  1135,  1137,
    1349, -1913, -1913,   -88, -1913, -1913, -1913,  1933,  2446,  1165,
   -1913,     4,    48,  1139, -1913,  1141,  1353,   362, 10112,  -125,
   -1913, -1913, -1913, -1913,   847,   555,   647,   719,   601,   283,
    1143,  1149,   616,  1153,   753, 12673, 12860,  1012,   722,  1155,
    1157, 12673, 10112,  1159, -1913,   981,  1170,  1217, -1913,  1374,
   -1913,  1384,  1160,  1424,   628,  1163, 12673,   669,  1271,  1164,
    1166,  1568,   -76, -1913, -1913, -1913, -1913, -1913,  1158,  1167,
    1162,  1359,  1203,    24,     2,  1169, -1913, -1913, -1913,  1168,
     218,  1172,  1173,  1060,   253, -1913,  1175,   293,  5702, -1913,
   -1913, -1913,   199,   -76, -1913,  8397, -1913,  1177,  8642,  1210,
    1211, -1913,  -125,  1224,  8887,  -135,  9132, -1913, -1913, -1913,
    -125,  -125,  1427, -1913,  1073, -1913, -1913,  1425, -1913, -1913,
    1431,  1399, -1913,  -125, -1913,  -125,  -125,  -125,  -125,  -125,
   -1913,  1377, -1913,  -125, 12262,   887, -1913, 10112, -1913, 10112,
    4722, 10112, -1913, 10112,  5947, 10112, -1913, -1913, -1913, 10112,
   -1913, 10112, -1913, 10112, 13172,  1214,  1197, -1913, -1913, 11329,
    1201, -1913,  1205, 10112,  4967,  1202, -1913,  1206, -1913,  6192,
   -1913,  7907, -1913, -1913, -1913,  1244, -1913,  1245, -1913, -1913,
   -1913, -1913, -1913, -1913,   847, -1913, -1913,   847, -1913, -1913,
   -1913, -1913,  1209,   847, -1913, 10112, -1913,   612, -1913, -1913,
   -1913,  1208, -1913,  1212, -1913, 10112,  1247,   452, 12673, -1913,
   10112,  1213, 10112,   632, -1913,  1248, -1913, -1913,  1458,   721,
   -1913, 10112,  1254, -1913, 10112,  -125, -1913, -1913, -1913, -1913,
    1215, -1913, -1913, -1913,  1220,  1258, -1913, -1913,  1591,   743,
     750, -1913, -1913, 10112,  1610, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913,  1631, -1913,   -94, -1913,
   -1913, -1913,  1241,  6437, -1913,  1252, 10112,  1262, -1913,   287,
    6927,    32,    28,   254, 10112, 10112, 10112,     2, -1913, -1913,
   -1913,   238,  1225,  3987,   300,  1264,  1265,  1229,  1269,  1270,
   -1913,   304,   482, 10112, -1913,  1474, 10112, -1913,  1261,  1263,
   -1913,  1260,  1284, -1913,  1177, 10112, -1913, -1913, -1913, -1913,
    1240, -1913, -1913,  1242,   -85,   -85,  1243, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913,   -42, -1913, 11329, 11329, 11329, 11329,
   11329, 11329, 11329, 11329, 11329, 11329, 10112, 11329, 10112, 11329,
   11329, 11329, 11329, 11329, 11329, 11329, 11329,   -76, 12673,  1246,
   12673,  1249,  3987, -1913,   307,   325,  1250,  1251, -1913,   330,
    1255, 12673,  1259, 12673,  1266, 12673,  1273, -1913, 10112,  1933,
   10112, -1913,  1274,  3987, -1913,   331,   352, 10112, -1913, -1913,
   -1913,   355, -1913, -1913, -1913, -1913, -1913, -1913,  1209, -1913,
   -1913,  1267, -1913,  1238, -1913, -1913,  1275, -1913,  1277,  1456,
     -65, -1913,  1466, -1913, -1913,  1256,  1279,   932,  1441,  -125,
    1283, -1913,  -125, -1913,  1286,  1288, -1913, -1913, 10112,  1285,
   -1913, -1913, -1913, -1913,  1289,  1290,  1294,  1296,  1300,  1302,
    1304,  1305,  1439,  1306, -1913,  1307,  9377,  1177,   256, -1913,
   -1913,   367, -1913, -1913,  1308, -1913,  1301, -1913,   372,  1310,
    1501,  1203,  6927, 10112, 10112,  1311, -1913, -1913,    37, -1913,
     360, -1913, -1913, -1913,  1345, -1913, -1913,   199, -1913,  -113,
   -1913,  1177, -1913, 12673, 10112, -1913, -1913, -1913, -1913,  2706,
   10112, 10112,    44,   825,  1314,  1315,  9622,  1203, -1913, -1913,
     343, 13081, 13081, 13081, 13081, 13081, 13081, 13081, 13081, 13081,
   13081, 13081, -1913, -1913, 13081, 13081, -1913, -1913, 13081, 13081,
   13081, 13081, 13081, 13081, 13081, 13081,   482,  1715, -1913,   756,
   -1913,   365,  6682, -1913, -1913, -1913, -1913, -1913, -1913,  1728,
   -1913,   792, -1913,   799, -1913, 12673,  1316,  1317, -1913,   392,
    6682, -1913, -1913,  1318, -1913, -1913, 10112, -1913, -1913, 10112,
    1357, 10112, -1913, -1913, -1913, 12673, -1913, -1913,   542, -1913,
      26, -1913, -1913, -1913,  1439,  1439,  1320,  1322,  1325,  1327,
    1329,  6927, -1913, 10112, 10112, 10112, 10112, 10112,  6927, -1913,
   -1913,  1439,  1330,  1439, -1913,  1331, -1913, -1913,   256, -1913,
    1356, -1913, -1913,  1312, 10112,  1368,   376,   401, -1913, -1913,
     274,  6927,  1334,  1338, -1913, -1913, -1913,   847, -1913,  1335,
    1342,  1343,   402,     2, 10112, 12080,  1344,   415,   272, -1913,
    -113, -1913, -1913,  1360,   424, -1913, -1913, -1913,   800, -1913,
   -1913,  1361,   427, -1913, -1913,  1363, -1913, -1913,  1352,   120,
    1575,    26, -1913, -1913,   932,  -127,  -127, -1913, 10112,  1439,
    1439,   601,  1372,  1375,  1376,  1378,  1379,  1381,   993,  -127,
    1439,   601, -1913, -1913, -1913,  9867,  1382, -1913, -1913,  1365,
   10112, 10112,   433, -1913, -1913,  1466,  1600,   482, -1913,    47,
    1385,   481,   482,   375, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913,  1575,   421,   601,  1405,  1412, -1913,  1387,
    1389,  1392,  -127,  -127,  1405,  1393, -1913, -1913, -1913, -1913,
   -1913, -1913,  1394,  1395,   601,  1403, 10112, -1913,  1396, -1913,
   10112, -1913, -1913,  1404, -1913, 10357,  -125, -1913,  6927,   482,
     482,  1177, 12673,    15, -1913,  2966, 14763, -1913, -1913, -1913,
   -1913,   449,  1411, -1913, -1913, -1913, -1913,  1413,  1414, -1913,
   -1913, -1913,  1418, -1913, -1913,  1613,  1421,  1396,  9867, -1913,
   -1913, -1913, -1913, -1913, 13081, -1913,  1408,   484,  1177,  1177,
   -1913,   793, 10112,  1416,  -125, 14763, -1913,   601, -1913, -1913,
   -1913, 10112, -1913,  1426,  1396, -1913, -1913, 10357,   482, -1913,
   -1913, 10112,  -125, -1913, -1913,   482,   486, -1913, -1913,  1417,
   -1913, -1913,   785,  -125,  1177,  -125, -1913,  -113, -1913, -1913,
    3226,   482, -1913, -1913,  1428, -1913, -1913, -1913, -1913, -1913,
    1420, -1913, 10112,  1466,  1419,  1438, -1913, -1913, -1913, 10357,
     482, -1913,  -125, -1913,  3486, -1913,  1419,  1435, -1913,  1466,
   -1913
};

/* YYDEFACT[STATE-NUM] -- Default reduction number in state STATE-NUM.
   Performed when YYTABLE does not specify something else to do.  Zero
   means the default is an error.  */
static const yytype_int16 yydefact[] =
{
       2,   336,     1,   576,     0,     0,   202,   928,   577,     0,
    1165,  1155,  1160,    20,     0,     0,    19,    16,    15,     3,
       0,     0,     0,     8,   967,     7,   909,     6,    11,     5,
       4,    13,    12,    14,   292,   293,   294,   291,   310,   312,
      49,   212,   209,   210,     0,     0,    50,   930,   929,     0,
       0,     0,    26,    25,   909,   928,   928,   928,     0,   550,
      47,   320,   321,   322,     0,     0,     0,   323,   325,   332,
       0,   319,    21,    10,     9,   499,   949,     0,   910,   911,
       0,     0,     0,     0,    52,    68,    69,    65,    61,    54,
      55,    56,    59,    53,    72,   126,   127,   124,   122,   123,
     105,   115,   114,    57,    58,   101,   119,   118,   121,    71,
      79,   100,    99,    88,    81,    80,    70,    60,   125,   116,
      73,    74,    62,    63,    64,    91,    95,    98,    92,   104,
      67,   117,    89,    90,    93,    94,    77,    78,    75,    76,
     106,   107,   108,   109,   110,   111,   112,   113,   102,   103,
      66,   129,   130,   131,   128,   136,   140,   141,   142,   143,
     144,   148,   149,   150,   152,   153,   154,   155,   134,   135,
     132,   133,    82,   139,   147,   151,    83,    84,   137,   145,
     138,   146,   156,   157,   158,   159,   160,   161,   162,   163,
     164,   165,   166,   167,   168,   169,   170,   171,   172,   173,
     174,   175,   176,   177,   178,   179,   180,   181,   182,   183,
     184,   185,   186,   187,   188,   189,   190,   191,   192,   193,
     194,    86,    87,    85,   120,    96,    97,     0,    51,     0,
       0,   195,   203,     0,   207,   931,   933,   934,    22,     0,
       0,     0,   552,     0,     0,   331,   326,     0,     0,     0,
       0,     0,     0,   221,   500,   502,   937,   959,   958,   962,
     913,   912,   919,   308,   309,     0,   298,   299,   303,   302,
     304,   306,   296,     0,     0,     0,   295,   313,   213,   211,
       0,     0,   196,     0,     0,     0,     0,     0,   208,   204,
     935,     0,    23,    24,    27,  1063,   221,   221,   551,    45,
      48,   330,     0,   327,   328,   329,   333,   219,   222,   337,
     504,   503,   506,   501,   939,   938,     0,   961,   960,   964,
     963,   968,   914,   834,   297,    30,    31,    35,     0,   305,
     300,   301,   307,   287,   288,   277,   278,   282,   281,   283,
     285,   276,     0,   275,   289,     0,   198,   199,   197,   201,
     200,   207,   207,     0,     0,     0,    29,     0,   947,  1156,
    1161,    46,   324,   220,     0,   940,   941,   955,   916,     0,
     835,     0,    32,    33,    34,   284,   279,   280,   286,     0,
     311,   206,   205,     0,     0,     0,     0,     0,     0,     0,
     977,  1036,   978,  1052,   979,   983,   984,   985,   986,  1042,
     990,   991,   992,   993,   994,   995,   996,  1037,  1038,  1039,
    1040,  1125,   982,   989,  1041,  1132,  1139,   980,   987,   981,
     988,   997,   998,   999,  1000,  1001,  1002,  1003,  1004,  1005,
    1006,  1007,  1008,  1009,  1010,  1011,  1012,  1013,  1014,  1015,
    1016,  1017,  1018,  1019,  1020,  1021,  1022,  1023,  1024,  1025,
    1026,  1027,  1028,  1029,  1030,  1031,  1032,  1033,  1034,  1035,
       0,     0,     0,     0,  1051,  1084,  1087,  1085,  1086,  1152,
    1080,   932,    28,  1066,  1067,  1064,  1065,   945,   948,  1166,
       0,     0,     0,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   460,   461,
     462,   463,   464,   465,   466,   467,   468,   469,   470,   471,
     472,   473,   474,   475,   476,   477,   478,   479,   480,   481,
     482,   483,   484,   485,   486,   487,   488,   489,   490,   491,
     492,   493,   494,   495,   496,   497,   498,     0,     0,   344,
     338,   434,   221,     0,   947,   956,     0,   221,   918,   915,
     834,   221,     0,   898,   890,   920,   290,   936,  1088,  1116,
    1119,     0,  1122,  1112,     0,     0,  1126,  1133,  1140,  1146,
    1149,     0,  1082,  1094,   544,  1102,  1107,  1101,     0,  1115,
    1111,  1104,     0,  1106,     0,  1081,     0,   946,     0,  1157,
    1162,   425,   426,   423,   349,   350,   352,   351,   353,   354,
     355,   356,   382,   383,   380,   381,   373,   384,   385,   374,
     371,   372,   347,   424,   407,     0,   422,   386,   387,   388,
     389,   360,   361,   362,   357,   358,   359,   370,   346,     0,
     376,   377,   375,   368,   369,   364,   363,   365,   366,   367,
     348,   345,   406,     0,   378,   379,   834,   341,     0,  1043,
    1046,  1049,  1050,  1044,  1047,  1045,  1048,   942,     0,   953,
     969,     0,   314,   221,     0,     0,   891,     0,     0,     0,
       0,     0,     0,   707,   708,     0,     0,     0,     0,   701,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1042,
       0,     0,     0,     0,     0,   611,     0,     0,     0,     0,
       0,     0,   818,   624,   626,   625,   628,   629,   630,   631,
     632,    41,     0,     0,     0,     0,     0,   544,     0,   609,
     610,  1240,   705,   704,   804,   702,   797,   796,   795,   794,
     334,   800,   703,   799,   798,   752,   709,   753,     0,   698,
     760,   710,     0,   706,  1177,  1179,  1178,   699,  1181,  1180,
     700,     0,     0,     0,  1069,     0,   338,     0,   338,     0,
     338,     0,     0,     0,  1097,     0,  1093,     0,     0,     0,
    1249,   602,  1109,  1110,  1103,  1105,     0,  1108,  1077,     0,
       0,  1154,  1153,  1167,   868,   875,   427,   429,   428,   430,
     421,   405,   431,   408,   390,     0,   339,   575,   859,   860,
       0,     0,     0,   505,     0,   512,   606,   507,   950,     0,
     957,     0,     0,   892,   890,   917,   315,   899,     0,   888,
     889,   887,     0,     0,     0,     0,  1074,  1201,  1204,   555,
    1051,   559,   558,   564,  1170,  1176,  1171,  1172,  1173,  1175,
    1174,     0,   596,     0,     0,     0,  1231,     0,     0,     0,
       0,   587,   590,   757,     0,   593,     0,  1235,     0,  1213,
    1217,     0,     0,  1207,     0,   737,   738,     0,     0,   670,
     667,   669,     0,     0,     0,     0,     0,     0,     0,   627,
     714,   713,   754,   712,   711,     0,     0,     0,     0,   550,
    1249,  1249,     0,   221,     0,     0,   619,   611,   541,   334,
     518,   516,   517,   515,  1091,     0,     0,     0,     0,   739,
     740,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   688,     0,     0,
       0,     0,  1053,  1068,     0,     0,   341,     0,   341,     0,
     341,   550,   866,     0,   864,   872,   873,     0,  1054,     0,
    1249,     0,   548,   603,  1092,  1250,   545,  1100,  1076,  1079,
       0,  1058,   869,   241,   876,   241,   432,   433,   410,   411,
     413,   412,   414,   415,   416,   417,   409,   418,   419,   420,
     394,   395,   397,   396,   398,   399,   400,   401,   392,   393,
     402,   403,   404,   391,     0,   573,   574,     0,   834,   834,
     834,   340,   343,   342,     0,   607,   541,   925,   954,   965,
     847,   970,     0,     0,     0,     0,     0,   906,     0,     0,
    1089,  1117,  1120,    18,    17,  1072,  1073,     0,     0,     0,
       0,  1199,     0,     0,     0,  1221,  1224,  1227,     0,  1249,
       0,  1238,  1249,     0,     0,     0,     0,     0,     0,     0,
       0,  1249,     0,     0,  1249,  1210,     0,     0,     0,     0,
       0,   338,     0,     0,     0,     0,     0,     0,    44,     0,
      42,     0,     0,  1220,     0,   879,     0,   878,     0,     0,
    1250,  1192,   742,   546,     0,   544,   691,     0,     0,     0,
       0,   338,     0,   619,     0,     0,   768,   767,     0,     0,
     774,   778,   715,   716,   728,   729,   726,   727,     0,   761,
       0,   749,     0,     0,   678,     0,   751,     0,     0,   762,
       0,     0,   773,   772,     0,     0,   779,   783,     0,     0,
     789,   793,   801,   802,   803,   717,   718,     0,   806,   808,
     809,   733,   734,   735,   736,     0,     0,   731,   732,   730,
     724,   725,   720,   719,   721,   722,   723,     0,     0,     0,
     676,     0,     0,     0,     0,     0,   696,     0,  1123,  1113,
    1055,     0,  1127,     0,  1134,     0,  1141,     0,     0,  1147,
       0,     0,  1150,     0,     0,     0,  1095,     0,     0,   604,
    1078,  1059,   943,   239,   242,  1158,   242,  1163,     0,     0,
     971,   856,   857,   880,   861,   863,   862,   608,     0,   921,
     926,   943,   850,     0,   894,     0,   895,     0,     0,     0,
     908,  1090,  1118,  1121,  1075,     0,     0,     0,  1200,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  1250,     0,   755,     0,     0,     0,   756,     0,
     805,     0,     0,     0,     0,     0,     0,     0,   619,     0,
       0,     0,   341,   813,   814,   815,   816,   817,     0,    38,
       0,   257,     0,     0,     0,     0,  1183,  1182,   741,     0,
       0,     0,     0,  1249,     0,   692,     0,     0,     0,   695,
     693,   335,     0,   341,   543,   567,   565,     0,     0,     0,
       0,   566,     0,     0,     0,   221,     0,   538,   623,   519,
       0,     0,     0,   532,     0,   533,   527,     0,   524,   523,
       0,     0,   525,     0,   542,     0,   237,   238,   235,   236,
     534,   579,   522,     0,   633,   338,   764,     0,   775,     0,
       0,     0,   746,     0,     0,     0,   745,   748,   769,     0,
     780,     0,   790,     0,   807,     0,     0,   784,   788,     0,
       0,   750,     0,     0,     0,     0,   677,     0,   689,     0,
     743,     0,   697,  1124,  1114,     0,  1070,     0,  1128,  1130,
    1135,  1137,  1142,  1144,   865,  1148,   867,   871,  1151,   874,
    1098,  1083,  1082,   549,   605,     0,   923,   944,  1168,   240,
     870,     0,   877,     0,   858,     0,     0,     0,     0,   881,
       0,     0,     0,   944,   951,     0,   848,   966,     0,   834,
     893,     0,     0,   903,     0,     0,   907,  1202,  1205,   556,
       0,   561,   562,   560,     0,     0,   599,   597,     0,     0,
       0,  1232,  1230,   546,     0,  1239,  1242,   588,   591,   758,
     594,  1236,  1234,  1214,  1218,  1216,     0,  1208,   221,   668,
     833,   671,     0,     0,    39,     0,     0,     0,   580,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1241,   547,
     694,     0,     0,   544,     0,     0,     0,     0,     0,     0,
     617,     0,   221,     0,   568,     0,     0,   553,     0,     0,
     537,     0,     0,   216,     0,     0,   570,   541,   535,   536,
       0,   230,   231,     0,   316,   316,     0,   526,   521,   528,
     529,   530,   531,   578,   834,   520,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   341,     0,     0,
       0,     0,   544,   662,     0,     0,     0,     0,   681,     0,
       0,     0,     0,     0,     0,     0,     0,   785,     0,   763,
       0,   747,     0,   544,   679,     0,     0,     0,   744,   690,
     686,     0,  1057,  1071,  1056,  1131,  1138,  1145,  1082,  1096,
    1060,  1061,   924,     0,  1159,  1164,     0,   973,     0,   974,
     883,   882,   508,   922,   927,     0,     0,   841,   844,     0,
       0,   897,     0,   905,     0,     0,   557,   563,     0,     0,
     598,  1222,  1225,  1228,     0,     0,     0,     0,     0,     0,
       0,     0,  1199,     0,  1211,     0,     0,     0,     0,   674,
     819,     0,    36,    43,     0,   259,     0,   260,     0,     0,
     261,     0,     0,     0,     0,     0,  1185,  1184,     0,   659,
       0,   661,   614,   615,     0,   613,   612,     0,   620,     0,
     569,     0,   554,     0,     0,   214,   215,   267,   571,     0,
       0,     0,     0,   318,     0,     0,     0,     0,   900,   585,
       0,   650,   651,   653,   652,   654,   644,   645,   646,   655,
     656,   635,   636,   637,   639,   640,   641,   642,   643,   638,
     657,   658,   647,   648,   649,   634,   221,     0,   831,     0,
     827,     0,     0,   663,   666,   822,   824,   682,   826,     0,
     832,     0,   828,     0,   830,     0,     0,     0,   821,     0,
       0,   680,   685,     0,   687,  1099,     0,  1169,   972,     0,
       0,     0,   509,   514,   952,     0,   842,   843,   844,   845,
     836,   851,   896,   904,  1199,  1199,     0,     0,     0,     0,
       0,   544,  1243,   546,     0,     0,     0,     0,     0,  1200,
    1215,  1199,     0,  1199,   810,     0,   812,   672,     0,   820,
      40,   258,   581,     0,     0,     0,     0,     0,  1187,  1186,
       0,     0,     0,     0,   618,   621,   572,   274,   273,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   584,
       0,   765,   776,     0,     0,   770,   781,   791,     0,   829,
     825,     0,     0,   823,  1062,     0,   976,   884,     0,     0,
     839,   836,   837,   838,   841,  1198,  1198,   600,     0,  1199,
    1199,  1190,     0,     0,     0,     0,     0,     0,  1249,  1198,
    1199,  1190,   811,   675,    37,     0,     0,   263,   264,     0,
       0,     0,     0,   660,   616,   508,   232,   221,   317,     0,
       0,     0,   221,   890,   586,   901,   902,   622,   766,   777,
     664,   665,   771,   782,   792,   786,   683,   684,   975,   541,
     849,   840,   852,   839,     0,     0,  1195,  1249,  1197,     0,
       0,     0,  1198,  1198,  1191,     0,  1233,  1244,   589,   592,
     759,   595,     0,     0,  1190,     0,     0,  1245,  1247,   262,
       0,  1189,  1188,     0,   540,     0,     0,   254,     0,   221,
     221,     0,     0,     0,   787,     0,     0,   854,   886,   885,
     846,     0,  1250,  1196,  1203,  1206,   601,     0,     0,  1229,
    1237,  1219,     0,  1209,  1246,     0,     0,  1247,     0,   233,
     237,   238,   235,   236,   234,   256,   246,     0,     0,     0,
     271,     0,     0,     0,     0,     0,  1193,     0,  1223,  1226,
    1212,     0,  1251,     0,  1247,   243,   227,     0,   221,   269,
     272,     0,     0,   511,   853,   221,     0,  1248,  1252,     0,
     541,   255,   224,     0,     0,     0,   583,     0,  1194,  1253,
       0,   221,   217,   218,     0,   223,   247,   266,   582,   855,
       0,   225,     0,   508,   251,     0,   245,   248,   226,     0,
     221,   541,     0,   228,     0,   252,   251,     0,   229,   508,
     250
};

/* YYPGOTO[NTERM-NUM].  */
static const yytype_int16 yypgoto[] =
{
   -1913, -1913, -1180,    -1, -1913, -1913, -1913, -1913, -1913,   827,
    1601, -1913, -1913, -1913, -1913, -1913, -1913,  1685, -1913, -1913,
   -1913,   807,   -39, -1913, -1913,   766, -1913, -1913,  1614, -1913,
   -1913, -1913, -1913,  -286, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1899,   723,   724, -1913, -1913, -1913, -1913,  -370, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1287, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913,  1337, -1913, -1913,   -38,  -245,
    -409,   169, -1913, -1913,    85,   815,   813,   487,  -735,  -940,
   -1913,  -543, -1913, -1913, -1913, -1801, -1913, -1913, -1850, -1913,
   -1913, -1313, -1913, -1913, -1913, -1913, -1913, -1913, -1031,  -580,
   -1439,   742,   -13, -1913, -1913, -1913, -1913, -1913, -1897, -1895,
   -1891, -1883, -1913, -1913,  1722, -1913, -1492, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
    -689, -1670,   147,    27, -1913, -1058, -1913,   327, -1913, -1913,
   -1913, -1913, -1622, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,   221,  -627, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
    -315,  -143,  -203,  -142,   -55, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,    94,  -762, -1042, -1913,  -768, -1041, -1913, -1218,
    -200,  -198, -1913,  -819,  -817, -1913, -1913, -1913, -1651, -1913,
    1683, -1913, -1913, -1913, -1913, -1913,   295,   498, -1913,  1070,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,   499, -1913,
    1187, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913,   -78, -1913,  1058, -1913,
   -1913, -1913,  1346, -1913, -1913, -1913,  -824, -1913, -1913,  -571,
   -1339, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,  -336, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1102, -1798,  -866, -1913, -1913, -1500, -1602,  1061, -1913, -1913,
   -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,  1065, -1913,
   -1913,  1093, -1913, -1913, -1913, -1913, -1913, -1913, -1913, -1913,
   -1913, -1913,   892, -1913,  -669,  1101,  -243, -1912,  -878,  1102,
    -661
};

/* YYDEFGOTO[NTERM-NUM].  */
static const yytype_int16 yydefgoto[] =
{
       0,     1,  1055,  1056,    18,   294,    54,   356,    19,   328,
     343,  1820,  1495,  1672,   888,   732,   300,   733,   244,    21,
      22,   231,   232,    45,    46,   289,    23,    42,    43,  1340,
    1341,  2054,   308,   309,  2041,  2055,  2064,  2042,  2076,  1543,
    1966,  1342,  1224,  1225,  2026,  2040,  2060,  2027,  2068,  2071,
    2077,  2069,  1343,  1344,  2006,  1345,  1303,  1346,  1347,  1348,
    1349,  1350,  1351,  1352,  1353,   344,   345,    38,    39,    40,
     370,  1714,    67,    68,    69,    70,   906,    24,   657,   813,
     550,   551,   255,    25,   312,   552,   313,   364,  1783,  1868,
    2013,   816,  1036,  1441,   734,  1354,  1537,  1839,  1122,   897,
    1312,   981,   735,  1355,   841,  1060,  1646,   736,  1356,  1357,
    1358,  1359,  1360,  1027,  1361,  1554,  1499,  1719,  1362,   737,
    1074,  1657,  1075,  1658,  1078,  1660,   738,  1064,  1650,   739,
     780,   817,   740,  1520,  1521,  1121,   741,   910,   742,  1363,
     743,   744,   881,   745,  1090,  1668,  1091,  1818,   746,  1193,
    1609,   747,   781,   749,  1076,  1659,  1578,  1918,  1591,  1922,
    1580,  1919,  1593,  1923,  1765,  1974,  1595,  1924,   750,   751,
     807,  1874,  1932,  1788,  1790,  1639,  1242,  1449,  1976,  2015,
     808,   809,   810,   972,   973,   993,   976,   977,   995,  1108,
    1231,  1232,  1980,   832,   677,   824,   564,  1848,   825,   565,
      79,   262,   368,   560,    27,   323,  1240,  1427,  1241,    49,
      50,   291,    28,    51,   353,   316,   366,   554,  1428,   478,
     479,    29,   256,  1037,  1635,   820,   556,   557,   259,   321,
    1041,    30,    77,   367,   821,  1233,   752,   667,   466,   467,
    1201,  1222,   358,   468,   964,  1613,  1210,   835,   595,   469,
     776,   470,   678,  1251,   777,  1422,   979,  1618,   762,  1404,
     679,  1252,   680,  1253,   761,  1403,   765,  1408,   766,  1615,
     767,  1410,   768,  1616,   769,  1412,   770,  1617,   771,  1415,
     772,  1418,   974,    31,    56,   480,   794,  1431,    32,    57,
     481,   795,  1433,    33,    55,   598,   991,  1623,   843,   753,
     901,  1945,   902,  1937,  1938,  1939,  1261,   754,  1058,  1644,
    1059,  1645,  1086,  1665,  1286,  1812,  1082,  1662,   755,  1083,
    1663,   756,  1265,  1798,  1266,  1799,  1267,  1800,  1068,  1654,
    1080,  1661,  1313,   903,   757,   758,  1958,  1996,   986,   759,
     760
};

/* YYTABLE[YYPACT[STATE-NUM]] -- What to do in state STATE-NUM.  If
   positive, shift that token.  If negative, reduce the rule whose
   number is the opposite.  If YYTABLE_NINF, syntax error.  */
static const yytype_int16 yytable[] =
{
      17,    60,    71,   302,   779,  1238,   234,  1046,   371,  1048,
     359,   360,  1057,  1317,  1525,  1440,   847,  1502,   471,    72,
      73,    74,  1109,  1111,   850,   792,  1203,   994,  1205,  1835,
    1207,   966,   992,   968,  1655,   970,   287,   872,  1118,   900,
     853,  1284,  1426,   277,  1500,  1287,  1817,   567,  1682,   236,
     237,    71,    71,    71,   784,  1964,  -336,  1831,   797,   799,
    1810,  1426,   782,    34,    35,  1365,  1999,  1968,  2000,  1849,
    2001,   288,  1872, -1129,  2002,   814,   875,   876,  1105,   898,
    1025,    52,  2003,  1619,   307,  2023,   980,   369,  1445,   811,
    1314,   907,  1506,  1955,    13,   890,   891,   892,   893,   894,
     805,  1105,  1215,    75,   828,   369,   249,   250,   251,    81,
     357,    41,  2039,    36, -1063,  1140,   243,   284, -1136,   866,
      53,   681,   682,  1026,   898,   307,  1141,  1935,  2043,   285,
    2000,    76,  2001,    16, -1143,  1314,  2002,   362, -1129,  1437,
    1107,   688,  1438, -1129,  2003,  1439,   815,   690,   369,   245,
     246,   247,   806,  1213,   812,  1208,  1992,  1217,   729,   730,
    1666,   908, -1129,  1107,   263,   264,   596,  1712,  1069,   301,
    2072,  1873,  2000,  1315,  2001,  2014,   854,   855,  2002,  1081,
    1917,   829,  1084, -1136,   697,   698,  2003,  1035, -1136,  1826,
     282,  1269,  1875,  1876,  1273,  1260,  1893,  1916,   830, -1143,
     333,   334,  1300,  1282, -1143,   379,  1285, -1136,    58,  1889,
      44,  1891,  1717,  2066,  2035,  1117,  1514,  1718,    78,  1301,
    1688,  1707,  1053, -1143,  1469,  1847,  1470,  1248,    80,  2080,
    1488,  1054,  1679,   380,    59,    81,    71,    71,    71,    71,
     583,   346,   347,   831,   348,   671,  1271,  1622,  1316,  1680,
    1029,  1501,   873,   284,   785,  1501,  1302,   700,   701,   997,
     584,    37,   783,  1622,  1501,   285,   658,  1446,  1585,   856,
    1197,   670,  1169,   786,  1501,   672,   465,  1942,  1943,  1775,
    1170,  1030,   787,    82,  1105,  1684,  1681,  1070,  1954,   857,
    1132,  1133,  1606,  1143,  1134,  1135,  1136,  1137,    83,  1139,
      15,  1106,  1318,  1087,  1144,   465,  1149,    58,  1447,   243,
    1162,  1163,  1165,  1166,  1168,  1171,  1172,  1173,  1174,  1176,
    1177,  1178,  1179,  1180,  1181,  1182,  1183,  1184,  1185,  1186,
    1319,   561,    13,    59,   303,   304,   305,   306,   265,    13,
     235,   464,   833,   834,   836,  -673,  1107,   242,  1145,    47,
     839,   596,  1492,   252,  1816,    48,  1292,   266,   267,  1146,
     268,   269,   270,   271,  1883,  1515,   272,   559,   727,   273,
     464,    16,  1259,   558,     2,   731,  1940,  2059,    16,   253,
     774,     3,  1516,  1522,  1105,   274,  1323,   826,  1836,  1953,
    1217,   243,  1460,   335,   336,   585,   337,   338,   339,   340,
     775,  1505,   341,   275,     4,   273,     5,  1237,     6,   248,
    -673,  1690,  1781,   252,     7,  -673,  1517,   915,   916,  1105,
    1105,   342,   586,   587,     8,   960,   961,  1518,  1454,   965,
       9,   967,  1519,   969,  -673,  1509,  1106,  1683,  1465,  1321,
    1105,   982,  1987,  1988,  1309,  1419,  1107,    58,  1416,   975,
     582,    13,  1405,   278,    10,  1310,   877,  1900,  1432,   254,
    1406,   925,  1430,  1213,   927,   928,   929,   930,   931,   932,
      58,   299,   822,    59,  1247,  1032,  1033,  1053,    13,   877,
    1751,  1107,  1107,  1407,   878,   280,  1054,  1255,  1256,   823,
      16,    13,    61,   286,  1209,  1364,    59,  1268,  1401,  1053,
      13,  1769,  1107,  1275,  1276,  1277,  1709,  1279,  1054,  1281,
    1401,  1283,   596,   879,  1676,    11,    12,    16,   465,  1291,
    1511,    62,   369,   585,   673,   588,  1402,  1511,   829,   589,
      16,  1697,  1914,   596,  1752,   805,   283,  1050,  1461,    16,
    1384,   290,  1677,   822,   585,   830,  1512,   957,   958,   317,
     586,   587,  1511,   919,   920,  1691,  1909,  1401,  1770,  1698,
     823,   925,  1753,   926,   927,   928,   929,   930,   931,   932,
     933,   586,   587,   295,   934,   935,   936,   937,   938,  1511,
    1754,    13,  1401,   464,   318,  1757,  1771,  1511,   585,  1870,
     831,   590,  1511,    13,  1401,   591,   296,   465,   592,  1401,
     465,   465,   465,  1676,    63,  1972,   297,  1772,   676,  1789,
    1774,  1364,  1901,  1832,    14,   586,   587,  1113,  1853,  1511,
      16,  1229,  1819,   593,  1053,    13,    15,  1823,  1401,    81,
    1577,  1898,    16,  1054,   954,   955,   956,  1746,  1230,   858,
      64,  1212,  1676,   982,  1245,  1861,  1213,   957,   958,    58,
    1854,  1511,  1628,   588,  1511,  1908,  1899,   589,  2010,   859,
    1401,  1246,   464,   298,    16,   464,   464,   464,  1862,  1629,
    1913,   260,   840,   851,   588,    59,  1511,   261,   589,  1921,
     585,  1584,  1927,   465,   465,  1589,   596,   465,  1963,   465,
    1051,   465,   880,   465,  1468,  2029,  2030,  1053,    13,   465,
    1474,   307,    65,   292,  2016,  1605,  1054,   586,   587,   293,
    1611,  1401,    66,  1511,  1216,  1486,   465,   324,   588,   590,
     284,  1254,   589,   591,  1257,  1288,   592,   322,  1264,  1053,
      13,  2057,   285,   465,   465,   354,  1970,    16,  1054,  2028,
     590,  2048,  1390,   863,   591,   473,  1270,   592,   464,   464,
     867,   593,   464,  1391,   464,   585,   464,   596,   464,   285,
     474,  1198,  1599,   864,   464,   475,   249,   476,   251,    16,
     868,   351,   593,  1936,  1936,   870,   355,  1053,    13,  1944,
     465,   464,   586,   587,   590,  1062,  1054,  1936,   591,  1944,
    1457,   592,   748,   352,  1420,   871,   465,  2051,   464,   464,
     357,  1395,   773,   361,  1671,  1063,  1038,   898,  2052,  2053,
     588,  1678,  1396,   249,   589,   789,   593,    16,  1314,   927,
     928,   929,   930,   931,   932,   674,   585,  1047,   675,  1621,
    1053,   676,   365,  1981,  1053,    13,   310,  1127,  1131,  1054,
    1936,  1936,   311,  1054,   596,   464,  1053,    13,  1199,  1239,
    1053,  1464,  1944,   586,   587,  1054,  1153,  1157,  1161,  1054,
    1164,   464,   363,  1484,   998,   999,  1000,  1001,  1002,  1003,
    1004,  1005,  1414,   596,    16,  1417,   590,  1202,   314,  1194,
     591,  1423,  1458,   592,   315,   588,    16,  1053,    13,   589,
     909,   909,    71,   909,   909,   288,  1054,  1732,  1975,  1736,
    1006,   465,   957,   958,  1487,  1733,   596,  1737,   593,   383,
    1204,   369,  1007,  1008,  1009,  2036,   329,   330,   331,   375,
     376,   377,   332,   472,   596,   378,   553,    16,  1206,  1721,
    1722,  1723,  1724,  1725,  1726,  1727,  1728,  1729,  1730,  1731,
    1734,  1735,  1738,  1739,  1740,  1741,  1742,  1743,  1744,  1745,
     596,   590,   257,   258,  1459,   591,   588,  1471,   592,   829,
     589,  1053,    13,  1039,  1040,   319,   464,   465,  1053,    13,
    1054,   320,   325,   326,  1098,  1099,   830,  1054,  1652,   465,
     465,   465,   465,   593,   596,  1653,   465,   596,  1467,  1786,
     465,  1852,  1223,  1827,  1223,  1787,   465,   465,   465,   983,
     465,    16,   465,   555,   465,   465,   477,  1747,    16,  2050,
    1952,   990,   465,  1044,   585,   562,  1045,   372,   373,   676,
    1759,   831,   590,   596,   915,   916,   591,  1856,   563,   592,
     596,   596,   464,   594,  1857,  1925,   249,   250,   251,   568,
    2074,   586,   587,   569,   464,   464,   464,   464,  1250,  1534,
     570,   464,   571,  1049,   593,   464,   325,   326,   327,  1983,
     572,   464,   464,   464,   573,   464,   574,   464,   576,   464,
     464,   911,   581,   912,   913,   659,   577,   464,   596,   660,
    1071,  1073,  1364,  1541,  1542,  1077,   578,  1079,   372,   373,
     374,   349,   350,   661,   662,   579,  1973,  1388,   663,   664,
     665,   666,  1630,  1092,  1093,  1094,  1095,  1096,  1097,  1010,
    1011,  1012,  1013,  1014,  1015,  1016,  1017,   381,   382,  1888,
     580,  1339,  1234,  1235,  1236,   239,   240,   241,  1018,   597,
     465,   599,   465,   465,  1638,  1713,  1713,   600,   654,   465,
     655,   656,  1902,   669,   588,  1019,   465,   763,   589,  1142,
     764,   790,  1147,  1148,  2012,   915,   916,  1020,  1021,  1022,
     919,   920,   793,   800,   802,   801,   803,   804,   925,   818,
     926,   927,   928,   929,   930,   931,   932,   933,   819,  1195,
     827,   934,   935,   936,   937,   938,   837,   465,   465,   838,
    1023,   852,  2031,   465,   860,   464,   866,   464,   464,   861,
     862,   865,  1667,   585,   464,   869,  1219,   874,   465,   914,
     590,   464,   882,   883,   591,   884,  1477,   592,   885,   963,
     985,  1882,   886,  1429,   887,  1429,   904,   905,   959,   975,
     586,   587,   962,   978,   984,   987,  1699,  1339,   988,  1720,
    1024,  1028,   593,  1031,  1749,  1228,  1453,  1043,  1456,  1042,
     585,  1052,   464,   464,   957,   958,  1061,  1761,   464,  1763,
    1065,  1066,  1067,  1243,  1085,  1088,  1102,  1089,  1101,  1249,
    1103,  1110,  1104,   464,  1112,  1120,  1138,   586,   587,  2007,
    1200,  1211,  1220,  1221,  1263,  1239,  1244,  1272,  1262,   917,
     918,   919,   920,   921,  1274,  1278,   922,   923,   924,   925,
    1280,   926,   927,   928,   929,   930,   931,   932,   933,  1289,
    1290,  1293,   934,   935,   936,   937,   938,  1294,   939,   940,
    1299,  1366,  1295,  1368,  1398,  1305,  1304,  1306,  1322,  1307,
    1296,  1530,  1297,   588,  1071,  1298,  1308,   589,  2004,  1538,
    1539,  1320,  1367,  1378,  1369,  1370,  1371,  1372,  1364,  1373,
    1374,  1375,  1547,  1376,  1548,  1549,  1550,  1551,  1552,  1377,
     465,  1379,  1555,  1380,  1381,  1382,  1383,  1837,   950,   951,
     952,   953,   954,   955,   956,   915,   916,  1393,  1394,  1399,
     588,  1400,  1409,  1411,   589,   957,   958,  1413,  1421,  1425,
    1434,  1435,  1436,  1442,  1450,  1451,  1452,  1494,  1462,   590,
    2004,  2011,  1497,   591,  1463,  1478,   592,   585,  1466,  1392,
    1472,  1473,  1493,  1397,  1476,  1482,  1496,   585,  1485,  1489,
    1498,  1490,  1504,  1364,  1503,   464,  1507,  1528,  1529,  1858,
    1510,   593,  1531,  1508,   586,   587,   815,  1540,  1544,  1424,
    1545,  1546,  2004,  1553,   586,   587,   590,  1364,  1597,  1869,
     591,  1598,  1479,   592,  1643,  1600,  1607,   585,  1601,  1608,
    1850,  1612,  1614,   775,  1627,  1636,  1637,  1842,  1624,  1455,
    1647,  1641,  1625,  1632,  1648,  1649,  1669,  1673,   593,  1675,
    1689,  1692,  1693,  1694,   586,   587,  1695,  1696,  1701,  1703,
    1705,  1704,  1706,  1475,  1710,  1776,  1711,  1716,  1777,  1780,
     465,  1748,   465,  1782,  1750,  1755,  1756,  1785,  1789,  1809,
    1758,   919,   920,   465,  1760,   465,  1784,   465,  1822,   925,
    1797,  1762,   927,   928,   929,   930,   931,   932,  1764,  1768,
    1778,  1779,   934,   935,   936,   937,   938,   588,  1792,  1219,
    1794,   589,  1795,  1801,  1825,  1802,  1524,   588,  1803,  1527,
    1804,   589,   915,   916,  1805,  1533,  1806,  1536,  1807,  1808,
    1811,  1813,  1833,  1821,  1824,   464,  1830,   464,  1843,  1844,
    1895,  1859,  1860,  1863,  1866,  1877,  1878,  1894,   464,  1879,
     464,  1880,   464,  1881,  1890,  1897,  1892,   588,  1579,  1903,
    1581,   589,  1586,  1904,  1587,  1905,  1590,  1906,  1907,  1912,
    1592,   585,  1594,   590,  1596,   957,   958,   591,  1931,  1480,
     592,  1929,  1965,   590,  1602,  1920,  1926,   591,  1928,  1481,
     592,  1967,  1219,  1960,   585,   465,  1971,  1946,   586,   587,
    1947,  1948,  1511,  1949,  1950,   593,  1951,  1959,  1791,  1982,
    1969,  1793,  1984,   585,  1985,   593,  1620,  1986,  1989,  1990,
    1991,   586,   587,   590,  1995,   880,  1626,   591,  1993,  1483,
     592,  1631,  1998,  1633,   585,  2017,  2021,  2025,  2018,  2019,
     586,   587,  1640,  2020,  2022,  1642,  2033,  2049,  2067,  2038,
    2063,   276,  2062,  2008,  2009,   593,    20,   465,   919,   920,
     464,   586,   587,  2070,  1071,  2079,   925,   279,   926,   927,
     928,   929,   930,   931,   932,   933,  2078,   465,  1339,   934,
     935,   936,   937,   938,  1715,  1100,   566,  1674,  1226,  1227,
    1119,  1214,  1123,    26,  1834,  1685,  1686,  1687,  1933,  1448,
    1977,   588,  1934,  1871,  1978,   589,  1979,   238,  1634,  1443,
    1444,   668,  2044,   842,  1700,   575,   844,  1702,   585,  2047,
     845,  1072,   464,     0,   588,  2024,  1708,     0,   589,     0,
       0,   585,     0,   915,   916,  2061,     0,   952,   953,   954,
     955,   956,   464,   588,     0,   586,   587,   589,   846,     0,
       0,     0,   957,   958,  2073,     0,   848,   849,   586,   587,
       0,     0,     0,     0,   588,     0,     0,   590,   589,     0,
       0,   591,     0,  1491,   592,   880,  1911,     0,   585,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1766,
     590,  1767,     0,     0,   591,     0,  1651,   592,  1773,   593,
       0,     0,     0,     0,     0,   586,   587,     0,     0,   590,
       0,     0,     0,   591,     0,  1656,   592,  1915,     0,     0,
       0,     0,   593,     0,     0,     0,     0,     0,     0,     0,
     590,     0,     0,     0,   591,     0,  1664,   592,  1930,  1796,
       0,   593,     0,     0,     0,     0,     0,     0,   588,     0,
       0,     0,   589,     0,     0,     0,     0,  1815,     0,     0,
       0,   588,   593,     0,   465,   589,     0,   917,   918,   919,
     920,     0,     0,     0,  1828,  1829,     0,   925,     0,   926,
     927,   928,   929,   930,   931,   932,   933,     0,     0,     0,
     934,   935,   936,   937,   938,  1838,   939,   940,     0,     0,
       0,  1840,  1841,     0,     0,     0,     0,  1846,   588,     0,
       0,     0,   589,     0,   590,     0,     0,     0,   591,     0,
    1851,   592,     0,     0,   915,   916,     0,   590,     0,   464,
       0,   591,     0,  1855,   592,  2005,     0,     0,     0,     0,
       0,     0,     0,  1219,  1339,     0,   593,     0,   952,   953,
     954,   955,   956,     0,     0,     0,     0,     0,     0,   593,
       0,  1219,     0,   957,   958,     0,     0,  1864,     0,     0,
    1865,     0,  1867,     0,   590,     0,     0,     0,   591,     0,
       0,   592,     0,  2034,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1071,  1884,  1885,  1886,  1887,     0,
       0,  2046,     0,     0,     0,     0,   593,     0,     0,     0,
       0,     0,  2056,     0,  2058,  1896,     0,     0,     0,  1339,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1910,     0,     0,     0,     0,
       0,  2075,     0,  1339,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   917,   918,
     919,   920,   921,     0,     0,   922,   923,   924,   925,  1941,
     926,   927,   928,   929,   930,   931,   932,   933,     0,     0,
       0,   934,   935,   936,   937,   938,  1957,   939,   940,     0,
       0,  1961,  1962,     0,     0,   942,   943,   944,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   946,     0,   947,   948,   949,   950,   951,   952,
     953,   954,   955,   956,     0,     0,     0,  1994,     0,     0,
       0,  1997,     0,     0,   957,   958,     0,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,  1957,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,  2032,   693,     0,     8,   694,  1331,     0,
    1332,   695,  2037,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,  2045,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,  2065,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  1338,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,     0,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,     0,   693,     0,     8,   694,  1331,     0,
    1332,   695,     0,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  -513,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,     0,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,     0,   693,     0,     8,   694,  1331,     0,
    1332,   695,     0,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  -539,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,     0,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,     0,   693,     0,     8,   694,  1331,     0,
    1332,   695,     0,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  -510,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,     0,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,     0,   693,     0,     8,   694,  1331,     0,
    1332,   695,     0,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  -244,  1324,     0,     0,
       0,   681,   682,     3,     0,  -268,  -253,  -253,     0,  -265,
       0,   683,   684,   685,   686,   687,     0,     0,     0,     0,
       0,   688,  1325,   689,  1326,  1327,     0,   690,     0,     0,
       0,     0,     0,     0,  1328,   691,  1329,     0,  -270,     0,
    1330,   692,     0,     0,   693,     0,     8,   694,  1331,     0,
    1332,   695,     0,     0,  1333,  1334,     0,     0,     0,     0,
       0,  1335,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
    1336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,    13,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,     0,     0,     0,     0,   727,     0,
     728,     0,   729,   730,    16,  1337,  -249,   681,   682,     0,
       0,     0,     0,     0,     0,     0,     0,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,  1114,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,   778,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,   898,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,   899,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,  1115,     0,   728,  1116,   729,   730,
     895,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,   896,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,   898,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,   899,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,   895,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,   896,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,   778,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,  1258,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,   898,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,   899,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,   778,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,   898,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,   899,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,  1582,     0,   728,  1583,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,   898,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,   899,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,  1603,
       0,   728,  1604,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,   778,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,   898,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,   899,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,  1196,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,  1218,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,   898,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,   899,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,  1513,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,  1588,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,   778,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,  1610,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,  1670,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,  1218,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,   898,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,   899,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,   778,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,   788,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
     989,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,  1167,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,  1218,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,  1311,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,  1523,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,  1526,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,  1532,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,  1535,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,  1814,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,  1845,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,     0,   689,     0,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,     0,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,  1956,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,     0,     0,   681,   682,   727,
       0,   728,     0,   729,   730,     0,   731,   683,   684,   685,
     686,   687,     0,     0,     0,     0,     0,   688,     0,   689,
       0,     0,     0,   690,     0,     0,     0,     0,     0,     0,
       0,   691,     0,     0,     0,     0,     0,   692,     0,     0,
     693,     0,     0,   694,     0,     0,     0,   695,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   696,     0,     0,
     697,   698,     0,   390,   391,   392,     0,   394,   395,   396,
     397,   398,   699,   400,   401,   402,   403,   404,   405,   406,
     407,   408,   409,   410,     0,   412,   413,   414,     0,     0,
     417,   418,   419,   420,   421,   422,   423,   424,   425,   426,
     427,   428,   429,   430,   431,   432,   433,   434,   435,   436,
     437,   438,   439,   440,   441,   442,   443,   444,   445,   446,
     447,   448,   449,   450,   451,   452,   453,   454,   455,   456,
     457,   458,   459,   700,   701,   702,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   703,
     704,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   705,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   706,   707,   708,   709,   710,     0,   711,     0,   712,
     713,   714,     0,   715,   716,   717,   718,   719,   720,    59,
       0,     0,   721,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   722,   723,
     724,     0,    14,     0,     0,   725,   726,     0,     0,     0,
       0,     0,   681,   682,   727,     0,   728,     0,   729,   730,
       0,   731,   683,   684,   685,   686,   687,     0,     0,     0,
       0,     0,   688,  1325,   689,  1326,     0,     0,   690,     0,
       0,     0,     0,     0,     0,     0,   691,     0,     0,     0,
       0,     0,   692,     0,     0,   693,     0,     0,   694,  1331,
       0,     0,   695,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   696,     0,     0,   697,   698,     0,   390,   391,
     392,     0,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,   700,   701,
     702,  1336,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   703,   704,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   705,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   706,   707,   708,   709,
     710,     0,   711,     0,   712,   713,   714,     0,   715,   716,
     717,   718,   719,   720,    59,     0,     0,   721,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   722,   723,   724,     0,    14,     0,     0,
     725,   726,     0,     0,     0,   681,   682,     0,     0,   727,
       0,   728,     0,   729,   730,   683,   684,   685,   686,   687,
       0,     0,     0,     0,     0,   688,     0,   689,     0,     0,
       0,   690,     0,     0,     0,     0,     0,     0,     0,   691,
       0,     0,     0,     0,     0,   692,     0,     0,   693,     0,
       0,   694,     0,     0,     0,   695,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   696,     0,     0,   697,   698,
       0,   390,   391,   392,     0,   394,   395,   396,   397,   398,
     699,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,     0,   412,   413,   414,     0,     0,   417,   418,
     419,   420,   421,   422,   423,   424,   425,   426,   427,   428,
     429,   430,   431,   432,   433,   434,   435,   436,   437,   438,
     439,   440,   441,   442,   443,   444,   445,   446,   447,   448,
     449,   450,   451,   452,   453,   454,   455,   456,   457,   458,
     459,   700,   701,   702,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   703,   704,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   705,
       0,    58,     0,     0,     0,     0,     0,     0,     0,   706,
     707,   708,   709,   710,     0,   711,     0,   712,   713,   714,
     889,   715,   716,   717,   718,   719,   720,    59,     0,     0,
     721,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   722,   723,   724,     0,
      14,     0,     0,   725,   726,     0,     0,     0,   681,   682,
       0,     0,   727,     0,   728,     0,   729,   730,   683,   684,
     685,   686,   687,     0,     0,     0,     0,     0,   688,     0,
     689,     0,     0,     0,   690,     0,     0,     0,     0,     0,
       0,     0,   691,     0,     0,     0,     0,     0,   692,     0,
       0,   693,     0,     0,   694,     0,     0,     0,   695,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   696,     0,
       0,   697,   698,     0,   390,   391,   392,     0,   394,   395,
     396,   397,   398,   699,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,     0,   412,   413,   414,     0,
       0,   417,   418,   419,   420,   421,   422,   423,   424,   425,
     426,   427,   428,   429,   430,   431,   432,   433,   434,   435,
     436,   437,   438,   439,   440,   441,   442,   443,   444,   445,
     446,   447,   448,   449,   450,   451,   452,   453,   454,   455,
     456,   457,   458,   459,   700,   701,   702,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     703,   704,     0,     0,     0,     0,     0,     0,     0,  1034,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   705,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   706,   707,   708,   709,   710,     0,   711,     0,
     712,   713,   714,     0,   715,   716,   717,   718,   719,   720,
      59,     0,     0,   721,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   722,
     723,   724,     0,    14,     0,     0,   725,   726,     0,     0,
       0,   681,   682,     0,     0,   727,     0,   728,     0,   729,
     730,   683,   684,   685,   686,   687,     0,     0,  1175,     0,
       0,   688,     0,   689,     0,     0,     0,   690,     0,     0,
       0,     0,     0,     0,     0,   691,     0,     0,     0,     0,
       0,   692,     0,     0,   693,     0,     0,   694,     0,     0,
       0,   695,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   696,     0,     0,   697,   698,     0,   390,   391,   392,
       0,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,   700,   701,   702,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   703,   704,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   705,     0,    58,     0,     0,
       0,     0,     0,     0,     0,   706,   707,   708,   709,   710,
       0,   711,     0,   712,   713,   714,     0,   715,   716,   717,
     718,   719,   720,    59,     0,     0,   721,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   722,   723,   724,     0,    14,     0,     0,   725,
     726,     0,     0,     0,   681,   682,     0,     0,   727,     0,
     728,     0,   729,   730,   683,   684,   685,   686,   687,     0,
       0,     0,     0,     0,   688,     0,   689,     0,     0,     0,
     690,     0,     0,     0,     0,     0,     0,     0,   691,     0,
       0,     0,     0,     0,   692,     0,     0,   693,     0,     0,
     694,     0,     0,     0,   695,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   696,     0,     0,   697,   698,     0,
     390,   391,   392,     0,   394,   395,   396,   397,   398,   699,
     400,   401,   402,   403,   404,   405,   406,   407,   408,   409,
     410,     0,   412,   413,   414,     0,     0,   417,   418,   419,
     420,   421,   422,   423,   424,   425,   426,   427,   428,   429,
     430,   431,   432,   433,   434,   435,   436,   437,   438,   439,
     440,   441,   442,   443,   444,   445,   446,   447,   448,   449,
     450,   451,   452,   453,   454,   455,   456,   457,   458,   459,
     700,   701,   702,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   703,   704,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   705,     0,
      58,     0,     0,     0,     0,     0,     0,     0,   706,   707,
     708,   709,   710,     0,   711,     0,   712,   713,   714,     0,
     715,   716,   717,   718,   719,   720,    59,     0,     0,   721,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   722,   723,   724,     0,    14,
       0,     0,   725,   726,     0,     0,     0,     0,     0,     0,
       0,   727,     0,   728,     0,   729,   730,    84,    85,    86,
      87,    88,    89,    90,    91,    92,    93,    94,    95,    96,
      97,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,   141,   142,   143,   144,   145,   146,
     147,   148,   149,   150,   151,   152,   153,   154,   155,   156,
     157,   158,   159,   160,   161,   162,   163,   164,   165,   166,
     167,   168,   169,   170,   171,   172,   173,   174,   175,   176,
     177,   178,   179,   180,   181,   182,   183,   184,   185,   186,
     187,   188,   189,   190,   191,   192,   193,   194,   195,   196,
     197,   198,   199,   200,   201,   202,   203,   204,   205,   206,
     207,   208,   209,   210,   211,   212,   213,   214,   215,   216,
     217,   218,   219,   220,   221,   222,   223,   224,   225,   226,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   227,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     228,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   229,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   230,   233,    84,    85,    86,    87,
      88,    89,    90,    91,    92,    93,    94,    95,    96,    97,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,   144,   145,   146,   147,
     148,   149,   150,   151,   152,   153,   154,   155,   156,   157,
     158,   159,   160,   161,   162,   163,   164,   165,   166,   167,
     168,   169,   170,   171,   172,   173,   174,   175,   176,   177,
     178,   179,   180,   181,   182,   183,   184,   185,   186,   187,
     188,   189,   190,   191,   192,   193,   194,   195,   196,   197,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
     208,   209,   210,   211,   212,   213,   214,   215,   216,   217,
     218,   219,   220,   221,   222,   223,   224,   225,   226,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     227,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   228,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   281,   229,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   230,    84,    85,    86,    87,    88,    89,
      90,    91,    92,    93,    94,    95,    96,    97,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,   144,   145,   146,   147,   148,   149,
     150,   151,   152,   153,   154,   155,   156,   157,   158,   159,
     160,   161,   162,   163,   164,   165,   166,   167,   168,   169,
     170,   171,   172,   173,   174,   175,   176,   177,   178,   179,
     180,   181,   182,   183,   184,   185,   186,   187,   188,   189,
     190,   191,   192,   193,   194,   195,   196,   197,   198,   199,
     200,   201,   202,   203,   204,   205,   206,   207,   208,   209,
     210,   211,   212,   213,   214,   215,   216,   217,   218,   219,
     220,   221,   222,   223,   224,   225,   226,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  -234,     0,     0,     0,     0,     0,   227,     0,
     384,     0,     0,   915,   916,     0,   385,     0,     0,     0,
       0,     0,   386,     0,     0,     0,     0,   228,     0,     0,
       0,     0,   387,     0,     0,     0,     0,     0,     0,     0,
     388,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     229,     0,     0,     0,     0,   389,     0,     0,     0,     0,
       0,   230,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,   400,   401,   402,   403,   404,   405,   406,   407,
     408,   409,   410,   411,   412,   413,   414,   415,   416,   417,
     418,   419,   420,   421,   422,   423,   424,   425,   426,   427,
     428,   429,   430,   431,   432,   433,   434,   435,   436,   437,
     438,   439,   440,   441,   442,   443,   444,   445,   446,   447,
     448,   449,   450,   451,   452,   453,   454,   455,   456,   457,
     458,   459,   460,   461,     0,     0,     0,     0,     0,  1556,
    1557,  1558,  1559,  1560,  1561,  1562,  1563,   917,   918,   919,
     920,   921,  1564,  1565,   922,   923,   924,   925,  1566,   926,
     927,   928,   929,   930,   931,   932,   933,  1567,  1568,  1569,
     934,   935,   936,   937,   938,  1570,   939,   940,  1571,  1572,
     941,     0,    58,     0,   942,   943,   944,  1573,  1574,  1575,
     945,     0,     0,     0,     0,   462,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    59,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1576,   946,     0,   947,   948,   949,   950,   951,   952,   953,
     954,   955,   956,   384,     0,     0,     0,     0,     0,   385,
       0,     0,     0,   957,   958,   386,     0,   463,     0,     0,
       0,     0,   791,     0,     0,   387,     0,     0,     0,     0,
       0,     0,     0,   388,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   389,     0,
       0,     0,     0,     0,     0,   390,   391,   392,   393,   394,
     395,   396,   397,   398,   399,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,   411,   412,   413,   414,
     415,   416,   417,   418,   419,   420,   421,   422,   423,   424,
     425,   426,   427,   428,   429,   430,   431,   432,   433,   434,
     435,   436,   437,   438,   439,   440,   441,   442,   443,   444,
     445,   446,   447,   448,   449,   450,   451,   452,   453,   454,
     455,   456,   457,   458,   459,   460,   461,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    58,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   462,   915,
     916,     0,   384,     0,     0,     0,     0,     0,   385,     0,
       0,   971,     0,    13,   386,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   387,     0,     0,     0,     0,     0,
       0,     0,   388,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   389,     0,     0,
     463,     0,    16,     0,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,   411,   412,   413,   414,   415,
     416,   417,   418,   419,   420,   421,   422,   423,   424,   425,
     426,   427,   428,   429,   430,   431,   432,   433,   434,   435,
     436,   437,   438,   439,   440,   441,   442,   443,   444,   445,
     446,   447,   448,   449,   450,   451,   452,   453,   454,   455,
     456,   457,   458,   459,   460,   461,     0,     0,     0,     0,
       0,     0,     0,   917,   918,   919,   920,   921,     0,     0,
     922,     0,     0,   925,     0,   926,   927,   928,   929,   930,
     931,   932,   933,     0,     0,     0,   934,   935,   936,   937,
     938,     0,   939,   940,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    58,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   462,     0,   384,
       0,     0,   601,   602,     0,   385,     0,     0,     0,     0,
      59,   386,     0,     0,     0,     0,     0,     0,     0,   603,
       0,   387,   950,   951,   952,   953,   954,   955,   956,   388,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   957,
     958,     0,     0,     0,   389,     0,     0,     0,     0,   463,
       0,   390,   391,   392,   393,   394,   395,   396,   397,   398,
     399,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,   411,   412,   413,   414,   415,   416,   417,   418,
     419,   420,   421,   422,   423,   424,   425,   426,   427,   428,
     429,   430,   431,   432,   433,   434,   435,   436,   437,   438,
     439,   440,   441,   442,   443,   444,   445,   446,   447,   448,
     449,   450,   451,   452,   453,   454,   455,   456,   457,   458,
     459,   460,   461,   915,   916,     0,     0,     0,   604,   605,
     606,   607,   608,   609,   610,   611,   612,   613,   614,   615,
     616,   617,   618,   619,   620,   621,     0,   622,   623,   624,
     625,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   626,   627,   628,   629,   630,     0,
       0,    58,     0,   631,   632,   633,   634,   635,   636,   637,
       0,     0,     0,     0,   462,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   971,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   638,
     639,     0,   640,   641,   642,   643,   644,   645,   646,   647,
     648,   649,   915,   916,   650,   651,     0,     0,     0,     0,
       0,     0,   652,   653,     0,     0,   463,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   917,   918,   919,
     920,   921,     0,     0,   922,   923,   924,   925,     0,   926,
     927,   928,   929,   930,   931,   932,   933,     0,     0,     0,
     934,   935,   936,   937,   938,     0,   939,   940,     0,     0,
     941,     0,     0,     0,   942,   943,   944,     0,     0,     0,
     945,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   915,   916,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   946,  1389,   947,   948,   949,   950,   951,   952,   953,
     954,   955,   956,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   957,   958,     0,   917,   918,   919,   920,
     921,     0,     0,   922,   923,   924,   925,     0,   926,   927,
     928,   929,   930,   931,   932,   933,     0,     0,     0,   934,
     935,   936,   937,   938,     0,   939,   940,     0,     0,   941,
       0,     0,     0,   942,   943,   944,     0,     0,     0,   945,
       0,     0,     0,     0,   915,   916,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     946,     0,   947,   948,   949,   950,   951,   952,   953,   954,
     955,   956,     0,     0,     0,     0,     0,   917,   918,   919,
     920,   921,   957,   958,   922,   923,   924,   925,     0,   926,
     927,   928,   929,   930,   931,   932,   933,     0,     0,     0,
     934,   935,   936,   937,   938,     0,   939,   940,     0,     0,
   -1144,     0,     0,     0,   942,   943,   944,     0,     0,     0,
   -1144,     0,     0,     0,     0,   915,   916,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   946,     0,   947,   948,   949,   950,   951,   952,   953,
     954,   955,   956,   915,   916,     0,     0,     0,   917,   918,
     919,   920,   921,   957,   958,   922,   923,   924,   925,     0,
     926,   927,   928,   929,   930,   931,   932,   933,     0,     0,
       0,   934,   935,   936,   937,   938,     0,   939,   940,     0,
       0,     0,     0,     0,     0,   942,     0,   944,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   947,   948,   949,   950,   951,   952,
     953,   954,   955,   956,   915,   916,     0,     0,     0,   917,
     918,   919,   920,   921,   957,   958,   922,   923,   924,   925,
       0,   926,   927,   928,   929,   930,   931,   932,   933,     0,
       0,     0,   934,   935,   936,   937,   938,     0,   939,   940,
     915,   916,     0,     0,     0,     0,   942,   917,   918,   919,
     920,   921,     0,     0,   922,   923,   924,   925,     0,   926,
     927,   928,   929,   930,   931,   932,   933,     0,     0,     0,
     934,   935,   936,   937,   938,     0,   939,   940,     0,     0,
       0,     0,     0,     0,     0,   947,   948,   949,   950,   951,
     952,   953,   954,   955,   956,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   957,   958,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   947,   948,   949,   950,   951,   952,   953,
     954,   955,   956,     0,     0,     0,     0,     0,   917,   918,
     919,   920,   921,   957,   958,   922,   923,   924,   925,     0,
     926,   927,   928,   929,   930,   931,   932,   933,     0,     0,
       0,   934,   935,   936,   937,   938,     0,   939,   940,     0,
       0,     0,     0,     0,   917,   918,   919,   920,   921,     0,
       0,   922,   923,   924,   925,     0,   926,   927,   928,   929,
     930,   931,   932,   933,     0,     0,     0,   934,   935,   936,
     937,   938,     0,   939,   940,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   948,   949,   950,   951,   952,
     953,   954,   955,   956,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   957,   958,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   949,   950,   951,   952,   953,   954,   955,   956,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     957,   958,    84,    85,    86,    87,    88,    89,    90,    91,
      92,    93,    94,    95,    96,    97,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,   144,   145,   146,   147,   148,   149,   150,   151,
     152,   153,   154,   155,   156,   157,   158,   159,   160,   161,
     162,   163,   164,   165,   166,   167,   168,   169,   170,   171,
     172,   173,   174,   175,   176,   177,   178,   179,   180,   181,
     182,   183,   184,   185,   186,   187,   188,   189,   190,   191,
     192,   193,   194,   195,   196,   197,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,   208,   209,   210,   211,
     212,   213,   214,   215,   216,   217,   218,   219,   220,   221,
     222,   223,   224,   225,   226,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1124,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   390,   391,   392,   228,   394,   395,   396,   397,
     398,   699,   400,   401,   402,   403,   404,   405,   406,   407,
     408,   409,   410,     0,   412,   413,   414,     0,     0,   417,
     418,   419,   420,   421,   422,   423,   424,   425,   426,   427,
     428,   429,   430,   431,   432,   433,   434,   435,   436,   437,
     438,   439,   440,   441,   442,   443,   444,   445,   446,   447,
     448,   449,   450,   451,   452,   453,   454,   455,   456,   457,
     458,   459,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1128,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1125,     0,     0,
       0,     0,     0,     0,     0,   390,   391,   392,  1126,   394,
     395,   396,   397,   398,   699,   400,   401,   402,   403,   404,
     405,   406,   407,   408,   409,   410,     0,   412,   413,   414,
       0,     0,   417,   418,   419,   420,   421,   422,   423,   424,
     425,   426,   427,   428,   429,   430,   431,   432,   433,   434,
     435,   436,   437,   438,   439,   440,   441,   442,   443,   444,
     445,   446,   447,   448,   449,   450,   451,   452,   453,   454,
     455,   456,   457,   458,   459,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1150,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1129,     0,     0,     0,     0,     0,     0,     0,   390,   391,
     392,  1130,   394,   395,   396,   397,   398,   699,   400,   401,
     402,   403,   404,   405,   406,   407,   408,   409,   410,     0,
     412,   413,   414,     0,     0,   417,   418,   419,   420,   421,
     422,   423,   424,   425,   426,   427,   428,   429,   430,   431,
     432,   433,   434,   435,   436,   437,   438,   439,   440,   441,
     442,   443,   444,   445,   446,   447,   448,   449,   450,   451,
     452,   453,   454,   455,   456,   457,   458,   459,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1154,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1151,     0,     0,     0,     0,     0,     0,
       0,   390,   391,   392,  1152,   394,   395,   396,   397,   398,
     699,   400,   401,   402,   403,   404,   405,   406,   407,   408,
     409,   410,     0,   412,   413,   414,     0,     0,   417,   418,
     419,   420,   421,   422,   423,   424,   425,   426,   427,   428,
     429,   430,   431,   432,   433,   434,   435,   436,   437,   438,
     439,   440,   441,   442,   443,   444,   445,   446,   447,   448,
     449,   450,   451,   452,   453,   454,   455,   456,   457,   458,
     459,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  1158,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1155,     0,     0,     0,
       0,     0,     0,     0,   390,   391,   392,  1156,   394,   395,
     396,   397,   398,   699,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,     0,   412,   413,   414,     0,
       0,   417,   418,   419,   420,   421,   422,   423,   424,   425,
     426,   427,   428,   429,   430,   431,   432,   433,   434,   435,
     436,   437,   438,   439,   440,   441,   442,   443,   444,   445,
     446,   447,   448,   449,   450,   451,   452,   453,   454,   455,
     456,   457,   458,   459,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1385,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1159,
       0,     0,     0,     0,     0,     0,     0,   390,   391,   392,
    1160,   394,   395,   396,   397,   398,   699,   400,   401,   402,
     403,   404,   405,   406,   407,   408,   409,   410,     0,   412,
     413,   414,     0,     0,   417,   418,   419,   420,   421,   422,
     423,   424,   425,   426,   427,   428,   429,   430,   431,   432,
     433,   434,   435,   436,   437,   438,   439,   440,   441,   442,
     443,   444,   445,   446,   447,   448,   449,   450,   451,   452,
     453,   454,   455,   456,   457,   458,   459,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   482,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  1386,     0,   483,     0,   484,     0,   485,   486,
     487,   488,   489,  1387,   490,   491,   492,   493,   494,   495,
     496,   497,   498,   499,   500,     0,   501,   502,   503,     0,
       0,   504,   505,   506,   507,   508,   509,   510,   511,   512,
     513,   514,   515,   516,   517,   518,   519,   520,   521,   522,
     523,   524,   525,   526,   527,   528,   529,   530,   531,   532,
     533,   534,   535,   536,   537,   538,   539,   540,   541,   542,
     543,   544,   545,   546,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     547,   548,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   390,   391,   392,     0,   394,   395,
     396,   397,   398,   699,   400,   401,   402,   403,   404,   405,
     406,   407,   408,   409,   410,     0,   412,   413,   414,     0,
     549,   417,   418,   419,   420,   421,   422,   423,   424,   425,
     426,   427,   428,   429,   430,   431,   432,   433,   434,   435,
     436,   437,   438,   439,   440,   441,   442,   443,   444,   445,
     446,   447,   448,   449,   450,   451,   452,   453,   454,   455,
     456,   457,   458,   459,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,  1187,  1188,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1189,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1190,     0,     0,     0,     0,     0,     0,     0,     0,   483,
       0,   484,     0,   485,   486,   487,   488,   489,     0,   490,
     491,   492,   493,   494,   495,   496,   497,   498,   499,   500,
       0,   501,   502,   503,  1191,  1192,   504,   505,   506,   507,
     508,   509,   510,   511,   512,   513,   514,   515,   516,   517,
     518,   519,   520,   521,   522,   523,   524,   525,   526,   527,
     528,   529,   530,   531,   532,   533,   534,   535,   536,   537,
     538,   539,   540,   541,   542,   543,   544,   545,   546,   483,
       0,   484,     0,   485,   486,   487,   488,   489,     0,   490,
     491,   492,   493,   494,   495,   496,   497,   498,   499,   500,
       0,   501,   502,   503,     0,     0,   504,   505,   506,   507,
     508,   509,   510,   511,   512,   513,   514,   515,   516,   517,
     518,   519,   520,   521,   522,   523,   524,   525,   526,   527,
     528,   529,   530,   531,   532,   533,   534,   535,   536,   537,
     538,   539,   540,   541,   542,   543,   544,   545,   546,     0,
       0,     0,   483,     0,   484,   796,   485,   486,   487,   488,
     489,     0,   490,   491,   492,   493,   494,   495,   496,   497,
     498,   499,   500,     0,   501,   502,   503,     0,     0,   504,
     505,   506,   507,   508,   509,   510,   511,   512,   513,   514,
     515,   516,   517,   518,   519,   520,   521,   522,   523,   524,
     525,   526,   527,   528,   529,   530,   531,   532,   533,   534,
     535,   536,   537,   538,   539,   540,   541,   542,   543,   544,
     545,   546,     0,     0,     0,   798,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   996
};

static const yytype_int16 yycheck[] =
{
       1,    14,    15,   248,   584,  1036,    45,   824,   323,   828,
     296,   297,   836,  1115,  1327,  1233,   685,  1304,   354,    20,
      21,    22,   900,   901,   685,   596,   966,   795,   968,  1699,
     970,   766,   794,   768,  1473,   770,    22,    19,   904,   728,
       5,  1083,  1222,    81,    20,  1086,  1668,   383,    20,    50,
      51,    64,    65,    66,    33,  1905,     8,    20,   601,   602,
    1662,  1241,    33,    19,    20,  1123,  1965,    20,  1965,  1720,
    1965,    57,    46,   165,  1965,   188,   703,   704,   166,   206,
       7,   217,  1965,  1422,   219,  1997,   775,   190,    40,   165,
     217,   189,  1310,  1891,   219,   722,   723,   724,   725,   726,
     203,   166,   980,     8,   675,   190,   192,   193,   194,   227,
     230,   208,  2024,    69,   234,   206,   191,   239,   165,   254,
     256,     5,     6,    50,   206,   219,   217,   254,  2027,   251,
    2027,    36,  2027,   258,   165,   217,  2027,   255,   230,   227,
     228,    25,   230,   235,  2027,   233,   259,    31,   190,    64,
      65,    66,   255,   977,   230,   230,  1954,   981,   256,   257,
     254,   259,   254,   228,    15,    16,   231,   252,   857,   255,
    2069,   145,  2069,   255,  2069,  1976,   141,   142,  2069,   868,
    1850,   166,   871,   230,    68,    69,  2069,   814,   235,  1681,
     229,  1069,  1794,  1795,  1072,  1061,  1818,  1848,   183,   230,
      15,    16,   200,  1081,   235,   227,  1084,   254,   191,  1811,
     229,  1813,   254,  2063,  2015,   904,  1318,   259,    62,   217,
    1507,  1534,   218,   254,  1266,  1717,  1267,  1046,   228,  2079,
    1288,   227,   200,   255,   217,   227,   249,   250,   251,   252,
     234,   280,   281,   228,   283,   560,  1070,  1427,  1114,   217,
     227,   227,   234,   239,   233,   227,   254,   141,   142,   802,
     254,   217,   233,  1443,   227,   251,   552,   219,  1370,   234,
     959,   557,   941,   252,   227,   561,   354,  1879,  1880,  1618,
     941,   258,   261,   230,   166,  1503,   254,   858,  1890,   254,
     917,   918,  1394,   206,   921,   922,   923,   924,   227,   926,
     252,   183,   227,   874,   217,   383,   933,   191,   260,   191,
     937,   938,   939,   940,   941,   942,   943,   944,   945,   946,
     947,   948,   949,   950,   951,   952,   953,   954,   955,   956,
     255,   369,   219,   217,   249,   250,   251,   252,   189,   219,
     217,   354,   678,   679,   680,   165,   228,   217,   206,    57,
     234,   231,  1292,   227,  1667,    63,  1091,   208,   209,   217,
     211,   212,   213,   214,  1803,   166,   217,   368,   252,   220,
     383,   258,  1061,   260,     0,   259,  1876,  2047,   258,   253,
     234,     7,   183,  1323,   166,   236,  1121,   673,  1701,  1889,
    1214,   191,  1258,   208,   209,    33,   211,   212,   213,   214,
     254,   183,   217,   254,    30,   220,    32,  1034,    34,   254,
     230,  1513,  1630,   227,    40,   235,   217,    21,    22,   166,
     166,   236,    60,    61,    50,   761,   762,   228,  1247,   765,
      56,   767,   233,   769,   254,  1313,   183,   183,  1262,   253,
     166,   777,  1942,  1943,   206,  1213,   228,   191,  1210,   217,
     463,   219,   227,   208,    80,   217,   200,   183,  1226,   146,
     235,   165,  1224,  1287,   168,   169,   170,   171,   172,   173,
     191,   221,   200,   217,  1045,   811,   812,   218,   219,   200,
    1582,   228,   228,   258,   205,   239,   227,  1058,  1059,   217,
     258,   219,    34,   217,   235,  1122,   217,  1068,   227,   218,
     219,  1603,   228,  1074,  1075,  1076,  1537,  1078,   227,  1080,
     227,  1082,   231,   234,   227,   141,   142,   258,   596,  1090,
     227,    63,   190,    33,   562,   163,   255,   227,   166,   167,
     258,   227,   260,   231,   227,   203,   239,   235,   255,   258,
    1167,   217,   255,   200,    33,   183,   253,   251,   252,   146,
      60,    61,   227,   157,   158,   255,  1843,   227,   227,   255,
     217,   165,   255,   167,   168,   169,   170,   171,   172,   173,
     174,    60,    61,   217,   178,   179,   180,   181,   182,   227,
     255,   219,   227,   596,   146,   255,   255,   227,    33,    47,
     228,   229,   227,   219,   227,   233,   217,   675,   236,   227,
     678,   679,   680,   227,   146,   230,   217,   255,   233,    67,
     255,  1238,  1830,   253,   240,    60,    61,   903,   253,   227,
     258,   200,   255,   261,   218,   219,   252,   255,   227,   227,
    1365,   255,   258,   227,   238,   239,   240,  1577,   217,   234,
     182,   235,   227,   979,   200,   253,  1470,   251,   252,   191,
    1752,   227,   200,   163,   227,   253,   255,   167,  1971,   254,
     227,   217,   675,   217,   258,   678,   679,   680,  1770,   217,
     255,    57,   685,   686,   163,   217,   227,    63,   167,   255,
      33,  1370,   255,   761,   762,  1374,   231,   765,   255,   767,
     235,   769,   705,   771,  1265,  2008,  2009,   218,   219,   777,
    1271,   219,   244,    57,   255,  1394,   227,    60,    61,    63,
    1399,   227,   254,   227,   235,  1286,   794,   217,   163,   229,
     239,  1057,   167,   233,  1060,   235,   236,   259,  1064,   218,
     219,  2044,   251,   811,   812,   228,   255,   258,   227,   255,
     229,   255,   206,   234,   233,    79,   235,   236,   761,   762,
     234,   261,   765,   217,   767,    33,   769,   231,   771,   251,
      94,   235,  1389,   254,   777,    99,   192,   101,   194,   258,
     254,   253,   261,  1875,  1876,   234,   244,   218,   219,  1881,
     858,   794,    60,    61,   229,   234,   227,  1889,   233,  1891,
     235,   236,   571,   217,   235,   254,   874,    12,   811,   812,
     230,   206,   581,   221,  1493,   254,   819,   206,    23,    24,
     163,  1500,   217,   192,   167,   594,   261,   258,   217,   168,
     169,   170,   171,   172,   173,   227,    33,   828,   230,   217,
     218,   233,   217,  1935,   218,   219,    57,   915,   916,   227,
    1942,  1943,    63,   227,   231,   858,   218,   219,   235,   217,
     218,   235,  1954,    60,    61,   227,   934,   935,   936,   227,
     938,   874,   219,   235,   147,   148,   149,   150,   151,   152,
     153,   154,  1208,   231,   258,  1211,   229,   235,    57,   957,
     233,  1217,   235,   236,    63,   163,   258,   218,   219,   167,
     743,   744,   905,   746,   747,    57,   227,  1566,  1929,  1568,
     183,   979,   251,   252,   235,  1566,   231,  1568,   261,   228,
     235,   190,   195,   196,   197,  2017,   208,   209,   210,   208,
     209,   210,   214,    66,   231,   214,   230,   258,   235,  1556,
    1557,  1558,  1559,  1560,  1561,  1562,  1563,  1564,  1565,  1566,
    1567,  1568,  1569,  1570,  1571,  1572,  1573,  1574,  1575,  1576,
     231,   229,     5,     6,   235,   233,   163,   235,   236,   166,
     167,   218,   219,   258,   259,    57,   979,  1045,   218,   219,
     227,    63,   221,   222,   223,   224,   183,   227,   235,  1057,
    1058,  1059,  1060,   261,   231,   235,  1064,   231,   235,    57,
    1068,   235,   993,  1682,   995,    63,  1074,  1075,  1076,   778,
    1078,   258,  1080,   145,  1082,  1083,   218,  1578,   258,  2040,
    1888,   790,  1090,   227,    33,   190,   230,   221,   222,   233,
    1591,   228,   229,   231,    21,    22,   233,   235,   217,   236,
     231,   231,  1045,   252,   235,   235,   192,   193,   194,   234,
    2071,    60,    61,   234,  1057,  1058,  1059,  1060,  1049,  1335,
     234,  1064,   254,   832,   261,  1068,   221,   222,   223,  1937,
     234,  1074,  1075,  1076,   234,  1078,   254,  1080,   234,  1082,
    1083,   744,   254,   746,   747,    75,   234,  1090,   231,    79,
     859,   860,  1709,    10,    11,   864,   234,   866,   221,   222,
     223,   284,   285,    93,    94,   234,  1913,  1175,    98,    99,
     100,   101,  1438,   882,   883,   884,   885,   886,   887,   147,
     148,   149,   150,   151,   152,   153,   154,   351,   352,  1808,
     234,  1122,  1028,  1029,  1030,    55,    56,    57,   166,   218,
    1208,   259,  1210,  1211,  1449,  1544,  1545,   259,    35,  1217,
      35,   254,  1831,   217,   163,   183,  1224,   217,   167,   928,
     234,   252,   931,   932,  1973,    21,    22,   195,   196,   197,
     157,   158,   259,   217,    22,   253,   217,   253,   165,   259,
     167,   168,   169,   170,   171,   172,   173,   174,   230,   958,
     217,   178,   179,   180,   181,   182,   234,  1265,  1266,   234,
     228,   234,  2011,  1271,   254,  1208,   254,  1210,  1211,   234,
     234,   234,  1488,    33,  1217,   234,   985,   234,  1286,   255,
     229,  1224,   254,   254,   233,   254,   235,   236,   254,   235,
     227,  1801,   254,  1224,   254,  1226,   254,   252,   254,   217,
      60,    61,   255,   255,   255,   253,  1522,  1238,   253,  1554,
     254,   258,   261,   255,  1580,  1024,  1247,    43,  1249,   254,
      33,   235,  1265,  1266,   251,   252,   254,  1593,  1271,  1595,
     234,   234,   234,  1042,   234,   254,    13,   254,   254,  1048,
     253,   227,   254,  1286,   255,     4,   217,    60,    61,  1968,
     217,   230,   253,   217,  1063,   217,   217,   227,   217,   155,
     156,   157,   158,   159,   255,   255,   162,   163,   164,   165,
     255,   167,   168,   169,   170,   171,   172,   173,   174,  1088,
    1089,   255,   178,   179,   180,   181,   182,   255,   184,   185,
    1099,   234,   255,   234,     1,  1104,   254,  1106,   254,  1108,
     255,  1332,   255,   163,  1113,   255,   255,   167,  1965,  1340,
    1341,   255,   254,   234,   254,   254,   254,   253,  1975,   254,
     254,   254,  1353,   253,  1355,  1356,  1357,  1358,  1359,   253,
    1438,   254,  1363,   234,   254,   234,   254,  1703,   234,   235,
     236,   237,   238,   239,   240,    21,    22,   254,   254,   254,
     163,   253,   235,   235,   167,   251,   252,   235,   255,   228,
     255,   254,    43,   228,   255,   254,    43,   230,   255,   229,
    2027,  1972,    43,   233,   255,   235,   236,    33,   255,  1188,
     255,   254,   254,  1192,   255,   255,   254,    33,   255,   255,
     217,   255,   254,  2050,   255,  1438,   254,   217,   217,  1765,
     255,   261,   208,   260,    60,    61,   259,    10,    13,  1218,
       9,    42,  2069,    66,    60,    61,   229,  2074,   234,  1785,
     233,   254,   235,   236,  1455,   254,   254,    33,   253,   253,
    1746,   217,   217,   254,   217,   217,     8,  1712,   260,  1248,
     255,   217,   260,   260,   254,   217,   235,   225,   261,   217,
     255,   217,   217,   254,    60,    61,   217,   217,    14,   228,
     230,   228,   208,  1272,   254,   228,   254,   254,   260,    43,
    1578,   255,  1580,    37,   255,   255,   255,   228,    67,    70,
     255,   157,   158,  1591,   255,  1593,   260,  1595,   217,   165,
     235,   255,   168,   169,   170,   171,   172,   173,   255,   255,
     255,   254,   178,   179,   180,   181,   182,   163,   255,  1318,
     254,   167,   254,   254,    43,   255,  1325,   163,   254,  1328,
     254,   167,    21,    22,   254,  1334,   254,  1336,   254,   254,
     254,   254,   217,   255,   254,  1578,   255,  1580,   254,   254,
     258,   255,   255,   255,   217,   255,   254,   221,  1591,   254,
    1593,   254,  1595,   254,   254,   217,   255,   163,  1367,   255,
    1369,   167,  1371,   255,  1373,   260,  1375,   255,   255,   255,
    1379,    33,  1381,   229,  1383,   251,   252,   233,    33,   235,
     236,   259,    12,   229,  1393,   255,   255,   233,   255,   235,
     236,  1907,  1401,   258,    33,  1703,  1912,   255,    60,    61,
     255,   255,   227,   255,   255,   261,   255,   255,  1639,   227,
     255,  1642,   255,    33,   255,   261,  1425,   255,   255,   255,
     255,    60,    61,   229,   258,  1668,  1435,   233,   255,   235,
     236,  1440,   258,  1442,    33,   254,    53,   259,   255,   255,
      60,    61,  1451,   255,   253,  1454,   260,   260,   259,   253,
     260,    80,   254,  1969,  1970,   261,     1,  1765,   157,   158,
    1703,    60,    61,   255,  1473,   260,   165,    83,   167,   168,
     169,   170,   171,   172,   173,   174,  2076,  1785,  1709,   178,
     179,   180,   181,   182,  1545,   888,   379,  1496,   995,   995,
     905,   979,   909,     1,  1697,  1504,  1505,  1506,  1871,  1242,
    1933,   163,  1874,  1788,  1934,   167,  1934,    54,  1443,  1241,
    1241,   554,  2028,   685,  1523,   399,   685,  1526,    33,  2035,
     685,   859,  1765,    -1,   163,  1998,  1535,    -1,   167,    -1,
      -1,    33,    -1,    21,    22,  2051,    -1,   236,   237,   238,
     239,   240,  1785,   163,    -1,    60,    61,   167,   685,    -1,
      -1,    -1,   251,   252,  2070,    -1,   685,   685,    60,    61,
      -1,    -1,    -1,    -1,   163,    -1,    -1,   229,   167,    -1,
      -1,   233,    -1,   235,   236,  1818,  1845,    -1,    33,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,  1598,
     229,  1600,    -1,    -1,   233,    -1,   235,   236,  1607,   261,
      -1,    -1,    -1,    -1,    -1,    60,    61,    -1,    -1,   229,
      -1,    -1,    -1,   233,    -1,   235,   236,  1848,    -1,    -1,
      -1,    -1,   261,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     229,    -1,    -1,    -1,   233,    -1,   235,   236,  1869,  1648,
      -1,   261,    -1,    -1,    -1,    -1,    -1,    -1,   163,    -1,
      -1,    -1,   167,    -1,    -1,    -1,    -1,  1666,    -1,    -1,
      -1,   163,   261,    -1,  1972,   167,    -1,   155,   156,   157,
     158,    -1,    -1,    -1,  1683,  1684,    -1,   165,    -1,   167,
     168,   169,   170,   171,   172,   173,   174,    -1,    -1,    -1,
     178,   179,   180,   181,   182,  1704,   184,   185,    -1,    -1,
      -1,  1710,  1711,    -1,    -1,    -1,    -1,  1716,   163,    -1,
      -1,    -1,   167,    -1,   229,    -1,    -1,    -1,   233,    -1,
     235,   236,    -1,    -1,    21,    22,    -1,   229,    -1,  1972,
      -1,   233,    -1,   235,   236,  1966,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,  1752,  1975,    -1,   261,    -1,   236,   237,
     238,   239,   240,    -1,    -1,    -1,    -1,    -1,    -1,   261,
      -1,  1770,    -1,   251,   252,    -1,    -1,  1776,    -1,    -1,
    1779,    -1,  1781,    -1,   229,    -1,    -1,    -1,   233,    -1,
      -1,   236,    -1,  2014,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,  1803,  1804,  1805,  1806,  1807,    -1,
      -1,  2032,    -1,    -1,    -1,    -1,   261,    -1,    -1,    -1,
      -1,    -1,  2043,    -1,  2045,  1824,    -1,    -1,    -1,  2050,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,  1844,    -1,    -1,    -1,    -1,
      -1,  2072,    -1,  2074,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   155,   156,
     157,   158,   159,    -1,    -1,   162,   163,   164,   165,  1878,
     167,   168,   169,   170,   171,   172,   173,   174,    -1,    -1,
      -1,   178,   179,   180,   181,   182,  1895,   184,   185,    -1,
      -1,  1900,  1901,    -1,    -1,   192,   193,   194,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   229,    -1,   231,   232,   233,   234,   235,   236,
     237,   238,   239,   240,    -1,    -1,    -1,  1956,    -1,    -1,
      -1,  1960,    -1,    -1,   251,   252,    -1,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,  1998,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,  2012,    48,    -1,    50,    51,    52,    -1,
      54,    55,  2021,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,  2031,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,  2062,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,    -1,    48,    -1,    50,    51,    52,    -1,
      54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,    -1,    48,    -1,    50,    51,    52,    -1,
      54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,    -1,    48,    -1,    50,    51,    52,    -1,
      54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,    -1,    48,    -1,    50,    51,    52,    -1,
      54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     1,    -1,    -1,
      -1,     5,     6,     7,    -1,     9,    10,    11,    -1,    13,
      -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    26,    27,    28,    29,    -1,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,    -1,
      44,    45,    -1,    -1,    48,    -1,    50,    51,    52,    -1,
      54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,   143,
     144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,   219,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,   258,   259,   260,     5,     6,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    70,    71,    72,    73,    -1,    75,    76,    77,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,   206,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,   255,   256,   257,
      13,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    49,    -1,    51,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,   206,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    13,   259,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    49,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,
      -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    65,    -1,    -1,    68,    69,    70,    71,    72,
      73,    -1,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,   141,   142,
     143,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,   206,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,   206,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,   255,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,   206,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,   255,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,   206,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,   255,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,   206,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,   255,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,   255,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,   255,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,   206,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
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
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,   253,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
     253,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    13,   259,    15,    16,    17,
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
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
      -1,    -1,    -1,    61,    -1,    -1,    -1,    65,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,
      -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,
      -1,    -1,    55,    -1,    -1,    58,    -1,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,   255,   256,   257,    -1,   259,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    56,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,   166,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,   252,
      -1,   254,    -1,   256,   257,    -1,   259,    15,    16,    17,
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
     158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,   257,
      -1,   259,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,
     203,    -1,   205,    -1,   207,   208,   209,    -1,   211,   212,
     213,   214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,     5,     6,    -1,    -1,   252,
      -1,   254,    -1,   256,   257,    15,    16,    17,    18,    19,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,
      -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,
     200,   201,   202,   203,    -1,   205,    -1,   207,   208,   209,
     210,   211,   212,   213,   214,   215,   216,   217,    -1,    -1,
     220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   236,   237,   238,    -1,
     240,    -1,    -1,   243,   244,    -1,    -1,    -1,     5,     6,
      -1,    -1,   252,    -1,   254,    -1,   256,   257,    15,    16,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,     5,     6,    -1,    -1,   252,    -1,   254,    -1,   256,
     257,    15,    16,    17,    18,    19,    -1,    -1,    22,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   189,    -1,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   199,   200,   201,   202,   203,
      -1,   205,    -1,   207,   208,   209,    -1,   211,   212,   213,
     214,   215,   216,   217,    -1,    -1,   220,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,   243,
     244,    -1,    -1,    -1,     5,     6,    -1,    -1,   252,    -1,
     254,    -1,   256,   257,    15,    16,    17,    18,    19,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,
     191,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,
     201,   202,   203,    -1,   205,    -1,   207,   208,   209,    -1,
     211,   212,   213,   214,   215,   216,   217,    -1,    -1,   220,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,
      -1,    -1,   243,   244,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   252,    -1,   254,    -1,   256,   257,     4,     5,     6,
       7,     8,     9,    10,    11,    12,    13,    14,    15,    16,
      17,    18,    19,    20,    21,    22,    23,    24,    25,    26,
      27,    28,    29,    30,    31,    32,    33,    34,    35,    36,
      37,    38,    39,    40,    41,    42,    43,    44,    45,    46,
      47,    48,    49,    50,    51,    52,    53,    54,    55,    56,
      57,    58,    59,    60,    61,    62,    63,    64,    65,    66,
      67,    68,    69,    70,    71,    72,    73,    74,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    92,    93,    94,    95,    96,
      97,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,   141,   142,   143,   144,   145,   146,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   198,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     217,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   240,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   251,   252,     4,     5,     6,     7,
       8,     9,    10,    11,    12,    13,    14,    15,    16,    17,
      18,    19,    20,    21,    22,    23,    24,    25,    26,    27,
      28,    29,    30,    31,    32,    33,    34,    35,    36,    37,
      38,    39,    40,    41,    42,    43,    44,    45,    46,    47,
      48,    49,    50,    51,    52,    53,    54,    55,    56,    57,
      58,    59,    60,    61,    62,    63,    64,    65,    66,    67,
      68,    69,    70,    71,    72,    73,    74,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    92,    93,    94,    95,    96,    97,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,   144,   145,   146,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     198,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   217,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   239,   240,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   251,     4,     5,     6,     7,     8,     9,
      10,    11,    12,    13,    14,    15,    16,    17,    18,    19,
      20,    21,    22,    23,    24,    25,    26,    27,    28,    29,
      30,    31,    32,    33,    34,    35,    36,    37,    38,    39,
      40,    41,    42,    43,    44,    45,    46,    47,    48,    49,
      50,    51,    52,    53,    54,    55,    56,    57,    58,    59,
      60,    61,    62,    63,    64,    65,    66,    67,    68,    69,
      70,    71,    72,    73,    74,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    92,    93,    94,    95,    96,    97,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,   144,   145,   146,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    10,    -1,    -1,    -1,    -1,    -1,   198,    -1,
      19,    -1,    -1,    21,    22,    -1,    25,    -1,    -1,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,   217,    -1,    -1,
      -1,    -1,    41,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     240,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,
      -1,   251,    71,    72,    73,    74,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    92,    93,    94,    95,    96,    97,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,   141,   142,    -1,    -1,    -1,    -1,    -1,   147,
     148,   149,   150,   151,   152,   153,   154,   155,   156,   157,
     158,   159,   160,   161,   162,   163,   164,   165,   166,   167,
     168,   169,   170,   171,   172,   173,   174,   175,   176,   177,
     178,   179,   180,   181,   182,   183,   184,   185,   186,   187,
     188,    -1,   191,    -1,   192,   193,   194,   195,   196,   197,
     198,    -1,    -1,    -1,    -1,   204,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   217,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     228,   229,    -1,   231,   232,   233,   234,   235,   236,   237,
     238,   239,   240,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    -1,    -1,   251,   252,    31,    -1,   256,    -1,    -1,
      -1,    -1,   261,    -1,    -1,    41,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,
      -1,    -1,    -1,    -1,    -1,    71,    72,    73,    74,    75,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   191,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   204,    21,
      22,    -1,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      -1,   217,    -1,   219,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    41,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,
     256,    -1,   258,    -1,    71,    72,    73,    74,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    92,    93,    94,    95,    96,
      97,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,   141,   142,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   155,   156,   157,   158,   159,    -1,    -1,
     162,    -1,    -1,   165,    -1,   167,   168,   169,   170,   171,
     172,   173,   174,    -1,    -1,    -1,   178,   179,   180,   181,
     182,    -1,   184,   185,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   204,    -1,    19,
      -1,    -1,    21,    22,    -1,    25,    -1,    -1,    -1,    -1,
     217,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    38,
      -1,    41,   234,   235,   236,   237,   238,   239,   240,    49,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   251,
     252,    -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,   256,
      -1,    71,    72,    73,    74,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    92,    93,    94,    95,    96,    97,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,    21,    22,    -1,    -1,    -1,   147,   148,
     149,   150,   151,   152,   153,   154,   155,   156,   157,   158,
     159,   160,   161,   162,   163,   164,    -1,   166,   167,   168,
     169,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   183,   184,   185,   186,   187,    -1,
      -1,   191,    -1,   192,   193,   194,   195,   196,   197,   198,
      -1,    -1,    -1,    -1,   204,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   217,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   228,
     229,    -1,   231,   232,   233,   234,   235,   236,   237,   238,
     239,   240,    21,    22,   243,   244,    -1,    -1,    -1,    -1,
      -1,    -1,   251,   252,    -1,    -1,   256,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   155,   156,   157,
     158,   159,    -1,    -1,   162,   163,   164,   165,    -1,   167,
     168,   169,   170,   171,   172,   173,   174,    -1,    -1,    -1,
     178,   179,   180,   181,   182,    -1,   184,   185,    -1,    -1,
     188,    -1,    -1,    -1,   192,   193,   194,    -1,    -1,    -1,
     198,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    21,    22,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   229,   230,   231,   232,   233,   234,   235,   236,   237,
     238,   239,   240,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   251,   252,    -1,   155,   156,   157,   158,
     159,    -1,    -1,   162,   163,   164,   165,    -1,   167,   168,
     169,   170,   171,   172,   173,   174,    -1,    -1,    -1,   178,
     179,   180,   181,   182,    -1,   184,   185,    -1,    -1,   188,
      -1,    -1,    -1,   192,   193,   194,    -1,    -1,    -1,   198,
      -1,    -1,    -1,    -1,    21,    22,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     229,    -1,   231,   232,   233,   234,   235,   236,   237,   238,
     239,   240,    -1,    -1,    -1,    -1,    -1,   155,   156,   157,
     158,   159,   251,   252,   162,   163,   164,   165,    -1,   167,
     168,   169,   170,   171,   172,   173,   174,    -1,    -1,    -1,
     178,   179,   180,   181,   182,    -1,   184,   185,    -1,    -1,
     188,    -1,    -1,    -1,   192,   193,   194,    -1,    -1,    -1,
     198,    -1,    -1,    -1,    -1,    21,    22,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   229,    -1,   231,   232,   233,   234,   235,   236,   237,
     238,   239,   240,    21,    22,    -1,    -1,    -1,   155,   156,
     157,   158,   159,   251,   252,   162,   163,   164,   165,    -1,
     167,   168,   169,   170,   171,   172,   173,   174,    -1,    -1,
      -1,   178,   179,   180,   181,   182,    -1,   184,   185,    -1,
      -1,    -1,    -1,    -1,    -1,   192,    -1,   194,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   231,   232,   233,   234,   235,   236,
     237,   238,   239,   240,    21,    22,    -1,    -1,    -1,   155,
     156,   157,   158,   159,   251,   252,   162,   163,   164,   165,
      -1,   167,   168,   169,   170,   171,   172,   173,   174,    -1,
      -1,    -1,   178,   179,   180,   181,   182,    -1,   184,   185,
      21,    22,    -1,    -1,    -1,    -1,   192,   155,   156,   157,
     158,   159,    -1,    -1,   162,   163,   164,   165,    -1,   167,
     168,   169,   170,   171,   172,   173,   174,    -1,    -1,    -1,
     178,   179,   180,   181,   182,    -1,   184,   185,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   231,   232,   233,   234,   235,
     236,   237,   238,   239,   240,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   251,   252,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   231,   232,   233,   234,   235,   236,   237,
     238,   239,   240,    -1,    -1,    -1,    -1,    -1,   155,   156,
     157,   158,   159,   251,   252,   162,   163,   164,   165,    -1,
     167,   168,   169,   170,   171,   172,   173,   174,    -1,    -1,
      -1,   178,   179,   180,   181,   182,    -1,   184,   185,    -1,
      -1,    -1,    -1,    -1,   155,   156,   157,   158,   159,    -1,
      -1,   162,   163,   164,   165,    -1,   167,   168,   169,   170,
     171,   172,   173,   174,    -1,    -1,    -1,   178,   179,   180,
     181,   182,    -1,   184,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   232,   233,   234,   235,   236,
     237,   238,   239,   240,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   251,   252,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   233,   234,   235,   236,   237,   238,   239,   240,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     251,   252,     4,     5,     6,     7,     8,     9,    10,    11,
      12,    13,    14,    15,    16,    17,    18,    19,    20,    21,
      22,    23,    24,    25,    26,    27,    28,    29,    30,    31,
      32,    33,    34,    35,    36,    37,    38,    39,    40,    41,
      42,    43,    44,    45,    46,    47,    48,    49,    50,    51,
      52,    53,    54,    55,    56,    57,    58,    59,    60,    61,
      62,    63,    64,    65,    66,    67,    68,    69,    70,    71,
      72,    73,    74,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      92,    93,    94,    95,    96,    97,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,   144,   145,   146,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    71,    72,    73,   217,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    19,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   206,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    71,    72,    73,   217,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     206,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,
      73,   217,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    -1,
      93,    94,    95,    -1,    -1,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     133,   134,   135,   136,   137,   138,   139,   140,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    19,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   206,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    71,    72,    73,   217,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    -1,    93,    94,    95,    -1,    -1,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   206,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    71,    72,    73,   217,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
      -1,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   206,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,    73,
     217,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    35,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   206,    -1,    71,    -1,    73,    -1,    75,    76,
      77,    78,    79,   217,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
      -1,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    71,    72,    73,    -1,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
     217,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,   134,   135,   136,
     137,   138,   139,   140,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   168,   169,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   206,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     217,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,
      -1,    73,    -1,    75,    76,    77,    78,    79,    -1,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,   251,   252,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,    71,
      -1,    73,    -1,    75,    76,    77,    78,    79,    -1,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,    -1,
      -1,    -1,    71,    -1,    73,   217,    75,    76,    77,    78,
      79,    -1,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,    -1,    -1,    -1,   217,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   217
};

/* YYSTOS[STATE-NUM] -- The symbol kind of the accessing symbol of
   state STATE-NUM.  */
static const yytype_int16 yystos[] =
{
       0,   263,     0,     7,    30,    32,    34,    40,    50,    56,
      80,   141,   142,   219,   240,   252,   258,   265,   266,   270,
     279,   281,   282,   288,   339,   345,   376,   466,   474,   483,
     493,   545,   550,   555,    19,    20,    69,   217,   329,   330,
     331,   208,   289,   290,   229,   285,   286,    57,    63,   471,
     472,   475,   217,   256,   268,   556,   546,   551,   191,   217,
     364,    34,    63,   146,   182,   244,   254,   334,   335,   336,
     337,   364,   265,   265,   265,     8,    36,   494,    62,   462,
     228,   227,   230,   227,     4,     5,     6,     7,     8,     9,
      10,    11,    12,    13,    14,    15,    16,    17,    18,    19,
      20,    21,    22,    23,    24,    25,    26,    27,    28,    29,
      30,    31,    32,    33,    34,    35,    36,    37,    38,    39,
      40,    41,    42,    43,    44,    45,    46,    47,    48,    49,
      50,    51,    52,    53,    54,    55,    56,    57,    58,    59,
      60,    61,    62,    63,    64,    65,    66,    67,    68,    69,
      70,    71,    72,    73,    74,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    92,    93,    94,    95,    96,    97,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,   143,   144,   145,   146,   198,   217,   240,
     251,   283,   284,   252,   284,   217,   265,   265,   462,   471,
     471,   471,   217,   191,   280,   336,   336,   336,   254,   192,
     193,   194,   227,   253,   146,   344,   484,     5,     6,   490,
      57,    63,   463,    15,    16,   189,   208,   209,   211,   212,
     213,   214,   217,   220,   236,   254,   272,   330,   208,   290,
     239,   239,   284,   239,   239,   251,   217,    22,    57,   287,
     217,   473,    57,    63,   267,   217,   217,   217,   217,   221,
     278,   255,   331,   336,   336,   336,   336,   219,   294,   295,
      57,    63,   346,   348,    57,    63,   477,   146,   146,    57,
      63,   491,   259,   467,   217,   221,   222,   223,   271,   208,
     209,   210,   214,    15,    16,   208,   209,   211,   212,   213,
     214,   217,   236,   272,   327,   328,   284,   284,   284,   283,
     283,   253,   217,   476,   228,   244,   269,   230,   504,   295,
     295,   221,   255,   219,   349,   217,   478,   495,   464,   190,
     332,   432,   221,   222,   223,   208,   209,   210,   214,   227,
     255,   287,   287,   228,    19,    25,    31,    41,    49,    64,
      71,    72,    73,    74,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    92,    93,    94,    95,    96,    97,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
     141,   142,   204,   256,   364,   498,   500,   501,   505,   511,
     513,   544,    66,    79,    94,    99,   101,   218,   481,   482,
     547,   552,    35,    71,    73,    75,    76,    77,    78,    79,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    93,    94,    95,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   157,   158,   217,
     342,   343,   347,   230,   479,   145,   488,   489,   260,   265,
     465,   330,   190,   217,   458,   461,   327,   544,   234,   234,
     234,   254,   234,   234,   254,   504,   234,   234,   234,   234,
     234,   254,   364,   234,   254,    33,    60,    61,   163,   167,
     229,   233,   236,   261,   252,   510,   231,   218,   557,   259,
     259,    21,    22,    38,   147,   148,   149,   150,   151,   152,
     153,   154,   155,   156,   157,   158,   159,   160,   161,   162,
     163,   164,   166,   167,   168,   169,   183,   184,   185,   186,
     187,   192,   193,   194,   195,   196,   197,   198,   228,   229,
     231,   232,   233,   234,   235,   236,   237,   238,   239,   240,
     243,   244,   251,   252,    35,    35,   254,   340,   295,    75,
      79,    93,    94,    98,    99,   100,   101,   499,   482,   217,
     295,   432,   295,   330,   227,   230,   233,   456,   514,   522,
     524,     5,     6,    15,    16,    17,    18,    19,    25,    27,
      31,    39,    45,    48,    51,    55,    65,    68,    69,    80,
     141,   142,   143,   157,   158,   189,   199,   200,   201,   202,
     203,   205,   207,   208,   209,   211,   212,   213,   214,   215,
     216,   220,   236,   237,   238,   243,   244,   252,   254,   256,
     257,   259,   277,   279,   356,   364,   369,   381,   388,   391,
     394,   398,   400,   402,   403,   405,   410,   413,   414,   415,
     430,   431,   498,   561,   569,   580,   583,   596,   597,   601,
     602,   526,   520,   217,   234,   528,   530,   532,   534,   536,
     538,   540,   542,   414,   234,   254,   512,   516,   166,   361,
     392,   414,    33,   233,    33,   233,   252,   261,   253,   414,
     252,   261,   511,   259,   548,   553,   217,   343,   217,   343,
     217,   253,    22,   217,   253,   203,   255,   432,   442,   443,
     444,   165,   230,   341,   188,   259,   353,   393,   259,   230,
     487,   496,   200,   217,   457,   460,   295,   217,   511,   166,
     183,   228,   455,   544,   544,   509,   544,   234,   234,   234,
     364,   366,   500,   560,   569,   580,   583,   596,   597,   601,
     602,   364,   234,     5,   141,   142,   234,   254,   234,   254,
     254,   234,   234,   234,   254,   234,   254,   234,   254,   234,
     234,   254,    19,   234,   234,   415,   415,   200,   205,   234,
     364,   404,   254,   254,   254,   254,   254,   254,   276,   210,
     415,   415,   415,   415,   415,    13,    49,   361,   206,   217,
     392,   562,   564,   595,   254,   252,   338,   189,   259,   394,
     399,   399,   399,   399,   255,    21,    22,   155,   156,   157,
     158,   159,   162,   163,   164,   165,   167,   168,   169,   170,
     171,   172,   173,   174,   178,   179,   180,   181,   182,   184,
     185,   188,   192,   193,   194,   198,   229,   231,   232,   233,
     234,   235,   236,   237,   238,   239,   240,   251,   252,   254,
     544,   544,   255,   235,   506,   544,   340,   544,   340,   544,
     340,   217,   445,   446,   544,   217,   448,   449,   255,   518,
     392,   363,   544,   414,   255,   227,   600,   253,   253,   253,
     414,   558,   445,   447,   448,   450,   217,   343,   147,   148,
     149,   150,   151,   152,   153,   154,   183,   195,   196,   197,
     147,   148,   149,   150,   151,   152,   153,   154,   166,   183,
     195,   196,   197,   228,   254,     7,    50,   375,   258,   227,
     258,   255,   544,   544,   166,   415,   354,   485,   364,   258,
     259,   492,   254,    43,   227,   230,   456,   265,   455,   414,
     235,   235,   235,   218,   227,   264,   265,   508,   570,   572,
     367,   254,   234,   254,   389,   234,   234,   234,   590,   392,
     511,   414,   594,   414,   382,   384,   416,   414,   386,   414,
     592,   392,   578,   581,   392,   234,   574,   511,   254,   254,
     406,   408,   414,   414,   414,   414,   414,   414,   223,   224,
     271,   254,    13,   253,   254,   166,   183,   228,   451,   600,
     227,   600,   255,   295,    70,   252,   255,   392,   564,   337,
       4,   397,   360,   338,    19,   206,   217,   498,    19,   206,
     217,   498,   415,   415,   415,   415,   415,   415,   217,   415,
     206,   217,   414,   206,   217,   206,   217,   414,   414,   415,
      19,   206,   217,   498,    19,   206,   217,   498,    19,   206,
     217,   498,   415,   415,   498,   415,   415,   166,   415,   596,
     602,   415,   415,   415,   415,    22,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   168,   169,   206,
     217,   251,   252,   411,   498,   414,   255,   392,   235,   235,
     217,   502,   235,   341,   235,   341,   235,   341,   230,   235,
     508,   230,   235,   508,   363,   600,   235,   508,   166,   414,
     253,   217,   503,   265,   304,   305,   304,   305,   414,   200,
     217,   452,   453,   497,   444,   444,   444,   415,   360,   217,
     468,   470,   438,   414,   217,   200,   217,   511,   455,   414,
     265,   515,   523,   525,   544,   511,   511,   544,    70,   392,
     564,   568,   217,   414,   544,   584,   586,   588,   511,   600,
     235,   508,   227,   600,   255,   511,   511,   511,   255,   511,
     255,   511,   600,   511,   446,   600,   576,   449,   235,   414,
     414,   511,   340,   255,   255,   255,   255,   255,   255,   414,
     200,   217,   254,   318,   254,   414,   414,   414,   255,   206,
     217,    13,   362,   594,   217,   255,   564,   562,   227,   255,
     255,   253,   254,   340,     1,    26,    28,    29,    38,    40,
      44,    52,    54,    58,    59,    65,   144,   259,   260,   265,
     291,   292,   303,   314,   315,   317,   319,   320,   321,   322,
     323,   324,   325,   326,   357,   365,   370,   371,   372,   373,
     374,   376,   380,   401,   415,   397,   234,   254,   234,   254,
     254,   254,   253,   254,   254,   254,   253,   253,   234,   254,
     234,   254,   234,   254,   415,    19,   206,   217,   498,   230,
     206,   217,   414,   254,   254,   206,   217,   414,     1,   254,
     253,   227,   255,   527,   521,   227,   235,   258,   529,   235,
     533,   235,   537,   235,   544,   541,   445,   544,   543,   448,
     235,   255,   517,   544,   414,   228,   264,   469,   480,   265,
     445,   549,   448,   554,   255,   254,    43,   227,   230,   233,
     451,   355,   228,   469,   480,    40,   219,   260,   339,   439,
     255,   254,    43,   265,   455,   414,   265,   235,   235,   235,
     564,   255,   255,   255,   235,   508,   255,   235,   511,   446,
     449,   235,   255,   254,   511,   414,   255,   235,   235,   235,
     235,   235,   255,   235,   235,   255,   511,   235,   397,   255,
     255,   235,   341,   254,   230,   274,   254,    43,   217,   378,
      20,   227,   318,   255,   254,   183,   451,   254,   260,   600,
     255,   227,   253,   252,   562,   166,   183,   217,   228,   233,
     395,   396,   341,   166,   414,   353,    61,   414,   217,   217,
     265,   208,    58,   414,   295,   166,   414,   358,   265,   265,
      10,    10,    11,   301,    13,     9,    42,   265,   265,   265,
     265,   265,   265,    66,   377,   265,   147,   148,   149,   150,
     151,   152,   153,   154,   160,   161,   166,   175,   176,   177,
     183,   186,   187,   195,   196,   197,   228,   340,   418,   414,
     422,   414,   252,   255,   392,   562,   414,   414,   255,   392,
     414,   420,   414,   424,   414,   428,   414,   234,   254,   415,
     254,   253,   414,   252,   255,   392,   562,   254,   253,   412,
     255,   392,   217,   507,   217,   531,   535,   539,   519,   512,
     414,   217,   264,   559,   260,   260,   414,   217,   200,   217,
     544,   414,   260,   414,   468,   486,   217,     8,   432,   437,
     414,   217,   414,   265,   571,   573,   368,   255,   254,   217,
     390,   235,   235,   235,   591,   362,   235,   383,   385,   417,
     387,   593,   579,   582,   235,   575,   254,   295,   407,   235,
     255,   392,   275,   225,   414,   217,   227,   255,   392,   200,
     217,   254,    20,   183,   451,   414,   414,   414,   318,   255,
     562,   255,   217,   217,   254,   217,   217,   227,   255,   295,
     414,    14,   414,   228,   228,   230,   208,   353,   414,   360,
     254,   254,   252,   332,   333,   333,   254,   254,   259,   379,
     432,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   596,   602,   415,   415,   596,   602,   415,   415,
     415,   415,   415,   415,   415,   415,   341,   511,   255,   544,
     255,   562,   227,   255,   255,   255,   255,   255,   255,   511,
     255,   544,   255,   544,   255,   426,   414,   414,   255,   562,
     227,   255,   255,   414,   255,   512,   228,   260,   255,   254,
      43,   451,    37,   350,   260,   228,    57,    63,   435,    67,
     436,   265,   255,   265,   254,   254,   414,   235,   585,   587,
     589,   254,   255,   254,   254,   254,   254,   254,   254,    70,
     568,   254,   577,   254,   255,   414,   353,   404,   409,   255,
     273,   255,   217,   255,   254,    43,   378,   392,   414,   414,
     255,    20,   253,   217,   395,   393,   353,   544,   414,   359,
     414,   414,   331,   254,   254,    56,   414,   378,   459,   460,
     295,   235,   235,   253,   562,   235,   235,   235,   544,   255,
     255,   253,   562,   255,   414,   414,   217,   414,   351,   544,
      47,   436,    46,   145,   433,   568,   568,   255,   254,   254,
     254,   254,   361,   362,   414,   414,   414,   414,   392,   568,
     254,   568,   255,   404,   221,   258,   414,   217,   255,   255,
     183,   451,   392,   255,   255,   260,   255,   255,   253,   318,
     414,   284,   255,   255,   260,   265,   460,   393,   419,   423,
     255,   255,   421,   425,   429,   235,   255,   255,   255,   259,
     265,    33,   434,   433,   435,   254,   562,   565,   566,   567,
     567,   414,   568,   568,   562,   563,   255,   255,   255,   255,
     255,   255,   600,   567,   568,   563,   166,   414,   598,   255,
     258,   414,   414,   255,   350,    12,   302,   295,    20,   255,
     255,   295,   230,   456,   427,   360,   440,   434,   452,   453,
     454,   562,   227,   600,   255,   255,   255,   567,   567,   255,
     255,   255,   563,   255,   414,   258,   599,   414,   258,   303,
     370,   371,   372,   373,   415,   265,   316,   392,   295,   295,
     353,   511,   455,   352,   347,   441,   255,   254,   255,   255,
     255,    53,   253,   599,   598,   259,   306,   309,   255,   353,
     353,   455,   414,   260,   265,   347,   562,   414,   253,   599,
     307,   296,   299,   303,   295,   414,   265,   295,   255,   260,
     360,    12,    23,    24,   293,   297,   265,   353,   265,   393,
     308,   295,   254,   260,   298,   414,   350,   259,   310,   313,
     255,   311,   303,   295,   360,   265,   300,   312,   310,   260,
     350
};

/* YYR1[RULE-NUM] -- Symbol kind of the left-hand side of rule RULE-NUM.  */
static const yytype_int16 yyr1[] =
{
       0,   262,   263,   263,   263,   263,   263,   263,   263,   263,
     263,   263,   263,   263,   263,   263,   263,   264,   264,   265,
     265,   266,   267,   267,   267,   268,   268,   269,   269,   270,
     271,   271,   271,   271,   272,   272,   273,   273,   274,   275,
     274,   276,   276,   276,   277,   278,   278,   280,   279,   281,
     282,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   283,   283,   283,   283,   283,
     283,   283,   283,   283,   283,   284,   284,   284,   284,   284,
     284,   284,   285,   285,   286,   286,   286,   287,   287,   288,
     289,   289,   290,   290,   291,   292,   292,   293,   293,   294,
     294,   295,   295,   296,   297,   298,   297,   299,   300,   299,
     301,   301,   302,   302,   303,   303,   303,   303,   303,   304,
     304,   305,   305,   307,   308,   306,   309,   306,   311,   312,
     310,   313,   310,   315,   316,   314,   317,   318,   318,   318,
     318,   318,   318,   318,   318,   320,   319,   321,   323,   322,
     324,   325,   325,   326,   326,   327,   327,   327,   327,   327,
     327,   327,   327,   327,   327,   327,   327,   327,   327,   328,
     328,   329,   329,   329,   329,   330,   330,   330,   330,   330,
     330,   330,   330,   330,   330,   330,   330,   330,   330,   330,
     330,   330,   331,   331,   332,   332,   333,   333,   333,   334,
     334,   334,   334,   335,   335,   336,   336,   336,   336,   336,
     336,   336,   337,   337,   338,   338,   339,   339,   340,   340,
     340,   341,   341,   341,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   343,
     343,   343,   343,   343,   343,   343,   343,   343,   343,   344,
     344,   345,   346,   346,   346,   347,   349,   348,   350,   351,
     352,   350,   354,   355,   353,   356,   356,   356,   356,   357,
     357,   357,   357,   357,   357,   357,   357,   357,   357,   357,
     357,   357,   357,   357,   357,   357,   357,   357,   358,   359,
     357,   360,   360,   360,   361,   361,   362,   362,   363,   363,
     364,   364,   364,   365,   365,   367,   368,   366,   366,   369,
     369,   369,   369,   369,   369,   370,   371,   372,   372,   372,
     373,   373,   374,   375,   375,   375,   376,   376,   377,   377,
     378,   378,   379,   379,   380,   380,   380,   382,   383,   381,
     384,   385,   381,   386,   387,   381,   389,   390,   388,   391,
     391,   391,   392,   392,   392,   392,   393,   393,   393,   394,
     394,   394,   395,   395,   395,   395,   395,   396,   396,   397,
     397,   398,   399,   399,   400,   400,   400,   400,   400,   400,
     400,   400,   400,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   401,
     401,   401,   401,   401,   401,   401,   401,   401,   401,   402,
     402,   402,   403,   403,   403,   403,   403,   404,   404,   405,
     406,   407,   405,   408,   409,   405,   410,   410,   410,   410,
     410,   410,   410,   410,   410,   410,   410,   410,   411,   412,
     410,   413,   413,   413,   413,   413,   413,   413,   414,   414,
     414,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   416,   417,   415,
     415,   415,   415,   415,   418,   419,   415,   415,   415,   420,
     421,   415,   415,   415,   415,   422,   423,   415,   415,   415,
     424,   425,   415,   415,   415,   426,   427,   415,   415,   415,
     428,   429,   415,   415,   415,   415,   415,   415,   415,   415,
     415,   415,   415,   415,   415,   415,   415,   415,   415,   415,
     430,   430,   430,   431,   431,   431,   431,   431,   431,   431,
     431,   431,   431,   431,   431,   431,   431,   431,   431,   431,
     431,   431,   431,   431,   432,   432,   433,   433,   433,   434,
     434,   435,   435,   435,   436,   436,   437,   438,   438,   438,
     439,   438,   440,   438,   441,   438,   442,   443,   443,   444,
     444,   444,   444,   444,   445,   445,   446,   446,   447,   447,
     447,   448,   448,   449,   449,   450,   450,   450,   451,   451,
     452,   452,   452,   453,   453,   454,   454,   455,   455,   455,
     456,   456,   457,   457,   457,   457,   457,   457,   458,   458,
     459,   459,   459,   460,   460,   460,   461,   461,   461,   462,
     462,   463,   463,   463,   464,   464,   465,   464,   466,   467,
     466,   468,   468,   469,   469,   470,   470,   470,   471,   471,
     471,   473,   472,   474,   474,   476,   475,   477,   477,   477,
     478,   479,   479,   480,   480,   481,   481,   482,   482,   484,
     485,   486,   483,   487,   487,   488,   488,   489,   490,   490,
     490,   490,   491,   491,   491,   492,   492,   494,   495,   496,
     493,   497,   497,   497,   497,   497,   497,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   498,   498,   498,   498,   498,   498,   498,
     498,   498,   498,   499,   499,   499,   499,   499,   499,   499,
     499,   500,   501,   501,   501,   502,   502,   502,   503,   503,
     503,   503,   503,   504,   504,   504,   504,   504,   505,   506,
     507,   505,   508,   508,   509,   509,   510,   510,   510,   510,
     511,   511,   512,   512,   513,   513,   513,   513,   514,   515,
     513,   513,   513,   513,   516,   517,   513,   518,   519,   513,
     513,   513,   513,   513,   513,   513,   513,   513,   513,   513,
     513,   513,   520,   521,   513,   513,   522,   523,   513,   524,
     525,   513,   526,   527,   513,   513,   528,   529,   513,   530,
     531,   513,   513,   532,   533,   513,   534,   535,   513,   513,
     536,   537,   513,   538,   539,   513,   540,   541,   513,   542,
     543,   513,   544,   544,   544,   546,   547,   548,   549,   545,
     551,   552,   553,   554,   550,   556,   557,   558,   559,   555,
     560,   560,   560,   560,   560,   560,   560,   561,   561,   561,
     561,   561,   562,   562,   562,   562,   562,   562,   562,   562,
     563,   563,   564,   565,   565,   566,   566,   567,   567,   568,
     568,   570,   571,   569,   572,   573,   569,   574,   575,   569,
     576,   577,   569,   578,   579,   569,   580,   581,   582,   580,
     583,   584,   585,   583,   586,   587,   583,   588,   589,   583,
     583,   590,   591,   583,   583,   592,   593,   583,   594,   594,
     595,   596,   597,   597,   597,   598,   598,   599,   599,   600,
     600,   601,   601,   602
};

/* YYR2[RULE-NUM] -- Number of symbols on the right-hand side of rule RULE-NUM.  */
static const yytype_int8 yyr2[] =
{
       0,     2,     0,     2,     2,     2,     2,     2,     2,     3,
       3,     2,     2,     2,     2,     2,     2,     1,     1,     1,
       1,     2,     0,     1,     1,     1,     1,     0,     2,     5,
       1,     1,     2,     2,     3,     2,     0,     2,     0,     0,
       3,     0,     2,     5,     3,     1,     2,     0,     4,     2,
       2,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     2,     3,     3,     3,
       3,     3,     0,     2,     3,     5,     5,     0,     1,     2,
       1,     3,     1,     3,     3,     3,     2,     1,     1,     1,
       2,     0,     1,     2,     0,     0,     4,     0,     0,     8,
       1,     1,     0,     2,     1,     1,     1,     1,     1,     1,
       2,     0,     1,     0,     0,     6,     0,     3,     0,     0,
       6,     0,     3,     0,     0,     9,     7,     1,     4,     3,
       3,     3,     6,     5,     5,     0,    10,     3,     0,     8,
       0,     7,     8,     4,     4,     1,     1,     1,     1,     2,
       2,     1,     1,     1,     2,     1,     2,     1,     1,     1,
       3,     1,     1,     1,     1,     3,     3,     4,     3,     3,
       4,     4,     3,     3,     3,     4,     3,     4,     3,     3,
       1,     5,     1,     3,     3,     4,     0,     3,     1,     1,
       1,     1,     1,     1,     4,     1,     2,     3,     3,     3,
       3,     2,     1,     3,     0,     3,     0,     4,     0,     2,
       3,     0,     2,     2,     1,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       3,     4,     4,     4,     4,     4,     4,     4,     4,     4,
       4,     4,     4,     4,     4,     3,     2,     2,     3,     4,
       4,     4,     4,     4,     4,     4,     4,     4,     4,     4,
       4,     3,     2,     2,     2,     2,     2,     3,     3,     3,
       3,     3,     4,     4,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     0,
       1,     4,     0,     1,     1,     3,     0,     5,     0,     0,
       0,     6,     0,     0,     6,     2,     2,     2,     2,     1,
       2,     2,     1,     1,     1,     1,     2,     1,     2,     2,
       2,     2,     1,     1,     1,     2,     2,     2,     0,     0,
       6,     0,     2,     2,     0,     2,     0,     2,     1,     3,
       1,     3,     2,     2,     3,     0,     0,     5,     1,     2,
       5,     5,     5,     6,     2,     1,     1,     1,     2,     3,
       2,     3,     4,     1,     1,     0,     1,     1,     1,     0,
       1,     3,     8,     7,     4,     3,     5,     0,     0,     9,
       0,     0,     9,     0,     0,     9,     0,     0,     6,     5,
       8,    10,     1,     2,     3,     4,     1,     2,     3,     1,
       1,     1,     2,     2,     2,     2,     4,     1,     3,     0,
       4,     7,     7,     3,     1,     1,     1,     2,     1,     1,
       1,     1,     1,     1,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     6,
       8,     6,     5,     6,     8,     8,     6,     1,     4,     2,
       0,     0,     7,     0,     0,     8,     3,     4,     3,     5,
       6,     5,     6,     8,     8,     6,     5,     6,     0,     0,
       5,     3,     4,     4,     5,     4,     3,     4,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     2,     2,     2,     2,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     2,     2,     2,
       2,     4,     3,     4,     5,     4,     4,     5,     4,     3,
       4,     3,     1,     1,     2,     4,     4,     0,     0,     9,
       1,     3,     3,     5,     0,     0,     8,     3,     3,     0,
       0,     8,     3,     3,     3,     0,     0,     8,     3,     3,
       0,     0,     8,     3,     4,     0,     0,     9,     4,     3,
       0,     0,     8,     3,     1,     1,     1,     1,     1,     1,
       1,     3,     3,     3,     1,     4,     3,     4,     3,     3,
       7,     8,     7,     4,     4,     4,     4,     4,     1,     6,
       7,     6,     6,     7,     6,     7,     6,     6,     6,     7,
       6,     6,     6,     5,     0,     1,     0,     1,     1,     0,
       1,     0,     1,     1,     0,     1,     5,     0,     2,     6,
       0,     4,     0,     9,     0,    11,     3,     3,     4,     1,
       1,     3,     3,     3,     1,     3,     1,     3,     0,     1,
       3,     3,     1,     1,     3,     0,     1,     3,     1,     1,
       1,     2,     3,     3,     5,     1,     1,     1,     1,     1,
       0,     1,     1,     4,     3,     3,     6,     5,     1,     3,
       0,     2,     2,     4,     6,     5,     4,     6,     5,     0,
       1,     0,     1,     1,     0,     2,     0,     4,     6,     0,
       6,     1,     3,     1,     2,     0,     1,     3,     0,     1,
       1,     0,     5,     3,     3,     0,     6,     0,     1,     1,
       1,     0,     2,     0,     1,     1,     2,     0,     1,     0,
       0,     0,    13,     0,     2,     0,     1,     3,     1,     1,
       2,     2,     0,     1,     1,     1,     3,     0,     0,     0,
       9,     1,     4,     3,     3,     6,     5,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     4,     4,     1,     3,     3,     0,     1,
       3,     3,     5,     0,     2,     2,     2,     2,     4,     0,
       0,     7,     1,     1,     1,     3,     3,     2,     4,     3,
       1,     2,     0,     4,     1,     1,     1,     1,     0,     0,
       6,     4,     4,     3,     0,     0,     7,     0,     0,     8,
       4,     2,     2,     3,     2,     3,     2,     2,     3,     3,
       3,     2,     0,     0,     6,     2,     0,     0,     6,     0,
       0,     6,     0,     0,     6,     1,     0,     0,     6,     0,
       0,     7,     1,     0,     0,     6,     0,     0,     7,     1,
       0,     0,     6,     0,     0,     7,     0,     0,     6,     0,
       0,     6,     1,     3,     3,     0,     0,     0,     0,    12,
       0,     0,     0,     0,    12,     0,     0,     0,     0,    13,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     3,     3,     5,     5,     6,     6,     8,     8,
       0,     1,     2,     3,     5,     1,     2,     1,     0,     0,
       1,     0,     0,    10,     0,     0,    10,     0,     0,    10,
       0,     0,    11,     0,     0,     7,     5,     0,     0,    10,
       3,     0,     0,    11,     0,     0,    11,     0,     0,    10,
       5,     0,     0,     9,     5,     0,     0,    10,     1,     3,
       0,     5,     5,     7,     9,     1,     2,     0,     3,     0,
       1,    11,    12,    13
};


enum { YYENOMEM = -2 };

#define yyerrok         (yyerrstatus = 0)
#define yyclearin       (yychar = DAS2_YYEMPTY)

#define YYACCEPT        goto yyacceptlab
#define YYABORT         goto yyabortlab
#define YYERROR         goto yyerrorlab
#define YYNOMEM         goto yyexhaustedlab


#define YYRECOVERING()  (!!yyerrstatus)

#define YYBACKUP(Token, Value)                                    \
  do                                                              \
    if (yychar == DAS2_YYEMPTY)                                        \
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
   Use DAS2_YYerror or DAS2_YYUNDEF. */
#define YYERRCODE DAS2_YYUNDEF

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
#if DAS2_YYDEBUG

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

#  elif defined DAS2_YYLTYPE_IS_TRIVIAL && DAS2_YYLTYPE_IS_TRIVIAL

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
#else /* !DAS2_YYDEBUG */
# define YYDPRINTF(Args) ((void) 0)
# define YY_SYMBOL_PRINT(Title, Kind, Value, Location)
# define YY_STACK_PRINT(Bottom, Top)
# define YY_REDUCE_PRINT(Rule)
#endif /* !DAS2_YYDEBUG */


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

    case YYSYMBOL_require_name_piece: /* require_name_piece  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_require_module_name: /* require_module_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_optional_require_guard: /* optional_require_guard  */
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

    case YYSYMBOL_expression_final_else: /* expression_final_else  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_elifs: /* expression_elifs  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_else_one_liner: /* expression_else_one_liner  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_one_liner: /* expression_if_one_liner  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_block: /* expression_if_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_else_block: /* expression_else_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_then_else: /* expression_if_then_else  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_if_then_else_oneliner: /* expression_if_then_else_oneliner  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_for_variable_name_with_pos_list: /* for_variable_name_with_pos_list  */
            { delete ((*yyvaluep).pNameWithPosList); }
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

    case YYSYMBOL_optional_for_annotations: /* optional_for_annotations  */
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

    case YYSYMBOL_optional_annotation_list_with_emit_semis: /* optional_annotation_list_with_emit_semis  */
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

    case YYSYMBOL_das_type_name: /* das_type_name  */
            { delete ((*yyvaluep).s); }
        break;

    case YYSYMBOL_function_declaration_header: /* function_declaration_header  */
            { ((*yyvaluep).pFuncDecl)->delRef(); }
        break;

    case YYSYMBOL_function_declaration: /* function_declaration  */
            { ((*yyvaluep).pFuncDecl)->delRef(); }
        break;

    case YYSYMBOL_expression_block_finally: /* expression_block_finally  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_block: /* expression_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_call_pipe_no_bracket: /* expr_call_pipe_no_bracket  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expression_any: /* expression_any  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expressions: /* expressions  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_expr_list: /* optional_expr_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_expr_map_tuple_list: /* optional_expr_map_tuple_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_type_declaration_no_options_list: /* type_declaration_no_options_list  */
            { deleteTypeDeclarationList(((*yyvaluep).pTypeDeclList)); }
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

    case YYSYMBOL_expression_return: /* expression_return  */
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

    case YYSYMBOL_expr_full_block: /* expr_full_block  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_full_block_assumed_piped: /* expr_full_block_assumed_piped  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_numeric_const: /* expr_numeric_const  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_assign_no_bracket: /* expr_assign_no_bracket  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_named_call: /* expr_named_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_method_call_no_bracket: /* expr_method_call_no_bracket  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_func_addr_name: /* func_addr_name  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_func_addr_expr: /* func_addr_expr  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_field_no_bracket: /* expr_field_no_bracket  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_call: /* expr_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr: /* expr  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_no_bracket: /* expr_no_bracket  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_generator: /* expr_generator  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_mtag_no_bracket: /* expr_mtag_no_bracket  */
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

    case YYSYMBOL_global_let_variable_name_with_pos_list: /* global_let_variable_name_with_pos_list  */
            { delete ((*yyvaluep).pNameWithPosList); }
        break;

    case YYSYMBOL_variable_declaration_list: /* variable_declaration_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_let_variable_declaration: /* let_variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_global_let_variable_declaration: /* global_let_variable_declaration  */
            { delete ((*yyvaluep).pVarDecl); }
        break;

    case YYSYMBOL_global_variable_declaration_list: /* global_variable_declaration_list  */
            { deleteVariableDeclarationList(((*yyvaluep).pVarDeclList)); }
        break;

    case YYSYMBOL_enum_expression: /* enum_expression  */
            { delete ((*yyvaluep).pEnumPair); }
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

    case YYSYMBOL_optional_expr_list_in_braces: /* optional_expr_list_in_braces  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_type_declaration_no_options_no_dim: /* type_declaration_no_options_no_dim  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_type_declaration: /* type_declaration  */
            { /* gc owns TypeDecl */ }
        break;

    case YYSYMBOL_make_decl: /* make_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_decl_no_bracket: /* make_decl_no_bracket  */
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

    case YYSYMBOL_make_struct_dim_list: /* make_struct_dim_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_dim_decl: /* make_struct_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_optional_make_struct_dim_decl: /* optional_make_struct_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_struct_decl: /* make_struct_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_tuple_call: /* make_tuple_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_dim_decl: /* make_dim_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_expr_map_tuple_list: /* expr_map_tuple_list  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_table_decl: /* make_table_decl  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_make_table_call: /* make_table_call  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_comprehension_element: /* comprehension_element  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_array_comprehension_where: /* array_comprehension_where  */
            { /* gc_node; */ }
        break;

    case YYSYMBOL_table_comprehension: /* table_comprehension  */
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
# if defined DAS2_YYLTYPE_IS_TRIVIAL && DAS2_YYLTYPE_IS_TRIVIAL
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

  yychar = DAS2_YYEMPTY; /* Cause a token to be read.  */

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
  if (yychar == DAS2_YYEMPTY)
    {
      YYDPRINTF ((stderr, "Reading a token\n"));
      yychar = yylex (&yylval, &yylloc, scanner);
    }

  if (yychar <= DAS2_YYEOF)
    {
      yychar = DAS2_YYEOF;
      yytoken = YYSYMBOL_YYEOF;
      YYDPRINTF ((stderr, "Now at end of input.\n"));
    }
  else if (yychar == DAS2_YYerror)
    {
      /* The scanner already issued an error message, process directly
         to error recovery.  But do not keep the error token as
         lookahead, it is too special and may lead us to an endless
         loop in error recovery. */
      yychar = DAS2_YYUNDEF;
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
  yychar = DAS2_YYEMPTY;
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
                das2_yyerror(scanner,"module name has to be first declaration",tokAt(scanner,(yylsp[0])), CompilationError::invalid_module);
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

  case 21: /* top_level_reader_macro: expr_reader SEMICOLON  */
                                   {
        (void)(yyvsp[-1].pExpression); // gc_node — Expression, don't delete
    }
    break;

  case 22: /* optional_public_or_private_module: %empty  */
                        { (yyval.b) = yyextra->g_Program->policies.default_module_public; }
    break;

  case 23: /* optional_public_or_private_module: "public"  */
                        { (yyval.b) = true; }
    break;

  case 24: /* optional_public_or_private_module: "private"  */
                        { (yyval.b) = false; }
    break;

  case 25: /* module_name: '$'  */
                    { (yyval.s) = new string("$"); }
    break;

  case 26: /* module_name: "name"  */
                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 27: /* optional_not_required: %empty  */
        { (yyval.b) = false; }
    break;

  case 28: /* optional_not_required: '!' "inscope"  */
                        { (yyval.b) = true; }
    break;

  case 29: /* module_declaration: "module" module_name optional_shared optional_public_or_private_module optional_not_required  */
                                                                                                                                    {
        yyextra->g_Program->thisModuleName = *(yyvsp[-3].s);
        yyextra->g_Program->thisModule->isPublic = (yyvsp[-1].b);
        yyextra->g_Program->thisModule->isModule = true;
        yyextra->g_Program->thisModule->visibleEverywhere = (yyvsp[0].b);
        if ( yyextra->g_Program->thisModule->name.empty() ) {
            yyextra->g_Program->library.renameModule(yyextra->g_Program->thisModule.get(),*(yyvsp[-3].s));
        } else if ( yyextra->g_Program->thisModule->name != *(yyvsp[-3].s) ){
            das2_yyerror(scanner,"this module already has a name " + yyextra->g_Program->thisModule->name,tokAt(scanner,(yylsp[-3])),
                CompilationError::already_declared_module_name);
        }
        if ( !yyextra->g_Program->policies.ignore_shared_modules ) {
            yyextra->g_Program->promoteToBuiltin = (yyvsp[-2].b);
        }
        delete (yyvsp[-3].s);
    }
    break;

  case 30: /* character_sequence: STRING_CHARACTER  */
                                                                                  { (yyval.s) = new string(); *(yyval.s) += (yyvsp[0].ch); }
    break;

  case 31: /* character_sequence: STRING_CHARACTER_ESC  */
                                                                                  { (yyval.s) = new string(); *(yyval.s) += "\\\\"; }
    break;

  case 32: /* character_sequence: character_sequence STRING_CHARACTER  */
                                                                                  { (yyval.s) = (yyvsp[-1].s); *(yyvsp[-1].s) += (yyvsp[0].ch); }
    break;

  case 33: /* character_sequence: character_sequence STRING_CHARACTER_ESC  */
                                                                                  { (yyval.s) = (yyvsp[-1].s); *(yyvsp[-1].s) += "\\\\"; }
    break;

  case 34: /* string_constant: "start of the string" character_sequence "end of the string"  */
                                                           { (yyval.s) = (yyvsp[-1].s); }
    break;

  case 35: /* string_constant: "start of the string" "end of the string"  */
                                                           { (yyval.s) = new string(); }
    break;

  case 36: /* format_string: %empty  */
        { (yyval.s) = new string(); }
    break;

  case 37: /* format_string: format_string STRING_CHARACTER  */
                                                 { (yyval.s) = (yyvsp[-1].s); (yyvsp[-1].s)->push_back((yyvsp[0].ch)); }
    break;

  case 38: /* optional_format_string: %empty  */
        { (yyval.s) = new string(""); }
    break;

  case 39: /* $@1: %empty  */
            { das2_strfmt(scanner); }
    break;

  case 40: /* optional_format_string: ':' $@1 format_string  */
                                                         { (yyval.s) = (yyvsp[0].s); }
    break;

  case 41: /* string_builder_body: %empty  */
        {
        (yyval.pExpression) = new ExprStringBuilder(tokAt(scanner,(yyloc)));
    }
    break;

  case 42: /* string_builder_body: string_builder_body character_sequence  */
                                                                                  {
        bool err;
        auto esconst = unescapeString(*(yyvsp[0].s),&err);
        if ( err ) das2_yyerror(scanner,"invalid escape sequence",tokAt(scanner,(yylsp[-1])), CompilationError::invalid_escape);
        auto sc = new ExprConstString(tokAt(scanner,(yylsp[0])),esconst);
        delete (yyvsp[0].s);
        static_cast<ExprStringBuilder *>((yyvsp[-1].pExpression))->elements.push_back(sc);
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 43: /* string_builder_body: string_builder_body "{" expr optional_format_string "}"  */
                                                                                                                                     {
        auto se = (yyvsp[-2].pExpression);
        if ( !(yyvsp[-1].s)->empty() ) {
            auto call_fmt = new ExprCall(tokRangeAt(scanner,(yylsp[-2]),(yylsp[-1])), "_::fmt");
            call_fmt->arguments.push_back(new ExprConstString(tokAt(scanner,(yylsp[-1])),":" + *(yyvsp[-1].s)));
            call_fmt->arguments.push_back(se);
            se = call_fmt;
        }
        static_cast<ExprStringBuilder *>((yyvsp[-4].pExpression))->elements.push_back(se);
        (yyval.pExpression) = (yyvsp[-4].pExpression);
        delete (yyvsp[-1].s);
    }
    break;

  case 44: /* string_builder: "start of the string" string_builder_body "end of the string"  */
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
            (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
        }
    }
    break;

  case 45: /* reader_character_sequence: STRING_CHARACTER  */
                               {
        if ( !yyextra->g_ReaderMacro->accept(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, (yyvsp[0].ch), tokAt(scanner,(yylsp[0]))) ) {
            das2_yyend_reader(scanner);
        }
    }
    break;

  case 46: /* reader_character_sequence: reader_character_sequence STRING_CHARACTER  */
                                                                {
        if ( !yyextra->g_ReaderMacro->accept(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, (yyvsp[0].ch), tokAt(scanner,(yylsp[0]))) ) {
            das2_yyend_reader(scanner);
        }
    }
    break;

  case 47: /* $@2: %empty  */
                                        {
        auto macros = yyextra->g_Program->getReaderMacro(*(yyvsp[0].s));
        if ( macros.size()==0 ) {
            das2_yyerror(scanner,"reader macro " + *(yyvsp[0].s) + " not found",tokAt(scanner,(yylsp[0])),
                CompilationError::lookup_macro);
            if ( yychar == '~' ) {
                yyextra->g_ReaderMacro = das_unknown_reader_macro();
                yyextra->g_ReaderExpr = new ExprReader(tokAt(scanner,(yylsp[-1])),yyextra->g_ReaderMacro);
                yyclearin ;
                das2_yybegin_reader(scanner);
            }
        } else if ( macros.size()>1 ) {
            string options;
            for ( auto & x : macros ) {
                options += "\t" + x->module->name + "::" + x->name + "\n";
            }
            das2_yyerror(scanner,"too many options for the reader macro " + *(yyvsp[0].s) +  "\n" + options, tokAt(scanner,(yylsp[0])),
                CompilationError::ambiguous_macro);
        } else if ( yychar != '~' ) {
            das2_yyerror(scanner,"expecting ~ after the reader macro", tokAt(scanner,(yylsp[0])),
                CompilationError::invalid_macro);
        } else {
            yyextra->g_ReaderMacro = macros.back();
            yyextra->g_ReaderExpr = new ExprReader(tokAt(scanner,(yylsp[-1])),yyextra->g_ReaderMacro);
            yyclearin ;
            das2_yybegin_reader(scanner);
        }
    }
    break;

  case 48: /* expr_reader: '%' name_in_namespace $@2 reader_character_sequence  */
                                     {
        yyextra->g_ReaderExpr->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[0]));
        (yyval.pExpression) = yyextra->g_ReaderExpr;
        int thisLine = 0;
        FileInfo * info = nullptr;
        if ( auto seqt = yyextra->g_ReaderMacro->suffix(yyextra->g_Program.get(), yyextra->g_Program->thisModule.get(), yyextra->g_ReaderExpr, thisLine, info, tokAt(scanner,(yylsp[0]))) ) {
            das2_accept_sequence(scanner,seqt,strlen(seqt),thisLine,info,yyextra->g_ReaderExpr->at);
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

  case 49: /* options_declaration: "options" annotation_argument_list  */
                                                   {
        for ( auto & opt : *(yyvsp[0].aaList) ) {
            if ( yyextra->g_Access->isOptionAllowed(opt.name, yyextra->g_Program->thisModule->fileName) ) {
                if ( yyextra->g_Access->isOptionBlocked(opt.name, yyextra->g_Program->thisModule->fileName) ) {
                    // blocked: ok to write, silently ignored (not applied)
                } else {
                    yyextra->g_Program->options.push_back(opt);
                }
            } else {
                das2_yyerror(scanner,"option " + opt.name + " is not allowed here",
                    tokAt(scanner,(yylsp[0])), CompilationError::invalid_options);
            }
        }
        delete (yyvsp[0].aaList);
    }
    break;

  case 51: /* require_name_piece: "name"  */
                   { (yyval.s) = (yyvsp[0].s); }
    break;

  case 52: /* require_name_piece: "capture"  */
                    { (yyval.s) = new string("capture"); }
    break;

  case 53: /* require_name_piece: "for"  */
                { (yyval.s) = new string("for"); }
    break;

  case 54: /* require_name_piece: "while"  */
                  { (yyval.s) = new string("while"); }
    break;

  case 55: /* require_name_piece: "if"  */
               { (yyval.s) = new string("if"); }
    break;

  case 56: /* require_name_piece: "static_if"  */
                      { (yyval.s) = new string("static_if"); }
    break;

  case 57: /* require_name_piece: "elif"  */
                 { (yyval.s) = new string("elif"); }
    break;

  case 58: /* require_name_piece: "static_elif"  */
                        { (yyval.s) = new string("static_elif"); }
    break;

  case 59: /* require_name_piece: "else"  */
                 { (yyval.s) = new string("else"); }
    break;

  case 60: /* require_name_piece: "finally"  */
                    { (yyval.s) = new string("finally"); }
    break;

  case 61: /* require_name_piece: "def"  */
                { (yyval.s) = new string("def"); }
    break;

  case 62: /* require_name_piece: "with"  */
                 { (yyval.s) = new string("with"); }
    break;

  case 63: /* require_name_piece: "aka"  */
                { (yyval.s) = new string("aka"); }
    break;

  case 64: /* require_name_piece: "assume"  */
                   { (yyval.s) = new string("assume"); }
    break;

  case 65: /* require_name_piece: "let"  */
                { (yyval.s) = new string("let"); }
    break;

  case 66: /* require_name_piece: "uninitialized"  */
                          { (yyval.s) = new string("uninitialized"); }
    break;

  case 67: /* require_name_piece: "var"  */
                { (yyval.s) = new string("var"); }
    break;

  case 68: /* require_name_piece: "struct"  */
                   { (yyval.s) = new string("struct"); }
    break;

  case 69: /* require_name_piece: "class"  */
                  { (yyval.s) = new string("class"); }
    break;

  case 70: /* require_name_piece: "enum"  */
                 { (yyval.s) = new string("enum"); }
    break;

  case 71: /* require_name_piece: "try"  */
                { (yyval.s) = new string("try"); }
    break;

  case 72: /* require_name_piece: "recover"  */
                  { (yyval.s) = new string("recover"); }
    break;

  case 73: /* require_name_piece: "typedef"  */
                    { (yyval.s) = new string("typedef"); }
    break;

  case 74: /* require_name_piece: "typedecl"  */
                     { (yyval.s) = new string("typedecl"); }
    break;

  case 75: /* require_name_piece: "label"  */
                  { (yyval.s) = new string("label"); }
    break;

  case 76: /* require_name_piece: "goto"  */
                 { (yyval.s) = new string("goto"); }
    break;

  case 77: /* require_name_piece: "module"  */
                   { (yyval.s) = new string("module"); }
    break;

  case 78: /* require_name_piece: "public"  */
                   { (yyval.s) = new string("public"); }
    break;

  case 79: /* require_name_piece: "options"  */
                    { (yyval.s) = new string("options"); }
    break;

  case 80: /* require_name_piece: "operator"  */
                     { (yyval.s) = new string("operator"); }
    break;

  case 81: /* require_name_piece: "require"  */
                    { (yyval.s) = new string("require"); }
    break;

  case 82: /* require_name_piece: "block"  */
                   { (yyval.s) = new string("block"); }
    break;

  case 83: /* require_name_piece: "function"  */
                      { (yyval.s) = new string("function"); }
    break;

  case 84: /* require_name_piece: "lambda"  */
                    { (yyval.s) = new string("lambda"); }
    break;

  case 85: /* require_name_piece: "generator"  */
                      { (yyval.s) = new string("generator"); }
    break;

  case 86: /* require_name_piece: "tuple"  */
                   { (yyval.s) = new string("tuple"); }
    break;

  case 87: /* require_name_piece: "variant"  */
                     { (yyval.s) = new string("variant"); }
    break;

  case 88: /* require_name_piece: "const"  */
                  { (yyval.s) = new string("const"); }
    break;

  case 89: /* require_name_piece: "continue"  */
                     { (yyval.s) = new string("continue"); }
    break;

  case 90: /* require_name_piece: "where"  */
                  { (yyval.s) = new string("where"); }
    break;

  case 91: /* require_name_piece: "cast"  */
                 { (yyval.s) = new string("cast"); }
    break;

  case 92: /* require_name_piece: "upcast"  */
                   { (yyval.s) = new string("upcast"); }
    break;

  case 93: /* require_name_piece: "pass"  */
                 { (yyval.s) = new string("pass"); }
    break;

  case 94: /* require_name_piece: "reinterpret"  */
                        { (yyval.s) = new string("reinterpret"); }
    break;

  case 95: /* require_name_piece: "override"  */
                     { (yyval.s) = new string("override"); }
    break;

  case 96: /* require_name_piece: "sealed"  */
                   { (yyval.s) = new string("sealed"); }
    break;

  case 97: /* require_name_piece: "template"  */
                     { (yyval.s) = new string("template"); }
    break;

  case 98: /* require_name_piece: "abstract"  */
                     { (yyval.s) = new string("abstract"); }
    break;

  case 99: /* require_name_piece: "expect"  */
                   { (yyval.s) = new string("expect"); }
    break;

  case 100: /* require_name_piece: "table"  */
                  { (yyval.s) = new string("table"); }
    break;

  case 101: /* require_name_piece: "array"  */
                  { (yyval.s) = new string("array"); }
    break;

  case 102: /* require_name_piece: "fixed_array"  */
                        { (yyval.s) = new string("fixed_array"); }
    break;

  case 103: /* require_name_piece: "default"  */
                    { (yyval.s) = new string("default"); }
    break;

  case 104: /* require_name_piece: "iterator"  */
                     { (yyval.s) = new string("iterator"); }
    break;

  case 105: /* require_name_piece: "in"  */
               { (yyval.s) = new string("in"); }
    break;

  case 106: /* require_name_piece: "implicit"  */
                     { (yyval.s) = new string("implicit"); }
    break;

  case 107: /* require_name_piece: "explicit"  */
                     { (yyval.s) = new string("explicit"); }
    break;

  case 108: /* require_name_piece: "shared"  */
                   { (yyval.s) = new string("shared"); }
    break;

  case 109: /* require_name_piece: "private"  */
                    { (yyval.s) = new string("private"); }
    break;

  case 110: /* require_name_piece: "smart_ptr"  */
                      { (yyval.s) = new string("smart_ptr"); }
    break;

  case 111: /* require_name_piece: "unsafe"  */
                   { (yyval.s) = new string("unsafe"); }
    break;

  case 112: /* require_name_piece: "inscope"  */
                    { (yyval.s) = new string("inscope"); }
    break;

  case 113: /* require_name_piece: "static"  */
                   { (yyval.s) = new string("static"); }
    break;

  case 114: /* require_name_piece: "as"  */
               { (yyval.s) = new string("as"); }
    break;

  case 115: /* require_name_piece: "is"  */
               { (yyval.s) = new string("is"); }
    break;

  case 116: /* require_name_piece: "deref"  */
                  { (yyval.s) = new string("deref"); }
    break;

  case 117: /* require_name_piece: "addr"  */
                 { (yyval.s) = new string("addr"); }
    break;

  case 118: /* require_name_piece: "null"  */
                 { (yyval.s) = new string("null"); }
    break;

  case 119: /* require_name_piece: "return"  */
                   { (yyval.s) = new string("return"); }
    break;

  case 120: /* require_name_piece: "yield"  */
                  { (yyval.s) = new string("yield"); }
    break;

  case 121: /* require_name_piece: "break"  */
                  { (yyval.s) = new string("break"); }
    break;

  case 122: /* require_name_piece: "typeinfo"  */
                     { (yyval.s) = new string("typeinfo"); }
    break;

  case 123: /* require_name_piece: "type"  */
                 { (yyval.s) = new string("type"); }
    break;

  case 124: /* require_name_piece: "new"  */
                 { (yyval.s) = new string("new"); }
    break;

  case 125: /* require_name_piece: "delete"  */
                   { (yyval.s) = new string("delete"); }
    break;

  case 126: /* require_name_piece: "true"  */
                 { (yyval.s) = new string("true"); }
    break;

  case 127: /* require_name_piece: "false"  */
                  { (yyval.s) = new string("false"); }
    break;

  case 128: /* require_name_piece: "auto"  */
                  { (yyval.s) = new string("auto"); }
    break;

  case 129: /* require_name_piece: "bool"  */
                  { (yyval.s) = new string("bool"); }
    break;

  case 130: /* require_name_piece: "void"  */
                  { (yyval.s) = new string("void"); }
    break;

  case 131: /* require_name_piece: "string"  */
                    { (yyval.s) = new string("string"); }
    break;

  case 132: /* require_name_piece: "range64"  */
                     { (yyval.s) = new string("range64"); }
    break;

  case 133: /* require_name_piece: "urange64"  */
                      { (yyval.s) = new string("urange64"); }
    break;

  case 134: /* require_name_piece: "range"  */
                   { (yyval.s) = new string("range"); }
    break;

  case 135: /* require_name_piece: "urange"  */
                    { (yyval.s) = new string("urange"); }
    break;

  case 136: /* require_name_piece: "int"  */
                 { (yyval.s) = new string("int"); }
    break;

  case 137: /* require_name_piece: "int8"  */
                  { (yyval.s) = new string("int8"); }
    break;

  case 138: /* require_name_piece: "int16"  */
                   { (yyval.s) = new string("int16"); }
    break;

  case 139: /* require_name_piece: "int64"  */
                   { (yyval.s) = new string("int64"); }
    break;

  case 140: /* require_name_piece: "int2"  */
                  { (yyval.s) = new string("int2"); }
    break;

  case 141: /* require_name_piece: "int3"  */
                  { (yyval.s) = new string("int3"); }
    break;

  case 142: /* require_name_piece: "int4"  */
                  { (yyval.s) = new string("int4"); }
    break;

  case 143: /* require_name_piece: "uint"  */
                  { (yyval.s) = new string("uint"); }
    break;

  case 144: /* require_name_piece: "bitfield"  */
                      { (yyval.s) = new string("bitfield"); }
    break;

  case 145: /* require_name_piece: "uint8"  */
                   { (yyval.s) = new string("uint8"); }
    break;

  case 146: /* require_name_piece: "uint16"  */
                    { (yyval.s) = new string("uint16"); }
    break;

  case 147: /* require_name_piece: "uint64"  */
                    { (yyval.s) = new string("uint64"); }
    break;

  case 148: /* require_name_piece: "uint2"  */
                   { (yyval.s) = new string("uint2"); }
    break;

  case 149: /* require_name_piece: "uint3"  */
                   { (yyval.s) = new string("uint3"); }
    break;

  case 150: /* require_name_piece: "uint4"  */
                   { (yyval.s) = new string("uint4"); }
    break;

  case 151: /* require_name_piece: "double"  */
                    { (yyval.s) = new string("double"); }
    break;

  case 152: /* require_name_piece: "float"  */
                   { (yyval.s) = new string("float"); }
    break;

  case 153: /* require_name_piece: "float2"  */
                    { (yyval.s) = new string("float2"); }
    break;

  case 154: /* require_name_piece: "float3"  */
                    { (yyval.s) = new string("float3"); }
    break;

  case 155: /* require_name_piece: "float4"  */
                    { (yyval.s) = new string("float4"); }
    break;

  case 156: /* require_name_piece: "float16"  */
                     { (yyval.s) = new string("float16"); }
    break;

  case 157: /* require_name_piece: "half2"  */
                   { (yyval.s) = new string("half2"); }
    break;

  case 158: /* require_name_piece: "half3"  */
                   { (yyval.s) = new string("half3"); }
    break;

  case 159: /* require_name_piece: "half4"  */
                   { (yyval.s) = new string("half4"); }
    break;

  case 160: /* require_name_piece: "half8"  */
                   { (yyval.s) = new string("half8"); }
    break;

  case 161: /* require_name_piece: "short2"  */
                    { (yyval.s) = new string("short2"); }
    break;

  case 162: /* require_name_piece: "short3"  */
                    { (yyval.s) = new string("short3"); }
    break;

  case 163: /* require_name_piece: "short4"  */
                    { (yyval.s) = new string("short4"); }
    break;

  case 164: /* require_name_piece: "short8"  */
                    { (yyval.s) = new string("short8"); }
    break;

  case 165: /* require_name_piece: "ushort2"  */
                     { (yyval.s) = new string("ushort2"); }
    break;

  case 166: /* require_name_piece: "ushort3"  */
                     { (yyval.s) = new string("ushort3"); }
    break;

  case 167: /* require_name_piece: "ushort4"  */
                     { (yyval.s) = new string("ushort4"); }
    break;

  case 168: /* require_name_piece: "ushort8"  */
                     { (yyval.s) = new string("ushort8"); }
    break;

  case 169: /* require_name_piece: "byte2"  */
                   { (yyval.s) = new string("byte2"); }
    break;

  case 170: /* require_name_piece: "byte3"  */
                   { (yyval.s) = new string("byte3"); }
    break;

  case 171: /* require_name_piece: "byte4"  */
                   { (yyval.s) = new string("byte4"); }
    break;

  case 172: /* require_name_piece: "byte8"  */
                   { (yyval.s) = new string("byte8"); }
    break;

  case 173: /* require_name_piece: "byte16"  */
                    { (yyval.s) = new string("byte16"); }
    break;

  case 174: /* require_name_piece: "ubyte2"  */
                    { (yyval.s) = new string("ubyte2"); }
    break;

  case 175: /* require_name_piece: "ubyte3"  */
                    { (yyval.s) = new string("ubyte3"); }
    break;

  case 176: /* require_name_piece: "ubyte4"  */
                    { (yyval.s) = new string("ubyte4"); }
    break;

  case 177: /* require_name_piece: "ubyte8"  */
                    { (yyval.s) = new string("ubyte8"); }
    break;

  case 178: /* require_name_piece: "ubyte16"  */
                     { (yyval.s) = new string("ubyte16"); }
    break;

  case 179: /* require_name_piece: "vfloat8"  */
                     { (yyval.s) = new string("vfloat8"); }
    break;

  case 180: /* require_name_piece: "vfloat16"  */
                      { (yyval.s) = new string("vfloat16"); }
    break;

  case 181: /* require_name_piece: "vint8"  */
                   { (yyval.s) = new string("vint8"); }
    break;

  case 182: /* require_name_piece: "vint16"  */
                    { (yyval.s) = new string("vint16"); }
    break;

  case 183: /* require_name_piece: "vuint8"  */
                    { (yyval.s) = new string("vuint8"); }
    break;

  case 184: /* require_name_piece: "vuint16"  */
                     { (yyval.s) = new string("vuint16"); }
    break;

  case 185: /* require_name_piece: "byte32"  */
                    { (yyval.s) = new string("byte32"); }
    break;

  case 186: /* require_name_piece: "byte64"  */
                    { (yyval.s) = new string("byte64"); }
    break;

  case 187: /* require_name_piece: "ubyte32"  */
                     { (yyval.s) = new string("ubyte32"); }
    break;

  case 188: /* require_name_piece: "ubyte64"  */
                     { (yyval.s) = new string("ubyte64"); }
    break;

  case 189: /* require_name_piece: "short16"  */
                     { (yyval.s) = new string("short16"); }
    break;

  case 190: /* require_name_piece: "short32"  */
                     { (yyval.s) = new string("short32"); }
    break;

  case 191: /* require_name_piece: "ushort16"  */
                      { (yyval.s) = new string("ushort16"); }
    break;

  case 192: /* require_name_piece: "ushort32"  */
                      { (yyval.s) = new string("ushort32"); }
    break;

  case 193: /* require_name_piece: "half16"  */
                    { (yyval.s) = new string("half16"); }
    break;

  case 194: /* require_name_piece: "half32"  */
                    { (yyval.s) = new string("half32"); }
    break;

  case 195: /* require_module_name: require_name_piece  */
                                 {
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 196: /* require_module_name: '%' require_module_name  */
                                     {
        *(yyvsp[0].s) = "%" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 197: /* require_module_name: '.' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "./" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 198: /* require_module_name: ".." '/' require_module_name  */
                                            {
        *(yyvsp[0].s) = "../" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 199: /* require_module_name: '%' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "%/" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 200: /* require_module_name: require_module_name '.' require_name_piece  */
                                                              {
        *(yyvsp[-2].s) += ".";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 201: /* require_module_name: require_module_name '/' require_name_piece  */
                                                              {
        *(yyvsp[-2].s) += "/";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 202: /* optional_require_guard: %empty  */
                                            { (yyval.s) = nullptr; }
    break;

  case 203: /* optional_require_guard: '?' require_module_name  */
                                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 204: /* require_module: optional_require_guard require_module_name is_public_module  */
                                                                                       {
        ast_requireModule(scanner,(yyvsp[-1].s),nullptr,(yyvsp[0].b),tokAt(scanner,(yylsp[-1])),(yyvsp[-2].s));
    }
    break;

  case 205: /* require_module: optional_require_guard require_module_name "as" "name" is_public_module  */
                                                                                                            {
        ast_requireModule(scanner,(yyvsp[-3].s),(yyvsp[-1].s),(yyvsp[0].b),tokAt(scanner,(yylsp[-3])),(yyvsp[-4].s));
    }
    break;

  case 206: /* require_module: optional_require_guard '[' "name" ']' is_public_module  */
                                                                                {
        ast_requireModuleGroup(scanner,(yyvsp[-2].s),(yyvsp[0].b),tokAt(scanner,(yylsp[-2])),(yyvsp[-4].s));
    }
    break;

  case 207: /* is_public_module: %empty  */
                    { (yyval.b) = false; }
    break;

  case 208: /* is_public_module: "public"  */
                    { (yyval.b) = true; }
    break;

  case 212: /* expect_error: "integer constant"  */
                   {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[0].i))] ++;
    }
    break;

  case 213: /* expect_error: "integer constant" ':' "integer constant"  */
                                      {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[-2].i))] += (yyvsp[0].i);
    }
    break;

  case 214: /* expression_label: "label" "integer constant" ':'  */
                                          {
        (yyval.pExpression) = new ExprLabel(tokAt(scanner,(yylsp[-2])),(yyvsp[-1].i));
    }
    break;

  case 215: /* expression_goto: "goto" "label" "integer constant"  */
                                                {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yylsp[-2])),(yyvsp[0].i));
    }
    break;

  case 216: /* expression_goto: "goto" expr  */
                               {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 217: /* elif_or_static_elif: "elif"  */
                          { (yyval.b) = false; }
    break;

  case 218: /* elif_or_static_elif: "static_elif"  */
                          { (yyval.b) = true; }
    break;

  case 223: /* expression_else: expression_elifs expression_final_else  */
                                                            {
        (yyval.pExpression) = (yyvsp[0].pExpression);
        auto arms = (yyvsp[-1].pExpression) ? static_cast<ExprBlock *>((yyvsp[-1].pExpression))->list : vector<ExpressionPtr>();
        for ( size_t i = arms.size(); i-- != 0; ) {
            auto eite = static_cast<ExprIfThenElse *>(arms[i]);
            eite->if_false = (yyval.pExpression);
            if ( (yyval.pExpression) ) eite->at = LineInfo(eite->at, (yyval.pExpression)->at);
            (yyval.pExpression) = eite;
        }
    }
    break;

  case 224: /* expression_final_else: %empty  */
                                                           { (yyval.pExpression) = nullptr; }
    break;

  case 225: /* $@3: %empty  */
                                           {
    }
    break;

  case 226: /* expression_final_else: "else" optional_emit_semis $@3 expression_else_block  */
                                   {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 227: /* expression_elifs: %empty  */
                                                           { (yyval.pExpression) = nullptr; }
    break;

  case 228: /* $@4: %empty  */
                                                                                                {
    }
    break;

  case 229: /* expression_elifs: expression_elifs elif_or_static_elif '(' expr ')' optional_emit_semis $@4 expression_else_block  */
                                   {
        auto eite = new ExprIfThenElse(tokRangeAt(scanner,(yylsp[-6]),(yylsp[0])),(yyvsp[-4].pExpression),(yyvsp[0].pExpression),nullptr);
        eite->isStatic = (yyvsp[-6].b);
        (yyval.pExpression) = (yyvsp[-7].pExpression) ? (yyvsp[-7].pExpression) : new ExprBlock();
        static_cast<ExprBlock *>((yyval.pExpression))->list.push_back(eite);
    }
    break;

  case 230: /* if_or_static_if: "if"  */
                        { (yyval.b) = false; }
    break;

  case 231: /* if_or_static_if: "static_if"  */
                        { (yyval.b) = true; }
    break;

  case 232: /* expression_else_one_liner: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 233: /* expression_else_one_liner: "else" expression_if_one_liner  */
                                                      {
            (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 234: /* expression_if_one_liner: expr_no_bracket  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 235: /* expression_if_one_liner: expression_return  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 236: /* expression_if_one_liner: expression_yield  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 237: /* expression_if_one_liner: expression_break  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 238: /* expression_if_one_liner: expression_continue  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 243: /* $@5: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 244: /* $@6: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 245: /* expression_if_block: '{' $@5 expressions $@6 '}' expression_block_finally  */
                                        {
        (yyval.pExpression) = (yyvsp[-3].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-5]),(yylsp[0]));
        if ( (yyvsp[0].pExpression) ) {
            auto pF = (ExprBlock *) (yyvsp[0].pExpression);
            auto pB = (ExprBlock *) (yyval.pExpression);
            swap ( pB->finalList, pF->list );
            // gc_node — don't delete Expression
        }
    }
    break;

  case 246: /* $@7: %empty  */
       {
        yyextra->das_keyword = false;
    }
    break;

  case 247: /* expression_if_block: $@7 expression_if_one_liner SEMICOLON  */
                                               {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyloc) = (yylsp[-1]);
    }
    break;

  case 248: /* $@8: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 249: /* $@9: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 250: /* expression_else_block: '{' $@8 expressions $@9 '}' expression_block_finally  */
                                        {
        (yyval.pExpression) = (yyvsp[-3].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-5]),(yylsp[0]));
        if ( (yyvsp[0].pExpression) ) {
            auto pF = (ExprBlock *) (yyvsp[0].pExpression);
            auto pB = (ExprBlock *) (yyval.pExpression);
            swap ( pB->finalList, pF->list );
            // gc_node — don't delete Expression
        }
    }
    break;

  case 251: /* $@10: %empty  */
       {
        yyextra->das_keyword = false;
    }
    break;

  case 252: /* expression_else_block: $@10 expression_if_one_liner SEMICOLON  */
                                               {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyloc) = (yylsp[-1]);
    }
    break;

  case 253: /* $@11: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 254: /* $@12: %empty  */
                                                                  {
    }
    break;

  case 255: /* expression_if_then_else: $@11 if_or_static_if '(' expr ')' optional_emit_semis $@12 expression_if_block expression_else  */
                                                       {
        yyextra->das_keyword = false;
        auto blk = (yyvsp[-1].pExpression)->rtti_isBlock() ? static_cast<ExprBlock *>((yyvsp[-1].pExpression)) : ast_wrapInBlock((yyvsp[-1].pExpression));
        auto eite = new ExprIfThenElse(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),blk,(yyvsp[0].pExpression));
        eite->isStatic = (yyvsp[-7].b);
        (yyval.pExpression) = eite;
    }
    break;

  case 256: /* expression_if_then_else_oneliner: expression_if_one_liner "if" '(' expr ')' expression_else_one_liner SEMICOLON  */
                                                                                                                      {
        (yyval.pExpression) = new ExprIfThenElse(tokRangeAt(scanner,(yylsp[-6]),(yylsp[-1])),(yyvsp[-3].pExpression),ast_wrapInBlock((yyvsp[-6].pExpression)),(yyvsp[-1].pExpression) ? ast_wrapInBlock((yyvsp[-1].pExpression)) : nullptr);
    }
    break;

  case 257: /* for_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 258: /* for_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 259: /* for_variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 260: /* for_variable_name_with_pos_list: '(' tuple_expansion ')'  */
                                       {
        auto pSL = new vector<VariableNameAndPosition>();
        for ( auto & x : *(yyvsp[-1].pNameList) ) {
            das_checkName(scanner,x,tokAt(scanner,(yylsp[-1])));
        }
        pSL->push_back(VariableNameAndPosition((yyvsp[-1].pNameList),tokAt(scanner,(yylsp[-1]))));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 261: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 262: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 263: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 264: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' '(' tuple_expansion ')'  */
                                                                                 {
        for ( auto & x : *(yyvsp[-1].pNameList) ) {
            das_checkName(scanner,x,tokAt(scanner,(yylsp[-1])));
        }
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition((yyvsp[-1].pNameList),tokAt(scanner,(yylsp[-1]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
    }
    break;

  case 265: /* $@13: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 266: /* expression_for_loop: $@13 "for" optional_for_annotations '(' for_variable_name_with_pos_list "in" expr_list ')' optional_emit_semis expression_block  */
                                                                                                                                                                    {
        yyextra->das_keyword = false;
        (yyval.pExpression) = ast_forLoop(scanner,(yyvsp[-5].pNameWithPosList),(yyvsp[-3].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),(yyvsp[-7].aaList));
    }
    break;

  case 267: /* expression_unsafe: "unsafe" optional_emit_semis expression_block  */
                                                                    {
        auto pUnsafe = new ExprUnsafe(tokAt(scanner,(yyloc)));
        pUnsafe->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pUnsafe;
    }
    break;

  case 268: /* $@14: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 269: /* expression_while_loop: $@14 "while" optional_for_annotations '(' expr ')' optional_emit_semis expression_block  */
                                                                                                                        {
        yyextra->das_keyword = false;
        auto pWhile = new ExprWhile(tokAt(scanner,(yyloc)));
        pWhile->cond = (yyvsp[-3].pExpression);
        pWhile->body = (yyvsp[0].pExpression);
        if ( (yyvsp[-5].aaList) ) { pWhile->annotations = move(*(yyvsp[-5].aaList)); delete (yyvsp[-5].aaList); }
        ((ExprBlock *)(yyvsp[0].pExpression))->inTheLoop = true;
        (yyval.pExpression) = pWhile;
    }
    break;

  case 270: /* with_keyword_on: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 271: /* expression_with: with_keyword_on "with" '(' expr ')' optional_emit_semis expression_block  */
                                                                                                     {
        yyextra->das_keyword = false;
        auto pWith = new ExprWith(tokAt(scanner,(yyloc)));
        pWith->with = (yyvsp[-3].pExpression);
        pWith->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pWith;
    }
    break;

  case 272: /* expression_with: with_keyword_on "with" '(' "module" require_module_name ')' optional_emit_semis expression_block  */
                                                                                                                               {
        yyextra->das_keyword = false;
        auto pWith = new ExprWith(tokAt(scanner,(yyloc)));
        { // single-name targets honor `require foo as bar` aliases
            auto ita = yyextra->das_module_alias.find(*(yyvsp[-3].s));
            if ( ita != yyextra->das_module_alias.end() ) *(yyvsp[-3].s) = ita->second;
        }
        pWith->moduleName = *(yyvsp[-3].s);
        delete (yyvsp[-3].s);
        if ( yyextra->g_Access ) { // .das_project may demand unsafe for this target module
            auto fi = pWith->at.fileInfo;
            pWith->moduleUnsafeByProject = yyextra->g_Access->isWithModuleUnsafe(pWith->moduleName, fi ? fi->name : "");
        }
        pWith->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pWith;
    }
    break;

  case 273: /* expression_with_alias: "assume" "name" '=' expr  */
                                                      {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yyloc)), *(yyvsp[-2].s), ExpressionPtr((yyvsp[0].pExpression)));
        delete (yyvsp[-2].s);
    }
    break;

  case 274: /* expression_with_alias: "typedef" "name" '=' type_declaration  */
                                                                {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yyloc)), *(yyvsp[-2].s), TypeDeclPtr((yyvsp[0].pTypeDecl)));
        delete (yyvsp[-2].s);
    }
    break;

  case 275: /* annotation_argument_value: string_constant  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 276: /* annotation_argument_value: "name"  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 277: /* annotation_argument_value: "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",(yyvsp[0].i)); }
    break;

  case 278: /* annotation_argument_value: "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t((yyvsp[0].i64))); }
    break;

  case 279: /* annotation_argument_value: '-' "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(0ull - uint64_t((yyvsp[0].i64)))); }
    break;

  case 280: /* annotation_argument_value: '-' "int64 minimum magnitude (requires minus)"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(INT64_MIN)); }
    break;

  case 281: /* annotation_argument_value: "unsigned long integer constant"  */
                                     { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui64))); }
    break;

  case 282: /* annotation_argument_value: "unsigned integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 283: /* annotation_argument_value: "unsigned int8 constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 284: /* annotation_argument_value: '-' "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int32_t(0u - uint32_t((yyvsp[0].i)))); }
    break;

  case 285: /* annotation_argument_value: "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",float((yyvsp[0].fd))); }
    break;

  case 286: /* annotation_argument_value: '-' "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",-float((yyvsp[0].fd))); }
    break;

  case 287: /* annotation_argument_value: "true"  */
                                 { (yyval.aa) = new AnnotationArgument("",true); }
    break;

  case 288: /* annotation_argument_value: "false"  */
                                 { (yyval.aa) = new AnnotationArgument("",false); }
    break;

  case 289: /* annotation_argument_value_list: annotation_argument_value  */
                                       {
        (yyval.aaList) = new AnnotationArgumentList();
        (yyval.aaList)->push_back(*(yyvsp[0].aa));
        delete (yyvsp[0].aa);
    }
    break;

  case 290: /* annotation_argument_value_list: annotation_argument_value_list ',' annotation_argument_value  */
                                                                                {
            (yyval.aaList) = (yyvsp[-2].aaList);
            (yyval.aaList)->push_back(*(yyvsp[0].aa));
            delete (yyvsp[0].aa);
    }
    break;

  case 291: /* annotation_argument_name: "name"  */
                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 292: /* annotation_argument_name: "type"  */
                    { (yyval.s) = new string("type"); }
    break;

  case 293: /* annotation_argument_name: "in"  */
                    { (yyval.s) = new string("in"); }
    break;

  case 294: /* annotation_argument_name: "default"  */
                    { (yyval.s) = new string("default"); }
    break;

  case 295: /* annotation_argument: annotation_argument_name '=' string_constant  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 296: /* annotation_argument: annotation_argument_name '=' "name"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 297: /* annotation_argument: annotation_argument_name '=' "@@" "name"  */
                                                                      { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[0].s); delete (yyvsp[-3].s); }
    break;

  case 298: /* annotation_argument: annotation_argument_name '=' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),(yyvsp[0].i),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 299: /* annotation_argument: annotation_argument_name '=' "long integer constant"  */
                                                               { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),int64_t((yyvsp[0].i64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 300: /* annotation_argument: annotation_argument_name '=' '-' "long integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(0ull - uint64_t((yyvsp[0].i64))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 301: /* annotation_argument: annotation_argument_name '=' '-' "int64 minimum magnitude (requires minus)"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(INT64_MIN),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 302: /* annotation_argument: annotation_argument_name '=' "unsigned long integer constant"  */
                                                                        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 303: /* annotation_argument: annotation_argument_name '=' "unsigned integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 304: /* annotation_argument: annotation_argument_name '=' "unsigned int8 constant"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 305: /* annotation_argument: annotation_argument_name '=' '-' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int32_t(0u - uint32_t((yyvsp[0].i))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 306: /* annotation_argument: annotation_argument_name '=' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 307: /* annotation_argument: annotation_argument_name '=' '-' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),-float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 308: /* annotation_argument: annotation_argument_name '=' "true"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),true,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 309: /* annotation_argument: annotation_argument_name '=' "false"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),false,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 310: /* annotation_argument: annotation_argument_name  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[0].s),true,tokAt(scanner,(yylsp[0]))); delete (yyvsp[0].s); }
    break;

  case 311: /* annotation_argument: annotation_argument_name '=' '(' annotation_argument_value_list ')'  */
                                                                                          {
        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-4].s),(yyvsp[-1].aaList),tokAt(scanner,(yylsp[-4]))); delete (yyvsp[-4].s); }
    }
    break;

  case 312: /* annotation_argument_list: annotation_argument  */
                                  {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[0].aa));
    }
    break;

  case 313: /* annotation_argument_list: annotation_argument_list ',' annotation_argument  */
                                                                    {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-2].aaList),(yyvsp[0].aa));
    }
    break;

  case 314: /* metadata_argument_list: "@field" annotation_argument optional_emit_semis  */
                                                              {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[-1].aa));
    }
    break;

  case 315: /* metadata_argument_list: metadata_argument_list "@field" annotation_argument optional_emit_semis  */
                                                                                           {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-3].aaList),(yyvsp[-1].aa));
    }
    break;

  case 316: /* optional_for_annotations: %empty  */
                    {
        (yyval.aaList) = nullptr;
    }
    break;

  case 317: /* optional_for_annotations: '[' annotation_argument_list ']'  */
                                               {
        (yyval.aaList) = (yyvsp[-1].aaList);
    }
    break;

  case 318: /* optional_for_annotations: metadata_argument_list  */
                                     {
        (yyval.aaList) = (yyvsp[0].aaList);
    }
    break;

  case 319: /* annotation_declaration_name: name_in_namespace  */
                                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 320: /* annotation_declaration_name: "require"  */
                                    { (yyval.s) = new string("require"); }
    break;

  case 321: /* annotation_declaration_name: "private"  */
                                    { (yyval.s) = new string("private"); }
    break;

  case 322: /* annotation_declaration_name: "template"  */
                                    { (yyval.s) = new string("template"); }
    break;

  case 323: /* annotation_declaration_basic: annotation_declaration_name  */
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
            (yyval.fa)->annotation = new Annotation(*(yyvsp[0].s));
            das2_yyerror(scanner,"annotation " + *(yyvsp[0].s) + " is not allowed here",
                        tokAt(scanner,(yylsp[0])), CompilationError::invalid_annotation);
        }
        delete (yyvsp[0].s);
    }
    break;

  case 324: /* annotation_declaration_basic: annotation_declaration_name '(' annotation_argument_list ')'  */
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
            (yyval.fa)->annotation = new Annotation(*(yyvsp[-3].s));
            das2_yyerror(scanner,"annotation " + *(yyvsp[-3].s) + " is not allowed here",
                        tokAt(scanner,(yylsp[-3])), CompilationError::invalid_annotation);
        }
        swap ( (yyval.fa)->arguments, *(yyvsp[-1].aaList) );
        delete (yyvsp[-1].aaList);
        delete (yyvsp[-3].s);
    }
    break;

  case 325: /* annotation_declaration: annotation_declaration_basic  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
    }
    break;

  case 326: /* annotation_declaration: '!' annotation_declaration  */
                                              {
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Not,(yyvsp[0].fa),nullptr);
    }
    break;

  case 327: /* annotation_declaration: annotation_declaration "&&" annotation_declaration  */
                                                                              {
        if ( !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::And,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 328: /* annotation_declaration: annotation_declaration "||" annotation_declaration  */
                                                                            {
        if ( !(yyvsp[-2].fa)->annotation || !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation || !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Or,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 329: /* annotation_declaration: annotation_declaration "^^" annotation_declaration  */
                                                                              {
        if ( !(yyvsp[-2].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[-2].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[-2])),
                CompilationError::invalid_annotation);
            (yyvsp[-2].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        if ( !(yyvsp[0].fa)->annotation->rtti_isFunctionAnnotation() || !((FunctionAnnotation *)((yyvsp[0].fa)->annotation))->isSpecialized() ) {
            das2_yyerror(scanner,"can only run logical operations on contracts", tokAt(scanner, (yylsp[0])),
                CompilationError::invalid_annotation);
            (yyvsp[0].fa) = nullptr; // gc_node — don't delete AnnotationDeclaration
        }
        (yyval.fa) = new AnnotationDeclaration();
        (yyval.fa)->at = tokAt(scanner, (yylsp[-1]));
        (yyval.fa)->annotation = newLogicAnnotation(LogicAnnotationOp::Xor,(yyvsp[-2].fa),(yyvsp[0].fa));
    }
    break;

  case 330: /* annotation_declaration: '(' annotation_declaration ')'  */
                                            {
        (yyval.fa) = (yyvsp[-1].fa);
    }
    break;

  case 331: /* annotation_declaration: "|>" annotation_declaration  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
        (yyvsp[0].fa)->inherited = true;
    }
    break;

  case 332: /* annotation_list: annotation_declaration  */
                                    {
            (yyval.faList) = new AnnotationList();
            (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 333: /* annotation_list: annotation_list ',' annotation_declaration  */
                                                              {
        (yyval.faList) = (yyvsp[-2].faList);
        (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 334: /* optional_annotation_list: %empty  */
                                       { (yyval.faList) = nullptr; }
    break;

  case 335: /* optional_annotation_list: '[' annotation_list ']'  */
                                       { (yyval.faList) = (yyvsp[-1].faList); }
    break;

  case 336: /* optional_annotation_list_with_emit_semis: %empty  */
                                       { (yyval.faList) = nullptr; }
    break;

  case 337: /* optional_annotation_list_with_emit_semis: '[' annotation_list ']' optional_emit_semis  */
                                                          { (yyval.faList) = (yyvsp[-2].faList); }
    break;

  case 338: /* optional_function_argument_list: %empty  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 339: /* optional_function_argument_list: '(' ')'  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 340: /* optional_function_argument_list: '(' function_argument_list ')'  */
                                                { (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList); }
    break;

  case 341: /* optional_function_type: %empty  */
        {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yyloc));
    }
    break;

  case 342: /* optional_function_type: ':' type_declaration  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 343: /* optional_function_type: "->" type_declaration  */
                                           {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 344: /* function_name: "name"  */
                          {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 345: /* function_name: "operator" '!'  */
                             { (yyval.s) = new string("!"); }
    break;

  case 346: /* function_name: "operator" '='  */
                             { (yyval.s) = new string("="); }
    break;

  case 347: /* function_name: "operator" "<-"  */
                             { (yyval.s) = new string("<-"); }
    break;

  case 348: /* function_name: "operator" '~'  */
                             { (yyval.s) = new string("~"); }
    break;

  case 349: /* function_name: "operator" "+="  */
                             { (yyval.s) = new string("+="); }
    break;

  case 350: /* function_name: "operator" "-="  */
                             { (yyval.s) = new string("-="); }
    break;

  case 351: /* function_name: "operator" "*="  */
                             { (yyval.s) = new string("*="); }
    break;

  case 352: /* function_name: "operator" "/="  */
                             { (yyval.s) = new string("/="); }
    break;

  case 353: /* function_name: "operator" "%="  */
                             { (yyval.s) = new string("%="); }
    break;

  case 354: /* function_name: "operator" "&="  */
                             { (yyval.s) = new string("&="); }
    break;

  case 355: /* function_name: "operator" "|="  */
                             { (yyval.s) = new string("|="); }
    break;

  case 356: /* function_name: "operator" "^="  */
                             { (yyval.s) = new string("^="); }
    break;

  case 357: /* function_name: "operator" "&&="  */
                                { (yyval.s) = new string("&&="); }
    break;

  case 358: /* function_name: "operator" "||="  */
                                { (yyval.s) = new string("||="); }
    break;

  case 359: /* function_name: "operator" "^^="  */
                                { (yyval.s) = new string("^^="); }
    break;

  case 360: /* function_name: "operator" "&&"  */
                             { (yyval.s) = new string("&&"); }
    break;

  case 361: /* function_name: "operator" "||"  */
                             { (yyval.s) = new string("||"); }
    break;

  case 362: /* function_name: "operator" "^^"  */
                             { (yyval.s) = new string("^^"); }
    break;

  case 363: /* function_name: "operator" '+'  */
                             { (yyval.s) = new string("+"); }
    break;

  case 364: /* function_name: "operator" '-'  */
                             { (yyval.s) = new string("-"); }
    break;

  case 365: /* function_name: "operator" '*'  */
                             { (yyval.s) = new string("*"); }
    break;

  case 366: /* function_name: "operator" '/'  */
                             { (yyval.s) = new string("/"); }
    break;

  case 367: /* function_name: "operator" '%'  */
                             { (yyval.s) = new string("%"); }
    break;

  case 368: /* function_name: "operator" '<'  */
                             { (yyval.s) = new string("<"); }
    break;

  case 369: /* function_name: "operator" '>'  */
                             { (yyval.s) = new string(">"); }
    break;

  case 370: /* function_name: "operator" ".."  */
                             { (yyval.s) = new string("interval"); }
    break;

  case 371: /* function_name: "operator" "=="  */
                             { (yyval.s) = new string("=="); }
    break;

  case 372: /* function_name: "operator" "!="  */
                             { (yyval.s) = new string("!="); }
    break;

  case 373: /* function_name: "operator" "<="  */
                             { (yyval.s) = new string("<="); }
    break;

  case 374: /* function_name: "operator" ">="  */
                             { (yyval.s) = new string(">="); }
    break;

  case 375: /* function_name: "operator" '&'  */
                             { (yyval.s) = new string("&"); }
    break;

  case 376: /* function_name: "operator" '|'  */
                             { (yyval.s) = new string("|"); }
    break;

  case 377: /* function_name: "operator" '^'  */
                             { (yyval.s) = new string("^"); }
    break;

  case 378: /* function_name: "++" "operator"  */
                             { (yyval.s) = new string("++"); }
    break;

  case 379: /* function_name: "--" "operator"  */
                             { (yyval.s) = new string("--"); }
    break;

  case 380: /* function_name: "operator" "++"  */
                             { (yyval.s) = new string("+++"); }
    break;

  case 381: /* function_name: "operator" "--"  */
                             { (yyval.s) = new string("---"); }
    break;

  case 382: /* function_name: "operator" "<<"  */
                             { (yyval.s) = new string("<<"); }
    break;

  case 383: /* function_name: "operator" ">>"  */
                             { (yyval.s) = new string(">>"); }
    break;

  case 384: /* function_name: "operator" "<<="  */
                             { (yyval.s) = new string("<<="); }
    break;

  case 385: /* function_name: "operator" ">>="  */
                             { (yyval.s) = new string(">>="); }
    break;

  case 386: /* function_name: "operator" "<<<"  */
                             { (yyval.s) = new string("<<<"); }
    break;

  case 387: /* function_name: "operator" ">>>"  */
                             { (yyval.s) = new string(">>>"); }
    break;

  case 388: /* function_name: "operator" "<<<="  */
                             { (yyval.s) = new string("<<<="); }
    break;

  case 389: /* function_name: "operator" ">>>="  */
                             { (yyval.s) = new string(">>>="); }
    break;

  case 390: /* function_name: "operator" '[' ']'  */
                             { (yyval.s) = new string("[]"); }
    break;

  case 391: /* function_name: "operator" '[' ']' '='  */
                                 { (yyval.s) = new string("[]="); }
    break;

  case 392: /* function_name: "operator" '[' ']' "<-"  */
                                    { (yyval.s) = new string("[]<-"); }
    break;

  case 393: /* function_name: "operator" '[' ']' ":="  */
                                      { (yyval.s) = new string("[]:="); }
    break;

  case 394: /* function_name: "operator" '[' ']' "+="  */
                                     { (yyval.s) = new string("[]+="); }
    break;

  case 395: /* function_name: "operator" '[' ']' "-="  */
                                     { (yyval.s) = new string("[]-="); }
    break;

  case 396: /* function_name: "operator" '[' ']' "*="  */
                                     { (yyval.s) = new string("[]*="); }
    break;

  case 397: /* function_name: "operator" '[' ']' "/="  */
                                     { (yyval.s) = new string("[]/="); }
    break;

  case 398: /* function_name: "operator" '[' ']' "%="  */
                                     { (yyval.s) = new string("[]%="); }
    break;

  case 399: /* function_name: "operator" '[' ']' "&="  */
                                     { (yyval.s) = new string("[]&="); }
    break;

  case 400: /* function_name: "operator" '[' ']' "|="  */
                                     { (yyval.s) = new string("[]|="); }
    break;

  case 401: /* function_name: "operator" '[' ']' "^="  */
                                     { (yyval.s) = new string("[]^="); }
    break;

  case 402: /* function_name: "operator" '[' ']' "&&="  */
                                        { (yyval.s) = new string("[]&&="); }
    break;

  case 403: /* function_name: "operator" '[' ']' "||="  */
                                        { (yyval.s) = new string("[]||="); }
    break;

  case 404: /* function_name: "operator" '[' ']' "^^="  */
                                        { (yyval.s) = new string("[]^^="); }
    break;

  case 405: /* function_name: "operator" "?[" ']'  */
                                { (yyval.s) = new string("?[]"); }
    break;

  case 406: /* function_name: "operator" '.'  */
                             { (yyval.s) = new string("."); }
    break;

  case 407: /* function_name: "operator" "?."  */
                             { (yyval.s) = new string("?."); }
    break;

  case 408: /* function_name: "operator" '.' "name"  */
                                       { (yyval.s) = new string(".`"+*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 409: /* function_name: "operator" '.' "name" ":="  */
                                             { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`clone"); delete (yyvsp[-1].s); }
    break;

  case 410: /* function_name: "operator" '.' "name" "+="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`+="); delete (yyvsp[-1].s); }
    break;

  case 411: /* function_name: "operator" '.' "name" "-="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`-="); delete (yyvsp[-1].s); }
    break;

  case 412: /* function_name: "operator" '.' "name" "*="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`*="); delete (yyvsp[-1].s); }
    break;

  case 413: /* function_name: "operator" '.' "name" "/="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`/="); delete (yyvsp[-1].s); }
    break;

  case 414: /* function_name: "operator" '.' "name" "%="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`%="); delete (yyvsp[-1].s); }
    break;

  case 415: /* function_name: "operator" '.' "name" "&="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&="); delete (yyvsp[-1].s); }
    break;

  case 416: /* function_name: "operator" '.' "name" "|="  */
                                          { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`|="); delete (yyvsp[-1].s); }
    break;

  case 417: /* function_name: "operator" '.' "name" "^="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^="); delete (yyvsp[-1].s); }
    break;

  case 418: /* function_name: "operator" '.' "name" "&&="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&&="); delete (yyvsp[-1].s); }
    break;

  case 419: /* function_name: "operator" '.' "name" "||="  */
                                            { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`||="); delete (yyvsp[-1].s); }
    break;

  case 420: /* function_name: "operator" '.' "name" "^^="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^^="); delete (yyvsp[-1].s); }
    break;

  case 421: /* function_name: "operator" "?." "name"  */
                                       { (yyval.s) = new string("?.`"+*(yyvsp[0].s)); delete (yyvsp[0].s);}
    break;

  case 422: /* function_name: "operator" ":="  */
                                { (yyval.s) = new string("clone"); }
    break;

  case 423: /* function_name: "operator" "delete"  */
                                { (yyval.s) = new string("finalize"); }
    break;

  case 424: /* function_name: "operator" "??"  */
                           { (yyval.s) = new string("??"); }
    break;

  case 425: /* function_name: "operator" "is"  */
                            { (yyval.s) = new string("`is"); }
    break;

  case 426: /* function_name: "operator" "as"  */
                            { (yyval.s) = new string("`as"); }
    break;

  case 427: /* function_name: "operator" "is" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`is`" + *(yyvsp[0].s); }
    break;

  case 428: /* function_name: "operator" "as" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`as`" + *(yyvsp[0].s); }
    break;

  case 429: /* function_name: "operator" "is" das_type_name  */
                                                { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`is`" + *(yyvsp[0].s); }
    break;

  case 430: /* function_name: "operator" "as" das_type_name  */
                                                { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`as`" + *(yyvsp[0].s); }
    break;

  case 431: /* function_name: "operator" '?' "as"  */
                                { (yyval.s) = new string("?as"); }
    break;

  case 432: /* function_name: "operator" '?' "as" "name"  */
                                           { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "?as`" + *(yyvsp[0].s); }
    break;

  case 433: /* function_name: "operator" '?' "as" das_type_name  */
                                                    { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "?as`" + *(yyvsp[0].s); }
    break;

  case 434: /* function_name: das_type_name  */
                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 435: /* das_type_name: "bool"  */
                     { (yyval.s) = new string("bool"); }
    break;

  case 436: /* das_type_name: "string"  */
                     { (yyval.s) = new string("string"); }
    break;

  case 437: /* das_type_name: "int"  */
                     { (yyval.s) = new string("int"); }
    break;

  case 438: /* das_type_name: "int2"  */
                     { (yyval.s) = new string("int2"); }
    break;

  case 439: /* das_type_name: "int3"  */
                     { (yyval.s) = new string("int3"); }
    break;

  case 440: /* das_type_name: "int4"  */
                     { (yyval.s) = new string("int4"); }
    break;

  case 441: /* das_type_name: "uint"  */
                     { (yyval.s) = new string("uint"); }
    break;

  case 442: /* das_type_name: "uint2"  */
                     { (yyval.s) = new string("uint2"); }
    break;

  case 443: /* das_type_name: "uint3"  */
                     { (yyval.s) = new string("uint3"); }
    break;

  case 444: /* das_type_name: "uint4"  */
                     { (yyval.s) = new string("uint4"); }
    break;

  case 445: /* das_type_name: "float"  */
                     { (yyval.s) = new string("float"); }
    break;

  case 446: /* das_type_name: "float2"  */
                     { (yyval.s) = new string("float2"); }
    break;

  case 447: /* das_type_name: "float3"  */
                     { (yyval.s) = new string("float3"); }
    break;

  case 448: /* das_type_name: "float4"  */
                     { (yyval.s) = new string("float4"); }
    break;

  case 449: /* das_type_name: "range"  */
                     { (yyval.s) = new string("range"); }
    break;

  case 450: /* das_type_name: "urange"  */
                     { (yyval.s) = new string("urange"); }
    break;

  case 451: /* das_type_name: "range64"  */
                     { (yyval.s) = new string("range64"); }
    break;

  case 452: /* das_type_name: "urange64"  */
                     { (yyval.s) = new string("urange64"); }
    break;

  case 453: /* das_type_name: "int64"  */
                     { (yyval.s) = new string("int64"); }
    break;

  case 454: /* das_type_name: "uint64"  */
                     { (yyval.s) = new string("uint64"); }
    break;

  case 455: /* das_type_name: "double"  */
                     { (yyval.s) = new string("double"); }
    break;

  case 456: /* das_type_name: "int8"  */
                     { (yyval.s) = new string("int8"); }
    break;

  case 457: /* das_type_name: "uint8"  */
                     { (yyval.s) = new string("uint8"); }
    break;

  case 458: /* das_type_name: "int16"  */
                     { (yyval.s) = new string("int16"); }
    break;

  case 459: /* das_type_name: "uint16"  */
                     { (yyval.s) = new string("uint16"); }
    break;

  case 460: /* das_type_name: "float16"  */
                     { (yyval.s) = new string("float16"); }
    break;

  case 461: /* das_type_name: "half2"  */
                     { (yyval.s) = new string("half2"); }
    break;

  case 462: /* das_type_name: "half3"  */
                     { (yyval.s) = new string("half3"); }
    break;

  case 463: /* das_type_name: "half4"  */
                     { (yyval.s) = new string("half4"); }
    break;

  case 464: /* das_type_name: "half8"  */
                     { (yyval.s) = new string("half8"); }
    break;

  case 465: /* das_type_name: "short2"  */
                     { (yyval.s) = new string("short2"); }
    break;

  case 466: /* das_type_name: "short3"  */
                     { (yyval.s) = new string("short3"); }
    break;

  case 467: /* das_type_name: "short4"  */
                     { (yyval.s) = new string("short4"); }
    break;

  case 468: /* das_type_name: "short8"  */
                     { (yyval.s) = new string("short8"); }
    break;

  case 469: /* das_type_name: "ushort2"  */
                     { (yyval.s) = new string("ushort2"); }
    break;

  case 470: /* das_type_name: "ushort3"  */
                     { (yyval.s) = new string("ushort3"); }
    break;

  case 471: /* das_type_name: "ushort4"  */
                     { (yyval.s) = new string("ushort4"); }
    break;

  case 472: /* das_type_name: "ushort8"  */
                     { (yyval.s) = new string("ushort8"); }
    break;

  case 473: /* das_type_name: "byte2"  */
                     { (yyval.s) = new string("byte2"); }
    break;

  case 474: /* das_type_name: "byte3"  */
                     { (yyval.s) = new string("byte3"); }
    break;

  case 475: /* das_type_name: "byte4"  */
                     { (yyval.s) = new string("byte4"); }
    break;

  case 476: /* das_type_name: "byte8"  */
                     { (yyval.s) = new string("byte8"); }
    break;

  case 477: /* das_type_name: "byte16"  */
                     { (yyval.s) = new string("byte16"); }
    break;

  case 478: /* das_type_name: "ubyte2"  */
                     { (yyval.s) = new string("ubyte2"); }
    break;

  case 479: /* das_type_name: "ubyte3"  */
                     { (yyval.s) = new string("ubyte3"); }
    break;

  case 480: /* das_type_name: "ubyte4"  */
                     { (yyval.s) = new string("ubyte4"); }
    break;

  case 481: /* das_type_name: "ubyte8"  */
                     { (yyval.s) = new string("ubyte8"); }
    break;

  case 482: /* das_type_name: "ubyte16"  */
                     { (yyval.s) = new string("ubyte16"); }
    break;

  case 483: /* das_type_name: "vfloat8"  */
                     { (yyval.s) = new string("vfloat8"); }
    break;

  case 484: /* das_type_name: "vfloat16"  */
                      { (yyval.s) = new string("vfloat16"); }
    break;

  case 485: /* das_type_name: "vint8"  */
                   { (yyval.s) = new string("vint8"); }
    break;

  case 486: /* das_type_name: "vint16"  */
                    { (yyval.s) = new string("vint16"); }
    break;

  case 487: /* das_type_name: "vuint8"  */
                    { (yyval.s) = new string("vuint8"); }
    break;

  case 488: /* das_type_name: "vuint16"  */
                     { (yyval.s) = new string("vuint16"); }
    break;

  case 489: /* das_type_name: "byte32"  */
                    { (yyval.s) = new string("byte32"); }
    break;

  case 490: /* das_type_name: "byte64"  */
                    { (yyval.s) = new string("byte64"); }
    break;

  case 491: /* das_type_name: "ubyte32"  */
                     { (yyval.s) = new string("ubyte32"); }
    break;

  case 492: /* das_type_name: "ubyte64"  */
                     { (yyval.s) = new string("ubyte64"); }
    break;

  case 493: /* das_type_name: "short16"  */
                     { (yyval.s) = new string("short16"); }
    break;

  case 494: /* das_type_name: "short32"  */
                     { (yyval.s) = new string("short32"); }
    break;

  case 495: /* das_type_name: "ushort16"  */
                      { (yyval.s) = new string("ushort16"); }
    break;

  case 496: /* das_type_name: "ushort32"  */
                      { (yyval.s) = new string("ushort32"); }
    break;

  case 497: /* das_type_name: "half16"  */
                    { (yyval.s) = new string("half16"); }
    break;

  case 498: /* das_type_name: "half32"  */
                    { (yyval.s) = new string("half32"); }
    break;

  case 499: /* optional_template: %empty  */
                                        { (yyval.b) = false; }
    break;

  case 500: /* optional_template: "template"  */
                                        { (yyval.b) = true; }
    break;

  case 501: /* global_function_declaration: optional_annotation_list_with_emit_semis "def" optional_template function_declaration  */
                                                                                                                              {
        (yyvsp[0].pFuncDecl)->atDecl = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
        (yyvsp[0].pFuncDecl)->isTemplate = (yyvsp[-1].b);
        assignDefaultArguments((yyvsp[0].pFuncDecl));
        runFunctionAnnotations(scanner, yyextra, (yyvsp[0].pFuncDecl), (yyvsp[-3].faList), tokAt(scanner,(yylsp[-3])));
        if ( (yyvsp[0].pFuncDecl)->isGeneric() ) {
            implAddGenericFunction(scanner,(yyvsp[0].pFuncDecl));
        } else {
            if ( !yyextra->g_Program->addFunction((yyvsp[0].pFuncDecl)) ) {
                das2_yyerror(scanner,"function is already defined " +
                    (yyvsp[0].pFuncDecl)->getMangledName(),(yyvsp[0].pFuncDecl)->at,
                        CompilationError::already_declared_function);
            }
        }
        (yyvsp[0].pFuncDecl)->delRef();
    }
    break;

  case 502: /* optional_public_or_private_function: %empty  */
                        { (yyval.b) = yyextra->g_thisStructure ? !yyextra->g_thisStructure->privateStructure : yyextra->g_Program->thisModule->isPublic; }
    break;

  case 503: /* optional_public_or_private_function: "private"  */
                        { (yyval.b) = false; }
    break;

  case 504: /* optional_public_or_private_function: "public"  */
                        { (yyval.b) = true; }
    break;

  case 505: /* function_declaration_header: function_name optional_function_argument_list optional_function_type  */
                                                                                                {
        (yyval.pFuncDecl) = ast_functionDeclarationHeader(scanner,(yyvsp[-2].s),(yyvsp[-1].pVarDeclList),(yyvsp[0].pTypeDecl),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 506: /* $@15: %empty  */
                                                     {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
        }
    }
    break;

  case 507: /* function_declaration: optional_public_or_private_function $@15 function_declaration_header optional_emit_semis block_or_simple_block  */
                                                                                         {
        (yyvsp[-2].pFuncDecl)->body = (yyvsp[0].pExpression);
        (yyvsp[-2].pFuncDecl)->privateFunction = !(yyvsp[-4].b);
        (yyval.pFuncDecl) = (yyvsp[-2].pFuncDecl);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-2].pFuncDecl),tak);
        }
    }
    break;

  case 508: /* expression_block_finally: %empty  */
        {
        (yyval.pExpression) = nullptr;
    }
    break;

  case 509: /* $@16: %empty  */
                  {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 510: /* $@17: %empty  */
                             {
        yyextra->pop_nesteds();
    }
    break;

  case 511: /* expression_block_finally: "finally" $@16 '{' expressions $@17 '}'  */
          {
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 512: /* $@18: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 513: /* $@19: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 514: /* expression_block: '{' $@18 expressions $@19 '}' expression_block_finally  */
                                        {
        (yyval.pExpression) = (yyvsp[-3].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-5]),(yylsp[0]));
        if ( (yyvsp[0].pExpression) ) {
            auto pF = (ExprBlock *) (yyvsp[0].pExpression);
            auto pB = (ExprBlock *) (yyval.pExpression);
            swap ( pB->finalList, pF->list );
            // gc_node — don't delete Expression
        }
    }
    break;

  case 515: /* expr_call_pipe_no_bracket: expr_call expr_full_block_assumed_piped  */
                                                           {
        if ( (yyvsp[-1].pExpression)->rtti_isCallLikeExpr() ) {
            auto pCall = (ExprLooksLikeCall *) (yyvsp[-1].pExpression);
            pCall->arguments.push_back((yyvsp[0].pExpression));
            pCall->pipedCallArgument = true;
            pCall->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else if ( (yyvsp[-1].pExpression)->rtti_isNamedCall() ) {
            // piped block on a named call: pad-aware resolution lands it on the block param
            auto nc = (ExprNamedCall *) (yyvsp[-1].pExpression);
            nc->nonNamedArguments.push_back((yyvsp[0].pExpression));
            nc->pipedCallArgument = true;
            nc->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else {
            das2_yyerror(scanner,"piped block requires a function call",tokAt(scanner,(yylsp[0])),
                CompilationError::cant_pipe);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    }
    break;

  case 516: /* expr_call_pipe_no_bracket: expr_method_call_no_bracket expr_full_block_assumed_piped  */
                                                                             {
        if ( (yyvsp[-1].pExpression)->rtti_isCallLikeExpr() ) {
            auto pCall = (ExprLooksLikeCall *) (yyvsp[-1].pExpression);
            pCall->arguments.push_back((yyvsp[0].pExpression));
            pCall->pipedCallArgument = true;
            pCall->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else if ( (yyvsp[-1].pExpression)->rtti_isNamedCall() ) {
            // piped block on a named call: pad-aware resolution lands it on the block param
            auto nc = (ExprNamedCall *) (yyvsp[-1].pExpression);
            nc->nonNamedArguments.push_back((yyvsp[0].pExpression));
            nc->pipedCallArgument = true;
            nc->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else {
            das2_yyerror(scanner,"piped block requires a function call",tokAt(scanner,(yylsp[0])),
                CompilationError::cant_pipe);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    }
    break;

  case 517: /* expr_call_pipe_no_bracket: expr_field_no_bracket expr_full_block_assumed_piped  */
                                                                       {
        if ( (yyvsp[-1].pExpression)->rtti_isCallLikeExpr() ) {
            auto pCall = (ExprLooksLikeCall *) (yyvsp[-1].pExpression);
            pCall->arguments.push_back((yyvsp[0].pExpression));
            pCall->pipedCallArgument = true;
            pCall->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else if ( (yyvsp[-1].pExpression)->rtti_isNamedCall() ) {
            // piped block on a named call: pad-aware resolution lands it on the block param
            auto nc = (ExprNamedCall *) (yyvsp[-1].pExpression);
            nc->nonNamedArguments.push_back((yyvsp[0].pExpression));
            nc->pipedCallArgument = true;
            nc->at = tokAt(scanner,(yyloc));
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        } else {
            das2_yyerror(scanner,"piped block requires a function call",tokAt(scanner,(yylsp[0])),
                CompilationError::cant_pipe);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    }
    break;

  case 518: /* expr_call_pipe_no_bracket: expr_named_call expr_full_block_assumed_piped  */
                                                                 {
        // free-function named call + piped block: pad-aware resolution lands it on the block param
        auto nc = (ExprNamedCall *) (yyvsp[-1].pExpression);
        nc->nonNamedArguments.push_back((yyvsp[0].pExpression));
        nc->pipedCallArgument = true;
        nc->at = tokAt(scanner,(yyloc));
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 519: /* expression_any: SEMICOLON  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 520: /* expression_any: expr_assign_no_bracket SEMICOLON  */
                                                    { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 521: /* expression_any: expression_delete SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 522: /* expression_any: expression_let  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 523: /* expression_any: expression_while_loop  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 524: /* expression_any: expression_unsafe  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 525: /* expression_any: expression_with  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 526: /* expression_any: expression_with_alias SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 527: /* expression_any: expression_for_loop  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 528: /* expression_any: expression_break SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 529: /* expression_any: expression_continue SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 530: /* expression_any: expression_return SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 531: /* expression_any: expression_yield SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 532: /* expression_any: expression_if_then_else  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 533: /* expression_any: expression_if_then_else_oneliner  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 534: /* expression_any: expression_try_catch  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 535: /* expression_any: expression_label SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 536: /* expression_any: expression_goto SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 537: /* expression_any: "pass" SEMICOLON  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 538: /* $@20: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 539: /* $@21: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 540: /* expression_any: '{' $@20 expressions $@21 '}' expression_block_finally  */
                                        {
        (yyval.pExpression) = (yyvsp[-3].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-5]),(yylsp[0]));
        if ( (yyvsp[0].pExpression) ) {
            auto pF = (ExprBlock *) (yyvsp[0].pExpression);
            auto pB = (ExprBlock *) (yyval.pExpression);
            swap ( pB->finalList, pF->list );
            // gc_node — don't delete Expression
        }
    }
    break;

  case 541: /* expressions: %empty  */
        {
        (yyval.pExpression) = new ExprBlock();
        (yyval.pExpression)->at = LineInfo(yyextra->g_FileAccessStack.back(),
            yylloc.first_column,yylloc.first_line,yylloc.last_column,yylloc.last_line);
    }
    break;

  case 542: /* expressions: expressions expression_any  */
                                                        {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        if ( (yyvsp[0].pExpression) ) {
            static_cast<ExprBlock*>((yyvsp[-1].pExpression))->list.push_back((yyvsp[0].pExpression));
        }
    }
    break;

  case 543: /* expressions: expressions error  */
                                 {
        (void)(yyvsp[-1].pExpression); /* gc_node — don't delete Expression */ (yyval.pExpression) = nullptr; YYABORT;
    }
    break;

  case 544: /* optional_expr_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 545: /* optional_expr_list: expr_list optional_comma  */
                                            { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 546: /* optional_expr_map_tuple_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 547: /* optional_expr_map_tuple_list: expr_map_tuple_list optional_comma  */
                                                      { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 548: /* type_declaration_no_options_list: type_declaration  */
                               {
        (yyval.pTypeDeclList) = new vector<Expression *>();
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 549: /* type_declaration_no_options_list: type_declaration_no_options_list c_or_s type_declaration  */
                                                                              {
        (yyval.pTypeDeclList) = (yyvsp[-2].pTypeDeclList);
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 550: /* name_in_namespace: "name"  */
                                               { (yyval.s) = (yyvsp[0].s); }
    break;

  case 551: /* name_in_namespace: "name" "::" "name"  */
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

  case 552: /* name_in_namespace: "::" "name"  */
                                               { *(yyvsp[0].s) = "::" + *(yyvsp[0].s); (yyval.s) = (yyvsp[0].s); }
    break;

  case 553: /* expression_delete: "delete" expr  */
                                      {
        (yyval.pExpression) = new ExprDelete(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
    }
    break;

  case 554: /* expression_delete: "delete" "explicit" expr  */
                                                   {
        auto delExpr = new ExprDelete(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
        delExpr->native = true;
        (yyval.pExpression) = delExpr;
    }
    break;

  case 555: /* $@22: %empty  */
           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 556: /* $@23: %empty  */
                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 557: /* new_type_declaration: '<' $@22 type_declaration '>' $@23  */
                                                                                                                                                {
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 558: /* new_type_declaration: structure_type_declaration  */
                                               {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 559: /* expr_new: "new" new_type_declaration  */
                                                       {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[0].pTypeDecl),false);
    }
    break;

  case 560: /* expr_new: "new" new_type_declaration '(' use_initializer ')'  */
                                                                                     {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[-3].pTypeDecl),true);
        ((ExprNew *)(yyval.pExpression))->initializer = (yyvsp[-1].b);
    }
    break;

  case 561: /* expr_new: "new" new_type_declaration '(' expr_list ')'  */
                                                                                    {
        auto pNew = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[-3].pTypeDecl),true);
        (yyval.pExpression) = parseFunctionArguments(pNew,(yyvsp[-1].pExpression));
    }
    break;

  case 562: /* expr_new: "new" new_type_declaration '(' make_struct_single ')'  */
                                                                                      {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-3]),(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
    }
    break;

  case 563: /* expr_new: "new" new_type_declaration '(' "uninitialized" make_struct_single ')'  */
                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-4].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
    }
    break;

  case 564: /* expr_new: "new" make_decl  */
                                    {
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 565: /* expression_break: "break"  */
                       { (yyval.pExpression) = new ExprBreak(tokAt(scanner,(yylsp[0]))); }
    break;

  case 566: /* expression_continue: "continue"  */
                          { (yyval.pExpression) = new ExprContinue(tokAt(scanner,(yylsp[0]))); }
    break;

  case 567: /* expression_return: "return"  */
                        {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[0])),nullptr);
    }
    break;

  case 568: /* expression_return: "return" expr  */
                                      {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 569: /* expression_return: "return" "<-" expr  */
                                             {
        auto pRet = new ExprReturn(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 570: /* expression_yield: "yield" expr  */
                                     {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 571: /* expression_yield: "yield" "<-" expr  */
                                            {
        auto pRet = new ExprYield(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 572: /* expression_try_catch: "try" expression_block "recover" expression_block  */
                                                                                       {
        (yyval.pExpression) = new ExprTryCatch(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 573: /* kwd_let_var_or_nothing: "let"  */
                 { (yyval.b) = true; }
    break;

  case 574: /* kwd_let_var_or_nothing: "var"  */
                 { (yyval.b) = false; }
    break;

  case 575: /* kwd_let_var_or_nothing: %empty  */
                    { (yyval.b) = true; }
    break;

  case 576: /* kwd_let: "let"  */
                 { (yyval.b) = true; }
    break;

  case 577: /* kwd_let: "var"  */
                 { (yyval.b) = false; }
    break;

  case 578: /* optional_in_scope: "inscope"  */
                    { (yyval.b) = true; }
    break;

  case 579: /* optional_in_scope: %empty  */
                     { (yyval.b) = false; }
    break;

  case 580: /* tuple_expansion: "name"  */
                    {
        (yyval.pNameList) = new vector<string>();
        (yyval.pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 581: /* tuple_expansion: tuple_expansion ',' "name"  */
                                             {
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
        (yyval.pNameList) = (yyvsp[-2].pNameList);
    }
    break;

  case 582: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 583: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr SEMICOLON  */
                                                                                                        {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-5])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 584: /* expression_let: kwd_let optional_in_scope optional_field_annotation let_variable_declaration  */
                                                                                                {
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-1].aaList);
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-3].b),(yyvsp[-2].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 585: /* expression_let: kwd_let optional_in_scope tuple_expansion_variable_declaration  */
                                                                             {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 586: /* expression_let: kwd_let optional_in_scope '{' variable_declaration_list '}'  */
                                                                               {
        (yyval.pExpression) = ast_LetList(scanner,(yyvsp[-4].b),(yyvsp[-3].b),*(yyvsp[-1].pVarDeclList),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 587: /* $@24: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 588: /* $@25: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 589: /* expr_cast: "cast" '<' $@24 type_declaration_no_options '>' $@25 '(' expr ')'  */
                                                                                                                                                                                            {
        (yyval.pExpression) = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
    }
    break;

  case 590: /* $@26: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 591: /* $@27: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 592: /* expr_cast: "upcast" '<' $@26 type_declaration_no_options '>' $@27 '(' expr ')'  */
                                                                                                                                                                                              {
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
        pCast->upcast = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 593: /* $@28: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 594: /* $@29: %empty  */
                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 595: /* expr_cast: "reinterpret" '<' $@28 type_declaration_no_options '>' $@29 '(' expr ')'  */
                                                                                                                                                                                                   {
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
        pCast->reinterpret = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 596: /* $@30: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 597: /* $@31: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 598: /* expr_type_decl: "type" '<' $@30 type_declaration '>' $@31  */
                                                                                                                                                          {
        (yyval.pExpression) = new ExprTypeDecl(tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 599: /* expr_type_info: "typeinfo" name_in_namespace '(' expr ')'  */
                                                                          {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-3].s),ptd->typeexpr);
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-3].s),(yyvsp[-1].pExpression));
            }
            delete (yyvsp[-3].s);
    }
    break;

  case 600: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" '>' '(' expr ')'  */
                                                                                                {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-6].s),ptd->typeexpr,*(yyvsp[-4].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-6].s),(yyvsp[-1].pExpression),*(yyvsp[-4].s));
            }
            delete (yyvsp[-6].s);
            delete (yyvsp[-4].s);
    }
    break;

  case 601: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" c_or_s "name" '>' '(' expr ')'  */
                                                                                                                        {
            if ( (yyvsp[-1].pExpression)->rtti_isTypeDecl() ) {
                auto ptd = (ExprTypeDecl *)(yyvsp[-1].pExpression);
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-8].s),ptd->typeexpr,*(yyvsp[-6].s),*(yyvsp[-4].s));
                // gc_node — don't delete Expression
            } else {
                (yyval.pExpression) = new ExprTypeInfo(tokAt(scanner,(yyloc)),*(yyvsp[-8].s),(yyvsp[-1].pExpression),*(yyvsp[-6].s),*(yyvsp[-4].s));
            }
            delete (yyvsp[-8].s);
            delete (yyvsp[-6].s);
            delete (yyvsp[-4].s);
    }
    break;

  case 602: /* expr_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 603: /* expr_list: "<-" expr  */
                             {
            (yyval.pExpression) = ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yyloc)));
    }
    break;

  case 604: /* expr_list: expr_list ',' expr  */
                                        {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 605: /* expr_list: expr_list ',' "<-" expr  */
                                                   {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yylsp[0]))));
    }
    break;

  case 606: /* block_or_simple_block: expression_block  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 607: /* block_or_simple_block: "=>" expr_no_bracket  */
                                                   {
            auto retE = new ExprReturn(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yyloc));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 608: /* block_or_simple_block: "=>" "<-" expr_no_bracket  */
                                                          {
            auto retE = new ExprReturn(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
            retE->moveSemantics = true;
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yyloc));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 609: /* block_or_lambda: '$'  */
                { (yyval.i) = 0;   /* block */  }
    break;

  case 610: /* block_or_lambda: '@'  */
                { (yyval.i) = 1;   /* lambda */ }
    break;

  case 611: /* block_or_lambda: "@@"  */
                  { (yyval.i) = 2;   /* local function */ }
    break;

  case 612: /* capture_entry: '&' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_reference); delete (yyvsp[0].s); }
    break;

  case 613: /* capture_entry: '=' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_copy); delete (yyvsp[0].s); }
    break;

  case 614: /* capture_entry: "<-" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_move); delete (yyvsp[0].s); }
    break;

  case 615: /* capture_entry: ":=" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_clone); delete (yyvsp[0].s); }
    break;

  case 616: /* capture_entry: "name" '(' "name" ')'  */
                                    { (yyval.pCapt) = ast_makeCaptureEntry(scanner,tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s),*(yyvsp[-1].s)); delete (yyvsp[-3].s); delete (yyvsp[-1].s); }
    break;

  case 617: /* capture_list: capture_entry  */
                         {
        (yyval.pCaptList) = new vector<CaptureEntry>();
        (yyval.pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
    }
    break;

  case 618: /* capture_list: capture_list ',' capture_entry  */
                                               {
        (yyvsp[-2].pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
        (yyval.pCaptList) = (yyvsp[-2].pCaptList);
    }
    break;

  case 619: /* optional_capture_list: %empty  */
        { (yyval.pCaptList) = nullptr; }
    break;

  case 620: /* optional_capture_list: "capture" '(' capture_list ')'  */
                                             { (yyval.pCaptList) = (yyvsp[-1].pCaptList); }
    break;

  case 621: /* expr_full_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type optional_emit_semis block_or_simple_block  */
                                                                                                                {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-5].faList),(yyvsp[-4].pCaptList),(yyvsp[-3].pVarDeclList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 622: /* expr_full_block_assumed_piped: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type optional_emit_semis block_or_simple_block  */
                                                                                                                {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-5].faList),(yyvsp[-4].pCaptList),(yyvsp[-3].pVarDeclList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 623: /* expr_full_block_assumed_piped: '{' expressions '}'  */
                                   {
        // block span is brace-to-brace (@$), not the statements' span (@block)
        (yyval.pExpression) = ast_makeBlock(scanner,0,nullptr,nullptr,nullptr,new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc))),(yyvsp[-1].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yyloc)),tokAt(scanner,(yyloc)),LineInfo());
    }
    break;

  case 624: /* expr_numeric_const: "integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt>(tokAt(scanner,(yylsp[0])),(int32_t)(yyvsp[0].i)); }
    break;

  case 625: /* expr_numeric_const: "unsigned integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt>(tokAt(scanner,(yylsp[0])),(uint32_t)(yyvsp[0].ui)); }
    break;

  case 626: /* expr_numeric_const: "long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),(int64_t)(yyvsp[0].i64)); }
    break;

  case 627: /* expr_numeric_const: '-' "int64 minimum magnitude (requires minus)"  */
                                             { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yyloc)),int64_t(INT64_MIN)); }
    break;

  case 628: /* expr_numeric_const: "unsigned long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt64>(tokAt(scanner,(yylsp[0])),(uint64_t)(yyvsp[0].ui64)); }
    break;

  case 629: /* expr_numeric_const: "unsigned int8 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt8>(tokAt(scanner,(yylsp[0])),(uint8_t)(yyvsp[0].ui)); }
    break;

  case 630: /* expr_numeric_const: "floating point constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 631: /* expr_numeric_const: "float16 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat16>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 632: /* expr_numeric_const: "double constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstDouble>(tokAt(scanner,(yylsp[0])),(double)(yyvsp[0].d)); }
    break;

  case 633: /* expr_assign_no_bracket: expr_no_bracket  */
                                                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 634: /* expr_assign_no_bracket: expr_no_bracket '=' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 635: /* expr_assign_no_bracket: expr_no_bracket "<-" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 636: /* expr_assign_no_bracket: expr_no_bracket "<-" make_table_decl  */
                                                                   { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 637: /* expr_assign_no_bracket: expr_no_bracket "<-" array_comprehension  */
                                                                     { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 638: /* expr_assign_no_bracket: expr_no_bracket ":=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 639: /* expr_assign_no_bracket: expr_no_bracket "!==" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 640: /* expr_assign_no_bracket: expr_no_bracket "!<-" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 641: /* expr_assign_no_bracket: expr_no_bracket "!<-" make_table_decl  */
                                                                      { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 642: /* expr_assign_no_bracket: expr_no_bracket "!<-" array_comprehension  */
                                                                        { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 643: /* expr_assign_no_bracket: expr_no_bracket "!:=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 644: /* expr_assign_no_bracket: expr_no_bracket "&=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 645: /* expr_assign_no_bracket: expr_no_bracket "|=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 646: /* expr_assign_no_bracket: expr_no_bracket "^=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 647: /* expr_assign_no_bracket: expr_no_bracket "&&=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 648: /* expr_assign_no_bracket: expr_no_bracket "||=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 649: /* expr_assign_no_bracket: expr_no_bracket "^^=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 650: /* expr_assign_no_bracket: expr_no_bracket "+=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 651: /* expr_assign_no_bracket: expr_no_bracket "-=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 652: /* expr_assign_no_bracket: expr_no_bracket "*=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 653: /* expr_assign_no_bracket: expr_no_bracket "/=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 654: /* expr_assign_no_bracket: expr_no_bracket "%=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 655: /* expr_assign_no_bracket: expr_no_bracket "<<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 656: /* expr_assign_no_bracket: expr_no_bracket ">>=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 657: /* expr_assign_no_bracket: expr_no_bracket "<<<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 658: /* expr_assign_no_bracket: expr_no_bracket ">>>=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 659: /* expr_named_call: name_in_namespace '(' '[' make_struct_fields ']' ')'  */
                                                                         {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 660: /* expr_named_call: name_in_namespace '(' expr_list ',' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-7].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-5].pExpression));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-7].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 661: /* expr_named_call: name_in_namespace '(' expr_list ',' make_struct_fields ')'  */
                                                                                          {
        // bracket-less mixed named call: foo(pos..., name = value) -- named args are a strict suffix
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-3].pExpression));
        nc->arguments = (yyvsp[-1].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 662: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' ')'  */
                                                                    {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 663: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' expr_list ')'  */
                                                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 664: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                                     {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 665: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' expr_list ',' make_struct_fields ')'  */
                                                                                                                      {
        // bracket-less mixed named method call: a->m(pos..., name = value)
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-1].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        auto callArgs = sequenceToList((yyvsp[-3].pExpression));
        nc->nonNamedArguments.insert ( nc->nonNamedArguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 666: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' make_struct_fields ')'  */
                                                                                             {
        // bracket-less all-named method call, no positional: a->m(name = value)
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-3].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-1].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-5].pExpression));
        delete (yyvsp[-3].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 667: /* func_addr_name: name_in_namespace  */
                                    {
        (yyval.pExpression) = new ExprAddr(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 668: /* func_addr_name: "$i" '(' expr ')'  */
                                          {
        auto expr = new ExprAddr(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression), expr, "i");
    }
    break;

  case 669: /* func_addr_expr: "@@" func_addr_name  */
                                            {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 670: /* $@32: %empty  */
                      { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 671: /* $@33: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 672: /* func_addr_expr: "@@" '<' $@32 type_declaration_no_options '>' $@33 func_addr_name  */
                                                                                                                                                                                             {
        auto expr = (ExprAddr *) ((yyvsp[0].pExpression)->rtti_isAddr() ? (yyvsp[0].pExpression) : (((ExprTag *) (yyvsp[0].pExpression))->value));
        expr->funcType = (yyvsp[-3].pTypeDecl);
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 673: /* $@34: %empty  */
                      { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 674: /* $@35: %empty  */
                                                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 675: /* func_addr_expr: "@@" '<' $@34 optional_function_argument_list optional_function_type '>' $@35 func_addr_name  */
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

  case 676: /* expr_field_no_bracket: expr_no_bracket '.' "name"  */
                                                         {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 677: /* expr_field_no_bracket: expr_no_bracket '.' '.' "name"  */
                                                             {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 678: /* expr_field_no_bracket: expr_no_bracket "!." "name"  */
                                                            {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 679: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' ')'  */
                                                                 {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 680: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' expr_list ')'  */
                                                                                      {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 681: /* expr_field_no_bracket: expr_no_bracket "!." "name" '(' ')'  */
                                                                    {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s), true);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 682: /* expr_field_no_bracket: expr_no_bracket "!." "name" '(' expr_list ')'  */
                                                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s), true);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 683: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 684: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' expr_list ',' make_struct_fields ')'  */
                                                                                                                   {
        // bracket-less mixed named method call: a.m(pos..., name = value)
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-1].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        auto callArgs = sequenceToList((yyvsp[-3].pExpression));
        nc->nonNamedArguments.insert ( nc->nonNamedArguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 685: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' make_struct_fields ')'  */
                                                                                          {
        // bracket-less all-named method call, no positional: a.m(name = value)
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-3].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-1].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-5].pExpression));
        delete (yyvsp[-3].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 686: /* expr_field_no_bracket: expr_no_bracket '.' basic_type_declaration '(' ')'  */
                                                                                   {
        auto method_name = das_to_string((yyvsp[-2].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 687: /* expr_field_no_bracket: expr_no_bracket '.' basic_type_declaration '(' expr_list ')'  */
                                                                                                        {
        auto method_name = das_to_string((yyvsp[-3].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 688: /* $@36: %empty  */
                                          { yyextra->das_suppress_errors=true; }
    break;

  case 689: /* $@37: %empty  */
                                                                                       { yyextra->das_suppress_errors=false; }
    break;

  case 690: /* expr_field_no_bracket: expr_no_bracket '.' $@36 error $@37  */
                                                                                                                               {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-3])), (yyvsp[-4].pExpression), "");
        yyerrok;
    }
    break;

  case 691: /* expr_call: name_in_namespace '(' ')'  */
                                               {
            (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),*(yyvsp[-2].s));
            delete (yyvsp[-2].s);
    }
    break;

  case 692: /* expr_call: name_in_namespace '(' "uninitialized" ')'  */
                                                          {
            auto dd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            dd->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            dd->useInitializer = false;
            dd->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = dd;
    }
    break;

  case 693: /* expr_call: name_in_namespace '(' make_struct_single ')'  */
                                                               {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-3]),(yyloc));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 694: /* expr_call: name_in_namespace '(' "uninitialized" make_struct_single ')'  */
                                                                                 {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-4])),*(yyvsp[-4].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-4].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 695: /* expr_call: name_in_namespace '(' expr_list ')'  */
                                                                    {
            (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),*(yyvsp[-3].s)),(yyvsp[-1].pExpression));
            delete (yyvsp[-3].s);
    }
    break;

  case 696: /* expr_call: basic_type_declaration '(' ')'  */
                                                    {
        (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-2].type)));
    }
    break;

  case 697: /* expr_call: basic_type_declaration '(' expr_list ')'  */
                                                                         {
        (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-3].type))),(yyvsp[-1].pExpression));
    }
    break;

  case 698: /* expr: expr_no_bracket  */
                                       { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 699: /* expr: make_table_decl  */
                                     { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 700: /* expr: array_comprehension  */
                                     { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 701: /* expr_no_bracket: "null"  */
                                              { (yyval.pExpression) = new ExprConstPtr(tokAt(scanner,(yylsp[0])),nullptr); }
    break;

  case 702: /* expr_no_bracket: name_in_namespace  */
                                              { (yyval.pExpression) = new ExprVar(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 703: /* expr_no_bracket: expr_numeric_const  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 704: /* expr_no_bracket: expr_reader  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 705: /* expr_no_bracket: string_builder  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 706: /* expr_no_bracket: make_decl_no_bracket  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 707: /* expr_no_bracket: "true"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),true); }
    break;

  case 708: /* expr_no_bracket: "false"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),false); }
    break;

  case 709: /* expr_no_bracket: expr_field_no_bracket  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 710: /* expr_no_bracket: expr_mtag_no_bracket  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 711: /* expr_no_bracket: '!' expr_no_bracket  */
                                                         { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"!",(yyvsp[0].pExpression)); }
    break;

  case 712: /* expr_no_bracket: '~' expr_no_bracket  */
                                                         { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"~",(yyvsp[0].pExpression)); }
    break;

  case 713: /* expr_no_bracket: '+' expr_no_bracket  */
                                                             { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"+",(yyvsp[0].pExpression)); }
    break;

  case 714: /* expr_no_bracket: '-' expr_no_bracket  */
                                                             { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"-",(yyvsp[0].pExpression)); }
    break;

  case 715: /* expr_no_bracket: expr_no_bracket "<<" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 716: /* expr_no_bracket: expr_no_bracket ">>" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 717: /* expr_no_bracket: expr_no_bracket "<<<" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 718: /* expr_no_bracket: expr_no_bracket ">>>" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 719: /* expr_no_bracket: expr_no_bracket '+' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"+", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 720: /* expr_no_bracket: expr_no_bracket '-' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"-", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 721: /* expr_no_bracket: expr_no_bracket '*' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"*", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 722: /* expr_no_bracket: expr_no_bracket '/' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"/", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 723: /* expr_no_bracket: expr_no_bracket '%' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"%", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 724: /* expr_no_bracket: expr_no_bracket '<' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 725: /* expr_no_bracket: expr_no_bracket '>' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 726: /* expr_no_bracket: expr_no_bracket "==" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"==", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 727: /* expr_no_bracket: expr_no_bracket "!=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"!=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 728: /* expr_no_bracket: expr_no_bracket "<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 729: /* expr_no_bracket: expr_no_bracket ">=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 730: /* expr_no_bracket: expr_no_bracket '&' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 731: /* expr_no_bracket: expr_no_bracket '|' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"|", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 732: /* expr_no_bracket: expr_no_bracket '^' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 733: /* expr_no_bracket: expr_no_bracket "&&" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 734: /* expr_no_bracket: expr_no_bracket "||" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"||", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 735: /* expr_no_bracket: expr_no_bracket "^^" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 736: /* expr_no_bracket: expr_no_bracket ".." expr_no_bracket  */
                                                                   {
        auto itv = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"interval");
        itv->arguments.push_back((yyvsp[-2].pExpression));
        itv->arguments.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = itv;
    }
    break;

  case 737: /* expr_no_bracket: "++" expr_no_bracket  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"++", (yyvsp[0].pExpression)); }
    break;

  case 738: /* expr_no_bracket: "--" expr_no_bracket  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"--", (yyvsp[0].pExpression)); }
    break;

  case 739: /* expr_no_bracket: expr_no_bracket "++"  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"+++", (yyvsp[-1].pExpression)); }
    break;

  case 740: /* expr_no_bracket: expr_no_bracket "--"  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"---", (yyvsp[-1].pExpression)); }
    break;

  case 741: /* expr_no_bracket: '(' expr_list optional_comma ')'  */
                                                         {
            if ( (yyvsp[-2].pExpression)->rtti_isSequence() ) {
                auto mkt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
                mkt->values = sequenceToList((yyvsp[-2].pExpression));
                mkt->shorthandRecordNames = ast_tupleCollectShorthandNames(mkt->values);
                (yyval.pExpression) = mkt;
            } else if ( (yyvsp[-1].b) ) {
                auto mkt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
                mkt->values.push_back((yyvsp[-2].pExpression));
                mkt->shorthandRecordNames = ast_tupleCollectShorthandNames(mkt->values);
                (yyval.pExpression) = mkt;
            } else {
                (yyval.pExpression) = (yyvsp[-2].pExpression);
            }
        }
    break;

  case 742: /* expr_no_bracket: '(' make_struct_single ')'  */
                                      {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        for ( auto & arg : *(((ExprMakeStruct *)(yyvsp[-1].pExpression))->structs.back()) ) {
            mkt->values.push_back(ast_namedTupleValue(scanner, arg));
            mkt->recordNames.push_back(arg->name);
        }
        // gc_node — don't delete Expression
        (yyval.pExpression) = mkt;
    }
    break;

  case 743: /* expr_no_bracket: expr_no_bracket '[' expr ']'  */
                                                            { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 744: /* expr_no_bracket: expr_no_bracket '.' '[' expr ']'  */
                                                                { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 745: /* expr_no_bracket: expr_no_bracket "![" expr ']'  */
                                                               { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 746: /* expr_no_bracket: expr_no_bracket "?[" expr ']'  */
                                                            { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 747: /* expr_no_bracket: expr_no_bracket '.' "?[" expr ']'  */
                                                                { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 748: /* expr_no_bracket: expr_no_bracket "!?[" expr ']'  */
                                                               { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 749: /* expr_no_bracket: expr_no_bracket "?." "name"  */
                                                            { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 750: /* expr_no_bracket: expr_no_bracket '.' "?." "name"  */
                                                                { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 751: /* expr_no_bracket: expr_no_bracket "!?." "name"  */
                                                               { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 752: /* expr_no_bracket: func_addr_expr  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 753: /* expr_no_bracket: expr_call  */
                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 754: /* expr_no_bracket: '*' expr_no_bracket  */
                                                              { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression)); }
    break;

  case 755: /* expr_no_bracket: "deref" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression)); }
    break;

  case 756: /* expr_no_bracket: "addr" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprRef2Ptr(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression)); }
    break;

  case 757: /* $@38: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 758: /* $@39: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 759: /* expr_no_bracket: "addr" '<' $@38 type_declaration_no_options '>' $@39 '(' expr ')'  */
                                                                                                                                                                                            {
        auto pRef2Ptr = new ExprRef2Ptr(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
        pRef2Ptr->generated = true;
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),pRef2Ptr,(yyvsp[-5].pTypeDecl));
        pCast->reinterpret = true;
        pCast->fromAddrSugar = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 760: /* expr_no_bracket: expr_generator  */
                                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 761: /* expr_no_bracket: expr_no_bracket "??" expr_no_bracket  */
                                                                         { (yyval.pExpression) = new ExprNullCoalescing(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 762: /* expr_no_bracket: expr_no_bracket "!??" expr_no_bracket  */
                                                                            {
        auto nc = new ExprNullCoalescing(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        nc->no_promotion = true;
        (yyval.pExpression) = nc;
    }
    break;

  case 763: /* expr_no_bracket: expr_no_bracket '?' expr_no_bracket ':' expr_no_bracket  */
                                                                                           {
            (yyval.pExpression) = new ExprOp3(tokAt(scanner,(yyloc)),"?",(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        }
    break;

  case 764: /* $@40: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 765: /* $@41: %empty  */
                                                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 766: /* expr_no_bracket: expr_no_bracket "is" "type" '<' $@40 type_declaration_no_options '>' $@41  */
                                                                                                                                                                                                      {
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 767: /* expr_no_bracket: expr_no_bracket "is" basic_type_declaration  */
                                                                          {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),vdecl);
    }
    break;

  case 768: /* expr_no_bracket: expr_no_bracket "is" "name"  */
                                                         {
        (yyval.pExpression) = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 769: /* $@42: %empty  */
                                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 770: /* $@43: %empty  */
                                                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 771: /* expr_no_bracket: expr_no_bracket "!is" "type" '<' $@42 type_declaration_no_options '>' $@43  */
                                                                                                                                                                                                     {
        auto isx = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
        isx->no_promotion = true;
        (yyval.pExpression) = isx;
    }
    break;

  case 772: /* expr_no_bracket: expr_no_bracket "!is" basic_type_declaration  */
                                                                         {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        auto isx = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),vdecl);
        isx->no_promotion = true;
        (yyval.pExpression) = isx;
    }
    break;

  case 773: /* expr_no_bracket: expr_no_bracket "!is" "name"  */
                                                        {
        auto isv = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        isv->no_promotion = true;
        (yyval.pExpression) = isv;
        delete (yyvsp[0].s);
    }
    break;

  case 774: /* expr_no_bracket: expr_no_bracket "as" "name"  */
                                                         {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 775: /* $@44: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 776: /* $@45: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 777: /* expr_no_bracket: expr_no_bracket "as" "type" '<' $@44 type_declaration '>' $@45  */
                                                                                                                                                                                           {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 778: /* expr_no_bracket: expr_no_bracket "as" basic_type_declaration  */
                                                                          {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 779: /* expr_no_bracket: expr_no_bracket "!as" "name"  */
                                                        {
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[0].s);
    }
    break;

  case 780: /* $@46: %empty  */
                                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 781: /* $@47: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 782: /* expr_no_bracket: expr_no_bracket "!as" "type" '<' $@46 type_declaration '>' $@47  */
                                                                                                                                                                                          {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 783: /* expr_no_bracket: expr_no_bracket "!as" basic_type_declaration  */
                                                                         {
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
    }
    break;

  case 784: /* expr_no_bracket: expr_no_bracket '?' "as" "name"  */
                                                             {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 785: /* $@48: %empty  */
                                                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 786: /* $@49: %empty  */
                                                                                                                                                              { yyextra->das_arrow_depth --; }
    break;

  case 787: /* expr_no_bracket: expr_no_bracket '?' "as" "type" '<' $@48 type_declaration '>' $@49  */
                                                                                                                                                                                               {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-8].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 788: /* expr_no_bracket: expr_no_bracket '?' "as" basic_type_declaration  */
                                                                              {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 789: /* expr_no_bracket: expr_no_bracket "!?as" "name"  */
                                                         {
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[0].s);
    }
    break;

  case 790: /* $@50: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 791: /* $@51: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 792: /* expr_no_bracket: expr_no_bracket "!?as" "type" '<' $@50 type_declaration '>' $@51  */
                                                                                                                                                                                           {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 793: /* expr_no_bracket: expr_no_bracket "!?as" basic_type_declaration  */
                                                                          {
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
    }
    break;

  case 794: /* expr_no_bracket: expr_type_info  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 795: /* expr_no_bracket: expr_type_decl  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 796: /* expr_no_bracket: expr_cast  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 797: /* expr_no_bracket: expr_new  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 798: /* expr_no_bracket: expr_method_call_no_bracket  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 799: /* expr_no_bracket: expr_named_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 800: /* expr_no_bracket: expr_full_block  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 801: /* expr_no_bracket: expr_no_bracket "<|" expr_no_bracket  */
                                                                      { (yyval.pExpression) = ast_lpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1])),true); }
    break;

  case 802: /* expr_no_bracket: expr_no_bracket "|>" expr_no_bracket  */
                                                                      { (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 803: /* expr_no_bracket: expr_no_bracket "|>" basic_type_declaration  */
                                                                     {
        auto fncall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[0].type)));
        (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),fncall,tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 804: /* expr_no_bracket: expr_call_pipe_no_bracket  */
                                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 805: /* expr_no_bracket: "unsafe" '(' expr ')'  */
                                         {
            (yyvsp[-1].pExpression)->alwaysSafe = true;
            (yyvsp[-1].pExpression)->userSaidItsSafe = true;
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    break;

  case 806: /* expr_no_bracket: expr_no_bracket "=>" expr_no_bracket  */
                                                               {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 807: /* expr_no_bracket: expr_no_bracket "=>" "<-" expr_no_bracket  */
                                                                                  {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-3].pExpression));
        mt->values.push_back(ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yylsp[0]))));
        (yyval.pExpression) = mt;
    }
    break;

  case 808: /* expr_no_bracket: expr_no_bracket "=>" make_table_decl  */
                                                               {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 809: /* expr_no_bracket: expr_no_bracket "=>" array_comprehension  */
                                                                   {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 810: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' ')'  */
                                                                                                              {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),nullptr,tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 811: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' expr ')'  */
                                                                                                                            {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-5].pTypeDecl),(yyvsp[-3].pCaptList),(yyvsp[-1].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 812: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list optional_emit_semis expression_block  */
                                                                                                                                                  {
        auto closure = new ExprMakeBlock(tokAt(scanner,(yylsp[0])),(yyvsp[0].pExpression));
        ((ExprBlock *)(yyvsp[0].pExpression))->returnType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),closure,tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 813: /* expr_mtag_no_bracket: "$$" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"e"); }
    break;

  case 814: /* expr_mtag_no_bracket: "$i" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"i"); }
    break;

  case 815: /* expr_mtag_no_bracket: "$v" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"v"); }
    break;

  case 816: /* expr_mtag_no_bracket: "$b" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"b"); }
    break;

  case 817: /* expr_mtag_no_bracket: "$a" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"a"); }
    break;

  case 818: /* expr_mtag_no_bracket: "..."  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[0])),nullptr,"..."); }
    break;

  case 819: /* expr_mtag_no_bracket: "$c" '(' expr ')' '(' ')'  */
                                                                  {
            auto ccall = yyextra->g_Program->makeCall(tokRangeAt(scanner,(yylsp[-1]),(yylsp[0])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``");
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),ccall,"c");
        }
    break;

  case 820: /* expr_mtag_no_bracket: "$c" '(' expr ')' '(' expr_list ')'  */
                                                                                      {
            auto ccall = parseFunctionArguments(yyextra->g_Program->makeCall(tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``"),(yyvsp[-1].pExpression));
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-4].pExpression),ccall,"c");
        }
    break;

  case 821: /* expr_mtag_no_bracket: expr_no_bracket '.' "$f" '(' expr ')'  */
                                                                           {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 822: /* expr_mtag_no_bracket: expr_no_bracket "?." "$f" '(' expr ')'  */
                                                                            {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 823: /* expr_mtag_no_bracket: expr_no_bracket '.' '.' "$f" '(' expr ')'  */
                                                                               {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 824: /* expr_mtag_no_bracket: expr_no_bracket "!." "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 825: /* expr_mtag_no_bracket: expr_no_bracket '.' "?." "$f" '(' expr ')'  */
                                                                                {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 826: /* expr_mtag_no_bracket: expr_no_bracket "!?." "$f" '(' expr ')'  */
                                                                               {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 827: /* expr_mtag_no_bracket: expr_no_bracket "as" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 828: /* expr_mtag_no_bracket: expr_no_bracket "!as" "$f" '(' expr ')'  */
                                                                             {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 829: /* expr_mtag_no_bracket: expr_no_bracket '?' "as" "$f" '(' expr ')'  */
                                                                                  {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-6].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 830: /* expr_mtag_no_bracket: expr_no_bracket "!?as" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 831: /* expr_mtag_no_bracket: expr_no_bracket "is" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 832: /* expr_mtag_no_bracket: expr_no_bracket "!is" "$f" '(' expr ')'  */
                                                                             {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 833: /* expr_mtag_no_bracket: "@@" "$c" '(' expr ')'  */
                                                           {
        auto ccall = new ExprAddr(tokAt(scanner,(yylsp[-4])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),ccall,"c");
    }
    break;

  case 834: /* optional_field_annotation: %empty  */
                                      { (yyval.aaList) = nullptr; }
    break;

  case 835: /* optional_field_annotation: metadata_argument_list  */
                                      { (yyval.aaList) = (yyvsp[0].aaList); }
    break;

  case 836: /* optional_override: %empty  */
                      { (yyval.i) = OVERRIDE_NONE; }
    break;

  case 837: /* optional_override: "override"  */
                      { (yyval.i) = OVERRIDE_OVERRIDE; }
    break;

  case 838: /* optional_override: "sealed"  */
                      { (yyval.i) = OVERRIDE_SEALED; }
    break;

  case 839: /* optional_constant: %empty  */
                        { (yyval.b) = false; }
    break;

  case 840: /* optional_constant: "const"  */
                        { (yyval.b) = true; }
    break;

  case 841: /* optional_public_or_private_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 842: /* optional_public_or_private_member_variable: "public"  */
                        { (yyval.b) = false; }
    break;

  case 843: /* optional_public_or_private_member_variable: "private"  */
                        { (yyval.b) = true; }
    break;

  case 844: /* optional_static_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 845: /* optional_static_member_variable: "static"  */
                        { (yyval.b) = true; }
    break;

  case 846: /* structure_variable_declaration: optional_field_annotation optional_static_member_variable optional_override optional_public_or_private_member_variable variable_declaration  */
                                                                                                                                                                                      {
        (yyvsp[0].pVarDecl)->override = (yyvsp[-2].i) == OVERRIDE_OVERRIDE;
        (yyvsp[0].pVarDecl)->sealed = (yyvsp[-2].i) == OVERRIDE_SEALED;
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-4].aaList);
        (yyvsp[0].pVarDecl)->isPrivate = (yyvsp[-1].b);
        (yyvsp[0].pVarDecl)->isStatic = (yyvsp[-3].b);
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 847: /* struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 848: /* struct_variable_declaration_list: struct_variable_declaration_list "new line, semicolon"  */
                                                                 { (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList); }
    break;

  case 849: /* struct_variable_declaration_list: struct_variable_declaration_list "typedef" "name" '=' type_declaration SEMICOLON  */
                                                                                                                {
        (yyval.pVarDeclList) = (yyvsp[-5].pVarDeclList);
        ast_structureAlias(scanner,(yyvsp[-3].s),(yyvsp[-1].pTypeDecl),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 850: /* $@52: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructureFields(tak);
        }
    }
    break;

  case 851: /* struct_variable_declaration_list: struct_variable_declaration_list $@52 structure_variable_declaration SEMICOLON  */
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

  case 852: /* $@53: %empty  */
                                                                                                                     {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-2]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 853: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list_with_emit_semis "def" optional_public_or_private_member_variable "abstract" optional_constant $@53 function_declaration_header SEMICOLON  */
                                                          {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-1]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDefAbstract(scanner,(yyvsp[-8].pVarDeclList),(yyvsp[-7].faList),(yyvsp[-5].b),(yyvsp[-3].b), (yyvsp[-1].pFuncDecl));
            }
    break;

  case 854: /* $@54: %empty  */
                                                                                                                                                                         {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 855: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list_with_emit_semis "def" optional_public_or_private_member_variable optional_static_member_variable optional_override optional_constant $@54 function_declaration_header optional_emit_semis block_or_simple_block  */
                                                                                                 {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-2].pFuncDecl),tak);
                }
                (yyvsp[-2].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDef(scanner,(yyvsp[-10].pVarDeclList),(yyvsp[-9].faList),(yyvsp[-6].b),(yyvsp[-7].b),(yyvsp[-5].i),(yyvsp[-4].b),(yyvsp[-2].pFuncDecl),(yyvsp[0].pExpression),tokRangeAt(scanner,(yylsp[-8]),(yylsp[0])),tokAt(scanner,(yylsp[-9])));
            }
    break;

  case 856: /* function_argument_declaration_no_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_no_type  */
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

  case 857: /* function_argument_declaration_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_type  */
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

  case 858: /* function_argument_declaration_type: "$a" '(' expr ')'  */
                                     {
            auto na = new vector<VariableNameAndPosition>();
            na->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1]))));
            auto decl = new VariableDeclaration(na, new TypeDecl(Type::none, tokAt(scanner,(yyloc))), (yyvsp[-1].pExpression));
            decl->pTypeDecl->isTag = true;
            (yyval.pVarDecl) = decl;
        }
    break;

  case 859: /* function_argument_list: function_argument_declaration_no_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 860: /* function_argument_list: function_argument_declaration_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 861: /* function_argument_list: function_argument_declaration_no_type ';' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 862: /* function_argument_list: function_argument_declaration_type ';' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 863: /* function_argument_list: function_argument_declaration_type ',' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 864: /* tuple_type: type_declaration  */
                                    {
        (yyval.pVarDecl) = new VariableDeclaration(nullptr,(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 865: /* tuple_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 866: /* tuple_type_list: tuple_type  */
                                                       { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 867: /* tuple_type_list: tuple_type_list c_or_s tuple_type  */
                                                       { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 868: /* tuple_alias_type_list: %empty  */
      {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 869: /* tuple_alias_type_list: tuple_type  */
                       {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
        (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 870: /* tuple_alias_type_list: tuple_alias_type_list semis tuple_type  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl));
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                for ( const auto & nl : *((yyvsp[0].pVarDecl)->pNameList) ) {
                    crd->afterTupleEntry(nl.name.c_str(), nl.at);
                }
            }
        }
    }
    break;

  case 871: /* variant_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 872: /* variant_type: "name"  */
                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,new TypeDecl(Type::tVoid,tokAt(scanner,(yylsp[0]))),nullptr);
        delete (yyvsp[0].s);
    }
    break;

  case 873: /* variant_type_list: variant_type  */
                                                         { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 874: /* variant_type_list: variant_type_list c_or_s variant_type  */
                                                            { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 875: /* variant_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 876: /* variant_alias_type_list: variant_type  */
                         {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
        (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 877: /* variant_alias_type_list: variant_alias_type_list semis variant_type  */
                                                               {
        (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl));
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                for ( const auto & nl : *((yyvsp[0].pVarDecl)->pNameList) ) {
                    crd->afterVariantEntry(nl.name.c_str(), nl.at);
                }
            }
        }
    }
    break;

  case 878: /* copy_or_move: '='  */
                    { (yyval.b) = false; }
    break;

  case 879: /* copy_or_move: "<-"  */
                    { (yyval.b) = true; }
    break;

  case 880: /* variable_declaration_no_type: variable_name_with_pos_list  */
                                          {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
        autoT->ref = false;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[0].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 881: /* variable_declaration_no_type: variable_name_with_pos_list '&'  */
                                              {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-1])));
        autoT->ref = true;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-1].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 882: /* variable_declaration_no_type: variable_name_with_pos_list copy_or_move expr  */
                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-2])));
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 883: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration  */
                                                                          {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 884: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration copy_or_move expr  */
                                                                                                      {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 885: /* variable_declaration: variable_declaration_type  */
                                        {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 886: /* variable_declaration: variable_declaration_no_type  */
                                           {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 887: /* copy_or_move_or_clone: '='  */
                    { (yyval.i) = CorM_COPY; }
    break;

  case 888: /* copy_or_move_or_clone: "<-"  */
                    { (yyval.i) = CorM_MOVE; }
    break;

  case 889: /* copy_or_move_or_clone: ":="  */
                    { (yyval.i) = CorM_CLONE; }
    break;

  case 890: /* optional_ref: %empty  */
            { (yyval.b) = false; }
    break;

  case 891: /* optional_ref: '&'  */
            { (yyval.b) = true; }
    break;

  case 892: /* let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 893: /* let_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 894: /* let_variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 895: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 896: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 897: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 898: /* global_let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 899: /* global_let_variable_name_with_pos_list: global_let_variable_name_with_pos_list ',' "name"  */
                                                                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 900: /* variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 901: /* variable_declaration_list: variable_declaration_list SEMICOLON  */
                                                  {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 902: /* variable_declaration_list: variable_declaration_list let_variable_declaration  */
                                                                       {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
        (yyvsp[-1].pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 903: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options SEMICOLON  */
                                                                                                  {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 904: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 905: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 906: /* global_let_variable_declaration: global_let_variable_name_with_pos_list ':' type_declaration_no_options SEMICOLON  */
                                                                                                         {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
    }
    break;

  case 907: /* global_let_variable_declaration: global_let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                               {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
    }
    break;

  case 908: /* global_let_variable_declaration: global_let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
    }
    break;

  case 909: /* optional_shared: %empty  */
                     { (yyval.b) = false; }
    break;

  case 910: /* optional_shared: "shared"  */
                     { (yyval.b) = true; }
    break;

  case 911: /* optional_public_or_private_variable: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 912: /* optional_public_or_private_variable: "private"  */
                     { (yyval.b) = false; }
    break;

  case 913: /* optional_public_or_private_variable: "public"  */
                     { (yyval.b) = true; }
    break;

  case 914: /* global_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 915: /* global_variable_declaration_list: global_variable_declaration_list SEMICOLON  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 916: /* $@55: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 917: /* global_variable_declaration_list: global_variable_declaration_list $@55 optional_field_annotation let_variable_declaration  */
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

  case 918: /* global_let: kwd_let optional_shared optional_public_or_private_variable '{' global_variable_declaration_list '}'  */
                                                                                                                                       {
        ast_globalLetList(scanner,(yyvsp[-5].b),(yyvsp[-4].b),(yyvsp[-3].b),(yyvsp[-1].pVarDeclList));
    }
    break;

  case 919: /* $@56: %empty  */
                                                                                        {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 920: /* global_let: kwd_let optional_shared optional_public_or_private_variable $@56 optional_field_annotation global_let_variable_declaration  */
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

  case 921: /* enum_expression: "name"  */
                   {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.pEnumPair) = new EnumPair((yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        delete (yyvsp[0].s);
    }
    break;

  case 922: /* enum_expression: "name" '=' expr  */
                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        (yyval.pEnumPair) = new EnumPair((yyvsp[-2].s),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-2])));
        delete (yyvsp[-2].s);
    }
    break;

  case 925: /* enum_list: %empty  */
        {
        (yyval.pEnumList) = new Enumeration();
    }
    break;

  case 926: /* enum_list: enum_expression  */
                            {
        (yyval.pEnumList) = new Enumeration();
        if ( !(yyval.pEnumList)->add((yyvsp[0].pEnumPair)->name,(yyvsp[0].pEnumPair)->expr,(yyvsp[0].pEnumPair)->at) ) {
            das2_yyerror(scanner,"enumeration already declared " + (yyvsp[0].pEnumPair)->name, (yyvsp[0].pEnumPair)->at,
                CompilationError::already_declared_enumerator);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                crd->afterEnumerationEntry((yyvsp[0].pEnumPair)->name.c_str(), (yyvsp[0].pEnumPair)->at);
            }
        }
        delete (yyvsp[0].pEnumPair);
    }
    break;

  case 927: /* enum_list: enum_list commas enum_expression  */
                                                 {
        if ( !(yyvsp[-2].pEnumList)->add((yyvsp[0].pEnumPair)->name,(yyvsp[0].pEnumPair)->expr,(yyvsp[0].pEnumPair)->at) ) {
            das2_yyerror(scanner,"enumeration already declared " + (yyvsp[0].pEnumPair)->name, (yyvsp[0].pEnumPair)->at,
                CompilationError::already_declared_enumerator);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            for ( auto & crd : yyextra->g_CommentReaders ) {
                crd->afterEnumerationEntry((yyvsp[0].pEnumPair)->name.c_str(), (yyvsp[0].pEnumPair)->at);
            }
        }
        delete (yyvsp[0].pEnumPair);
        (yyval.pEnumList) = (yyvsp[-2].pEnumList);
    }
    break;

  case 928: /* optional_public_or_private_alias: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 929: /* optional_public_or_private_alias: "private"  */
                     { (yyval.b) = false; }
    break;

  case 930: /* optional_public_or_private_alias: "public"  */
                     { (yyval.b) = true; }
    break;

  case 931: /* $@57: %empty  */
                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 932: /* single_alias: optional_public_or_private_alias "name" $@57 '=' type_declaration  */
                                  {
        das_checkName(scanner,*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])));
        (yyvsp[0].pTypeDecl)->isPrivateAlias = !(yyvsp[-4].b);
        if ( (yyvsp[0].pTypeDecl)->baseType == Type::alias ) {
            das2_yyerror(scanner,"alias cannot be defined in terms of another alias "+*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])),
                CompilationError::invalid_type_alias);
        }
        (yyvsp[0].pTypeDecl)->alias = *(yyvsp[-3].s);
        if ( !yyextra->g_Program->addAlias((yyvsp[0].pTypeDecl)) ) {
            das2_yyerror(scanner,"type alias is already defined "+*(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterAlias((yyvsp[-3].s)->c_str(),pubename);
        }
        delete (yyvsp[-3].s);
    }
    break;

  case 935: /* $@58: %empty  */
                                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 936: /* distinct_alias: optional_public_or_private_alias "name" "name" $@58 '=' type_declaration  */
                                  {
        if ( *(yyvsp[-4].s) != "distinct" ) {
            das2_yyerror(scanner,"expected 'distinct', got '"+*(yyvsp[-4].s)+"'",tokAt(scanner,(yylsp[-4])),
                CompilationError::invalid_distinct_type);
        } else {
            ast_distinctDeclaration(scanner,(yyvsp[-3].s),tokAt(scanner,(yylsp[-3])),!(yyvsp[-5].b),(yyvsp[0].pTypeDecl));
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterAlias((yyvsp[-3].s)->c_str(),pubename);
        }
        delete (yyvsp[-4].s);
        delete (yyvsp[-3].s);
    }
    break;

  case 937: /* optional_public_or_private_enum: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 938: /* optional_public_or_private_enum: "private"  */
                     { (yyval.b) = false; }
    break;

  case 939: /* optional_public_or_private_enum: "public"  */
                     { (yyval.b) = true; }
    break;

  case 940: /* enum_name: "name"  */
                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumeration(pubename);
        }
        (yyval.pEnum) = ast_addEmptyEnum(scanner, (yyvsp[0].s), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 941: /* optional_enum_basic_type_declaration: %empty  */
        {
        (yyval.type) = Type::tInt;
    }
    break;

  case 942: /* optional_enum_basic_type_declaration: ':' enum_basic_type_declaration  */
                                              {
        (yyval.type) = (yyvsp[0].type);
    }
    break;

  case 949: /* $@59: %empty  */
                                                                     {
        yyextra->push_nesteds(DAS_EMIT_COMMA);
    }
    break;

  case 950: /* $@60: %empty  */
                                                                                                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 951: /* $@61: %empty  */
                                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 952: /* enum_declaration: optional_annotation_list_with_emit_semis "enum" $@59 optional_public_or_private_enum enum_name optional_enum_basic_type_declaration optional_emit_commas '{' $@60 enum_list optional_commas $@61 '}'  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-8].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-12].faList),tokAt(scanner,(yylsp[-12])),(yyvsp[-9].b),(yyvsp[-8].pEnum),(yyvsp[-3].pEnumList),(yyvsp[-7].type));
    }
    break;

  case 953: /* optional_structure_parent: %empty  */
                                        { (yyval.s) = nullptr; }
    break;

  case 954: /* optional_structure_parent: ':' name_in_namespace  */
                                        { (yyval.s) = (yyvsp[0].s); }
    break;

  case 955: /* optional_sealed: %empty  */
                        { (yyval.b) = false; }
    break;

  case 956: /* optional_sealed: "sealed"  */
                        { (yyval.b) = true; }
    break;

  case 957: /* structure_name: optional_sealed "name" optional_structure_parent  */
                                                                           {
        (yyval.pStructure) = ast_structureName(scanner,(yyvsp[-2].b),(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])),(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 958: /* class_or_struct: "class"  */
                    { (yyval.i) = CorS_Class; }
    break;

  case 959: /* class_or_struct: "struct"  */
                    { (yyval.i) = CorS_Struct; }
    break;

  case 960: /* class_or_struct: "class" "template"  */
                                  { (yyval.i) = CorS_ClassTemplate; }
    break;

  case 961: /* class_or_struct: "struct" "template"  */
                                  { (yyval.i) = CorS_StructTemplate; }
    break;

  case 962: /* optional_public_or_private_structure: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 963: /* optional_public_or_private_structure: "private"  */
                     { (yyval.b) = false; }
    break;

  case 964: /* optional_public_or_private_structure: "public"  */
                     { (yyval.b) = true; }
    break;

  case 965: /* optional_struct_variable_declaration_list: ';'  */
            {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 966: /* optional_struct_variable_declaration_list: '{' struct_variable_declaration_list '}'  */
                                                       {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 967: /* $@62: %empty  */
                                                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 968: /* $@63: %empty  */
                                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructure(tak);
        }
    }
    break;

  case 969: /* $@64: %empty  */
                                             {
        if ( (yyvsp[-1].pStructure) ) {
            (yyvsp[-1].pStructure)->isClass = (yyvsp[-4].i)==CorS_Class || (yyvsp[-4].i)==CorS_ClassTemplate;
            (yyvsp[-1].pStructure)->isTemplate = (yyvsp[-4].i)==CorS_ClassTemplate || (yyvsp[-4].i)==CorS_StructTemplate;
            (yyvsp[-1].pStructure)->privateStructure = !(yyvsp[-3].b);
        }
    }
    break;

  case 970: /* structure_declaration: optional_annotation_list_with_emit_semis $@62 class_or_struct optional_public_or_private_structure $@63 structure_name optional_emit_semis $@64 optional_struct_variable_declaration_list  */
                                                      {
        yyextra->pop_nesteds();
        if ( (yyvsp[-3].pStructure) ) {
            ast_structureDeclaration ( scanner, (yyvsp[-8].faList), tokAt(scanner,(yylsp[-6])), (yyvsp[-3].pStructure), tokAt(scanner,(yylsp[-3])), (yyvsp[0].pVarDeclList) );
            if ( !yyextra->g_CommentReaders.empty() ) {
                auto tak = tokAt(scanner,(yylsp[-6]));
                for ( auto & crd : yyextra->g_CommentReaders ) crd->afterStructure((yyvsp[-3].pStructure),tak);
            }
        } else {
            deleteVariableDeclarationList((yyvsp[0].pVarDeclList));
        }
    }
    break;

  case 971: /* variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 972: /* variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 973: /* variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 974: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name"  */
                                                         {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 975: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                           {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 976: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                               {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 977: /* basic_type_declaration: "bool"  */
                        { (yyval.type) = Type::tBool; }
    break;

  case 978: /* basic_type_declaration: "string"  */
                        { (yyval.type) = Type::tString; }
    break;

  case 979: /* basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 980: /* basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 981: /* basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 982: /* basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 983: /* basic_type_declaration: "int2"  */
                        { (yyval.type) = Type::tInt2; }
    break;

  case 984: /* basic_type_declaration: "int3"  */
                        { (yyval.type) = Type::tInt3; }
    break;

  case 985: /* basic_type_declaration: "int4"  */
                        { (yyval.type) = Type::tInt4; }
    break;

  case 986: /* basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 987: /* basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 988: /* basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 989: /* basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 990: /* basic_type_declaration: "uint2"  */
                        { (yyval.type) = Type::tUInt2; }
    break;

  case 991: /* basic_type_declaration: "uint3"  */
                        { (yyval.type) = Type::tUInt3; }
    break;

  case 992: /* basic_type_declaration: "uint4"  */
                        { (yyval.type) = Type::tUInt4; }
    break;

  case 993: /* basic_type_declaration: "float"  */
                        { (yyval.type) = Type::tFloat; }
    break;

  case 994: /* basic_type_declaration: "float2"  */
                        { (yyval.type) = Type::tFloat2; }
    break;

  case 995: /* basic_type_declaration: "float3"  */
                        { (yyval.type) = Type::tFloat3; }
    break;

  case 996: /* basic_type_declaration: "float4"  */
                        { (yyval.type) = Type::tFloat4; }
    break;

  case 997: /* basic_type_declaration: "float16"  */
                        { (yyval.type) = Type::tFloat16; }
    break;

  case 998: /* basic_type_declaration: "half2"  */
                        { (yyval.type) = Type::tHalf2; }
    break;

  case 999: /* basic_type_declaration: "half3"  */
                        { (yyval.type) = Type::tHalf3; }
    break;

  case 1000: /* basic_type_declaration: "half4"  */
                        { (yyval.type) = Type::tHalf4; }
    break;

  case 1001: /* basic_type_declaration: "half8"  */
                        { (yyval.type) = Type::tHalf8; }
    break;

  case 1002: /* basic_type_declaration: "short2"  */
                        { (yyval.type) = Type::tShort2; }
    break;

  case 1003: /* basic_type_declaration: "short3"  */
                        { (yyval.type) = Type::tShort3; }
    break;

  case 1004: /* basic_type_declaration: "short4"  */
                        { (yyval.type) = Type::tShort4; }
    break;

  case 1005: /* basic_type_declaration: "short8"  */
                        { (yyval.type) = Type::tShort8; }
    break;

  case 1006: /* basic_type_declaration: "ushort2"  */
                        { (yyval.type) = Type::tUShort2; }
    break;

  case 1007: /* basic_type_declaration: "ushort3"  */
                        { (yyval.type) = Type::tUShort3; }
    break;

  case 1008: /* basic_type_declaration: "ushort4"  */
                        { (yyval.type) = Type::tUShort4; }
    break;

  case 1009: /* basic_type_declaration: "ushort8"  */
                        { (yyval.type) = Type::tUShort8; }
    break;

  case 1010: /* basic_type_declaration: "byte2"  */
                        { (yyval.type) = Type::tByte2; }
    break;

  case 1011: /* basic_type_declaration: "byte3"  */
                        { (yyval.type) = Type::tByte3; }
    break;

  case 1012: /* basic_type_declaration: "byte4"  */
                        { (yyval.type) = Type::tByte4; }
    break;

  case 1013: /* basic_type_declaration: "byte8"  */
                        { (yyval.type) = Type::tByte8; }
    break;

  case 1014: /* basic_type_declaration: "byte16"  */
                        { (yyval.type) = Type::tByte16; }
    break;

  case 1015: /* basic_type_declaration: "ubyte2"  */
                        { (yyval.type) = Type::tUByte2; }
    break;

  case 1016: /* basic_type_declaration: "ubyte3"  */
                        { (yyval.type) = Type::tUByte3; }
    break;

  case 1017: /* basic_type_declaration: "ubyte4"  */
                        { (yyval.type) = Type::tUByte4; }
    break;

  case 1018: /* basic_type_declaration: "ubyte8"  */
                        { (yyval.type) = Type::tUByte8; }
    break;

  case 1019: /* basic_type_declaration: "ubyte16"  */
                        { (yyval.type) = Type::tUByte16; }
    break;

  case 1020: /* basic_type_declaration: "vfloat8"  */
                        { (yyval.type) = Type::tVFloat8; }
    break;

  case 1021: /* basic_type_declaration: "vfloat16"  */
                        { (yyval.type) = Type::tVFloat16; }
    break;

  case 1022: /* basic_type_declaration: "vint8"  */
                        { (yyval.type) = Type::tVInt8; }
    break;

  case 1023: /* basic_type_declaration: "vint16"  */
                        { (yyval.type) = Type::tVInt16; }
    break;

  case 1024: /* basic_type_declaration: "vuint8"  */
                        { (yyval.type) = Type::tVUInt8; }
    break;

  case 1025: /* basic_type_declaration: "vuint16"  */
                        { (yyval.type) = Type::tVUInt16; }
    break;

  case 1026: /* basic_type_declaration: "byte32"  */
                         { (yyval.type) = Type::tByte32; }
    break;

  case 1027: /* basic_type_declaration: "byte64"  */
                         { (yyval.type) = Type::tByte64; }
    break;

  case 1028: /* basic_type_declaration: "ubyte32"  */
                         { (yyval.type) = Type::tUByte32; }
    break;

  case 1029: /* basic_type_declaration: "ubyte64"  */
                         { (yyval.type) = Type::tUByte64; }
    break;

  case 1030: /* basic_type_declaration: "short16"  */
                         { (yyval.type) = Type::tShort16; }
    break;

  case 1031: /* basic_type_declaration: "short32"  */
                         { (yyval.type) = Type::tShort32; }
    break;

  case 1032: /* basic_type_declaration: "ushort16"  */
                         { (yyval.type) = Type::tUShort16; }
    break;

  case 1033: /* basic_type_declaration: "ushort32"  */
                         { (yyval.type) = Type::tUShort32; }
    break;

  case 1034: /* basic_type_declaration: "half16"  */
                         { (yyval.type) = Type::tHalf16; }
    break;

  case 1035: /* basic_type_declaration: "half32"  */
                         { (yyval.type) = Type::tHalf32; }
    break;

  case 1036: /* basic_type_declaration: "void"  */
                        { (yyval.type) = Type::tVoid; }
    break;

  case 1037: /* basic_type_declaration: "range"  */
                        { (yyval.type) = Type::tRange; }
    break;

  case 1038: /* basic_type_declaration: "urange"  */
                        { (yyval.type) = Type::tURange; }
    break;

  case 1039: /* basic_type_declaration: "range64"  */
                        { (yyval.type) = Type::tRange64; }
    break;

  case 1040: /* basic_type_declaration: "urange64"  */
                        { (yyval.type) = Type::tURange64; }
    break;

  case 1041: /* basic_type_declaration: "double"  */
                        { (yyval.type) = Type::tDouble; }
    break;

  case 1042: /* basic_type_declaration: "bitfield"  */
                        { (yyval.type) = Type::tBitfield; }
    break;

  case 1043: /* enum_basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 1044: /* enum_basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 1045: /* enum_basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 1046: /* enum_basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 1047: /* enum_basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 1048: /* enum_basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 1049: /* enum_basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 1050: /* enum_basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 1051: /* structure_type_declaration: name_in_namespace  */
                                 {
        (yyval.pTypeDecl) = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        if ( !(yyval.pTypeDecl) ) {
            (yyval.pTypeDecl) = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        }
        delete (yyvsp[0].s);
    }
    break;

  case 1052: /* auto_type_declaration: "auto"  */
                       {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 1053: /* auto_type_declaration: "auto" '(' "name" ')'  */
                                            {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pTypeDecl)->alias = *(yyvsp[-1].s);
        delete (yyvsp[-1].s);
    }
    break;

  case 1054: /* auto_type_declaration: "$t" '(' expr ')'  */
                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::alias, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->alias = "``MACRO``TAG``";
        (yyval.pTypeDecl)->isTag = true;
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner, (yylsp[-1]));
        (yyval.pTypeDecl)->firstType->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 1055: /* bitfield_bits: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<string>();
        pSL->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 1056: /* bitfield_bits: bitfield_bits ';' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 1057: /* bitfield_bits: bitfield_bits ',' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 1058: /* bitfield_alias_bits: %empty  */
        {
        auto pSL = new vector<tuple<string,Expression *>>();
        (yyval.pNameExprList) = pSL;

    }
    break;

  case 1059: /* bitfield_alias_bits: "name"  */
                   {
        (yyval.pNameExprList) = new vector<tuple<string,Expression *>>();
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.pNameExprList)->emplace_back(*(yyvsp[0].s),nullptr);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[0].s)->c_str(),atvname);
        }
        delete (yyvsp[0].s);
    }
    break;

  case 1060: /* bitfield_alias_bits: "name" '=' expr  */
                                   {
        (yyval.pNameExprList) = new vector<tuple<string,Expression *>>();
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        (yyval.pNameExprList)->emplace_back(*(yyvsp[-2].s),(yyvsp[0].pExpression));
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[-2].s)->c_str(),atvname);
        }
        delete (yyvsp[-2].s);
    }
    break;

  case 1061: /* bitfield_alias_bits: bitfield_alias_bits commas "name"  */
                                                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameExprList)->emplace_back(*(yyvsp[0].s),nullptr);
        (yyval.pNameExprList) = (yyvsp[-2].pNameExprList);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[0].s)->c_str(),atvname);
        }
        delete (yyvsp[0].s);
    }
    break;

  case 1062: /* bitfield_alias_bits: bitfield_alias_bits commas "name" '=' expr  */
                                                                    {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        (yyvsp[-4].pNameExprList)->emplace_back(*(yyvsp[-2].s),(yyvsp[0].pExpression));
        (yyval.pNameExprList) = (yyvsp[-4].pNameExprList);
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntry((yyvsp[-2].s)->c_str(),atvname);
        }
        delete (yyvsp[-2].s);
    }
    break;

  case 1063: /* bitfield_basic_type_declaration: %empty  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 1064: /* bitfield_basic_type_declaration: ':' "uint8"  */
                             { (yyval.type) = Type::tBitfield8; }
    break;

  case 1065: /* bitfield_basic_type_declaration: ':' "uint16"  */
                             { (yyval.type) = Type::tBitfield16; }
    break;

  case 1066: /* bitfield_basic_type_declaration: ':' "uint"  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 1067: /* bitfield_basic_type_declaration: ':' "uint64"  */
                             { (yyval.type) = Type::tBitfield64; }
    break;

  case 1068: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' '>'  */
                                                                          {
            (yyval.pTypeDecl) = new TypeDecl((yyvsp[-2].type), tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-2]));
    }
    break;

  case 1069: /* $@65: %empty  */
                                                                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1070: /* $@66: %empty  */
                                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 1071: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' $@65 bitfield_bits '>' $@66  */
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

  case 1074: /* table_type_pair: type_declaration  */
                                      {
        (yyval.aTypePair).firstType = (yyvsp[0].pTypeDecl);
        (yyval.aTypePair).secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.aTypePair).secondType->at = (yyval.aTypePair).firstType->at;
    }
    break;

  case 1075: /* table_type_pair: type_declaration c_or_s type_declaration  */
                                                                             {
        (yyval.aTypePair).firstType = (yyvsp[-2].pTypeDecl);
        (yyval.aTypePair).secondType = (yyvsp[0].pTypeDecl);
    }
    break;

  case 1076: /* dim_list: '[' expr ']'  */
                             {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 1077: /* dim_list: '[' ']'  */
                {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, nullptr, tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 1078: /* dim_list: dim_list '[' expr ']'  */
                                            {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-3].pTypeDecl), (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 1079: /* dim_list: dim_list '[' ']'  */
                              {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-2].pTypeDecl), nullptr, tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 1080: /* type_declaration_no_options: type_declaration_no_options_no_dim  */
                                                     {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 1081: /* type_declaration_no_options: type_declaration_no_options_no_dim dim_list  */
                                                                       {
        if ( (yyvsp[-1].pTypeDecl)->baseType==Type::typeDecl ) {
            das2_yyerror(scanner,"type declaration can`t be used as array base type",tokAt(scanner,(yylsp[-1])),
                CompilationError::invalid_array_type);
        } else if ( (yyvsp[-1].pTypeDecl)->baseType==Type::typeMacro ) {
            das2_yyerror(scanner,"macro can`t be used as array base type",tokAt(scanner,(yylsp[-1])),
                CompilationError::invalid_array_type);
        }
        (yyval.pTypeDecl) = attachDimChain((yyvsp[0].pTypeDecl), (yyvsp[-1].pTypeDecl));
    }
    break;

  case 1082: /* optional_expr_list_in_braces: %empty  */
            { (yyval.pExpression) = nullptr; }
    break;

  case 1083: /* optional_expr_list_in_braces: '(' expr_list optional_comma ')'  */
                                                { (yyval.pExpression) = (yyvsp[-2].pExpression); }
    break;

  case 1084: /* type_declaration_no_options_no_dim: basic_type_declaration  */
                                                            { (yyval.pTypeDecl) = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc))); (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0])); }
    break;

  case 1085: /* type_declaration_no_options_no_dim: auto_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 1086: /* type_declaration_no_options_no_dim: bitfield_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 1087: /* type_declaration_no_options_no_dim: structure_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 1088: /* $@67: %empty  */
                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1089: /* $@68: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 1090: /* type_declaration_no_options_no_dim: "type" '<' $@67 type_declaration '>' $@68  */
                                                                                                                                                          {
        (yyvsp[-2].pTypeDecl)->autoToAlias = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1091: /* type_declaration_no_options_no_dim: "typedecl" '(' expr ')'  */
                                               {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeDecl, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 1092: /* type_declaration_no_options_no_dim: name_in_namespace '(' optional_expr_list ')'  */
                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]), (yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[-1].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-3])), *(yyvsp[-3].s)));
        delete (yyvsp[-3].s);
    }
    break;

  case 1093: /* type_declaration_no_options_no_dim: '$' name_in_namespace optional_expr_list_in_braces  */
                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-1]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-1])), *(yyvsp[-1].s)));
        delete (yyvsp[-1].s);
    }
    break;

  case 1094: /* $@69: %empty  */
                                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1095: /* $@70: %empty  */
                                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1096: /* type_declaration_no_options_no_dim: name_in_namespace '<' $@69 type_declaration_no_options_list '>' $@70 optional_expr_list_in_braces  */
                                                                                                                                                                                                                              {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 1097: /* $@71: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1098: /* $@72: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 1099: /* type_declaration_no_options_no_dim: '$' name_in_namespace '<' $@71 type_declaration_no_options_list '>' $@72 optional_expr_list_in_braces  */
                                                                                                                                                                                                                                  {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 1100: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '[' ']'  */
                                                          {
        (yyvsp[-3].pTypeDecl)->removeDim = true;
        (yyval.pTypeDecl) = (yyvsp[-3].pTypeDecl);
    }
    break;

  case 1101: /* type_declaration_no_options_no_dim: type_declaration_no_options "explicit"  */
                                                           {
        (yyvsp[-1].pTypeDecl)->isExplicit = true;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 1102: /* type_declaration_no_options_no_dim: type_declaration_no_options "const"  */
                                                        {
        (yyvsp[-1].pTypeDecl)->constant = true;
        (yyvsp[-1].pTypeDecl)->removeConstant = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 1103: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' "const"  */
                                                            {
        (yyvsp[-2].pTypeDecl)->constant = false;
        (yyvsp[-2].pTypeDecl)->removeConstant = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1104: /* type_declaration_no_options_no_dim: type_declaration_no_options '&'  */
                                                  {
        (yyvsp[-1].pTypeDecl)->ref = true;
        (yyvsp[-1].pTypeDecl)->removeRef = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 1105: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '&'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->ref = false;
        (yyvsp[-2].pTypeDecl)->removeRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1106: /* type_declaration_no_options_no_dim: type_declaration_no_options '#'  */
                                                  {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->temporary = true;
    }
    break;

  case 1107: /* type_declaration_no_options_no_dim: type_declaration_no_options "implicit"  */
                                                           {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->implicit = true;
    }
    break;

  case 1108: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '#'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->temporary = false;
        (yyvsp[-2].pTypeDecl)->removeTemporary = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1109: /* type_declaration_no_options_no_dim: type_declaration_no_options "==" "const"  */
                                                               {
        (yyvsp[-2].pTypeDecl)->explicitConst = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1110: /* type_declaration_no_options_no_dim: type_declaration_no_options "==" '&'  */
                                                         {
        (yyvsp[-2].pTypeDecl)->explicitRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1111: /* type_declaration_no_options_no_dim: type_declaration_no_options '?'  */
                                                  {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),1,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 1112: /* $@73: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1113: /* $@74: %empty  */
                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 1114: /* type_declaration_no_options_no_dim: "smart_ptr" '<' $@73 type_declaration '>' $@74  */
                                                                                                                                                                    {
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->smartPtr = true;
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1115: /* type_declaration_no_options_no_dim: type_declaration_no_options "??"  */
                                                 {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),2,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 1116: /* $@75: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1117: /* $@76: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 1118: /* type_declaration_no_options_no_dim: "array" '<' $@75 type_declaration '>' $@76  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tArray, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1119: /* $@77: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1120: /* $@78: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 1121: /* type_declaration_no_options_no_dim: "table" '<' $@77 table_type_pair '>' $@78  */
                                                                                                                                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].aTypePair).firstType;
        (yyval.pTypeDecl)->secondType = (yyvsp[-2].aTypePair).secondType;
    }
    break;

  case 1122: /* $@79: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1123: /* $@80: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1124: /* type_declaration_no_options_no_dim: "iterator" '<' $@79 type_declaration '>' $@80  */
                                                                                                                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::tIterator, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1125: /* type_declaration_no_options_no_dim: "block"  */
                        {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 1126: /* $@81: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1127: /* $@82: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1128: /* type_declaration_no_options_no_dim: "block" '<' $@81 type_declaration '>' $@82  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1129: /* $@83: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1130: /* $@84: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1131: /* type_declaration_no_options_no_dim: "block" '<' $@83 optional_function_argument_list optional_function_type '>' $@84  */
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

  case 1132: /* type_declaration_no_options_no_dim: "function"  */
                           {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 1133: /* $@85: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1134: /* $@86: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 1135: /* type_declaration_no_options_no_dim: "function" '<' $@85 type_declaration '>' $@86  */
                                                                                                                                                                     {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1136: /* $@87: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1137: /* $@88: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 1138: /* type_declaration_no_options_no_dim: "function" '<' $@87 optional_function_argument_list optional_function_type '>' $@88  */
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

  case 1139: /* type_declaration_no_options_no_dim: "lambda"  */
                         {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 1140: /* $@89: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1141: /* $@90: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1142: /* type_declaration_no_options_no_dim: "lambda" '<' $@89 type_declaration '>' $@90  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 1143: /* $@91: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1144: /* $@92: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1145: /* type_declaration_no_options_no_dim: "lambda" '<' $@91 optional_function_argument_list optional_function_type '>' $@92  */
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

  case 1146: /* $@93: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1147: /* $@94: %empty  */
                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1148: /* type_declaration_no_options_no_dim: "tuple" '<' $@93 tuple_type_list '>' $@94  */
                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 1149: /* $@95: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1150: /* $@96: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 1151: /* type_declaration_no_options_no_dim: "variant" '<' $@95 variant_type_list '>' $@96  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 1152: /* type_declaration: type_declaration_no_options  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 1153: /* type_declaration: type_declaration '|' type_declaration_no_options  */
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

  case 1154: /* type_declaration: type_declaration '|' '#'  */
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

  case 1155: /* $@97: %empty  */
                   {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 1156: /* $@98: %empty  */
                                                                             {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTuple(atvname);
        }
    }
    break;

  case 1157: /* $@99: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTupleEntries(atvname);
        }
    }
    break;

  case 1158: /* $@100: %empty  */
                                                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTupleEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1159: /* tuple_alias_declaration: "tuple" $@97 optional_public_or_private_alias "name" optional_emit_semis $@98 '{' $@99 tuple_alias_type_list optional_semis $@100 '}'  */
          {
        auto vtype = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        vtype->alias = *(yyvsp[-8].s);
        vtype->at = tokAt(scanner,(yylsp[-8]));
        vtype->isPrivateAlias = !(yyvsp[-9].b);
        varDeclToTypeDecl(scanner, vtype, (yyvsp[-3].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-3].pVarDeclList));
        if ( !yyextra->g_Program->addAlias(vtype) ) {
            das2_yyerror(scanner,"type alias is already defined "+*(yyvsp[-8].s),tokAt(scanner,(yylsp[-8])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-8]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTuple((yyvsp[-8].s)->c_str(),atvname);
        }
        delete (yyvsp[-8].s);
    }
    break;

  case 1160: /* $@101: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 1161: /* $@102: %empty  */
                                                                             {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariant(atvname);
        }
    }
    break;

  case 1162: /* $@103: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariantEntries(atvname);
        }

    }
    break;

  case 1163: /* $@104: %empty  */
                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariantEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1164: /* variant_alias_declaration: "variant" $@101 optional_public_or_private_alias "name" optional_emit_semis $@102 '{' $@103 variant_alias_type_list optional_semis $@104 '}'  */
          {
        auto vtype = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        vtype->alias = *(yyvsp[-8].s);
        vtype->at = tokAt(scanner,(yylsp[-8]));
        vtype->isPrivateAlias = !(yyvsp[-9].b);
        varDeclToTypeDecl(scanner, vtype, (yyvsp[-3].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-3].pVarDeclList));
        if ( !yyextra->g_Program->addAlias(vtype) ) {
            das2_yyerror(scanner,"type alias is already defined "+*(yyvsp[-8].s),tokAt(scanner,(yylsp[-8])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-8]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariant((yyvsp[-8].s)->c_str(),atvname);
        }
        delete (yyvsp[-8].s);
    }
    break;

  case 1165: /* $@105: %empty  */
                      {
        yyextra->push_nesteds(DAS_EMIT_COMMA);
    }
    break;

  case 1166: /* $@106: %empty  */
                                                                                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfield(atvname);
        }
    }
    break;

  case 1167: /* $@107: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfieldEntries(atvname);
        }
    }
    break;

  case 1168: /* $@108: %empty  */
                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-7]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1169: /* bitfield_alias_declaration: "bitfield" $@105 optional_public_or_private_alias "name" bitfield_basic_type_declaration optional_emit_commas $@106 '{' $@107 bitfield_alias_bits optional_commas $@108 '}'  */
          {
        auto btype = new TypeDecl((yyvsp[-8].type), tokAt(scanner,(yyloc)));
        btype->alias = *(yyvsp[-9].s);
        btype->at = tokAt(scanner,(yylsp[-9]));
        btype->isPrivateAlias = !(yyvsp[-10].b);
        for ( auto & p : *(yyvsp[-3].pNameExprList) ) {
            if ( !get<1>(p) ) {
                btype->argNames.push_back(get<0>(p));
            }
        }
        auto maxBits = btype->maxBitfieldBits();
        if ( btype->argNames.size()>maxBits ) {
            das_yyerror(scanner,"only " + to_string(maxBits) + " different bits are allowed in a bitfield",tokAt(scanner,(yylsp[-9])),
                CompilationError::exceeds_bitfield);
        }
        for ( auto & p : *(yyvsp[-3].pNameExprList) ) {
            if ( get<1>(p) ) {
                ast_globalBitfieldConst ( scanner, btype, (yyvsp[-10].b), get<0>(p), get<1>(p) );
            }
        }
        if ( !yyextra->g_Program->addAlias(btype) ) {
            das2_yyerror(scanner,"type alias is already defined "+*(yyvsp[-9].s),tokAt(scanner,(yylsp[-9])),
                CompilationError::already_declared_type_alias);
        }
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-9]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfield((yyvsp[-9].s)->c_str(),atvname);
        }
        delete (yyvsp[-9].s);
        delete (yyvsp[-3].pNameExprList);
    }
    break;

  case 1170: /* make_decl: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1171: /* make_decl: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1172: /* make_decl: make_table_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1173: /* make_decl: make_table_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1174: /* make_decl: array_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1175: /* make_decl: table_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1176: /* make_decl: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1177: /* make_decl_no_bracket: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1178: /* make_decl_no_bracket: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1179: /* make_decl_no_bracket: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1180: /* make_decl_no_bracket: table_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1181: /* make_decl_no_bracket: make_table_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1182: /* make_struct_fields: "name" copy_or_move expr  */
                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1183: /* make_struct_fields: "name" ":=" expr  */
                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1184: /* make_struct_fields: make_struct_fields ',' "name" copy_or_move expr  */
                                                                           {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 1185: /* make_struct_fields: make_struct_fields ',' "name" ":=" expr  */
                                                                  {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 1186: /* make_struct_fields: "$f" '(' expr ')' copy_or_move expr  */
                                                                   {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1187: /* make_struct_fields: "$f" '(' expr ')' ":=" expr  */
                                                          {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1188: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' copy_or_move expr  */
                                                                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 1189: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' ":=" expr  */
                                                                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 1190: /* make_variant_dim: %empty  */
       {
        (yyval.pExpression) = ast_makeStructToMakeVariant(nullptr, LineInfo());
    }
    break;

  case 1191: /* make_variant_dim: make_struct_fields  */
                              {
        (yyval.pExpression) = ast_makeStructToMakeVariant((yyvsp[0].pMakeStruct), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 1192: /* make_struct_single: make_struct_fields optional_comma  */
                                               {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1193: /* make_struct_dim_list: '(' make_struct_fields ')'  */
                                        {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1194: /* make_struct_dim_list: make_struct_dim_list ',' '(' make_struct_fields ')'  */
                                                                     {
        ((ExprMakeStruct *) (yyvsp[-4].pExpression))->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-4].pExpression);
    }
    break;

  case 1195: /* make_struct_dim_decl: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1196: /* make_struct_dim_decl: make_struct_dim_list optional_comma  */
                                                 {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1197: /* optional_make_struct_dim_decl: make_struct_dim_decl  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1198: /* optional_make_struct_dim_decl: %empty  */
        {   (yyval.pExpression) = new ExprMakeStruct(); }
    break;

  case 1199: /* use_initializer: %empty  */
                            { (yyval.b) = true; }
    break;

  case 1200: /* use_initializer: "uninitialized"  */
                            { (yyval.b) = false; }
    break;

  case 1201: /* $@109: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1202: /* $@110: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 1203: /* make_struct_decl: "struct" '<' $@109 type_declaration_no_options '>' $@110 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                          {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1204: /* $@111: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1205: /* $@112: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1206: /* make_struct_decl: "class" '<' $@111 type_declaration_no_options '>' $@112 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                         {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceClass = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1207: /* $@113: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1208: /* $@114: %empty  */
                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 1209: /* make_struct_decl: "variant" '<' $@113 variant_type_list '>' $@114 '(' use_initializer make_variant_dim ')'  */
                                                                                                                                                                                                                      {
        auto mkt = new TypeDecl(Type::tVariant, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1210: /* $@115: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1211: /* $@116: %empty  */
                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1212: /* make_struct_decl: "variant" "type" '<' $@115 type_declaration_no_options '>' $@116 '(' use_initializer make_variant_dim ')'  */
                                                                                                                                                                                                                                        {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1213: /* $@117: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1214: /* $@118: %empty  */
                                                                                                                                        { yyextra->das_arrow_depth --; }
    break;

  case 1215: /* make_struct_decl: "default" '<' $@117 type_declaration_no_options '>' $@118 use_initializer  */
                                                                                                                                                                                               {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->makeType = (yyvsp[-3].pTypeDecl);
        msd->useInitializer = (yyvsp[0].b);
        msd->alwaysUseInitializer = true;
        (yyval.pExpression) = msd;
    }
    break;

  case 1216: /* make_tuple_call: "tuple" '(' expr_list optional_comma ')'  */
                                                                    {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mkt->values = sequenceToList((yyvsp[-2].pExpression));
        mkt->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = mkt;
    }
    break;

  case 1217: /* $@119: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1218: /* $@120: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1219: /* make_tuple_call: "tuple" '<' $@119 tuple_type_list '>' $@120 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                     {
        auto mkt = new TypeDecl(Type::tTuple, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceTuple = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1220: /* make_dim_decl: '[' optional_expr_list ']'  */
                                                  {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
            mka->gen2 = true;
            auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
            tam->arguments.push_back(mka);
            (yyval.pExpression) = tam;
        } else {
            auto mks = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            mks->makeType = new TypeDecl(Type::tArray, mks->at);
            mks->makeType->firstType = new TypeDecl(Type::autoinfer, mks->at);
            mks->useInitializer = true;
            mks->alwaysUseInitializer = true;
            (yyval.pExpression) = mks;
        }
    }
    break;

  case 1221: /* $@121: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1222: /* $@122: %empty  */
                                                                                                                                                 { yyextra->das_arrow_depth --; }
    break;

  case 1223: /* make_dim_decl: "array" "struct" '<' $@121 type_declaration_no_options '>' $@122 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                    {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1224: /* $@123: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1225: /* $@124: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1226: /* make_dim_decl: "array" "tuple" '<' $@123 tuple_type_list '>' $@124 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                         {
        auto mkt = new TypeDecl(Type::tTuple, tokAt(scanner,(yylsp[-10])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-6].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-6].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceTuple = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1227: /* $@125: %empty  */
                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1228: /* $@126: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 1229: /* make_dim_decl: "array" "variant" '<' $@125 variant_type_list '>' $@126 '(' make_variant_dim ')'  */
                                                                                                                                                                                                          {
        auto mkt = new TypeDecl(Type::tVariant, tokAt(scanner,(yylsp[-9])));
        varDeclToTypeDecl(scanner, mkt, (yyvsp[-5].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-5].pVarDeclList));
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = mkt;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1230: /* make_dim_decl: "array" '(' expr_list optional_comma ')'  */
                                                                   {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
        tam->arguments.push_back(mka);
        (yyval.pExpression) = tam;
    }
    break;

  case 1231: /* $@127: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1232: /* $@128: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1233: /* make_dim_decl: "array" '<' $@127 type_declaration_no_options '>' $@128 '(' optional_expr_list ')'  */
                                                                                                                                                                                                            {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = (yyvsp[-5].pTypeDecl);
            mka->gen2 = true;
            auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_array_move");
            tam->arguments.push_back(mka);
            (yyval.pExpression) = tam;
        } else {
            auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            msd->makeType = new TypeDecl(Type::tArray, msd->at);
            msd->makeType->firstType = (yyvsp[-5].pTypeDecl);
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1234: /* make_dim_decl: "fixed_array" '(' expr_list optional_comma ')'  */
                                                                         {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1235: /* $@129: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1236: /* $@130: %empty  */
                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1237: /* make_dim_decl: "fixed_array" '<' $@129 type_declaration_no_options '>' $@130 '(' expr_list optional_comma ')'  */
                                                                                                                                                                                                                        {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = (yyvsp[-6].pTypeDecl);
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1238: /* expr_map_tuple_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1239: /* expr_map_tuple_list: expr_map_tuple_list ',' expr  */
                                                      {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 1240: /* push_table_nesting: %empty  */
                    {
        yyextra->das_nested_parentheses ++;
    }
    break;

  case 1241: /* make_table_decl: '{' push_table_nesting optional_emit_semis optional_expr_map_tuple_list '}'  */
                                                                                                     {
        yyextra->das_nested_parentheses --;
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
            mka->gen2 = true;
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto mks = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            mks->makeType = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
            mks->makeType->firstType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
            mks->makeType->secondType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
            mks->useInitializer = true;
            mks->alwaysUseInitializer = true;
            (yyval.pExpression) = mks;
        }
    }
    break;

  case 1242: /* make_table_call: "table" '(' expr_map_tuple_list optional_comma ')'  */
                                                                             {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_table_move");
        ttm->arguments.push_back(mka);
        (yyval.pExpression) = ttm;
    }
    break;

  case 1243: /* make_table_call: "table" '<' type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                 {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = (yyvsp[-4].pTypeDecl);
            mka->gen2 = true;
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            msd->makeType = new TypeDecl(Type::tTable, msd->at);
            msd->makeType->firstType = (yyvsp[-4].pTypeDecl);
            msd->makeType->secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yylsp[-6])));
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1244: /* make_table_call: "table" '<' type_declaration_no_options c_or_s type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                                                             {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
            mka->makeType->argTypes.push_back((yyvsp[-6].pTypeDecl));
            mka->makeType->argTypes.push_back((yyvsp[-4].pTypeDecl));
            mka->gen2 = true;
            auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_table_move");
            ttm->arguments.push_back(mka);
            (yyval.pExpression) = ttm;
        } else {
            auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            msd->makeType = new TypeDecl(Type::tTable, msd->at);
            msd->makeType->firstType = (yyvsp[-6].pTypeDecl);
            msd->makeType->secondType = (yyvsp[-4].pTypeDecl);
            msd->useInitializer = true;
            msd->alwaysUseInitializer = true;
            (yyval.pExpression) = msd;
        }
    }
    break;

  case 1245: /* comprehension_element: expr  */
                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1246: /* comprehension_element: "<-" expr  */
                                { (yyval.pExpression) = ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yyloc))); }
    break;

  case 1247: /* array_comprehension_where: %empty  */
                                    { (yyval.pExpression) = nullptr; }
    break;

  case 1248: /* array_comprehension_where: ';' "where" expr  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1249: /* optional_comma: %empty  */
                { (yyval.b) = false; }
    break;

  case 1250: /* optional_comma: ','  */
                { (yyval.b) = true; }
    break;

  case 1251: /* table_comprehension: '[' "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' comprehension_element array_comprehension_where ']'  */
                                                                                                                                                                                    {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yyloc)),tokRangeAt(scanner,(yylsp[-9]),(yylsp[-4])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,false);
    }
    break;

  case 1252: /* table_comprehension: '[' "iterator" "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' expr array_comprehension_where ']'  */
                                                                                                                                                                                {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yyloc)),tokRangeAt(scanner,(yylsp[-9]),(yylsp[-4])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),true,false);
    }
    break;

  case 1253: /* array_comprehension: '{' push_table_nesting optional_emit_semis "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' comprehension_element array_comprehension_where '}'  */
                                                                                                                                                                                                                           {
        yyextra->das_nested_parentheses --;
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yyloc)),tokRangeAt(scanner,(yylsp[-9]),(yylsp[-4])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,true);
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
  yytoken = yychar == DAS2_YYEMPTY ? YYSYMBOL_YYEMPTY : YYTRANSLATE (yychar);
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

      if (yychar <= DAS2_YYEOF)
        {
          /* Return failure if at end of input.  */
          if (yychar == DAS2_YYEOF)
            YYABORT;
        }
      else
        {
          yydestruct ("Error: discarding",
                      yytoken, &yylval, &yylloc, scanner);
          yychar = DAS2_YYEMPTY;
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
  if (yychar != DAS2_YYEMPTY)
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



void das2_yyfatalerror ( DAS2_YYLTYPE * lloc, yyscan_t scanner, const string & error, CompilationError cerr ) {
    yyextra->g_Program->error(error,"","",LineInfo(yyextra->g_FileAccessStack.back(),
        lloc->first_column,lloc->first_line,lloc->last_column,lloc->last_line),cerr);
}

// a keyword where the grammar wanted a name is the usual shape behind "unexpected <word>, expecting ... name":
// the word is bison's token text, so the note names it as the reserved word it is
static string das2_reservedWordNote ( const string & error ) {
    const char * prefix = "unexpected ";
    auto at = error.find(prefix);
    if ( at==string::npos ) return "";
    auto expecting = error.find("expecting", at);
    if ( expecting==string::npos ) return "";
    if ( error.find(" name", expecting)==string::npos ) return "";   // the expectation list wanted a name
    auto from = at + strlen(prefix);
    auto to = error.find(',', from);
    string tok = error.substr(from, to==string::npos ? string::npos : to-from);
    if ( tok.empty() || tok=="name" ) return "";   // "unexpected name" is an identifier out of place, not a keyword
    for ( char c : tok ) {   // "end of file", "$end", "'('", "integer constant" are not words; int2, float4, uint16 are
        if ( !((c>='a' && c<='z') || (c>='0' && c<='9') || c=='_') ) return "";
    }
    return " - '" + tok + "' is a reserved word and cannot be used as a name";
}

void das2_yyerror ( DAS2_YYLTYPE * lloc, yyscan_t scanner, const string & error ) {
    if ( !yyextra->das_suppress_errors ) {
        yyextra->g_Program->error(error + das2_reservedWordNote(error),"","",LineInfo(yyextra->g_FileAccessStack.back(),
            lloc->first_column,lloc->first_line,lloc->last_column,lloc->last_line),
                CompilationError::invalid_expression);
    }
}

LineInfo tokAt ( yyscan_t scanner, const struct DAS2_YYLTYPE & li ) {
    return LineInfo(yyextra->g_FileAccessStack.back(),
        li.first_column,li.first_line,
        li.last_column,li.last_line);
}

LineInfo tokRangeAt ( yyscan_t scanner, const struct DAS2_YYLTYPE & li, const struct DAS2_YYLTYPE & lie ) {
    return LineInfo(yyextra->g_FileAccessStack.back(),
        li.first_column,li.first_line,
        lie.last_column,lie.last_line);
}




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
  YYSYMBOL_require_module_name = 283,      /* require_module_name  */
  YYSYMBOL_optional_require_guard = 284,   /* optional_require_guard  */
  YYSYMBOL_require_module = 285,           /* require_module  */
  YYSYMBOL_is_public_module = 286,         /* is_public_module  */
  YYSYMBOL_expect_declaration = 287,       /* expect_declaration  */
  YYSYMBOL_expect_list = 288,              /* expect_list  */
  YYSYMBOL_expect_error = 289,             /* expect_error  */
  YYSYMBOL_expression_label = 290,         /* expression_label  */
  YYSYMBOL_expression_goto = 291,          /* expression_goto  */
  YYSYMBOL_elif_or_static_elif = 292,      /* elif_or_static_elif  */
  YYSYMBOL_emit_semis = 293,               /* emit_semis  */
  YYSYMBOL_optional_emit_semis = 294,      /* optional_emit_semis  */
  YYSYMBOL_expression_else = 295,          /* expression_else  */
  YYSYMBOL_expression_final_else = 296,    /* expression_final_else  */
  YYSYMBOL_297_3 = 297,                    /* $@3  */
  YYSYMBOL_expression_elifs = 298,         /* expression_elifs  */
  YYSYMBOL_299_4 = 299,                    /* $@4  */
  YYSYMBOL_if_or_static_if = 300,          /* if_or_static_if  */
  YYSYMBOL_expression_else_one_liner = 301, /* expression_else_one_liner  */
  YYSYMBOL_expression_if_one_liner = 302,  /* expression_if_one_liner  */
  YYSYMBOL_semis = 303,                    /* semis  */
  YYSYMBOL_optional_semis = 304,           /* optional_semis  */
  YYSYMBOL_expression_if_block = 305,      /* expression_if_block  */
  YYSYMBOL_306_5 = 306,                    /* $@5  */
  YYSYMBOL_307_6 = 307,                    /* $@6  */
  YYSYMBOL_308_7 = 308,                    /* $@7  */
  YYSYMBOL_expression_else_block = 309,    /* expression_else_block  */
  YYSYMBOL_310_8 = 310,                    /* $@8  */
  YYSYMBOL_311_9 = 311,                    /* $@9  */
  YYSYMBOL_312_10 = 312,                   /* $@10  */
  YYSYMBOL_expression_if_then_else = 313,  /* expression_if_then_else  */
  YYSYMBOL_314_11 = 314,                   /* $@11  */
  YYSYMBOL_315_12 = 315,                   /* $@12  */
  YYSYMBOL_expression_if_then_else_oneliner = 316, /* expression_if_then_else_oneliner  */
  YYSYMBOL_for_variable_name_with_pos_list = 317, /* for_variable_name_with_pos_list  */
  YYSYMBOL_expression_for_loop = 318,      /* expression_for_loop  */
  YYSYMBOL_319_13 = 319,                   /* $@13  */
  YYSYMBOL_expression_unsafe = 320,        /* expression_unsafe  */
  YYSYMBOL_expression_while_loop = 321,    /* expression_while_loop  */
  YYSYMBOL_322_14 = 322,                   /* $@14  */
  YYSYMBOL_with_keyword_on = 323,          /* with_keyword_on  */
  YYSYMBOL_expression_with = 324,          /* expression_with  */
  YYSYMBOL_expression_with_alias = 325,    /* expression_with_alias  */
  YYSYMBOL_annotation_argument_value = 326, /* annotation_argument_value  */
  YYSYMBOL_annotation_argument_value_list = 327, /* annotation_argument_value_list  */
  YYSYMBOL_annotation_argument_name = 328, /* annotation_argument_name  */
  YYSYMBOL_annotation_argument = 329,      /* annotation_argument  */
  YYSYMBOL_annotation_argument_list = 330, /* annotation_argument_list  */
  YYSYMBOL_metadata_argument_list = 331,   /* metadata_argument_list  */
  YYSYMBOL_optional_for_annotations = 332, /* optional_for_annotations  */
  YYSYMBOL_annotation_declaration_name = 333, /* annotation_declaration_name  */
  YYSYMBOL_annotation_declaration_basic = 334, /* annotation_declaration_basic  */
  YYSYMBOL_annotation_declaration = 335,   /* annotation_declaration  */
  YYSYMBOL_annotation_list = 336,          /* annotation_list  */
  YYSYMBOL_optional_annotation_list = 337, /* optional_annotation_list  */
  YYSYMBOL_optional_annotation_list_with_emit_semis = 338, /* optional_annotation_list_with_emit_semis  */
  YYSYMBOL_optional_function_argument_list = 339, /* optional_function_argument_list  */
  YYSYMBOL_optional_function_type = 340,   /* optional_function_type  */
  YYSYMBOL_function_name = 341,            /* function_name  */
  YYSYMBOL_das_type_name = 342,            /* das_type_name  */
  YYSYMBOL_optional_template = 343,        /* optional_template  */
  YYSYMBOL_global_function_declaration = 344, /* global_function_declaration  */
  YYSYMBOL_optional_public_or_private_function = 345, /* optional_public_or_private_function  */
  YYSYMBOL_function_declaration_header = 346, /* function_declaration_header  */
  YYSYMBOL_function_declaration = 347,     /* function_declaration  */
  YYSYMBOL_348_15 = 348,                   /* $@15  */
  YYSYMBOL_expression_block_finally = 349, /* expression_block_finally  */
  YYSYMBOL_350_16 = 350,                   /* $@16  */
  YYSYMBOL_351_17 = 351,                   /* $@17  */
  YYSYMBOL_expression_block = 352,         /* expression_block  */
  YYSYMBOL_353_18 = 353,                   /* $@18  */
  YYSYMBOL_354_19 = 354,                   /* $@19  */
  YYSYMBOL_expr_call_pipe_no_bracket = 355, /* expr_call_pipe_no_bracket  */
  YYSYMBOL_expression_any = 356,           /* expression_any  */
  YYSYMBOL_357_20 = 357,                   /* $@20  */
  YYSYMBOL_358_21 = 358,                   /* $@21  */
  YYSYMBOL_expressions = 359,              /* expressions  */
  YYSYMBOL_optional_expr_list = 360,       /* optional_expr_list  */
  YYSYMBOL_optional_expr_map_tuple_list = 361, /* optional_expr_map_tuple_list  */
  YYSYMBOL_type_declaration_no_options_list = 362, /* type_declaration_no_options_list  */
  YYSYMBOL_name_in_namespace = 363,        /* name_in_namespace  */
  YYSYMBOL_expression_delete = 364,        /* expression_delete  */
  YYSYMBOL_new_type_declaration = 365,     /* new_type_declaration  */
  YYSYMBOL_366_22 = 366,                   /* $@22  */
  YYSYMBOL_367_23 = 367,                   /* $@23  */
  YYSYMBOL_expr_new = 368,                 /* expr_new  */
  YYSYMBOL_expression_break = 369,         /* expression_break  */
  YYSYMBOL_expression_continue = 370,      /* expression_continue  */
  YYSYMBOL_expression_return = 371,        /* expression_return  */
  YYSYMBOL_expression_yield = 372,         /* expression_yield  */
  YYSYMBOL_expression_try_catch = 373,     /* expression_try_catch  */
  YYSYMBOL_kwd_let_var_or_nothing = 374,   /* kwd_let_var_or_nothing  */
  YYSYMBOL_kwd_let = 375,                  /* kwd_let  */
  YYSYMBOL_optional_in_scope = 376,        /* optional_in_scope  */
  YYSYMBOL_tuple_expansion = 377,          /* tuple_expansion  */
  YYSYMBOL_tuple_expansion_variable_declaration = 378, /* tuple_expansion_variable_declaration  */
  YYSYMBOL_expression_let = 379,           /* expression_let  */
  YYSYMBOL_expr_cast = 380,                /* expr_cast  */
  YYSYMBOL_381_24 = 381,                   /* $@24  */
  YYSYMBOL_382_25 = 382,                   /* $@25  */
  YYSYMBOL_383_26 = 383,                   /* $@26  */
  YYSYMBOL_384_27 = 384,                   /* $@27  */
  YYSYMBOL_385_28 = 385,                   /* $@28  */
  YYSYMBOL_386_29 = 386,                   /* $@29  */
  YYSYMBOL_expr_type_decl = 387,           /* expr_type_decl  */
  YYSYMBOL_388_30 = 388,                   /* $@30  */
  YYSYMBOL_389_31 = 389,                   /* $@31  */
  YYSYMBOL_expr_type_info = 390,           /* expr_type_info  */
  YYSYMBOL_expr_list = 391,                /* expr_list  */
  YYSYMBOL_block_or_simple_block = 392,    /* block_or_simple_block  */
  YYSYMBOL_block_or_lambda = 393,          /* block_or_lambda  */
  YYSYMBOL_capture_entry = 394,            /* capture_entry  */
  YYSYMBOL_capture_list = 395,             /* capture_list  */
  YYSYMBOL_optional_capture_list = 396,    /* optional_capture_list  */
  YYSYMBOL_expr_full_block = 397,          /* expr_full_block  */
  YYSYMBOL_expr_full_block_assumed_piped = 398, /* expr_full_block_assumed_piped  */
  YYSYMBOL_expr_numeric_const = 399,       /* expr_numeric_const  */
  YYSYMBOL_expr_assign_no_bracket = 400,   /* expr_assign_no_bracket  */
  YYSYMBOL_expr_named_call = 401,          /* expr_named_call  */
  YYSYMBOL_expr_method_call_no_bracket = 402, /* expr_method_call_no_bracket  */
  YYSYMBOL_func_addr_name = 403,           /* func_addr_name  */
  YYSYMBOL_func_addr_expr = 404,           /* func_addr_expr  */
  YYSYMBOL_405_32 = 405,                   /* $@32  */
  YYSYMBOL_406_33 = 406,                   /* $@33  */
  YYSYMBOL_407_34 = 407,                   /* $@34  */
  YYSYMBOL_408_35 = 408,                   /* $@35  */
  YYSYMBOL_expr_field_no_bracket = 409,    /* expr_field_no_bracket  */
  YYSYMBOL_410_36 = 410,                   /* $@36  */
  YYSYMBOL_411_37 = 411,                   /* $@37  */
  YYSYMBOL_expr_call = 412,                /* expr_call  */
  YYSYMBOL_expr = 413,                     /* expr  */
  YYSYMBOL_expr_no_bracket = 414,          /* expr_no_bracket  */
  YYSYMBOL_415_38 = 415,                   /* $@38  */
  YYSYMBOL_416_39 = 416,                   /* $@39  */
  YYSYMBOL_417_40 = 417,                   /* $@40  */
  YYSYMBOL_418_41 = 418,                   /* $@41  */
  YYSYMBOL_419_42 = 419,                   /* $@42  */
  YYSYMBOL_420_43 = 420,                   /* $@43  */
  YYSYMBOL_421_44 = 421,                   /* $@44  */
  YYSYMBOL_422_45 = 422,                   /* $@45  */
  YYSYMBOL_423_46 = 423,                   /* $@46  */
  YYSYMBOL_424_47 = 424,                   /* $@47  */
  YYSYMBOL_425_48 = 425,                   /* $@48  */
  YYSYMBOL_426_49 = 426,                   /* $@49  */
  YYSYMBOL_427_50 = 427,                   /* $@50  */
  YYSYMBOL_428_51 = 428,                   /* $@51  */
  YYSYMBOL_expr_generator = 429,           /* expr_generator  */
  YYSYMBOL_expr_mtag_no_bracket = 430,     /* expr_mtag_no_bracket  */
  YYSYMBOL_optional_field_annotation = 431, /* optional_field_annotation  */
  YYSYMBOL_optional_override = 432,        /* optional_override  */
  YYSYMBOL_optional_constant = 433,        /* optional_constant  */
  YYSYMBOL_optional_public_or_private_member_variable = 434, /* optional_public_or_private_member_variable  */
  YYSYMBOL_optional_static_member_variable = 435, /* optional_static_member_variable  */
  YYSYMBOL_structure_variable_declaration = 436, /* structure_variable_declaration  */
  YYSYMBOL_struct_variable_declaration_list = 437, /* struct_variable_declaration_list  */
  YYSYMBOL_438_52 = 438,                   /* $@52  */
  YYSYMBOL_439_53 = 439,                   /* $@53  */
  YYSYMBOL_440_54 = 440,                   /* $@54  */
  YYSYMBOL_function_argument_declaration_no_type = 441, /* function_argument_declaration_no_type  */
  YYSYMBOL_function_argument_declaration_type = 442, /* function_argument_declaration_type  */
  YYSYMBOL_function_argument_list = 443,   /* function_argument_list  */
  YYSYMBOL_tuple_type = 444,               /* tuple_type  */
  YYSYMBOL_tuple_type_list = 445,          /* tuple_type_list  */
  YYSYMBOL_tuple_alias_type_list = 446,    /* tuple_alias_type_list  */
  YYSYMBOL_variant_type = 447,             /* variant_type  */
  YYSYMBOL_variant_type_list = 448,        /* variant_type_list  */
  YYSYMBOL_variant_alias_type_list = 449,  /* variant_alias_type_list  */
  YYSYMBOL_copy_or_move = 450,             /* copy_or_move  */
  YYSYMBOL_variable_declaration_no_type = 451, /* variable_declaration_no_type  */
  YYSYMBOL_variable_declaration_type = 452, /* variable_declaration_type  */
  YYSYMBOL_variable_declaration = 453,     /* variable_declaration  */
  YYSYMBOL_copy_or_move_or_clone = 454,    /* copy_or_move_or_clone  */
  YYSYMBOL_optional_ref = 455,             /* optional_ref  */
  YYSYMBOL_let_variable_name_with_pos_list = 456, /* let_variable_name_with_pos_list  */
  YYSYMBOL_global_let_variable_name_with_pos_list = 457, /* global_let_variable_name_with_pos_list  */
  YYSYMBOL_variable_declaration_list = 458, /* variable_declaration_list  */
  YYSYMBOL_let_variable_declaration = 459, /* let_variable_declaration  */
  YYSYMBOL_global_let_variable_declaration = 460, /* global_let_variable_declaration  */
  YYSYMBOL_optional_shared = 461,          /* optional_shared  */
  YYSYMBOL_optional_public_or_private_variable = 462, /* optional_public_or_private_variable  */
  YYSYMBOL_global_variable_declaration_list = 463, /* global_variable_declaration_list  */
  YYSYMBOL_464_55 = 464,                   /* $@55  */
  YYSYMBOL_global_let = 465,               /* global_let  */
  YYSYMBOL_466_56 = 466,                   /* $@56  */
  YYSYMBOL_enum_expression = 467,          /* enum_expression  */
  YYSYMBOL_commas = 468,                   /* commas  */
  YYSYMBOL_enum_list = 469,                /* enum_list  */
  YYSYMBOL_optional_public_or_private_alias = 470, /* optional_public_or_private_alias  */
  YYSYMBOL_single_alias = 471,             /* single_alias  */
  YYSYMBOL_472_57 = 472,                   /* $@57  */
  YYSYMBOL_alias_declaration = 473,        /* alias_declaration  */
  YYSYMBOL_distinct_alias = 474,           /* distinct_alias  */
  YYSYMBOL_475_58 = 475,                   /* $@58  */
  YYSYMBOL_optional_public_or_private_enum = 476, /* optional_public_or_private_enum  */
  YYSYMBOL_enum_name = 477,                /* enum_name  */
  YYSYMBOL_optional_enum_basic_type_declaration = 478, /* optional_enum_basic_type_declaration  */
  YYSYMBOL_optional_commas = 479,          /* optional_commas  */
  YYSYMBOL_emit_commas = 480,              /* emit_commas  */
  YYSYMBOL_optional_emit_commas = 481,     /* optional_emit_commas  */
  YYSYMBOL_enum_declaration = 482,         /* enum_declaration  */
  YYSYMBOL_483_59 = 483,                   /* $@59  */
  YYSYMBOL_484_60 = 484,                   /* $@60  */
  YYSYMBOL_485_61 = 485,                   /* $@61  */
  YYSYMBOL_optional_structure_parent = 486, /* optional_structure_parent  */
  YYSYMBOL_optional_sealed = 487,          /* optional_sealed  */
  YYSYMBOL_structure_name = 488,           /* structure_name  */
  YYSYMBOL_class_or_struct = 489,          /* class_or_struct  */
  YYSYMBOL_optional_public_or_private_structure = 490, /* optional_public_or_private_structure  */
  YYSYMBOL_optional_struct_variable_declaration_list = 491, /* optional_struct_variable_declaration_list  */
  YYSYMBOL_structure_declaration = 492,    /* structure_declaration  */
  YYSYMBOL_493_62 = 493,                   /* $@62  */
  YYSYMBOL_494_63 = 494,                   /* $@63  */
  YYSYMBOL_495_64 = 495,                   /* $@64  */
  YYSYMBOL_variable_name_with_pos_list = 496, /* variable_name_with_pos_list  */
  YYSYMBOL_basic_type_declaration = 497,   /* basic_type_declaration  */
  YYSYMBOL_enum_basic_type_declaration = 498, /* enum_basic_type_declaration  */
  YYSYMBOL_structure_type_declaration = 499, /* structure_type_declaration  */
  YYSYMBOL_auto_type_declaration = 500,    /* auto_type_declaration  */
  YYSYMBOL_bitfield_bits = 501,            /* bitfield_bits  */
  YYSYMBOL_bitfield_alias_bits = 502,      /* bitfield_alias_bits  */
  YYSYMBOL_bitfield_basic_type_declaration = 503, /* bitfield_basic_type_declaration  */
  YYSYMBOL_bitfield_type_declaration = 504, /* bitfield_type_declaration  */
  YYSYMBOL_505_65 = 505,                   /* $@65  */
  YYSYMBOL_506_66 = 506,                   /* $@66  */
  YYSYMBOL_c_or_s = 507,                   /* c_or_s  */
  YYSYMBOL_table_type_pair = 508,          /* table_type_pair  */
  YYSYMBOL_dim_list = 509,                 /* dim_list  */
  YYSYMBOL_type_declaration_no_options = 510, /* type_declaration_no_options  */
  YYSYMBOL_optional_expr_list_in_braces = 511, /* optional_expr_list_in_braces  */
  YYSYMBOL_type_declaration_no_options_no_dim = 512, /* type_declaration_no_options_no_dim  */
  YYSYMBOL_513_67 = 513,                   /* $@67  */
  YYSYMBOL_514_68 = 514,                   /* $@68  */
  YYSYMBOL_515_69 = 515,                   /* $@69  */
  YYSYMBOL_516_70 = 516,                   /* $@70  */
  YYSYMBOL_517_71 = 517,                   /* $@71  */
  YYSYMBOL_518_72 = 518,                   /* $@72  */
  YYSYMBOL_519_73 = 519,                   /* $@73  */
  YYSYMBOL_520_74 = 520,                   /* $@74  */
  YYSYMBOL_521_75 = 521,                   /* $@75  */
  YYSYMBOL_522_76 = 522,                   /* $@76  */
  YYSYMBOL_523_77 = 523,                   /* $@77  */
  YYSYMBOL_524_78 = 524,                   /* $@78  */
  YYSYMBOL_525_79 = 525,                   /* $@79  */
  YYSYMBOL_526_80 = 526,                   /* $@80  */
  YYSYMBOL_527_81 = 527,                   /* $@81  */
  YYSYMBOL_528_82 = 528,                   /* $@82  */
  YYSYMBOL_529_83 = 529,                   /* $@83  */
  YYSYMBOL_530_84 = 530,                   /* $@84  */
  YYSYMBOL_531_85 = 531,                   /* $@85  */
  YYSYMBOL_532_86 = 532,                   /* $@86  */
  YYSYMBOL_533_87 = 533,                   /* $@87  */
  YYSYMBOL_534_88 = 534,                   /* $@88  */
  YYSYMBOL_535_89 = 535,                   /* $@89  */
  YYSYMBOL_536_90 = 536,                   /* $@90  */
  YYSYMBOL_537_91 = 537,                   /* $@91  */
  YYSYMBOL_538_92 = 538,                   /* $@92  */
  YYSYMBOL_539_93 = 539,                   /* $@93  */
  YYSYMBOL_540_94 = 540,                   /* $@94  */
  YYSYMBOL_541_95 = 541,                   /* $@95  */
  YYSYMBOL_542_96 = 542,                   /* $@96  */
  YYSYMBOL_type_declaration = 543,         /* type_declaration  */
  YYSYMBOL_tuple_alias_declaration = 544,  /* tuple_alias_declaration  */
  YYSYMBOL_545_97 = 545,                   /* $@97  */
  YYSYMBOL_546_98 = 546,                   /* $@98  */
  YYSYMBOL_547_99 = 547,                   /* $@99  */
  YYSYMBOL_548_100 = 548,                  /* $@100  */
  YYSYMBOL_variant_alias_declaration = 549, /* variant_alias_declaration  */
  YYSYMBOL_550_101 = 550,                  /* $@101  */
  YYSYMBOL_551_102 = 551,                  /* $@102  */
  YYSYMBOL_552_103 = 552,                  /* $@103  */
  YYSYMBOL_553_104 = 553,                  /* $@104  */
  YYSYMBOL_bitfield_alias_declaration = 554, /* bitfield_alias_declaration  */
  YYSYMBOL_555_105 = 555,                  /* $@105  */
  YYSYMBOL_556_106 = 556,                  /* $@106  */
  YYSYMBOL_557_107 = 557,                  /* $@107  */
  YYSYMBOL_558_108 = 558,                  /* $@108  */
  YYSYMBOL_make_decl = 559,                /* make_decl  */
  YYSYMBOL_make_decl_no_bracket = 560,     /* make_decl_no_bracket  */
  YYSYMBOL_make_struct_fields = 561,       /* make_struct_fields  */
  YYSYMBOL_make_variant_dim = 562,         /* make_variant_dim  */
  YYSYMBOL_make_struct_single = 563,       /* make_struct_single  */
  YYSYMBOL_make_struct_dim_list = 564,     /* make_struct_dim_list  */
  YYSYMBOL_make_struct_dim_decl = 565,     /* make_struct_dim_decl  */
  YYSYMBOL_optional_make_struct_dim_decl = 566, /* optional_make_struct_dim_decl  */
  YYSYMBOL_use_initializer = 567,          /* use_initializer  */
  YYSYMBOL_make_struct_decl = 568,         /* make_struct_decl  */
  YYSYMBOL_569_109 = 569,                  /* $@109  */
  YYSYMBOL_570_110 = 570,                  /* $@110  */
  YYSYMBOL_571_111 = 571,                  /* $@111  */
  YYSYMBOL_572_112 = 572,                  /* $@112  */
  YYSYMBOL_573_113 = 573,                  /* $@113  */
  YYSYMBOL_574_114 = 574,                  /* $@114  */
  YYSYMBOL_575_115 = 575,                  /* $@115  */
  YYSYMBOL_576_116 = 576,                  /* $@116  */
  YYSYMBOL_577_117 = 577,                  /* $@117  */
  YYSYMBOL_578_118 = 578,                  /* $@118  */
  YYSYMBOL_make_tuple_call = 579,          /* make_tuple_call  */
  YYSYMBOL_580_119 = 580,                  /* $@119  */
  YYSYMBOL_581_120 = 581,                  /* $@120  */
  YYSYMBOL_make_dim_decl = 582,            /* make_dim_decl  */
  YYSYMBOL_583_121 = 583,                  /* $@121  */
  YYSYMBOL_584_122 = 584,                  /* $@122  */
  YYSYMBOL_585_123 = 585,                  /* $@123  */
  YYSYMBOL_586_124 = 586,                  /* $@124  */
  YYSYMBOL_587_125 = 587,                  /* $@125  */
  YYSYMBOL_588_126 = 588,                  /* $@126  */
  YYSYMBOL_589_127 = 589,                  /* $@127  */
  YYSYMBOL_590_128 = 590,                  /* $@128  */
  YYSYMBOL_591_129 = 591,                  /* $@129  */
  YYSYMBOL_592_130 = 592,                  /* $@130  */
  YYSYMBOL_expr_map_tuple_list = 593,      /* expr_map_tuple_list  */
  YYSYMBOL_push_table_nesting = 594,       /* push_table_nesting  */
  YYSYMBOL_make_table_decl = 595,          /* make_table_decl  */
  YYSYMBOL_make_table_call = 596,          /* make_table_call  */
  YYSYMBOL_comprehension_element = 597,    /* comprehension_element  */
  YYSYMBOL_array_comprehension_where = 598, /* array_comprehension_where  */
  YYSYMBOL_optional_comma = 599,           /* optional_comma  */
  YYSYMBOL_table_comprehension = 600,      /* table_comprehension  */
  YYSYMBOL_array_comprehension = 601       /* array_comprehension  */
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
#define YYLAST   14596

/* YYNTOKENS -- Number of terminals.  */
#define YYNTOKENS  262
/* YYNNTS -- Number of nonterminals.  */
#define YYNNTS  340
/* YYNRULES -- Number of rules.  */
#define YYNRULES  1109
/* YYNSTATES -- Number of states.  */
#define YYNSTATES  1937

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
       0,   641,   641,   642,   647,   648,   649,   650,   651,   652,
     653,   654,   655,   656,   657,   658,   659,   663,   664,   668,
     669,   673,   679,   680,   681,   685,   686,   690,   691,   695,
     714,   715,   716,   717,   721,   722,   726,   727,   731,   732,
     732,   736,   739,   748,   763,   780,   785,   793,   793,   838,
     856,   860,   863,   867,   871,   875,   879,   885,   894,   895,
     899,   902,   905,   911,   912,   916,   920,   921,   925,   928,
     934,   940,   943,   949,   950,   954,   955,   959,   960,   964,
     977,   978,   978,   985,   986,   986,   996,   997,  1001,  1002,
    1008,  1009,  1010,  1011,  1012,  1016,  1017,  1021,  1022,  1026,
    1028,  1026,  1040,  1040,  1049,  1051,  1049,  1063,  1063,  1072,
    1074,  1072,  1085,  1092,  1099,  1104,  1113,  1121,  1127,  1131,
    1139,  1149,  1149,  1158,  1166,  1166,  1182,  1188,  1195,  1214,
    1218,  1225,  1226,  1227,  1228,  1229,  1230,  1231,  1232,  1233,
    1234,  1235,  1236,  1237,  1238,  1242,  1247,  1255,  1256,  1257,
    1258,  1262,  1263,  1264,  1265,  1266,  1267,  1268,  1269,  1270,
    1271,  1272,  1273,  1274,  1275,  1276,  1277,  1278,  1284,  1287,
    1293,  1296,  1302,  1305,  1308,  1314,  1315,  1316,  1317,  1321,
    1339,  1362,  1365,  1375,  1390,  1405,  1420,  1423,  1430,  1434,
    1441,  1442,  1446,  1447,  1451,  1452,  1453,  1457,  1461,  1465,
    1472,  1476,  1477,  1478,  1479,  1480,  1481,  1482,  1483,  1484,
    1485,  1486,  1487,  1488,  1489,  1490,  1491,  1492,  1493,  1494,
    1495,  1496,  1497,  1498,  1499,  1500,  1501,  1502,  1503,  1504,
    1505,  1506,  1507,  1508,  1509,  1510,  1511,  1512,  1513,  1514,
    1515,  1516,  1517,  1518,  1519,  1520,  1521,  1522,  1523,  1524,
    1525,  1526,  1527,  1528,  1529,  1530,  1531,  1532,  1533,  1534,
    1535,  1536,  1537,  1538,  1539,  1540,  1541,  1542,  1543,  1544,
    1545,  1546,  1547,  1548,  1549,  1550,  1551,  1552,  1553,  1554,
    1555,  1556,  1557,  1558,  1559,  1560,  1561,  1562,  1563,  1564,
    1565,  1569,  1570,  1571,  1572,  1573,  1574,  1575,  1576,  1577,
    1578,  1579,  1580,  1581,  1582,  1583,  1584,  1585,  1586,  1587,
    1588,  1589,  1590,  1591,  1592,  1593,  1594,  1595,  1596,  1597,
    1598,  1599,  1600,  1601,  1602,  1603,  1604,  1605,  1606,  1607,
    1608,  1609,  1610,  1611,  1612,  1613,  1614,  1615,  1616,  1617,
    1618,  1619,  1620,  1621,  1622,  1623,  1624,  1625,  1626,  1627,
    1628,  1629,  1630,  1631,  1632,  1636,  1637,  1641,  1660,  1661,
    1662,  1666,  1672,  1672,  1689,  1692,  1694,  1692,  1706,  1708,
    1706,  1723,  1743,  1763,  1783,  1795,  1796,  1797,  1798,  1799,
    1800,  1801,  1802,  1803,  1804,  1805,  1806,  1807,  1808,  1809,
    1810,  1811,  1812,  1813,  1814,  1816,  1814,  1831,  1836,  1842,
    1848,  1849,  1853,  1854,  1858,  1862,  1869,  1870,  1881,  1885,
    1888,  1896,  1896,  1896,  1899,  1905,  1908,  1912,  1916,  1923,
    1930,  1936,  1940,  1944,  1947,  1950,  1958,  1961,  1969,  1975,
    1976,  1977,  1981,  1982,  1986,  1987,  1991,  1996,  2004,  2011,
    2023,  2027,  2030,  2040,  2040,  2040,  2043,  2043,  2043,  2048,
    2048,  2048,  2056,  2056,  2056,  2062,  2072,  2083,  2098,  2101,
    2104,  2107,  2113,  2114,  2122,  2134,  2135,  2136,  2140,  2141,
    2142,  2143,  2144,  2148,  2153,  2161,  2162,  2166,  2173,  2177,
    2184,  2185,  2186,  2187,  2188,  2189,  2190,  2191,  2192,  2196,
    2197,  2198,  2199,  2200,  2201,  2202,  2203,  2204,  2205,  2206,
    2207,  2208,  2209,  2210,  2211,  2212,  2213,  2214,  2215,  2216,
    2217,  2218,  2219,  2220,  2221,  2225,  2231,  2238,  2250,  2256,
    2264,  2272,  2283,  2295,  2299,  2306,  2309,  2309,  2309,  2314,
    2314,  2314,  2327,  2331,  2335,  2339,  2345,  2353,  2359,  2367,
    2375,  2386,  2395,  2401,  2409,  2409,  2409,  2416,  2420,  2428,
    2436,  2444,  2448,  2451,  2459,  2460,  2461,  2468,  2469,  2470,
    2471,  2472,  2473,  2474,  2475,  2476,  2477,  2478,  2479,  2480,
    2481,  2482,  2483,  2484,  2485,  2486,  2487,  2488,  2489,  2490,
    2491,  2492,  2493,  2494,  2495,  2496,  2497,  2498,  2499,  2500,
    2501,  2502,  2503,  2509,  2510,  2511,  2512,  2513,  2528,  2537,
    2538,  2539,  2540,  2541,  2542,  2543,  2544,  2545,  2546,  2547,
    2548,  2549,  2550,  2551,  2551,  2551,  2559,  2560,  2561,  2566,
    2569,  2569,  2569,  2572,  2577,  2581,  2581,  2581,  2586,  2593,
    2599,  2603,  2603,  2603,  2608,  2611,  2617,  2617,  2617,  2624,
    2629,  2633,  2633,  2633,  2638,  2641,  2647,  2647,  2647,  2654,
    2659,  2660,  2661,  2662,  2663,  2664,  2665,  2666,  2667,  2669,
    2673,  2674,  2679,  2685,  2691,  2697,  2706,  2709,  2712,  2721,
    2722,  2723,  2724,  2725,  2726,  2727,  2731,  2735,  2739,  2743,
    2747,  2751,  2755,  2759,  2763,  2768,  2772,  2777,  2781,  2786,
    2793,  2794,  2798,  2799,  2800,  2804,  2805,  2809,  2810,  2811,
    2815,  2816,  2820,  2832,  2835,  2836,  2840,  2840,  2859,  2858,
    2873,  2872,  2889,  2901,  2910,  2920,  2921,  2922,  2923,  2924,
    2928,  2931,  2940,  2941,  2945,  2948,  2952,  2965,  2971,  2980,
    2981,  2985,  2988,  2992,  3005,  3006,  3010,  3015,  3020,  3028,
    3031,  3038,  3041,  3047,  3048,  3049,  3053,  3054,  3058,  3065,
    3070,  3079,  3085,  3089,  3100,  3107,  3116,  3119,  3122,  3129,
    3133,  3139,  3150,  3153,  3158,  3169,  3170,  3174,  3175,  3176,
    3180,  3183,  3186,  3186,  3206,  3209,  3209,  3227,  3232,  3240,
    3241,  3245,  3248,  3261,  3278,  3279,  3280,  3285,  3285,  3311,
    3312,  3319,  3319,  3341,  3342,  3343,  3347,  3357,  3360,  3366,
    3367,  3371,  3372,  3376,  3377,  3381,  3383,  3388,  3381,  3404,
    3405,  3409,  3410,  3414,  3420,  3421,  3422,  3423,  3427,  3428,
    3429,  3433,  3436,  3442,  3444,  3449,  3442,  3470,  3477,  3482,
    3491,  3497,  3501,  3512,  3513,  3514,  3515,  3516,  3517,  3518,
    3519,  3520,  3521,  3522,  3523,  3524,  3525,  3526,  3527,  3528,
    3529,  3530,  3531,  3532,  3533,  3534,  3535,  3536,  3537,  3538,
    3539,  3540,  3541,  3542,  3543,  3544,  3545,  3546,  3547,  3548,
    3549,  3550,  3551,  3552,  3553,  3554,  3555,  3556,  3557,  3558,
    3559,  3560,  3561,  3562,  3563,  3564,  3565,  3566,  3567,  3568,
    3569,  3570,  3571,  3572,  3573,  3574,  3575,  3576,  3577,  3581,
    3582,  3583,  3584,  3585,  3586,  3587,  3588,  3592,  3603,  3607,
    3614,  3625,  3632,  3638,  3647,  3652,  3662,  3672,  3682,  3695,
    3696,  3697,  3698,  3699,  3703,  3707,  3707,  3707,  3721,  3722,
    3726,  3731,  3738,  3741,  3744,  3747,  3753,  3756,  3770,  3771,
    3775,  3776,  3777,  3778,  3779,  3779,  3779,  3783,  3788,  3795,
    3802,  3802,  3802,  3809,  3809,  3809,  3816,  3820,  3824,  3829,
    3834,  3839,  3844,  3848,  3852,  3857,  3861,  3865,  3871,  3871,
    3871,  3877,  3885,  3885,  3885,  3890,  3890,  3890,  3896,  3896,
    3896,  3901,  3907,  3907,  3907,  3912,  3912,  3912,  3921,  3927,
    3927,  3927,  3932,  3932,  3932,  3941,  3947,  3947,  3947,  3952,
    3952,  3952,  3961,  3961,  3961,  3967,  3967,  3967,  3976,  3979,
    3990,  4006,  4008,  4013,  4018,  4006,  4044,  4046,  4051,  4057,
    4044,  4083,  4085,  4090,  4095,  4083,  4136,  4137,  4138,  4139,
    4140,  4141,  4142,  4146,  4147,  4148,  4149,  4150,  4154,  4161,
    4168,  4174,  4180,  4187,  4194,  4200,  4209,  4212,  4218,  4226,
    4231,  4238,  4243,  4249,  4250,  4254,  4255,  4259,  4259,  4259,
    4267,  4267,  4267,  4274,  4274,  4274,  4284,  4284,  4284,  4291,
    4291,  4291,  4301,  4307,  4307,  4307,  4320,  4338,  4338,  4338,
    4348,  4348,  4348,  4361,  4361,  4361,  4374,  4383,  4383,  4383,
    4401,  4408,  4408,  4408,  4418,  4421,  4432,  4438,  4460,  4468,
    4486,  4509,  4510,  4514,  4515,  4519,  4520,  4525,  4528,  4538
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
  "require_module_name", "optional_require_guard", "require_module",
  "is_public_module", "expect_declaration", "expect_list", "expect_error",
  "expression_label", "expression_goto", "elif_or_static_elif",
  "emit_semis", "optional_emit_semis", "expression_else",
  "expression_final_else", "$@3", "expression_elifs", "$@4",
  "if_or_static_if", "expression_else_one_liner",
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

#define YYPACT_NINF (-1764)

#define yypact_value_is_default(Yyn) \
  ((Yyn) == YYPACT_NINF)

#define YYTABLE_NINF (-1000)

#define yytable_value_is_error(Yyn) \
  ((Yyn) == YYTABLE_NINF)

/* YYPACT[STATE-NUM] -- Index in YYTABLE of the portion describing
   STATE-NUM.  */
static const yytype_int16 yypact[] =
{
   -1764,   158, -1764, -1764,    27,  -109,    88,   369, -1764,  -139,
   -1764, -1764, -1764, -1764,   227,    93, -1764, -1764, -1764, -1764,
    -137,  -137,  -137, -1764,   385, -1764,   262, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,   125, -1764,
     140,   159,   167, -1764,   360,   336, -1764, -1764, -1764,   119,
    -137,  -137, -1764, -1764,   262,   369,   369,   369,   182,   233,
   -1764, -1764, -1764, -1764,    93,    93,    93,   180, -1764,   779,
     298, -1764, -1764, -1764, -1764,   307, -1764,   306, -1764,   564,
      40,    27,   269,  -109,   275, -1764,   266,   288,   -26,   284,
      22,   319, -1764, -1764,   833,   419,   440,   450, -1764,   483,
     504, -1764, -1764,   -70,    27,    93,    93,    93,    93,   463,
   -1764,   853,   911,   581,   627,   912, -1764, -1764,   600, -1764,
   -1764,   593, -1764, -1764, -1764, -1764, -1764, -1764, -1764,   757,
     670,   575, -1764, -1764, -1764, -1764,   360,   360,   623,   360,
     640,   655,   632,   724, -1764, -1764, -1764,   722, -1764, -1764,
     715,   732,   463,   463, -1764, -1764,   796, -1764,   202, -1764,
      18,   830,   779, -1764,   804, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764,   808, -1764, -1764, -1764, -1764, -1764, -1764,   851,
   -1764, -1764, -1764, -1764,   864, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,   726, -1764,
   -1764,   239,   623,   623,   623, -1764, -1764,   973,   973,   805,
   12079,  1016, -1764,   774,   871, -1764, -1764, -1764, -1764, -1764,
   13961, -1764,   862,   949,    60,    27,   906,   881, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764,   575, -1764, -1764, -1764, 12079,
     865,   869,   877,   858,   883,   884, -1764, -1764, -1764,   873,
   -1764, -1764, -1764, -1764, -1764,   350, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764,   894, -1764, -1764,
   -1764,   896,   898, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764,   899,   901,   882,   227,
    -126, -1764, -1764, -1764, -1764,   115,   887,   914, -1764, -1764,
   -1764, -1764, -1764, -1764,   924, -1764,   885,   888, 12267, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764,  1111,  1115, -1764,   902, -1764,   463,  1022,
     871, -1764,   935,   463, -1764, -1764,   851,   463,    27, -1764,
     718, -1764, -1764,   914, -1764, -1764, -1764, 10473, -1764, -1764,
     936,   925,   -95,   -93,   -75, -1764, -1764, 10473,   279, -1764,
    7288, -1764, -1764, -1764,    53, -1764, -1764, -1764,    41, -1764,
    7533,   908,  2446, -1764,   903, -1764, -1764, 14236, 14306, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
     941,   915, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764,  1143, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,   950,   916,
   -1764, -1764,   -71,   -92,  -112, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764,   918,   942, -1764,   315, -1764,   463,
     956, 12079, -1764,   179, 12079, 12079, 12079,   940,   944, -1764,
   -1764,    75,   227,   945,    36, -1764,   335,   921,   946,   947,
     349,   948,   929,   520,   951, -1764,   551,    24,   952, 11690,
   11690,   274,   930,   934,   937,   939,   943,   953, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, 10961, 11690,
   11690, 11690, 11690,  4593,  5573, -1764, -1764, -1764, -1764, -1764,
   -1764,   955, -1764, -1764, -1764, -1764,   938, -1764, -1764,  -123,
    -123, -1764,  -123,  -123,   961,  1537, -1764, -1764,   965, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, 12079, 12079,   967,
     966, 12079,   902, 12079,   902, 12079,   902, 12266,   985,   974,
   -1764,  7288, -1764, 12079, 10473,   976,   977, -1764, -1764, -1764,
   -1764, -1764,   975, -1764, -1764,   980,  7778, -1764,   115, -1764,
   12266,   985, -1764, -1764, -1764, -1764, -1764, -1764, 14379,  1310,
    1256,   981, -1764,   150,   962,   -28,   979, 12079, 12079, -1764,
   11204, -1764, -1764, -1764, -1764,   227, -1764,   567,   983,  1160,
     730, -1764, -1764, -1764,   172, -1764, -1764, -1764, 10473,   537,
     629,   970,   367, -1764, -1764, -1764, -1764,   984, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764,   585, -1764,   972,
    1005,  1008, -1764,  7288, 12079, 10473, 10473, -1764, -1764, -1764,
   10473, -1764, 10473, -1764,  7288, -1764, -1764,  7288,  1010, -1764,
   12079,   663,   663,   992,   993,   136, -1764, -1764, 10473, 10473,
   10473, 10473, 10473, 10473,   834, -1764,   663,   663,   316,   663,
     663,   994,  1239,  1000,  1001,   174,   977,  1027,  1002,   463,
    4103,    93,  1258, -1764, -1764,   938, -1764, -1764, -1764, -1764,
   -1764, 13109, 13252, 11690, 11690, -1764, -1764, 11690, 11690, 11690,
   11690,  1046, 11690,   109, 10473,   422,   598, 10473, 10473, 11690,
   13395, 13538, 13681, 11690, 11690, 11690, 11690,  8023, 11690, 11690,
   11690, 11690, 11447, 11690, 11690, 11690, 11690, 11690, 11690, 11690,
   11690, 11690, 11690, 14081, 10473,  5818,   651,   689, -1764, -1764,
    1047,   708,   -92,   756,   -92,   809,   -92,   116, -1764,   374,
     914,  1036, -1764,   445, -1764, 12079,   977,   451,   914, -1764,
   -1764,  8268, -1764, -1764, -1764, -1764,  1014,  1051, -1764,  -137,
   -1764,  -137, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   10473, -1764, -1764,   382,    19,    19,    19, -1764,   914,   914,
   11690,  1903, -1764,  1052, -1764, -1764, -1764, -1764, 10473,  1053,
     550, 12079,   179, -1764, 10473,  -137, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, 12079, 12079, 12079, 12079,  4838,  1054, 10473,
   12079, -1764, -1764, -1764, 12079,   977,   486, -1764,  1048,  1023,
   12079, 12079, 12079,  1024, 12079,  1025, 12079,   977, 12079, 12266,
     977, -1764,   985,    52, 10473, 10473, 12079,   902,  1032,  1033,
    1038,  1049,  1058,  1061, -1764, 10473,   764,   -36,  1063, -1764,
   10473, -1764, 10473, -1764, 10473,  1067,   606, -1764, -1764,  8513,
     108,  4348, -1764,   244,  1068,   354,  1064,   902,  2224,  1258,
    1069,  1070, -1764, -1764,  1092,  1073, -1764, -1764,   825,   825,
   12927, 12927, 12829, 12829,  1074,   392,  1076, -1764,  1078,  1080,
    1081,  1082, -1764,  1079,  1084,   392,  1104,  1093, -1764, -1764,
    1116,  1095, -1764, -1764,  1117,  1098, -1764, -1764,   372,   372,
     965,   825,   825, 11690,  1903, -1764, -1764, 12609, 12487, 12578,
    1903, 13824,  1127, 12707, 12798, 12074, 12927, 12927,  1864,  1864,
     392,   392,   392,   621, 10473,  1100,  1101,   659, 10473,  1301,
    1114,  1119, -1764,   276, -1764, -1764, -1764,   106, -1764,  1138,
   -1764,  1139, -1764,  1142, 12079, -1764, 12266, 12079, -1764,   985,
     471,  1125, -1764, 12079, 10473, -1764, -1764,  1153,   293, -1764,
   11890, -1764,   -15, -1764,  1128,  1131,  1339, -1764, -1764,   142,
   -1764, -1764, -1764, 12388,  2672,  1158, -1764,   293,    31,  1132,
   -1764,  1134,  1346,   172, 10473,  -137, -1764, -1764, -1764, -1764,
     914,   720,   791,   811,   660,   280,  1135,  1136,   493,  1137,
     812, 12079, 12266,   985,   905,  1156,  1144, 12079, 10473,  1157,
   -1764,   928,   988,  1110, -1764,  1166, -1764,  1281,  1159,  1315,
     572,  1161, 12079,   579,  1258,  1162,  1163,  1336,   -92, -1764,
   -1764, -1764, -1764, -1764,  1165,  1190,  1171,  1350,  1209,    28,
     -36,  1173, -1764, -1764, -1764,  1175,   213,  1176,  1172,  1048,
     221, -1764,  1178,   415,  6063, -1764, -1764, -1764,   -65,   -92,
   -1764,  8758, -1764,  1183,  9003,  1214,  1220, -1764,  -137,  1235,
    9248,   -23,  9493, -1764, -1764, -1764,  -137,  -137,  1435, -1764,
     991, -1764, -1764,  1434, -1764, -1764,  1440,  1408, -1764,  -137,
   -1764,  -137,  -137,  -137,  -137,  -137, -1764,  1388, -1764,  -137,
    2810,   902, -1764, 10473, -1764, 10473,  5083, 10473, -1764, 10473,
    6308, 10473, -1764, -1764, -1764, 10473, -1764, 10473, -1764, 10473,
    1903,  1221,  1211, -1764, -1764, 11690,  1215, -1764,  1218, 10473,
    5328,  1219, -1764,  1222, -1764,  6553, -1764,  8268, -1764, -1764,
   -1764,  1251, -1764,  1255, -1764, -1764, -1764, -1764, -1764, -1764,
     914, -1764, -1764,   914, -1764, -1764, -1764, -1764,  1225,   914,
   -1764, 10473, -1764,   695, -1764, -1764, -1764,  1216, -1764,  1223,
   -1764, 10473,  1257,   596, 12079, -1764, 10473,  1227, 10473,   710,
   -1764,  1264, -1764, -1764,  1477,   851, -1764, 10473,  1272, -1764,
   10473,  -137, -1764, -1764, -1764, -1764,  1236, -1764, -1764, -1764,
    1238,  1273, -1764, -1764,  1380,   582,   636, -1764, -1764, 10473,
    1577, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764,  1590, -1764,   104, -1764, -1764, -1764,  1260,  6798,
   -1764,  1271, 10473,  1283, -1764,   283,  7288,   206,    42,   226,
   10473, 10473, 10473,   -36, -1764, -1764, -1764,   606,  1243,  4348,
     297,  1284,  1285,  1250,  1291,  1292, -1764,   299,   463, 10473,
   -1764,  1498, 10473, -1764,  1287,  1290, -1764,  1294,  1305, -1764,
    1183, 10473, -1764, -1764, -1764, -1764,  1266, -1764, -1764,  1268,
    -103,  -103,  1274, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
    -113, -1764, 11690, 11690, 11690, 11690, 11690, 11690, 11690, 11690,
   11690, 11690, 10473, 11690, 10473, 11690, 11690, 11690, 11690, 11690,
   11690, 11690, 11690,   -92, 12079,  1275, 12079,  1277,  4348, -1764,
     375,   379,  1279,  1282, -1764,   391,  1286, 12079,  1297, 12079,
    1299, 12079,  1300, -1764, 10473, 12388, 10473, -1764,  1302,  4348,
   -1764,   395,   406, 10473, -1764, -1764, -1764,   420, -1764, -1764,
   -1764, -1764, -1764, -1764,  1225, -1764, -1764,  1298, -1764,  1269,
   -1764, -1764,  1306, -1764,  1295,  1493,   -77, -1764,  1501, -1764,
   -1764,  1280,  1311,   913,  1489,  -137,  1307, -1764,  -137, -1764,
    1309,  1312, -1764, -1764, 10473,  1325, -1764, -1764, -1764, -1764,
    1313,  1318,  1314,  1316,  1320,  1321,  1324,  1326,  1509,  1327,
   -1764,  1328,  9738,  1183,   278, -1764, -1764,   439, -1764, -1764,
    1329, -1764,  1366, -1764,   444,  1331,  1543,  1209,  7288, 10473,
   10473,  1333, -1764, -1764,    68, -1764,   424, -1764, -1764, -1764,
    1372, -1764, -1764,   -65, -1764,  -112, -1764,  1183, -1764, 12079,
   10473, -1764, -1764, -1764, -1764,  3067, 10473, 10473,    27,   906,
    1337,  1341,  9983,  1209, -1764, -1764,   315,  1537,  1537,  1537,
    1537,  1537,  1537,  1537,  1537,  1537,  1537,  1537, -1764, -1764,
    1537,  1537, -1764, -1764,  1537,  1537,  1537,  1537,  1537,  1537,
    1537,  1537,   463,  1681, -1764,   835, -1764,   438,  7043, -1764,
   -1764, -1764, -1764, -1764, -1764,  1734, -1764,   838, -1764,   840,
   -1764, 12079,  1335,  1338, -1764,   465,  7043, -1764, -1764,  1343,
   -1764, -1764, 10473, -1764, -1764, 10473,  1379, 10473, -1764, -1764,
   -1764, 12079, -1764, -1764,   782, -1764,    29, -1764, -1764, -1764,
    1509,  1509,  1344,  1347,  1348,  1351,  1353,  7288, -1764, 10473,
   10473, 10473, 10473, 10473,  7288, -1764, -1764,  1509,  1357,  1509,
   -1764,  1345, -1764, -1764,   278, -1764,  1383, -1764, -1764,  1354,
   10473,  1397,   447,   461, -1764, -1764,   254,  7288,  1363,  1364,
   -1764, -1764, -1764,   914, -1764,  1360,  1369,  1371,   516,   -36,
   10473,   360,  1374,   497,   178, -1764,  -112, -1764, -1764,  1375,
     503, -1764, -1764, -1764,   843, -1764, -1764,  1376,   505, -1764,
   -1764,  1377, -1764, -1764,  1362,   -24,  1594,    29, -1764, -1764,
     913,   168,   168, -1764, 10473,  1509,  1509,   660,  1378,  1381,
    1384,  1385,  1387,  1389,   977,   168,  1509,   660, -1764, -1764,
   -1764, 10228,  1390, -1764, -1764,  1391, 10473, 10473,   507, -1764,
   -1764,  1501,  1622,   463, -1764,    71,  1392,   208,   463,   676,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,  1594,
     382,   660,  1416,  1419, -1764,  1399,  1400,  1404,   168,   168,
    1416,  1405, -1764, -1764, -1764, -1764, -1764, -1764,  1407,  1409,
     660,  1410, 10473, -1764,  1394, -1764, 10473, -1764, -1764,  1412,
   -1764, 10718,  -137, -1764,  7288,   463,   463,  1183, 12079,   179,
   -1764,  3327, 13961, -1764, -1764, -1764, -1764,   515,  1413, -1764,
   -1764, -1764, -1764,  1411,  1417, -1764, -1764, -1764,  1418, -1764,
   -1764,  1582,  1415,  1394, 10228, -1764, -1764, -1764, -1764, -1764,
    1537, -1764,  1422,   538,  1183,  1183, -1764,   412, 10473,  1403,
    -137, 13961, -1764,   660, -1764, -1764, -1764, 10473, -1764,  1421,
    1394, -1764, -1764, 10718,   463, -1764, -1764, 10473,  -137, -1764,
   -1764,   463,   539, -1764, -1764,  1423, -1764, -1764,    86,  -137,
    1183,  -137, -1764,  -112, -1764, -1764,  3587,   463, -1764, -1764,
    1428, -1764, -1764, -1764, -1764, -1764,  1424, -1764, 10473,  1501,
    1426,  1431, -1764, -1764, -1764, 10718,   463, -1764,  -137, -1764,
    3847, -1764,  1426,  1429, -1764,  1501, -1764
};

/* YYDEFACT[STATE-NUM] -- Default reduction number in state STATE-NUM.
   Performed when YYTABLE does not specify something else to do.  Zero
   means the default is an error.  */
static const yytype_int16 yydefact[] =
{
       2,   192,     1,   432,     0,     0,    58,   784,   433,     0,
    1021,  1011,  1016,    20,     0,     0,    19,    16,    15,     3,
       0,     0,     0,     8,   823,     7,   765,     6,    11,     5,
       4,    13,    12,    14,   148,   149,   150,   147,   166,   168,
      49,    68,    65,    66,     0,     0,    50,   786,   785,     0,
       0,     0,    26,    25,   765,   784,   784,   784,     0,   406,
      47,   176,   177,   178,     0,     0,     0,   179,   181,   188,
       0,   175,    21,    10,     9,   355,   805,     0,   766,   767,
       0,     0,     0,     0,     0,    51,     0,     0,    59,     0,
      63,   787,   789,   790,    22,     0,     0,     0,   408,     0,
       0,   187,   182,     0,     0,     0,     0,     0,     0,    77,
     356,   358,   793,   815,   814,   818,   769,   768,   775,   164,
     165,     0,   154,   155,   159,   158,   160,   162,   152,     0,
       0,     0,   151,   169,    69,    67,     0,     0,    52,     0,
       0,     0,     0,     0,    64,    60,   791,     0,    23,    24,
      27,   919,    77,    77,   407,    45,    48,   186,     0,   183,
     184,   185,   189,    75,    78,   193,   360,   359,   362,   357,
     795,   794,     0,   817,   816,   820,   819,   824,   770,   690,
     153,    30,    31,    35,     0,   161,   156,   157,   163,   143,
     144,   133,   134,   138,   137,   139,   141,   132,     0,   131,
     145,     0,    54,    55,    53,    57,    56,    63,    63,     0,
       0,     0,    29,     0,   803,  1012,  1017,    46,   180,    76,
       0,   796,   797,   811,   772,     0,   691,     0,    32,    33,
      34,   140,   135,   136,   142,     0,   167,    62,    61,     0,
       0,     0,     0,     0,     0,     0,   833,   892,   834,   908,
     835,   839,   840,   841,   842,   898,   846,   847,   848,   849,
     850,   851,   852,   893,   894,   895,   896,   981,   838,   845,
     897,   988,   995,   836,   843,   837,   844,   853,   854,   855,
     856,   857,   858,   859,   860,   861,   862,   863,   864,   865,
     866,   867,   868,   869,   870,   871,   872,   873,   874,   875,
     876,   877,   878,   879,   880,   881,   882,   883,   884,   885,
     886,   887,   888,   889,   890,   891,     0,     0,     0,     0,
     907,   940,   943,   941,   942,  1008,   936,   788,    28,   922,
     923,   920,   921,   801,   804,  1022,     0,     0,     0,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   316,   317,   318,   319,   320,   321,
     322,   323,   324,   325,   326,   327,   328,   329,   330,   331,
     332,   333,   334,   335,   336,   337,   338,   339,   340,   341,
     342,   343,   344,   345,   346,   347,   348,   349,   350,   351,
     352,   353,   354,     0,     0,   200,   194,   290,    77,     0,
     803,   812,     0,    77,   774,   771,   690,    77,     0,   754,
     746,   776,   146,   792,   944,   972,   975,     0,   978,   968,
       0,     0,   982,   989,   996,  1002,  1005,     0,   938,   950,
     400,   958,   963,   957,     0,   971,   967,   960,     0,   962,
       0,   937,     0,   802,     0,  1013,  1018,   281,   282,   279,
     205,   206,   208,   207,   209,   210,   211,   212,   238,   239,
     236,   237,   229,   240,   241,   230,   227,   228,   203,   280,
     263,     0,   278,   242,   243,   244,   245,   216,   217,   218,
     213,   214,   215,   226,   202,     0,   232,   233,   231,   224,
     225,   220,   219,   221,   222,   223,   204,   201,   262,     0,
     234,   235,   690,   197,     0,   899,   902,   905,   906,   900,
     903,   901,   904,   798,     0,   809,   825,     0,   170,    77,
       0,     0,   747,     0,     0,     0,     0,     0,     0,   563,
     564,     0,     0,     0,     0,   557,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   898,     0,     0,     0,     0,
       0,   467,     0,     0,     0,     0,     0,     0,   674,   480,
     482,   481,   484,   485,   486,   487,   488,    41,     0,     0,
       0,     0,     0,   400,     0,   465,   466,  1096,   561,   560,
     660,   558,   653,   652,   651,   650,   190,   656,   559,   655,
     654,   608,   565,   609,     0,   554,   616,   566,     0,   562,
    1033,  1035,  1034,   555,  1037,  1036,   556,     0,     0,     0,
     925,     0,   194,     0,   194,     0,   194,     0,     0,     0,
     953,     0,   949,     0,     0,     0,  1105,   458,   965,   966,
     959,   961,     0,   964,   933,     0,     0,  1010,  1009,  1023,
     724,   731,   283,   285,   284,   286,   277,   261,   287,   264,
     246,     0,   195,   431,   715,   716,     0,     0,     0,   361,
       0,   368,   462,   363,   806,     0,   813,     0,     0,   748,
     746,   773,   171,   755,     0,   744,   745,   743,     0,     0,
       0,     0,   930,  1057,  1060,   411,   907,   415,   414,   420,
    1026,  1032,  1027,  1028,  1029,  1031,  1030,     0,   452,     0,
       0,     0,  1087,     0,     0,     0,     0,   443,   446,   613,
       0,   449,     0,  1091,     0,  1069,  1073,     0,     0,  1063,
       0,   593,   594,     0,     0,   526,   523,   525,     0,     0,
       0,     0,     0,     0,     0,   483,   570,   569,   610,   568,
     567,     0,     0,     0,     0,   406,  1105,  1105,     0,    77,
       0,     0,   475,   467,   397,   190,   374,   372,   373,   371,
     947,     0,     0,     0,     0,   595,   596,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   544,     0,     0,     0,     0,   909,   924,
       0,     0,   197,     0,   197,     0,   197,   406,   722,     0,
     720,   728,   729,     0,   910,     0,  1105,     0,   404,   459,
     948,  1106,   401,   956,   932,   935,     0,   914,   725,    97,
     732,    97,   288,   289,   266,   267,   269,   268,   270,   271,
     272,   273,   265,   274,   275,   276,   250,   251,   253,   252,
     254,   255,   256,   257,   248,   249,   258,   259,   260,   247,
       0,   429,   430,     0,   690,   690,   690,   196,   199,   198,
       0,   463,   397,   781,   810,   821,   703,   826,     0,     0,
       0,     0,     0,   762,     0,     0,   945,   973,   976,    18,
      17,   928,   929,     0,     0,     0,     0,  1055,     0,     0,
       0,  1077,  1080,  1083,     0,  1105,     0,  1094,  1105,     0,
       0,     0,     0,     0,     0,     0,     0,  1105,     0,     0,
    1105,  1066,     0,     0,     0,     0,     0,   194,     0,     0,
       0,     0,     0,     0,    44,     0,    42,     0,     0,  1076,
       0,   735,     0,   734,     0,     0,  1106,  1048,   598,   402,
       0,   400,   547,     0,     0,     0,     0,   194,     0,   475,
       0,     0,   624,   623,     0,     0,   630,   634,   571,   572,
     584,   585,   582,   583,     0,   617,     0,   605,     0,     0,
     534,     0,   607,     0,     0,   618,     0,     0,   629,   628,
       0,     0,   635,   639,     0,     0,   645,   649,   657,   658,
     659,   573,   574,     0,   662,   664,   665,   589,   590,   591,
     592,     0,     0,   587,   588,   586,   580,   581,   576,   575,
     577,   578,   579,     0,     0,     0,   532,     0,     0,     0,
       0,     0,   552,     0,   979,   969,   911,     0,   983,     0,
     990,     0,   997,     0,     0,  1003,     0,     0,  1006,     0,
       0,     0,   951,     0,     0,   460,   934,   915,   799,    95,
      98,  1014,    98,  1019,     0,     0,   827,   712,   713,   736,
     717,   719,   718,   464,     0,   777,   782,   799,   706,     0,
     750,     0,   751,     0,     0,     0,   764,   946,   974,   977,
     931,     0,     0,     0,  1056,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1106,     0,
     611,     0,     0,     0,   612,     0,   661,     0,     0,     0,
       0,     0,     0,     0,   475,     0,     0,     0,   197,   669,
     670,   671,   672,   673,     0,    38,     0,   113,     0,     0,
       0,     0,  1039,  1038,   597,     0,     0,     0,     0,  1105,
       0,   548,     0,     0,     0,   551,   549,   191,     0,   197,
     399,   423,   421,     0,     0,     0,     0,   422,     0,     0,
       0,    77,     0,   394,   479,   375,     0,     0,     0,   388,
       0,   389,   383,     0,   380,   379,     0,     0,   381,     0,
     398,     0,    93,    94,    91,    92,   390,   435,   378,     0,
     489,   194,   620,     0,   631,     0,     0,     0,   602,     0,
       0,     0,   601,   604,   625,     0,   636,     0,   646,     0,
     663,     0,     0,   640,   644,     0,     0,   606,     0,     0,
       0,     0,   533,     0,   545,     0,   599,     0,   553,   980,
     970,     0,   926,     0,   984,   986,   991,   993,   998,  1000,
     721,  1004,   723,   727,  1007,   730,   954,   939,   938,   405,
     461,     0,   779,   800,  1024,    96,   726,     0,   733,     0,
     714,     0,     0,     0,     0,   737,     0,     0,     0,   800,
     807,     0,   704,   822,     0,   690,   749,     0,     0,   759,
       0,     0,   763,  1058,  1061,   412,     0,   417,   418,   416,
       0,     0,   455,   453,     0,     0,     0,  1088,  1086,   402,
       0,  1095,  1098,   444,   447,   614,   450,  1092,  1090,  1070,
    1074,  1072,     0,  1064,    77,   524,   689,   527,     0,     0,
      39,     0,     0,     0,   436,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1097,   403,   550,     0,     0,   400,
       0,     0,     0,     0,     0,     0,   473,     0,    77,     0,
     424,     0,     0,   409,     0,     0,   393,     0,     0,    72,
       0,     0,   426,   397,   391,   392,     0,    86,    87,     0,
     172,   172,     0,   382,   377,   384,   385,   386,   387,   434,
     690,   376,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   197,     0,     0,     0,     0,   400,   518,
       0,     0,     0,     0,   537,     0,     0,     0,     0,     0,
       0,     0,     0,   641,     0,   619,     0,   603,     0,   400,
     535,     0,     0,     0,   600,   546,   542,     0,   913,   927,
     912,   987,   994,  1001,   938,   952,   916,   917,   780,     0,
    1015,  1020,     0,   829,     0,   830,   739,   738,   364,   778,
     783,     0,     0,   697,   700,     0,     0,   753,     0,   761,
       0,     0,   413,   419,     0,     0,   454,  1078,  1081,  1084,
       0,     0,     0,     0,     0,     0,     0,     0,  1055,     0,
    1067,     0,     0,     0,     0,   530,   675,     0,    36,    43,
       0,   115,     0,   116,     0,     0,   117,     0,     0,     0,
       0,     0,  1041,  1040,     0,   515,     0,   517,   470,   471,
       0,   469,   468,     0,   476,     0,   425,     0,   410,     0,
       0,    70,    71,   123,   427,     0,     0,     0,     0,   174,
       0,     0,     0,     0,   756,   441,     0,   506,   507,   509,
     508,   510,   500,   501,   502,   511,   512,   491,   492,   493,
     495,   496,   497,   498,   499,   494,   513,   514,   503,   504,
     505,   490,    77,     0,   687,     0,   683,     0,     0,   519,
     522,   678,   680,   538,   682,     0,   688,     0,   684,     0,
     686,     0,     0,     0,   677,     0,     0,   536,   541,     0,
     543,   955,     0,  1025,   828,     0,     0,     0,   365,   370,
     808,     0,   698,   699,   700,   701,   692,   707,   752,   760,
    1055,  1055,     0,     0,     0,     0,     0,   400,  1099,   402,
       0,     0,     0,     0,     0,  1056,  1071,  1055,     0,  1055,
     666,     0,   668,   528,     0,   676,    40,   114,   437,     0,
       0,     0,     0,     0,  1043,  1042,     0,     0,     0,     0,
     474,   477,   428,   130,   129,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   440,     0,   621,   632,     0,
       0,   626,   637,   647,     0,   685,   681,     0,     0,   679,
     918,     0,   832,   740,     0,     0,   695,   692,   693,   694,
     697,  1054,  1054,   456,     0,  1055,  1055,  1046,     0,     0,
       0,     0,     0,     0,  1105,  1054,  1055,  1046,   667,   531,
      37,     0,     0,   119,   120,     0,     0,     0,     0,   516,
     472,   364,    88,    77,   173,     0,     0,     0,    77,   746,
     442,   757,   758,   478,   622,   633,   520,   521,   627,   638,
     648,   642,   539,   540,   831,   397,   705,   696,   708,   695,
       0,     0,  1051,  1105,  1053,     0,     0,     0,  1054,  1054,
    1047,     0,  1089,  1100,   445,   448,   615,   451,     0,     0,
    1046,     0,     0,  1101,  1103,   118,     0,  1045,  1044,     0,
     396,     0,     0,   110,     0,    77,    77,     0,     0,     0,
     643,     0,     0,   710,   742,   741,   702,     0,  1106,  1052,
    1059,  1062,   457,     0,     0,  1085,  1093,  1075,     0,  1065,
    1102,     0,     0,  1103,     0,    89,    93,    94,    91,    92,
      90,   112,   102,     0,     0,     0,   127,     0,     0,     0,
       0,     0,  1049,     0,  1079,  1082,  1068,     0,  1107,     0,
    1103,    99,    83,     0,    77,   125,   128,     0,     0,   367,
     709,    77,     0,  1104,  1108,     0,   397,   111,    80,     0,
       0,     0,   439,     0,  1050,  1109,     0,    77,    73,    74,
       0,    79,   103,   122,   438,   711,     0,    81,     0,   364,
     107,     0,   101,   104,    82,     0,    77,   397,     0,    84,
       0,   108,   107,     0,    85,   364,   106
};

/* YYPGOTO[NTERM-NUM].  */
static const yytype_int16 yypgoto[] =
{
   -1764, -1764,  -994,    -1, -1764, -1764, -1764, -1764, -1764,   927,
    1596, -1764, -1764, -1764, -1764, -1764, -1764,  1676, -1764, -1764,
   -1764,   -32, -1764, -1764,   801, -1764, -1764,  1605, -1764, -1764,
   -1764, -1764,  -146, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1763,   839,   846, -1764, -1764, -1764, -1764,  -241, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1143, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764,  1463, -1764, -1764,   -45,  -101,  -386,
     311, -1764, -1764,   671,   959,   958,   615,  -595,  -798, -1764,
    -342, -1764, -1764, -1764, -1446, -1764, -1764, -1616, -1764, -1764,
   -1169, -1764, -1764, -1764, -1764, -1764, -1764,  -877,  -432, -1291,
     891,   -13, -1764, -1764, -1764, -1764, -1764, -1758, -1754, -1753,
   -1752, -1764, -1764,  1726, -1764, -1336, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,  -574,
   -1523,   429,   175, -1764,  -920, -1764,   329, -1764, -1764, -1764,
   -1764, -1463, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764,   296,  1204, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,  -174,
       5,   -56,     4,    92, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764,   240,  -610,  -894, -1764,  -614,  -859, -1764, -1055,   -53,
     -51, -1764,  -675,  -669, -1764, -1764, -1764, -1511, -1764,  1689,
   -1764, -1764, -1764, -1764, -1764,   448,   649, -1764,  1050, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764,   652, -1764,  1352,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764,  -175, -1764,  1207, -1764, -1764,
   -1764,  1496, -1764, -1764, -1764,  -667, -1764, -1764,  -434, -1218,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764,  -206, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,  -929,
   -1621,  -730, -1764, -1764, -1563, -1404,  1213, -1764, -1764, -1764,
   -1764, -1764, -1764, -1764, -1764, -1764, -1764,  1217, -1764, -1764,
    1224, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764, -1764,
   -1764,  1040, -1764,  -529,  1237,   -98, -1531,  -734,  1240,  -525
};

/* YYDEFGOTO[NTERM-NUM].  */
static const yytype_int16 yydefgoto[] =
{
       0,     1,   911,   912,    18,   150,    54,   212,    19,   184,
     199,  1676,  1351,  1528,   744,   588,   156,   589,   100,    21,
      22,    88,    45,    46,   145,    23,    42,    43,  1196,  1197,
    1910,   164,   165,  1897,  1911,  1920,  1898,  1932,  1399,  1822,
    1198,  1080,  1081,  1882,  1896,  1916,  1883,  1924,  1927,  1933,
    1925,  1199,  1200,  1862,  1201,  1159,  1202,  1203,  1204,  1205,
    1206,  1207,  1208,  1209,   200,   201,    38,    39,    40,   226,
    1570,    67,    68,    69,    70,   762,    24,   513,   669,   406,
     407,   111,    25,   168,   408,   169,   220,  1639,  1724,  1869,
     672,   892,  1297,   590,  1210,  1393,  1695,   978,   753,  1168,
     837,   591,  1211,   697,   916,  1502,   592,  1212,  1213,  1214,
    1215,  1216,   883,  1217,  1410,  1355,  1575,  1218,   593,   930,
    1513,   931,  1514,   934,  1516,   594,   920,  1506,   595,   636,
     673,   596,  1376,  1377,   977,   597,   766,   598,  1219,   599,
     600,   737,   601,   946,  1524,   947,  1674,   602,  1049,  1465,
     603,   637,   605,   932,  1515,  1434,  1774,  1447,  1778,  1436,
    1775,  1449,  1779,  1621,  1830,  1451,  1780,   606,   607,   663,
    1730,  1788,  1644,  1646,  1495,  1098,  1305,  1832,  1871,   664,
     665,   666,   828,   829,   849,   832,   833,   851,   964,  1087,
    1088,  1836,   688,   533,   680,   420,  1704,   681,   421,    79,
     118,   224,   416,    27,   179,  1096,  1283,  1097,    49,    50,
     147,    28,    51,   209,   172,   222,   410,  1284,   334,   335,
      29,   112,   893,  1491,   676,   412,   413,   115,   177,   897,
      30,    77,   223,   677,  1089,   608,   523,   322,   323,  1057,
    1078,   214,   324,   820,  1469,  1066,   691,   451,   325,   632,
     326,   534,  1107,   633,  1278,   835,  1474,   618,  1260,   535,
    1108,   536,  1109,   617,  1259,   621,  1264,   622,  1471,   623,
    1266,   624,  1472,   625,  1268,   626,  1473,   627,  1271,   628,
    1274,   830,    31,    56,   336,   650,  1287,    32,    57,   337,
     651,  1289,    33,    55,   454,   847,  1479,   699,   609,   757,
    1801,   758,  1793,  1794,  1795,  1117,   610,   914,  1500,   915,
    1501,   942,  1521,  1142,  1668,   938,  1518,   611,   939,  1519,
     612,  1121,  1654,  1122,  1655,  1123,  1656,   924,  1510,   936,
    1517,  1169,   759,   613,   614,  1814,  1852,   842,   615,   616
};

/* YYTABLE[YYPACT[STATE-NUM]] -- What to do in state STATE-NUM.  If
   positive, shift that token.  If negative, reduce the rule whose
   number is the opposite.  If YYTABLE_NINF, syntax error.  */
static const yytype_int16 yytable[] =
{
      17,    60,    71,   158,   327,   227,   215,   216,   635,   904,
     756,   902,   703,    90,  1381,  1094,   706,  1358,   648,    72,
      73,    74,   965,   967,  1059,   913,  1061,   822,  1063,   824,
     974,   826,  1691,   423,  1296,   321,   133,   850,  1511,  -192,
     848,   709,  1173,   728,   143,  1140,    34,    35,  1356,    92,
      93,    71,    71,    71,   138,   119,   120,   836,  1855,  1221,
    1475,  1673,  1538,  1856,   321,  1705,   763,  1857,  1858,  1859,
    -985,  1301,  -992,   667,   640,  1728,   670,   225,    52,   144,
     537,   538,    13,  1143,  1282,   441,   638,   225,  1687,   961,
    -999,  1824,    71,    71,    71,    71,    36,   684,  1907,    41,
     544,  1371,  1071,  1282,   202,   203,   546,   204,   439,  1908,
    1909,  1362,   442,   443,  1666,   653,   655,    53,  1372,   225,
    1899,    16,   105,   106,   107,  1856,  1811,    61,   440,  1857,
    1858,  1859,   661,   585,   586,  -985,   764,  -992,   668,   925,
    -985,  1573,  -992,   553,   554,  1820,  1574,   671,   441,  1568,
     937,   963,  1373,   940,   452,  -999,    62,   881,     2,  -985,
    -999,  -992,  1928,  1374,  1156,     3,  1069,  1856,  1375,  1796,
    1073,  1857,  1858,  1859,  1729,   442,   443,   710,   711,  -999,
     417,  1157,  1809,  1773,   662,   157,   973,  1116,     4,  1848,
       5,  1125,     6,  1772,  1129,    13,   163,   320,     7,   885,
     882,  1682,   831,  1138,    13,   441,  1141,   452,     8,   225,
     105,  1749,   107,   140,     9,   444,   556,   557,  1158,   445,
    1544,  1563,   661,   415,  1344,   141,   320,  1104,  1325,   121,
     886,   722,   442,   443,    16,  1843,  1844,  1703,    10,    63,
    1172,  1053,   527,    16,    37,  1370,  1731,  1732,   122,   123,
    1302,   124,   125,   126,   127,  1357,  1631,   128,   729,  1127,
     129,   140,   514,  1745,  1326,  1747,    58,   526,  1025,  1357,
     712,   528,  1026,   141,   641,    64,   130,   321,   444,    13,
     926,   446,   445,    15,    58,   447,   639,  1144,   448,  1478,
     713,  1303,    59,   642,   131,  1357,   943,  1441,  1357,    11,
      12,  -529,   643,  1922,  1540,  1478,   438,    99,   961,   695,
      59,   113,   114,   449,   754,   996,   853,    44,    16,  1936,
     414,  1462,  1879,   163,    78,  1170,   997,   583,   689,   690,
     692,  1798,  1799,  1261,   587,   444,    91,    65,   685,   445,
     961,  1262,  1810,  1115,   446,   685,  1064,    66,   447,  1895,
    1348,   448,  1148,    80,  1672,   686,   321,   962,  1522,   321,
     321,   321,   686,  1171,  1263,    99,  -529,    81,  1739,  1293,
     963,  -529,  1294,   529,   754,  1295,   449,    13,   678,   961,
    1915,  1378,  1179,   682,  1316,  1170,  1870,   961,  1692,    82,
    -529,    13,   961,    75,    83,   679,  1361,    13,    14,    98,
     687,   446,   963,  1073,   962,   447,  1535,   687,   448,  1539,
      15,   816,   817,   771,   772,   821,    16,   823,    58,   825,
     961,    76,  1791,  1536,    99,  1891,    47,   838,  1310,    81,
      16,  1637,    48,   449,   104,  1365,    16,  1756,  1770,   320,
    1546,   963,   321,   321,    59,   441,   321,   140,   321,   963,
     321,  1321,   321,   110,   963,  1275,  1272,   218,   321,   141,
    1537,   888,   889,  1826,    84,    58,   235,  1103,  1288,    58,
    1286,  1174,   442,   443,   733,   321,  1069,   134,   733,   734,
    1111,  1112,   963,    85,   783,   784,   785,   786,   787,   788,
    1124,    59,   321,   321,   236,    59,  1131,  1132,  1133,  1175,
    1135,   142,  1137,  1257,  1139,   137,    86,  1257,   735,  1607,
    1532,   909,  1147,   630,   136,   678,  1565,    87,   320,   441,
     910,   320,   320,   320,  1367,   108,  1553,   139,   696,   707,
    1625,  1258,   679,   631,    84,  1317,   146,   781,  1533,   321,
     783,   784,   785,   786,   787,   788,   442,   443,   736,   775,
     776,   109,  1547,    85,  1554,   321,  1765,   781,    84,   782,
     783,   784,   785,   786,   787,   788,   789,   813,   814,   714,
     790,   791,   792,   793,   794,   444,    86,    85,   685,   445,
     213,   108,  1085,   719,  -919,   909,    13,    87,    89,   715,
     189,   190,   909,    13,   910,   686,   983,   987,   452,  1086,
      86,   910,  1608,   720,   320,   320,  1367,  1177,   320,  1065,
     320,    87,   320,   969,   320,  1009,  1013,  1017,  1257,  1020,
     320,   116,  1626,   813,   814,    16,  1433,   117,   999,   838,
    1609,  1757,    16,  1367,  1610,  1602,   151,   320,  1050,  1000,
     687,   446,  1367,   813,   814,   447,  1613,  1257,   448,   444,
    1627,  1367,  1440,   445,   320,   320,  1445,   152,  1866,  1069,
     321,  1628,   894,   909,    13,  1367,  1257,   153,  1368,   909,
      13,  1257,   910,   449,  1532,  1630,  1461,  1688,   910,  1710,
    1068,  1467,   163,   903,   771,   772,  1072,  1324,  1257,   909,
      13,  1709,  1367,  1330,  1675,  1885,  1886,  1718,   910,  1679,
     154,   320,  1754,    16,   909,    13,  1276,  1110,  1342,    16,
    1113,   909,    13,   910,  1120,   446,  1755,   320,  1717,   447,
     910,  1126,   448,   604,  1532,   155,   321,   173,  1320,    16,
    1367,  1913,  1367,   629,  1257,   101,   102,   103,   321,   321,
     321,   321,  1367,    81,    16,   321,   645,   449,    71,   321,
    1101,    16,  1769,   441,   723,   321,   321,   321,  1777,   321,
    1783,   321,  1819,   321,   321,  1257,  1367,  1102,   452,  1764,
    1872,   321,   906,   174,   724,  1527,   159,   160,   161,   162,
     442,   443,  1534,   191,   192,   726,   193,   194,   195,   196,
     909,    13,   197,  1884,  1904,   129,  1484,   909,    13,   910,
     909,    13,  1792,  1792,  1001,   727,   910,  1340,  1800,   910,
     180,   198,  1165,  1485,  1343,  1002,  1792,  1508,  1800,   918,
     775,   776,   320,  1166,   441,   895,   896,  1246,   781,  1726,
      16,   783,   784,   785,   786,   787,   788,    16,  1247,   919,
      16,   790,   791,   792,   793,   794,   771,   772,  1079,  1645,
    1079,   442,   443,   329,   909,    13,  1244,   205,  1270,   178,
     452,  1273,  1837,   910,   907,  1251,   754,  1279,   330,  1792,
    1792,  1509,   206,   331,   141,   332,  1252,  1170,   185,   186,
     187,  1800,   452,   444,   188,   207,  1054,   445,   320,   321,
     148,   321,   321,  1588,    16,  1592,   149,  1589,   321,  1593,
     320,   320,   320,   320,  1106,   321,  1828,   320,  1831,   532,
     166,   320,  1477,   909,   813,   814,   167,   320,   320,   320,
     452,   320,   910,   320,  1055,   320,   320,  1095,   909,   767,
     839,   768,   769,   320,   231,   232,   233,   910,   441,   452,
     234,   208,   846,  1058,  1892,   530,   321,   321,   531,   446,
     210,   532,   321,   447,   444,  1313,   448,   900,   445,   211,
     901,   441,   213,   532,  1683,   442,   443,   321,   170,   175,
    1642,   105,   106,   107,   171,   176,  1643,  1195,   181,   182,
     183,   449,   775,   776,   905,   228,   229,   452,   442,   443,
     781,  1060,   782,   783,   784,   785,   786,   787,   788,   789,
    1603,  1397,  1398,   790,   791,   792,   793,   794,   237,   238,
    1808,   927,   929,  1615,  1569,  1569,   933,   217,   935,  1906,
     446,   441,   105,   219,   447,   221,  1314,   448,   765,   765,
     144,   765,   765,   239,   948,   949,   950,   951,   952,   953,
     452,   225,   452,   452,  1062,  1390,  1315,  1323,   442,   443,
    1930,   320,   449,   320,   320,   181,   182,   954,   955,  1839,
     320,   808,   809,   810,   811,   812,   452,   320,   444,   452,
    1708,   452,   445,  1712,   452,  1713,   813,   814,  1781,  1285,
     998,  1285,   328,  1003,  1004,   228,   229,   230,  1486,   333,
    1744,   444,   409,  1195,   411,   445,   418,   515,   419,   424,
    1829,   516,  1309,   425,  1312,    95,    96,    97,   320,   320,
    1051,   426,   427,  1758,   320,   517,   518,   428,   429,   321,
     519,   520,   521,   522,  1090,  1091,  1092,   430,   432,   320,
     433,  1494,   434,   435,   446,   436,   437,  1075,   447,   450,
    1327,   448,   453,   441,   455,   452,   510,   456,   771,   772,
     511,   444,   525,   619,  1868,   445,   512,   446,   656,   620,
     646,   447,   649,  1333,   448,   658,   449,   659,   657,   660,
     442,   443,   675,   683,   693,   716,  1084,   674,   694,   708,
     717,   718,   721,   722,   738,   725,   730,  1386,   739,   449,
     761,   740,  1887,   741,  1099,  1394,  1395,   742,  1523,   441,
    1105,   819,   831,   899,   841,   908,   921,   743,  1403,   760,
    1404,  1405,  1406,  1407,  1408,  1119,   770,   446,  1411,   815,
     884,   447,   818,  1334,   448,  1738,   442,   443,   843,   834,
    1605,   840,  1555,   844,   887,   880,  1576,   898,   917,   922,
    1145,  1146,   923,  1617,   941,  1619,   944,   945,   957,   449,
    1863,  1155,   958,   959,   966,   960,  1161,   968,  1162,   321,
    1163,   321,   976,   994,  1056,   927,  1067,  1076,  1077,  1095,
    1100,  1118,   321,   444,   321,  1128,   321,   445,  1130,  1134,
    1136,   320,   773,   774,   775,   776,   777,  1149,  1150,   778,
     779,   780,   781,  1151,   782,   783,   784,   785,   786,   787,
     788,   789,  1254,  1222,  1152,   790,   791,   792,   793,   794,
    1499,   795,   796,  1153,   441,   797,  1154,  1160,  1178,   798,
     799,   800,  1164,  1176,  1223,   801,  1224,  1225,  1226,   444,
    1227,  1228,  1232,   445,  1229,  1230,  1231,  1233,  1234,   446,
    1248,   442,   443,   447,  1253,  1335,   448,  1235,   441,  1237,
    1236,  1238,  1239,  1693,  1249,  1250,   802,  1245,   803,   804,
     805,   806,   807,   808,   809,   810,   811,   812,  1255,   441,
    1280,   449,  1256,  1265,  1267,   442,   443,  1269,   813,   814,
    1277,  1281,  1292,  1290,   321,  1291,  1298,  1306,  1307,  1308,
    1318,  1319,  1322,  1353,  1867,   446,   442,   443,  1329,   447,
    1311,  1336,   448,   866,   867,   868,   869,   870,   871,   872,
     873,  1328,  1332,   441,  1338,  1714,  1341,  1345,  1346,  1349,
    1350,   320,   874,   320,  1331,  1352,  1354,   449,  1359,  1360,
    1363,  1384,  1364,  1366,   320,  1725,   320,  1385,   320,   875,
     442,   443,   671,  1387,   444,  1396,   321,  1400,   445,  1401,
    1402,   876,   877,   878,  1409,  1453,  1706,   854,   855,   856,
     857,   858,   859,   860,   861,  1454,   321,  1698,  1468,  1456,
    1075,  1457,  1470,  1463,  1483,  1464,  1480,  1380,   444,   631,
    1383,  1492,   445,  1481,   879,  1493,  1389,  1488,  1392,  1497,
    1505,  1503,  1504,   862,  1647,  1525,  1529,  1649,  1545,   444,
    1531,  1548,  1549,   445,  1550,   863,   864,   865,  1551,  1552,
     446,   736,  1557,  1562,   447,  1559,  1337,   448,  1560,  1435,
    1566,  1437,  1567,  1442,  1561,  1443,  1632,  1446,  1572,  1633,
    1604,  1448,  1606,  1450,  1611,  1452,  1636,  1612,  1638,  1641,
    1640,  1614,   449,   444,   446,  1458,   320,   445,   447,  1635,
    1339,   448,  1616,  1075,  1618,  1620,  1645,  1624,   771,   772,
    1653,  1634,  1648,  1650,  1195,   446,  1651,  1657,  1659,   447,
    1660,  1347,   448,  1658,  1661,  1662,   449,  1476,  1663,  1665,
    1664,  1667,  1669,  1678,  1677,  1680,  1681,  1482,  1686,  1689,
    1715,  1699,  1487,  1716,  1489,  1700,  1722,   449,  1719,  1733,
    1748,  1734,  1735,  1496,  1750,  1736,  1498,  1737,   320,   446,
     441,  1746,  1751,   447,  1753,  1507,   448,  1823,  1759,  1760,
    1761,  1785,  1827,   441,  1762,   927,  1763,  1787,   320,  1768,
    1776,  1782,  1784,  1802,  1821,  1877,  1803,   442,   443,  1804,
    1805,   449,  1806,  1367,  1807,  1815,  1838,  1825,  1530,  1816,
     442,   443,  1851,   321,  1840,  1841,  1541,  1542,  1543,  1842,
    1845,   736,  1846,  1889,  1847,  1849,  1874,  1873,  1878,  1767,
    1854,   956,  1875,  1876,  1894,  1556,   132,    20,  1558,  1864,
    1865,  1881,  1918,  1905,  1919,  1923,  1926,  1564,   135,  1935,
    1082,  1934,   773,   774,   775,   776,   777,  1083,   422,   778,
     779,   780,   781,  1771,   782,   783,   784,   785,   786,   787,
     788,   789,  1571,  1304,   441,   790,   791,   792,   793,   794,
     975,   795,   796,   979,  1786,   797,  1070,    26,  1690,   798,
     799,   800,  1789,  1833,  1790,   801,  1727,  1834,  1900,  1835,
     444,   442,   443,    94,   445,  1903,  1299,  1490,   698,  1300,
    1622,   431,  1623,   444,   700,   928,  1880,   445,   701,  1629,
       0,  1917,   524,   731,   732,   702,   802,   441,   803,   804,
     805,   806,   807,   808,   809,   810,   811,   812,   704,     0,
    1929,   705,   746,   747,   748,   749,   750,     0,   813,   814,
       0,     0,     0,     0,   442,   443,     0,     0,     0,     0,
    1652,     0,     0,     0,     0,     0,   446,     0,     0,     0,
     447,     0,  1512,   448,     0,   320,     0,     0,  1671,   446,
       0,  1861,     0,   447,     0,  1520,   448,     0,     0,     0,
    1195,     0,     0,     0,     0,  1684,  1685,     0,   449,     0,
       0,     0,     0,     0,   444,     0,     0,     0,   445,     0,
       0,   449,     0,     0,     0,     0,  1694,     0,     0,     0,
       0,     0,  1696,  1697,     0,     0,     0,     0,  1702,  1890,
       0,     0,     0,     0,   891,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   771,   772,  1902,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   444,  1912,     0,
    1914,   445,     0,     0,  1075,  1195,     0,     0,     0,     0,
     446,     0,     0,     0,   447,     0,  1707,   448,     0,     0,
       0,     0,  1075,     0,   771,   772,     0,  1931,  1720,  1195,
       0,  1721,     0,  1723,     0,     0,     0,     0,     0,     0,
       0,     0,   449,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   927,  1740,  1741,  1742,  1743,
       0,     0,     0,   446,     0,     0,     0,   447,     0,  1711,
     448,     0,     0,     0,     0,     0,  1752,   988,   989,     0,
       0,   990,   991,   992,   993,     0,   995,     0,     0,     0,
       0,     0,     0,  1005,     0,   449,  1766,  1018,  1019,  1021,
    1022,  1024,  1027,  1028,  1029,  1030,  1032,  1033,  1034,  1035,
    1036,  1037,  1038,  1039,  1040,  1041,  1042,     0,     0,     0,
       0,   775,   776,     0,     0,     0,     0,     0,     0,   781,
    1797,   782,   783,   784,   785,   786,   787,   788,   789,     0,
       0,     0,   790,   791,   792,   793,   794,  1813,     0,     0,
       0,     0,  1817,  1818,     0,     0,     0,     0,   773,   774,
     775,   776,   777,     0,     0,   778,   779,   780,   781,     0,
     782,   783,   784,   785,   786,   787,   788,   789,     0,     0,
       0,   790,   791,   792,   793,   794,     0,   795,   796,     0,
       0, -1000,     0,     0,  1093,   798,   799,   800,     0,     0,
       0, -1000,   810,   811,   812,     0,     0,     0,  1850,     0,
       0,     0,  1853,     0,     0,   813,   814,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   802,     0,   803,   804,   805,   806,   807,   808,
     809,   810,   811,   812,     0,     0,     0,     0,     0,     0,
    1813,     0,     0,     0,   813,   814,     0,     0,     0,     0,
       0,     0,     0,     0,  1888,     0,     0,     0,     0,     0,
       0,     0,     0,  1893,     0,     0,     0,     0,     0,     0,
       0,     0,  1220,  1901,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1921,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1180,     0,  1240,     0,   537,
     538,     3,     0,  -124,  -109,  -109,     0,  -121,     0,   539,
     540,   541,   542,   543,     0,     0,     0,     0,     0,   544,
    1181,   545,  1182,  1183,     0,   546,     0,     0,     0,     0,
       0,     0,  1184,   547,  1185,     0,  -126,     0,  1186,   548,
       0,     0,   549,     0,     8,   550,  1187,     0,  1188,   551,
       0,     0,  1189,  1190,     0,     0,     0,     0,     0,  1191,
       0,     0,   553,   554,     0,   246,   247,   248,  1220,   250,
     251,   252,   253,   254,   555,   256,   257,   258,   259,   260,
     261,   262,   263,   264,   265,   266,     0,   268,   269,   270,
       0,     0,   273,   274,   275,   276,   277,   278,   279,   280,
     281,   282,   283,   284,   285,   286,   287,   288,   289,   290,
     291,   292,   293,   294,   295,   296,   297,   298,   299,   300,
     301,   302,   303,   304,   305,   306,   307,   308,   309,   310,
     311,   312,   313,   314,   315,   556,   557,   558,  1192,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   559,   560,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   561,     0,    58,     0,     0,     0,     0,
       0,     0,     0,   562,   563,   564,   565,   566,     0,   567,
       0,   568,   569,   570,     0,   571,   572,   573,   574,   575,
     576,    59,     0,    13,   577,     0,     0,     0,     0,  1455,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,   579,   580,     0,    14,   240,     0,   581,   582,     0,
       0,   241,     0,     0,     0,     0,   583,   242,   584,     0,
     585,   586,    16,  1193,  1194,     0,     0,   243,     0,     0,
       0,     0,     0,     0,     0,   244,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     245,     0,     0,     0,     0,     0,     0,   246,   247,   248,
     249,   250,   251,   252,   253,   254,   255,   256,   257,   258,
     259,   260,   261,   262,   263,   264,   265,   266,   267,   268,
     269,   270,   271,   272,   273,   274,   275,   276,   277,   278,
     279,   280,   281,   282,   283,   284,   285,   286,   287,   288,
     289,   290,   291,   292,   293,   294,   295,   296,   297,   298,
     299,   300,   301,   302,   303,   304,   305,   306,   307,   308,
     309,   310,   311,   312,   313,   314,   315,   316,   317,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,  1577,  1578,  1579,  1580,
    1581,  1582,  1583,  1584,  1585,  1586,  1587,  1590,  1591,  1594,
    1595,  1596,  1597,  1598,  1599,  1600,  1601,    58,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     318,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    59,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1180,     0,     0,     0,   537,   538,     3,
       0,  -124,  -109,  -109,     0,  -121,     0,   539,   540,   541,
     542,   543,     0,     0,     0,     0,     0,   544,  1181,   545,
    1182,  1183,   319,   546,     0,     0,     0,   647,     0,     0,
    1184,   547,  1185,     0,  -126,     0,  1186,   548,     0,     0,
     549,     0,     8,   550,  1187,     0,  1188,   551,     0,     0,
    1189,  1190,     0,     0,     0,     0,     0,  1191,     0,     0,
     553,   554,     0,   246,   247,   248,     0,   250,   251,   252,
     253,   254,   555,   256,   257,   258,   259,   260,   261,   262,
     263,   264,   265,   266,     0,   268,   269,   270,     0,  1220,
     273,   274,   275,   276,   277,   278,   279,   280,   281,   282,
     283,   284,   285,   286,   287,   288,   289,   290,   291,   292,
     293,   294,   295,   296,   297,   298,   299,   300,   301,   302,
     303,   304,   305,   306,   307,   308,   309,   310,   311,   312,
     313,   314,   315,   556,   557,   558,  1192,     0,     0,     0,
     -90,     0,     0,     0,     0,     0,     0,     0,     0,   559,
     560,   771,   772,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   561,     0,    58,     0,     0,     0,     0,     0,     0,
       0,   562,   563,   564,   565,   566,     0,   567,     0,   568,
     569,   570,     0,   571,   572,   573,   574,   575,   576,    59,
       0,    13,   577,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   578,   579,
     580,     0,    14,     0,     0,   581,   582,     0,     0,     0,
       0,     0,     0,     0,   583,     0,   584,     0,   585,   586,
      16,  1193,  -369,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1412,  1413,  1414,
    1415,  1416,  1417,  1418,  1419,   773,   774,   775,   776,   777,
    1420,  1421,   778,   779,   780,   781,  1422,   782,   783,   784,
     785,   786,   787,   788,   789,  1423,  1424,  1425,   790,   791,
     792,   793,   794,  1426,   795,   796,  1427,  1428,   797,     0,
       0,     0,   798,   799,   800,  1429,  1430,  1431,   801,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1860,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1220,     0,     0,  1432,   802,
       0,   803,   804,   805,   806,   807,   808,   809,   810,   811,
     812,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   813,   814,     0,     0,     0,     0,     0,  1180,     0,
       0,     0,   537,   538,     3,     0,  -124,  -109,  -109,     0,
    -121,     0,   539,   540,   541,   542,   543,  1860,     0,     0,
       0,     0,   544,  1181,   545,  1182,  1183,     0,   546,     0,
       0,     0,     0,     0,     0,  1184,   547,  1185,     0,  -126,
    1220,  1186,   548,     0,     0,   549,     0,     8,   550,  1187,
       0,  1188,   551,     0,     0,  1189,  1190,     0,     0,  1860,
       0,     0,  1191,     0,  1220,   553,   554,     0,   246,   247,
     248,     0,   250,   251,   252,   253,   254,   555,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,   266,     0,
     268,   269,   270,     0,     0,   273,   274,   275,   276,   277,
     278,   279,   280,   281,   282,   283,   284,   285,   286,   287,
     288,   289,   290,   291,   292,   293,   294,   295,   296,   297,
     298,   299,   300,   301,   302,   303,   304,   305,   306,   307,
     308,   309,   310,   311,   312,   313,   314,   315,   556,   557,
     558,  1192,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   559,   560,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   561,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   562,   563,   564,   565,
     566,     0,   567,     0,   568,   569,   570,     0,   571,   572,
     573,   574,   575,   576,    59,     0,    13,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,   579,   580,     0,    14,     0,     0,
     581,   582,     0,     0,     0,     0,     0,     0,     0,   583,
       0,   584,     0,   585,   586,    16,  1193,  -395,  1180,     0,
       0,     0,   537,   538,     3,     0,  -124,  -109,  -109,     0,
    -121,     0,   539,   540,   541,   542,   543,     0,     0,     0,
       0,     0,   544,  1181,   545,  1182,  1183,     0,   546,     0,
       0,     0,     0,     0,     0,  1184,   547,  1185,     0,  -126,
       0,  1186,   548,     0,     0,   549,     0,     8,   550,  1187,
       0,  1188,   551,     0,     0,  1189,  1190,     0,     0,     0,
       0,     0,  1191,     0,     0,   553,   554,     0,   246,   247,
     248,     0,   250,   251,   252,   253,   254,   555,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,   266,     0,
     268,   269,   270,     0,     0,   273,   274,   275,   276,   277,
     278,   279,   280,   281,   282,   283,   284,   285,   286,   287,
     288,   289,   290,   291,   292,   293,   294,   295,   296,   297,
     298,   299,   300,   301,   302,   303,   304,   305,   306,   307,
     308,   309,   310,   311,   312,   313,   314,   315,   556,   557,
     558,  1192,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   559,   560,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   561,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   562,   563,   564,   565,
     566,     0,   567,     0,   568,   569,   570,     0,   571,   572,
     573,   574,   575,   576,    59,     0,    13,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,   579,   580,     0,    14,     0,     0,
     581,   582,     0,     0,     0,     0,     0,     0,     0,   583,
       0,   584,     0,   585,   586,    16,  1193,  -366,  1180,     0,
       0,     0,   537,   538,     3,     0,  -124,  -109,  -109,     0,
    -121,     0,   539,   540,   541,   542,   543,     0,     0,     0,
       0,     0,   544,  1181,   545,  1182,  1183,     0,   546,     0,
       0,     0,     0,     0,     0,  1184,   547,  1185,     0,  -126,
       0,  1186,   548,     0,     0,   549,     0,     8,   550,  1187,
       0,  1188,   551,     0,     0,  1189,  1190,     0,     0,     0,
       0,     0,  1191,     0,     0,   553,   554,     0,   246,   247,
     248,     0,   250,   251,   252,   253,   254,   555,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,   266,     0,
     268,   269,   270,     0,     0,   273,   274,   275,   276,   277,
     278,   279,   280,   281,   282,   283,   284,   285,   286,   287,
     288,   289,   290,   291,   292,   293,   294,   295,   296,   297,
     298,   299,   300,   301,   302,   303,   304,   305,   306,   307,
     308,   309,   310,   311,   312,   313,   314,   315,   556,   557,
     558,  1192,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   559,   560,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   561,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   562,   563,   564,   565,
     566,     0,   567,     0,   568,   569,   570,     0,   571,   572,
     573,   574,   575,   576,    59,     0,    13,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,   579,   580,     0,    14,     0,     0,
     581,   582,     0,     0,     0,     0,     0,     0,     0,   583,
       0,   584,     0,   585,   586,    16,  1193,  -100,  1180,     0,
       0,     0,   537,   538,     3,     0,  -124,  -109,  -109,     0,
    -121,     0,   539,   540,   541,   542,   543,     0,     0,     0,
       0,     0,   544,  1181,   545,  1182,  1183,     0,   546,     0,
       0,     0,     0,     0,     0,  1184,   547,  1185,     0,  -126,
       0,  1186,   548,     0,     0,   549,     0,     8,   550,  1187,
       0,  1188,   551,     0,     0,  1189,  1190,     0,     0,     0,
       0,     0,  1191,     0,     0,   553,   554,     0,   246,   247,
     248,     0,   250,   251,   252,   253,   254,   555,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,   266,     0,
     268,   269,   270,     0,     0,   273,   274,   275,   276,   277,
     278,   279,   280,   281,   282,   283,   284,   285,   286,   287,
     288,   289,   290,   291,   292,   293,   294,   295,   296,   297,
     298,   299,   300,   301,   302,   303,   304,   305,   306,   307,
     308,   309,   310,   311,   312,   313,   314,   315,   556,   557,
     558,  1192,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   559,   560,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   561,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   562,   563,   564,   565,
     566,     0,   567,     0,   568,   569,   570,     0,   571,   572,
     573,   574,   575,   576,    59,     0,    13,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,   579,   580,     0,    14,     0,     0,
     581,   582,     0,     0,     0,     0,     0,     0,     0,   583,
       0,   584,     0,   585,   586,    16,  1193,  -105,   537,   538,
       0,     0,     0,     0,     0,     0,     0,     0,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,   970,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,   634,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,   754,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
     755,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   971,     0,   584,   972,   585,
     586,   751,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,   752,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,   754,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,   755,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,   751,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,   752,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,   634,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,  1114,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,   754,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,   755,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,   634,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,   754,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
     755,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,  1438,     0,   584,  1439,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,   754,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,   755,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
    1459,     0,   584,  1460,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,   634,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,   754,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
     755,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,  1052,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,  1074,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,   754,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
     755,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,  1369,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,  1444,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,   634,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,  1466,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,  1526,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,  1074,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,   754,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
     755,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,   634,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,   644,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,   845,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,  1023,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,  1074,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,  1167,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,  1379,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,  1382,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,  1388,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,  1391,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,  1670,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,  1701,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,     0,   545,     0,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
       0,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,  1812,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,     0,     0,   537,   538,
     583,     0,   584,     0,   585,   586,     0,   587,   539,   540,
     541,   542,   543,     0,     0,     0,     0,     0,   544,     0,
     545,     0,     0,     0,   546,     0,     0,     0,     0,     0,
       0,     0,   547,     0,     0,     0,     0,     0,   548,     0,
       0,   549,     0,     0,   550,     0,     0,     0,   551,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   552,     0,
       0,   553,   554,     0,   246,   247,   248,     0,   250,   251,
     252,   253,   254,   555,   256,   257,   258,   259,   260,   261,
     262,   263,   264,   265,   266,     0,   268,   269,   270,     0,
       0,   273,   274,   275,   276,   277,   278,   279,   280,   281,
     282,   283,   284,   285,   286,   287,   288,   289,   290,   291,
     292,   293,   294,   295,   296,   297,   298,   299,   300,   301,
     302,   303,   304,   305,   306,   307,   308,   309,   310,   311,
     312,   313,   314,   315,   556,   557,   558,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     559,   560,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   561,     0,    58,     0,     0,     0,     0,     0,
       0,     0,   562,   563,   564,   565,   566,     0,   567,     0,
     568,   569,   570,     0,   571,   572,   573,   574,   575,   576,
      59,     0,     0,   577,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   578,
     579,   580,     0,    14,     0,     0,   581,   582,     0,     0,
       0,     0,     0,   537,   538,   583,     0,   584,     0,   585,
     586,     0,   587,   539,   540,   541,   542,   543,     0,     0,
       0,     0,     0,   544,  1181,   545,  1182,     0,     0,   546,
       0,     0,     0,     0,     0,     0,     0,   547,     0,     0,
       0,     0,     0,   548,     0,     0,   549,     0,     0,   550,
    1187,     0,     0,   551,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   552,     0,     0,   553,   554,     0,   246,
     247,   248,     0,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,   556,
     557,   558,  1192,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   559,   560,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   561,     0,    58,
       0,     0,     0,     0,     0,     0,     0,   562,   563,   564,
     565,   566,     0,   567,     0,   568,   569,   570,     0,   571,
     572,   573,   574,   575,   576,    59,     0,     0,   577,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   578,   579,   580,     0,    14,     0,
       0,   581,   582,     0,     0,     0,   537,   538,     0,     0,
     583,     0,   584,     0,   585,   586,   539,   540,   541,   542,
     543,     0,     0,     0,     0,     0,   544,     0,   545,     0,
       0,     0,   546,     0,     0,     0,     0,     0,     0,     0,
     547,     0,     0,     0,     0,     0,   548,     0,     0,   549,
       0,     0,   550,     0,     0,     0,   551,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   552,     0,     0,   553,
     554,     0,   246,   247,   248,     0,   250,   251,   252,   253,
     254,   555,   256,   257,   258,   259,   260,   261,   262,   263,
     264,   265,   266,     0,   268,   269,   270,     0,     0,   273,
     274,   275,   276,   277,   278,   279,   280,   281,   282,   283,
     284,   285,   286,   287,   288,   289,   290,   291,   292,   293,
     294,   295,   296,   297,   298,   299,   300,   301,   302,   303,
     304,   305,   306,   307,   308,   309,   310,   311,   312,   313,
     314,   315,   556,   557,   558,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   559,   560,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     561,     0,    58,     0,     0,     0,     0,     0,     0,     0,
     562,   563,   564,   565,   566,     0,   567,     0,   568,   569,
     570,   745,   571,   572,   573,   574,   575,   576,    59,     0,
       0,   577,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   578,   579,   580,
       0,    14,     0,     0,   581,   582,     0,     0,     0,   537,
     538,     0,     0,   583,     0,   584,     0,   585,   586,   539,
     540,   541,   542,   543,     0,     0,     0,     0,     0,   544,
       0,   545,     0,     0,     0,   546,     0,     0,     0,     0,
       0,     0,     0,   547,     0,     0,     0,     0,     0,   548,
       0,     0,   549,     0,     0,   550,     0,     0,     0,   551,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   552,
       0,     0,   553,   554,     0,   246,   247,   248,     0,   250,
     251,   252,   253,   254,   555,   256,   257,   258,   259,   260,
     261,   262,   263,   264,   265,   266,     0,   268,   269,   270,
       0,     0,   273,   274,   275,   276,   277,   278,   279,   280,
     281,   282,   283,   284,   285,   286,   287,   288,   289,   290,
     291,   292,   293,   294,   295,   296,   297,   298,   299,   300,
     301,   302,   303,   304,   305,   306,   307,   308,   309,   310,
     311,   312,   313,   314,   315,   556,   557,   558,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   559,   560,     0,     0,     0,     0,     0,     0,     0,
     890,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   561,     0,    58,     0,     0,     0,     0,
       0,     0,     0,   562,   563,   564,   565,   566,     0,   567,
       0,   568,   569,   570,     0,   571,   572,   573,   574,   575,
     576,    59,     0,     0,   577,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     578,   579,   580,     0,    14,     0,     0,   581,   582,     0,
       0,     0,   537,   538,     0,     0,   583,     0,   584,     0,
     585,   586,   539,   540,   541,   542,   543,     0,     0,  1031,
       0,     0,   544,     0,   545,     0,     0,     0,   546,     0,
       0,     0,     0,     0,     0,     0,   547,     0,     0,     0,
       0,     0,   548,     0,     0,   549,     0,     0,   550,     0,
       0,     0,   551,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   552,     0,     0,   553,   554,     0,   246,   247,
     248,     0,   250,   251,   252,   253,   254,   555,   256,   257,
     258,   259,   260,   261,   262,   263,   264,   265,   266,     0,
     268,   269,   270,     0,     0,   273,   274,   275,   276,   277,
     278,   279,   280,   281,   282,   283,   284,   285,   286,   287,
     288,   289,   290,   291,   292,   293,   294,   295,   296,   297,
     298,   299,   300,   301,   302,   303,   304,   305,   306,   307,
     308,   309,   310,   311,   312,   313,   314,   315,   556,   557,
     558,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   559,   560,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   561,     0,    58,     0,
       0,     0,     0,     0,     0,     0,   562,   563,   564,   565,
     566,     0,   567,     0,   568,   569,   570,     0,   571,   572,
     573,   574,   575,   576,    59,     0,     0,   577,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   578,   579,   580,     0,    14,     0,     0,
     581,   582,     0,     0,     0,   537,   538,     0,     0,   583,
       0,   584,     0,   585,   586,   539,   540,   541,   542,   543,
       0,     0,     0,     0,     0,   544,     0,   545,     0,     0,
       0,   546,     0,     0,     0,     0,     0,     0,     0,   547,
       0,     0,     0,     0,     0,   548,     0,     0,   549,     0,
       0,   550,     0,     0,     0,   551,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   552,     0,     0,   553,   554,
       0,   246,   247,   248,     0,   250,   251,   252,   253,   254,
     555,   256,   257,   258,   259,   260,   261,   262,   263,   264,
     265,   266,     0,   268,   269,   270,     0,     0,   273,   274,
     275,   276,   277,   278,   279,   280,   281,   282,   283,   284,
     285,   286,   287,   288,   289,   290,   291,   292,   293,   294,
     295,   296,   297,   298,   299,   300,   301,   302,   303,   304,
     305,   306,   307,   308,   309,   310,   311,   312,   313,   314,
     315,   556,   557,   558,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   559,   560,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   561,
       0,    58,     0,     0,     0,     0,     0,     0,     0,   562,
     563,   564,   565,   566,     0,   567,     0,   568,   569,   570,
       0,   571,   572,   573,   574,   575,   576,    59,     0,   240,
     577,     0,     0,     0,     0,   241,     0,     0,     0,     0,
       0,   242,     0,     0,     0,     0,   578,   579,   580,     0,
      14,   243,     0,   581,   582,     0,     0,     0,     0,   244,
       0,     0,   583,     0,   584,     0,   585,   586,     0,     0,
       0,     0,     0,     0,   245,     0,     0,     0,     0,     0,
       0,   246,   247,   248,   249,   250,   251,   252,   253,   254,
     255,   256,   257,   258,   259,   260,   261,   262,   263,   264,
     265,   266,   267,   268,   269,   270,   271,   272,   273,   274,
     275,   276,   277,   278,   279,   280,   281,   282,   283,   284,
     285,   286,   287,   288,   289,   290,   291,   292,   293,   294,
     295,   296,   297,   298,   299,   300,   301,   302,   303,   304,
     305,   306,   307,   308,   309,   310,   311,   312,   313,   314,
     315,   316,   317,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    58,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   318,   771,   772,     0,   240,     0,
       0,     0,     0,     0,   241,     0,     0,   827,     0,    13,
     242,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     243,     0,     0,     0,     0,     0,     0,     0,   244,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   245,     0,     0,   319,     0,    16,     0,
     246,   247,   248,   249,   250,   251,   252,   253,   254,   255,
     256,   257,   258,   259,   260,   261,   262,   263,   264,   265,
     266,   267,   268,   269,   270,   271,   272,   273,   274,   275,
     276,   277,   278,   279,   280,   281,   282,   283,   284,   285,
     286,   287,   288,   289,   290,   291,   292,   293,   294,   295,
     296,   297,   298,   299,   300,   301,   302,   303,   304,   305,
     306,   307,   308,   309,   310,   311,   312,   313,   314,   315,
     316,   317,     0,     0,     0,     0,     0,     0,     0,   773,
     774,   775,   776,   777,     0,     0,   778,   779,   780,   781,
       0,   782,   783,   784,   785,   786,   787,   788,   789,     0,
       0,     0,   790,   791,   792,   793,   794,     0,   795,   796,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      58,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   318,     0,   240,     0,     0,   457,   458,
       0,   241,     0,     0,     0,     0,    59,   242,     0,     0,
       0,     0,     0,     0,     0,   459,     0,   243,   806,   807,
     808,   809,   810,   811,   812,   244,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   813,   814,     0,     0,     0,
     245,     0,     0,     0,     0,   319,     0,   246,   247,   248,
     249,   250,   251,   252,   253,   254,   255,   256,   257,   258,
     259,   260,   261,   262,   263,   264,   265,   266,   267,   268,
     269,   270,   271,   272,   273,   274,   275,   276,   277,   278,
     279,   280,   281,   282,   283,   284,   285,   286,   287,   288,
     289,   290,   291,   292,   293,   294,   295,   296,   297,   298,
     299,   300,   301,   302,   303,   304,   305,   306,   307,   308,
     309,   310,   311,   312,   313,   314,   315,   316,   317,   771,
     772,     0,     0,     0,   460,   461,   462,   463,   464,   465,
     466,   467,   468,   469,   470,   471,   472,   473,   474,   475,
     476,   477,     0,   478,   479,   480,   481,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     482,   483,   484,   485,   486,     0,     0,    58,     0,   487,
     488,   489,   490,   491,   492,   493,     0,     0,     0,     0,
     318,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   827,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   494,   495,     0,   496,   497,
     498,   499,   500,   501,   502,   503,   504,   505,   771,   772,
     506,   507,     0,     0,     0,     0,     0,     0,   508,   509,
       0,     0,   319,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   773,   774,   775,   776,   777,     0,     0,
     778,   779,   780,   781,     0,   782,   783,   784,   785,   786,
     787,   788,   789,     0,     0,     0,   790,   791,   792,   793,
     794,     0,   795,   796,     0,     0,     0,     0,     0,     0,
     798,   799,   800,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   771,
     772,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   802,     0,   803,
     804,   805,   806,   807,   808,   809,   810,   811,   812,     0,
     771,   772,     0,     0,     0,     0,     0,     0,     0,   813,
     814,     0,   773,   774,   775,   776,   777,     0,     0,   778,
     779,   780,   781,     0,   782,   783,   784,   785,   786,   787,
     788,   789,     0,     0,     0,   790,   791,   792,   793,   794,
       0,   795,   796,     0,     0,     0,     0,     0,     0,   798,
       0,   800,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   803,   804,
     805,   806,   807,   808,   809,   810,   811,   812,   771,   772,
       0,     0,     0,   773,   774,   775,   776,   777,   813,   814,
     778,   779,   780,   781,     0,   782,   783,   784,   785,   786,
     787,   788,   789,     0,     0,     0,   790,   791,   792,   793,
     794,     0,   795,   796,   773,   774,   775,   776,   777,     0,
     798,   778,   779,   780,   781,     0,   782,   783,   784,   785,
     786,   787,   788,   789,     0,     0,     0,   790,   791,   792,
     793,   794,     0,   795,   796,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   803,
     804,   805,   806,   807,   808,   809,   810,   811,   812,   771,
     772,     0,     0,     0,     0,     0,     0,     0,     0,   813,
     814,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     803,   804,   805,   806,   807,   808,   809,   810,   811,   812,
     771,   772,     0,     0,     0,     0,     0,     0,     0,     0,
     813,   814,   773,   774,   775,   776,   777,     0,     0,   778,
     779,   780,   781,     0,   782,   783,   784,   785,   786,   787,
     788,   789,     0,     0,     0,   790,   791,   792,   793,   794,
       0,   795,   796,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   804,
     805,   806,   807,   808,   809,   810,   811,   812,   771,   772,
       0,     0,     0,   773,   774,   775,   776,   777,   813,   814,
     778,   779,   780,   781,     0,   782,   783,   784,   785,   786,
     787,   788,   789,     0,     0,     0,   790,   791,   792,   793,
     794,     0,   795,   796,   773,   774,   775,   776,   777,     0,
       0,   778,     0,     0,   781,     0,   782,   783,   784,   785,
     786,   787,   788,   789,     0,     0,     0,   790,   791,   792,
     793,   794,     0,   795,   796,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   805,   806,   807,   808,   809,   810,   811,   812,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   813,
     814,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   806,   807,   808,   809,   810,   811,   812,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     813,   814,   773,   774,   775,   776,     0,     0,     0,     0,
       0,     0,   781,     0,   782,   783,   784,   785,   786,   787,
     788,   789,     0,     0,     0,   790,   791,   792,   793,   794,
       0,   795,   796,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   980,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   808,   809,   810,   811,   812,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   813,   814,
     246,   247,   248,     0,   250,   251,   252,   253,   254,   555,
     256,   257,   258,   259,   260,   261,   262,   263,   264,   265,
     266,     0,   268,   269,   270,     0,     0,   273,   274,   275,
     276,   277,   278,   279,   280,   281,   282,   283,   284,   285,
     286,   287,   288,   289,   290,   291,   292,   293,   294,   295,
     296,   297,   298,   299,   300,   301,   302,   303,   304,   305,
     306,   307,   308,   309,   310,   311,   312,   313,   314,   315,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   984,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   981,     0,     0,     0,     0,
       0,     0,     0,   246,   247,   248,   982,   250,   251,   252,
     253,   254,   555,   256,   257,   258,   259,   260,   261,   262,
     263,   264,   265,   266,     0,   268,   269,   270,     0,     0,
     273,   274,   275,   276,   277,   278,   279,   280,   281,   282,
     283,   284,   285,   286,   287,   288,   289,   290,   291,   292,
     293,   294,   295,   296,   297,   298,   299,   300,   301,   302,
     303,   304,   305,   306,   307,   308,   309,   310,   311,   312,
     313,   314,   315,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1006,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   985,     0,
       0,     0,     0,     0,     0,     0,   246,   247,   248,   986,
     250,   251,   252,   253,   254,   555,   256,   257,   258,   259,
     260,   261,   262,   263,   264,   265,   266,     0,   268,   269,
     270,     0,     0,   273,   274,   275,   276,   277,   278,   279,
     280,   281,   282,   283,   284,   285,   286,   287,   288,   289,
     290,   291,   292,   293,   294,   295,   296,   297,   298,   299,
     300,   301,   302,   303,   304,   305,   306,   307,   308,   309,
     310,   311,   312,   313,   314,   315,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1010,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,  1007,     0,     0,     0,     0,     0,     0,     0,   246,
     247,   248,  1008,   250,   251,   252,   253,   254,   555,   256,
     257,   258,   259,   260,   261,   262,   263,   264,   265,   266,
       0,   268,   269,   270,     0,     0,   273,   274,   275,   276,
     277,   278,   279,   280,   281,   282,   283,   284,   285,   286,
     287,   288,   289,   290,   291,   292,   293,   294,   295,   296,
     297,   298,   299,   300,   301,   302,   303,   304,   305,   306,
     307,   308,   309,   310,   311,   312,   313,   314,   315,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1014,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1011,     0,     0,     0,     0,     0,
       0,     0,   246,   247,   248,  1012,   250,   251,   252,   253,
     254,   555,   256,   257,   258,   259,   260,   261,   262,   263,
     264,   265,   266,     0,   268,   269,   270,     0,     0,   273,
     274,   275,   276,   277,   278,   279,   280,   281,   282,   283,
     284,   285,   286,   287,   288,   289,   290,   291,   292,   293,
     294,   295,   296,   297,   298,   299,   300,   301,   302,   303,
     304,   305,   306,   307,   308,   309,   310,   311,   312,   313,
     314,   315,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1241,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1015,     0,     0,
       0,     0,     0,     0,     0,   246,   247,   248,  1016,   250,
     251,   252,   253,   254,   555,   256,   257,   258,   259,   260,
     261,   262,   263,   264,   265,   266,     0,   268,   269,   270,
       0,     0,   273,   274,   275,   276,   277,   278,   279,   280,
     281,   282,   283,   284,   285,   286,   287,   288,   289,   290,
     291,   292,   293,   294,   295,   296,   297,   298,   299,   300,
     301,   302,   303,   304,   305,   306,   307,   308,   309,   310,
     311,   312,   313,   314,   315,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   338,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1242,     0,   339,     0,   340,     0,   341,   342,   343,   344,
     345,  1243,   346,   347,   348,   349,   350,   351,   352,   353,
     354,   355,   356,     0,   357,   358,   359,     0,     0,   360,
     361,   362,   363,   364,   365,   366,   367,   368,   369,   370,
     371,   372,   373,   374,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   398,   399,   400,
     401,   402,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   403,   404,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   246,   247,   248,     0,   250,   251,   252,   253,
     254,   555,   256,   257,   258,   259,   260,   261,   262,   263,
     264,   265,   266,     0,   268,   269,   270,     0,   405,   273,
     274,   275,   276,   277,   278,   279,   280,   281,   282,   283,
     284,   285,   286,   287,   288,   289,   290,   291,   292,   293,
     294,   295,   296,   297,   298,   299,   300,   301,   302,   303,
     304,   305,   306,   307,   308,   309,   310,   311,   312,   313,
     314,   315,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1043,
    1044,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1045,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1046,     0,
       0,     0,     0,     0,     0,     0,     0,   339,     0,   340,
       0,   341,   342,   343,   344,   345,     0,   346,   347,   348,
     349,   350,   351,   352,   353,   354,   355,   356,     0,   357,
     358,   359,  1047,  1048,   360,   361,   362,   363,   364,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,   339,     0,   340,
       0,   341,   342,   343,   344,   345,     0,   346,   347,   348,
     349,   350,   351,   352,   353,   354,   355,   356,     0,   357,
     358,   359,     0,     0,   360,   361,   362,   363,   364,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,   400,   401,   402,     0,     0,     0,
     339,     0,   340,   652,   341,   342,   343,   344,   345,     0,
     346,   347,   348,   349,   350,   351,   352,   353,   354,   355,
     356,     0,   357,   358,   359,     0,     0,   360,   361,   362,
     363,   364,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   398,   399,   400,   401,   402,
       0,     0,     0,   654,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   852
};

static const yytype_int16 yycheck[] =
{
       1,    14,    15,   104,   210,   179,   152,   153,   440,   684,
     584,   680,   541,    45,  1183,   892,   541,  1160,   452,    20,
      21,    22,   756,   757,   822,   692,   824,   622,   826,   624,
     760,   626,  1555,   239,  1089,   210,    81,   651,  1329,     8,
     650,     5,   971,    19,    22,   939,    19,    20,    20,    50,
      51,    64,    65,    66,    86,    15,    16,   631,  1821,   979,
    1278,  1524,    20,  1821,   239,  1576,   189,  1821,  1821,  1821,
     165,    40,   165,   165,    33,    46,   188,   190,   217,    57,
       5,     6,   219,   942,  1078,    33,    33,   190,    20,   166,
     165,    20,   105,   106,   107,   108,    69,   531,    12,   208,
      25,   166,   836,  1097,   136,   137,    31,   139,   234,    23,
      24,  1166,    60,    61,  1518,   457,   458,   256,   183,   190,
    1883,   258,   192,   193,   194,  1883,  1747,    34,   254,  1883,
    1883,  1883,   203,   256,   257,   230,   259,   230,   230,   713,
     235,   254,   235,    68,    69,  1761,   259,   259,    33,   252,
     724,   228,   217,   727,   231,   230,    63,     7,     0,   254,
     235,   254,  1925,   228,   200,     7,   833,  1925,   233,  1732,
     837,  1925,  1925,  1925,   145,    60,    61,   141,   142,   254,
     225,   217,  1745,  1706,   255,   255,   760,   917,    30,  1810,
      32,   925,    34,  1704,   928,   219,   219,   210,    40,   227,
      50,  1537,   217,   937,   219,    33,   940,   231,    50,   190,
     192,  1674,   194,   239,    56,   163,   141,   142,   254,   167,
    1363,  1390,   203,   224,  1144,   251,   239,   902,  1122,   189,
     258,   254,    60,    61,   258,  1798,  1799,  1573,    80,   146,
     970,   815,   416,   258,   217,  1174,  1650,  1651,   208,   209,
     219,   211,   212,   213,   214,   227,  1474,   217,   234,   926,
     220,   239,   408,  1667,  1123,  1669,   191,   413,   797,   227,
     234,   417,   797,   251,   233,   182,   236,   452,   163,   219,
     714,   229,   167,   252,   191,   233,   233,   235,   236,  1283,
     254,   260,   217,   252,   254,   227,   730,  1226,   227,   141,
     142,   165,   261,  1919,  1359,  1299,   319,   191,   166,   234,
     217,     5,     6,   261,   206,   206,   658,   229,   258,  1935,
     260,  1250,  1853,   219,    62,   217,   217,   252,   534,   535,
     536,  1735,  1736,   227,   259,   163,   217,   244,   166,   167,
     166,   235,  1746,   917,   229,   166,   230,   254,   233,  1880,
    1148,   236,   947,   228,  1523,   183,   531,   183,   254,   534,
     535,   536,   183,   255,   258,   191,   230,   227,  1659,   227,
     228,   235,   230,   418,   206,   233,   261,   219,   200,   166,
    1903,  1179,   977,   529,  1114,   217,  1832,   166,  1557,   230,
     254,   219,   166,     8,   227,   217,   183,   219,   240,   217,
     228,   229,   228,  1070,   183,   233,   200,   228,   236,   183,
     252,   617,   618,    21,    22,   621,   258,   623,   191,   625,
     166,    36,   254,   217,   191,  1871,    57,   633,  1103,   227,
     258,  1486,    63,   261,   254,  1169,   258,   183,   260,   452,
    1369,   228,   617,   618,   217,    33,   621,   239,   623,   228,
     625,  1118,   627,   146,   228,  1069,  1066,   255,   633,   251,
     254,   667,   668,   255,   198,   191,   227,   901,  1082,   191,
    1080,   227,    60,    61,   200,   650,  1143,   208,   200,   205,
     914,   915,   228,   217,   168,   169,   170,   171,   172,   173,
     924,   217,   667,   668,   255,   217,   930,   931,   932,   255,
     934,   217,   936,   227,   938,   239,   240,   227,   234,  1438,
     227,   218,   946,   234,   239,   200,  1393,   251,   531,    33,
     227,   534,   535,   536,   227,   227,   227,   239,   541,   542,
    1459,   255,   217,   254,   198,   255,   217,   165,   255,   714,
     168,   169,   170,   171,   172,   173,    60,    61,   561,   157,
     158,   253,   255,   217,   255,   730,  1699,   165,   198,   167,
     168,   169,   170,   171,   172,   173,   174,   251,   252,   234,
     178,   179,   180,   181,   182,   163,   240,   217,   166,   167,
     230,   227,   200,   234,   234,   218,   219,   251,   252,   254,
      15,    16,   218,   219,   227,   183,   771,   772,   231,   217,
     240,   227,   227,   254,   617,   618,   227,   253,   621,   235,
     623,   251,   625,   759,   627,   790,   791,   792,   227,   794,
     633,    57,   227,   251,   252,   258,  1221,    63,   206,   835,
     255,  1686,   258,   227,   255,  1433,   217,   650,   813,   217,
     228,   229,   227,   251,   252,   233,   255,   227,   236,   163,
     255,   227,  1226,   167,   667,   668,  1230,   217,  1827,  1326,
     835,   255,   675,   218,   219,   227,   227,   217,   253,   218,
     219,   227,   227,   261,   227,   255,  1250,   253,   227,  1608,
     235,  1255,   219,   684,    21,    22,   235,  1121,   227,   218,
     219,   253,   227,  1127,   255,  1864,  1865,  1626,   227,   255,
     217,   714,   255,   258,   218,   219,   235,   913,  1142,   258,
     916,   218,   219,   227,   920,   229,   255,   730,   253,   233,
     227,   235,   236,   427,   227,   221,   901,   146,   235,   258,
     227,  1900,   227,   437,   227,    64,    65,    66,   913,   914,
     915,   916,   227,   227,   258,   920,   450,   261,   761,   924,
     200,   258,   255,    33,   234,   930,   931,   932,   255,   934,
     255,   936,   255,   938,   939,   227,   227,   217,   231,   253,
     255,   946,   235,   146,   254,  1349,   105,   106,   107,   108,
      60,    61,  1356,   208,   209,   234,   211,   212,   213,   214,
     218,   219,   217,   255,   255,   220,   200,   218,   219,   227,
     218,   219,  1731,  1732,   206,   254,   227,   235,  1737,   227,
     217,   236,   206,   217,   235,   217,  1745,   235,  1747,   234,
     157,   158,   835,   217,    33,   258,   259,   206,   165,    47,
     258,   168,   169,   170,   171,   172,   173,   258,   217,   254,
     258,   178,   179,   180,   181,   182,    21,    22,   849,    67,
     851,    60,    61,    79,   218,   219,  1031,   217,  1064,   259,
     231,  1067,  1791,   227,   235,   206,   206,  1073,    94,  1798,
    1799,   235,   217,    99,   251,   101,   217,   217,   208,   209,
     210,  1810,   231,   163,   214,   253,   235,   167,   901,  1064,
      57,  1066,  1067,  1422,   258,  1424,    63,  1422,  1073,  1424,
     913,   914,   915,   916,   905,  1080,   230,   920,  1785,   233,
      57,   924,   217,   218,   251,   252,    63,   930,   931,   932,
     231,   934,   227,   936,   235,   938,   939,   217,   218,   600,
     634,   602,   603,   946,   208,   209,   210,   227,    33,   231,
     214,   217,   646,   235,  1873,   227,  1121,  1122,   230,   229,
     228,   233,  1127,   233,   163,   235,   236,   227,   167,   244,
     230,    33,   230,   233,  1538,    60,    61,  1142,    57,    57,
      57,   192,   193,   194,    63,    63,    63,   978,   221,   222,
     223,   261,   157,   158,   688,   221,   222,   231,    60,    61,
     165,   235,   167,   168,   169,   170,   171,   172,   173,   174,
    1434,    10,    11,   178,   179,   180,   181,   182,   207,   208,
    1744,   715,   716,  1447,  1400,  1401,   720,   221,   722,  1896,
     229,    33,   192,   219,   233,   217,   235,   236,   599,   600,
      57,   602,   603,   228,   738,   739,   740,   741,   742,   743,
     231,   190,   231,   231,   235,  1191,   235,   235,    60,    61,
    1927,  1064,   261,  1066,  1067,   221,   222,   223,   224,  1793,
    1073,   236,   237,   238,   239,   240,   231,  1080,   163,   231,
     235,   231,   167,   235,   231,   235,   251,   252,   235,  1080,
     784,  1082,    66,   787,   788,   221,   222,   223,  1294,   218,
    1664,   163,   230,  1094,   145,   167,   190,    75,   217,   234,
    1769,    79,  1103,   234,  1105,    55,    56,    57,  1121,  1122,
     814,   234,   254,  1687,  1127,    93,    94,   234,   234,  1294,
      98,    99,   100,   101,   884,   885,   886,   254,   234,  1142,
     234,  1305,   234,   234,   229,   234,   254,   841,   233,   252,
     235,   236,   218,    33,   259,   231,    35,   259,    21,    22,
      35,   163,   217,   217,  1829,   167,   254,   229,   217,   234,
     252,   233,   259,   235,   236,    22,   261,   217,   253,   253,
      60,    61,   230,   217,   234,   254,   880,   259,   234,   234,
     234,   234,   234,   254,   254,   234,   234,  1188,   254,   261,
     252,   254,  1867,   254,   898,  1196,  1197,   254,  1344,    33,
     904,   235,   217,    43,   227,   235,   234,   254,  1209,   254,
    1211,  1212,  1213,  1214,  1215,   919,   255,   229,  1219,   254,
     258,   233,   255,   235,   236,  1657,    60,    61,   253,   255,
    1436,   255,  1378,   253,   255,   254,  1410,   254,   254,   234,
     944,   945,   234,  1449,   234,  1451,   254,   254,   254,   261,
    1824,   955,    13,   253,   227,   254,   960,   255,   962,  1434,
     964,  1436,     4,   217,   217,   969,   230,   253,   217,   217,
     217,   217,  1447,   163,  1449,   227,  1451,   167,   255,   255,
     255,  1294,   155,   156,   157,   158,   159,   255,   255,   162,
     163,   164,   165,   255,   167,   168,   169,   170,   171,   172,
     173,   174,     1,   234,   255,   178,   179,   180,   181,   182,
    1311,   184,   185,   255,    33,   188,   255,   254,   254,   192,
     193,   194,   255,   255,   254,   198,   234,   254,   254,   163,
     254,   253,   253,   167,   254,   254,   254,   253,   234,   229,
    1044,    60,    61,   233,  1048,   235,   236,   254,    33,   254,
     234,   234,   254,  1559,   254,   254,   229,   230,   231,   232,
     233,   234,   235,   236,   237,   238,   239,   240,   254,    33,
    1074,   261,   253,   235,   235,    60,    61,   235,   251,   252,
     255,   228,    43,   255,  1559,   254,   228,   255,   254,    43,
     255,   255,   255,    43,  1828,   229,    60,    61,   254,   233,
    1104,   235,   236,   147,   148,   149,   150,   151,   152,   153,
     154,   255,   255,    33,   255,  1621,   255,   255,   255,   254,
     230,  1434,   166,  1436,  1128,   254,   217,   261,   255,   254,
     254,   217,   260,   255,  1447,  1641,  1449,   217,  1451,   183,
      60,    61,   259,   208,   163,    10,  1621,    13,   167,     9,
      42,   195,   196,   197,    66,   234,  1602,   147,   148,   149,
     150,   151,   152,   153,   154,   254,  1641,  1568,   217,   254,
    1174,   253,   217,   254,   217,   253,   260,  1181,   163,   254,
    1184,   217,   167,   260,   228,     8,  1190,   260,  1192,   217,
     217,   255,   254,   183,  1495,   235,   225,  1498,   255,   163,
     217,   217,   217,   167,   254,   195,   196,   197,   217,   217,
     229,  1524,    14,   208,   233,   228,   235,   236,   228,  1223,
     254,  1225,   254,  1227,   230,  1229,   228,  1231,   254,   260,
     255,  1235,   255,  1237,   255,  1239,    43,   255,    37,   228,
     260,   255,   261,   163,   229,  1249,  1559,   167,   233,   254,
     235,   236,   255,  1257,   255,   255,    67,   255,    21,    22,
     235,   255,   255,   254,  1565,   229,   254,   254,   254,   233,
     254,   235,   236,   255,   254,   254,   261,  1281,   254,    70,
     254,   254,   254,   217,   255,   254,    43,  1291,   255,   217,
     255,   254,  1296,   255,  1298,   254,   217,   261,   255,   255,
     255,   254,   254,  1307,   221,   254,  1310,   254,  1621,   229,
      33,   254,   258,   233,   217,   235,   236,  1763,   255,   255,
     260,   259,  1768,    33,   255,  1329,   255,    33,  1641,   255,
     255,   255,   255,   255,    12,    53,   255,    60,    61,   255,
     255,   261,   255,   227,   255,   255,   227,   255,  1352,   258,
      60,    61,   258,  1828,   255,   255,  1360,  1361,  1362,   255,
     255,  1674,   255,   260,   255,   255,   255,   254,   253,  1701,
     258,   744,   255,   255,   253,  1379,    80,     1,  1382,  1825,
    1826,   259,   254,   260,   260,   259,   255,  1391,    83,   260,
     851,  1932,   155,   156,   157,   158,   159,   851,   235,   162,
     163,   164,   165,  1704,   167,   168,   169,   170,   171,   172,
     173,   174,  1401,  1098,    33,   178,   179,   180,   181,   182,
     761,   184,   185,   765,  1725,   188,   835,     1,  1553,   192,
     193,   194,  1727,  1789,  1730,   198,  1644,  1790,  1884,  1790,
     163,    60,    61,    54,   167,  1891,  1097,  1299,   541,  1097,
    1454,   255,  1456,   163,   541,   715,  1854,   167,   541,  1463,
      -1,  1907,   410,   559,   560,   541,   229,    33,   231,   232,
     233,   234,   235,   236,   237,   238,   239,   240,   541,    -1,
    1926,   541,   578,   579,   580,   581,   582,    -1,   251,   252,
      -1,    -1,    -1,    -1,    60,    61,    -1,    -1,    -1,    -1,
    1504,    -1,    -1,    -1,    -1,    -1,   229,    -1,    -1,    -1,
     233,    -1,   235,   236,    -1,  1828,    -1,    -1,  1522,   229,
      -1,  1822,    -1,   233,    -1,   235,   236,    -1,    -1,    -1,
    1831,    -1,    -1,    -1,    -1,  1539,  1540,    -1,   261,    -1,
      -1,    -1,    -1,    -1,   163,    -1,    -1,    -1,   167,    -1,
      -1,   261,    -1,    -1,    -1,    -1,  1560,    -1,    -1,    -1,
      -1,    -1,  1566,  1567,    -1,    -1,    -1,    -1,  1572,  1870,
      -1,    -1,    -1,    -1,   670,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    21,    22,  1888,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   163,  1899,    -1,
    1901,   167,    -1,    -1,  1608,  1906,    -1,    -1,    -1,    -1,
     229,    -1,    -1,    -1,   233,    -1,   235,   236,    -1,    -1,
      -1,    -1,  1626,    -1,    21,    22,    -1,  1928,  1632,  1930,
      -1,  1635,    -1,  1637,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   261,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,  1659,  1660,  1661,  1662,  1663,
      -1,    -1,    -1,   229,    -1,    -1,    -1,   233,    -1,   235,
     236,    -1,    -1,    -1,    -1,    -1,  1680,   773,   774,    -1,
      -1,   777,   778,   779,   780,    -1,   782,    -1,    -1,    -1,
      -1,    -1,    -1,   789,    -1,   261,  1700,   793,   794,   795,
     796,   797,   798,   799,   800,   801,   802,   803,   804,   805,
     806,   807,   808,   809,   810,   811,   812,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,   165,
    1734,   167,   168,   169,   170,   171,   172,   173,   174,    -1,
      -1,    -1,   178,   179,   180,   181,   182,  1751,    -1,    -1,
      -1,    -1,  1756,  1757,    -1,    -1,    -1,    -1,   155,   156,
     157,   158,   159,    -1,    -1,   162,   163,   164,   165,    -1,
     167,   168,   169,   170,   171,   172,   173,   174,    -1,    -1,
      -1,   178,   179,   180,   181,   182,    -1,   184,   185,    -1,
      -1,   188,    -1,    -1,   890,   192,   193,   194,    -1,    -1,
      -1,   198,   238,   239,   240,    -1,    -1,    -1,  1812,    -1,
      -1,    -1,  1816,    -1,    -1,   251,   252,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   229,    -1,   231,   232,   233,   234,   235,   236,
     237,   238,   239,   240,    -1,    -1,    -1,    -1,    -1,    -1,
    1854,    -1,    -1,    -1,   251,   252,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,  1868,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,  1877,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   978,  1887,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,  1918,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,     1,    -1,  1023,    -1,     5,
       6,     7,    -1,     9,    10,    11,    -1,    13,    -1,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      26,    27,    28,    29,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    38,    39,    40,    -1,    42,    -1,    44,    45,
      -1,    -1,    48,    -1,    50,    51,    52,    -1,    54,    55,
      -1,    -1,    58,    59,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,  1094,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,   135,
     136,   137,   138,   139,   140,   141,   142,   143,   144,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   157,   158,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   199,   200,   201,   202,   203,    -1,   205,
      -1,   207,   208,   209,    -1,   211,   212,   213,   214,   215,
     216,   217,    -1,   219,   220,    -1,    -1,    -1,    -1,  1245,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     236,   237,   238,    -1,   240,    19,    -1,   243,   244,    -1,
      -1,    25,    -1,    -1,    -1,    -1,   252,    31,   254,    -1,
     256,   257,   258,   259,   260,    -1,    -1,    41,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    49,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      64,    -1,    -1,    -1,    -1,    -1,    -1,    71,    72,    73,
      74,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    92,    93,
      94,    95,    96,    97,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,  1412,  1413,  1414,  1415,
    1416,  1417,  1418,  1419,  1420,  1421,  1422,  1423,  1424,  1425,
    1426,  1427,  1428,  1429,  1430,  1431,  1432,   191,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     204,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   217,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,     1,    -1,    -1,    -1,     5,     6,     7,
      -1,     9,    10,    11,    -1,    13,    -1,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    26,    27,
      28,    29,   256,    31,    -1,    -1,    -1,   261,    -1,    -1,
      38,    39,    40,    -1,    42,    -1,    44,    45,    -1,    -1,
      48,    -1,    50,    51,    52,    -1,    54,    55,    -1,    -1,
      58,    59,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,  1565,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   141,   142,   143,   144,    -1,    -1,    -1,
      10,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,
     158,    21,    22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   199,   200,   201,   202,   203,    -1,   205,    -1,   207,
     208,   209,    -1,   211,   212,   213,   214,   215,   216,   217,
      -1,   219,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,
     238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   252,    -1,   254,    -1,   256,   257,
     258,   259,   260,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,   149,
     150,   151,   152,   153,   154,   155,   156,   157,   158,   159,
     160,   161,   162,   163,   164,   165,   166,   167,   168,   169,
     170,   171,   172,   173,   174,   175,   176,   177,   178,   179,
     180,   181,   182,   183,   184,   185,   186,   187,   188,    -1,
      -1,    -1,   192,   193,   194,   195,   196,   197,   198,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,  1821,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,  1831,    -1,    -1,   228,   229,
      -1,   231,   232,   233,   234,   235,   236,   237,   238,   239,
     240,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   251,   252,    -1,    -1,    -1,    -1,    -1,     1,    -1,
      -1,    -1,     5,     6,     7,    -1,     9,    10,    11,    -1,
      13,    -1,    15,    16,    17,    18,    19,  1883,    -1,    -1,
      -1,    -1,    25,    26,    27,    28,    29,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,
    1906,    44,    45,    -1,    -1,    48,    -1,    50,    51,    52,
      -1,    54,    55,    -1,    -1,    58,    59,    -1,    -1,  1925,
      -1,    -1,    65,    -1,  1930,    68,    69,    -1,    71,    72,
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
     213,   214,   215,   216,   217,    -1,   219,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,
      -1,   254,    -1,   256,   257,   258,   259,   260,     1,    -1,
      -1,    -1,     5,     6,     7,    -1,     9,    10,    11,    -1,
      13,    -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    26,    27,    28,    29,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,
      -1,    44,    45,    -1,    -1,    48,    -1,    50,    51,    52,
      -1,    54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,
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
     213,   214,   215,   216,   217,    -1,   219,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,
      -1,   254,    -1,   256,   257,   258,   259,   260,     1,    -1,
      -1,    -1,     5,     6,     7,    -1,     9,    10,    11,    -1,
      13,    -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    26,    27,    28,    29,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,
      -1,    44,    45,    -1,    -1,    48,    -1,    50,    51,    52,
      -1,    54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,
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
     213,   214,   215,   216,   217,    -1,   219,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,
      -1,   254,    -1,   256,   257,   258,   259,   260,     1,    -1,
      -1,    -1,     5,     6,     7,    -1,     9,    10,    11,    -1,
      13,    -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,
      -1,    -1,    25,    26,    27,    28,    29,    -1,    31,    -1,
      -1,    -1,    -1,    -1,    -1,    38,    39,    40,    -1,    42,
      -1,    44,    45,    -1,    -1,    48,    -1,    50,    51,    52,
      -1,    54,    55,    -1,    -1,    58,    59,    -1,    -1,    -1,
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
     213,   214,   215,   216,   217,    -1,   219,   220,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,    -1,
     243,   244,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   252,
      -1,   254,    -1,   256,   257,   258,   259,   260,     5,     6,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,
      -1,    68,    69,    70,    71,    72,    73,    -1,    75,    76,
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
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,   206,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,   255,   256,
     257,    13,   259,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    49,    -1,    51,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,   206,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    13,   259,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    49,    -1,    51,    -1,    -1,    -1,    55,    -1,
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
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    70,    71,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,   206,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,   206,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,   255,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,   206,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,   255,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,   206,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,   255,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,   206,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,   255,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,    -1,     5,     6,   252,    -1,   254,   255,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,   255,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,   206,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,   253,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,   253,   254,    -1,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    13,   259,    15,    16,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    -1,   259,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,
      -1,    -1,    -1,    -1,    61,    -1,    -1,    -1,    65,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,   255,   256,   257,    -1,   259,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,    56,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,    -1,    -1,     5,     6,
     252,    -1,   254,    -1,   256,   257,    -1,   259,    15,    16,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   199,   200,   201,   202,   203,    -1,   205,    -1,
     207,   208,   209,    -1,   211,   212,   213,   214,   215,   216,
     217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,
     237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,    -1,
      -1,    -1,    -1,     5,     6,   252,    -1,   254,    -1,   256,
     257,    -1,   259,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    26,    27,    28,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      52,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,   141,
     142,   143,   144,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   157,   158,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   189,    -1,   191,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   199,   200,   201,
     202,   203,    -1,   205,    -1,   207,   208,   209,    -1,   211,
     212,   213,   214,   215,   216,   217,    -1,    -1,   220,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   236,   237,   238,    -1,   240,    -1,
      -1,   243,   244,    -1,    -1,    -1,     5,     6,    -1,    -1,
     252,    -1,   254,    -1,   256,   257,    15,    16,    17,    18,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     189,    -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     199,   200,   201,   202,   203,    -1,   205,    -1,   207,   208,
     209,   210,   211,   212,   213,   214,   215,   216,   217,    -1,
      -1,   220,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   236,   237,   238,
      -1,   240,    -1,    -1,   243,   244,    -1,    -1,    -1,     5,
       6,    -1,    -1,   252,    -1,   254,    -1,   256,   257,    15,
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
     166,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   189,    -1,   191,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   199,   200,   201,   202,   203,    -1,   205,
      -1,   207,   208,   209,    -1,   211,   212,   213,   214,   215,
     216,   217,    -1,    -1,   220,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     236,   237,   238,    -1,   240,    -1,    -1,   243,   244,    -1,
      -1,    -1,     5,     6,    -1,    -1,   252,    -1,   254,    -1,
     256,   257,    15,    16,    17,    18,    19,    -1,    -1,    22,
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
      -1,   211,   212,   213,   214,   215,   216,   217,    -1,    19,
     220,    -1,    -1,    -1,    -1,    25,    -1,    -1,    -1,    -1,
      -1,    31,    -1,    -1,    -1,    -1,   236,   237,   238,    -1,
     240,    41,    -1,   243,   244,    -1,    -1,    -1,    -1,    49,
      -1,    -1,   252,    -1,   254,    -1,   256,   257,    -1,    -1,
      -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,    -1,
      -1,    71,    72,    73,    74,    75,    76,    77,    78,    79,
      80,    81,    82,    83,    84,    85,    86,    87,    88,    89,
      90,    91,    92,    93,    94,    95,    96,    97,    98,    99,
     100,   101,   102,   103,   104,   105,   106,   107,   108,   109,
     110,   111,   112,   113,   114,   115,   116,   117,   118,   119,
     120,   121,   122,   123,   124,   125,   126,   127,   128,   129,
     130,   131,   132,   133,   134,   135,   136,   137,   138,   139,
     140,   141,   142,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   191,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   204,    21,    22,    -1,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    -1,   217,    -1,   219,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      41,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    49,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    64,    -1,    -1,   256,    -1,   258,    -1,
      71,    72,    73,    74,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    92,    93,    94,    95,    96,    97,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
     141,   142,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   155,
     156,   157,   158,   159,    -1,    -1,   162,   163,   164,   165,
      -1,   167,   168,   169,   170,   171,   172,   173,   174,    -1,
      -1,    -1,   178,   179,   180,   181,   182,    -1,   184,   185,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     191,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   204,    -1,    19,    -1,    -1,    21,    22,
      -1,    25,    -1,    -1,    -1,    -1,   217,    31,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    38,    -1,    41,   234,   235,
     236,   237,   238,   239,   240,    49,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   251,   252,    -1,    -1,    -1,
      64,    -1,    -1,    -1,    -1,   256,    -1,    71,    72,    73,
      74,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    92,    93,
      94,    95,    96,    97,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,   141,   142,    21,
      22,    -1,    -1,    -1,   147,   148,   149,   150,   151,   152,
     153,   154,   155,   156,   157,   158,   159,   160,   161,   162,
     163,   164,    -1,   166,   167,   168,   169,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     183,   184,   185,   186,   187,    -1,    -1,   191,    -1,   192,
     193,   194,   195,   196,   197,   198,    -1,    -1,    -1,    -1,
     204,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   217,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   228,   229,    -1,   231,   232,
     233,   234,   235,   236,   237,   238,   239,   240,    21,    22,
     243,   244,    -1,    -1,    -1,    -1,    -1,    -1,   251,   252,
      -1,    -1,   256,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   155,   156,   157,   158,   159,    -1,    -1,
     162,   163,   164,   165,    -1,   167,   168,   169,   170,   171,
     172,   173,   174,    -1,    -1,    -1,   178,   179,   180,   181,
     182,    -1,   184,   185,    -1,    -1,    -1,    -1,    -1,    -1,
     192,   193,   194,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    21,
      22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   229,    -1,   231,
     232,   233,   234,   235,   236,   237,   238,   239,   240,    -1,
      21,    22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   251,
     252,    -1,   155,   156,   157,   158,   159,    -1,    -1,   162,
     163,   164,   165,    -1,   167,   168,   169,   170,   171,   172,
     173,   174,    -1,    -1,    -1,   178,   179,   180,   181,   182,
      -1,   184,   185,    -1,    -1,    -1,    -1,    -1,    -1,   192,
      -1,   194,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,
     233,   234,   235,   236,   237,   238,   239,   240,    21,    22,
      -1,    -1,    -1,   155,   156,   157,   158,   159,   251,   252,
     162,   163,   164,   165,    -1,   167,   168,   169,   170,   171,
     172,   173,   174,    -1,    -1,    -1,   178,   179,   180,   181,
     182,    -1,   184,   185,   155,   156,   157,   158,   159,    -1,
     192,   162,   163,   164,   165,    -1,   167,   168,   169,   170,
     171,   172,   173,   174,    -1,    -1,    -1,   178,   179,   180,
     181,   182,    -1,   184,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,   234,   235,   236,   237,   238,   239,   240,    21,
      22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   251,
     252,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     231,   232,   233,   234,   235,   236,   237,   238,   239,   240,
      21,    22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     251,   252,   155,   156,   157,   158,   159,    -1,    -1,   162,
     163,   164,   165,    -1,   167,   168,   169,   170,   171,   172,
     173,   174,    -1,    -1,    -1,   178,   179,   180,   181,   182,
      -1,   184,   185,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   232,
     233,   234,   235,   236,   237,   238,   239,   240,    21,    22,
      -1,    -1,    -1,   155,   156,   157,   158,   159,   251,   252,
     162,   163,   164,   165,    -1,   167,   168,   169,   170,   171,
     172,   173,   174,    -1,    -1,    -1,   178,   179,   180,   181,
     182,    -1,   184,   185,   155,   156,   157,   158,   159,    -1,
      -1,   162,    -1,    -1,   165,    -1,   167,   168,   169,   170,
     171,   172,   173,   174,    -1,    -1,    -1,   178,   179,   180,
     181,   182,    -1,   184,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   233,   234,   235,   236,   237,   238,   239,   240,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   251,
     252,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   234,   235,   236,   237,   238,   239,   240,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     251,   252,   155,   156,   157,   158,    -1,    -1,    -1,    -1,
      -1,    -1,   165,    -1,   167,   168,   169,   170,   171,   172,
     173,   174,    -1,    -1,    -1,   178,   179,   180,   181,   182,
      -1,   184,   185,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   236,   237,   238,   239,   240,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   251,   252,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   206,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    71,    72,    73,   217,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    19,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   206,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    71,    72,    73,   217,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   206,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,
      72,    73,   217,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,   134,   135,   136,   137,   138,   139,   140,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   206,    -1,    -1,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    35,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     206,    -1,    71,    -1,    73,    -1,    75,    76,    77,    78,
      79,   217,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   157,   158,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,   217,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,   134,   135,   136,   137,   138,
     139,   140,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   168,
     169,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   206,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   217,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,    -1,    73,
      -1,    75,    76,    77,    78,    79,    -1,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,   251,   252,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,    71,    -1,    73,
      -1,    75,    76,    77,    78,    79,    -1,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
     134,   135,   136,   137,   138,   139,   140,    -1,    -1,    -1,
      71,    -1,    73,   217,    75,    76,    77,    78,    79,    -1,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,   135,   136,   137,   138,   139,   140,
      -1,    -1,    -1,   217,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   217
};

/* YYSTOS[STATE-NUM] -- The symbol kind of the accessing symbol of
   state STATE-NUM.  */
static const yytype_int16 yystos[] =
{
       0,   263,     0,     7,    30,    32,    34,    40,    50,    56,
      80,   141,   142,   219,   240,   252,   258,   265,   266,   270,
     279,   281,   282,   287,   338,   344,   375,   465,   473,   482,
     492,   544,   549,   554,    19,    20,    69,   217,   328,   329,
     330,   208,   288,   289,   229,   284,   285,    57,    63,   470,
     471,   474,   217,   256,   268,   555,   545,   550,   191,   217,
     363,    34,    63,   146,   182,   244,   254,   333,   334,   335,
     336,   363,   265,   265,   265,     8,    36,   493,    62,   461,
     228,   227,   230,   227,   198,   217,   240,   251,   283,   252,
     283,   217,   265,   265,   461,   470,   470,   470,   217,   191,
     280,   335,   335,   335,   254,   192,   193,   194,   227,   253,
     146,   343,   483,     5,     6,   489,    57,    63,   462,    15,
      16,   189,   208,   209,   211,   212,   213,   214,   217,   220,
     236,   254,   272,   329,   208,   289,   239,   239,   283,   239,
     239,   251,   217,    22,    57,   286,   217,   472,    57,    63,
     267,   217,   217,   217,   217,   221,   278,   255,   330,   335,
     335,   335,   335,   219,   293,   294,    57,    63,   345,   347,
      57,    63,   476,   146,   146,    57,    63,   490,   259,   466,
     217,   221,   222,   223,   271,   208,   209,   210,   214,    15,
      16,   208,   209,   211,   212,   213,   214,   217,   236,   272,
     326,   327,   283,   283,   283,   217,   217,   253,   217,   475,
     228,   244,   269,   230,   503,   294,   294,   221,   255,   219,
     348,   217,   477,   494,   463,   190,   331,   431,   221,   222,
     223,   208,   209,   210,   214,   227,   255,   286,   286,   228,
      19,    25,    31,    41,    49,    64,    71,    72,    73,    74,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    92,    93,    94,
      95,    96,    97,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,   134,
     135,   136,   137,   138,   139,   140,   141,   142,   204,   256,
     363,   497,   499,   500,   504,   510,   512,   543,    66,    79,
      94,    99,   101,   218,   480,   481,   546,   551,    35,    71,
      73,    75,    76,    77,    78,    79,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    93,    94,    95,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,   134,   135,   136,   137,
     138,   139,   140,   157,   158,   217,   341,   342,   346,   230,
     478,   145,   487,   488,   260,   265,   464,   329,   190,   217,
     457,   460,   326,   543,   234,   234,   234,   254,   234,   234,
     254,   503,   234,   234,   234,   234,   234,   254,   363,   234,
     254,    33,    60,    61,   163,   167,   229,   233,   236,   261,
     252,   509,   231,   218,   556,   259,   259,    21,    22,    38,
     147,   148,   149,   150,   151,   152,   153,   154,   155,   156,
     157,   158,   159,   160,   161,   162,   163,   164,   166,   167,
     168,   169,   183,   184,   185,   186,   187,   192,   193,   194,
     195,   196,   197,   198,   228,   229,   231,   232,   233,   234,
     235,   236,   237,   238,   239,   240,   243,   244,   251,   252,
      35,    35,   254,   339,   294,    75,    79,    93,    94,    98,
      99,   100,   101,   498,   481,   217,   294,   431,   294,   329,
     227,   230,   233,   455,   513,   521,   523,     5,     6,    15,
      16,    17,    18,    19,    25,    27,    31,    39,    45,    48,
      51,    55,    65,    68,    69,    80,   141,   142,   143,   157,
     158,   189,   199,   200,   201,   202,   203,   205,   207,   208,
     209,   211,   212,   213,   214,   215,   216,   220,   236,   237,
     238,   243,   244,   252,   254,   256,   257,   259,   277,   279,
     355,   363,   368,   380,   387,   390,   393,   397,   399,   401,
     402,   404,   409,   412,   413,   414,   429,   430,   497,   560,
     568,   579,   582,   595,   596,   600,   601,   525,   519,   217,
     234,   527,   529,   531,   533,   535,   537,   539,   541,   413,
     234,   254,   511,   515,   166,   360,   391,   413,    33,   233,
      33,   233,   252,   261,   253,   413,   252,   261,   510,   259,
     547,   552,   217,   342,   217,   342,   217,   253,    22,   217,
     253,   203,   255,   431,   441,   442,   443,   165,   230,   340,
     188,   259,   352,   392,   259,   230,   486,   495,   200,   217,
     456,   459,   294,   217,   510,   166,   183,   228,   454,   543,
     543,   508,   543,   234,   234,   234,   363,   365,   499,   559,
     568,   579,   582,   595,   596,   600,   601,   363,   234,     5,
     141,   142,   234,   254,   234,   254,   254,   234,   234,   234,
     254,   234,   254,   234,   254,   234,   234,   254,    19,   234,
     234,   414,   414,   200,   205,   234,   363,   403,   254,   254,
     254,   254,   254,   254,   276,   210,   414,   414,   414,   414,
     414,    13,    49,   360,   206,   217,   391,   561,   563,   594,
     254,   252,   337,   189,   259,   393,   398,   398,   398,   398,
     255,    21,    22,   155,   156,   157,   158,   159,   162,   163,
     164,   165,   167,   168,   169,   170,   171,   172,   173,   174,
     178,   179,   180,   181,   182,   184,   185,   188,   192,   193,
     194,   198,   229,   231,   232,   233,   234,   235,   236,   237,
     238,   239,   240,   251,   252,   254,   543,   543,   255,   235,
     505,   543,   339,   543,   339,   543,   339,   217,   444,   445,
     543,   217,   447,   448,   255,   517,   391,   362,   543,   413,
     255,   227,   599,   253,   253,   253,   413,   557,   444,   446,
     447,   449,   217,   342,   147,   148,   149,   150,   151,   152,
     153,   154,   183,   195,   196,   197,   147,   148,   149,   150,
     151,   152,   153,   154,   166,   183,   195,   196,   197,   228,
     254,     7,    50,   374,   258,   227,   258,   255,   543,   543,
     166,   414,   353,   484,   363,   258,   259,   491,   254,    43,
     227,   230,   455,   265,   454,   413,   235,   235,   235,   218,
     227,   264,   265,   507,   569,   571,   366,   254,   234,   254,
     388,   234,   234,   234,   589,   391,   510,   413,   593,   413,
     381,   383,   415,   413,   385,   413,   591,   391,   577,   580,
     391,   234,   573,   510,   254,   254,   405,   407,   413,   413,
     413,   413,   413,   413,   223,   224,   271,   254,    13,   253,
     254,   166,   183,   228,   450,   599,   227,   599,   255,   294,
      70,   252,   255,   391,   563,   336,     4,   396,   359,   337,
      19,   206,   217,   497,    19,   206,   217,   497,   414,   414,
     414,   414,   414,   414,   217,   414,   206,   217,   413,   206,
     217,   206,   217,   413,   413,   414,    19,   206,   217,   497,
      19,   206,   217,   497,    19,   206,   217,   497,   414,   414,
     497,   414,   414,   166,   414,   595,   601,   414,   414,   414,
     414,    22,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   168,   169,   206,   217,   251,   252,   410,
     497,   413,   255,   391,   235,   235,   217,   501,   235,   340,
     235,   340,   235,   340,   230,   235,   507,   230,   235,   507,
     362,   599,   235,   507,   166,   413,   253,   217,   502,   265,
     303,   304,   303,   304,   413,   200,   217,   451,   452,   496,
     443,   443,   443,   414,   359,   217,   467,   469,   437,   413,
     217,   200,   217,   510,   454,   413,   265,   514,   522,   524,
     543,   510,   510,   543,    70,   391,   563,   567,   217,   413,
     543,   583,   585,   587,   510,   599,   235,   507,   227,   599,
     255,   510,   510,   510,   255,   510,   255,   510,   599,   510,
     445,   599,   575,   448,   235,   413,   413,   510,   339,   255,
     255,   255,   255,   255,   255,   413,   200,   217,   254,   317,
     254,   413,   413,   413,   255,   206,   217,    13,   361,   593,
     217,   255,   563,   561,   227,   255,   255,   253,   254,   339,
       1,    26,    28,    29,    38,    40,    44,    52,    54,    58,
      59,    65,   144,   259,   260,   265,   290,   291,   302,   313,
     314,   316,   318,   319,   320,   321,   322,   323,   324,   325,
     356,   364,   369,   370,   371,   372,   373,   375,   379,   400,
     414,   396,   234,   254,   234,   254,   254,   254,   253,   254,
     254,   254,   253,   253,   234,   254,   234,   254,   234,   254,
     414,    19,   206,   217,   497,   230,   206,   217,   413,   254,
     254,   206,   217,   413,     1,   254,   253,   227,   255,   526,
     520,   227,   235,   258,   528,   235,   532,   235,   536,   235,
     543,   540,   444,   543,   542,   447,   235,   255,   516,   543,
     413,   228,   264,   468,   479,   265,   444,   548,   447,   553,
     255,   254,    43,   227,   230,   233,   450,   354,   228,   468,
     479,    40,   219,   260,   338,   438,   255,   254,    43,   265,
     454,   413,   265,   235,   235,   235,   563,   255,   255,   255,
     235,   507,   255,   235,   510,   445,   448,   235,   255,   254,
     510,   413,   255,   235,   235,   235,   235,   235,   255,   235,
     235,   255,   510,   235,   396,   255,   255,   235,   340,   254,
     230,   274,   254,    43,   217,   377,    20,   227,   317,   255,
     254,   183,   450,   254,   260,   599,   255,   227,   253,   252,
     561,   166,   183,   217,   228,   233,   394,   395,   340,   166,
     413,   352,    61,   413,   217,   217,   265,   208,    58,   413,
     294,   166,   413,   357,   265,   265,    10,    10,    11,   300,
      13,     9,    42,   265,   265,   265,   265,   265,   265,    66,
     376,   265,   147,   148,   149,   150,   151,   152,   153,   154,
     160,   161,   166,   175,   176,   177,   183,   186,   187,   195,
     196,   197,   228,   339,   417,   413,   421,   413,   252,   255,
     391,   561,   413,   413,   255,   391,   413,   419,   413,   423,
     413,   427,   413,   234,   254,   414,   254,   253,   413,   252,
     255,   391,   561,   254,   253,   411,   255,   391,   217,   506,
     217,   530,   534,   538,   518,   511,   413,   217,   264,   558,
     260,   260,   413,   217,   200,   217,   543,   413,   260,   413,
     467,   485,   217,     8,   431,   436,   413,   217,   413,   265,
     570,   572,   367,   255,   254,   217,   389,   235,   235,   235,
     590,   361,   235,   382,   384,   416,   386,   592,   578,   581,
     235,   574,   254,   294,   406,   235,   255,   391,   275,   225,
     413,   217,   227,   255,   391,   200,   217,   254,    20,   183,
     450,   413,   413,   413,   317,   255,   561,   255,   217,   217,
     254,   217,   217,   227,   255,   294,   413,    14,   413,   228,
     228,   230,   208,   352,   413,   359,   254,   254,   252,   331,
     332,   332,   254,   254,   259,   378,   431,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   595,   601,
     414,   414,   595,   601,   414,   414,   414,   414,   414,   414,
     414,   414,   340,   510,   255,   543,   255,   561,   227,   255,
     255,   255,   255,   255,   255,   510,   255,   543,   255,   543,
     255,   425,   413,   413,   255,   561,   227,   255,   255,   413,
     255,   511,   228,   260,   255,   254,    43,   450,    37,   349,
     260,   228,    57,    63,   434,    67,   435,   265,   255,   265,
     254,   254,   413,   235,   584,   586,   588,   254,   255,   254,
     254,   254,   254,   254,   254,    70,   567,   254,   576,   254,
     255,   413,   352,   403,   408,   255,   273,   255,   217,   255,
     254,    43,   377,   391,   413,   413,   255,    20,   253,   217,
     394,   392,   352,   543,   413,   358,   413,   413,   330,   254,
     254,    56,   413,   377,   458,   459,   294,   235,   235,   253,
     561,   235,   235,   235,   543,   255,   255,   253,   561,   255,
     413,   413,   217,   413,   350,   543,    47,   435,    46,   145,
     432,   567,   567,   255,   254,   254,   254,   254,   360,   361,
     413,   413,   413,   413,   391,   567,   254,   567,   255,   403,
     221,   258,   413,   217,   255,   255,   183,   450,   391,   255,
     255,   260,   255,   255,   253,   317,   413,   283,   255,   255,
     260,   265,   459,   392,   418,   422,   255,   255,   420,   424,
     428,   235,   255,   255,   255,   259,   265,    33,   433,   432,
     434,   254,   561,   564,   565,   566,   566,   413,   567,   567,
     561,   562,   255,   255,   255,   255,   255,   255,   599,   566,
     567,   562,   166,   413,   597,   255,   258,   413,   413,   255,
     349,    12,   301,   294,    20,   255,   255,   294,   230,   455,
     426,   359,   439,   433,   451,   452,   453,   561,   227,   599,
     255,   255,   255,   566,   566,   255,   255,   255,   562,   255,
     413,   258,   598,   413,   258,   302,   369,   370,   371,   372,
     414,   265,   315,   391,   294,   294,   352,   510,   454,   351,
     346,   440,   255,   254,   255,   255,   255,    53,   253,   598,
     597,   259,   305,   308,   255,   352,   352,   454,   413,   260,
     265,   346,   561,   413,   253,   598,   306,   295,   298,   302,
     294,   413,   265,   294,   255,   260,   359,    12,    23,    24,
     292,   296,   265,   352,   265,   392,   307,   294,   254,   260,
     297,   413,   349,   259,   309,   312,   255,   310,   302,   294,
     359,   265,   299,   311,   309,   260,   349
};

/* YYR1[RULE-NUM] -- Symbol kind of the left-hand side of rule RULE-NUM.  */
static const yytype_int16 yyr1[] =
{
       0,   262,   263,   263,   263,   263,   263,   263,   263,   263,
     263,   263,   263,   263,   263,   263,   263,   264,   264,   265,
     265,   266,   267,   267,   267,   268,   268,   269,   269,   270,
     271,   271,   271,   271,   272,   272,   273,   273,   274,   275,
     274,   276,   276,   276,   277,   278,   278,   280,   279,   281,
     282,   283,   283,   283,   283,   283,   283,   283,   284,   284,
     285,   285,   285,   286,   286,   287,   288,   288,   289,   289,
     290,   291,   291,   292,   292,   293,   293,   294,   294,   295,
     296,   297,   296,   298,   299,   298,   300,   300,   301,   301,
     302,   302,   302,   302,   302,   303,   303,   304,   304,   306,
     307,   305,   308,   305,   310,   311,   309,   312,   309,   314,
     315,   313,   316,   317,   317,   317,   317,   317,   317,   317,
     317,   319,   318,   320,   322,   321,   323,   324,   324,   325,
     325,   326,   326,   326,   326,   326,   326,   326,   326,   326,
     326,   326,   326,   326,   326,   327,   327,   328,   328,   328,
     328,   329,   329,   329,   329,   329,   329,   329,   329,   329,
     329,   329,   329,   329,   329,   329,   329,   329,   330,   330,
     331,   331,   332,   332,   332,   333,   333,   333,   333,   334,
     334,   335,   335,   335,   335,   335,   335,   335,   336,   336,
     337,   337,   338,   338,   339,   339,   339,   340,   340,   340,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   341,   341,   341,   341,   341,   341,   341,   341,   341,
     341,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   342,   342,   342,   342,   342,
     342,   342,   342,   342,   342,   343,   343,   344,   345,   345,
     345,   346,   348,   347,   349,   350,   351,   349,   353,   354,
     352,   355,   355,   355,   355,   356,   356,   356,   356,   356,
     356,   356,   356,   356,   356,   356,   356,   356,   356,   356,
     356,   356,   356,   356,   357,   358,   356,   359,   359,   359,
     360,   360,   361,   361,   362,   362,   363,   363,   363,   364,
     364,   366,   367,   365,   365,   368,   368,   368,   368,   368,
     368,   369,   370,   371,   371,   371,   372,   372,   373,   374,
     374,   374,   375,   375,   376,   376,   377,   377,   378,   378,
     379,   379,   379,   381,   382,   380,   383,   384,   380,   385,
     386,   380,   388,   389,   387,   390,   390,   390,   391,   391,
     391,   391,   392,   392,   392,   393,   393,   393,   394,   394,
     394,   394,   394,   395,   395,   396,   396,   397,   398,   398,
     399,   399,   399,   399,   399,   399,   399,   399,   399,   400,
     400,   400,   400,   400,   400,   400,   400,   400,   400,   400,
     400,   400,   400,   400,   400,   400,   400,   400,   400,   400,
     400,   400,   400,   400,   400,   401,   401,   401,   402,   402,
     402,   402,   402,   403,   403,   404,   405,   406,   404,   407,
     408,   404,   409,   409,   409,   409,   409,   409,   409,   409,
     409,   409,   409,   409,   410,   411,   409,   412,   412,   412,
     412,   412,   412,   412,   413,   413,   413,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   415,   416,   414,   414,   414,   414,   414,
     417,   418,   414,   414,   414,   419,   420,   414,   414,   414,
     414,   421,   422,   414,   414,   414,   423,   424,   414,   414,
     414,   425,   426,   414,   414,   414,   427,   428,   414,   414,
     414,   414,   414,   414,   414,   414,   414,   414,   414,   414,
     414,   414,   414,   414,   414,   414,   429,   429,   429,   430,
     430,   430,   430,   430,   430,   430,   430,   430,   430,   430,
     430,   430,   430,   430,   430,   430,   430,   430,   430,   430,
     431,   431,   432,   432,   432,   433,   433,   434,   434,   434,
     435,   435,   436,   437,   437,   437,   438,   437,   439,   437,
     440,   437,   441,   442,   442,   443,   443,   443,   443,   443,
     444,   444,   445,   445,   446,   446,   446,   447,   447,   448,
     448,   449,   449,   449,   450,   450,   451,   451,   451,   452,
     452,   453,   453,   454,   454,   454,   455,   455,   456,   456,
     456,   456,   456,   456,   457,   457,   458,   458,   458,   459,
     459,   459,   460,   460,   460,   461,   461,   462,   462,   462,
     463,   463,   464,   463,   465,   466,   465,   467,   467,   468,
     468,   469,   469,   469,   470,   470,   470,   472,   471,   473,
     473,   475,   474,   476,   476,   476,   477,   478,   478,   479,
     479,   480,   480,   481,   481,   483,   484,   485,   482,   486,
     486,   487,   487,   488,   489,   489,   489,   489,   490,   490,
     490,   491,   491,   493,   494,   495,   492,   496,   496,   496,
     496,   496,   496,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   497,
     497,   497,   497,   497,   497,   497,   497,   497,   497,   498,
     498,   498,   498,   498,   498,   498,   498,   499,   500,   500,
     500,   501,   501,   501,   502,   502,   502,   502,   502,   503,
     503,   503,   503,   503,   504,   505,   506,   504,   507,   507,
     508,   508,   509,   509,   509,   509,   510,   510,   511,   511,
     512,   512,   512,   512,   513,   514,   512,   512,   512,   512,
     515,   516,   512,   517,   518,   512,   512,   512,   512,   512,
     512,   512,   512,   512,   512,   512,   512,   512,   519,   520,
     512,   512,   521,   522,   512,   523,   524,   512,   525,   526,
     512,   512,   527,   528,   512,   529,   530,   512,   512,   531,
     532,   512,   533,   534,   512,   512,   535,   536,   512,   537,
     538,   512,   539,   540,   512,   541,   542,   512,   543,   543,
     543,   545,   546,   547,   548,   544,   550,   551,   552,   553,
     549,   555,   556,   557,   558,   554,   559,   559,   559,   559,
     559,   559,   559,   560,   560,   560,   560,   560,   561,   561,
     561,   561,   561,   561,   561,   561,   562,   562,   563,   564,
     564,   565,   565,   566,   566,   567,   567,   569,   570,   568,
     571,   572,   568,   573,   574,   568,   575,   576,   568,   577,
     578,   568,   579,   580,   581,   579,   582,   583,   584,   582,
     585,   586,   582,   587,   588,   582,   582,   589,   590,   582,
     582,   591,   592,   582,   593,   593,   594,   595,   596,   596,
     596,   597,   597,   598,   598,   599,   599,   600,   600,   601
};

/* YYR2[RULE-NUM] -- Number of symbols on the right-hand side of rule RULE-NUM.  */
static const yytype_int8 yyr2[] =
{
       0,     2,     0,     2,     2,     2,     2,     2,     2,     3,
       3,     2,     2,     2,     2,     2,     2,     1,     1,     1,
       1,     2,     0,     1,     1,     1,     1,     0,     2,     5,
       1,     1,     2,     2,     3,     2,     0,     2,     0,     0,
       3,     0,     2,     5,     3,     1,     2,     0,     4,     2,
       2,     1,     2,     3,     3,     3,     3,     3,     0,     2,
       3,     5,     5,     0,     1,     2,     1,     3,     1,     3,
       3,     3,     2,     1,     1,     1,     2,     0,     1,     2,
       0,     0,     4,     0,     0,     8,     1,     1,     0,     2,
       1,     1,     1,     1,     1,     1,     2,     0,     1,     0,
       0,     6,     0,     3,     0,     0,     6,     0,     3,     0,
       0,     9,     7,     1,     4,     3,     3,     3,     6,     5,
       5,     0,    10,     3,     0,     8,     0,     7,     8,     4,
       4,     1,     1,     1,     1,     2,     2,     1,     1,     1,
       2,     1,     2,     1,     1,     1,     3,     1,     1,     1,
       1,     3,     3,     4,     3,     3,     4,     4,     3,     3,
       3,     4,     3,     4,     3,     3,     1,     5,     1,     3,
       3,     4,     0,     3,     1,     1,     1,     1,     1,     1,
       4,     1,     2,     3,     3,     3,     3,     2,     1,     3,
       0,     3,     0,     4,     0,     2,     3,     0,     2,     2,
       1,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     3,     4,     4,     4,
       4,     4,     4,     4,     4,     4,     4,     4,     4,     4,
       4,     3,     2,     2,     3,     4,     4,     4,     4,     4,
       4,     4,     4,     4,     4,     4,     4,     3,     2,     2,
       2,     2,     2,     3,     3,     3,     3,     3,     4,     4,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     0,     1,     4,     0,     1,
       1,     3,     0,     5,     0,     0,     0,     6,     0,     0,
       6,     2,     2,     2,     2,     1,     2,     2,     1,     1,
       1,     1,     2,     1,     2,     2,     2,     2,     1,     1,
       1,     2,     2,     2,     0,     0,     6,     0,     2,     2,
       0,     2,     0,     2,     1,     3,     1,     3,     2,     2,
       3,     0,     0,     5,     1,     2,     5,     5,     5,     6,
       2,     1,     1,     1,     2,     3,     2,     3,     4,     1,
       1,     0,     1,     1,     1,     0,     1,     3,     8,     7,
       4,     3,     5,     0,     0,     9,     0,     0,     9,     0,
       0,     9,     0,     0,     6,     5,     8,    10,     1,     2,
       3,     4,     1,     2,     3,     1,     1,     1,     2,     2,
       2,     2,     4,     1,     3,     0,     4,     7,     7,     3,
       1,     1,     1,     2,     1,     1,     1,     1,     1,     1,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     6,     8,     6,     5,     6,
       8,     8,     6,     1,     4,     2,     0,     0,     7,     0,
       0,     8,     3,     4,     3,     5,     6,     5,     6,     8,
       8,     6,     5,     6,     0,     0,     5,     3,     4,     4,
       5,     4,     3,     4,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     2,     2,     2,
       2,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     3,     3,     3,     3,     3,     3,     3,
       3,     3,     3,     2,     2,     2,     2,     4,     3,     4,
       5,     4,     4,     5,     4,     3,     4,     3,     1,     1,
       2,     4,     4,     0,     0,     9,     1,     3,     3,     5,
       0,     0,     8,     3,     3,     0,     0,     8,     3,     3,
       3,     0,     0,     8,     3,     3,     0,     0,     8,     3,
       4,     0,     0,     9,     4,     3,     0,     0,     8,     3,
       1,     1,     1,     1,     1,     1,     1,     3,     3,     3,
       1,     4,     3,     4,     3,     3,     7,     8,     7,     4,
       4,     4,     4,     4,     1,     6,     7,     6,     6,     7,
       6,     7,     6,     6,     6,     7,     6,     6,     6,     5,
       0,     1,     0,     1,     1,     0,     1,     0,     1,     1,
       0,     1,     5,     0,     2,     6,     0,     4,     0,     9,
       0,    11,     3,     3,     4,     1,     1,     3,     3,     3,
       1,     3,     1,     3,     0,     1,     3,     3,     1,     1,
       3,     0,     1,     3,     1,     1,     1,     2,     3,     3,
       5,     1,     1,     1,     1,     1,     0,     1,     1,     4,
       3,     3,     6,     5,     1,     3,     0,     2,     2,     4,
       6,     5,     4,     6,     5,     0,     1,     0,     1,     1,
       0,     2,     0,     4,     6,     0,     6,     1,     3,     1,
       2,     0,     1,     3,     0,     1,     1,     0,     5,     3,
       3,     0,     6,     0,     1,     1,     1,     0,     2,     0,
       1,     1,     2,     0,     1,     0,     0,     0,    13,     0,
       2,     0,     1,     3,     1,     1,     2,     2,     0,     1,
       1,     1,     3,     0,     0,     0,     9,     1,     4,     3,
       3,     6,     5,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     1,     4,
       4,     1,     3,     3,     0,     1,     3,     3,     5,     0,
       2,     2,     2,     2,     4,     0,     0,     7,     1,     1,
       1,     3,     3,     2,     4,     3,     1,     2,     0,     4,
       1,     1,     1,     1,     0,     0,     6,     4,     4,     3,
       0,     0,     7,     0,     0,     8,     4,     2,     2,     3,
       2,     3,     2,     2,     3,     3,     3,     2,     0,     0,
       6,     2,     0,     0,     6,     0,     0,     6,     0,     0,
       6,     1,     0,     0,     6,     0,     0,     7,     1,     0,
       0,     6,     0,     0,     7,     1,     0,     0,     6,     0,
       0,     7,     0,     0,     6,     0,     0,     6,     1,     3,
       3,     0,     0,     0,     0,    12,     0,     0,     0,     0,
      12,     0,     0,     0,     0,    13,     1,     1,     1,     1,
       1,     1,     1,     1,     1,     1,     1,     1,     3,     3,
       5,     5,     6,     6,     8,     8,     0,     1,     2,     3,
       5,     1,     2,     1,     0,     0,     1,     0,     0,    10,
       0,     0,    10,     0,     0,    10,     0,     0,    11,     0,
       0,     7,     5,     0,     0,    10,     3,     0,     0,    11,
       0,     0,    11,     0,     0,    10,     5,     0,     0,     9,
       5,     0,     0,    10,     1,     3,     0,     5,     5,     7,
       9,     1,     2,     0,     3,     0,     1,    11,    12,    13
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

  case 51: /* require_module_name: "name"  */
                   {
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 52: /* require_module_name: '%' require_module_name  */
                                     {
        *(yyvsp[0].s) = "%" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 53: /* require_module_name: '.' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "./" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 54: /* require_module_name: ".." '/' require_module_name  */
                                            {
        *(yyvsp[0].s) = "../" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 55: /* require_module_name: '%' '/' require_module_name  */
                                         {
        *(yyvsp[0].s) = "%/" + *(yyvsp[0].s);
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 56: /* require_module_name: require_module_name '.' "name"  */
                                                {
        *(yyvsp[-2].s) += ".";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 57: /* require_module_name: require_module_name '/' "name"  */
                                                {
        *(yyvsp[-2].s) += "/";
        *(yyvsp[-2].s) += *(yyvsp[0].s);
        delete (yyvsp[0].s);
        (yyval.s) = (yyvsp[-2].s);
    }
    break;

  case 58: /* optional_require_guard: %empty  */
                                            { (yyval.s) = nullptr; }
    break;

  case 59: /* optional_require_guard: '?' require_module_name  */
                                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 60: /* require_module: optional_require_guard require_module_name is_public_module  */
                                                                                       {
        ast_requireModule(scanner,(yyvsp[-1].s),nullptr,(yyvsp[0].b),tokAt(scanner,(yylsp[-1])),(yyvsp[-2].s));
    }
    break;

  case 61: /* require_module: optional_require_guard require_module_name "as" "name" is_public_module  */
                                                                                                            {
        ast_requireModule(scanner,(yyvsp[-3].s),(yyvsp[-1].s),(yyvsp[0].b),tokAt(scanner,(yylsp[-3])),(yyvsp[-4].s));
    }
    break;

  case 62: /* require_module: optional_require_guard '[' "name" ']' is_public_module  */
                                                                                {
        ast_requireModuleGroup(scanner,(yyvsp[-2].s),(yyvsp[0].b),tokAt(scanner,(yylsp[-2])),(yyvsp[-4].s));
    }
    break;

  case 63: /* is_public_module: %empty  */
                    { (yyval.b) = false; }
    break;

  case 64: /* is_public_module: "public"  */
                    { (yyval.b) = true; }
    break;

  case 68: /* expect_error: "integer constant"  */
                   {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[0].i))] ++;
    }
    break;

  case 69: /* expect_error: "integer constant" ':' "integer constant"  */
                                      {
        yyextra->g_Program->expectErrors[CompilationError((yyvsp[-2].i))] += (yyvsp[0].i);
    }
    break;

  case 70: /* expression_label: "label" "integer constant" ':'  */
                                          {
        (yyval.pExpression) = new ExprLabel(tokAt(scanner,(yylsp[-2])),(yyvsp[-1].i));
    }
    break;

  case 71: /* expression_goto: "goto" "label" "integer constant"  */
                                                {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yylsp[-2])),(yyvsp[0].i));
    }
    break;

  case 72: /* expression_goto: "goto" expr  */
                               {
        (yyval.pExpression) = new ExprGoto(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 73: /* elif_or_static_elif: "elif"  */
                          { (yyval.b) = false; }
    break;

  case 74: /* elif_or_static_elif: "static_elif"  */
                          { (yyval.b) = true; }
    break;

  case 79: /* expression_else: expression_elifs expression_final_else  */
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

  case 80: /* expression_final_else: %empty  */
                                                           { (yyval.pExpression) = nullptr; }
    break;

  case 81: /* $@3: %empty  */
                                           {
    }
    break;

  case 82: /* expression_final_else: "else" optional_emit_semis $@3 expression_else_block  */
                                   {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 83: /* expression_elifs: %empty  */
                                                           { (yyval.pExpression) = nullptr; }
    break;

  case 84: /* $@4: %empty  */
                                                                                                {
    }
    break;

  case 85: /* expression_elifs: expression_elifs elif_or_static_elif '(' expr ')' optional_emit_semis $@4 expression_else_block  */
                                   {
        auto eite = new ExprIfThenElse(tokRangeAt(scanner,(yylsp[-6]),(yylsp[0])),(yyvsp[-4].pExpression),(yyvsp[0].pExpression),nullptr);
        eite->isStatic = (yyvsp[-6].b);
        (yyval.pExpression) = (yyvsp[-7].pExpression) ? (yyvsp[-7].pExpression) : new ExprBlock();
        static_cast<ExprBlock *>((yyval.pExpression))->list.push_back(eite);
    }
    break;

  case 86: /* if_or_static_if: "if"  */
                        { (yyval.b) = false; }
    break;

  case 87: /* if_or_static_if: "static_if"  */
                        { (yyval.b) = true; }
    break;

  case 88: /* expression_else_one_liner: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 89: /* expression_else_one_liner: "else" expression_if_one_liner  */
                                                      {
            (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 90: /* expression_if_one_liner: expr_no_bracket  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 91: /* expression_if_one_liner: expression_return  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 92: /* expression_if_one_liner: expression_yield  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 93: /* expression_if_one_liner: expression_break  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 94: /* expression_if_one_liner: expression_continue  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 99: /* $@5: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 100: /* $@6: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 101: /* expression_if_block: '{' $@5 expressions $@6 '}' expression_block_finally  */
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

  case 102: /* $@7: %empty  */
       {
        yyextra->das_keyword = false;
    }
    break;

  case 103: /* expression_if_block: $@7 expression_if_one_liner SEMICOLON  */
                                               {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyloc) = (yylsp[-1]);
    }
    break;

  case 104: /* $@8: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 105: /* $@9: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 106: /* expression_else_block: '{' $@8 expressions $@9 '}' expression_block_finally  */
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

  case 107: /* $@10: %empty  */
       {
        yyextra->das_keyword = false;
    }
    break;

  case 108: /* expression_else_block: $@10 expression_if_one_liner SEMICOLON  */
                                               {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyloc) = (yylsp[-1]);
    }
    break;

  case 109: /* $@11: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 110: /* $@12: %empty  */
                                                                  {
    }
    break;

  case 111: /* expression_if_then_else: $@11 if_or_static_if '(' expr ')' optional_emit_semis $@12 expression_if_block expression_else  */
                                                       {
        yyextra->das_keyword = false;
        auto blk = (yyvsp[-1].pExpression)->rtti_isBlock() ? static_cast<ExprBlock *>((yyvsp[-1].pExpression)) : ast_wrapInBlock((yyvsp[-1].pExpression));
        auto eite = new ExprIfThenElse(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),blk,(yyvsp[0].pExpression));
        eite->isStatic = (yyvsp[-7].b);
        (yyval.pExpression) = eite;
    }
    break;

  case 112: /* expression_if_then_else_oneliner: expression_if_one_liner "if" '(' expr ')' expression_else_one_liner SEMICOLON  */
                                                                                                                      {
        (yyval.pExpression) = new ExprIfThenElse(tokRangeAt(scanner,(yylsp[-6]),(yylsp[-1])),(yyvsp[-3].pExpression),ast_wrapInBlock((yyvsp[-6].pExpression)),(yyvsp[-1].pExpression) ? ast_wrapInBlock((yyvsp[-1].pExpression)) : nullptr);
    }
    break;

  case 113: /* for_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 114: /* for_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 115: /* for_variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 116: /* for_variable_name_with_pos_list: '(' tuple_expansion ')'  */
                                       {
        auto pSL = new vector<VariableNameAndPosition>();
        for ( auto & x : *(yyvsp[-1].pNameList) ) {
            das_checkName(scanner,x,tokAt(scanner,(yylsp[-1])));
        }
        pSL->push_back(VariableNameAndPosition((yyvsp[-1].pNameList),tokAt(scanner,(yylsp[-1]))));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 117: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 118: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 119: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 120: /* for_variable_name_with_pos_list: for_variable_name_with_pos_list ',' '(' tuple_expansion ')'  */
                                                                                 {
        for ( auto & x : *(yyvsp[-1].pNameList) ) {
            das_checkName(scanner,x,tokAt(scanner,(yylsp[-1])));
        }
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition((yyvsp[-1].pNameList),tokAt(scanner,(yylsp[-1]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
    }
    break;

  case 121: /* $@13: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 122: /* expression_for_loop: $@13 "for" optional_for_annotations '(' for_variable_name_with_pos_list "in" expr_list ')' optional_emit_semis expression_block  */
                                                                                                                                                                    {
        yyextra->das_keyword = false;
        (yyval.pExpression) = ast_forLoop(scanner,(yyvsp[-5].pNameWithPosList),(yyvsp[-3].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),(yyvsp[-7].aaList));
    }
    break;

  case 123: /* expression_unsafe: "unsafe" optional_emit_semis expression_block  */
                                                                    {
        auto pUnsafe = new ExprUnsafe(tokAt(scanner,(yyloc)));
        pUnsafe->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pUnsafe;
    }
    break;

  case 124: /* $@14: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 125: /* expression_while_loop: $@14 "while" optional_for_annotations '(' expr ')' optional_emit_semis expression_block  */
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

  case 126: /* with_keyword_on: %empty  */
        {
        yyextra->das_keyword = true;
    }
    break;

  case 127: /* expression_with: with_keyword_on "with" '(' expr ')' optional_emit_semis expression_block  */
                                                                                                     {
        yyextra->das_keyword = false;
        auto pWith = new ExprWith(tokAt(scanner,(yyloc)));
        pWith->with = (yyvsp[-3].pExpression);
        pWith->body = (yyvsp[0].pExpression);
        (yyval.pExpression) = pWith;
    }
    break;

  case 128: /* expression_with: with_keyword_on "with" '(' "module" require_module_name ')' optional_emit_semis expression_block  */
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

  case 129: /* expression_with_alias: "assume" "name" '=' expr  */
                                                      {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yyloc)), *(yyvsp[-2].s), ExpressionPtr((yyvsp[0].pExpression)));
        delete (yyvsp[-2].s);
    }
    break;

  case 130: /* expression_with_alias: "typedef" "name" '=' type_declaration  */
                                                                {
        (yyval.pExpression) = new ExprAssume(tokAt(scanner,(yyloc)), *(yyvsp[-2].s), TypeDeclPtr((yyvsp[0].pTypeDecl)));
        delete (yyvsp[-2].s);
    }
    break;

  case 131: /* annotation_argument_value: string_constant  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 132: /* annotation_argument_value: "name"  */
                                 { (yyval.aa) = new AnnotationArgument("",*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 133: /* annotation_argument_value: "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",(yyvsp[0].i)); }
    break;

  case 134: /* annotation_argument_value: "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t((yyvsp[0].i64))); }
    break;

  case 135: /* annotation_argument_value: '-' "long integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(0ull - uint64_t((yyvsp[0].i64)))); }
    break;

  case 136: /* annotation_argument_value: '-' "int64 minimum magnitude (requires minus)"  */
                                 { (yyval.aa) = new AnnotationArgument("",int64_t(INT64_MIN)); }
    break;

  case 137: /* annotation_argument_value: "unsigned long integer constant"  */
                                     { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui64))); }
    break;

  case 138: /* annotation_argument_value: "unsigned integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 139: /* annotation_argument_value: "unsigned int8 constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",uint64_t((yyvsp[0].ui))); }
    break;

  case 140: /* annotation_argument_value: '-' "integer constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",int32_t(0u - uint32_t((yyvsp[0].i)))); }
    break;

  case 141: /* annotation_argument_value: "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",float((yyvsp[0].fd))); }
    break;

  case 142: /* annotation_argument_value: '-' "floating point constant"  */
                                 { (yyval.aa) = new AnnotationArgument("",-float((yyvsp[0].fd))); }
    break;

  case 143: /* annotation_argument_value: "true"  */
                                 { (yyval.aa) = new AnnotationArgument("",true); }
    break;

  case 144: /* annotation_argument_value: "false"  */
                                 { (yyval.aa) = new AnnotationArgument("",false); }
    break;

  case 145: /* annotation_argument_value_list: annotation_argument_value  */
                                       {
        (yyval.aaList) = new AnnotationArgumentList();
        (yyval.aaList)->push_back(*(yyvsp[0].aa));
        delete (yyvsp[0].aa);
    }
    break;

  case 146: /* annotation_argument_value_list: annotation_argument_value_list ',' annotation_argument_value  */
                                                                                {
            (yyval.aaList) = (yyvsp[-2].aaList);
            (yyval.aaList)->push_back(*(yyvsp[0].aa));
            delete (yyvsp[0].aa);
    }
    break;

  case 147: /* annotation_argument_name: "name"  */
                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 148: /* annotation_argument_name: "type"  */
                    { (yyval.s) = new string("type"); }
    break;

  case 149: /* annotation_argument_name: "in"  */
                    { (yyval.s) = new string("in"); }
    break;

  case 150: /* annotation_argument_name: "default"  */
                    { (yyval.s) = new string("default"); }
    break;

  case 151: /* annotation_argument: annotation_argument_name '=' string_constant  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 152: /* annotation_argument: annotation_argument_name '=' "name"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[0].s); delete (yyvsp[-2].s); }
    break;

  case 153: /* annotation_argument: annotation_argument_name '=' "@@" "name"  */
                                                                      { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[0].s); delete (yyvsp[-3].s); }
    break;

  case 154: /* annotation_argument: annotation_argument_name '=' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),(yyvsp[0].i),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 155: /* annotation_argument: annotation_argument_name '=' "long integer constant"  */
                                                               { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),int64_t((yyvsp[0].i64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 156: /* annotation_argument: annotation_argument_name '=' '-' "long integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(0ull - uint64_t((yyvsp[0].i64))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 157: /* annotation_argument: annotation_argument_name '=' '-' "int64 minimum magnitude (requires minus)"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int64_t(INT64_MIN),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 158: /* annotation_argument: annotation_argument_name '=' "unsigned long integer constant"  */
                                                                        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui64)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 159: /* annotation_argument: annotation_argument_name '=' "unsigned integer constant"  */
                                                                   { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 160: /* annotation_argument: annotation_argument_name '=' "unsigned int8 constant"  */
                                                                { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),uint64_t((yyvsp[0].ui)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 161: /* annotation_argument: annotation_argument_name '=' '-' "integer constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),int32_t(0u - uint32_t((yyvsp[0].i))),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 162: /* annotation_argument: annotation_argument_name '=' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 163: /* annotation_argument: annotation_argument_name '=' '-' "floating point constant"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-3].s),-float((yyvsp[0].fd)),tokAt(scanner,(yylsp[-3]))); delete (yyvsp[-3].s); }
    break;

  case 164: /* annotation_argument: annotation_argument_name '=' "true"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),true,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 165: /* annotation_argument: annotation_argument_name '=' "false"  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[-2].s),false,tokAt(scanner,(yylsp[-2]))); delete (yyvsp[-2].s); }
    break;

  case 166: /* annotation_argument: annotation_argument_name  */
                                                                    { (yyval.aa) = new AnnotationArgument(*(yyvsp[0].s),true,tokAt(scanner,(yylsp[0]))); delete (yyvsp[0].s); }
    break;

  case 167: /* annotation_argument: annotation_argument_name '=' '(' annotation_argument_value_list ')'  */
                                                                                          {
        { (yyval.aa) = new AnnotationArgument(*(yyvsp[-4].s),(yyvsp[-1].aaList),tokAt(scanner,(yylsp[-4]))); delete (yyvsp[-4].s); }
    }
    break;

  case 168: /* annotation_argument_list: annotation_argument  */
                                  {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[0].aa));
    }
    break;

  case 169: /* annotation_argument_list: annotation_argument_list ',' annotation_argument  */
                                                                    {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-2].aaList),(yyvsp[0].aa));
    }
    break;

  case 170: /* metadata_argument_list: "@field" annotation_argument optional_emit_semis  */
                                                              {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,new AnnotationArgumentList(),(yyvsp[-1].aa));
    }
    break;

  case 171: /* metadata_argument_list: metadata_argument_list "@field" annotation_argument optional_emit_semis  */
                                                                                           {
        (yyval.aaList) = ast_annotationArgumentListEntry(scanner,(yyvsp[-3].aaList),(yyvsp[-1].aa));
    }
    break;

  case 172: /* optional_for_annotations: %empty  */
                    {
        (yyval.aaList) = nullptr;
    }
    break;

  case 173: /* optional_for_annotations: '[' annotation_argument_list ']'  */
                                               {
        (yyval.aaList) = (yyvsp[-1].aaList);
    }
    break;

  case 174: /* optional_for_annotations: metadata_argument_list  */
                                     {
        (yyval.aaList) = (yyvsp[0].aaList);
    }
    break;

  case 175: /* annotation_declaration_name: name_in_namespace  */
                                    { (yyval.s) = (yyvsp[0].s); }
    break;

  case 176: /* annotation_declaration_name: "require"  */
                                    { (yyval.s) = new string("require"); }
    break;

  case 177: /* annotation_declaration_name: "private"  */
                                    { (yyval.s) = new string("private"); }
    break;

  case 178: /* annotation_declaration_name: "template"  */
                                    { (yyval.s) = new string("template"); }
    break;

  case 179: /* annotation_declaration_basic: annotation_declaration_name  */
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

  case 180: /* annotation_declaration_basic: annotation_declaration_name '(' annotation_argument_list ')'  */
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

  case 181: /* annotation_declaration: annotation_declaration_basic  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
    }
    break;

  case 182: /* annotation_declaration: '!' annotation_declaration  */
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

  case 183: /* annotation_declaration: annotation_declaration "&&" annotation_declaration  */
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

  case 184: /* annotation_declaration: annotation_declaration "||" annotation_declaration  */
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

  case 185: /* annotation_declaration: annotation_declaration "^^" annotation_declaration  */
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

  case 186: /* annotation_declaration: '(' annotation_declaration ')'  */
                                            {
        (yyval.fa) = (yyvsp[-1].fa);
    }
    break;

  case 187: /* annotation_declaration: "|>" annotation_declaration  */
                                          {
        (yyval.fa) = (yyvsp[0].fa);
        (yyvsp[0].fa)->inherited = true;
    }
    break;

  case 188: /* annotation_list: annotation_declaration  */
                                    {
            (yyval.faList) = new AnnotationList();
            (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 189: /* annotation_list: annotation_list ',' annotation_declaration  */
                                                              {
        (yyval.faList) = (yyvsp[-2].faList);
        (yyval.faList)->push_back(AnnotationDeclarationPtr((yyvsp[0].fa)));
    }
    break;

  case 190: /* optional_annotation_list: %empty  */
                                       { (yyval.faList) = nullptr; }
    break;

  case 191: /* optional_annotation_list: '[' annotation_list ']'  */
                                       { (yyval.faList) = (yyvsp[-1].faList); }
    break;

  case 192: /* optional_annotation_list_with_emit_semis: %empty  */
                                       { (yyval.faList) = nullptr; }
    break;

  case 193: /* optional_annotation_list_with_emit_semis: '[' annotation_list ']' optional_emit_semis  */
                                                          { (yyval.faList) = (yyvsp[-2].faList); }
    break;

  case 194: /* optional_function_argument_list: %empty  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 195: /* optional_function_argument_list: '(' ')'  */
                                                { (yyval.pVarDeclList) = nullptr; }
    break;

  case 196: /* optional_function_argument_list: '(' function_argument_list ')'  */
                                                { (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList); }
    break;

  case 197: /* optional_function_type: %empty  */
        {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yyloc));
    }
    break;

  case 198: /* optional_function_type: ':' type_declaration  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 199: /* optional_function_type: "->" type_declaration  */
                                           {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 200: /* function_name: "name"  */
                          {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.s) = (yyvsp[0].s);
    }
    break;

  case 201: /* function_name: "operator" '!'  */
                             { (yyval.s) = new string("!"); }
    break;

  case 202: /* function_name: "operator" '='  */
                             { (yyval.s) = new string("="); }
    break;

  case 203: /* function_name: "operator" "<-"  */
                             { (yyval.s) = new string("<-"); }
    break;

  case 204: /* function_name: "operator" '~'  */
                             { (yyval.s) = new string("~"); }
    break;

  case 205: /* function_name: "operator" "+="  */
                             { (yyval.s) = new string("+="); }
    break;

  case 206: /* function_name: "operator" "-="  */
                             { (yyval.s) = new string("-="); }
    break;

  case 207: /* function_name: "operator" "*="  */
                             { (yyval.s) = new string("*="); }
    break;

  case 208: /* function_name: "operator" "/="  */
                             { (yyval.s) = new string("/="); }
    break;

  case 209: /* function_name: "operator" "%="  */
                             { (yyval.s) = new string("%="); }
    break;

  case 210: /* function_name: "operator" "&="  */
                             { (yyval.s) = new string("&="); }
    break;

  case 211: /* function_name: "operator" "|="  */
                             { (yyval.s) = new string("|="); }
    break;

  case 212: /* function_name: "operator" "^="  */
                             { (yyval.s) = new string("^="); }
    break;

  case 213: /* function_name: "operator" "&&="  */
                                { (yyval.s) = new string("&&="); }
    break;

  case 214: /* function_name: "operator" "||="  */
                                { (yyval.s) = new string("||="); }
    break;

  case 215: /* function_name: "operator" "^^="  */
                                { (yyval.s) = new string("^^="); }
    break;

  case 216: /* function_name: "operator" "&&"  */
                             { (yyval.s) = new string("&&"); }
    break;

  case 217: /* function_name: "operator" "||"  */
                             { (yyval.s) = new string("||"); }
    break;

  case 218: /* function_name: "operator" "^^"  */
                             { (yyval.s) = new string("^^"); }
    break;

  case 219: /* function_name: "operator" '+'  */
                             { (yyval.s) = new string("+"); }
    break;

  case 220: /* function_name: "operator" '-'  */
                             { (yyval.s) = new string("-"); }
    break;

  case 221: /* function_name: "operator" '*'  */
                             { (yyval.s) = new string("*"); }
    break;

  case 222: /* function_name: "operator" '/'  */
                             { (yyval.s) = new string("/"); }
    break;

  case 223: /* function_name: "operator" '%'  */
                             { (yyval.s) = new string("%"); }
    break;

  case 224: /* function_name: "operator" '<'  */
                             { (yyval.s) = new string("<"); }
    break;

  case 225: /* function_name: "operator" '>'  */
                             { (yyval.s) = new string(">"); }
    break;

  case 226: /* function_name: "operator" ".."  */
                             { (yyval.s) = new string("interval"); }
    break;

  case 227: /* function_name: "operator" "=="  */
                             { (yyval.s) = new string("=="); }
    break;

  case 228: /* function_name: "operator" "!="  */
                             { (yyval.s) = new string("!="); }
    break;

  case 229: /* function_name: "operator" "<="  */
                             { (yyval.s) = new string("<="); }
    break;

  case 230: /* function_name: "operator" ">="  */
                             { (yyval.s) = new string(">="); }
    break;

  case 231: /* function_name: "operator" '&'  */
                             { (yyval.s) = new string("&"); }
    break;

  case 232: /* function_name: "operator" '|'  */
                             { (yyval.s) = new string("|"); }
    break;

  case 233: /* function_name: "operator" '^'  */
                             { (yyval.s) = new string("^"); }
    break;

  case 234: /* function_name: "++" "operator"  */
                             { (yyval.s) = new string("++"); }
    break;

  case 235: /* function_name: "--" "operator"  */
                             { (yyval.s) = new string("--"); }
    break;

  case 236: /* function_name: "operator" "++"  */
                             { (yyval.s) = new string("+++"); }
    break;

  case 237: /* function_name: "operator" "--"  */
                             { (yyval.s) = new string("---"); }
    break;

  case 238: /* function_name: "operator" "<<"  */
                             { (yyval.s) = new string("<<"); }
    break;

  case 239: /* function_name: "operator" ">>"  */
                             { (yyval.s) = new string(">>"); }
    break;

  case 240: /* function_name: "operator" "<<="  */
                             { (yyval.s) = new string("<<="); }
    break;

  case 241: /* function_name: "operator" ">>="  */
                             { (yyval.s) = new string(">>="); }
    break;

  case 242: /* function_name: "operator" "<<<"  */
                             { (yyval.s) = new string("<<<"); }
    break;

  case 243: /* function_name: "operator" ">>>"  */
                             { (yyval.s) = new string(">>>"); }
    break;

  case 244: /* function_name: "operator" "<<<="  */
                             { (yyval.s) = new string("<<<="); }
    break;

  case 245: /* function_name: "operator" ">>>="  */
                             { (yyval.s) = new string(">>>="); }
    break;

  case 246: /* function_name: "operator" '[' ']'  */
                             { (yyval.s) = new string("[]"); }
    break;

  case 247: /* function_name: "operator" '[' ']' '='  */
                                 { (yyval.s) = new string("[]="); }
    break;

  case 248: /* function_name: "operator" '[' ']' "<-"  */
                                    { (yyval.s) = new string("[]<-"); }
    break;

  case 249: /* function_name: "operator" '[' ']' ":="  */
                                      { (yyval.s) = new string("[]:="); }
    break;

  case 250: /* function_name: "operator" '[' ']' "+="  */
                                     { (yyval.s) = new string("[]+="); }
    break;

  case 251: /* function_name: "operator" '[' ']' "-="  */
                                     { (yyval.s) = new string("[]-="); }
    break;

  case 252: /* function_name: "operator" '[' ']' "*="  */
                                     { (yyval.s) = new string("[]*="); }
    break;

  case 253: /* function_name: "operator" '[' ']' "/="  */
                                     { (yyval.s) = new string("[]/="); }
    break;

  case 254: /* function_name: "operator" '[' ']' "%="  */
                                     { (yyval.s) = new string("[]%="); }
    break;

  case 255: /* function_name: "operator" '[' ']' "&="  */
                                     { (yyval.s) = new string("[]&="); }
    break;

  case 256: /* function_name: "operator" '[' ']' "|="  */
                                     { (yyval.s) = new string("[]|="); }
    break;

  case 257: /* function_name: "operator" '[' ']' "^="  */
                                     { (yyval.s) = new string("[]^="); }
    break;

  case 258: /* function_name: "operator" '[' ']' "&&="  */
                                        { (yyval.s) = new string("[]&&="); }
    break;

  case 259: /* function_name: "operator" '[' ']' "||="  */
                                        { (yyval.s) = new string("[]||="); }
    break;

  case 260: /* function_name: "operator" '[' ']' "^^="  */
                                        { (yyval.s) = new string("[]^^="); }
    break;

  case 261: /* function_name: "operator" "?[" ']'  */
                                { (yyval.s) = new string("?[]"); }
    break;

  case 262: /* function_name: "operator" '.'  */
                             { (yyval.s) = new string("."); }
    break;

  case 263: /* function_name: "operator" "?."  */
                             { (yyval.s) = new string("?."); }
    break;

  case 264: /* function_name: "operator" '.' "name"  */
                                       { (yyval.s) = new string(".`"+*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 265: /* function_name: "operator" '.' "name" ":="  */
                                             { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`clone"); delete (yyvsp[-1].s); }
    break;

  case 266: /* function_name: "operator" '.' "name" "+="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`+="); delete (yyvsp[-1].s); }
    break;

  case 267: /* function_name: "operator" '.' "name" "-="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`-="); delete (yyvsp[-1].s); }
    break;

  case 268: /* function_name: "operator" '.' "name" "*="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`*="); delete (yyvsp[-1].s); }
    break;

  case 269: /* function_name: "operator" '.' "name" "/="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`/="); delete (yyvsp[-1].s); }
    break;

  case 270: /* function_name: "operator" '.' "name" "%="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`%="); delete (yyvsp[-1].s); }
    break;

  case 271: /* function_name: "operator" '.' "name" "&="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&="); delete (yyvsp[-1].s); }
    break;

  case 272: /* function_name: "operator" '.' "name" "|="  */
                                          { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`|="); delete (yyvsp[-1].s); }
    break;

  case 273: /* function_name: "operator" '.' "name" "^="  */
                                           { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^="); delete (yyvsp[-1].s); }
    break;

  case 274: /* function_name: "operator" '.' "name" "&&="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`&&="); delete (yyvsp[-1].s); }
    break;

  case 275: /* function_name: "operator" '.' "name" "||="  */
                                            { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`||="); delete (yyvsp[-1].s); }
    break;

  case 276: /* function_name: "operator" '.' "name" "^^="  */
                                              { (yyval.s) = new string(".`"+*(yyvsp[-1].s)+"`^^="); delete (yyvsp[-1].s); }
    break;

  case 277: /* function_name: "operator" "?." "name"  */
                                       { (yyval.s) = new string("?.`"+*(yyvsp[0].s)); delete (yyvsp[0].s);}
    break;

  case 278: /* function_name: "operator" ":="  */
                                { (yyval.s) = new string("clone"); }
    break;

  case 279: /* function_name: "operator" "delete"  */
                                { (yyval.s) = new string("finalize"); }
    break;

  case 280: /* function_name: "operator" "??"  */
                           { (yyval.s) = new string("??"); }
    break;

  case 281: /* function_name: "operator" "is"  */
                            { (yyval.s) = new string("`is"); }
    break;

  case 282: /* function_name: "operator" "as"  */
                            { (yyval.s) = new string("`as"); }
    break;

  case 283: /* function_name: "operator" "is" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`is`" + *(yyvsp[0].s); }
    break;

  case 284: /* function_name: "operator" "as" "name"  */
                                       { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`as`" + *(yyvsp[0].s); }
    break;

  case 285: /* function_name: "operator" "is" das_type_name  */
                                                { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`is`" + *(yyvsp[0].s); }
    break;

  case 286: /* function_name: "operator" "as" das_type_name  */
                                                { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "`as`" + *(yyvsp[0].s); }
    break;

  case 287: /* function_name: "operator" '?' "as"  */
                                { (yyval.s) = new string("?as"); }
    break;

  case 288: /* function_name: "operator" '?' "as" "name"  */
                                           { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "?as`" + *(yyvsp[0].s); }
    break;

  case 289: /* function_name: "operator" '?' "as" das_type_name  */
                                                    { (yyval.s) = (yyvsp[0].s); *(yyvsp[0].s) = "?as`" + *(yyvsp[0].s); }
    break;

  case 290: /* function_name: das_type_name  */
                            { (yyval.s) = (yyvsp[0].s); }
    break;

  case 291: /* das_type_name: "bool"  */
                     { (yyval.s) = new string("bool"); }
    break;

  case 292: /* das_type_name: "string"  */
                     { (yyval.s) = new string("string"); }
    break;

  case 293: /* das_type_name: "int"  */
                     { (yyval.s) = new string("int"); }
    break;

  case 294: /* das_type_name: "int2"  */
                     { (yyval.s) = new string("int2"); }
    break;

  case 295: /* das_type_name: "int3"  */
                     { (yyval.s) = new string("int3"); }
    break;

  case 296: /* das_type_name: "int4"  */
                     { (yyval.s) = new string("int4"); }
    break;

  case 297: /* das_type_name: "uint"  */
                     { (yyval.s) = new string("uint"); }
    break;

  case 298: /* das_type_name: "uint2"  */
                     { (yyval.s) = new string("uint2"); }
    break;

  case 299: /* das_type_name: "uint3"  */
                     { (yyval.s) = new string("uint3"); }
    break;

  case 300: /* das_type_name: "uint4"  */
                     { (yyval.s) = new string("uint4"); }
    break;

  case 301: /* das_type_name: "float"  */
                     { (yyval.s) = new string("float"); }
    break;

  case 302: /* das_type_name: "float2"  */
                     { (yyval.s) = new string("float2"); }
    break;

  case 303: /* das_type_name: "float3"  */
                     { (yyval.s) = new string("float3"); }
    break;

  case 304: /* das_type_name: "float4"  */
                     { (yyval.s) = new string("float4"); }
    break;

  case 305: /* das_type_name: "range"  */
                     { (yyval.s) = new string("range"); }
    break;

  case 306: /* das_type_name: "urange"  */
                     { (yyval.s) = new string("urange"); }
    break;

  case 307: /* das_type_name: "range64"  */
                     { (yyval.s) = new string("range64"); }
    break;

  case 308: /* das_type_name: "urange64"  */
                     { (yyval.s) = new string("urange64"); }
    break;

  case 309: /* das_type_name: "int64"  */
                     { (yyval.s) = new string("int64"); }
    break;

  case 310: /* das_type_name: "uint64"  */
                     { (yyval.s) = new string("uint64"); }
    break;

  case 311: /* das_type_name: "double"  */
                     { (yyval.s) = new string("double"); }
    break;

  case 312: /* das_type_name: "int8"  */
                     { (yyval.s) = new string("int8"); }
    break;

  case 313: /* das_type_name: "uint8"  */
                     { (yyval.s) = new string("uint8"); }
    break;

  case 314: /* das_type_name: "int16"  */
                     { (yyval.s) = new string("int16"); }
    break;

  case 315: /* das_type_name: "uint16"  */
                     { (yyval.s) = new string("uint16"); }
    break;

  case 316: /* das_type_name: "float16"  */
                     { (yyval.s) = new string("float16"); }
    break;

  case 317: /* das_type_name: "half2"  */
                     { (yyval.s) = new string("half2"); }
    break;

  case 318: /* das_type_name: "half3"  */
                     { (yyval.s) = new string("half3"); }
    break;

  case 319: /* das_type_name: "half4"  */
                     { (yyval.s) = new string("half4"); }
    break;

  case 320: /* das_type_name: "half8"  */
                     { (yyval.s) = new string("half8"); }
    break;

  case 321: /* das_type_name: "short2"  */
                     { (yyval.s) = new string("short2"); }
    break;

  case 322: /* das_type_name: "short3"  */
                     { (yyval.s) = new string("short3"); }
    break;

  case 323: /* das_type_name: "short4"  */
                     { (yyval.s) = new string("short4"); }
    break;

  case 324: /* das_type_name: "short8"  */
                     { (yyval.s) = new string("short8"); }
    break;

  case 325: /* das_type_name: "ushort2"  */
                     { (yyval.s) = new string("ushort2"); }
    break;

  case 326: /* das_type_name: "ushort3"  */
                     { (yyval.s) = new string("ushort3"); }
    break;

  case 327: /* das_type_name: "ushort4"  */
                     { (yyval.s) = new string("ushort4"); }
    break;

  case 328: /* das_type_name: "ushort8"  */
                     { (yyval.s) = new string("ushort8"); }
    break;

  case 329: /* das_type_name: "byte2"  */
                     { (yyval.s) = new string("byte2"); }
    break;

  case 330: /* das_type_name: "byte3"  */
                     { (yyval.s) = new string("byte3"); }
    break;

  case 331: /* das_type_name: "byte4"  */
                     { (yyval.s) = new string("byte4"); }
    break;

  case 332: /* das_type_name: "byte8"  */
                     { (yyval.s) = new string("byte8"); }
    break;

  case 333: /* das_type_name: "byte16"  */
                     { (yyval.s) = new string("byte16"); }
    break;

  case 334: /* das_type_name: "ubyte2"  */
                     { (yyval.s) = new string("ubyte2"); }
    break;

  case 335: /* das_type_name: "ubyte3"  */
                     { (yyval.s) = new string("ubyte3"); }
    break;

  case 336: /* das_type_name: "ubyte4"  */
                     { (yyval.s) = new string("ubyte4"); }
    break;

  case 337: /* das_type_name: "ubyte8"  */
                     { (yyval.s) = new string("ubyte8"); }
    break;

  case 338: /* das_type_name: "ubyte16"  */
                     { (yyval.s) = new string("ubyte16"); }
    break;

  case 339: /* das_type_name: "vfloat8"  */
                     { (yyval.s) = new string("vfloat8"); }
    break;

  case 340: /* das_type_name: "vfloat16"  */
                      { (yyval.s) = new string("vfloat16"); }
    break;

  case 341: /* das_type_name: "vint8"  */
                   { (yyval.s) = new string("vint8"); }
    break;

  case 342: /* das_type_name: "vint16"  */
                    { (yyval.s) = new string("vint16"); }
    break;

  case 343: /* das_type_name: "vuint8"  */
                    { (yyval.s) = new string("vuint8"); }
    break;

  case 344: /* das_type_name: "vuint16"  */
                     { (yyval.s) = new string("vuint16"); }
    break;

  case 345: /* das_type_name: "byte32"  */
                    { (yyval.s) = new string("byte32"); }
    break;

  case 346: /* das_type_name: "byte64"  */
                    { (yyval.s) = new string("byte64"); }
    break;

  case 347: /* das_type_name: "ubyte32"  */
                     { (yyval.s) = new string("ubyte32"); }
    break;

  case 348: /* das_type_name: "ubyte64"  */
                     { (yyval.s) = new string("ubyte64"); }
    break;

  case 349: /* das_type_name: "short16"  */
                     { (yyval.s) = new string("short16"); }
    break;

  case 350: /* das_type_name: "short32"  */
                     { (yyval.s) = new string("short32"); }
    break;

  case 351: /* das_type_name: "ushort16"  */
                      { (yyval.s) = new string("ushort16"); }
    break;

  case 352: /* das_type_name: "ushort32"  */
                      { (yyval.s) = new string("ushort32"); }
    break;

  case 353: /* das_type_name: "half16"  */
                    { (yyval.s) = new string("half16"); }
    break;

  case 354: /* das_type_name: "half32"  */
                    { (yyval.s) = new string("half32"); }
    break;

  case 355: /* optional_template: %empty  */
                                        { (yyval.b) = false; }
    break;

  case 356: /* optional_template: "template"  */
                                        { (yyval.b) = true; }
    break;

  case 357: /* global_function_declaration: optional_annotation_list_with_emit_semis "def" optional_template function_declaration  */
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

  case 358: /* optional_public_or_private_function: %empty  */
                        { (yyval.b) = yyextra->g_thisStructure ? !yyextra->g_thisStructure->privateStructure : yyextra->g_Program->thisModule->isPublic; }
    break;

  case 359: /* optional_public_or_private_function: "private"  */
                        { (yyval.b) = false; }
    break;

  case 360: /* optional_public_or_private_function: "public"  */
                        { (yyval.b) = true; }
    break;

  case 361: /* function_declaration_header: function_name optional_function_argument_list optional_function_type  */
                                                                                                {
        (yyval.pFuncDecl) = ast_functionDeclarationHeader(scanner,(yyvsp[-2].s),(yyvsp[-1].pVarDeclList),(yyvsp[0].pTypeDecl),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 362: /* $@15: %empty  */
                                                     {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
        }
    }
    break;

  case 363: /* function_declaration: optional_public_or_private_function $@15 function_declaration_header optional_emit_semis block_or_simple_block  */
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

  case 364: /* expression_block_finally: %empty  */
        {
        (yyval.pExpression) = nullptr;
    }
    break;

  case 365: /* $@16: %empty  */
                  {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 366: /* $@17: %empty  */
                             {
        yyextra->pop_nesteds();
    }
    break;

  case 367: /* expression_block_finally: "finally" $@16 '{' expressions $@17 '}'  */
          {
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 368: /* $@18: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 369: /* $@19: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 370: /* expression_block: '{' $@18 expressions $@19 '}' expression_block_finally  */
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

  case 371: /* expr_call_pipe_no_bracket: expr_call expr_full_block_assumed_piped  */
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

  case 372: /* expr_call_pipe_no_bracket: expr_method_call_no_bracket expr_full_block_assumed_piped  */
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

  case 373: /* expr_call_pipe_no_bracket: expr_field_no_bracket expr_full_block_assumed_piped  */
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

  case 374: /* expr_call_pipe_no_bracket: expr_named_call expr_full_block_assumed_piped  */
                                                                 {
        // free-function named call + piped block: pad-aware resolution lands it on the block param
        auto nc = (ExprNamedCall *) (yyvsp[-1].pExpression);
        nc->nonNamedArguments.push_back((yyvsp[0].pExpression));
        nc->pipedCallArgument = true;
        nc->at = tokAt(scanner,(yyloc));
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 375: /* expression_any: SEMICOLON  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 376: /* expression_any: expr_assign_no_bracket SEMICOLON  */
                                                    { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 377: /* expression_any: expression_delete SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 378: /* expression_any: expression_let  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 379: /* expression_any: expression_while_loop  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 380: /* expression_any: expression_unsafe  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 381: /* expression_any: expression_with  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 382: /* expression_any: expression_with_alias SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 383: /* expression_any: expression_for_loop  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 384: /* expression_any: expression_break SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 385: /* expression_any: expression_continue SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 386: /* expression_any: expression_return SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 387: /* expression_any: expression_yield SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 388: /* expression_any: expression_if_then_else  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 389: /* expression_any: expression_if_then_else_oneliner  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 390: /* expression_any: expression_try_catch  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 391: /* expression_any: expression_label SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 392: /* expression_any: expression_goto SEMICOLON  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 393: /* expression_any: "pass" SEMICOLON  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 394: /* $@20: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 395: /* $@21: %empty  */
                         {
        yyextra->pop_nesteds();
    }
    break;

  case 396: /* expression_any: '{' $@20 expressions $@21 '}' expression_block_finally  */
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

  case 397: /* expressions: %empty  */
        {
        (yyval.pExpression) = new ExprBlock();
        (yyval.pExpression)->at = LineInfo(yyextra->g_FileAccessStack.back(),
            yylloc.first_column,yylloc.first_line,yylloc.last_column,yylloc.last_line);
    }
    break;

  case 398: /* expressions: expressions expression_any  */
                                                        {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        if ( (yyvsp[0].pExpression) ) {
            static_cast<ExprBlock*>((yyvsp[-1].pExpression))->list.push_back((yyvsp[0].pExpression));
        }
    }
    break;

  case 399: /* expressions: expressions error  */
                                 {
        (void)(yyvsp[-1].pExpression); /* gc_node — don't delete Expression */ (yyval.pExpression) = nullptr; YYABORT;
    }
    break;

  case 400: /* optional_expr_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 401: /* optional_expr_list: expr_list optional_comma  */
                                            { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 402: /* optional_expr_map_tuple_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 403: /* optional_expr_map_tuple_list: expr_map_tuple_list optional_comma  */
                                                      { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 404: /* type_declaration_no_options_list: type_declaration  */
                               {
        (yyval.pTypeDeclList) = new vector<Expression *>();
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 405: /* type_declaration_no_options_list: type_declaration_no_options_list c_or_s type_declaration  */
                                                                              {
        (yyval.pTypeDeclList) = (yyvsp[-2].pTypeDeclList);
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 406: /* name_in_namespace: "name"  */
                                               { (yyval.s) = (yyvsp[0].s); }
    break;

  case 407: /* name_in_namespace: "name" "::" "name"  */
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

  case 408: /* name_in_namespace: "::" "name"  */
                                               { *(yyvsp[0].s) = "::" + *(yyvsp[0].s); (yyval.s) = (yyvsp[0].s); }
    break;

  case 409: /* expression_delete: "delete" expr  */
                                      {
        (yyval.pExpression) = new ExprDelete(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
    }
    break;

  case 410: /* expression_delete: "delete" "explicit" expr  */
                                                   {
        auto delExpr = new ExprDelete(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
        delExpr->native = true;
        (yyval.pExpression) = delExpr;
    }
    break;

  case 411: /* $@22: %empty  */
           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 412: /* $@23: %empty  */
                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 413: /* new_type_declaration: '<' $@22 type_declaration '>' $@23  */
                                                                                                                                                {
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 414: /* new_type_declaration: structure_type_declaration  */
                                               {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 415: /* expr_new: "new" new_type_declaration  */
                                                       {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[0].pTypeDecl),false);
    }
    break;

  case 416: /* expr_new: "new" new_type_declaration '(' use_initializer ')'  */
                                                                                     {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[-3].pTypeDecl),true);
        ((ExprNew *)(yyval.pExpression))->initializer = (yyvsp[-1].b);
    }
    break;

  case 417: /* expr_new: "new" new_type_declaration '(' expr_list ')'  */
                                                                                    {
        auto pNew = new ExprNew(tokAt(scanner,(yyloc)),(yyvsp[-3].pTypeDecl),true);
        (yyval.pExpression) = parseFunctionArguments(pNew,(yyvsp[-1].pExpression));
    }
    break;

  case 418: /* expr_new: "new" new_type_declaration '(' make_struct_single ')'  */
                                                                                      {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-3]),(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
    }
    break;

  case 419: /* expr_new: "new" new_type_declaration '(' "uninitialized" make_struct_single ')'  */
                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-4].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
    }
    break;

  case 420: /* expr_new: "new" make_decl  */
                                    {
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 421: /* expression_break: "break"  */
                       { (yyval.pExpression) = new ExprBreak(tokAt(scanner,(yylsp[0]))); }
    break;

  case 422: /* expression_continue: "continue"  */
                          { (yyval.pExpression) = new ExprContinue(tokAt(scanner,(yylsp[0]))); }
    break;

  case 423: /* expression_return: "return"  */
                        {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[0])),nullptr);
    }
    break;

  case 424: /* expression_return: "return" expr  */
                                      {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 425: /* expression_return: "return" "<-" expr  */
                                             {
        auto pRet = new ExprReturn(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 426: /* expression_yield: "yield" expr  */
                                     {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
    }
    break;

  case 427: /* expression_yield: "yield" "<-" expr  */
                                            {
        auto pRet = new ExprYield(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 428: /* expression_try_catch: "try" expression_block "recover" expression_block  */
                                                                                       {
        (yyval.pExpression) = new ExprTryCatch(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 429: /* kwd_let_var_or_nothing: "let"  */
                 { (yyval.b) = true; }
    break;

  case 430: /* kwd_let_var_or_nothing: "var"  */
                 { (yyval.b) = false; }
    break;

  case 431: /* kwd_let_var_or_nothing: %empty  */
                    { (yyval.b) = true; }
    break;

  case 432: /* kwd_let: "let"  */
                 { (yyval.b) = true; }
    break;

  case 433: /* kwd_let: "var"  */
                 { (yyval.b) = false; }
    break;

  case 434: /* optional_in_scope: "inscope"  */
                    { (yyval.b) = true; }
    break;

  case 435: /* optional_in_scope: %empty  */
                     { (yyval.b) = false; }
    break;

  case 436: /* tuple_expansion: "name"  */
                    {
        (yyval.pNameList) = new vector<string>();
        (yyval.pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 437: /* tuple_expansion: tuple_expansion ',' "name"  */
                                             {
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
        (yyval.pNameList) = (yyvsp[-2].pNameList);
    }
    break;

  case 438: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 439: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr SEMICOLON  */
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

  case 440: /* expression_let: kwd_let optional_in_scope optional_field_annotation let_variable_declaration  */
                                                                                                {
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-1].aaList);
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-3].b),(yyvsp[-2].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 441: /* expression_let: kwd_let optional_in_scope tuple_expansion_variable_declaration  */
                                                                             {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 442: /* expression_let: kwd_let optional_in_scope '{' variable_declaration_list '}'  */
                                                                               {
        (yyval.pExpression) = ast_LetList(scanner,(yyvsp[-4].b),(yyvsp[-3].b),*(yyvsp[-1].pVarDeclList),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 443: /* $@24: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 444: /* $@25: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 445: /* expr_cast: "cast" '<' $@24 type_declaration_no_options '>' $@25 '(' expr ')'  */
                                                                                                                                                                                            {
        (yyval.pExpression) = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
    }
    break;

  case 446: /* $@26: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 447: /* $@27: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 448: /* expr_cast: "upcast" '<' $@26 type_declaration_no_options '>' $@27 '(' expr ')'  */
                                                                                                                                                                                              {
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
        pCast->upcast = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 449: /* $@28: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 450: /* $@29: %empty  */
                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 451: /* expr_cast: "reinterpret" '<' $@28 type_declaration_no_options '>' $@29 '(' expr ')'  */
                                                                                                                                                                                                   {
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),(yyvsp[-5].pTypeDecl));
        pCast->reinterpret = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 452: /* $@30: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 453: /* $@31: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 454: /* expr_type_decl: "type" '<' $@30 type_declaration '>' $@31  */
                                                                                                                                                          {
        (yyval.pExpression) = new ExprTypeDecl(tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 455: /* expr_type_info: "typeinfo" name_in_namespace '(' expr ')'  */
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

  case 456: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" '>' '(' expr ')'  */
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

  case 457: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" c_or_s "name" '>' '(' expr ')'  */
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

  case 458: /* expr_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 459: /* expr_list: "<-" expr  */
                             {
            (yyval.pExpression) = ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yyloc)));
    }
    break;

  case 460: /* expr_list: expr_list ',' expr  */
                                        {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 461: /* expr_list: expr_list ',' "<-" expr  */
                                                   {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yylsp[0]))));
    }
    break;

  case 462: /* block_or_simple_block: expression_block  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 463: /* block_or_simple_block: "=>" expr_no_bracket  */
                                                   {
            auto retE = new ExprReturn(tokAt(scanner,(yyloc)), (yyvsp[0].pExpression));
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yyloc));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 464: /* block_or_simple_block: "=>" "<-" expr_no_bracket  */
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

  case 465: /* block_or_lambda: '$'  */
                { (yyval.i) = 0;   /* block */  }
    break;

  case 466: /* block_or_lambda: '@'  */
                { (yyval.i) = 1;   /* lambda */ }
    break;

  case 467: /* block_or_lambda: "@@"  */
                  { (yyval.i) = 2;   /* local function */ }
    break;

  case 468: /* capture_entry: '&' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_reference); delete (yyvsp[0].s); }
    break;

  case 469: /* capture_entry: '=' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_copy); delete (yyvsp[0].s); }
    break;

  case 470: /* capture_entry: "<-" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_move); delete (yyvsp[0].s); }
    break;

  case 471: /* capture_entry: ":=" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_clone); delete (yyvsp[0].s); }
    break;

  case 472: /* capture_entry: "name" '(' "name" ')'  */
                                    { (yyval.pCapt) = ast_makeCaptureEntry(scanner,tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s),*(yyvsp[-1].s)); delete (yyvsp[-3].s); delete (yyvsp[-1].s); }
    break;

  case 473: /* capture_list: capture_entry  */
                         {
        (yyval.pCaptList) = new vector<CaptureEntry>();
        (yyval.pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
    }
    break;

  case 474: /* capture_list: capture_list ',' capture_entry  */
                                               {
        (yyvsp[-2].pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
        (yyval.pCaptList) = (yyvsp[-2].pCaptList);
    }
    break;

  case 475: /* optional_capture_list: %empty  */
        { (yyval.pCaptList) = nullptr; }
    break;

  case 476: /* optional_capture_list: "capture" '(' capture_list ')'  */
                                             { (yyval.pCaptList) = (yyvsp[-1].pCaptList); }
    break;

  case 477: /* expr_full_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type optional_emit_semis block_or_simple_block  */
                                                                                                                {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-5].faList),(yyvsp[-4].pCaptList),(yyvsp[-3].pVarDeclList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 478: /* expr_full_block_assumed_piped: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type optional_emit_semis block_or_simple_block  */
                                                                                                                {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-5].faList),(yyvsp[-4].pCaptList),(yyvsp[-3].pVarDeclList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 479: /* expr_full_block_assumed_piped: '{' expressions '}'  */
                                   {
        // block span is brace-to-brace (@$), not the statements' span (@block)
        (yyval.pExpression) = ast_makeBlock(scanner,0,nullptr,nullptr,nullptr,new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc))),(yyvsp[-1].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yyloc)),tokAt(scanner,(yyloc)),LineInfo());
    }
    break;

  case 480: /* expr_numeric_const: "integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt>(tokAt(scanner,(yylsp[0])),(int32_t)(yyvsp[0].i)); }
    break;

  case 481: /* expr_numeric_const: "unsigned integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt>(tokAt(scanner,(yylsp[0])),(uint32_t)(yyvsp[0].ui)); }
    break;

  case 482: /* expr_numeric_const: "long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),(int64_t)(yyvsp[0].i64)); }
    break;

  case 483: /* expr_numeric_const: '-' "int64 minimum magnitude (requires minus)"  */
                                             { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yyloc)),int64_t(INT64_MIN)); }
    break;

  case 484: /* expr_numeric_const: "unsigned long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt64>(tokAt(scanner,(yylsp[0])),(uint64_t)(yyvsp[0].ui64)); }
    break;

  case 485: /* expr_numeric_const: "unsigned int8 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt8>(tokAt(scanner,(yylsp[0])),(uint8_t)(yyvsp[0].ui)); }
    break;

  case 486: /* expr_numeric_const: "floating point constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 487: /* expr_numeric_const: "float16 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat16>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 488: /* expr_numeric_const: "double constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstDouble>(tokAt(scanner,(yylsp[0])),(double)(yyvsp[0].d)); }
    break;

  case 489: /* expr_assign_no_bracket: expr_no_bracket  */
                                                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 490: /* expr_assign_no_bracket: expr_no_bracket '=' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 491: /* expr_assign_no_bracket: expr_no_bracket "<-" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 492: /* expr_assign_no_bracket: expr_no_bracket "<-" make_table_decl  */
                                                                   { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 493: /* expr_assign_no_bracket: expr_no_bracket "<-" array_comprehension  */
                                                                     { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 494: /* expr_assign_no_bracket: expr_no_bracket ":=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 495: /* expr_assign_no_bracket: expr_no_bracket "!==" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 496: /* expr_assign_no_bracket: expr_no_bracket "!<-" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 497: /* expr_assign_no_bracket: expr_no_bracket "!<-" make_table_decl  */
                                                                      { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 498: /* expr_assign_no_bracket: expr_no_bracket "!<-" array_comprehension  */
                                                                        { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 499: /* expr_assign_no_bracket: expr_no_bracket "!:=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression),true); }
    break;

  case 500: /* expr_assign_no_bracket: expr_no_bracket "&=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 501: /* expr_assign_no_bracket: expr_no_bracket "|=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 502: /* expr_assign_no_bracket: expr_no_bracket "^=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 503: /* expr_assign_no_bracket: expr_no_bracket "&&=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 504: /* expr_assign_no_bracket: expr_no_bracket "||=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 505: /* expr_assign_no_bracket: expr_no_bracket "^^=" expr_no_bracket  */
                                                                      { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 506: /* expr_assign_no_bracket: expr_no_bracket "+=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 507: /* expr_assign_no_bracket: expr_no_bracket "-=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 508: /* expr_assign_no_bracket: expr_no_bracket "*=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 509: /* expr_assign_no_bracket: expr_no_bracket "/=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 510: /* expr_assign_no_bracket: expr_no_bracket "%=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 511: /* expr_assign_no_bracket: expr_no_bracket "<<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 512: /* expr_assign_no_bracket: expr_no_bracket ">>=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 513: /* expr_assign_no_bracket: expr_no_bracket "<<<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 514: /* expr_assign_no_bracket: expr_no_bracket ">>>=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 515: /* expr_named_call: name_in_namespace '(' '[' make_struct_fields ']' ')'  */
                                                                         {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 516: /* expr_named_call: name_in_namespace '(' expr_list ',' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-7].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-5].pExpression));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-7].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 517: /* expr_named_call: name_in_namespace '(' expr_list ',' make_struct_fields ')'  */
                                                                                          {
        // bracket-less mixed named call: foo(pos..., name = value) -- named args are a strict suffix
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-3].pExpression));
        nc->arguments = (yyvsp[-1].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 518: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' ')'  */
                                                                    {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 519: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' expr_list ')'  */
                                                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 520: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                                     {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 521: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' expr_list ',' make_struct_fields ')'  */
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

  case 522: /* expr_method_call_no_bracket: expr_no_bracket "->" "name" '(' make_struct_fields ')'  */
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

  case 523: /* func_addr_name: name_in_namespace  */
                                    {
        (yyval.pExpression) = new ExprAddr(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 524: /* func_addr_name: "$i" '(' expr ')'  */
                                          {
        auto expr = new ExprAddr(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression), expr, "i");
    }
    break;

  case 525: /* func_addr_expr: "@@" func_addr_name  */
                                            {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 526: /* $@32: %empty  */
                      { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 527: /* $@33: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 528: /* func_addr_expr: "@@" '<' $@32 type_declaration_no_options '>' $@33 func_addr_name  */
                                                                                                                                                                                             {
        auto expr = (ExprAddr *) ((yyvsp[0].pExpression)->rtti_isAddr() ? (yyvsp[0].pExpression) : (((ExprTag *) (yyvsp[0].pExpression))->value));
        expr->funcType = (yyvsp[-3].pTypeDecl);
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 529: /* $@34: %empty  */
                      { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 530: /* $@35: %empty  */
                                                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 531: /* func_addr_expr: "@@" '<' $@34 optional_function_argument_list optional_function_type '>' $@35 func_addr_name  */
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

  case 532: /* expr_field_no_bracket: expr_no_bracket '.' "name"  */
                                                         {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 533: /* expr_field_no_bracket: expr_no_bracket '.' '.' "name"  */
                                                             {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 534: /* expr_field_no_bracket: expr_no_bracket "!." "name"  */
                                                            {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 535: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' ')'  */
                                                                 {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 536: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' expr_list ')'  */
                                                                                      {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 537: /* expr_field_no_bracket: expr_no_bracket "!." "name" '(' ')'  */
                                                                    {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s), true);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 538: /* expr_field_no_bracket: expr_no_bracket "!." "name" '(' expr_list ')'  */
                                                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s), true);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 539: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yyloc)),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 540: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' expr_list ',' make_struct_fields ')'  */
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

  case 541: /* expr_field_no_bracket: expr_no_bracket '.' "name" '(' make_struct_fields ')'  */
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

  case 542: /* expr_field_no_bracket: expr_no_bracket '.' basic_type_declaration '(' ')'  */
                                                                                   {
        auto method_name = das_to_string((yyvsp[-2].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-4]),(yylsp[-2])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 543: /* expr_field_no_bracket: expr_no_bracket '.' basic_type_declaration '(' expr_list ')'  */
                                                                                                        {
        auto method_name = das_to_string((yyvsp[-3].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yyloc)), tokRangeAt(scanner,(yylsp[-5]),(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 544: /* $@36: %empty  */
                                          { yyextra->das_suppress_errors=true; }
    break;

  case 545: /* $@37: %empty  */
                                                                                       { yyextra->das_suppress_errors=false; }
    break;

  case 546: /* expr_field_no_bracket: expr_no_bracket '.' $@36 error $@37  */
                                                                                                                               {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-3])), (yyvsp[-4].pExpression), "");
        yyerrok;
    }
    break;

  case 547: /* expr_call: name_in_namespace '(' ')'  */
                                               {
            (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),*(yyvsp[-2].s));
            delete (yyvsp[-2].s);
    }
    break;

  case 548: /* expr_call: name_in_namespace '(' "uninitialized" ')'  */
                                                          {
            auto dd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
            dd->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            dd->useInitializer = false;
            dd->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = dd;
    }
    break;

  case 549: /* expr_call: name_in_namespace '(' make_struct_single ')'  */
                                                               {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-3]),(yyloc));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 550: /* expr_call: name_in_namespace '(' "uninitialized" make_struct_single ')'  */
                                                                                 {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-4])),*(yyvsp[-4].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-4].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 551: /* expr_call: name_in_namespace '(' expr_list ')'  */
                                                                    {
            (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),*(yyvsp[-3].s)),(yyvsp[-1].pExpression));
            delete (yyvsp[-3].s);
    }
    break;

  case 552: /* expr_call: basic_type_declaration '(' ')'  */
                                                    {
        (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-2].type)));
    }
    break;

  case 553: /* expr_call: basic_type_declaration '(' expr_list ')'  */
                                                                         {
        (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-3].type))),(yyvsp[-1].pExpression));
    }
    break;

  case 554: /* expr: expr_no_bracket  */
                                       { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 555: /* expr: make_table_decl  */
                                     { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 556: /* expr: array_comprehension  */
                                     { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 557: /* expr_no_bracket: "null"  */
                                              { (yyval.pExpression) = new ExprConstPtr(tokAt(scanner,(yylsp[0])),nullptr); }
    break;

  case 558: /* expr_no_bracket: name_in_namespace  */
                                              { (yyval.pExpression) = new ExprVar(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 559: /* expr_no_bracket: expr_numeric_const  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 560: /* expr_no_bracket: expr_reader  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 561: /* expr_no_bracket: string_builder  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 562: /* expr_no_bracket: make_decl_no_bracket  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 563: /* expr_no_bracket: "true"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),true); }
    break;

  case 564: /* expr_no_bracket: "false"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),false); }
    break;

  case 565: /* expr_no_bracket: expr_field_no_bracket  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 566: /* expr_no_bracket: expr_mtag_no_bracket  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 567: /* expr_no_bracket: '!' expr_no_bracket  */
                                                         { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"!",(yyvsp[0].pExpression)); }
    break;

  case 568: /* expr_no_bracket: '~' expr_no_bracket  */
                                                         { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"~",(yyvsp[0].pExpression)); }
    break;

  case 569: /* expr_no_bracket: '+' expr_no_bracket  */
                                                             { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"+",(yyvsp[0].pExpression)); }
    break;

  case 570: /* expr_no_bracket: '-' expr_no_bracket  */
                                                             { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"-",(yyvsp[0].pExpression)); }
    break;

  case 571: /* expr_no_bracket: expr_no_bracket "<<" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 572: /* expr_no_bracket: expr_no_bracket ">>" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 573: /* expr_no_bracket: expr_no_bracket "<<<" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 574: /* expr_no_bracket: expr_no_bracket ">>>" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">>>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 575: /* expr_no_bracket: expr_no_bracket '+' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"+", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 576: /* expr_no_bracket: expr_no_bracket '-' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"-", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 577: /* expr_no_bracket: expr_no_bracket '*' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"*", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 578: /* expr_no_bracket: expr_no_bracket '/' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"/", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 579: /* expr_no_bracket: expr_no_bracket '%' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"%", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 580: /* expr_no_bracket: expr_no_bracket '<' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 581: /* expr_no_bracket: expr_no_bracket '>' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 582: /* expr_no_bracket: expr_no_bracket "==" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"==", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 583: /* expr_no_bracket: expr_no_bracket "!=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"!=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 584: /* expr_no_bracket: expr_no_bracket "<=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 585: /* expr_no_bracket: expr_no_bracket ">=" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),">=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 586: /* expr_no_bracket: expr_no_bracket '&' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 587: /* expr_no_bracket: expr_no_bracket '|' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"|", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 588: /* expr_no_bracket: expr_no_bracket '^' expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 589: /* expr_no_bracket: expr_no_bracket "&&" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"&&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 590: /* expr_no_bracket: expr_no_bracket "||" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"||", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 591: /* expr_no_bracket: expr_no_bracket "^^" expr_no_bracket  */
                                                                   { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yyloc)),"^^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 592: /* expr_no_bracket: expr_no_bracket ".." expr_no_bracket  */
                                                                   {
        auto itv = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"interval");
        itv->arguments.push_back((yyvsp[-2].pExpression));
        itv->arguments.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = itv;
    }
    break;

  case 593: /* expr_no_bracket: "++" expr_no_bracket  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"++", (yyvsp[0].pExpression)); }
    break;

  case 594: /* expr_no_bracket: "--" expr_no_bracket  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"--", (yyvsp[0].pExpression)); }
    break;

  case 595: /* expr_no_bracket: expr_no_bracket "++"  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"+++", (yyvsp[-1].pExpression)); }
    break;

  case 596: /* expr_no_bracket: expr_no_bracket "--"  */
                                                            { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yyloc)),"---", (yyvsp[-1].pExpression)); }
    break;

  case 597: /* expr_no_bracket: '(' expr_list optional_comma ')'  */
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

  case 598: /* expr_no_bracket: '(' make_struct_single ')'  */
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

  case 599: /* expr_no_bracket: expr_no_bracket '[' expr ']'  */
                                                            { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 600: /* expr_no_bracket: expr_no_bracket '.' '[' expr ']'  */
                                                                { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 601: /* expr_no_bracket: expr_no_bracket "![" expr ']'  */
                                                               { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 602: /* expr_no_bracket: expr_no_bracket "?[" expr ']'  */
                                                            { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 603: /* expr_no_bracket: expr_no_bracket '.' "?[" expr ']'  */
                                                                { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 604: /* expr_no_bracket: expr_no_bracket "!?[" expr ']'  */
                                                               { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yyloc)), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 605: /* expr_no_bracket: expr_no_bracket "?." "name"  */
                                                            { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 606: /* expr_no_bracket: expr_no_bracket '.' "?." "name"  */
                                                                { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 607: /* expr_no_bracket: expr_no_bracket "!?." "name"  */
                                                               { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 608: /* expr_no_bracket: func_addr_expr  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 609: /* expr_no_bracket: expr_call  */
                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 610: /* expr_no_bracket: '*' expr_no_bracket  */
                                                              { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yyloc)),(yyvsp[0].pExpression)); }
    break;

  case 611: /* expr_no_bracket: "deref" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression)); }
    break;

  case 612: /* expr_no_bracket: "addr" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprRef2Ptr(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression)); }
    break;

  case 613: /* $@38: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 614: /* $@39: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 615: /* expr_no_bracket: "addr" '<' $@38 type_declaration_no_options '>' $@39 '(' expr ')'  */
                                                                                                                                                                                            {
        auto pRef2Ptr = new ExprRef2Ptr(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression));
        pRef2Ptr->generated = true;
        auto pCast = new ExprCast(tokAt(scanner,(yyloc)),pRef2Ptr,(yyvsp[-5].pTypeDecl));
        pCast->reinterpret = true;
        pCast->fromAddrSugar = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 616: /* expr_no_bracket: expr_generator  */
                                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 617: /* expr_no_bracket: expr_no_bracket "??" expr_no_bracket  */
                                                                         { (yyval.pExpression) = new ExprNullCoalescing(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 618: /* expr_no_bracket: expr_no_bracket "!??" expr_no_bracket  */
                                                                            {
        auto nc = new ExprNullCoalescing(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        nc->no_promotion = true;
        (yyval.pExpression) = nc;
    }
    break;

  case 619: /* expr_no_bracket: expr_no_bracket '?' expr_no_bracket ':' expr_no_bracket  */
                                                                                           {
            (yyval.pExpression) = new ExprOp3(tokAt(scanner,(yyloc)),"?",(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        }
    break;

  case 620: /* $@40: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 621: /* $@41: %empty  */
                                                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 622: /* expr_no_bracket: expr_no_bracket "is" "type" '<' $@40 type_declaration_no_options '>' $@41  */
                                                                                                                                                                                                      {
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 623: /* expr_no_bracket: expr_no_bracket "is" basic_type_declaration  */
                                                                          {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),vdecl);
    }
    break;

  case 624: /* expr_no_bracket: expr_no_bracket "is" "name"  */
                                                         {
        (yyval.pExpression) = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 625: /* $@42: %empty  */
                                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 626: /* $@43: %empty  */
                                                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 627: /* expr_no_bracket: expr_no_bracket "!is" "type" '<' $@42 type_declaration_no_options '>' $@43  */
                                                                                                                                                                                                     {
        auto isx = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
        isx->no_promotion = true;
        (yyval.pExpression) = isx;
    }
    break;

  case 628: /* expr_no_bracket: expr_no_bracket "!is" basic_type_declaration  */
                                                                         {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        auto isx = new ExprIs(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),vdecl);
        isx->no_promotion = true;
        (yyval.pExpression) = isx;
    }
    break;

  case 629: /* expr_no_bracket: expr_no_bracket "!is" "name"  */
                                                        {
        auto isv = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        isv->no_promotion = true;
        (yyval.pExpression) = isv;
        delete (yyvsp[0].s);
    }
    break;

  case 630: /* expr_no_bracket: expr_no_bracket "as" "name"  */
                                                         {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 631: /* $@44: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 632: /* $@45: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 633: /* expr_no_bracket: expr_no_bracket "as" "type" '<' $@44 type_declaration '>' $@45  */
                                                                                                                                                                                           {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 634: /* expr_no_bracket: expr_no_bracket "as" basic_type_declaration  */
                                                                          {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 635: /* expr_no_bracket: expr_no_bracket "!as" "name"  */
                                                        {
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[0].s);
    }
    break;

  case 636: /* $@46: %empty  */
                                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 637: /* $@47: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 638: /* expr_no_bracket: expr_no_bracket "!as" "type" '<' $@46 type_declaration '>' $@47  */
                                                                                                                                                                                          {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 639: /* expr_no_bracket: expr_no_bracket "!as" basic_type_declaration  */
                                                                         {
        auto asv = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
    }
    break;

  case 640: /* expr_no_bracket: expr_no_bracket '?' "as" "name"  */
                                                             {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 641: /* $@48: %empty  */
                                                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 642: /* $@49: %empty  */
                                                                                                                                                              { yyextra->das_arrow_depth --; }
    break;

  case 643: /* expr_no_bracket: expr_no_bracket '?' "as" "type" '<' $@48 type_declaration '>' $@49  */
                                                                                                                                                                                               {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-8].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 644: /* expr_no_bracket: expr_no_bracket '?' "as" basic_type_declaration  */
                                                                              {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 645: /* expr_no_bracket: expr_no_bracket "!?as" "name"  */
                                                         {
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[0].s);
    }
    break;

  case 646: /* $@50: %empty  */
                                                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 647: /* $@51: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 648: /* expr_no_bracket: expr_no_bracket "!?as" "type" '<' $@50 type_declaration '>' $@51  */
                                                                                                                                                                                           {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-7].pExpression),vname);
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 649: /* expr_no_bracket: expr_no_bracket "!?as" basic_type_declaration  */
                                                                          {
        auto asv = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
        asv->no_promotion = true;
        (yyval.pExpression) = asv;
    }
    break;

  case 650: /* expr_no_bracket: expr_type_info  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 651: /* expr_no_bracket: expr_type_decl  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 652: /* expr_no_bracket: expr_cast  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 653: /* expr_no_bracket: expr_new  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 654: /* expr_no_bracket: expr_method_call_no_bracket  */
                                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 655: /* expr_no_bracket: expr_named_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 656: /* expr_no_bracket: expr_full_block  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 657: /* expr_no_bracket: expr_no_bracket "<|" expr_no_bracket  */
                                                                      { (yyval.pExpression) = ast_lpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1])),true); }
    break;

  case 658: /* expr_no_bracket: expr_no_bracket "|>" expr_no_bracket  */
                                                                      { (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 659: /* expr_no_bracket: expr_no_bracket "|>" basic_type_declaration  */
                                                                     {
        auto fncall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[0].type)));
        (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),fncall,tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 660: /* expr_no_bracket: expr_call_pipe_no_bracket  */
                                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 661: /* expr_no_bracket: "unsafe" '(' expr ')'  */
                                         {
            (yyvsp[-1].pExpression)->alwaysSafe = true;
            (yyvsp[-1].pExpression)->userSaidItsSafe = true;
            (yyval.pExpression) = (yyvsp[-1].pExpression);
        }
    break;

  case 662: /* expr_no_bracket: expr_no_bracket "=>" expr_no_bracket  */
                                                               {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 663: /* expr_no_bracket: expr_no_bracket "=>" "<-" expr_no_bracket  */
                                                                                  {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-3].pExpression));
        mt->values.push_back(ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yylsp[0]))));
        (yyval.pExpression) = mt;
    }
    break;

  case 664: /* expr_no_bracket: expr_no_bracket "=>" make_table_decl  */
                                                               {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 665: /* expr_no_bracket: expr_no_bracket "=>" array_comprehension  */
                                                                   {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 666: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' ')'  */
                                                                                                              {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),nullptr,tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 667: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' expr ')'  */
                                                                                                                            {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-5].pTypeDecl),(yyvsp[-3].pCaptList),(yyvsp[-1].pExpression),tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 668: /* expr_generator: "generator" '<' type_declaration_no_options '>' optional_capture_list optional_emit_semis expression_block  */
                                                                                                                                                  {
        auto closure = new ExprMakeBlock(tokAt(scanner,(yylsp[0])),(yyvsp[0].pExpression));
        ((ExprBlock *)(yyvsp[0].pExpression))->returnType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),closure,tokAt(scanner,(yyloc)),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 669: /* expr_mtag_no_bracket: "$$" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"e"); }
    break;

  case 670: /* expr_mtag_no_bracket: "$i" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"i"); }
    break;

  case 671: /* expr_mtag_no_bracket: "$v" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"v"); }
    break;

  case 672: /* expr_mtag_no_bracket: "$b" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"b"); }
    break;

  case 673: /* expr_mtag_no_bracket: "$a" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),"a"); }
    break;

  case 674: /* expr_mtag_no_bracket: "..."  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[0])),nullptr,"..."); }
    break;

  case 675: /* expr_mtag_no_bracket: "$c" '(' expr ')' '(' ')'  */
                                                                  {
            auto ccall = yyextra->g_Program->makeCall(tokRangeAt(scanner,(yylsp[-1]),(yylsp[0])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``");
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-3].pExpression),ccall,"c");
        }
    break;

  case 676: /* expr_mtag_no_bracket: "$c" '(' expr ')' '(' expr_list ')'  */
                                                                                      {
            auto ccall = parseFunctionArguments(yyextra->g_Program->makeCall(tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``"),(yyvsp[-1].pExpression));
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-4].pExpression),ccall,"c");
        }
    break;

  case 677: /* expr_mtag_no_bracket: expr_no_bracket '.' "$f" '(' expr ')'  */
                                                                           {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 678: /* expr_mtag_no_bracket: expr_no_bracket "?." "$f" '(' expr ')'  */
                                                                            {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 679: /* expr_mtag_no_bracket: expr_no_bracket '.' '.' "$f" '(' expr ')'  */
                                                                               {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 680: /* expr_mtag_no_bracket: expr_no_bracket "!." "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 681: /* expr_mtag_no_bracket: expr_no_bracket '.' "?." "$f" '(' expr ')'  */
                                                                                {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 682: /* expr_mtag_no_bracket: expr_no_bracket "!?." "$f" '(' expr ')'  */
                                                                               {
        auto cfield = new ExprSafeField(tokAt(scanner,(yyloc)), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 683: /* expr_mtag_no_bracket: expr_no_bracket "as" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 684: /* expr_mtag_no_bracket: expr_no_bracket "!as" "$f" '(' expr ')'  */
                                                                             {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 685: /* expr_mtag_no_bracket: expr_no_bracket '?' "as" "$f" '(' expr ')'  */
                                                                                  {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-6].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 686: /* expr_mtag_no_bracket: expr_no_bracket "!?as" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 687: /* expr_mtag_no_bracket: expr_no_bracket "is" "$f" '(' expr ')'  */
                                                                              {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 688: /* expr_mtag_no_bracket: expr_no_bracket "!is" "$f" '(' expr ')'  */
                                                                             {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yyloc)),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        cfield->no_promotion = true;
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 689: /* expr_mtag_no_bracket: "@@" "$c" '(' expr ')'  */
                                                           {
        auto ccall = new ExprAddr(tokAt(scanner,(yylsp[-4])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yyloc)),(yyvsp[-1].pExpression),ccall,"c");
    }
    break;

  case 690: /* optional_field_annotation: %empty  */
                                      { (yyval.aaList) = nullptr; }
    break;

  case 691: /* optional_field_annotation: metadata_argument_list  */
                                      { (yyval.aaList) = (yyvsp[0].aaList); }
    break;

  case 692: /* optional_override: %empty  */
                      { (yyval.i) = OVERRIDE_NONE; }
    break;

  case 693: /* optional_override: "override"  */
                      { (yyval.i) = OVERRIDE_OVERRIDE; }
    break;

  case 694: /* optional_override: "sealed"  */
                      { (yyval.i) = OVERRIDE_SEALED; }
    break;

  case 695: /* optional_constant: %empty  */
                        { (yyval.b) = false; }
    break;

  case 696: /* optional_constant: "const"  */
                        { (yyval.b) = true; }
    break;

  case 697: /* optional_public_or_private_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 698: /* optional_public_or_private_member_variable: "public"  */
                        { (yyval.b) = false; }
    break;

  case 699: /* optional_public_or_private_member_variable: "private"  */
                        { (yyval.b) = true; }
    break;

  case 700: /* optional_static_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 701: /* optional_static_member_variable: "static"  */
                        { (yyval.b) = true; }
    break;

  case 702: /* structure_variable_declaration: optional_field_annotation optional_static_member_variable optional_override optional_public_or_private_member_variable variable_declaration  */
                                                                                                                                                                                      {
        (yyvsp[0].pVarDecl)->override = (yyvsp[-2].i) == OVERRIDE_OVERRIDE;
        (yyvsp[0].pVarDecl)->sealed = (yyvsp[-2].i) == OVERRIDE_SEALED;
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-4].aaList);
        (yyvsp[0].pVarDecl)->isPrivate = (yyvsp[-1].b);
        (yyvsp[0].pVarDecl)->isStatic = (yyvsp[-3].b);
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 703: /* struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 704: /* struct_variable_declaration_list: struct_variable_declaration_list "new line, semicolon"  */
                                                                 { (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList); }
    break;

  case 705: /* struct_variable_declaration_list: struct_variable_declaration_list "typedef" "name" '=' type_declaration SEMICOLON  */
                                                                                                                {
        (yyval.pVarDeclList) = (yyvsp[-5].pVarDeclList);
        ast_structureAlias(scanner,(yyvsp[-3].s),(yyvsp[-1].pTypeDecl),tokAt(scanner,(yylsp[-4])));
    }
    break;

  case 706: /* $@52: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructureFields(tak);
        }
    }
    break;

  case 707: /* struct_variable_declaration_list: struct_variable_declaration_list $@52 structure_variable_declaration SEMICOLON  */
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

  case 708: /* $@53: %empty  */
                                                                                                                     {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-2]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 709: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list_with_emit_semis "def" optional_public_or_private_member_variable "abstract" optional_constant $@53 function_declaration_header SEMICOLON  */
                                                          {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-1]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDefAbstract(scanner,(yyvsp[-8].pVarDeclList),(yyvsp[-7].faList),(yyvsp[-5].b),(yyvsp[-3].b), (yyvsp[-1].pFuncDecl));
            }
    break;

  case 710: /* $@54: %empty  */
                                                                                                                                                                         {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 711: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list_with_emit_semis "def" optional_public_or_private_member_variable optional_static_member_variable optional_override optional_constant $@54 function_declaration_header optional_emit_semis block_or_simple_block  */
                                                                                                 {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-2].pFuncDecl),tak);
                }
                (yyvsp[-2].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDef(scanner,(yyvsp[-10].pVarDeclList),(yyvsp[-9].faList),(yyvsp[-6].b),(yyvsp[-7].b),(yyvsp[-5].i),(yyvsp[-4].b),(yyvsp[-2].pFuncDecl),(yyvsp[0].pExpression),tokRangeAt(scanner,(yylsp[-8]),(yylsp[0])),tokAt(scanner,(yylsp[-9])));
            }
    break;

  case 712: /* function_argument_declaration_no_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_no_type  */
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

  case 713: /* function_argument_declaration_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_type  */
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

  case 714: /* function_argument_declaration_type: "$a" '(' expr ')'  */
                                     {
            auto na = new vector<VariableNameAndPosition>();
            na->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1]))));
            auto decl = new VariableDeclaration(na, new TypeDecl(Type::none, tokAt(scanner,(yyloc))), (yyvsp[-1].pExpression));
            decl->pTypeDecl->isTag = true;
            (yyval.pVarDecl) = decl;
        }
    break;

  case 715: /* function_argument_list: function_argument_declaration_no_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 716: /* function_argument_list: function_argument_declaration_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 717: /* function_argument_list: function_argument_declaration_no_type ';' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 718: /* function_argument_list: function_argument_declaration_type ';' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 719: /* function_argument_list: function_argument_declaration_type ',' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 720: /* tuple_type: type_declaration  */
                                    {
        (yyval.pVarDecl) = new VariableDeclaration(nullptr,(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 721: /* tuple_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 722: /* tuple_type_list: tuple_type  */
                                                       { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 723: /* tuple_type_list: tuple_type_list c_or_s tuple_type  */
                                                       { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 724: /* tuple_alias_type_list: %empty  */
      {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 725: /* tuple_alias_type_list: tuple_type  */
                       {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
        (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 726: /* tuple_alias_type_list: tuple_alias_type_list semis tuple_type  */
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

  case 727: /* variant_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 728: /* variant_type: "name"  */
                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,new TypeDecl(Type::tVoid,tokAt(scanner,(yylsp[0]))),nullptr);
        delete (yyvsp[0].s);
    }
    break;

  case 729: /* variant_type_list: variant_type  */
                                                         { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 730: /* variant_type_list: variant_type_list c_or_s variant_type  */
                                                            { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 731: /* variant_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 732: /* variant_alias_type_list: variant_type  */
                         {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
        (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 733: /* variant_alias_type_list: variant_alias_type_list semis variant_type  */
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

  case 734: /* copy_or_move: '='  */
                    { (yyval.b) = false; }
    break;

  case 735: /* copy_or_move: "<-"  */
                    { (yyval.b) = true; }
    break;

  case 736: /* variable_declaration_no_type: variable_name_with_pos_list  */
                                          {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
        autoT->ref = false;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[0].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 737: /* variable_declaration_no_type: variable_name_with_pos_list '&'  */
                                              {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-1])));
        autoT->ref = true;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-1].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 738: /* variable_declaration_no_type: variable_name_with_pos_list copy_or_move expr  */
                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-2])));
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 739: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration  */
                                                                          {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 740: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration copy_or_move expr  */
                                                                                                      {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 741: /* variable_declaration: variable_declaration_type  */
                                        {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 742: /* variable_declaration: variable_declaration_no_type  */
                                           {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 743: /* copy_or_move_or_clone: '='  */
                    { (yyval.i) = CorM_COPY; }
    break;

  case 744: /* copy_or_move_or_clone: "<-"  */
                    { (yyval.i) = CorM_MOVE; }
    break;

  case 745: /* copy_or_move_or_clone: ":="  */
                    { (yyval.i) = CorM_CLONE; }
    break;

  case 746: /* optional_ref: %empty  */
            { (yyval.b) = false; }
    break;

  case 747: /* optional_ref: '&'  */
            { (yyval.b) = true; }
    break;

  case 748: /* let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 749: /* let_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 750: /* let_variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 751: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 752: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 753: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 754: /* global_let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 755: /* global_let_variable_name_with_pos_list: global_let_variable_name_with_pos_list ',' "name"  */
                                                                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 756: /* variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 757: /* variable_declaration_list: variable_declaration_list SEMICOLON  */
                                                  {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 758: /* variable_declaration_list: variable_declaration_list let_variable_declaration  */
                                                                       {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
        (yyvsp[-1].pVarDeclList)->push_back((yyvsp[0].pVarDecl));
    }
    break;

  case 759: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options SEMICOLON  */
                                                                                                  {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 760: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 761: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 762: /* global_let_variable_declaration: global_let_variable_name_with_pos_list ':' type_declaration_no_options SEMICOLON  */
                                                                                                         {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
    }
    break;

  case 763: /* global_let_variable_declaration: global_let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                                               {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
    }
    break;

  case 764: /* global_let_variable_declaration: global_let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr SEMICOLON  */
                                                                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
    }
    break;

  case 765: /* optional_shared: %empty  */
                     { (yyval.b) = false; }
    break;

  case 766: /* optional_shared: "shared"  */
                     { (yyval.b) = true; }
    break;

  case 767: /* optional_public_or_private_variable: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 768: /* optional_public_or_private_variable: "private"  */
                     { (yyval.b) = false; }
    break;

  case 769: /* optional_public_or_private_variable: "public"  */
                     { (yyval.b) = true; }
    break;

  case 770: /* global_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 771: /* global_variable_declaration_list: global_variable_declaration_list SEMICOLON  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 772: /* $@55: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 773: /* global_variable_declaration_list: global_variable_declaration_list $@55 optional_field_annotation let_variable_declaration  */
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

  case 774: /* global_let: kwd_let optional_shared optional_public_or_private_variable '{' global_variable_declaration_list '}'  */
                                                                                                                                       {
        ast_globalLetList(scanner,(yyvsp[-5].b),(yyvsp[-4].b),(yyvsp[-3].b),(yyvsp[-1].pVarDeclList));
    }
    break;

  case 775: /* $@56: %empty  */
                                                                                        {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 776: /* global_let: kwd_let optional_shared optional_public_or_private_variable $@56 optional_field_annotation global_let_variable_declaration  */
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

  case 777: /* enum_expression: "name"  */
                   {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyval.pEnumPair) = new EnumPair((yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        delete (yyvsp[0].s);
    }
    break;

  case 778: /* enum_expression: "name" '=' expr  */
                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        (yyval.pEnumPair) = new EnumPair((yyvsp[-2].s),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-2])));
        delete (yyvsp[-2].s);
    }
    break;

  case 781: /* enum_list: %empty  */
        {
        (yyval.pEnumList) = new Enumeration();
    }
    break;

  case 782: /* enum_list: enum_expression  */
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

  case 783: /* enum_list: enum_list commas enum_expression  */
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

  case 784: /* optional_public_or_private_alias: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 785: /* optional_public_or_private_alias: "private"  */
                     { (yyval.b) = false; }
    break;

  case 786: /* optional_public_or_private_alias: "public"  */
                     { (yyval.b) = true; }
    break;

  case 787: /* $@57: %empty  */
                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 788: /* single_alias: optional_public_or_private_alias "name" $@57 '=' type_declaration  */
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

  case 791: /* $@58: %empty  */
                                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 792: /* distinct_alias: optional_public_or_private_alias "name" "name" $@58 '=' type_declaration  */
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

  case 793: /* optional_public_or_private_enum: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 794: /* optional_public_or_private_enum: "private"  */
                     { (yyval.b) = false; }
    break;

  case 795: /* optional_public_or_private_enum: "public"  */
                     { (yyval.b) = true; }
    break;

  case 796: /* enum_name: "name"  */
                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumeration(pubename);
        }
        (yyval.pEnum) = ast_addEmptyEnum(scanner, (yyvsp[0].s), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 797: /* optional_enum_basic_type_declaration: %empty  */
        {
        (yyval.type) = Type::tInt;
    }
    break;

  case 798: /* optional_enum_basic_type_declaration: ':' enum_basic_type_declaration  */
                                              {
        (yyval.type) = (yyvsp[0].type);
    }
    break;

  case 805: /* $@59: %empty  */
                                                                     {
        yyextra->push_nesteds(DAS_EMIT_COMMA);
    }
    break;

  case 806: /* $@60: %empty  */
                                                                                                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 807: /* $@61: %empty  */
                                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 808: /* enum_declaration: optional_annotation_list_with_emit_semis "enum" $@59 optional_public_or_private_enum enum_name optional_enum_basic_type_declaration optional_emit_commas '{' $@60 enum_list optional_commas $@61 '}'  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-8].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-12].faList),tokAt(scanner,(yylsp[-12])),(yyvsp[-9].b),(yyvsp[-8].pEnum),(yyvsp[-3].pEnumList),(yyvsp[-7].type));
    }
    break;

  case 809: /* optional_structure_parent: %empty  */
                                        { (yyval.s) = nullptr; }
    break;

  case 810: /* optional_structure_parent: ':' name_in_namespace  */
                                        { (yyval.s) = (yyvsp[0].s); }
    break;

  case 811: /* optional_sealed: %empty  */
                        { (yyval.b) = false; }
    break;

  case 812: /* optional_sealed: "sealed"  */
                        { (yyval.b) = true; }
    break;

  case 813: /* structure_name: optional_sealed "name" optional_structure_parent  */
                                                                           {
        (yyval.pStructure) = ast_structureName(scanner,(yyvsp[-2].b),(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])),(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 814: /* class_or_struct: "class"  */
                    { (yyval.i) = CorS_Class; }
    break;

  case 815: /* class_or_struct: "struct"  */
                    { (yyval.i) = CorS_Struct; }
    break;

  case 816: /* class_or_struct: "class" "template"  */
                                  { (yyval.i) = CorS_ClassTemplate; }
    break;

  case 817: /* class_or_struct: "struct" "template"  */
                                  { (yyval.i) = CorS_StructTemplate; }
    break;

  case 818: /* optional_public_or_private_structure: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 819: /* optional_public_or_private_structure: "private"  */
                     { (yyval.b) = false; }
    break;

  case 820: /* optional_public_or_private_structure: "public"  */
                     { (yyval.b) = true; }
    break;

  case 821: /* optional_struct_variable_declaration_list: ';'  */
            {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 822: /* optional_struct_variable_declaration_list: '{' struct_variable_declaration_list '}'  */
                                                       {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 823: /* $@62: %empty  */
                                                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 824: /* $@63: %empty  */
                                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructure(tak);
        }
    }
    break;

  case 825: /* $@64: %empty  */
                                             {
        if ( (yyvsp[-1].pStructure) ) {
            (yyvsp[-1].pStructure)->isClass = (yyvsp[-4].i)==CorS_Class || (yyvsp[-4].i)==CorS_ClassTemplate;
            (yyvsp[-1].pStructure)->isTemplate = (yyvsp[-4].i)==CorS_ClassTemplate || (yyvsp[-4].i)==CorS_StructTemplate;
            (yyvsp[-1].pStructure)->privateStructure = !(yyvsp[-3].b);
        }
    }
    break;

  case 826: /* structure_declaration: optional_annotation_list_with_emit_semis $@62 class_or_struct optional_public_or_private_structure $@63 structure_name optional_emit_semis $@64 optional_struct_variable_declaration_list  */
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

  case 827: /* variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 828: /* variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 829: /* variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 830: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name"  */
                                                         {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 831: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                           {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 832: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                               {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 833: /* basic_type_declaration: "bool"  */
                        { (yyval.type) = Type::tBool; }
    break;

  case 834: /* basic_type_declaration: "string"  */
                        { (yyval.type) = Type::tString; }
    break;

  case 835: /* basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 836: /* basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 837: /* basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 838: /* basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 839: /* basic_type_declaration: "int2"  */
                        { (yyval.type) = Type::tInt2; }
    break;

  case 840: /* basic_type_declaration: "int3"  */
                        { (yyval.type) = Type::tInt3; }
    break;

  case 841: /* basic_type_declaration: "int4"  */
                        { (yyval.type) = Type::tInt4; }
    break;

  case 842: /* basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 843: /* basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 844: /* basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 845: /* basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 846: /* basic_type_declaration: "uint2"  */
                        { (yyval.type) = Type::tUInt2; }
    break;

  case 847: /* basic_type_declaration: "uint3"  */
                        { (yyval.type) = Type::tUInt3; }
    break;

  case 848: /* basic_type_declaration: "uint4"  */
                        { (yyval.type) = Type::tUInt4; }
    break;

  case 849: /* basic_type_declaration: "float"  */
                        { (yyval.type) = Type::tFloat; }
    break;

  case 850: /* basic_type_declaration: "float2"  */
                        { (yyval.type) = Type::tFloat2; }
    break;

  case 851: /* basic_type_declaration: "float3"  */
                        { (yyval.type) = Type::tFloat3; }
    break;

  case 852: /* basic_type_declaration: "float4"  */
                        { (yyval.type) = Type::tFloat4; }
    break;

  case 853: /* basic_type_declaration: "float16"  */
                        { (yyval.type) = Type::tFloat16; }
    break;

  case 854: /* basic_type_declaration: "half2"  */
                        { (yyval.type) = Type::tHalf2; }
    break;

  case 855: /* basic_type_declaration: "half3"  */
                        { (yyval.type) = Type::tHalf3; }
    break;

  case 856: /* basic_type_declaration: "half4"  */
                        { (yyval.type) = Type::tHalf4; }
    break;

  case 857: /* basic_type_declaration: "half8"  */
                        { (yyval.type) = Type::tHalf8; }
    break;

  case 858: /* basic_type_declaration: "short2"  */
                        { (yyval.type) = Type::tShort2; }
    break;

  case 859: /* basic_type_declaration: "short3"  */
                        { (yyval.type) = Type::tShort3; }
    break;

  case 860: /* basic_type_declaration: "short4"  */
                        { (yyval.type) = Type::tShort4; }
    break;

  case 861: /* basic_type_declaration: "short8"  */
                        { (yyval.type) = Type::tShort8; }
    break;

  case 862: /* basic_type_declaration: "ushort2"  */
                        { (yyval.type) = Type::tUShort2; }
    break;

  case 863: /* basic_type_declaration: "ushort3"  */
                        { (yyval.type) = Type::tUShort3; }
    break;

  case 864: /* basic_type_declaration: "ushort4"  */
                        { (yyval.type) = Type::tUShort4; }
    break;

  case 865: /* basic_type_declaration: "ushort8"  */
                        { (yyval.type) = Type::tUShort8; }
    break;

  case 866: /* basic_type_declaration: "byte2"  */
                        { (yyval.type) = Type::tByte2; }
    break;

  case 867: /* basic_type_declaration: "byte3"  */
                        { (yyval.type) = Type::tByte3; }
    break;

  case 868: /* basic_type_declaration: "byte4"  */
                        { (yyval.type) = Type::tByte4; }
    break;

  case 869: /* basic_type_declaration: "byte8"  */
                        { (yyval.type) = Type::tByte8; }
    break;

  case 870: /* basic_type_declaration: "byte16"  */
                        { (yyval.type) = Type::tByte16; }
    break;

  case 871: /* basic_type_declaration: "ubyte2"  */
                        { (yyval.type) = Type::tUByte2; }
    break;

  case 872: /* basic_type_declaration: "ubyte3"  */
                        { (yyval.type) = Type::tUByte3; }
    break;

  case 873: /* basic_type_declaration: "ubyte4"  */
                        { (yyval.type) = Type::tUByte4; }
    break;

  case 874: /* basic_type_declaration: "ubyte8"  */
                        { (yyval.type) = Type::tUByte8; }
    break;

  case 875: /* basic_type_declaration: "ubyte16"  */
                        { (yyval.type) = Type::tUByte16; }
    break;

  case 876: /* basic_type_declaration: "vfloat8"  */
                        { (yyval.type) = Type::tVFloat8; }
    break;

  case 877: /* basic_type_declaration: "vfloat16"  */
                        { (yyval.type) = Type::tVFloat16; }
    break;

  case 878: /* basic_type_declaration: "vint8"  */
                        { (yyval.type) = Type::tVInt8; }
    break;

  case 879: /* basic_type_declaration: "vint16"  */
                        { (yyval.type) = Type::tVInt16; }
    break;

  case 880: /* basic_type_declaration: "vuint8"  */
                        { (yyval.type) = Type::tVUInt8; }
    break;

  case 881: /* basic_type_declaration: "vuint16"  */
                        { (yyval.type) = Type::tVUInt16; }
    break;

  case 882: /* basic_type_declaration: "byte32"  */
                         { (yyval.type) = Type::tByte32; }
    break;

  case 883: /* basic_type_declaration: "byte64"  */
                         { (yyval.type) = Type::tByte64; }
    break;

  case 884: /* basic_type_declaration: "ubyte32"  */
                         { (yyval.type) = Type::tUByte32; }
    break;

  case 885: /* basic_type_declaration: "ubyte64"  */
                         { (yyval.type) = Type::tUByte64; }
    break;

  case 886: /* basic_type_declaration: "short16"  */
                         { (yyval.type) = Type::tShort16; }
    break;

  case 887: /* basic_type_declaration: "short32"  */
                         { (yyval.type) = Type::tShort32; }
    break;

  case 888: /* basic_type_declaration: "ushort16"  */
                         { (yyval.type) = Type::tUShort16; }
    break;

  case 889: /* basic_type_declaration: "ushort32"  */
                         { (yyval.type) = Type::tUShort32; }
    break;

  case 890: /* basic_type_declaration: "half16"  */
                         { (yyval.type) = Type::tHalf16; }
    break;

  case 891: /* basic_type_declaration: "half32"  */
                         { (yyval.type) = Type::tHalf32; }
    break;

  case 892: /* basic_type_declaration: "void"  */
                        { (yyval.type) = Type::tVoid; }
    break;

  case 893: /* basic_type_declaration: "range"  */
                        { (yyval.type) = Type::tRange; }
    break;

  case 894: /* basic_type_declaration: "urange"  */
                        { (yyval.type) = Type::tURange; }
    break;

  case 895: /* basic_type_declaration: "range64"  */
                        { (yyval.type) = Type::tRange64; }
    break;

  case 896: /* basic_type_declaration: "urange64"  */
                        { (yyval.type) = Type::tURange64; }
    break;

  case 897: /* basic_type_declaration: "double"  */
                        { (yyval.type) = Type::tDouble; }
    break;

  case 898: /* basic_type_declaration: "bitfield"  */
                        { (yyval.type) = Type::tBitfield; }
    break;

  case 899: /* enum_basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 900: /* enum_basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 901: /* enum_basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 902: /* enum_basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 903: /* enum_basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 904: /* enum_basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 905: /* enum_basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 906: /* enum_basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 907: /* structure_type_declaration: name_in_namespace  */
                                 {
        (yyval.pTypeDecl) = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        if ( !(yyval.pTypeDecl) ) {
            (yyval.pTypeDecl) = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        }
        delete (yyvsp[0].s);
    }
    break;

  case 908: /* auto_type_declaration: "auto"  */
                       {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 909: /* auto_type_declaration: "auto" '(' "name" ')'  */
                                            {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pTypeDecl)->alias = *(yyvsp[-1].s);
        delete (yyvsp[-1].s);
    }
    break;

  case 910: /* auto_type_declaration: "$t" '(' expr ')'  */
                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::alias, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->alias = "``MACRO``TAG``";
        (yyval.pTypeDecl)->isTag = true;
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner, (yylsp[-1]));
        (yyval.pTypeDecl)->firstType->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 911: /* bitfield_bits: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<string>();
        pSL->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 912: /* bitfield_bits: bitfield_bits ';' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 913: /* bitfield_bits: bitfield_bits ',' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 914: /* bitfield_alias_bits: %empty  */
        {
        auto pSL = new vector<tuple<string,Expression *>>();
        (yyval.pNameExprList) = pSL;

    }
    break;

  case 915: /* bitfield_alias_bits: "name"  */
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

  case 916: /* bitfield_alias_bits: "name" '=' expr  */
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

  case 917: /* bitfield_alias_bits: bitfield_alias_bits commas "name"  */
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

  case 918: /* bitfield_alias_bits: bitfield_alias_bits commas "name" '=' expr  */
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

  case 919: /* bitfield_basic_type_declaration: %empty  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 920: /* bitfield_basic_type_declaration: ':' "uint8"  */
                             { (yyval.type) = Type::tBitfield8; }
    break;

  case 921: /* bitfield_basic_type_declaration: ':' "uint16"  */
                             { (yyval.type) = Type::tBitfield16; }
    break;

  case 922: /* bitfield_basic_type_declaration: ':' "uint"  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 923: /* bitfield_basic_type_declaration: ':' "uint64"  */
                             { (yyval.type) = Type::tBitfield64; }
    break;

  case 924: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' '>'  */
                                                                          {
            (yyval.pTypeDecl) = new TypeDecl((yyvsp[-2].type), tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-2]));
    }
    break;

  case 925: /* $@65: %empty  */
                                                                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 926: /* $@66: %empty  */
                                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 927: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' $@65 bitfield_bits '>' $@66  */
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

  case 930: /* table_type_pair: type_declaration  */
                                      {
        (yyval.aTypePair).firstType = (yyvsp[0].pTypeDecl);
        (yyval.aTypePair).secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.aTypePair).secondType->at = (yyval.aTypePair).firstType->at;
    }
    break;

  case 931: /* table_type_pair: type_declaration c_or_s type_declaration  */
                                                                             {
        (yyval.aTypePair).firstType = (yyvsp[-2].pTypeDecl);
        (yyval.aTypePair).secondType = (yyvsp[0].pTypeDecl);
    }
    break;

  case 932: /* dim_list: '[' expr ']'  */
                             {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 933: /* dim_list: '[' ']'  */
                {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, nullptr, tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 934: /* dim_list: dim_list '[' expr ']'  */
                                            {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-3].pTypeDecl), (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 935: /* dim_list: dim_list '[' ']'  */
                              {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-2].pTypeDecl), nullptr, tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 936: /* type_declaration_no_options: type_declaration_no_options_no_dim  */
                                                     {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 937: /* type_declaration_no_options: type_declaration_no_options_no_dim dim_list  */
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

  case 938: /* optional_expr_list_in_braces: %empty  */
            { (yyval.pExpression) = nullptr; }
    break;

  case 939: /* optional_expr_list_in_braces: '(' expr_list optional_comma ')'  */
                                                { (yyval.pExpression) = (yyvsp[-2].pExpression); }
    break;

  case 940: /* type_declaration_no_options_no_dim: basic_type_declaration  */
                                                            { (yyval.pTypeDecl) = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc))); (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0])); }
    break;

  case 941: /* type_declaration_no_options_no_dim: auto_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 942: /* type_declaration_no_options_no_dim: bitfield_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 943: /* type_declaration_no_options_no_dim: structure_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 944: /* $@67: %empty  */
                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 945: /* $@68: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 946: /* type_declaration_no_options_no_dim: "type" '<' $@67 type_declaration '>' $@68  */
                                                                                                                                                          {
        (yyvsp[-2].pTypeDecl)->autoToAlias = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 947: /* type_declaration_no_options_no_dim: "typedecl" '(' expr ')'  */
                                               {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeDecl, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 948: /* type_declaration_no_options_no_dim: name_in_namespace '(' optional_expr_list ')'  */
                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]), (yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[-1].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-3])), *(yyvsp[-3].s)));
        delete (yyvsp[-3].s);
    }
    break;

  case 949: /* type_declaration_no_options_no_dim: '$' name_in_namespace optional_expr_list_in_braces  */
                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-1]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-1])), *(yyvsp[-1].s)));
        delete (yyvsp[-1].s);
    }
    break;

  case 950: /* $@69: %empty  */
                                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 951: /* $@70: %empty  */
                                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 952: /* type_declaration_no_options_no_dim: name_in_namespace '<' $@69 type_declaration_no_options_list '>' $@70 optional_expr_list_in_braces  */
                                                                                                                                                                                                                              {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 953: /* $@71: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 954: /* $@72: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 955: /* type_declaration_no_options_no_dim: '$' name_in_namespace '<' $@71 type_declaration_no_options_list '>' $@72 optional_expr_list_in_braces  */
                                                                                                                                                                                                                                  {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 956: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '[' ']'  */
                                                          {
        (yyvsp[-3].pTypeDecl)->removeDim = true;
        (yyval.pTypeDecl) = (yyvsp[-3].pTypeDecl);
    }
    break;

  case 957: /* type_declaration_no_options_no_dim: type_declaration_no_options "explicit"  */
                                                           {
        (yyvsp[-1].pTypeDecl)->isExplicit = true;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 958: /* type_declaration_no_options_no_dim: type_declaration_no_options "const"  */
                                                        {
        (yyvsp[-1].pTypeDecl)->constant = true;
        (yyvsp[-1].pTypeDecl)->removeConstant = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 959: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' "const"  */
                                                            {
        (yyvsp[-2].pTypeDecl)->constant = false;
        (yyvsp[-2].pTypeDecl)->removeConstant = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 960: /* type_declaration_no_options_no_dim: type_declaration_no_options '&'  */
                                                  {
        (yyvsp[-1].pTypeDecl)->ref = true;
        (yyvsp[-1].pTypeDecl)->removeRef = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 961: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '&'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->ref = false;
        (yyvsp[-2].pTypeDecl)->removeRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 962: /* type_declaration_no_options_no_dim: type_declaration_no_options '#'  */
                                                  {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->temporary = true;
    }
    break;

  case 963: /* type_declaration_no_options_no_dim: type_declaration_no_options "implicit"  */
                                                           {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->implicit = true;
    }
    break;

  case 964: /* type_declaration_no_options_no_dim: type_declaration_no_options '-' '#'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->temporary = false;
        (yyvsp[-2].pTypeDecl)->removeTemporary = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 965: /* type_declaration_no_options_no_dim: type_declaration_no_options "==" "const"  */
                                                               {
        (yyvsp[-2].pTypeDecl)->explicitConst = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 966: /* type_declaration_no_options_no_dim: type_declaration_no_options "==" '&'  */
                                                         {
        (yyvsp[-2].pTypeDecl)->explicitRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 967: /* type_declaration_no_options_no_dim: type_declaration_no_options '?'  */
                                                  {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),1,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 968: /* $@73: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 969: /* $@74: %empty  */
                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 970: /* type_declaration_no_options_no_dim: "smart_ptr" '<' $@73 type_declaration '>' $@74  */
                                                                                                                                                                    {
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->smartPtr = true;
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 971: /* type_declaration_no_options_no_dim: type_declaration_no_options "??"  */
                                                 {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),2,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 972: /* $@75: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 973: /* $@76: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 974: /* type_declaration_no_options_no_dim: "array" '<' $@75 type_declaration '>' $@76  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tArray, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 975: /* $@77: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 976: /* $@78: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 977: /* type_declaration_no_options_no_dim: "table" '<' $@77 table_type_pair '>' $@78  */
                                                                                                                                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].aTypePair).firstType;
        (yyval.pTypeDecl)->secondType = (yyvsp[-2].aTypePair).secondType;
    }
    break;

  case 978: /* $@79: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 979: /* $@80: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 980: /* type_declaration_no_options_no_dim: "iterator" '<' $@79 type_declaration '>' $@80  */
                                                                                                                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::tIterator, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 981: /* type_declaration_no_options_no_dim: "block"  */
                        {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 982: /* $@81: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 983: /* $@82: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 984: /* type_declaration_no_options_no_dim: "block" '<' $@81 type_declaration '>' $@82  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 985: /* $@83: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 986: /* $@84: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 987: /* type_declaration_no_options_no_dim: "block" '<' $@83 optional_function_argument_list optional_function_type '>' $@84  */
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

  case 988: /* type_declaration_no_options_no_dim: "function"  */
                           {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 989: /* $@85: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 990: /* $@86: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 991: /* type_declaration_no_options_no_dim: "function" '<' $@85 type_declaration '>' $@86  */
                                                                                                                                                                     {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 992: /* $@87: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 993: /* $@88: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 994: /* type_declaration_no_options_no_dim: "function" '<' $@87 optional_function_argument_list optional_function_type '>' $@88  */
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

  case 995: /* type_declaration_no_options_no_dim: "lambda"  */
                         {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 996: /* $@89: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 997: /* $@90: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 998: /* type_declaration_no_options_no_dim: "lambda" '<' $@89 type_declaration '>' $@90  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 999: /* $@91: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1000: /* $@92: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1001: /* type_declaration_no_options_no_dim: "lambda" '<' $@91 optional_function_argument_list optional_function_type '>' $@92  */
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

  case 1002: /* $@93: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1003: /* $@94: %empty  */
                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1004: /* type_declaration_no_options_no_dim: "tuple" '<' $@93 tuple_type_list '>' $@94  */
                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 1005: /* $@95: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1006: /* $@96: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 1007: /* type_declaration_no_options_no_dim: "variant" '<' $@95 variant_type_list '>' $@96  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 1008: /* type_declaration: type_declaration_no_options  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 1009: /* type_declaration: type_declaration '|' type_declaration_no_options  */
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

  case 1010: /* type_declaration: type_declaration '|' '#'  */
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

  case 1011: /* $@97: %empty  */
                   {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 1012: /* $@98: %empty  */
                                                                             {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTuple(atvname);
        }
    }
    break;

  case 1013: /* $@99: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTupleEntries(atvname);
        }
    }
    break;

  case 1014: /* $@100: %empty  */
                                                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTupleEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1015: /* tuple_alias_declaration: "tuple" $@97 optional_public_or_private_alias "name" optional_emit_semis $@98 '{' $@99 tuple_alias_type_list optional_semis $@100 '}'  */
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

  case 1016: /* $@101: %empty  */
                     {
        yyextra->push_nesteds(DAS_EMIT_SEMICOLON);
    }
    break;

  case 1017: /* $@102: %empty  */
                                                                             {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariant(atvname);
        }
    }
    break;

  case 1018: /* $@103: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariantEntries(atvname);
        }

    }
    break;

  case 1019: /* $@104: %empty  */
                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-6]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariantEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1020: /* variant_alias_declaration: "variant" $@101 optional_public_or_private_alias "name" optional_emit_semis $@102 '{' $@103 variant_alias_type_list optional_semis $@104 '}'  */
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

  case 1021: /* $@105: %empty  */
                      {
        yyextra->push_nesteds(DAS_EMIT_COMMA);
    }
    break;

  case 1022: /* $@106: %empty  */
                                                                                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfield(atvname);
        }
    }
    break;

  case 1023: /* $@107: %empty  */
          {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfieldEntries(atvname);
        }
    }
    break;

  case 1024: /* $@108: %empty  */
                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-7]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntries(atvname);
        }
        yyextra->pop_nesteds();
    }
    break;

  case 1025: /* bitfield_alias_declaration: "bitfield" $@105 optional_public_or_private_alias "name" bitfield_basic_type_declaration optional_emit_commas $@106 '{' $@107 bitfield_alias_bits optional_commas $@108 '}'  */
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

  case 1026: /* make_decl: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1027: /* make_decl: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1028: /* make_decl: make_table_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1029: /* make_decl: make_table_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1030: /* make_decl: array_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1031: /* make_decl: table_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1032: /* make_decl: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1033: /* make_decl_no_bracket: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1034: /* make_decl_no_bracket: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1035: /* make_decl_no_bracket: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1036: /* make_decl_no_bracket: table_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1037: /* make_decl_no_bracket: make_table_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1038: /* make_struct_fields: "name" copy_or_move expr  */
                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1039: /* make_struct_fields: "name" ":=" expr  */
                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1040: /* make_struct_fields: make_struct_fields ',' "name" copy_or_move expr  */
                                                                           {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 1041: /* make_struct_fields: make_struct_fields ',' "name" ":=" expr  */
                                                                  {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 1042: /* make_struct_fields: "$f" '(' expr ')' copy_or_move expr  */
                                                                   {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1043: /* make_struct_fields: "$f" '(' expr ')' ":=" expr  */
                                                          {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 1044: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' copy_or_move expr  */
                                                                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 1045: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' ":=" expr  */
                                                                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 1046: /* make_variant_dim: %empty  */
       {
        (yyval.pExpression) = ast_makeStructToMakeVariant(nullptr, LineInfo());
    }
    break;

  case 1047: /* make_variant_dim: make_struct_fields  */
                              {
        (yyval.pExpression) = ast_makeStructToMakeVariant((yyvsp[0].pMakeStruct), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 1048: /* make_struct_single: make_struct_fields optional_comma  */
                                               {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1049: /* make_struct_dim_list: '(' make_struct_fields ')'  */
                                        {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1050: /* make_struct_dim_list: make_struct_dim_list ',' '(' make_struct_fields ')'  */
                                                                     {
        ((ExprMakeStruct *) (yyvsp[-4].pExpression))->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-4].pExpression);
    }
    break;

  case 1051: /* make_struct_dim_decl: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 1052: /* make_struct_dim_decl: make_struct_dim_list optional_comma  */
                                                 {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1053: /* optional_make_struct_dim_decl: make_struct_dim_decl  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1054: /* optional_make_struct_dim_decl: %empty  */
        {   (yyval.pExpression) = new ExprMakeStruct(); }
    break;

  case 1055: /* use_initializer: %empty  */
                            { (yyval.b) = true; }
    break;

  case 1056: /* use_initializer: "uninitialized"  */
                            { (yyval.b) = false; }
    break;

  case 1057: /* $@109: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1058: /* $@110: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 1059: /* make_struct_decl: "struct" '<' $@109 type_declaration_no_options '>' $@110 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                          {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1060: /* $@111: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1061: /* $@112: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1062: /* make_struct_decl: "class" '<' $@111 type_declaration_no_options '>' $@112 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                         {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceClass = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1063: /* $@113: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1064: /* $@114: %empty  */
                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 1065: /* make_struct_decl: "variant" '<' $@113 variant_type_list '>' $@114 '(' use_initializer make_variant_dim ')'  */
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

  case 1066: /* $@115: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1067: /* $@116: %empty  */
                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1068: /* make_struct_decl: "variant" "type" '<' $@115 type_declaration_no_options '>' $@116 '(' use_initializer make_variant_dim ')'  */
                                                                                                                                                                                                                                        {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yyloc));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceVariant = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1069: /* $@117: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1070: /* $@118: %empty  */
                                                                                                                                        { yyextra->das_arrow_depth --; }
    break;

  case 1071: /* make_struct_decl: "default" '<' $@117 type_declaration_no_options '>' $@118 use_initializer  */
                                                                                                                                                                                               {
        auto msd = new ExprMakeStruct(tokAt(scanner,(yyloc)));
        msd->makeType = (yyvsp[-3].pTypeDecl);
        msd->useInitializer = (yyvsp[0].b);
        msd->alwaysUseInitializer = true;
        (yyval.pExpression) = msd;
    }
    break;

  case 1072: /* make_tuple_call: "tuple" '(' expr_list optional_comma ')'  */
                                                                    {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yyloc)));
        mkt->values = sequenceToList((yyvsp[-2].pExpression));
        mkt->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = mkt;
    }
    break;

  case 1073: /* $@119: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1074: /* $@120: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1075: /* make_tuple_call: "tuple" '<' $@119 tuple_type_list '>' $@120 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1076: /* make_dim_decl: '[' optional_expr_list ']'  */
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

  case 1077: /* $@121: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1078: /* $@122: %empty  */
                                                                                                                                                 { yyextra->das_arrow_depth --; }
    break;

  case 1079: /* make_dim_decl: "array" "struct" '<' $@121 type_declaration_no_options '>' $@122 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1080: /* $@123: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1081: /* $@124: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1082: /* make_dim_decl: "array" "tuple" '<' $@123 tuple_type_list '>' $@124 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1083: /* $@125: %empty  */
                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1084: /* $@126: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 1085: /* make_dim_decl: "array" "variant" '<' $@125 variant_type_list '>' $@126 '(' make_variant_dim ')'  */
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

  case 1086: /* make_dim_decl: "array" '(' expr_list optional_comma ')'  */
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

  case 1087: /* $@127: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1088: /* $@128: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1089: /* make_dim_decl: "array" '<' $@127 type_declaration_no_options '>' $@128 '(' optional_expr_list ')'  */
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

  case 1090: /* make_dim_decl: "fixed_array" '(' expr_list optional_comma ')'  */
                                                                         {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1091: /* $@129: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1092: /* $@130: %empty  */
                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1093: /* make_dim_decl: "fixed_array" '<' $@129 type_declaration_no_options '>' $@130 '(' expr_list optional_comma ')'  */
                                                                                                                                                                                                                        {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = (yyvsp[-6].pTypeDecl);
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1094: /* expr_map_tuple_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1095: /* expr_map_tuple_list: expr_map_tuple_list ',' expr  */
                                                      {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yyloc)),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 1096: /* push_table_nesting: %empty  */
                    {
        yyextra->das_nested_parentheses ++;
    }
    break;

  case 1097: /* make_table_decl: '{' push_table_nesting optional_emit_semis optional_expr_map_tuple_list '}'  */
                                                                                                     {
        yyextra->das_nested_parentheses --;
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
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

  case 1098: /* make_table_call: "table" '(' expr_map_tuple_list optional_comma ')'  */
                                                                             {
        auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yyloc)),"to_table_move");
        ttm->arguments.push_back(mka);
        (yyval.pExpression) = ttm;
    }
    break;

  case 1099: /* make_table_call: "table" '<' type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                 {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = (yyvsp[-4].pTypeDecl);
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

  case 1100: /* make_table_call: "table" '<' type_declaration_no_options c_or_s type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
                                                                                                                                                             {
        if ( (yyvsp[-1].pExpression) ) {
            auto mka = new ExprMakeArray(tokAt(scanner,(yyloc)));
            mka->values = sequenceToList((yyvsp[-1].pExpression));
            mka->makeType = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
            mka->makeType->argTypes.push_back((yyvsp[-6].pTypeDecl));
            mka->makeType->argTypes.push_back((yyvsp[-4].pTypeDecl));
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

  case 1101: /* comprehension_element: expr  */
                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1102: /* comprehension_element: "<-" expr  */
                                { (yyval.pExpression) = ast_makeMoveArgument(scanner, (yyvsp[0].pExpression), tokAt(scanner,(yyloc))); }
    break;

  case 1103: /* array_comprehension_where: %empty  */
                                    { (yyval.pExpression) = nullptr; }
    break;

  case 1104: /* array_comprehension_where: ';' "where" expr  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1105: /* optional_comma: %empty  */
                { (yyval.b) = false; }
    break;

  case 1106: /* optional_comma: ','  */
                { (yyval.b) = true; }
    break;

  case 1107: /* table_comprehension: '[' "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' comprehension_element array_comprehension_where ']'  */
                                                                                                                                                                                    {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yyloc)),tokRangeAt(scanner,(yylsp[-9]),(yylsp[-4])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,false);
    }
    break;

  case 1108: /* table_comprehension: '[' "iterator" "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' expr array_comprehension_where ']'  */
                                                                                                                                                                                {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yyloc)),tokRangeAt(scanner,(yylsp[-9]),(yylsp[-4])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),true,false);
    }
    break;

  case 1109: /* array_comprehension: '{' push_table_nesting optional_emit_semis "for" '(' for_variable_name_with_pos_list "in" expr_list ')' ';' comprehension_element array_comprehension_where '}'  */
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




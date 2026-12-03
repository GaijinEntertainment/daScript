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
  YYSYMBOL_DAS_TTUPLE = 131,               /* "tuple"  */
  YYSYMBOL_DAS_TVARIANT = 132,             /* "variant"  */
  YYSYMBOL_DAS_GENERATOR = 133,            /* "generator"  */
  YYSYMBOL_DAS_YIELD = 134,                /* "yield"  */
  YYSYMBOL_DAS_SEALED = 135,               /* "sealed"  */
  YYSYMBOL_DAS_TEMPLATE = 136,             /* "template"  */
  YYSYMBOL_ADDEQU = 137,                   /* "+="  */
  YYSYMBOL_SUBEQU = 138,                   /* "-="  */
  YYSYMBOL_DIVEQU = 139,                   /* "/="  */
  YYSYMBOL_MULEQU = 140,                   /* "*="  */
  YYSYMBOL_MODEQU = 141,                   /* "%="  */
  YYSYMBOL_ANDEQU = 142,                   /* "&="  */
  YYSYMBOL_OREQU = 143,                    /* "|="  */
  YYSYMBOL_XOREQU = 144,                   /* "^="  */
  YYSYMBOL_SHL = 145,                      /* "<<"  */
  YYSYMBOL_SHR = 146,                      /* ">>"  */
  YYSYMBOL_ADDADD = 147,                   /* "++"  */
  YYSYMBOL_SUBSUB = 148,                   /* "--"  */
  YYSYMBOL_LEEQU = 149,                    /* "<="  */
  YYSYMBOL_SHLEQU = 150,                   /* "<<="  */
  YYSYMBOL_SHREQU = 151,                   /* ">>="  */
  YYSYMBOL_GREQU = 152,                    /* ">="  */
  YYSYMBOL_EQUEQU = 153,                   /* "=="  */
  YYSYMBOL_NOTEQU = 154,                   /* "!="  */
  YYSYMBOL_RARROW = 155,                   /* "->"  */
  YYSYMBOL_LARROW = 156,                   /* "<-"  */
  YYSYMBOL_QQ = 157,                       /* "??"  */
  YYSYMBOL_QDOT = 158,                     /* "?."  */
  YYSYMBOL_QBRA = 159,                     /* "?["  */
  YYSYMBOL_LPIPE = 160,                    /* "<|"  */
  YYSYMBOL_LBPIPE = 161,                   /* " <|"  */
  YYSYMBOL_LLPIPE = 162,                   /* "$ <|"  */
  YYSYMBOL_LAPIPE = 163,                   /* "@ <|"  */
  YYSYMBOL_LFPIPE = 164,                   /* "@@ <|"  */
  YYSYMBOL_RPIPE = 165,                    /* "|>"  */
  YYSYMBOL_CLONEEQU = 166,                 /* ":="  */
  YYSYMBOL_ROTL = 167,                     /* "<<<"  */
  YYSYMBOL_ROTR = 168,                     /* ">>>"  */
  YYSYMBOL_ROTLEQU = 169,                  /* "<<<="  */
  YYSYMBOL_ROTREQU = 170,                  /* ">>>="  */
  YYSYMBOL_MAPTO = 171,                    /* "=>"  */
  YYSYMBOL_COLCOL = 172,                   /* "::"  */
  YYSYMBOL_ANDAND = 173,                   /* "&&"  */
  YYSYMBOL_OROR = 174,                     /* "||"  */
  YYSYMBOL_XORXOR = 175,                   /* "^^"  */
  YYSYMBOL_ANDANDEQU = 176,                /* "&&="  */
  YYSYMBOL_OROREQU = 177,                  /* "||="  */
  YYSYMBOL_XORXOREQU = 178,                /* "^^="  */
  YYSYMBOL_DOTDOT = 179,                   /* ".."  */
  YYSYMBOL_MTAG_E = 180,                   /* "$$"  */
  YYSYMBOL_MTAG_I = 181,                   /* "$i"  */
  YYSYMBOL_MTAG_V = 182,                   /* "$v"  */
  YYSYMBOL_MTAG_B = 183,                   /* "$b"  */
  YYSYMBOL_MTAG_A = 184,                   /* "$a"  */
  YYSYMBOL_MTAG_T = 185,                   /* "$t"  */
  YYSYMBOL_MTAG_C = 186,                   /* "$c"  */
  YYSYMBOL_MTAG_F = 187,                   /* "$f"  */
  YYSYMBOL_MTAG_DOTDOTDOT = 188,           /* "..."  */
  YYSYMBOL_BRABRAB = 189,                  /* "[["  */
  YYSYMBOL_BRACBRB = 190,                  /* "[{"  */
  YYSYMBOL_CBRCBRB = 191,                  /* "{{"  */
  YYSYMBOL_OPEN_BRACE = 192,               /* "new scope"  */
  YYSYMBOL_CLOSE_BRACE = 193,              /* "close scope"  */
  YYSYMBOL_SEMICOLON = 194,                /* "end of line"  */
  YYSYMBOL_INTEGER = 195,                  /* "integer constant"  */
  YYSYMBOL_LONG_INTEGER = 196,             /* "long integer constant"  */
  YYSYMBOL_LONG_INTEGER_MIN = 197,         /* "int64 minimum magnitude (requires minus)"  */
  YYSYMBOL_UNSIGNED_INTEGER = 198,         /* "unsigned integer constant"  */
  YYSYMBOL_UNSIGNED_LONG_INTEGER = 199,    /* "unsigned long integer constant"  */
  YYSYMBOL_UNSIGNED_INT8 = 200,            /* "unsigned int8 constant"  */
  YYSYMBOL_DAS_FLOAT = 201,                /* "floating point constant"  */
  YYSYMBOL_DAS_FLOAT16_CONST = 202,        /* "float16 constant"  */
  YYSYMBOL_DOUBLE = 203,                   /* "double constant"  */
  YYSYMBOL_NAME = 204,                     /* "name"  */
  YYSYMBOL_KEYWORD = 205,                  /* "keyword"  */
  YYSYMBOL_TYPE_FUNCTION = 206,            /* "type function"  */
  YYSYMBOL_BEGIN_STRING = 207,             /* "start of the string"  */
  YYSYMBOL_STRING_CHARACTER = 208,         /* STRING_CHARACTER  */
  YYSYMBOL_STRING_CHARACTER_ESC = 209,     /* STRING_CHARACTER_ESC  */
  YYSYMBOL_END_STRING = 210,               /* "end of the string"  */
  YYSYMBOL_BEGIN_STRING_EXPR = 211,        /* "{"  */
  YYSYMBOL_END_STRING_EXPR = 212,          /* "}"  */
  YYSYMBOL_END_OF_READ = 213,              /* "end of failed eader macro"  */
  YYSYMBOL_214_begin_of_code_block_ = 214, /* "begin of code block"  */
  YYSYMBOL_215_end_of_code_block_ = 215,   /* "end of code block"  */
  YYSYMBOL_216_end_of_expression_ = 216,   /* "end of expression"  */
  YYSYMBOL_SEMICOLON_CUR_CUR = 217,        /* ";}}"  */
  YYSYMBOL_SEMICOLON_CUR_SQR = 218,        /* ";}]"  */
  YYSYMBOL_SEMICOLON_SQR_SQR = 219,        /* ";]]"  */
  YYSYMBOL_COMMA_SQR_SQR = 220,            /* ",]]"  */
  YYSYMBOL_COMMA_CUR_SQR = 221,            /* ",}]"  */
  YYSYMBOL_222_ = 222,                     /* ','  */
  YYSYMBOL_223_ = 223,                     /* '='  */
  YYSYMBOL_224_ = 224,                     /* '?'  */
  YYSYMBOL_225_ = 225,                     /* ':'  */
  YYSYMBOL_226_ = 226,                     /* '|'  */
  YYSYMBOL_227_ = 227,                     /* '^'  */
  YYSYMBOL_228_ = 228,                     /* '&'  */
  YYSYMBOL_229_ = 229,                     /* '<'  */
  YYSYMBOL_230_ = 230,                     /* '>'  */
  YYSYMBOL_231_ = 231,                     /* '-'  */
  YYSYMBOL_232_ = 232,                     /* '+'  */
  YYSYMBOL_233_ = 233,                     /* '*'  */
  YYSYMBOL_234_ = 234,                     /* '/'  */
  YYSYMBOL_235_ = 235,                     /* '%'  */
  YYSYMBOL_UNARY_MINUS = 236,              /* UNARY_MINUS  */
  YYSYMBOL_UNARY_PLUS = 237,               /* UNARY_PLUS  */
  YYSYMBOL_238_ = 238,                     /* '~'  */
  YYSYMBOL_239_ = 239,                     /* '!'  */
  YYSYMBOL_PRE_INC = 240,                  /* PRE_INC  */
  YYSYMBOL_PRE_DEC = 241,                  /* PRE_DEC  */
  YYSYMBOL_POST_INC = 242,                 /* POST_INC  */
  YYSYMBOL_POST_DEC = 243,                 /* POST_DEC  */
  YYSYMBOL_DEREF = 244,                    /* DEREF  */
  YYSYMBOL_245_ = 245,                     /* '.'  */
  YYSYMBOL_246_ = 246,                     /* '['  */
  YYSYMBOL_247_ = 247,                     /* ']'  */
  YYSYMBOL_248_ = 248,                     /* '('  */
  YYSYMBOL_249_ = 249,                     /* ')'  */
  YYSYMBOL_250_ = 250,                     /* '$'  */
  YYSYMBOL_251_ = 251,                     /* '@'  */
  YYSYMBOL_252_ = 252,                     /* '#'  */
  YYSYMBOL_YYACCEPT = 253,                 /* $accept  */
  YYSYMBOL_program = 254,                  /* program  */
  YYSYMBOL_top_level_reader_macro = 255,   /* top_level_reader_macro  */
  YYSYMBOL_optional_public_or_private_module = 256, /* optional_public_or_private_module  */
  YYSYMBOL_module_name = 257,              /* module_name  */
  YYSYMBOL_optional_not_required = 258,    /* optional_not_required  */
  YYSYMBOL_module_declaration = 259,       /* module_declaration  */
  YYSYMBOL_character_sequence = 260,       /* character_sequence  */
  YYSYMBOL_string_constant = 261,          /* string_constant  */
  YYSYMBOL_format_string = 262,            /* format_string  */
  YYSYMBOL_optional_format_string = 263,   /* optional_format_string  */
  YYSYMBOL_264_1 = 264,                    /* $@1  */
  YYSYMBOL_string_builder_body = 265,      /* string_builder_body  */
  YYSYMBOL_string_builder = 266,           /* string_builder  */
  YYSYMBOL_reader_character_sequence = 267, /* reader_character_sequence  */
  YYSYMBOL_expr_reader = 268,              /* expr_reader  */
  YYSYMBOL_269_2 = 269,                    /* $@2  */
  YYSYMBOL_options_declaration = 270,      /* options_declaration  */
  YYSYMBOL_require_declaration = 271,      /* require_declaration  */
  YYSYMBOL_keyword_or_name = 272,          /* keyword_or_name  */
  YYSYMBOL_require_module_name = 273,      /* require_module_name  */
  YYSYMBOL_require_module = 274,           /* require_module  */
  YYSYMBOL_is_public_module = 275,         /* is_public_module  */
  YYSYMBOL_expect_declaration = 276,       /* expect_declaration  */
  YYSYMBOL_expect_list = 277,              /* expect_list  */
  YYSYMBOL_expect_error = 278,             /* expect_error  */
  YYSYMBOL_expression_label = 279,         /* expression_label  */
  YYSYMBOL_expression_goto = 280,          /* expression_goto  */
  YYSYMBOL_elif_or_static_elif = 281,      /* elif_or_static_elif  */
  YYSYMBOL_expression_else = 282,          /* expression_else  */
  YYSYMBOL_semicolon = 283,                /* semicolon  */
  YYSYMBOL_if_or_static_if = 284,          /* if_or_static_if  */
  YYSYMBOL_expression_else_one_liner = 285, /* expression_else_one_liner  */
  YYSYMBOL_286_3 = 286,                    /* $@3  */
  YYSYMBOL_expression_if_one_liner = 287,  /* expression_if_one_liner  */
  YYSYMBOL_expression_if_then_else = 288,  /* expression_if_then_else  */
  YYSYMBOL_289_4 = 289,                    /* $@4  */
  YYSYMBOL_expression_for_loop = 290,      /* expression_for_loop  */
  YYSYMBOL_291_5 = 291,                    /* $@5  */
  YYSYMBOL_expression_unsafe = 292,        /* expression_unsafe  */
  YYSYMBOL_expression_while_loop = 293,    /* expression_while_loop  */
  YYSYMBOL_expression_with = 294,          /* expression_with  */
  YYSYMBOL_expression_with_alias = 295,    /* expression_with_alias  */
  YYSYMBOL_296_6 = 296,                    /* $@6  */
  YYSYMBOL_297_7 = 297,                    /* $@7  */
  YYSYMBOL_annotation_argument_value = 298, /* annotation_argument_value  */
  YYSYMBOL_annotation_argument_value_list = 299, /* annotation_argument_value_list  */
  YYSYMBOL_annotation_argument_name = 300, /* annotation_argument_name  */
  YYSYMBOL_annotation_argument = 301,      /* annotation_argument  */
  YYSYMBOL_annotation_argument_list = 302, /* annotation_argument_list  */
  YYSYMBOL_metadata_argument_list = 303,   /* metadata_argument_list  */
  YYSYMBOL_annotation_declaration_name = 304, /* annotation_declaration_name  */
  YYSYMBOL_annotation_declaration_basic = 305, /* annotation_declaration_basic  */
  YYSYMBOL_annotation_declaration = 306,   /* annotation_declaration  */
  YYSYMBOL_annotation_list = 307,          /* annotation_list  */
  YYSYMBOL_optional_annotation_list = 308, /* optional_annotation_list  */
  YYSYMBOL_optional_function_argument_list = 309, /* optional_function_argument_list  */
  YYSYMBOL_optional_function_type = 310,   /* optional_function_type  */
  YYSYMBOL_function_name = 311,            /* function_name  */
  YYSYMBOL_optional_template = 312,        /* optional_template  */
  YYSYMBOL_global_function_declaration = 313, /* global_function_declaration  */
  YYSYMBOL_optional_public_or_private_function = 314, /* optional_public_or_private_function  */
  YYSYMBOL_function_declaration_header = 315, /* function_declaration_header  */
  YYSYMBOL_function_declaration = 316,     /* function_declaration  */
  YYSYMBOL_317_8 = 317,                    /* $@8  */
  YYSYMBOL_open_block = 318,               /* open_block  */
  YYSYMBOL_close_block = 319,              /* close_block  */
  YYSYMBOL_expression_block = 320,         /* expression_block  */
  YYSYMBOL_expr_call_pipe = 321,           /* expr_call_pipe  */
  YYSYMBOL_expression_any = 322,           /* expression_any  */
  YYSYMBOL_expressions = 323,              /* expressions  */
  YYSYMBOL_expr_keyword = 324,             /* expr_keyword  */
  YYSYMBOL_optional_expr_list = 325,       /* optional_expr_list  */
  YYSYMBOL_optional_expr_list_in_braces = 326, /* optional_expr_list_in_braces  */
  YYSYMBOL_optional_expr_map_tuple_list = 327, /* optional_expr_map_tuple_list  */
  YYSYMBOL_type_declaration_no_options_list = 328, /* type_declaration_no_options_list  */
  YYSYMBOL_expression_keyword = 329,       /* expression_keyword  */
  YYSYMBOL_330_9 = 330,                    /* $@9  */
  YYSYMBOL_331_10 = 331,                   /* $@10  */
  YYSYMBOL_332_11 = 332,                   /* $@11  */
  YYSYMBOL_333_12 = 333,                   /* $@12  */
  YYSYMBOL_expr_pipe = 334,                /* expr_pipe  */
  YYSYMBOL_name_in_namespace = 335,        /* name_in_namespace  */
  YYSYMBOL_expression_delete = 336,        /* expression_delete  */
  YYSYMBOL_new_type_declaration = 337,     /* new_type_declaration  */
  YYSYMBOL_338_13 = 338,                   /* $@13  */
  YYSYMBOL_339_14 = 339,                   /* $@14  */
  YYSYMBOL_expr_new = 340,                 /* expr_new  */
  YYSYMBOL_expression_break = 341,         /* expression_break  */
  YYSYMBOL_expression_continue = 342,      /* expression_continue  */
  YYSYMBOL_expression_return_no_pipe = 343, /* expression_return_no_pipe  */
  YYSYMBOL_expression_return = 344,        /* expression_return  */
  YYSYMBOL_expression_yield_no_pipe = 345, /* expression_yield_no_pipe  */
  YYSYMBOL_expression_yield = 346,         /* expression_yield  */
  YYSYMBOL_expression_try_catch = 347,     /* expression_try_catch  */
  YYSYMBOL_kwd_let_var_or_nothing = 348,   /* kwd_let_var_or_nothing  */
  YYSYMBOL_kwd_let = 349,                  /* kwd_let  */
  YYSYMBOL_optional_in_scope = 350,        /* optional_in_scope  */
  YYSYMBOL_tuple_expansion = 351,          /* tuple_expansion  */
  YYSYMBOL_tuple_expansion_variable_declaration = 352, /* tuple_expansion_variable_declaration  */
  YYSYMBOL_expression_let = 353,           /* expression_let  */
  YYSYMBOL_expr_cast = 354,                /* expr_cast  */
  YYSYMBOL_355_15 = 355,                   /* $@15  */
  YYSYMBOL_356_16 = 356,                   /* $@16  */
  YYSYMBOL_357_17 = 357,                   /* $@17  */
  YYSYMBOL_358_18 = 358,                   /* $@18  */
  YYSYMBOL_359_19 = 359,                   /* $@19  */
  YYSYMBOL_360_20 = 360,                   /* $@20  */
  YYSYMBOL_expr_type_decl = 361,           /* expr_type_decl  */
  YYSYMBOL_362_21 = 362,                   /* $@21  */
  YYSYMBOL_363_22 = 363,                   /* $@22  */
  YYSYMBOL_expr_type_info = 364,           /* expr_type_info  */
  YYSYMBOL_expr_list = 365,                /* expr_list  */
  YYSYMBOL_block_or_simple_block = 366,    /* block_or_simple_block  */
  YYSYMBOL_block_or_lambda = 367,          /* block_or_lambda  */
  YYSYMBOL_capture_entry = 368,            /* capture_entry  */
  YYSYMBOL_capture_list = 369,             /* capture_list  */
  YYSYMBOL_optional_capture_list = 370,    /* optional_capture_list  */
  YYSYMBOL_expr_block = 371,               /* expr_block  */
  YYSYMBOL_expr_full_block = 372,          /* expr_full_block  */
  YYSYMBOL_expr_full_block_assumed_piped = 373, /* expr_full_block_assumed_piped  */
  YYSYMBOL_374_23 = 374,                   /* $@23  */
  YYSYMBOL_expr_numeric_const = 375,       /* expr_numeric_const  */
  YYSYMBOL_expr_assign = 376,              /* expr_assign  */
  YYSYMBOL_expr_assign_pipe_right = 377,   /* expr_assign_pipe_right  */
  YYSYMBOL_expr_assign_pipe = 378,         /* expr_assign_pipe  */
  YYSYMBOL_expr_named_call = 379,          /* expr_named_call  */
  YYSYMBOL_expr_method_call = 380,         /* expr_method_call  */
  YYSYMBOL_func_addr_name = 381,           /* func_addr_name  */
  YYSYMBOL_func_addr_expr = 382,           /* func_addr_expr  */
  YYSYMBOL_383_24 = 383,                   /* $@24  */
  YYSYMBOL_384_25 = 384,                   /* $@25  */
  YYSYMBOL_385_26 = 385,                   /* $@26  */
  YYSYMBOL_386_27 = 386,                   /* $@27  */
  YYSYMBOL_expr_field = 387,               /* expr_field  */
  YYSYMBOL_388_28 = 388,                   /* $@28  */
  YYSYMBOL_389_29 = 389,                   /* $@29  */
  YYSYMBOL_expr_call = 390,                /* expr_call  */
  YYSYMBOL_expr = 391,                     /* expr  */
  YYSYMBOL_392_30 = 392,                   /* $@30  */
  YYSYMBOL_393_31 = 393,                   /* $@31  */
  YYSYMBOL_394_32 = 394,                   /* $@32  */
  YYSYMBOL_395_33 = 395,                   /* $@33  */
  YYSYMBOL_396_34 = 396,                   /* $@34  */
  YYSYMBOL_397_35 = 397,                   /* $@35  */
  YYSYMBOL_expr_mtag = 398,                /* expr_mtag  */
  YYSYMBOL_optional_field_annotation = 399, /* optional_field_annotation  */
  YYSYMBOL_optional_override = 400,        /* optional_override  */
  YYSYMBOL_optional_constant = 401,        /* optional_constant  */
  YYSYMBOL_optional_public_or_private_member_variable = 402, /* optional_public_or_private_member_variable  */
  YYSYMBOL_optional_static_member_variable = 403, /* optional_static_member_variable  */
  YYSYMBOL_structure_variable_declaration = 404, /* structure_variable_declaration  */
  YYSYMBOL_struct_variable_declaration_list = 405, /* struct_variable_declaration_list  */
  YYSYMBOL_406_36 = 406,                   /* $@36  */
  YYSYMBOL_407_37 = 407,                   /* $@37  */
  YYSYMBOL_408_38 = 408,                   /* $@38  */
  YYSYMBOL_409_39 = 409,                   /* $@39  */
  YYSYMBOL_function_argument_declaration_no_type = 410, /* function_argument_declaration_no_type  */
  YYSYMBOL_function_argument_declaration_type = 411, /* function_argument_declaration_type  */
  YYSYMBOL_function_argument_list = 412,   /* function_argument_list  */
  YYSYMBOL_tuple_type = 413,               /* tuple_type  */
  YYSYMBOL_tuple_type_list = 414,          /* tuple_type_list  */
  YYSYMBOL_tuple_alias_type_list = 415,    /* tuple_alias_type_list  */
  YYSYMBOL_variant_type = 416,             /* variant_type  */
  YYSYMBOL_variant_type_list = 417,        /* variant_type_list  */
  YYSYMBOL_variant_alias_type_list = 418,  /* variant_alias_type_list  */
  YYSYMBOL_copy_or_move = 419,             /* copy_or_move  */
  YYSYMBOL_variable_declaration_no_type = 420, /* variable_declaration_no_type  */
  YYSYMBOL_variable_declaration_type = 421, /* variable_declaration_type  */
  YYSYMBOL_variable_declaration = 422,     /* variable_declaration  */
  YYSYMBOL_copy_or_move_or_clone = 423,    /* copy_or_move_or_clone  */
  YYSYMBOL_optional_ref = 424,             /* optional_ref  */
  YYSYMBOL_let_variable_name_with_pos_list = 425, /* let_variable_name_with_pos_list  */
  YYSYMBOL_let_variable_declaration = 426, /* let_variable_declaration  */
  YYSYMBOL_global_variable_declaration_list = 427, /* global_variable_declaration_list  */
  YYSYMBOL_428_40 = 428,                   /* $@40  */
  YYSYMBOL_optional_shared = 429,          /* optional_shared  */
  YYSYMBOL_optional_public_or_private_variable = 430, /* optional_public_or_private_variable  */
  YYSYMBOL_global_let = 431,               /* global_let  */
  YYSYMBOL_432_41 = 432,                   /* $@41  */
  YYSYMBOL_enum_list = 433,                /* enum_list  */
  YYSYMBOL_optional_public_or_private_alias = 434, /* optional_public_or_private_alias  */
  YYSYMBOL_single_alias = 435,             /* single_alias  */
  YYSYMBOL_436_42 = 436,                   /* $@42  */
  YYSYMBOL_alias_list = 437,               /* alias_list  */
  YYSYMBOL_alias_declaration = 438,        /* alias_declaration  */
  YYSYMBOL_439_43 = 439,                   /* $@43  */
  YYSYMBOL_optional_public_or_private_enum = 440, /* optional_public_or_private_enum  */
  YYSYMBOL_enum_name = 441,                /* enum_name  */
  YYSYMBOL_enum_declaration = 442,         /* enum_declaration  */
  YYSYMBOL_443_44 = 443,                   /* $@44  */
  YYSYMBOL_444_45 = 444,                   /* $@45  */
  YYSYMBOL_445_46 = 445,                   /* $@46  */
  YYSYMBOL_446_47 = 446,                   /* $@47  */
  YYSYMBOL_optional_structure_parent = 447, /* optional_structure_parent  */
  YYSYMBOL_optional_sealed = 448,          /* optional_sealed  */
  YYSYMBOL_structure_name = 449,           /* structure_name  */
  YYSYMBOL_class_or_struct = 450,          /* class_or_struct  */
  YYSYMBOL_optional_public_or_private_structure = 451, /* optional_public_or_private_structure  */
  YYSYMBOL_optional_struct_variable_declaration_list = 452, /* optional_struct_variable_declaration_list  */
  YYSYMBOL_structure_declaration = 453,    /* structure_declaration  */
  YYSYMBOL_454_48 = 454,                   /* $@48  */
  YYSYMBOL_455_49 = 455,                   /* $@49  */
  YYSYMBOL_variable_name_with_pos_list = 456, /* variable_name_with_pos_list  */
  YYSYMBOL_basic_type_declaration = 457,   /* basic_type_declaration  */
  YYSYMBOL_enum_basic_type_declaration = 458, /* enum_basic_type_declaration  */
  YYSYMBOL_structure_type_declaration = 459, /* structure_type_declaration  */
  YYSYMBOL_auto_type_declaration = 460,    /* auto_type_declaration  */
  YYSYMBOL_bitfield_bits = 461,            /* bitfield_bits  */
  YYSYMBOL_bitfield_alias_bits = 462,      /* bitfield_alias_bits  */
  YYSYMBOL_bitfield_basic_type_declaration = 463, /* bitfield_basic_type_declaration  */
  YYSYMBOL_bitfield_type_declaration = 464, /* bitfield_type_declaration  */
  YYSYMBOL_465_50 = 465,                   /* $@50  */
  YYSYMBOL_466_51 = 466,                   /* $@51  */
  YYSYMBOL_c_or_s = 467,                   /* c_or_s  */
  YYSYMBOL_table_type_pair = 468,          /* table_type_pair  */
  YYSYMBOL_dim_list = 469,                 /* dim_list  */
  YYSYMBOL_type_declaration_no_options = 470, /* type_declaration_no_options  */
  YYSYMBOL_471_52 = 471,                   /* $@52  */
  YYSYMBOL_472_53 = 472,                   /* $@53  */
  YYSYMBOL_473_54 = 473,                   /* $@54  */
  YYSYMBOL_474_55 = 474,                   /* $@55  */
  YYSYMBOL_475_56 = 475,                   /* $@56  */
  YYSYMBOL_476_57 = 476,                   /* $@57  */
  YYSYMBOL_477_58 = 477,                   /* $@58  */
  YYSYMBOL_478_59 = 478,                   /* $@59  */
  YYSYMBOL_479_60 = 479,                   /* $@60  */
  YYSYMBOL_480_61 = 480,                   /* $@61  */
  YYSYMBOL_481_62 = 481,                   /* $@62  */
  YYSYMBOL_482_63 = 482,                   /* $@63  */
  YYSYMBOL_483_64 = 483,                   /* $@64  */
  YYSYMBOL_484_65 = 484,                   /* $@65  */
  YYSYMBOL_485_66 = 485,                   /* $@66  */
  YYSYMBOL_486_67 = 486,                   /* $@67  */
  YYSYMBOL_487_68 = 487,                   /* $@68  */
  YYSYMBOL_488_69 = 488,                   /* $@69  */
  YYSYMBOL_489_70 = 489,                   /* $@70  */
  YYSYMBOL_490_71 = 490,                   /* $@71  */
  YYSYMBOL_491_72 = 491,                   /* $@72  */
  YYSYMBOL_492_73 = 492,                   /* $@73  */
  YYSYMBOL_493_74 = 493,                   /* $@74  */
  YYSYMBOL_494_75 = 494,                   /* $@75  */
  YYSYMBOL_495_76 = 495,                   /* $@76  */
  YYSYMBOL_496_77 = 496,                   /* $@77  */
  YYSYMBOL_497_78 = 497,                   /* $@78  */
  YYSYMBOL_498_79 = 498,                   /* $@79  */
  YYSYMBOL_type_declaration = 499,         /* type_declaration  */
  YYSYMBOL_tuple_alias_declaration = 500,  /* tuple_alias_declaration  */
  YYSYMBOL_501_80 = 501,                   /* $@80  */
  YYSYMBOL_502_81 = 502,                   /* $@81  */
  YYSYMBOL_503_82 = 503,                   /* $@82  */
  YYSYMBOL_504_83 = 504,                   /* $@83  */
  YYSYMBOL_variant_alias_declaration = 505, /* variant_alias_declaration  */
  YYSYMBOL_506_84 = 506,                   /* $@84  */
  YYSYMBOL_507_85 = 507,                   /* $@85  */
  YYSYMBOL_508_86 = 508,                   /* $@86  */
  YYSYMBOL_509_87 = 509,                   /* $@87  */
  YYSYMBOL_bitfield_alias_declaration = 510, /* bitfield_alias_declaration  */
  YYSYMBOL_511_88 = 511,                   /* $@88  */
  YYSYMBOL_512_89 = 512,                   /* $@89  */
  YYSYMBOL_513_90 = 513,                   /* $@90  */
  YYSYMBOL_514_91 = 514,                   /* $@91  */
  YYSYMBOL_make_decl = 515,                /* make_decl  */
  YYSYMBOL_make_struct_fields = 516,       /* make_struct_fields  */
  YYSYMBOL_make_variant_dim = 517,         /* make_variant_dim  */
  YYSYMBOL_make_struct_single = 518,       /* make_struct_single  */
  YYSYMBOL_make_struct_dim = 519,          /* make_struct_dim  */
  YYSYMBOL_make_struct_dim_list = 520,     /* make_struct_dim_list  */
  YYSYMBOL_make_struct_dim_decl = 521,     /* make_struct_dim_decl  */
  YYSYMBOL_optional_make_struct_dim_decl = 522, /* optional_make_struct_dim_decl  */
  YYSYMBOL_optional_block = 523,           /* optional_block  */
  YYSYMBOL_optional_trailing_semicolon_cur_cur = 524, /* optional_trailing_semicolon_cur_cur  */
  YYSYMBOL_optional_trailing_semicolon_cur_sqr = 525, /* optional_trailing_semicolon_cur_sqr  */
  YYSYMBOL_optional_trailing_semicolon_sqr_sqr = 526, /* optional_trailing_semicolon_sqr_sqr  */
  YYSYMBOL_optional_trailing_delim_sqr_sqr = 527, /* optional_trailing_delim_sqr_sqr  */
  YYSYMBOL_optional_trailing_delim_cur_sqr = 528, /* optional_trailing_delim_cur_sqr  */
  YYSYMBOL_use_initializer = 529,          /* use_initializer  */
  YYSYMBOL_make_struct_decl = 530,         /* make_struct_decl  */
  YYSYMBOL_531_92 = 531,                   /* $@92  */
  YYSYMBOL_532_93 = 532,                   /* $@93  */
  YYSYMBOL_533_94 = 533,                   /* $@94  */
  YYSYMBOL_534_95 = 534,                   /* $@95  */
  YYSYMBOL_535_96 = 535,                   /* $@96  */
  YYSYMBOL_536_97 = 536,                   /* $@97  */
  YYSYMBOL_537_98 = 537,                   /* $@98  */
  YYSYMBOL_538_99 = 538,                   /* $@99  */
  YYSYMBOL_make_tuple = 539,               /* make_tuple  */
  YYSYMBOL_make_map_tuple = 540,           /* make_map_tuple  */
  YYSYMBOL_make_tuple_call = 541,          /* make_tuple_call  */
  YYSYMBOL_542_100 = 542,                  /* $@100  */
  YYSYMBOL_543_101 = 543,                  /* $@101  */
  YYSYMBOL_make_dim = 544,                 /* make_dim  */
  YYSYMBOL_make_dim_decl = 545,            /* make_dim_decl  */
  YYSYMBOL_546_102 = 546,                  /* $@102  */
  YYSYMBOL_547_103 = 547,                  /* $@103  */
  YYSYMBOL_548_104 = 548,                  /* $@104  */
  YYSYMBOL_549_105 = 549,                  /* $@105  */
  YYSYMBOL_550_106 = 550,                  /* $@106  */
  YYSYMBOL_551_107 = 551,                  /* $@107  */
  YYSYMBOL_552_108 = 552,                  /* $@108  */
  YYSYMBOL_553_109 = 553,                  /* $@109  */
  YYSYMBOL_554_110 = 554,                  /* $@110  */
  YYSYMBOL_555_111 = 555,                  /* $@111  */
  YYSYMBOL_make_table = 556,               /* make_table  */
  YYSYMBOL_expr_map_tuple_list = 557,      /* expr_map_tuple_list  */
  YYSYMBOL_make_table_decl = 558,          /* make_table_decl  */
  YYSYMBOL_array_comprehension_where = 559, /* array_comprehension_where  */
  YYSYMBOL_optional_comma = 560,           /* optional_comma  */
  YYSYMBOL_array_comprehension = 561       /* array_comprehension  */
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
#define YYLAST   17042

/* YYNTOKENS -- Number of terminals.  */
#define YYNTOKENS  253
/* YYNNTS -- Number of nonterminals.  */
#define YYNNTS  309
/* YYNRULES -- Number of rules.  */
#define YYNRULES  1043
/* YYNSTATES -- Number of states.  */
#define YYNSTATES  1876

/* YYMAXUTOK -- Last valid token kind.  */
#define YYMAXUTOK   480


/* YYTRANSLATE(TOKEN-NUM) -- Symbol number corresponding to TOKEN-NUM
   as returned by yylex, with out-of-bounds checking.  */
#define YYTRANSLATE(YYX)                                \
  (0 <= (YYX) && (YYX) <= YYMAXUTOK                     \
   ? YY_CAST (yysymbol_kind_t, yytranslate[YYX])        \
   : YYSYMBOL_YYUNDEF)

/* YYTRANSLATE[TOKEN-NUM] -- Symbol number corresponding to TOKEN-NUM
   as returned by yylex.  */
static const yytype_uint8 yytranslate[] =
{
       0,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,   239,     2,   252,   250,   235,   228,     2,
     248,   249,   233,   232,   222,   231,   245,   234,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,   225,   216,
     229,   223,   230,   224,   251,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,   246,     2,   247,   227,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,     2,     2,     2,     2,     2,     2,     2,
       2,     2,     2,   214,   226,   215,   238,     2,     2,     2,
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
     205,   206,   207,   208,   209,   210,   211,   212,   213,   217,
     218,   219,   220,   221,   236,   237,   240,   241,   242,   243,
     244
};

#if DAS_YYDEBUG
/* YYRLINE[YYN] -- Source line where rule number YYN was defined.  */
static const yytype_int16 yyrline[] =
{
       0,   600,   600,   601,   606,   607,   608,   609,   610,   611,
     612,   613,   614,   615,   616,   617,   618,   622,   628,   629,
     630,   634,   635,   639,   640,   644,   663,   664,   665,   666,
     670,   671,   675,   676,   680,   681,   681,   685,   690,   699,
     714,   730,   735,   743,   743,   788,   818,   822,   823,   824,
     828,   831,   835,   839,   843,   847,   853,   862,   865,   871,
     872,   876,   880,   881,   885,   888,   894,   900,   903,   909,
     910,   914,   915,   916,   925,   926,   930,   931,   935,   936,
     936,   942,   943,   944,   945,   946,   950,   956,   956,   962,
     962,   968,   976,   986,   995,   995,   999,   999,  1005,  1006,
    1007,  1008,  1009,  1010,  1011,  1012,  1013,  1014,  1015,  1016,
    1017,  1018,  1019,  1023,  1028,  1036,  1037,  1038,  1042,  1043,
    1044,  1045,  1046,  1047,  1048,  1049,  1050,  1051,  1052,  1053,
    1054,  1055,  1056,  1057,  1058,  1064,  1067,  1073,  1076,  1079,
    1085,  1086,  1087,  1088,  1092,  1109,  1131,  1134,  1144,  1159,
    1174,  1189,  1192,  1199,  1203,  1210,  1211,  1215,  1216,  1217,
    1221,  1225,  1229,  1236,  1240,  1241,  1242,  1243,  1244,  1245,
    1246,  1247,  1248,  1249,  1250,  1251,  1252,  1253,  1254,  1255,
    1256,  1257,  1258,  1259,  1260,  1261,  1262,  1263,  1264,  1265,
    1266,  1267,  1268,  1269,  1270,  1271,  1272,  1273,  1274,  1275,
    1276,  1277,  1278,  1279,  1280,  1281,  1282,  1283,  1284,  1285,
    1286,  1287,  1288,  1289,  1290,  1291,  1292,  1293,  1294,  1295,
    1296,  1297,  1298,  1299,  1300,  1301,  1302,  1303,  1304,  1305,
    1306,  1307,  1308,  1309,  1310,  1311,  1312,  1313,  1314,  1315,
    1316,  1317,  1318,  1319,  1320,  1321,  1322,  1323,  1324,  1325,
    1326,  1327,  1328,  1329,  1330,  1331,  1332,  1333,  1334,  1335,
    1336,  1337,  1338,  1339,  1340,  1341,  1342,  1343,  1344,  1345,
    1346,  1347,  1348,  1349,  1350,  1351,  1352,  1353,  1354,  1355,
    1356,  1357,  1358,  1359,  1360,  1361,  1362,  1363,  1364,  1365,
    1366,  1367,  1368,  1369,  1370,  1371,  1372,  1373,  1374,  1375,
    1376,  1380,  1381,  1385,  1404,  1405,  1406,  1410,  1416,  1416,
    1434,  1435,  1438,  1439,  1442,  1446,  1457,  1466,  1475,  1481,
    1482,  1483,  1484,  1485,  1486,  1487,  1488,  1489,  1490,  1491,
    1492,  1493,  1494,  1495,  1496,  1497,  1498,  1499,  1500,  1501,
    1505,  1510,  1516,  1522,  1533,  1534,  1538,  1539,  1543,  1544,
    1548,  1552,  1559,  1559,  1559,  1565,  1565,  1565,  1574,  1608,
    1611,  1614,  1617,  1623,  1624,  1635,  1639,  1642,  1650,  1650,
    1650,  1653,  1659,  1662,  1666,  1670,  1677,  1684,  1690,  1694,
    1698,  1701,  1704,  1712,  1715,  1718,  1726,  1729,  1737,  1740,
    1743,  1751,  1757,  1758,  1759,  1763,  1764,  1768,  1769,  1773,
    1778,  1786,  1792,  1798,  1804,  1810,  1818,  1826,  1834,  1845,
    1848,  1854,  1854,  1854,  1857,  1857,  1857,  1862,  1862,  1862,
    1870,  1870,  1870,  1876,  1886,  1897,  1910,  1920,  1931,  1946,
    1949,  1955,  1956,  1964,  1976,  1977,  1978,  1982,  1983,  1984,
    1985,  1986,  1990,  1995,  2003,  2004,  2005,  2009,  2014,  2021,
    2028,  2028,  2037,  2038,  2039,  2040,  2041,  2042,  2043,  2044,
    2045,  2049,  2050,  2051,  2052,  2053,  2054,  2055,  2056,  2057,
    2058,  2059,  2060,  2061,  2062,  2063,  2064,  2065,  2066,  2067,
    2071,  2072,  2073,  2074,  2079,  2080,  2081,  2082,  2083,  2084,
    2085,  2086,  2087,  2088,  2089,  2090,  2091,  2092,  2093,  2094,
    2095,  2100,  2106,  2117,  2123,  2134,  2138,  2145,  2148,  2148,
    2148,  2153,  2153,  2153,  2166,  2170,  2174,  2180,  2188,  2196,
    2202,  2210,  2210,  2210,  2217,  2221,  2230,  2238,  2246,  2250,
    2253,  2259,  2260,  2261,  2262,  2263,  2264,  2265,  2266,  2267,
    2268,  2269,  2270,  2271,  2272,  2273,  2274,  2275,  2276,  2277,
    2278,  2279,  2280,  2281,  2282,  2283,  2284,  2285,  2286,  2287,
    2288,  2289,  2290,  2291,  2292,  2293,  2294,  2300,  2301,  2302,
    2303,  2304,  2319,  2328,  2329,  2330,  2331,  2332,  2333,  2334,
    2335,  2336,  2337,  2338,  2339,  2342,  2345,  2346,  2349,  2349,
    2349,  2352,  2357,  2361,  2365,  2365,  2365,  2370,  2373,  2377,
    2377,  2377,  2382,  2385,  2386,  2387,  2388,  2389,  2390,  2391,
    2392,  2393,  2395,  2399,  2400,  2405,  2409,  2410,  2411,  2412,
    2413,  2414,  2415,  2419,  2423,  2427,  2431,  2435,  2439,  2443,
    2447,  2451,  2458,  2459,  2460,  2464,  2465,  2466,  2470,  2471,
    2475,  2476,  2477,  2481,  2482,  2486,  2497,  2500,  2503,  2503,
    2507,  2507,  2526,  2525,  2541,  2540,  2554,  2563,  2575,  2584,
    2594,  2595,  2596,  2597,  2598,  2602,  2605,  2614,  2615,  2619,
    2622,  2625,  2640,  2649,  2650,  2654,  2657,  2660,  2673,  2674,
    2678,  2683,  2688,  2696,  2699,  2706,  2709,  2715,  2716,  2717,
    2721,  2722,  2726,  2733,  2738,  2747,  2753,  2757,  2768,  2772,
    2778,  2784,  2792,  2803,  2806,  2809,  2809,  2829,  2830,  2834,
    2835,  2836,  2840,  2843,  2843,  2862,  2865,  2868,  2883,  2902,
    2903,  2904,  2909,  2909,  2935,  2936,  2940,  2941,  2941,  2945,
    2946,  2947,  2951,  2961,  2966,  2961,  2978,  2983,  2978,  2998,
    2999,  3003,  3004,  3008,  3014,  3015,  3016,  3017,  3021,  3022,
    3023,  3027,  3030,  3036,  3041,  3036,  3061,  3068,  3073,  3082,
    3088,  3092,  3103,  3104,  3105,  3106,  3107,  3108,  3109,  3110,
    3111,  3112,  3113,  3114,  3115,  3116,  3117,  3118,  3119,  3120,
    3121,  3122,  3123,  3124,  3125,  3126,  3127,  3128,  3129,  3130,
    3131,  3132,  3133,  3134,  3135,  3136,  3137,  3138,  3139,  3140,
    3141,  3142,  3143,  3144,  3145,  3146,  3147,  3148,  3149,  3150,
    3151,  3152,  3153,  3154,  3155,  3156,  3157,  3158,  3162,  3163,
    3164,  3165,  3166,  3167,  3168,  3169,  3173,  3184,  3188,  3195,
    3207,  3214,  3220,  3229,  3234,  3237,  3247,  3260,  3261,  3262,
    3263,  3264,  3268,  3272,  3272,  3272,  3286,  3287,  3291,  3296,
    3303,  3306,  3312,  3313,  3314,  3315,  3316,  3326,  3329,  3329,
    3329,  3333,  3338,  3345,  3345,  3345,  3352,  3356,  3360,  3365,
    3370,  3375,  3380,  3384,  3388,  3393,  3397,  3401,  3407,  3407,
    3407,  3413,  3421,  3421,  3421,  3426,  3426,  3426,  3432,  3432,
    3432,  3437,  3443,  3443,  3443,  3448,  3448,  3448,  3457,  3463,
    3463,  3463,  3468,  3468,  3468,  3477,  3483,  3483,  3483,  3488,
    3488,  3488,  3497,  3497,  3497,  3503,  3503,  3503,  3512,  3515,
    3526,  3542,  3542,  3547,  3552,  3542,  3577,  3577,  3582,  3588,
    3577,  3613,  3613,  3618,  3623,  3613,  3663,  3664,  3665,  3666,
    3667,  3671,  3678,  3685,  3691,  3697,  3704,  3711,  3717,  3726,
    3729,  3735,  3743,  3748,  3755,  3760,  3767,  3772,  3778,  3779,
    3783,  3784,  3789,  3790,  3794,  3795,  3799,  3800,  3804,  3805,
    3806,  3810,  3811,  3812,  3816,  3817,  3821,  3827,  3834,  3842,
    3849,  3857,  3866,  3866,  3866,  3874,  3874,  3874,  3881,  3881,
    3881,  3891,  3891,  3891,  3902,  3905,  3911,  3925,  3931,  3937,
    3943,  3943,  3943,  3956,  3961,  3968,  3987,  3992,  3999,  3999,
    3999,  4009,  4009,  4009,  4022,  4022,  4022,  4035,  4044,  4044,
    4044,  4064,  4071,  4071,  4071,  4081,  4086,  4093,  4096,  4102,
    4121,  4132,  4140,  4160,  4185,  4186,  4190,  4191,  4196,  4199,
    4202,  4205,  4208,  4211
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
  "\"vint16\"", "\"vuint8\"", "\"vuint16\"", "\"tuple\"", "\"variant\"",
  "\"generator\"", "\"yield\"", "\"sealed\"", "\"template\"", "\"+=\"",
  "\"-=\"", "\"/=\"", "\"*=\"", "\"%=\"", "\"&=\"", "\"|=\"", "\"^=\"",
  "\"<<\"", "\">>\"", "\"++\"", "\"--\"", "\"<=\"", "\"<<=\"", "\">>=\"",
  "\">=\"", "\"==\"", "\"!=\"", "\"->\"", "\"<-\"", "\"??\"", "\"?.\"",
  "\"?[\"", "\"<|\"", "\" <|\"", "\"$ <|\"", "\"@ <|\"", "\"@@ <|\"",
  "\"|>\"", "\":=\"", "\"<<<\"", "\">>>\"", "\"<<<=\"", "\">>>=\"",
  "\"=>\"", "\"::\"", "\"&&\"", "\"||\"", "\"^^\"", "\"&&=\"", "\"||=\"",
  "\"^^=\"", "\"..\"", "\"$$\"", "\"$i\"", "\"$v\"", "\"$b\"", "\"$a\"",
  "\"$t\"", "\"$c\"", "\"$f\"", "\"...\"", "\"[[\"", "\"[{\"", "\"{{\"",
  "\"new scope\"", "\"close scope\"", "\"end of line\"",
  "\"integer constant\"", "\"long integer constant\"",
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

#define YYPACT_NINF (-1626)

#define yypact_value_is_default(Yyn) \
  ((Yyn) == YYPACT_NINF)

#define YYTABLE_NINF (-910)

#define yytable_value_is_error(Yyn) \
  ((Yyn) == YYTABLE_NINF)

/* YYPACT[STATE-NUM] -- Index in YYTABLE of the portion describing
   STATE-NUM.  */
static const yytype_int16 yypact[] =
{
   -1626,    90, -1626, -1626,    29,  -113,   319,   542, -1626,   -13,
     534,   534,   534, -1626, -1626,   -81,   621, -1626, -1626,   564,
   -1626, -1626, -1626, -1626,   565, -1626,    70, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626,   -36, -1626,    -7,
     -83,    80, -1626,    24, -1626, -1626, -1626,   485,    97, -1626,
      32, -1626, -1626, -1626,   534,   534, -1626, -1626,    70, -1626,
   -1626, -1626, -1626, -1626,   169,   208, -1626, -1626, -1626, -1626,
     621,   621,   621,   141, -1626,   699,    64, -1626, -1626,   354,
     413,   446,   707,   721, -1626,   758,    49,    29,   389,  -113,
     319,   319,   348,   319,   424, -1626,   874,   874, -1626,   459,
     564,    17,   564,   775,   467,   482,   493, -1626,   500,   532,
   -1626, -1626,   -24,    29,   621,   621,   621,   621, -1626, -1626,
   -1626, -1626,   813, -1626, -1626,   531, -1626, -1626, -1626, -1626,
   -1626,   542, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626,   932,   660,   411,   520, -1626, -1626, -1626, -1626,   348,
     348,   348,   739, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
     564, -1626, -1626, -1626,   580, -1626, -1626, -1626, -1626, -1626,
     641, -1626,   108, -1626,   271,   678,   699, -1626, -1626, -1626,
   -1626, -1626,   136,   748, -1626,   -91, -1626, -1626, -1626,   955,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626,   845,   630, -1626, -1626,   120,   700, -1626,
     710, -1626,   850, -1626,   734,   542,   542, -1626, -1626, 16838,
    1050, -1626, -1626,   760, -1626,   533,    29,    29,   -23,   -77,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626,   769,   411, -1626,
   -1626, 12271, -1626,   645,   542, -1626, -1626, 15401, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626,   927,   936, -1626,   737,   542, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626,   542, -1626,   754,   542, -1626,
   -1626,   -91,    96, -1626,    29, -1626,   740,   947,   209, -1626,
   -1626, -1626,   770,   780,   787,   773,   789,   794, -1626, -1626,
   -1626,   797, -1626, -1626, -1626, -1626, -1626,   321, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,   799,
   -1626, -1626, -1626,   806,   826, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,   832,   833,
     816,   -81, -1626, -1626, -1626, -1626, -1626,   784,   811, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626,   867,   868, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,   893,   851,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626,  1078, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626,   898,   857, -1626, -1626,    42,
     -71, -1626, -1626, -1626,   527,   -81, -1626, -1626, -1626,   -77,
     861, -1626, 11116,   902,   159, 12271, -1626,   -48, -1626, -1626,
   -1626, 11116, -1626, -1626,   906,   883,   -96,   -82,   -72, -1626,
   -1626, 11116,   454, -1626, -1626, -1626,    14, -1626, -1626, -1626,
      62,  6609, -1626,   870, 11909, -1626, 12091,   383, -1626, -1626,
   -1626, -1626,   914,  1018,   910,   866, -1626,   106,   564,   428,
     871, 12271, 12271, -1626,  2569, -1626,   280, -1626,   574, -1626,
      36, -1626, -1626,   892,   894, -1626, -1626,   316,   -67,   904,
      41, -1626,   463,   879,   916,   923,   887,   924,   921,   488,
     942, -1626,   518,   952,   954, 11116, 11116,   941,   943,   944,
     945,   949,   950, -1626, 11549, 11729,  6848, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626,   961,   971, -1626,  7087,  7324,
   11116, 11116, 11116, 11116,  5661,  7561, -1626,   880, -1626, -1626,
   -1626,    30, -1626, -1626, -1626, -1626,   934, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626,  2317, -1626,   953, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626,   956,  1159,   619, -1626, -1626, -1626,
    4231, 12271, 12271, 12271, 12627, 12271, 12271,   958,   973, 12271,
     737, 12271,   737, 12271,   737, 12451,  1001, 12733, -1626, 11116,
   -1626, -1626, -1626, -1626, -1626,   962, -1626, -1626, 14973, 11116,
   -1626,   784,   561,   -80, -1626, -1626,   478, -1626,   811,   574,
     983,   478, -1626,   574, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   11116, -1626, -1626,   338,    54,    54,    54, -1626,   811,   811,
   -1626, 11116, -1626, -1626, -1626,  3520, -1626,   542,  7798, -1626,
   11116,  1006, -1626,   564,  1016,  8035,     6,   984,  3757,   228,
     228,   228,  8272,   564,   564, -1626, 11116,  1204, -1626, -1626,
   -1626, -1626, -1626, -1626,  1181, -1626, -1626, -1626,   -47, -1626,
     564,   564,   564,   564, -1626,   564, -1626, -1626,  1153, -1626,
     245, -1626,  1874,   527, 11116, -1626, -1626, -1626,   621, -1626,
    1213, -1626,   -91, -1626, -1626, -1626,   974, -1626, -1626,   -81,
     562, -1626,   994,   995,   996, -1626, 11116, 12271, 11116, 11116,
   -1626, -1626, 11116, -1626, 11116, -1626, 11116, -1626, -1626, 11116,
   -1626, 12271,  1212,  1212, 11116, 11116, 11116, 11116, 11116, 11116,
     338,  2806,   338,  3044,   338, 15693, -1626,   951, -1626, -1626,
     685,   338,  1011, -1626,  1005, -1626,  1212,  1212,   -33,  1212,
    1212,   338,  1216,   985,  1008, 16070,   988,   210,  1008,  1017,
     989,   400, -1626,  4468,    51, 16341, 16471, 11116, 11116, -1626,
   -1626, 11116, 11116, 11116, 11116,  1036, 11116,   453, 11116, 11116,
   11116, 11116, 11116, 11116, 11116, 11116, 11116,  8509, 11116, 11116,
   11116, 11116, 11116, 11116, 11116, 11116, 11116, 11116, 16731, 11116,
   -1626,  8746, 11116,  1038, -1626,  4231, -1626,  1082, 12452,   421,
     731,  1014,   255, -1626,   746,   765, -1626, -1626,  1042,   767,
     -71,   772,   -71,   803,   -71, -1626,   386, -1626,   443, -1626,
   12271,  1025, -1626, -1626, 15008,   292, -1626,   574, 12271, -1626,
   -1626, 12271, -1626, -1626, 12768,  1000,  1207, -1626, -1626,   142,
   -1626, -1626, -1626, 15503,   338,  4231, -1626,  1029, 12592,  1238,
   11116, 16070,  1049, 15503,  1032, -1626,  1031,  1062, 16070, -1626,
   12271,  4231, -1626, 12592,  1007, -1626,   934, -1626, -1626, -1626,
   15503, -1626, -1626, 15503, -1626,   542, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626,    19,   228, -1626,  4705,  4705,  4705,
    4705,  4705,  4705,  4705,  4705,  4705,  4705,  4705, 11116,  4705,
    4705,  4705,  4705,  4705,  4705, -1626,   574, 15598,  1055,   127,
     825,  1193,   564, 12271, 12271, 12271,  5898,  8983,  1057, 11116,
   12271, -1626, -1626, -1626, 12271,  1008,  1614,  1020, 12873, 12271,
   12271, 12908, 12271, 13013, 12271,  1008, 12271, 12451,  1008,  1001,
     477, 13048, 13153, 13188, 13293, 13328, 13433,    33,   228,  3282,
    4944,  6135, 15739,  1043,     3,   274,  1044,   175,    37,  6372,
       3,   545,    38, 11116,  1052, 11116, -1626, -1626, 12271, 12271,
   -1626, 11116,   650,    43, -1626, 11116, -1626,    46,   338, -1626,
   11116, -1626, 11116, -1626, 11116, -1626, 11116,  1022,   586, -1626,
   -1626,  1024,  1027,   -62, -1626, -1626,   -85,  5183, -1626,   155,
    1028,  1033,   212,   737,  1047,  1037, -1626, -1626,  1051,  1039,
   -1626, -1626,  1433,  1433,  2127,  2127, 11722, 11722,  1040,   114,
    1041, -1626, 15113,   -49,   -49,   953,  1433,  1433,  2089,  1704,
   15788, 16165, 16601, 15834, 15551,  1272, 11542,  2127,  2127,   720,
     720,   114,   114,   114,   607, 11116,  1054,  1056,   612, 11116,
    1283,  1058, 15148, -1626,   176, 13468, -1626, -1626, 12452, 11116,
   11116, 11116, 11116, 11116, 11116, 11116, 11116, 11116, 11116, 11116,
   11116, 11116, 11116, 11116, 11116, 11116, -1626, -1626, -1626, -1626,
   12271, -1626, -1626, -1626,   632, -1626,  1065, -1626,  1069, -1626,
    1070, -1626, 12451, -1626,  1001,   695,   811, -1626,  1061, -1626,
   11116, -1626, -1626,   811,   811, -1626, 11116,  1088,   379, 12271,
   -1626, 11116, -1626,    59, -1626,  1029, 11116,   542, 16070,  1063,
   -1626, -1626, -1626, -1626,   677, -1626, 12592, -1626,    51, -1626,
     840, 11116, -1626,   934,  1101,  1101, -1626, -1626, -1626,   228,
     228,   228, -1626, -1626,  2280, -1626,  2280, -1626,  2280, -1626,
    2280, -1626,  2280, -1626,  2280, -1626,  2280, -1626,  2280, -1626,
    2280, -1626,  2280, -1626,  2280, 16070, -1626,  2280, -1626,  2280,
   -1626,  2280, -1626,  2280, -1626,  2280, -1626,  2280, -1626, -1626,
    1084,   564, -1626, -1626,   433, -1626,    48, -1626,  1313,  1657,
     808,   620,   180,  1066,  1067,  1110, 13573,   267, 13608,   830,
   12271, 12451,  1001,  2151,  1073,  1071, 12271, -1626, -1626,  4702,
    4857, -1626,  4941, -1626,  5096,  1074,  5180,   697,  1075,   708,
      51, -1626, -1626, -1626, -1626, -1626,  1077, 11116, -1626,  5422,
   14973,     7, 11116,   586,   620,   274, -1626, -1626,  1026, -1626,
   11116, 11116, -1626,  1079, -1626, 11116,   620,   591,  1080, -1626,
   -1626, 11116, 16070, -1626, -1626,   752,   753, 15929, 11116, -1626,
   11116,    61, 16070, 13713, 16070, 16070, -1626,  1083,    -9, 11116,
   11116, 12271,   737,   160, -1626,  1081,   132, 11353, -1626, -1626,
     212,  1114,  1129,  1087,  1132,  1133, -1626,   356,   -71, -1626,
   11116, -1626, 11116,  9220, 11116, -1626,  1109,  1092, -1626, -1626,
   11116,  1093, -1626, 15253, 11116,  9457,  1094, -1626, 15288, -1626,
    9694, -1626, -1626, -1626, -1626, 16070, 16070, 16070, 16070, 16070,
   16070, 16070, 16070, 16070, 16070, 16070, 16070, 16070, 16070, 16070,
   16070, 16070, -1626, -1626, -1626,   811, -1626, -1626,  1139, -1626,
    1140, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, 12271, -1626, 15598, 13748, -1626,  1097,  1304,   -17,
   16070, 11116, -1626, 12271, 11116,    51,   737,   542, -1626, -1626,
   11116, -1626,  2034,  2569,    51, -1626,   367,   196, -1626, -1626,
   -1626, 12271, -1626,  1315,    48, -1626, -1626,   825, -1626, -1626,
   -1626,  1108, -1626, -1626, -1626,   762, -1626,  1146,  1115, -1626,
   -1626,  5335,   764,   795, -1626, -1626, 11116,  5419, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626,  1116,  9931,   273,
       3,   274, 16070,  1043, -1626, -1626, 16070,  1044, -1626,   670,
       3,  1111, -1626, -1626, -1626, -1626,   690, -1626, -1626, -1626,
    1150,   693,   704, 11116,   163, 11116, 11116, 11116, 13853, 13888,
    5574,   -71, -1626,  1117,  5183,   277, -1626, -1626,  1161, -1626,
   -1626,   212,  1121,   201, 12271, 13993, 12271, 14028, -1626,   287,
   14133, -1626, 11116,  1833, 11116, -1626, 14168,  5183, -1626,   404,
   11116, -1626, -1626, -1626,   427, -1626, -1626, -1626, -1626, -1626,
   -1626,  1127,   811, -1626, -1626, 11116,  1165, 11116,   330,   811,
   16070,   842,   -71, -1626, 15503, -1626,   564, -1626,   737,  1172,
    1134,   481,   275, -1626, -1626,  1315,   338,  1136,  1137, -1626,
   -1626, 11116,  1176,  1152, 11116, -1626, -1626, -1626, -1626,  1141,
    1138,  1142, 11116, 11116, 11116,  1143,  1318,  1144,  1147, 10168,
   -1626,   432, 11116,   274, -1626, 11116,   591, -1626, 11116, 11116,
    1127, -1626, -1626, 11116, 11116,   729, 11116, 11116, 14273, 16070,
   16070, -1626, -1626, -1626,  1164, -1626,   370, -1626,  1148, -1626,
   -1626, 10405, -1626, -1626,  6606, -1626,   847, -1626, -1626, -1626,
   12271, 14308, 14413, -1626,   399, -1626, 14448, -1626, -1626, 14553,
   -1626, 16070, -1626, -1626,   201,   840,  3994, -1626,   -71, -1626,
     703, 12271,   -48, -1626, 16838, -1626, -1626, -1626, -1626,  1318,
    1318, 14588,  1166,  1154, 14693,  1156,  1157,  1158, 11116, -1626,
   11116,  2127,  2127,  2127, 11116, -1626, -1626,  1318,  1318, -1626,
   14728, -1626, 16024, -1626, 16024, -1626,  1182,  2127, -1626,  1192,
    1182, 16024, 11116, 16070, 16070,   215,    35, -1626,  1160, -1626,
   11116, 16165, -1626, -1626,   859, -1626, -1626,  1162, -1626, -1626,
   -1626, -1626, 10642, 10879, -1626, -1626, -1626, -1626, -1626, 16070,
     542, 12271,   -48,  1155,  4231,   564, 16838,   -66,   -66, -1626,
   11116, 11116, -1626,  1318,  1318,   620,  1163,  1167,  1008,   -66,
     620, -1626,  1350,  1168,  1195,  1198, -1626,  1199,  1186, 16024,
   11116, 11116, -1626,    35, -1626,  1833, -1626, -1626, -1626, -1626,
   11116, 11116, 16070, -1626,  1155,  4231,  4231, -1626, 12452, -1626,
     542,   620,  1043,  1201, -1626,  1179,  1187, 14833, 14868,   -66,
     -66,  1043,  1189, -1626, -1626,  1196,  1197,  1200, 11116,  1188,
    1194,  1229, -1626, -1626,  1203, 16070, 16070, -1626, -1626, 16070,
    4231, -1626, 12452, -1626, 12452, -1626, -1626,   438,  1211, -1626,
   -1626, -1626, -1626, -1626,  1202,  1215, -1626, -1626, -1626, -1626,
   16070, -1626, -1626, -1626, -1626, -1626, 12452, -1626, -1626, -1626,
     620, -1626, -1626, -1626,   444, -1626
};

/* YYDEFACT[STATE-NUM] -- Default reduction number in state STATE-NUM.
   Performed when YYTABLE does not specify something else to do.  Zero
   means the default is an error.  */
static const yytype_int16 yydefact[] =
{
       2,   155,     1,   395,     0,     0,     0,   727,   396,     0,
     719,   719,   719,    74,    75,     0,     0,    15,     3,     0,
      10,     9,     8,    16,     0,     7,   707,     6,    11,     5,
       4,    13,    12,    14,   116,   117,   115,   133,   135,    45,
      64,    61,    62,     0,    47,    48,    49,     0,     0,    50,
      59,    46,   311,   310,   719,   719,    22,    21,   707,   721,
     720,   931,   921,   926,     0,   363,    43,   141,   142,   143,
       0,     0,     0,   144,   146,   153,     0,   140,    17,   745,
     744,   301,   729,   748,   708,   709,     0,     0,     0,     0,
       0,     0,    51,     0,     0,    60,     0,     0,    57,     0,
       0,   719,     0,    18,     0,     0,     0,   365,     0,     0,
     152,   147,     0,     0,     0,     0,     0,     0,   156,   747,
     746,   302,   304,   731,   730,     0,   750,   749,   753,   711,
     710,   713,   131,   132,   121,   122,   126,   125,   127,   129,
     119,     0,     0,     0,     0,   118,   136,    65,    63,    53,
      54,    52,    59,    56,    55,   722,   724,   313,   312,   726,
       0,   728,    19,    20,    23,   932,   922,   927,   364,    41,
      44,   151,     0,   148,   149,   150,   154,   306,   305,   308,
     303,   732,     0,   741,   703,   632,    26,    27,    31,     0,
     128,   123,   124,   130,   111,   112,   101,   102,   106,   105,
     107,   109,    99,     0,     0,    98,   113,     0,     0,    58,
       0,   725,     0,    25,   837,     0,     0,    42,   145,     0,
       0,   733,   742,     0,   754,   705,     0,     0,   634,     0,
      28,    29,    30,   108,   103,   104,   110,     0,     0,   134,
     120,     0,    24,     0,     0,   923,   928,     0,   247,   248,
     249,   250,   251,   252,   253,   254,   255,   256,   257,   258,
     259,   260,   261,   262,   263,   264,   265,   266,   267,   268,
     269,   270,   271,   272,   273,   274,   275,   276,   277,   278,
     279,   280,   281,   282,   283,   284,   285,   286,   287,   288,
     289,   290,   291,   292,   293,   294,   295,   296,   297,   298,
     299,   300,     0,     0,   163,   157,     0,   818,   821,   824,
     825,   819,   822,   820,   823,     0,   715,   739,   751,   704,
     712,   632,     0,   137,     0,   139,     0,   692,   690,   714,
     100,   114,     0,     0,     0,     0,     0,     0,   762,   811,
     763,   827,   764,   768,   769,   770,   771,   817,   775,   776,
     777,   778,   779,   780,   781,   812,   813,   814,   815,   891,
     767,   774,   816,   898,   905,   765,   772,   766,   773,   782,
     783,   784,   785,   786,   787,   788,   789,   790,   791,   792,
     793,   794,   795,   796,   797,   798,   799,   800,   801,   802,
     803,   804,   805,   806,   807,   808,   809,   810,     0,     0,
       0,     0,   826,   852,   855,   853,   854,   918,   723,   840,
     841,   838,   839,   933,   669,   675,   241,   242,   239,   166,
     167,   169,   168,   170,   171,   172,   173,   199,   200,   197,
     198,   190,   201,   202,   191,   188,   189,   240,   223,     0,
     238,   203,   204,   205,   206,   177,   178,   179,   174,   175,
     176,   187,     0,   193,   194,   192,   185,   186,   181,   180,
     182,   183,   184,   165,   164,   222,     0,   195,   196,   632,
     160,   340,   309,   736,   734,     0,   743,   646,   755,     0,
       0,   138,     0,     0,     0,     0,   691,     0,   858,   882,
     885,     0,   888,   878,     0,     0,   892,   899,   906,   912,
     915,     0,   346,   868,   873,   867,     0,   881,   877,   870,
       0,     0,   872,   856,     0,   833,   924,   929,   243,   244,
     237,   221,   245,   224,   207,     0,   158,   394,   660,   661,
       0,     0,     0,   307,     0,   715,     0,   716,     0,   740,
     650,   706,   633,     0,     0,   537,   538,     0,     0,     0,
       0,   531,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   817,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   621,     0,     0,     0,   452,   454,   453,
     456,   457,   458,   459,   460,     0,     0,    37,   348,     0,
       0,     0,     0,     0,   344,     0,   434,   435,   535,   534,
     615,   532,   606,   605,   604,   603,   155,   609,   533,   608,
     607,   579,   539,   580,     0,   540,     0,   536,   936,   940,
     937,   938,   939,   694,     0,   695,     0,   688,   689,   687,
       0,     0,     0,     0,     0,     0,     0,     0,   843,     0,
     157,     0,   157,     0,   157,     0,     0,     0,   863,   344,
     862,   875,   876,   869,   871,     0,   874,   857,     0,     0,
     920,   919,   934,   363,   846,   847,     0,   670,   665,     0,
       0,     0,   676,     0,   246,   226,   227,   229,   228,   230,
     231,   232,   233,   225,   234,   235,   236,   210,   211,   213,
     212,   214,   215,   216,   217,   208,   209,   218,   219,   220,
       0,   392,   393,     0,   632,   632,   632,   159,   162,   161,
     342,     0,    76,    77,    89,   380,   378,     0,     0,    96,
       0,     0,   379,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   319,     0,     0,   335,   330,
     327,   326,   328,   329,   314,   362,   341,   321,   615,   320,
       0,    84,    85,    82,   333,    83,   334,   336,   398,   325,
       0,   322,   461,   737,     0,   717,   735,   648,     0,   647,
       0,   752,   632,   982,   985,   368,   372,   371,   377,     0,
       0,   420,     0,     0,     0,  1018,     0,     0,   348,     0,
     411,   414,     0,   417,     0,  1022,     0,   991,  1000,     0,
     988,     0,   567,   568,     0,     0,     0,     0,     0,     0,
       0,   960,     0,     0,     0,   998,  1025,     0,   352,   355,
       0,     0,     0,  1027,  1036,   455,   544,   543,   581,   542,
     541,     0,     0,     0,  1036,   429,     0,   363,  1036,  1036,
       0,   436,   613,     0,   444,     0,     0,     0,     0,   569,
     570,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   521,     0,
     693,     0,     0,     0,   698,     0,   702,     0,   461,     0,
       0,     0,   848,   861,     0,     0,   828,   842,     0,     0,
     160,     0,   160,     0,   160,   667,     0,   673,     0,   829,
       0,  1036,   866,   850,     0,     0,   834,     0,     0,   671,
     925,     0,   677,   930,     0,     0,   756,   657,   658,   680,
     662,   664,   663,     0,     0,     0,   384,   381,   429,     0,
       0,   366,     0,     0,     0,   339,     0,     0,    68,    91,
       0,     0,   389,   386,   435,   447,   155,   361,   359,   360,
       0,   337,   338,     0,    87,     0,   450,   317,   324,   331,
     332,   383,   388,   397,     0,     0,   323,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   316,     0,     0,     0,     0,
     640,   643,     0,     0,     0,     0,   974,     0,     0,     0,
       0,  1008,  1011,  1014,     0,  1036,     0,     0,     0,     0,
       0,     0,     0,     0,     0,  1036,     0,     0,  1036,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   994,   952,   960,     0,  1003,     0,     0,     0,
     960,     0,     0,     0,     0,     0,   963,  1030,     0,     0,
      40,     0,    38,     0,  1029,  1037,   349,     0,     0,  1005,
    1037,   345,     0,   679,     0,   678,     0,     0,  1037,   951,
     572,     0,     0,   508,   505,   507,     0,   344,   524,     0,
       0,     0,     0,   157,     0,     0,   592,   591,     0,     0,
     593,   597,   545,   546,   558,   559,   556,   557,     0,   586,
       0,   577,     0,   610,   611,   612,   547,   548,   563,   564,
     565,   566,     0,     0,   561,   562,   560,   554,   555,   550,
     549,   551,   552,   553,     0,     0,     0,   514,     0,     0,
       0,     0,     0,   529,     0,     0,   697,   700,   461,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   701,   859,   883,   886,
       0,   889,   879,   830,     0,   893,     0,   900,     0,   907,
       0,   913,     0,   916,     0,     0,   350,  1037,     0,   851,
       0,   835,   935,   666,   672,   659,     0,     0,     0,     0,
     681,     0,    92,     0,   385,   382,     0,     0,   367,     0,
      93,    94,    66,    67,     0,   390,   387,   436,   444,   343,
      71,     0,   340,   155,     0,     0,   410,   409,   358,     0,
       0,     0,   483,   492,   471,   493,   472,   495,   474,   494,
     473,   496,   475,   486,   465,   487,   466,   488,   467,   497,
     476,   498,   477,   485,   463,   464,   499,   478,   500,   479,
     489,   468,   490,   469,   491,   470,   484,   462,   738,   718,
       0,   156,   641,   642,   643,   644,   635,   651,     0,     0,
       0,   975,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,  1031,   582,     0,
       0,   583,     0,   614,     0,     0,     0,     0,     0,     0,
     444,   616,   617,   618,   619,   620,     0,     0,   961,     0,
     429,   960,     0,     0,     0,     0,   969,   970,     0,   977,
       0,     0,   967,     0,  1006,     0,     0,     0,     0,   965,
    1007,     0,   997,   962,  1026,     0,     0,    34,     0,  1028,
       0,     0,   430,     0,   942,   941,   571,     0,     0,     0,
       0,     0,   157,     0,   525,     0,     0,     0,   528,   526,
       0,     0,     0,     0,     0,     0,   442,     0,   160,   588,
       0,   594,     0,     0,     0,   575,     0,     0,   598,   602,
       0,     0,   578,     0,     0,     0,     0,   515,     0,   522,
       0,   573,   530,   696,   699,   471,   472,   474,   473,   475,
     465,   466,   467,   476,   477,   463,   478,   479,   468,   469,
     470,   462,   860,   884,   887,   849,   890,   880,     0,   844,
       0,   894,   896,   901,   903,   908,   910,   914,   668,   917,
     674,   864,     0,   347,     0,     0,   758,     0,   759,   683,
     682,     0,   391,     0,     0,   444,   157,     0,    69,    70,
       0,    86,    78,     0,   444,   399,     0,     0,   482,   480,
     481,     0,   656,   638,   635,   636,   637,   640,   983,   986,
     369,     0,   374,   375,   373,     0,   423,     0,     0,   426,
     421,     0,     0,     0,  1019,  1017,   348,     0,   412,   415,
     418,  1023,  1021,   992,  1001,   999,   989,     0,     0,     0,
     960,     0,   995,   953,   976,   968,   996,  1004,   966,     0,
     960,     0,   972,   973,   980,   964,     0,   353,   356,    35,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   160,   527,     0,   344,     0,   439,   440,     0,   438,
     437,     0,     0,     0,     0,     0,     0,     0,   503,     0,
       0,   599,     0,   587,     0,   576,     0,   344,   516,     0,
       0,   574,   523,   519,     0,   832,   845,   831,   897,   904,
     911,   346,   351,   836,   757,     0,     0,     0,     0,    97,
      95,     0,   160,    72,     0,    79,     0,   315,   157,     0,
       0,   690,     0,   639,   652,   638,     0,     0,     0,   370,
     376,     0,     0,     0,     0,   422,  1009,  1012,  1015,     0,
       0,     0,     0,     0,     0,     0,   974,     0,     0,     0,
     622,     0,     0,     0,   978,     0,     0,   971,     0,     0,
     346,    32,    39,     0,     0,     0,     0,     0,     0,   944,
     943,   506,   631,   509,     0,   501,     0,   446,     0,   443,
     445,     0,   431,   449,     0,   630,     0,   628,   504,   625,
       0,     0,     0,   624,     0,   517,     0,   520,   865,     0,
     761,   684,    90,   318,     0,    71,     0,    88,   160,   400,
     690,     0,     0,   649,     0,   654,   686,   685,   645,   974,
     974,     0,     0,     0,     0,     0,     0,     0,   344,  1032,
     348,   413,   416,   419,     0,   975,   993,   974,   974,   584,
       0,   623,  1034,   979,  1034,   981,  1034,   354,   357,    36,
    1034,  1034,     0,   946,   945,     0,     0,   512,     0,   441,
       0,   432,   589,   595,     0,   629,   627,     0,   626,   760,
     448,    73,   380,     0,    80,    84,    85,    82,    83,    81,
       0,     0,     0,     0,     0,     0,     0,   959,   959,   424,
       0,     0,   427,   974,   974,   949,     0,     0,  1036,   959,
     949,   585,     0,     0,     0,     0,    33,     0,     0,  1034,
       0,     0,   510,     0,   502,   433,   590,   596,   600,   518,
       0,     0,   386,   451,     0,     0,     0,   408,   461,   653,
       0,     0,   956,  1036,   958,     0,     0,     0,     0,   959,
     959,   950,     0,  1020,  1033,     0,     0,     0,     0,     0,
       0,     0,  1042,  1038,     0,   948,   947,   513,   601,   387,
       0,   406,   461,   404,   461,   407,   655,     0,  1037,   957,
     984,   987,   425,   428,     0,     0,  1016,  1024,  1002,   990,
    1035,  1040,  1041,  1043,  1039,   402,   461,   405,   403,   954,
       0,  1010,  1013,   401,     0,   955
};

/* YYPGOTO[NTERM-NUM].  */
static const yytype_int16 yypgoto[] =
{
   -1626, -1626, -1626, -1626, -1626, -1626, -1626,   588,  1361, -1626,
   -1626, -1626, -1626, -1626, -1626,  1451, -1626, -1626, -1626,   732,
     297, -1626,  1308, -1626, -1626,  1372, -1626, -1626, -1626,  -220,
      -1, -1626, -1626, -1626,  -219, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626,  1230, -1626, -1626,   -37,   -52,
   -1626, -1626, -1626,   598,   705,  -520,  -617,  -874, -1626, -1626,
   -1626, -1626, -1625, -1626, -1626,     2,  -201,  -285,  -523, -1626,
     250, -1626,  -645, -1485,  -771,  -116,  -527, -1626, -1626, -1626,
   -1626,  -628,     0, -1626, -1626, -1626, -1626, -1626,  -210,  -209,
    -207, -1626,  -206, -1626, -1626, -1626,  1481, -1626,   259, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626,  -451,  -199,  -135,   -65,   117, -1179,  -663, -1626,
    -738, -1626, -1626,  -528,   796, -1626, -1626, -1626, -1608, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,   763, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626,  -152,    15,  -115,    16,
     218, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,   470,
    -487,  -990, -1626,  -486,  -989, -1626,  -915,  -112,  -110, -1626,
    -625, -1523, -1626,  -445, -1626, -1626,  1439, -1626, -1626, -1626,
     963,  1175,   233, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626,  -769,  -222, -1626,   964, -1626, -1626, -1626,
    1169, -1626, -1626, -1626,  -339, -1626, -1626,  -463, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626,  -236, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626,   965,  -736,  -272,  -811,  -778, -1626, -1626, -1464,
   -1008, -1626, -1626, -1626, -1287,  -127, -1538, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626,   179,  -573, -1626, -1626,
   -1626,   701, -1626, -1626, -1626, -1626, -1626, -1626, -1626, -1626,
   -1626, -1626, -1626, -1626, -1626, -1626, -1213,  -826, -1626
};

/* YYDEFGOTO[NTERM-NUM].  */
static const yytype_int16 yydefgoto[] =
{
       0,     1,    17,   164,    58,   213,    18,   189,   205,  1729,
    1530,  1641,   820,   598,   170,   599,   109,    20,    21,    49,
      50,    51,    98,    22,    41,    42,   733,   734,  1460,  1461,
     665,   736,  1596,  1686,   737,   738,  1221,   739,   934,   740,
     741,   742,   743,  1454,   942,   206,   207,    37,    38,    39,
     228,    73,    74,    75,    76,    24,   470,   533,   305,   122,
      25,   179,   306,   180,   219,   471,   159,   955,  1232,   746,
     534,   747,   833,   650,   822,  1185,   600,  1058,  1639,  1059,
    1640,   749,   601,   750,   776,  1005,  1609,   602,   751,   752,
     753,   754,   755,   756,   757,   703,   758,   974,  1466,  1226,
     759,   603,  1019,  1622,  1020,  1623,  1022,  1624,   604,  1010,
    1615,   605,   834,  1663,   606,  1376,  1377,  1093,   957,   607,
     995,  1223,   608,   887,  1233,   761,   609,   610,  1085,   611,
    1361,  1736,  1362,  1793,   612,  1140,  1572,   613,   835,  1554,
    1796,  1556,  1797,  1670,  1838,   615,   527,  1477,  1604,  1274,
    1276,  1002,   540,   998,   772,  1694,  1766,   528,   529,   530,
     905,   906,   516,   907,   908,   517,  1076,   927,   928,  1698,
     630,   487,   328,   329,   225,   321,    85,   131,    27,   185,
     474,    99,   100,   210,   101,    28,    55,   125,   182,    29,
     316,   538,   535,   996,   476,   223,   224,    83,   128,   478,
      30,   183,   318,   929,   616,   315,   404,   405,  1174,   662,
     244,   406,   898,  1576,  1182,   891,   513,   407,   631,  1422,
     910,  1581,   636,  1427,   632,  1423,   633,  1424,   635,  1426,
     639,  1431,   640,  1578,   641,  1433,   642,  1579,   643,  1435,
     644,  1580,   645,  1437,   646,  1439,   668,    31,   105,   215,
     414,   669,    32,   106,   216,   415,   673,    33,   104,   214,
     515,   917,   617,   839,  1822,   840,  1044,  1813,  1814,  1815,
    1045,  1057,  1340,  1334,  1329,  1524,  1284,   618,  1003,  1607,
    1004,  1608,  1029,  1628,  1026,  1626,  1046,   823,   619,  1027,
    1627,  1047,   620,  1290,  1705,  1291,  1706,  1292,  1707,  1014,
    1619,  1024,  1625,   817,   824,   621,  1783,  1066,   622
};

/* YYTABLE[YYPACT[STATE-NUM]] -- What to do in state STATE-NUM.  If
   positive, shift that token.  If negative, reduce the rule whose
   number is the opposite.  If YYTABLE_NINF, syntax error.  */
static const yytype_int16 yytable[] =
{
      23,   885,   886,   816,   911,   408,   760,   748,  1071,    54,
     967,   745,  1077,  1079,  1201,    66,    77,  1017,    78,   403,
     770,   472,   626,   900,   320,   902,  1176,   904,  1178,   666,
    1180,   671,  1090,   229,   541,  1050,  1325,  1307,  1514,  1456,
    1309,  1037,  1337,  1048,  -155,  1052,   782,   651,    34,    35,
     146,   661,  1063,  1317,    94,  1091,  1038,  1335,  1341,  -895,
    1038,   172,  1067,  1348,   132,   133,  1350,   958,   959,  1765,
      77,    77,    77,  -902,    59,  1043,   767,  1043,  1692,  1451,
      60,  1533,    40,  -909,   531,  1188,   844,   936,  1716,    95,
       2,    64,   108,  -511,  1475,   653,  1678,     3,   226,   156,
     952,   161,   836,   748,   326,    64,   855,   745,   627,   857,
     858,   811,   813,   701,    77,    77,    77,    77,   628,  1363,
       4,   836,     5,    65,     6,   857,   858,   327,  1792,  -895,
       7,  1507,    84,   184,  -895,   845,   846,    65,  1363,  1073,
       8,  1810,    88,  -902,   838,   918,     9,  1073,  -902,   114,
     115,   116,  -895,  -909,   532,  1728,   702,  1536,  -909,   211,
     227,  1767,  1768,  -511,  1364,  1203,  -902,  1762,  -511,   479,
      10,    13,   783,   784,   322,   629,  -909,   667,   672,  1779,
    1780,   779,  1811,  1476,   221,  1837,  -511,    86,   748,  1294,
     323,    56,   745,    14,   836,  1283,   878,   879,    52,  1305,
     326,   748,  1308,   596,   954,   745,  1075,    64,  1224,   514,
     157,  1363,   878,   879,  1075,    87,  1081,   245,   246,  1324,
      53,    11,    12,   327,  1634,   171,   525,   325,   324,   157,
      13,   226,   158,    36,   842,  1819,  1820,    57,   525,    65,
    1092,   402,   652,   226,   134,   135,   413,   136,   137,   138,
     139,   158,    14,   140,   794,  1198,   141,  1147,    90,  1198,
    1198,   849,   850,   403,   937,  1198,    96,  1225,  1198,   855,
     785,   856,   857,   858,   859,  1365,  1591,    97,   843,   860,
     142,  1198,   768,  1198,    13,  1598,   117,   481,   102,   786,
     654,   526,   403,   227,   403,   708,   709,   143,  1073,  1351,
     144,  1492,    89,  1493,  1816,   227,    14,  1204,   655,   403,
     403,   118,  1228,  1511,   656,  1826,  1073,   473,    87,  1073,
     477,   543,   544,  1215,  1016,    15,  1074,   919,    52,  1646,
      87,    93,   922,   744,   160,  1015,    16,   766,  1030,   771,
     624,   550,   238,   480,    92,  1025,  1723,   552,  1028,   117,
      53,  1366,   403,   403,  1323,  1854,  1855,   218,   748,   878,
     879,   220,   745,   625,  1198,  1075,  1073,  1199,  1371,   239,
    1200,  1073,  1661,   107,  1271,  1318,  1074,  1367,  1372,  1543,
     108,  1790,   108,  1075,   559,   560,  1075,   149,   150,   113,
     151,  1331,  1089,    52,  1332,   889,   890,   892,  1206,   894,
     895,   502,  1206,   899,  1368,   901,   975,   903,   748,   403,
     403,   403,   745,   403,   403,    53,  1373,   403,  1599,   403,
      52,   403,  1333,   403,   748,  1402,   194,   195,   745,  1482,
    1144,   484,   939,  1075,   485,  1374,  1218,   486,  1075,    13,
    1375,   949,    53,  1537,   114,  1601,   116,   562,   563,    13,
     748,   748,   748,   748,   748,   748,   748,   748,   748,   748,
     748,    14,   748,   748,   748,   748,   748,   748,   920,    13,
    1481,    14,   923,   537,    13,   539,  1378,   664,   596,   954,
    1473,   514,  1344,  1487,  1205,   402,    13,  1214,    64,  1632,
     119,    14,  1349,  1326,  1327,  1206,    14,  1488,    43,  1551,
    1275,   514,  1633,   764,  1553,   574,   575,   576,    14,  1206,
     503,  1784,  1636,  1785,   402,  1190,   402,  1787,  1788,   925,
      65,  1328,    52,    44,    45,    46,  1657,   704,   706,  1227,
     588,   402,   402,   735,  1587,   765,  1668,   504,   505,   769,
    1278,  1279,   926,  1510,    53,   775,   243,   402,   780,   120,
    -837,  1293,  1206,  1170,    47,  1282,  1299,  1300,  1520,  1302,
    1447,  1304,   594,  1306,    48,   403,  1468,  1469,  1470,  1184,
      79,    80,    64,    81,   402,   402,  1834,    13,  1551,   403,
      13,  1081,   121,  1448,   147,  1043,  1082,   670,  1513,  1599,
     838,    59,  1323,    97,   956,   956,   956,    60,   838,    14,
    1043,    82,    14,  1552,    65,   664,   196,   197,   664,   198,
     199,   200,   201,   966,  1600,   202,  1181,  1738,   141,  1647,
    1001,  1323,    13,  1097,  1101,   884,  1206,   966,   152,  1083,
     506,   402,   402,   402,   507,   402,   402,    13,  1115,   402,
    1110,   402,   203,   402,    14,   402,  1747,   514,  1202,  1206,
     705,  1167,   503,  1675,  1206,    67,  1141,  1111,  1210,    14,
    1323,   916,   204,   155,    43,   664,  1323,  1654,   110,   111,
     112,   165,    13,  1183,  1186,  1219,  1677,  1296,  1220,   504,
     505,  1721,  1193,   648,    68,  1194,   166,  1869,   403,    44,
      45,    46,   787,  1875,    14,  1438,   403,   167,  1440,   403,
     664,   508,   649,  1464,   168,   509,  1691,  1310,   510,   486,
     503,   788,   173,   174,   175,   176,  1192,   795,  1684,    91,
      47,    13,   945,   511,   409,  1620,   157,   319,   403,   512,
      48,   536,   961,   962,    52,   181,   796,   504,   505,   410,
     169,   845,   846,    14,   411,  1541,   412,   798,   158,   968,
     969,   970,   971,   966,   972,    13,    53,    69,    13,   976,
    1338,  1331,   537,  1339,   123,   915,   799,   157,    77,  1280,
     124,   208,   506,  1357,  1289,   627,   507,    14,   126,  1007,
      14,   403,   403,   403,   127,   628,    70,   402,   403,   158,
    1358,  1008,   403,    64,  1391,  1268,    95,   403,   403,  1396,
     403,   402,   403,   966,   403,   403,  1521,   836,  1656,  1522,
    1009,  1392,  1523,    13,  1760,   129,  1397,   503,   966,   212,
    1791,   130,  1186,  1186,  1363,    65,    13,  1491,   153,   154,
     506,  1674,   162,  1497,   507,    14,   403,   403,   163,  1592,
     956,  1084,   629,   508,   504,   505,  1442,   509,    14,   217,
     510,   114,  1457,  1683,  1428,   190,   191,   192,   230,   231,
      71,   193,  1429,  1458,  1459,   511,  1509,   849,   850,    72,
     177,   512,   114,   115,   116,   855,   178,   856,   857,   858,
     859,   237,  1272,   222,  1519,   860,  1635,  1166,  1273,    13,
    1526,    13,  1206,   186,   187,  1060,  1061,  1531,  1540,  1532,
    1389,   508,    13,   956,   240,   509,  1638,  1455,   510,  1643,
     402,    14,  1206,    14,  1191,  1206,   242,   664,   402,   664,
    1644,   402,  1452,   511,    14,  1441,  1206,  1504,  1761,   512,
     664,   486,  1559,   241,  1425,   760,   748,   506,  1506,  1777,
     745,   507,  1345,  1346,  1569,  1732,    13,    13,   403,  1574,
     402,  1206,  1825,   875,   876,   877,    13,   514,    13,   243,
     403,  1168,   467,  1449,   317,   878,   879,  1222,    14,    14,
    1184,   468,   514,   330,   664,   664,  1171,   403,    14,   475,
      14,  1688,  1527,  1528,   664,   469,   664,  1849,   482,    13,
     483,   514,  1611,   514,  1617,  1172,  1269,  1175,   514,   488,
    1588,  1277,  1177,   402,   402,   402,  1442,  1442,   508,   489,
     402,    14,   509,   966,   402,   510,   490,   664,   492,   402,
     402,   491,   402,   493,   402,  1618,   402,   402,   496,   514,
     511,  1812,  1812,  1179,   514,   497,   512,   514,  1480,  1821,
     233,   234,   235,  1812,  1821,   494,   236,   687,   688,   689,
     690,   691,   692,   693,   694,   498,   514,  1631,   402,   402,
    1490,   499,   500,  1776,   501,  1726,   695,  1764,   403,   403,
    1730,   518,   519,   514,   403,  1847,   696,  1743,    44,    45,
      46,   966,  1645,  1812,  1812,   514,   697,   698,   699,  1798,
    1629,  1664,   596,   954,   956,   956,   956,   520,   521,   966,
     522,   966,   523,   966,   524,   966,   623,   966,   542,   966,
     637,   966,   638,   966,   700,   966,   659,   966,   674,   966,
     707,   773,   966,   774,   966,   307,   966,   789,   966,   308,
     966,   841,   966,   781,  1874,   792,  1807,  1805,  1806,   403,
     186,   187,   188,   309,   310,   790,  1612,  1404,   311,   312,
     313,   314,   791,   793,  1184,   675,   676,   677,   678,   679,
     680,   681,   682,   230,   231,   232,  1054,  1055,  1056,   794,
     402,   797,  1593,  1430,   930,   931,   932,  1841,  1843,  1840,
      16,   800,   402,   801,   683,    61,    62,    63,   503,   804,
     818,   805,   806,   807,   684,   685,   686,   808,   809,   402,
     819,   881,   883,   897,   882,   670,  1582,   896,   921,   912,
     944,   946,  1865,   950,   964,   504,   505,  1589,   965,   973,
     403,  1000,  1006,  1011,  1012,  1013,  1064,  1065,  1763,  1068,
    1070,   403,  1069,   845,   846,  1602,  1072,   748,  1080,  1078,
    1108,   745,  1146,   975,  1169,   614,  1173,  1187,  1196,   403,
    1197,  1206,  1207,  1209,   634,  1211,  1212,  1213,  1217,  1270,
    1275,  1287,  1597,  1778,   647,  1323,  1330,  1343,  1662,  1297,
    1472,  1356,  1359,  1515,   658,  1360,  1379,  1369,   748,   748,
    1381,  1370,   745,   745,  1399,  1380,  1453,  1382,  1383,  1384,
     402,   402,  1446,   845,   846,  1432,   402,   762,  1804,  1434,
    1436,   937,  1394,  1682,  1395,  1465,  1400,  1471,   506,  1685,
    1443,   627,   507,   748,  1485,  1483,  1484,   745,  1546,  1496,
    1666,   628,  1495,  1502,  1505,  1508,  1518,  1525,   802,   803,
    1542,  1535,   403,  1547,   403,  1548,  1549,  1550,  1561,   815,
    1562,  1564,  1570,  1575,  1577,  1585,   503,  1586,  1603,  1205,
    1613,   815,   826,   827,   828,   829,   830,  1610,  1637,   849,
     850,   402,  1642,  1614,  1629,  1658,  1655,   855,  1660,  1680,
     857,   858,   859,   504,   505,   649,  1689,   860,   629,   508,
    1702,  1690,  1703,   509,  1699,  1700,   510,  1709,  1715,  1708,
    1710,  1714,  1717,   888,  1737,  1718,  1770,  1739,  1782,  1662,
    1786,   511,  1771,  1828,  1773,  1774,  1775,   512,  1062,  1794,
    1830,  1799,  1823,  1831,  1832,  1829,  1824,   847,   848,   849,
     850,   851,   914,  1848,   852,   853,   854,   855,  1850,   856,
     857,   858,   859,  1833,  1744,  1861,  1851,   860,  1856,   861,
     862,  1862,   402,  1583,  1863,  1857,  1858,   145,   403,  1859,
    1864,  1871,    19,   402,   845,   846,   966,   878,   879,  1870,
     209,   148,   735,   924,  1872,  1751,   506,  1754,   331,   403,
     507,   402,  1463,   999,   933,  1803,  1755,  1756,   938,  1757,
    1758,   941,    26,   943,  1467,  1750,  1659,  1545,   948,  1605,
    1695,   953,  1474,  1606,  1696,   960,  1697,   103,   763,   963,
     870,   871,   872,   873,   874,   875,   876,   877,  1827,  1725,
    1517,   777,   778,     0,  1051,     0,   495,   878,   879,     0,
       0,     0,     0,     0,     0,  1846,     0,   997,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   508,     0,   403,
       0,   509,     0,  1478,   510,     0,     0,     0,     0,     0,
       0,   815,  1018,     0,   402,  1021,   402,  1023,     0,   511,
       0,     0,     0,     0,     0,   512,     0,  1031,  1032,  1033,
    1034,  1035,  1036,     0,  1042,     0,  1042,     0,     0,     0,
     849,   850,     0,     0,     0,     0,     0,     0,   855,     0,
     856,   857,   858,   859,     0,  1687,     0,     0,   860,     0,
       0,  1693,     0,     0,     0,     0,     0,     0,     0,     0,
    1102,  1103,     0,     0,  1104,  1105,  1106,  1107,     0,  1109,
       0,  1112,  1113,  1114,  1116,  1117,  1118,  1119,  1120,  1121,
    1123,  1124,  1125,  1126,  1127,  1128,  1129,  1130,  1131,  1132,
    1133,     0,  1142,     0,     0,  1145,     0,   503,  1148,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   873,   874,   875,   876,   877,     0,
     402,     0,     0,   966,   504,   505,     0,     0,   878,   879,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     503,   402,     0,     0,     0,     0,     0,     0,   938,     0,
       0,     0,     0,  1208,     0,     0,     0,   966,     0,   966,
       0,     0,     0,     0,  1216,     0,     0,   504,   505,     0,
       0,     0,     0,     0,     0,   845,   846,     0,     0,     0,
       0,   966,     0,     0,     0,     0,  1084,     0,     0,     0,
    1234,  1236,  1238,  1240,  1242,  1244,  1246,  1248,  1250,  1252,
    1254,  1255,  1257,  1259,  1261,  1263,  1265,  1267,     0,     0,
       0,   402,     0,     0,  1809,     0,     0,   506,     0,     0,
    1286,   507,  1288,     0,  1235,  1237,  1239,  1241,  1243,  1245,
    1247,  1249,  1251,  1253,     0,  1256,  1258,  1260,  1262,  1264,
    1266,     0,     0,  1084,     0,     0,     0,     0,     0,     0,
       0,     0,   826,  1320,     0,     0,     0,  1845,    13,     0,
     506,     0,     0,     0,   507,     0,  1342,     0,   815,     0,
       0,     0,     0,     0,  1347,     0,     0,     0,   815,     0,
      14,     0,     0,  1352,     0,  1353,   664,  1354,   508,  1355,
       0,  1867,   509,  1868,  1295,   510,     0,     0,     0,   847,
     848,   849,   850,   851,   845,   846,   852,   853,   854,   855,
     511,   856,   857,   858,   859,  1873,   512,     0,     0,   860,
       0,   861,   862,     0,     0,     0,     0,   863,     0,   865,
       0,   508,     0,     0,   -81,   509,     0,  1479,   510,     0,
       0,     0,     0,     0,     0,   845,   846,     0,  1393,     0,
       0,     0,  1398,   511,     0,     0,     0,     0,     0,   512,
       0,     0,  1405,  1406,  1407,  1408,  1409,  1410,  1411,  1412,
    1413,  1414,  1415,  1416,  1417,  1418,  1419,  1420,  1421,     0,
     868,   869,   870,   871,   872,   873,   874,   875,   876,   877,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   878,
     879,     0,     0,  1444,     0,     0,     0,     0,     0,  1445,
       0,     0,     0,     0,  1450,     0,     0,     0,     0,  1352,
       0,     0,     0,     0,     0,     0,     0,     0,   847,   848,
     849,   850,   851,     0,  1462,   852,   853,   854,   855,     0,
     856,   857,   858,   859,     0,     0,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,   977,   978,   979,   980,   981,   982,   983,   984,   847,
     848,   849,   850,   851,   985,   986,   852,   853,   854,   855,
     987,   856,   857,   858,   859,     0,     0,     0,     0,   860,
     988,   861,   862,   989,   990,     0,  1595,   863,   864,   865,
     991,   992,   993,   866,     0,   845,   846,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,     0,     0,     0,  1512,     0,     0,     0,     0,
       0,     0,     0,  1516,  1042,     0,     0,   994,   867,     0,
     868,   869,   870,   871,   872,   873,   874,   875,   876,   877,
     845,   846,     0,     0,     0,     0,     0,     0,     0,   878,
     879,     0,  1538,  1539,   596,   954,     0,     0,     0,     0,
    1352,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,  1555,     0,  1557,     0,  1560,   845,   846,
       0,     0,     0,  1563,     0,     0,     0,  1566,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   847,
     848,   849,   850,   851,   503,     0,   852,   853,   854,   855,
       0,   856,   857,   858,   859,     0,     0,     0,     0,   860,
       0,   861,   862,     0,     0,     0,     0,   863,   864,   865,
       0,   504,   505,   866,     0,     0,     0,  1590,     0,     0,
       0,     0,     0,  1594,     0,     0,   762,     0,     0,     0,
       0,     0,     0,     0,   847,   848,   849,   850,   851,     0,
       0,   852,   853,   854,   855,     0,   856,   857,   858,   859,
       0,     0,     0,     0,   860,     0,   861,   862,   867,   815,
     868,   869,   870,   871,   872,   873,   874,   875,   876,   877,
       0,     0,   847,   848,   849,   850,     0,     0,     0,   878,
     879,     0,   855,     0,   856,   857,   858,   859,     0,     0,
       0,     0,   860,     0,   861,   862,     0,     0,  1648,  1649,
    1650,   845,   846,     0,   506,     0,     0,     0,   507,     0,
       0,     0,     0,     0,     0,   868,   869,   870,   871,   872,
     873,   874,   875,   876,   877,  1671,     0,  1672,     0,     0,
       0,     0,     0,  1676,   878,   879,     0,     0,   845,   846,
       0,     0,     0,     0,     0,     0,     0,     0,  1679,     0,
    1681,     0,     0,     0,     0,     0,     0,     0,   873,   874,
     875,   876,   877,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   878,   879,  1701,   508,     0,  1704,     0,   509,
       0,  1494,   510,     0,     0,  1711,  1712,  1713,     0,     0,
       0,     0,  1720,     0,     0,  1722,     0,   511,  1724,     0,
       0,   815,  1727,   512,     0,     0,   815,  1731,     0,  1733,
    1734,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,  1741,   847,   848,   849,   850,   851,
       0,     0,   852,   853,   854,   855,     0,   856,   857,   858,
     859,     0,     0,     0,     0,   860,     0,   861,   862,  1759,
       0,     0,     0,   863,   864,   865,     0,     0,     0,   866,
       0,     0,   847,   848,   849,   850,   851,     0,     0,   852,
     853,   854,   855,   815,   856,   857,   858,   859,     0,     0,
       0,     0,   860,     0,   861,   862,     0,     0,     0,     0,
     863,   864,   865,     0,     0,  1789,   866,     0,     0,     0,
       0,     0,     0,  1795,   867,     0,   868,   869,   870,   871,
     872,   873,   874,   875,   876,   877,  1802,     0,     0,     0,
       0,     0,     0,     0,     0,   878,   879,  1808,     0,     0,
     596,   954,     0,  1817,  1818,     0,     0,     0,     0,     0,
       0,   867,     0,   868,   869,   870,   871,   872,   873,   874,
     875,   876,   877,  1835,  1836,     0,     0,     0,     0,     0,
       0,     0,   878,   879,  1839,     0,   880,     0,  1842,  1844,
     710,     0,     0,     0,   543,   544,     3,     0,   711,   712,
     713,     0,   714,     0,   545,   546,   547,   548,   549,     0,
       0,  1860,     0,     0,   550,   715,   551,   716,   717,     0,
     552,     0,     0,  1866,     0,     0,     0,   718,   553,   719,
       0,   720,     0,   721,   554,     0,     0,   555,     0,     8,
     556,   722,     0,   723,   557,     0,     0,   724,   725,     0,
       0,     0,     0,     0,   726,     0,     0,   559,   560,     0,
     338,   339,   340,     0,   342,   343,   344,   345,   346,   561,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,     0,   360,   361,   362,     0,     0,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     562,   563,   727,   728,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   565,   566,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   729,   730,   731,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   567,
     568,   569,   570,   571,     0,   572,     0,   573,   574,   575,
     576,     0,   157,    13,   577,   578,     0,   579,   580,   581,
     582,   583,   584,    65,   732,   586,   587,     0,     0,     0,
       0,     0,     0,   588,   158,    14,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     589,   590,   591,     0,    15,     0,     0,   592,   593,     0,
       0,   543,   544,     0,     0,   594,     0,   595,     0,   596,
     597,   545,   546,   547,   548,   549,     0,     0,     0,     0,
       0,   550,     0,   551,     0,     0,     0,   552,     0,   503,
       0,     0,     0,     0,     0,   553,     0,     0,     0,     0,
       0,   554,     0,     0,   555,     0,     0,   556,     0,  1038,
       0,   557,     0,     0,     0,     0,   504,   505,     0,     0,
       0,   558,     0,     0,   559,   560,     0,   338,   339,   340,
       0,   342,   343,   344,   345,   346,   561,   348,   349,   350,
     351,   352,   353,   354,   355,   356,   357,   358,     0,   360,
     361,   362,     0,     0,   365,   366,   367,   368,   369,   370,
     371,   372,   373,   374,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   562,   563,   564,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   565,   566,     0,     0,     0,     0,   506,
       0,     0,     0,   507,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   567,   568,   569,   570,
     571,     0,   572,   836,   573,   574,   575,   576,     0,     0,
       0,   577,   578,     0,   579,   580,   581,   582,   583,   584,
     837,   585,   586,   587,     0,     0,     0,     0,     0,     0,
     588,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     508,     0,     0,     0,   509,     0,     0,  1039,   590,   591,
       0,    15,     0,     0,   592,   593,     0,     0,     0,   543,
     544,     0,  1040,     0,  1041,     0,   596,   597,   512,   545,
     546,   547,   548,   549,     0,     0,     0,     0,     0,   550,
       0,   551,     0,     0,     0,   552,     0,   503,     0,     0,
       0,     0,     0,   553,     0,     0,     0,     0,     0,   554,
       0,     0,   555,     0,     0,   556,     0,     0,     0,   557,
       0,     0,     0,     0,   504,   505,     0,     0,     0,   558,
       0,     0,   559,   560,     0,   338,   339,   340,     0,   342,
     343,   344,   345,   346,   561,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,     0,   360,   361,   362,
       0,     0,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   562,   563,   564,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   565,   566,     0,     0,     0,     0,   506,     0,     0,
       0,   507,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   567,   568,   569,   570,   571,     0,
     572,   836,   573,   574,   575,   576,     0,     0,     0,   577,
     578,     0,   579,   580,   581,   582,   583,   584,   837,   585,
     586,   587,     0,     0,     0,     0,     0,     0,   588,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   508,     0,
       0,     0,   509,     0,     0,  1039,   590,   591,     0,    15,
       0,     0,   592,   593,     0,     0,     0,   543,   544,     0,
    1040,     0,  1049,     0,   596,   597,   512,   545,   546,   547,
     548,   549,     0,     0,     0,     0,     0,   550,     0,   551,
       0,     0,     0,   552,     0,   653,     0,     0,     0,     0,
       0,   553,     0,     0,     0,     0,     0,   554,     0,     0,
     555,     0,     0,   556,     0,     0,     0,   557,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   558,     0,     0,
     559,   560,     0,   338,   339,   340,     0,   342,   343,   344,
     345,   346,   561,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,     0,   360,   361,   362,     0,     0,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   562,   563,   564,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   565,
     566,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   567,   568,   569,   570,   571,     0,   572,     0,
     573,   574,   575,   576,     0,     0,     0,   577,   578,   825,
     579,   580,   581,   582,   583,   584,    65,   585,   586,   587,
       0,     0,     0,     0,     0,     0,   588,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     654,     0,     0,   589,   590,   591,     0,    15,     0,     0,
     592,   593,     0,     0,     0,   543,   544,     0,  1319,     0,
     595,     0,   596,   597,   656,   545,   546,   547,   548,   549,
       0,     0,     0,     0,     0,   550,     0,   551,     0,     0,
       0,   552,     0,     0,     0,     0,     0,     0,     0,   553,
       0,     0,     0,     0,     0,   554,     0,     0,   555,     0,
       0,   556,     0,     0,     0,   557,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   558,     0,     0,   559,   560,
       0,   338,   339,   340,     0,   342,   343,   344,   345,   346,
     561,   348,   349,   350,   351,   352,   353,   354,   355,   356,
     357,   358,     0,   360,   361,   362,     0,     0,   365,   366,
     367,   368,   369,   370,   371,   372,   373,   374,   375,   376,
     377,   378,   379,   380,   381,   382,   383,   384,   385,   386,
     387,   388,   389,   390,   391,   392,   393,   394,   395,   396,
     397,   562,   563,   727,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   565,   566,     0,
       0,     0,     0,     0,     0,     0,   935,     0,     0,     0,
       0,     0,   729,   730,   731,     0,     0,     0,     0,     0,
       0,     0,    64,     0,     0,     0,     0,     0,     0,     0,
     567,   568,   569,   570,   571,     0,   572,     0,   573,   574,
     575,   576,     0,     0,     0,   577,   578,     0,   579,   580,
     581,   582,   583,   584,    65,   585,   586,   587,     0,     0,
       0,     0,     0,     0,   588,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   589,   590,   591,     0,    15,     0,     0,   592,   593,
       0,     0,   543,   544,     0,     0,   594,     0,   595,     0,
     596,   597,   545,   546,   547,   548,   549,     0,     0,     0,
       0,     0,   550,     0,   551,     0,     0,     0,   552,     0,
       0,     0,     0,     0,     0,     0,   553,     0,     0,     0,
       0,     0,   554,     0,     0,   555,     0,     0,   556,     0,
       0,     0,   557,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   558,     0,     0,   559,   560,     0,   338,   339,
     340,     0,   342,   343,   344,   345,   346,   561,   348,   349,
     350,   351,   352,   353,   354,   355,   356,   357,   358,     0,
     360,   361,   362,     0,     0,   365,   366,   367,   368,   369,
     370,   371,   372,   373,   374,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   562,   563,
     727,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   565,   566,     0,     0,     0,     0,
       0,     0,     0,   951,     0,     0,     0,     0,     0,   729,
     730,   731,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   567,   568,   569,
     570,   571,     0,   572,     0,   573,   574,   575,   576,     0,
       0,     0,   577,   578,     0,   579,   580,   581,   582,   583,
     584,    65,   585,   586,   587,     0,     0,     0,     0,     0,
       0,   588,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   589,   590,
     591,     0,    15,     0,     0,   592,   593,     0,     0,   543,
     544,     0,     0,   594,     0,   595,     0,   596,   597,   545,
     546,   547,   548,   549,     0,     0,     0,     0,     0,   550,
    1752,   551,   716,     0,     0,   552,     0,     0,     0,     0,
       0,     0,     0,   553,     0,     0,     0,     0,     0,   554,
       0,     0,   555,     0,     0,   556,   722,     0,     0,   557,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   558,
       0,     0,   559,   560,     0,   338,   339,   340,     0,   342,
     343,   344,   345,   346,   561,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,     0,   360,   361,   362,
       0,     0,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   562,   563,   564,  1753,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   565,   566,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   567,   568,   569,   570,   571,     0,
     572,     0,   573,   574,   575,   576,     0,     0,     0,   577,
     578,     0,   579,   580,   581,   582,   583,   584,    65,   585,
     586,   587,     0,     0,     0,     0,     0,     0,   588,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   589,   590,   591,     0,    15,
       0,     0,   592,   593,     0,     0,   543,   544,     0,     0,
     594,     0,   595,     0,   596,   597,   545,   546,   547,   548,
     549,     0,     0,     0,     0,     0,   550,     0,   551,     0,
       0,     0,   552,     0,     0,     0,     0,     0,     0,     0,
     553,     0,     0,     0,     0,     0,   554,     0,     0,   555,
       0,     0,   556,     0,     0,     0,   557,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   558,     0,     0,   559,
     560,     0,   338,   339,   340,     0,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   562,   563,   727,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   565,   566,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   729,   730,   731,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   567,   568,   569,   570,   571,     0,   572,     0,   573,
     574,   575,   576,     0,     0,     0,   577,   578,     0,   579,
     580,   581,   582,   583,   584,    65,   585,   586,   587,     0,
       0,     0,     0,     0,     0,   588,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   589,   590,   591,     0,    15,     0,     0,   592,
     593,     0,     0,   543,   544,     0,     0,   594,     0,   595,
       0,   596,   597,   545,   546,   547,   548,   549,     0,     0,
       0,     0,     0,   550,     0,   551,     0,     0,     0,   552,
       0,     0,     0,     0,     0,     0,     0,   553,     0,     0,
       0,     0,     0,   554,     0,     0,   555,     0,     0,   556,
       0,     0,     0,   557,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   558,     0,     0,   559,   560,  1086,   338,
     339,   340,     0,   342,   343,   344,   345,   346,   561,   348,
     349,   350,   351,   352,   353,   354,   355,   356,   357,   358,
       0,   360,   361,   362,     0,     0,   365,   366,   367,   368,
     369,   370,   371,   372,   373,   374,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   562,
     563,   564,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   565,   566,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   567,   568,
     569,   570,   571,     0,   572,   836,   573,   574,   575,   576,
       0,     0,     0,   577,   578,     0,   579,   580,   581,   582,
     583,   584,   837,   585,   586,   587,     0,     0,     0,     0,
       0,     0,   588,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   589,
     590,   591,     0,    15,     0,     0,   592,   593,     0,     0,
     543,   544,     0,     0,  1087,     0,   595,  1088,   596,   597,
     545,   546,   547,   548,   549,     0,     0,     0,     0,     0,
     550,     0,   551,     0,     0,   503,   552,     0,     0,     0,
       0,     0,     0,     0,   553,     0,     0,     0,     0,     0,
     554,     0,     0,   555,     0,     0,   556,     0,     0,     0,
     557,     0,   504,   505,     0,     0,     0,     0,     0,     0,
     558,     0,     0,   559,   560,     0,   338,   339,   340,     0,
     342,   343,   344,   345,   346,   561,   348,   349,   350,   351,
     352,   353,   354,   355,   356,   357,   358,     0,   360,   361,
     362,     0,     0,   365,   366,   367,   368,   369,   370,   371,
     372,   373,   374,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   562,   563,   727,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   565,   566,     0,   506,     0,     0,     0,   507,
       0,     0,     0,     0,     0,     0,     0,  1229,  1230,  1231,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   567,   568,   569,   570,   571,
     503,   572,     0,   573,   574,   575,   576,     0,     0,     0,
     577,   578,     0,   579,   580,   581,   582,   583,   584,    65,
     585,   586,   587,     0,     0,     0,     0,   504,   505,   588,
       0,     0,     0,     0,     0,     0,   508,     0,     0,     0,
     509,     0,  1498,   510,     0,     0,   589,   590,   591,     0,
      15,     0,     0,   592,   593,     0,     0,     0,   511,   543,
     544,   594,     0,   595,   512,   596,   597,   831,     0,   545,
     546,   547,   548,   549,     0,     0,     0,     0,     0,   550,
       0,   551,     0,     0,   503,   552,     0,     0,     0,     0,
       0,     0,     0,   553,     0,     0,     0,     0,     0,   554,
       0,     0,   555,   832,     0,   556,     0,     0,     0,   557,
       0,   504,   505,     0,     0,     0,     0,     0,     0,   558,
     506,     0,   559,   560,   507,   338,   339,   340,     0,   342,
     343,   344,   345,   346,   561,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,     0,   360,   361,   362,
       0,     0,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   562,   563,   564,     0,     0,
       0,   508,     0,     0,     0,   509,     0,  1499,   510,     0,
       0,   565,   566,     0,   506,     0,     0,     0,   507,     0,
       0,     0,     0,   511,     0,     0,     0,     0,     0,   512,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   567,   568,   569,   570,   571,   503,
     572,     0,   573,   574,   575,   576,     0,     0,     0,   577,
     578,     0,   579,   580,   581,   582,   583,   584,    65,   585,
     586,   587,     0,     0,     0,     0,   504,   505,   588,     0,
       0,     0,     0,     0,     0,   508,     0,     0,     0,   509,
       0,  1500,   510,     0,     0,   589,   590,   591,     0,    15,
       0,     0,   592,   593,     0,     0,     0,   511,   543,   544,
     594,   657,   595,   512,   596,   597,   831,     0,   545,   546,
     547,   548,   549,     0,     0,     0,     0,     0,   550,     0,
     551,     0,     0,   503,   552,     0,     0,     0,     0,     0,
       0,     0,   553,     0,     0,     0,     0,     0,   554,     0,
       0,   555,   832,     0,   556,     0,     0,     0,   557,     0,
     504,   505,     0,     0,     0,     0,     0,     0,   558,   506,
       0,   559,   560,   507,   338,   339,   340,     0,   342,   343,
     344,   345,   346,   561,   348,   349,   350,   351,   352,   353,
     354,   355,   356,   357,   358,     0,   360,   361,   362,     0,
       0,   365,   366,   367,   368,   369,   370,   371,   372,   373,
     374,   375,   376,   377,   378,   379,   380,   381,   382,   383,
     384,   385,   386,   387,   388,   389,   390,   391,   392,   393,
     394,   395,   396,   397,   562,   563,   564,     0,     0,     0,
     508,     0,     0,     0,   509,     0,  1501,   510,     0,     0,
     565,   566,     0,   506,     0,     0,     0,   507,     0,     0,
       0,     0,   511,     0,     0,     0,     0,     0,   512,     0,
       0,     0,     0,     0,     0,    64,     0,     0,     0,     0,
       0,     0,     0,   567,   568,   569,   570,   571,   503,   572,
     836,   573,   574,   575,   576,     0,     0,     0,   577,   578,
       0,   579,   580,   581,   582,   583,   584,   837,   585,   586,
     587,     0,     0,     0,     0,   504,   505,   588,     0,     0,
       0,     0,     0,     0,   508,     0,     0,     0,   509,     0,
    1503,   510,     0,     0,   589,   590,   591,     0,    15,     0,
       0,   592,   593,     0,     0,     0,   511,   543,   544,   594,
       0,   595,   512,   596,   597,   831,     0,   545,   546,   547,
     548,   549,     0,     0,     0,     0,     0,   550,     0,   551,
       0,     0,   503,   552,     0,     0,     0,     0,     0,     0,
       0,   553,     0,     0,     0,     0,     0,   554,     0,     0,
     555,   832,     0,   556,     0,     0,     0,   557,     0,   504,
     505,     0,     0,     0,     0,     0,     0,   558,   506,     0,
     559,   560,   507,   338,   339,   340,     0,   342,   343,   344,
     345,   346,   561,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,     0,   360,   361,   362,     0,     0,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   562,   563,   564,     0,     0,     0,   508,
       0,     0,     0,   509,     0,  1616,   510,     0,     0,   565,
     566,     0,   506,     0,     0,     0,   507,     0,     0,     0,
       0,   511,     0,     0,     0,     0,     0,   512,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   567,   568,   569,   570,   571,   503,   572,     0,
     573,   574,   575,   576,     0,     0,     0,   577,   578,     0,
     579,   580,   581,   582,   583,   584,    65,   585,   586,   587,
       0,     0,     0,     0,   504,   505,   588,     0,     0,     0,
       0,     0,     0,   508,     0,     0,     0,   509,     0,  1621,
     510,     0,     0,   589,   590,   591,     0,    15,     0,     0,
     592,   593,     0,     0,     0,   511,   543,   544,   594,   912,
     595,   512,   596,   597,   831,     0,   545,   546,   547,   548,
     549,     0,     0,     0,     0,     0,   550,     0,   551,     0,
       0,     0,   552,     0,     0,     0,     0,     0,     0,     0,
     553,     0,     0,     0,     0,     0,   554,     0,     0,   555,
     832,     0,   556,     0,     0,     0,   557,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   558,   506,     0,   559,
     560,   507,   338,   339,   340,     0,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   562,   563,   564,     0,     0,     0,   508,     0,
       0,     0,   509,     0,  1653,   510,     0,     0,   565,   566,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     511,     0,     0,     0,     0,     0,   512,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   567,   568,   569,   570,   571,     0,   572,     0,   573,
     574,   575,   576,     0,     0,     0,   577,   578,     0,   579,
     580,   581,   582,   583,   584,    65,   585,   586,   587,     0,
       0,     0,     0,     0,     0,   588,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   589,   590,   591,     0,    15,     0,     0,   592,
     593,     0,     0,   543,   544,     0,     0,   594,     0,   595,
       0,   596,   597,   545,   546,   547,   548,   549,     0,     0,
       0,     0,     0,   550,     0,   551,     0,     0,     0,   552,
       0,     0,     0,     0,     0,     0,     0,   553,     0,     0,
       0,     0,     0,   554,     0,     0,   555,     0,     0,   556,
       0,     0,     0,   557,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   558,     0,     0,   559,   560,  1281,   338,
     339,   340,     0,   342,   343,   344,   345,   346,   561,   348,
     349,   350,   351,   352,   353,   354,   355,   356,   357,   358,
       0,   360,   361,   362,     0,     0,   365,   366,   367,   368,
     369,   370,   371,   372,   373,   374,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   562,
     563,   564,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   565,   566,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   567,   568,
     569,   570,   571,     0,   572,   836,   573,   574,   575,   576,
       0,     0,     0,   577,   578,     0,   579,   580,   581,   582,
     583,   584,   837,   585,   586,   587,     0,     0,     0,     0,
       0,     0,   588,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   589,
     590,   591,     0,    15,     0,     0,   592,   593,     0,     0,
     543,   544,     0,     0,   594,     0,   595,     0,   596,   597,
     545,   546,   547,   548,   549,     0,     0,     0,     0,     0,
     550,     0,   551,     0,     0,     0,   552,     0,     0,     0,
       0,     0,     0,     0,   553,     0,     0,     0,     0,     0,
     554,     0,     0,   555,     0,     0,   556,     0,     0,     0,
     557,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     558,     0,     0,   559,   560,     0,   338,   339,   340,     0,
     342,   343,   344,   345,   346,   561,   348,   349,   350,   351,
     352,   353,   354,   355,   356,   357,   358,     0,   360,   361,
     362,     0,     0,   365,   366,   367,   368,   369,   370,   371,
     372,   373,   374,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   562,   563,   564,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   565,   566,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   567,   568,   569,   570,   571,
       0,   572,   836,   573,   574,   575,   576,     0,     0,     0,
     577,   578,     0,   579,   580,   581,   582,   583,   584,   837,
     585,   586,   587,     0,     0,     0,     0,     0,     0,   588,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   589,   590,   591,     0,
      15,     0,     0,   592,   593,     0,     0,   543,   544,     0,
       0,   594,     0,   595,  1321,   596,   597,   545,   546,   547,
     548,   549,     0,     0,     0,     0,     0,   550,     0,   551,
       0,     0,     0,   552,     0,     0,     0,     0,     0,     0,
       0,   553,     0,     0,     0,     0,     0,   554,     0,     0,
     555,     0,     0,   556,     0,     0,     0,   557,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   558,     0,     0,
     559,   560,     0,   338,   339,   340,     0,   342,   343,   344,
     345,   346,   561,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,     0,   360,   361,   362,     0,     0,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   562,   563,   564,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   565,
     566,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   567,   568,   569,   570,   571,     0,   572,   836,
     573,   574,   575,   576,     0,     0,     0,   577,   578,     0,
     579,   580,   581,   582,   583,   584,   837,   585,   586,   587,
       0,     0,     0,     0,     0,     0,   588,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   589,   590,   591,     0,    15,     0,     0,
     592,   593,     0,     0,   543,   544,     0,     0,   594,     0,
     595,  1336,   596,   597,   545,   546,   547,   548,   549,     0,
       0,     0,     0,     0,   550,     0,   551,     0,     0,   503,
     552,     0,     0,     0,     0,     0,     0,     0,   553,     0,
       0,     0,     0,     0,   554,     0,     0,   555,     0,     0,
     556,     0,     0,     0,   557,     0,   504,   505,     0,     0,
       0,     0,     0,     0,   558,     0,     0,   559,   560,     0,
     338,   339,   340,     0,   342,   343,   344,   345,   346,   561,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,     0,   360,   361,   362,     0,     0,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     562,   563,   564,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   565,   566,     0,   506,
       0,     0,     0,   507,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   567,
     568,   569,   570,   571,     0,   572,     0,   573,   574,   575,
     576,     0,     0,     0,   577,   578,     0,   579,   580,   581,
     582,   583,   584,    65,   585,   586,   587,     0,     0,     0,
       0,     0,     0,   588,     0,     0,     0,     0,     0,     0,
     508,     0,     0,     0,   509,     0,  1742,   510,     0,     0,
     589,   590,   591,     0,    15,     0,     0,   592,   593,     0,
       0,     0,   511,   543,   544,   594,   657,   595,   512,   596,
     597,   814,     0,   545,   546,   547,   548,   549,     0,     0,
       0,     0,     0,   550,     0,   551,     0,     0,     0,   552,
       0,     0,     0,     0,     0,     0,     0,   553,     0,     0,
       0,     0,     0,   554,     0,     0,   555,     0,     0,   556,
       0,     0,     0,   557,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   558,     0,     0,   559,   560,     0,   338,
     339,   340,     0,   342,   343,   344,   345,   346,   561,   348,
     349,   350,   351,   352,   353,   354,   355,   356,   357,   358,
       0,   360,   361,   362,     0,     0,   365,   366,   367,   368,
     369,   370,   371,   372,   373,   374,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   562,
     563,   564,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   565,   566,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   567,   568,
     569,   570,   571,     0,   572,     0,   573,   574,   575,   576,
       0,     0,     0,   577,   578,     0,   579,   580,   581,   582,
     583,   584,    65,   585,   586,   587,     0,     0,     0,     0,
       0,     0,   588,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   589,
     590,   591,     0,    15,     0,     0,   592,   593,     0,     0,
       0,     0,   543,   544,   594,     0,   595,     0,   596,   597,
     821,     0,   545,   546,   547,   548,   549,     0,     0,     0,
       0,     0,   550,     0,   551,     0,     0,     0,   552,     0,
       0,     0,     0,     0,     0,     0,   553,     0,     0,     0,
       0,     0,   554,     0,     0,   555,     0,     0,   556,     0,
       0,     0,   557,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   558,     0,     0,   559,   560,     0,   338,   339,
     340,     0,   342,   343,   344,   345,   346,   561,   348,   349,
     350,   351,   352,   353,   354,   355,   356,   357,   358,     0,
     360,   361,   362,     0,     0,   365,   366,   367,   368,   369,
     370,   371,   372,   373,   374,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   562,   563,
     564,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   565,   566,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   567,   568,   569,
     570,   571,     0,   572,     0,   573,   574,   575,   576,     0,
       0,     0,   577,   578,     0,   579,   580,   581,   582,   583,
     584,    65,   585,   586,   587,     0,     0,     0,     0,     0,
       0,   588,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   589,   590,
     591,     0,    15,     0,     0,   592,   593,     0,     0,   543,
     544,     0,     0,   594,     0,   595,     0,   596,   597,   545,
     546,   547,   548,   549,     0,     0,     0,     0,     0,   550,
       0,   551,     0,     0,     0,   552,     0,     0,     0,     0,
       0,     0,     0,   553,     0,     0,     0,     0,     0,   554,
       0,     0,   555,     0,     0,   556,     0,     0,     0,   557,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   558,
       0,     0,   559,   560,     0,   338,   339,   340,     0,   342,
     343,   344,   345,   346,   561,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,     0,   360,   361,   362,
       0,     0,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   562,   563,   564,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   565,   566,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   567,   568,   569,   570,   571,     0,
     572,     0,   573,   574,   575,   576,     0,     0,     0,   577,
     578,   825,   579,   580,   581,   582,   583,   584,    65,   585,
     586,   587,     0,     0,     0,     0,     0,     0,   588,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   589,   590,   591,     0,    15,
       0,     0,   592,   593,     0,     0,   543,   544,     0,     0,
     594,     0,   595,     0,   596,   597,   545,   546,   547,   548,
     549,     0,     0,     0,     0,     0,   550,     0,   551,     0,
       0,     0,   552,     0,     0,     0,     0,     0,     0,     0,
     553,     0,     0,     0,     0,     0,   554,     0,     0,   555,
       0,     0,   556,     0,     0,     0,   557,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   558,     0,     0,   559,
     560,     0,   338,   339,   340,     0,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   562,   563,   564,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   565,   566,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   567,   568,   569,   570,   571,     0,   572,   836,   573,
     574,   575,   576,     0,     0,     0,   577,   578,     0,   579,
     580,   581,   582,   583,   584,   837,   585,   586,   587,     0,
       0,     0,     0,     0,     0,   588,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   589,   590,   591,     0,    15,     0,     0,   592,
     593,     0,     0,   543,   544,     0,     0,   594,     0,   595,
       0,   596,   597,   545,   546,   547,   548,   549,     0,     0,
       0,     0,     0,   550,     0,   551,     0,     0,     0,   552,
       0,     0,     0,     0,     0,     0,     0,   553,     0,     0,
       0,     0,     0,   554,     0,     0,   555,     0,     0,   556,
       0,     0,     0,   557,     0,     0,     0,     0,     0,   940,
       0,     0,     0,   558,     0,     0,   559,   560,     0,   338,
     339,   340,     0,   342,   343,   344,   345,   346,   561,   348,
     349,   350,   351,   352,   353,   354,   355,   356,   357,   358,
       0,   360,   361,   362,     0,     0,   365,   366,   367,   368,
     369,   370,   371,   372,   373,   374,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   562,
     563,   564,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   565,   566,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   567,   568,
     569,   570,   571,     0,   572,     0,   573,   574,   575,   576,
       0,     0,     0,   577,   578,     0,   579,   580,   581,   582,
     583,   584,    65,   585,   586,   587,     0,     0,     0,     0,
       0,     0,   588,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   589,
     590,   591,     0,    15,     0,     0,   592,   593,     0,     0,
     543,   544,     0,     0,   594,     0,   595,     0,   596,   597,
     545,   546,   547,   548,   549,     0,     0,     0,     0,     0,
     550,     0,   551,     0,     0,     0,   552,     0,     0,     0,
       0,     0,     0,     0,   553,     0,     0,     0,     0,     0,
     554,     0,     0,   555,     0,     0,   556,     0,     0,     0,
     557,     0,     0,   947,     0,     0,     0,     0,     0,     0,
     558,     0,     0,   559,   560,     0,   338,   339,   340,     0,
     342,   343,   344,   345,   346,   561,   348,   349,   350,   351,
     352,   353,   354,   355,   356,   357,   358,     0,   360,   361,
     362,     0,     0,   365,   366,   367,   368,   369,   370,   371,
     372,   373,   374,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   562,   563,   564,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   565,   566,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   567,   568,   569,   570,   571,
       0,   572,     0,   573,   574,   575,   576,     0,     0,     0,
     577,   578,     0,   579,   580,   581,   582,   583,   584,    65,
     585,   586,   587,     0,     0,     0,     0,     0,     0,   588,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   589,   590,   591,     0,
      15,     0,     0,   592,   593,     0,     0,   543,   544,     0,
       0,   594,     0,   595,     0,   596,   597,   545,   546,   547,
     548,   549,     0,     0,     0,     0,     0,   550,     0,   551,
       0,     0,     0,   552,     0,     0,     0,     0,     0,     0,
       0,   553,     0,     0,     0,     0,     0,   554,     0,     0,
     555,     0,     0,   556,     0,     0,     0,   557,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   558,     0,     0,
     559,   560,     0,   338,   339,   340,     0,   342,   343,   344,
     345,   346,   561,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,     0,   360,   361,   362,     0,     0,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   562,   563,   564,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   565,
     566,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   567,   568,   569,   570,   571,     0,   572,     0,
     573,   574,   575,   576,     0,     0,     0,   577,   578,     0,
     579,   580,   581,   582,   583,   584,    65,   585,   586,   587,
       0,     0,     0,     0,     0,     0,   588,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   818,     0,   589,   590,   591,     0,    15,     0,     0,
     592,   593,     0,     0,   543,   544,     0,     0,   594,     0,
     595,     0,   596,   597,   545,   546,   547,   548,   549,     0,
       0,  1122,     0,     0,   550,     0,   551,     0,     0,     0,
     552,     0,     0,     0,     0,     0,     0,     0,   553,     0,
       0,     0,     0,     0,   554,     0,     0,   555,     0,     0,
     556,     0,     0,     0,   557,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   558,     0,     0,   559,   560,     0,
     338,   339,   340,     0,   342,   343,   344,   345,   346,   561,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,     0,   360,   361,   362,     0,     0,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     562,   563,   564,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   565,   566,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   567,
     568,   569,   570,   571,     0,   572,     0,   573,   574,   575,
     576,     0,     0,     0,   577,   578,     0,   579,   580,   581,
     582,   583,   584,    65,   585,   586,   587,     0,     0,     0,
       0,     0,     0,   588,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     589,   590,   591,     0,    15,     0,     0,   592,   593,     0,
       0,   543,   544,     0,     0,   594,     0,   595,     0,   596,
     597,   545,   546,   547,   548,   549,     0,     0,     0,     0,
       0,   550,     0,   551,     0,     0,     0,   552,     0,     0,
       0,     0,     0,     0,     0,   553,     0,     0,     0,     0,
       0,   554,     0,     0,   555,     0,     0,   556,     0,     0,
       0,   557,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   558,     0,     0,   559,   560,     0,   338,   339,   340,
       0,   342,   343,   344,   345,   346,   561,   348,   349,   350,
     351,   352,   353,   354,   355,   356,   357,   358,     0,   360,
     361,   362,     0,     0,   365,   366,   367,   368,   369,   370,
     371,   372,   373,   374,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   562,   563,   564,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   565,   566,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   567,   568,   569,   570,
     571,     0,   572,     0,   573,   574,   575,   576,     0,     0,
       0,   577,   578,     0,   579,   580,   581,   582,   583,   584,
      65,   585,   586,   587,     0,     0,     0,     0,     0,     0,
     588,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   589,   590,   591,
       0,    15,     0,     0,   592,   593,     0,     0,   543,   544,
       0,     0,   594,     0,   595,  1143,   596,   597,   545,   546,
     547,   548,   549,     0,     0,     0,     0,     0,   550,     0,
     551,     0,     0,     0,   552,     0,     0,     0,     0,     0,
       0,     0,   553,     0,     0,     0,     0,     0,   554,     0,
       0,   555,     0,     0,   556,     0,     0,     0,   557,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   558,     0,
       0,   559,   560,     0,   338,   339,   340,     0,   342,   343,
     344,   345,   346,   561,   348,   349,   350,   351,   352,   353,
     354,   355,   356,   357,   358,     0,   360,   361,   362,     0,
       0,   365,   366,   367,   368,   369,   370,   371,   372,   373,
     374,   375,   376,   377,   378,   379,   380,   381,   382,   383,
     384,   385,   386,   387,   388,   389,   390,   391,   392,   393,
     394,   395,   396,   397,   562,   563,   564,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     565,   566,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    64,     0,     0,     0,     0,
       0,     0,     0,   567,   568,   569,   570,   571,     0,   572,
       0,   573,   574,   575,   576,     0,     0,     0,   577,   578,
       0,   579,   580,   581,   582,   583,   584,    65,   585,   586,
     587,     0,     0,     0,     0,     0,     0,   588,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,  1285,     0,   589,   590,   591,     0,    15,     0,
       0,   592,   593,     0,     0,   543,   544,     0,     0,   594,
       0,   595,     0,   596,   597,   545,   546,   547,   548,   549,
       0,     0,     0,     0,     0,   550,     0,   551,     0,     0,
       0,   552,     0,     0,     0,     0,     0,     0,     0,   553,
       0,     0,     0,     0,     0,   554,     0,     0,   555,     0,
       0,   556,     0,     0,     0,   557,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   558,     0,     0,   559,   560,
       0,   338,   339,   340,     0,   342,   343,   344,   345,   346,
     561,   348,   349,   350,   351,   352,   353,   354,   355,   356,
     357,   358,     0,   360,   361,   362,     0,     0,   365,   366,
     367,   368,   369,   370,   371,   372,   373,   374,   375,   376,
     377,   378,   379,   380,   381,   382,   383,   384,   385,   386,
     387,   388,   389,   390,   391,   392,   393,   394,   395,   396,
     397,   562,   563,   564,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   565,   566,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,    64,     0,     0,     0,     0,     0,     0,     0,
     567,   568,   569,   570,   571,     0,   572,     0,   573,   574,
     575,   576,     0,     0,     0,   577,   578,     0,   579,   580,
     581,   582,   583,   584,    65,   585,   586,   587,     0,     0,
       0,     0,     0,     0,   588,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   589,   590,   591,     0,    15,     0,     0,   592,   593,
       0,     0,   543,   544,     0,     0,   594,     0,   595,  1558,
     596,   597,   545,   546,   547,   548,   549,     0,     0,     0,
       0,     0,   550,     0,   551,     0,     0,     0,   552,     0,
       0,     0,     0,     0,     0,     0,   553,     0,     0,     0,
       0,     0,   554,     0,     0,   555,     0,     0,   556,     0,
       0,     0,   557,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   558,     0,     0,   559,   560,     0,   338,   339,
     340,     0,   342,   343,   344,   345,   346,   561,   348,   349,
     350,   351,   352,   353,   354,   355,   356,   357,   358,     0,
     360,   361,   362,     0,     0,   365,   366,   367,   368,   369,
     370,   371,   372,   373,   374,   375,   376,   377,   378,   379,
     380,   381,   382,   383,   384,   385,   386,   387,   388,   389,
     390,   391,   392,   393,   394,   395,   396,   397,   562,   563,
     564,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   565,   566,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,    64,
       0,     0,     0,     0,     0,     0,     0,   567,   568,   569,
     570,   571,     0,   572,     0,   573,   574,   575,   576,     0,
       0,     0,   577,   578,     0,   579,   580,   581,   582,   583,
     584,    65,   585,   586,   587,     0,     0,     0,     0,     0,
       0,   588,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   589,   590,
     591,     0,    15,     0,     0,   592,   593,     0,     0,   543,
     544,     0,     0,  1567,     0,   595,  1568,   596,   597,   545,
     546,   547,   548,   549,     0,     0,     0,     0,     0,   550,
       0,   551,     0,     0,     0,   552,     0,     0,     0,     0,
       0,     0,     0,   553,     0,     0,     0,     0,     0,   554,
       0,     0,   555,     0,     0,   556,     0,     0,     0,   557,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   558,
       0,     0,   559,   560,     0,   338,   339,   340,     0,   342,
     343,   344,   345,   346,   561,   348,   349,   350,   351,   352,
     353,   354,   355,   356,   357,   358,     0,   360,   361,   362,
       0,     0,   365,   366,   367,   368,   369,   370,   371,   372,
     373,   374,   375,   376,   377,   378,   379,   380,   381,   382,
     383,   384,   385,   386,   387,   388,   389,   390,   391,   392,
     393,   394,   395,   396,   397,   562,   563,   564,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   565,   566,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    64,     0,     0,     0,
       0,     0,     0,     0,   567,   568,   569,   570,   571,     0,
     572,     0,   573,   574,   575,   576,     0,     0,     0,   577,
     578,     0,   579,   580,   581,   582,   583,   584,    65,   585,
     586,   587,     0,     0,     0,     0,     0,     0,   588,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   589,   590,   591,     0,    15,
       0,     0,   592,   593,     0,     0,   543,   544,     0,     0,
     594,     0,   595,  1573,   596,   597,   545,   546,   547,   548,
     549,     0,     0,     0,     0,     0,   550,     0,   551,     0,
       0,     0,   552,     0,     0,     0,     0,     0,     0,     0,
     553,     0,     0,     0,     0,     0,   554,     0,     0,   555,
       0,     0,   556,     0,     0,     0,   557,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   558,     0,     0,   559,
     560,     0,   338,   339,   340,     0,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   562,   563,   564,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   565,   566,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,   567,   568,   569,   570,   571,     0,   572,     0,   573,
     574,   575,   576,     0,     0,     0,   577,   578,     0,   579,
     580,   581,   582,   583,   584,    65,   585,   586,   587,     0,
       0,     0,     0,     0,     0,   588,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   589,   590,   591,     0,    15,     0,     0,   592,
     593,     0,     0,   543,   544,     0,     0,   594,     0,   595,
    1630,   596,   597,   545,   546,   547,   548,   549,     0,     0,
       0,     0,     0,   550,     0,   551,     0,     0,     0,   552,
       0,     0,     0,     0,     0,     0,     0,   553,     0,     0,
       0,     0,     0,   554,     0,     0,   555,     0,     0,   556,
       0,     0,     0,   557,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   558,     0,     0,   559,   560,     0,   338,
     339,   340,     0,   342,   343,   344,   345,   346,   561,   348,
     349,   350,   351,   352,   353,   354,   355,   356,   357,   358,
       0,   360,   361,   362,     0,     0,   365,   366,   367,   368,
     369,   370,   371,   372,   373,   374,   375,   376,   377,   378,
     379,   380,   381,   382,   383,   384,   385,   386,   387,   388,
     389,   390,   391,   392,   393,   394,   395,   396,   397,   562,
     563,   564,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   565,   566,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
      64,     0,     0,     0,     0,     0,     0,     0,   567,   568,
     569,   570,   571,     0,   572,     0,   573,   574,   575,   576,
       0,     0,     0,   577,   578,     0,   579,   580,   581,   582,
     583,   584,    65,   585,   586,   587,     0,     0,     0,     0,
       0,     0,   588,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   589,
     590,   591,     0,    15,     0,     0,   592,   593,     0,     0,
     543,   544,     0,     0,   594,     0,   595,  1719,   596,   597,
     545,   546,   547,   548,   549,     0,     0,     0,     0,     0,
     550,     0,   551,     0,     0,     0,   552,     0,     0,     0,
       0,     0,     0,     0,   553,     0,     0,     0,     0,     0,
     554,     0,     0,   555,     0,     0,   556,     0,     0,     0,
     557,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     558,     0,     0,   559,   560,     0,   338,   339,   340,     0,
     342,   343,   344,   345,   346,   561,   348,   349,   350,   351,
     352,   353,   354,   355,   356,   357,   358,     0,   360,   361,
     362,     0,     0,   365,   366,   367,   368,   369,   370,   371,
     372,   373,   374,   375,   376,   377,   378,   379,   380,   381,
     382,   383,   384,   385,   386,   387,   388,   389,   390,   391,
     392,   393,   394,   395,   396,   397,   562,   563,   564,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   565,   566,     0,     0,     0,     0,     0,     0,
       0,  1740,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,    64,     0,     0,
       0,     0,     0,     0,     0,   567,   568,   569,   570,   571,
       0,   572,     0,   573,   574,   575,   576,     0,     0,     0,
     577,   578,     0,   579,   580,   581,   582,   583,   584,    65,
     585,   586,   587,     0,     0,     0,     0,     0,     0,   588,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   589,   590,   591,     0,
      15,     0,     0,   592,   593,     0,     0,   543,   544,     0,
       0,   594,     0,   595,     0,   596,   597,   545,   546,   547,
     548,   549,     0,     0,     0,     0,     0,   550,     0,   551,
       0,     0,     0,   552,     0,     0,     0,     0,     0,     0,
       0,   553,     0,     0,     0,     0,     0,   554,     0,     0,
     555,     0,     0,   556,     0,     0,     0,   557,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   558,     0,     0,
     559,   560,     0,   338,   339,   340,     0,   342,   343,   344,
     345,   346,   561,   348,   349,   350,   351,   352,   353,   354,
     355,   356,   357,   358,     0,   360,   361,   362,     0,     0,
     365,   366,   367,   368,   369,   370,   371,   372,   373,   374,
     375,   376,   377,   378,   379,   380,   381,   382,   383,   384,
     385,   386,   387,   388,   389,   390,   391,   392,   393,   394,
     395,   396,   397,   562,   563,   564,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   565,
     566,     0,     0,     0,     0,     0,     0,     0,  1800,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,    64,     0,     0,     0,     0,     0,
       0,     0,   567,   568,   569,   570,   571,     0,   572,     0,
     573,   574,   575,   576,     0,     0,     0,   577,   578,     0,
     579,   580,   581,   582,   583,   584,    65,   585,   586,   587,
       0,     0,     0,     0,     0,     0,   588,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   589,   590,   591,     0,    15,     0,     0,
     592,   593,     0,     0,   543,   544,     0,     0,   594,     0,
     595,     0,   596,   597,   545,   546,   547,   548,   549,     0,
       0,     0,     0,     0,   550,     0,   551,     0,     0,     0,
     552,     0,     0,     0,     0,     0,     0,     0,   553,     0,
       0,     0,     0,     0,   554,     0,     0,   555,     0,     0,
     556,     0,     0,     0,   557,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   558,     0,     0,   559,   560,     0,
     338,   339,   340,     0,   342,   343,   344,   345,   346,   561,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,     0,   360,   361,   362,     0,     0,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     562,   563,   564,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   565,   566,     0,     0,
       0,     0,     0,     0,     0,  1801,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,   567,
     568,   569,   570,   571,     0,   572,     0,   573,   574,   575,
     576,     0,     0,     0,   577,   578,     0,   579,   580,   581,
     582,   583,   584,    65,   585,   586,   587,     0,     0,     0,
       0,     0,     0,   588,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     589,   590,   591,     0,    15,     0,     0,   592,   593,     0,
       0,   543,   544,     0,     0,   594,     0,   595,     0,   596,
     597,   545,   546,   547,   548,   549,     0,     0,     0,     0,
       0,   550,     0,   551,     0,     0,     0,   552,     0,     0,
       0,     0,     0,     0,     0,   553,     0,     0,     0,     0,
       0,   554,     0,     0,   555,     0,     0,   556,     0,     0,
       0,   557,     0,     0,     0,     0,     0,     0,     0,     0,
       0,   558,     0,     0,   559,   560,     0,   338,   339,   340,
       0,   342,   343,   344,   345,   346,   561,   348,   349,   350,
     351,   352,   353,   354,   355,   356,   357,   358,     0,   360,
     361,   362,     0,     0,   365,   366,   367,   368,   369,   370,
     371,   372,   373,   374,   375,   376,   377,   378,   379,   380,
     381,   382,   383,   384,   385,   386,   387,   388,   389,   390,
     391,   392,   393,   394,   395,   396,   397,   562,   563,   564,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   565,   566,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    64,     0,
       0,     0,     0,     0,     0,     0,   567,   568,   569,   570,
     571,     0,   572,     0,   573,   574,   575,   576,     0,     0,
       0,   577,   578,     0,   579,   580,   581,   582,   583,   584,
      65,   585,   586,   587,     0,     0,     0,     0,     0,     0,
     588,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   589,   590,   591,
       0,    15,     0,     0,   592,   593,     0,     0,   543,   544,
       0,     0,   594,     0,   595,     0,   596,   597,   545,   546,
     547,   548,   549,     0,     0,     0,     0,     0,   550,     0,
     551,     0,     0,     0,   552,     0,     0,     0,     0,     0,
       0,     0,   553,     0,     0,     0,     0,     0,   554,     0,
       0,   555,     0,     0,   556,     0,     0,     0,   557,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   558,     0,
       0,   559,   560,     0,   338,   339,   340,     0,   342,   343,
     344,   345,   346,   561,   348,   349,   350,   351,   352,   353,
     354,   355,   356,   357,   358,     0,   360,   361,   362,     0,
       0,   365,   366,   367,   368,   369,   370,   371,   372,   373,
     374,   375,   376,   377,   378,   379,   380,   381,   382,   383,
     384,   385,   386,   387,   388,   389,   390,   391,   392,   393,
     394,   395,   396,   397,   562,   563,   564,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     565,   566,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    64,     0,     0,     0,     0,
       0,     0,     0,   567,   568,   569,   570,   571,     0,   572,
       0,   573,   574,   575,   576,     0,     0,     0,   577,   578,
       0,   579,   580,   581,   582,   583,   584,    65,   585,   586,
     587,     0,   810,   845,   846,     0,     0,   588,   332,     0,
       0,     0,     0,     0,   333,     0,     0,     0,     0,     0,
     334,     0,     0,     0,   589,   590,   591,     0,    15,     0,
     335,   592,   593,     0,     0,     0,     0,     0,   336,  1544,
       0,   595,     0,   596,   597,     0,     0,     0,     0,     0,
       0,     0,     0,   337,     0,     0,     0,     0,     0,     0,
     338,   339,   340,   341,   342,   343,   344,   345,   346,   347,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,     0,     0,     0,     0,     0,   847,   848,   849,
     850,   851,     0,     0,   852,   853,   854,   855,     0,   856,
     857,   858,   859,     0,     0,     0,     0,   860,     0,   861,
     862,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   400,     0,     0,     0,     0,     0,
       0,     0,   812,   845,   846,     0,     0,     0,   332,     0,
       0,     0,     0,    65,   333,     0,     0,     0,     0,     0,
     334,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     335,   871,   872,   873,   874,   875,   876,   877,   336,     0,
       0,     0,     0,     0,     0,     0,     0,   878,   879,     0,
       0,     0,     0,   337,     0,     0,     0,     0,     0,   401,
     338,   339,   340,   341,   342,   343,   344,   345,   346,   347,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,     0,     0,     0,     0,     0,   847,   848,   849,
     850,   851,     0,     0,   852,     0,     0,   855,     0,   856,
     857,   858,   859,     0,     0,     0,     0,   860,     0,   861,
     862,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   400,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   332,     0,
       0,     0,     0,    65,   333,     0,     0,     0,     0,     0,
     334,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     335,   871,   872,   873,   874,   875,   876,   877,   336,     0,
       0,     0,     0,     0,     0,     0,     0,   878,   879,     0,
       0,     0,     0,   337,     0,     0,     0,     0,     0,   401,
     338,   339,   340,   341,   342,   343,   344,   345,   346,   347,
     348,   349,   350,   351,   352,   353,   354,   355,   356,   357,
     358,   359,   360,   361,   362,   363,   364,   365,   366,   367,
     368,   369,   370,   371,   372,   373,   374,   375,   376,   377,
     378,   379,   380,   381,   382,   383,   384,   385,   386,   387,
     388,   389,   390,   391,   392,   393,   394,   395,   396,   397,
     398,   399,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,    64,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   400,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     332,     0,     0,    65,     0,     0,   333,     0,     0,     0,
       0,     0,   334,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   335,     0,     0,     0,     0,     0,     0,     0,
     336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   337,     0,     0,     0,   401,
       0,   660,   338,   339,   340,   341,   342,   343,   344,   345,
     346,   347,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   400,     0,     0,     0,
       0,     0,     0,     0,     0,    13,     0,     0,     0,     0,
     332,     0,     0,     0,     0,   663,   333,     0,     0,     0,
       0,     0,   334,     0,     0,     0,     0,    14,     0,     0,
       0,     0,   335,   664,     0,     0,     0,     0,     0,     0,
     336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   337,     0,     0,     0,     0,
       0,   401,   338,   339,   340,   341,   342,   343,   344,   345,
     346,   347,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,    64,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,   400,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     332,     0,     0,   845,   846,    65,   333,     0,     0,     0,
       0,     0,   334,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   335,     0,     0,     0,     0,     0,     0,     0,
     336,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   337,     0,     0,     0,     0,
       0,   401,   338,   339,   340,   341,   342,   343,   344,   345,
     346,   347,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,   359,   360,   361,   362,   363,   364,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,   398,   399,     0,     0,     0,     0,     0,  1149,
    1150,  1151,  1152,  1153,  1154,  1155,  1156,   847,   848,   849,
     850,   851,  1157,  1158,   852,   853,   854,   855,  1159,   856,
     857,   858,   859,   845,   846,     0,     0,   860,   988,   861,
     862,  1160,  1161,    64,     0,   863,   864,   865,  1162,  1163,
    1164,   866,     0,     0,     0,     0,   400,     0,     0,     0,
       0,     0,     0,     0,     0,     0,    13,     0,   845,   846,
       0,     0,     0,     0,     0,   663,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,    14,     0,
       0,     0,     0,     0,     0,  1165,   867,     0,   868,   869,
     870,   871,   872,   873,   874,   875,   876,   877,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   878,   879,     0,
       0,   401,   596,   954,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1149,
    1150,  1151,  1152,  1153,  1154,  1155,  1156,   847,   848,   849,
     850,   851,  1157,  1158,   852,   853,   854,   855,  1159,   856,
     857,   858,   859,  -461,   845,   846,     0,   860,   988,   861,
     862,  1160,  1161,     0,     0,   863,   864,   865,  1162,  1163,
    1164,   866,   847,   848,   849,   850,   851,     0,     0,   852,
     853,   854,   855,     0,   856,   857,   858,   859,     0,   845,
     846,     0,   860,     0,   861,   862,     0,     0,     0,     0,
     863,   864,   865,     0,     0,     0,   866,     0,     0,     0,
       0,     0,     0,     0,     0,  1165,   867,     0,   868,   869,
     870,   871,   872,   873,   874,   875,   876,   877,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   878,   879,     0,
       0,     0,   596,   954,     0,     0,     0,     0,     0,     0,
       0,   867,     0,   868,   869,   870,   871,   872,   873,   874,
     875,   876,   877,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   878,   879,     0,     0,   893,     0,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,   909,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1195,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1298,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1301,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1303,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1311,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1312,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1313,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1314,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1315,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1316,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1403,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1486,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1489,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1534,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1584,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1651,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1652,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1665,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1667,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1669,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1673,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1735,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1745,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1746,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1748,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1749,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1769,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1772,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1781,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
       0,     0,  1852,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,  1853,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
     913,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,  1189,     0,     0,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,   845,   846,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,     0,
     852,   853,   854,   855,     0,   856,   857,   858,   859,   845,
     846,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
    1385,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,  1401,     0,     0,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,     0,     0,     0,     0,   860,     0,
     861,   862,   416,   417,     0,     0,   863,   864,   865,     0,
       0,     0,   866,   847,   848,   849,   850,   851,     0,   418,
     852,   853,   854,   855,     0,   856,   857,   858,   859,     0,
       0,     0,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,     0,     0,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   878,   879,
    1565,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,   845,   846,     0,     0,     0,     0,
       0,     0,     0,   878,   879,  1571,     0,     0,   419,   420,
     421,   422,   423,   424,   425,   426,   427,   428,   429,   430,
     431,   432,   433,   434,   435,   436,     0,     0,   437,   438,
     439,     0,     0,     0,     0,     0,     0,   440,   441,   442,
     443,   444,   845,   846,   445,   446,   447,   448,   449,   450,
     451,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   845,
     846,     0,     0,     0,     0,   452,     0,   453,   454,   455,
     456,   457,   458,   459,   460,   461,   462,     0,     0,   463,
     464,     0,     0,     0,     0,     0,   465,   466,   847,   848,
     849,   850,   851,     0,     0,   852,   853,   854,   855,     0,
     856,   857,   858,   859,     0,     0,     0,     0,   860,     0,
     861,   862,     0,     0,     0,     0,   863,   864,   865,     0,
       0,     0,   866,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,    52,   847,   848,   849,   850,
     851,     0,     0,   852,   853,   854,   855,     0,   856,   857,
     858,   859,     0,     0,   845,   846,   860,    53,   861,   862,
       0,     0,     0,     0,     0,     0,     0,   867,     0,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,   847,   848,   849,   850,   851,   878,   879,
     852,   853,   854,   855,     0,   856,   857,   858,   859,     0,
     845,   846,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,   864,   865,     0,     0,     0,   866,   869,   870,
     871,   872,   873,   874,   875,   876,   877,     0,     0,     0,
       0,     0,    13,     0,     0,     0,   878,   879,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   845,
     846,     0,     0,     0,    14,     0,     0,     0,     0,     0,
       0,     0,   867,     0,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,   847,   848,
     849,   850,   851,   878,   879,   852,   853,   854,   855,     0,
     856,   857,   858,   859,     0,   845,   846,     0,   860,     0,
     861,   862,     0,     0,  1053,     0,   863,   864,   865,     0,
       0,     0,   866,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   847,   848,   849,   850,   851,     0,
       0,   852,   853,   854,   855,     0,   856,   857,   858,   859,
       0,     0,     0,     0,   860,     0,   861,   862,     0,     0,
    1322,     0,   863,   864,   865,     0,     0,   867,   866,   868,
     869,   870,   871,   872,   873,   874,   875,   876,   877,     0,
       0,     0,     0,   847,   848,   849,   850,   851,   878,   879,
     852,   853,   854,   855,     0,   856,   857,   858,   859,     0,
     845,   846,     0,   860,     0,   861,   862,     0,     0,     0,
       0,   863,     0,   867,     0,   868,   869,   870,   871,   872,
     873,   874,   875,   876,   877,     0,     0,     0,     0,   847,
     848,   849,   850,   851,   878,   879,   852,   853,   854,   855,
       0,   856,   857,   858,   859,     0,     0,     0,     0,   860,
       0,   861,   862,     0,     0,     0,     0,   863,   864,   865,
       0,     0,     0,   866,   868,   869,   870,   871,   872,   873,
     874,   875,   876,   877,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   878,   879,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   845,   846,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,   867,  1390,
     868,   869,   870,   871,   872,   873,   874,   875,   876,   877,
       0,     0,     0,     0,   847,   848,   849,   850,   851,   878,
     879,   852,   853,   854,   855,     0,   856,   857,   858,   859,
       0,   845,   846,     0,   860,     0,   861,   862,     0,     0,
       0,     0,   863,   864,   865,     0,     0,     0,   866,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   867,  1529,   868,   869,   870,   871,   872,
     873,   874,   875,   876,   877,     0,     0,     0,     0,   847,
     848,   849,   850,   851,   878,   879,   852,   853,   854,   855,
       0,   856,   857,   858,   859,     0,   845,   846,     0,   860,
       0,   861,   862,     0,     0,     0,     0,   863,   864,   865,
       0,     0,     0,   866,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,   847,   848,   849,   850,   851,
       0,     0,   852,   853,   854,   855,     0,   856,   857,   858,
     859,     0,     0,     0,     0,   860,     0,   861,   862,     0,
    1782,     0,     0,   863,   864,   865,     0,     0,   867,   866,
     868,   869,   870,   871,   872,   873,   874,   875,   876,   877,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   878,
     879,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,   867,     0,   868,   869,   870,   871,
     872,   873,   874,   875,   876,   877,     0,     0,     0,     0,
     847,   848,   849,   850,   851,   878,   879,   852,   853,   854,
     855,     0,   856,   857,   858,   859,     0,     0,     0,     0,
     860,     0,   861,   862,     0,     0,     0,     0,   863,   864,
     865,     0,     0,     0,  -910,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1094,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   867,
       0,   868,   869,   870,   871,   872,   873,   874,   875,   876,
     877,     0,     0,     0,     0,     0,     0,     0,     0,     0,
     878,   879,   338,   339,   340,     0,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1098,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1095,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   338,   339,   340,  1096,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    1386,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1099,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   338,   339,   340,  1100,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,  1387,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   338,   339,   340,  1388,   342,   343,   344,   345,
     346,   561,   348,   349,   350,   351,   352,   353,   354,   355,
     356,   357,   358,     0,   360,   361,   362,     0,     0,   365,
     366,   367,   368,   369,   370,   371,   372,   373,   374,   375,
     376,   377,   378,   379,   380,   381,   382,   383,   384,   385,
     386,   387,   388,   389,   390,   391,   392,   393,   394,   395,
     396,   397,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,   247,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,  1134,
    1135,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,   248,
       0,   249,     0,   250,   251,   252,   253,   254,  1136,   255,
     256,   257,   258,   259,   260,   261,   262,   263,   264,   265,
       0,   266,   267,   268,     0,  1137,   269,   270,   271,   272,
     273,   274,   275,   276,   277,   278,   279,   280,   281,   282,
     283,   284,   285,   286,   287,   288,   289,   290,   291,   292,
     293,   294,   295,   296,   297,   298,   299,   300,   301,     0,
       0,     0,     0,     0,     0,     0,  1138,  1139,     0,     0,
       0,     0,     0,     0,     0,   302,   303,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
       0,     0,   304
};

static const yytype_int16 yycheck[] =
{
       1,   626,   630,   576,   649,   241,   534,   534,   834,     7,
     748,   534,   838,   839,   929,    15,    16,   788,    19,   241,
     540,   306,   485,   640,   225,   642,   900,   644,   902,   516,
     904,   517,   843,   185,   479,   813,  1044,  1027,  1325,  1218,
    1029,   810,  1050,   812,     8,   814,     5,    33,    19,    20,
      87,   514,   821,    20,    22,     4,    53,    20,    20,   155,
      53,   113,   831,    20,    15,    16,    20,   730,   731,  1694,
      70,    71,    72,   155,    57,   811,    40,   813,  1601,    20,
      63,    20,   195,   155,   155,   911,   606,   715,  1626,    57,
       0,   172,   172,   155,    46,    33,  1581,     7,   189,   100,
     728,   102,   187,   630,   181,   172,   155,   630,   156,   158,
     159,   574,   575,     7,   114,   115,   116,   117,   166,   204,
      30,   187,    32,   204,    34,   158,   159,   204,  1736,   225,
      40,  1310,    62,   131,   230,    21,    22,   204,   204,   156,
      50,  1766,   225,   225,   595,   225,    56,   156,   230,   173,
     174,   175,   248,   225,   225,  1640,    50,   166,   230,   160,
     251,  1699,  1700,   225,   249,   934,   248,  1690,   230,   321,
      80,   194,   131,   132,   226,   223,   248,   516,   517,  1717,
    1718,   248,   248,   135,   182,  1793,   248,   223,   715,  1015,
     227,   204,   715,   216,   187,  1006,   245,   246,   192,  1025,
     181,   728,  1028,   250,   251,   728,   223,   172,   189,   226,
     193,   204,   245,   246,   223,   222,   181,   215,   216,   216,
     214,   131,   132,   204,  1511,   249,   184,   228,   251,   193,
     194,   189,   215,   204,   204,  1773,  1774,   250,   184,   204,
     189,   241,   228,   189,   195,   196,   244,   198,   199,   200,
     201,   215,   216,   204,   248,   222,   207,   885,   234,   222,
     222,   147,   148,   485,   715,   222,   234,   248,   222,   155,
     229,   157,   158,   159,   160,  1086,  1455,   245,   248,   165,
     231,   222,   246,   222,   194,  1464,   222,   324,    55,   248,
     228,   249,   514,   251,   516,   531,   532,   248,   156,  1068,
     251,  1291,   222,  1292,  1768,   251,   216,   935,   246,   531,
     532,   247,   975,  1321,   252,  1779,   156,   315,   222,   156,
     318,     5,     6,   951,   787,   235,   166,   666,   192,   166,
     222,   234,   671,   534,   101,   786,   246,   538,   801,   540,
     181,    25,   222,   247,    47,   796,  1633,    31,   799,   222,
     214,  1087,   574,   575,   222,  1819,  1820,   249,   885,   245,
     246,   225,   885,   204,   222,   223,   156,   225,   156,   249,
     228,   156,   171,   204,   247,  1038,   166,   222,   166,   247,
     172,   166,   172,   223,    68,    69,   223,    90,    91,   248,
      93,   216,   843,   192,   219,   631,   632,   633,   222,   635,
     636,   401,   222,   639,   249,   641,   161,   643,   935,   631,
     632,   633,   935,   635,   636,   214,   204,   639,   222,   641,
     192,   643,   247,   645,   951,   249,    15,    16,   951,   249,
     881,   222,   717,   223,   225,   223,   956,   228,   223,   194,
     228,   726,   214,  1358,   173,   249,   175,   131,   132,   194,
     977,   978,   979,   980,   981,   982,   983,   984,   985,   986,
     987,   216,   989,   990,   991,   992,   993,   994,   669,   194,
    1281,   216,   673,   474,   194,   475,  1093,   222,   250,   251,
      47,   226,  1055,   216,   935,   485,   194,   950,   172,   216,
     136,   216,  1065,   219,   220,   222,   216,   230,   179,   222,
      67,   226,  1510,   223,  1378,   189,   190,   191,   216,   222,
      33,  1724,  1520,  1726,   514,   223,   516,  1730,  1731,   181,
     204,   247,   192,   204,   205,   206,   249,   528,   529,   974,
     214,   531,   532,   534,  1449,   536,   249,    60,    61,   540,
    1003,  1004,   204,  1321,   214,   229,   225,   547,   548,   136,
     229,  1014,   222,   892,   235,  1006,  1019,  1020,  1336,  1022,
     181,  1024,   246,  1026,   245,   787,  1229,  1230,  1231,   908,
       5,     6,   172,     8,   574,   575,  1789,   194,   222,   801,
     194,   181,   136,   204,   195,  1321,   186,   204,  1324,   222,
    1041,    57,   222,   245,   729,   730,   731,    63,  1049,   216,
    1336,    36,   216,   247,   204,   222,   195,   196,   222,   198,
     199,   200,   201,   748,   247,   204,   230,   247,   207,  1534,
     772,   222,   194,   845,   846,   626,   222,   762,   204,   229,
     153,   631,   632,   633,   157,   635,   636,   194,   860,   639,
     187,   641,   231,   643,   216,   645,   247,   226,   933,   222,
     222,   230,    33,   249,   222,    34,   878,   204,   943,   216,
     222,   662,   251,   204,   179,   222,   222,  1541,    70,    71,
      72,   204,   194,   230,   910,   960,   249,  1016,   963,    60,
      61,   249,   918,   229,    63,   921,   204,   249,   910,   204,
     205,   206,   229,   249,   216,  1182,   918,   204,  1184,   921,
     222,   224,   248,  1223,   204,   228,   225,   230,   231,   228,
      33,   248,   114,   115,   116,   117,   917,   229,  1592,   234,
     235,   194,   723,   246,    79,  1496,   193,   194,   950,   252,
     245,   204,   733,   734,   192,   204,   248,    60,    61,    94,
     208,    21,    22,   216,    99,  1362,   101,   229,   215,   750,
     751,   752,   753,   888,   755,   194,   214,   136,   194,   760,
     215,   216,   763,   218,    57,   204,   248,   193,   768,  1005,
      63,   251,   153,   187,  1010,   156,   157,   216,    57,   779,
     216,  1003,  1004,  1005,    63,   166,   165,   787,  1010,   215,
     204,   229,  1014,   172,   187,   996,    57,  1019,  1020,   187,
    1022,   801,  1024,   938,  1026,  1027,   215,   187,  1544,   218,
     248,   204,   221,   194,  1688,    57,   204,    33,   953,   239,
    1735,    63,  1058,  1059,   204,   204,   194,  1290,    96,    97,
     153,  1567,    57,  1296,   157,   216,  1058,  1059,    63,  1456,
     975,   841,   223,   224,    60,    61,  1185,   228,   216,   208,
     231,   173,    12,  1591,   222,   195,   196,   197,   208,   209,
     239,   201,   230,    23,    24,   246,  1317,   147,   148,   248,
      57,   252,   173,   174,   175,   155,    63,   157,   158,   159,
     160,   251,    57,   135,  1335,   165,   216,   888,    63,   194,
    1341,   194,   222,   208,   209,   210,   211,  1348,  1361,  1350,
    1122,   224,   194,  1038,   204,   228,   216,   230,   231,   216,
     910,   216,   222,   216,   915,   222,    66,   222,   918,   222,
     216,   921,  1207,   246,   216,   230,   222,   230,   225,   252,
     222,   228,  1383,   223,  1170,  1463,  1463,   153,   230,  1710,
    1463,   157,  1058,  1059,  1395,   216,   194,   194,  1170,  1400,
     950,   222,  1778,   233,   234,   235,   194,   226,   194,   225,
    1182,   230,    35,  1199,   204,   245,   246,   965,   216,   216,
    1309,    35,   226,   204,   222,   222,   230,  1199,   216,   225,
     216,  1598,   230,   230,   222,   248,   222,  1813,   248,   194,
      43,   226,   230,   226,   230,   230,   997,   230,   226,   229,
    1451,  1002,   230,  1003,  1004,  1005,  1345,  1346,   224,   229,
    1010,   216,   228,  1148,  1014,   231,   229,   222,   229,  1019,
    1020,   248,  1022,   229,  1024,   230,  1026,  1027,   229,   226,
     246,  1767,  1768,   230,   226,   229,   252,   226,   230,  1775,
     195,   196,   197,  1779,  1780,   248,   201,   137,   138,   139,
     140,   141,   142,   143,   144,   229,   226,  1508,  1058,  1059,
     230,   229,   229,  1708,   248,  1638,   156,  1692,  1290,  1291,
    1643,   204,   204,   226,  1296,  1811,   166,   230,   204,   205,
     206,  1216,  1533,  1819,  1820,   226,   176,   177,   178,   230,
     248,  1554,   250,   251,  1229,  1230,  1231,   204,   247,  1234,
      22,  1236,   204,  1238,   247,  1240,   204,  1242,   247,  1244,
     204,  1246,   229,  1248,   248,  1250,   246,  1252,   204,  1254,
     249,   229,  1257,   229,  1259,    75,  1261,   248,  1263,    79,
    1265,   251,  1267,   229,  1870,   248,  1764,  1762,  1763,  1361,
     208,   209,   210,    93,    94,   229,  1485,  1148,    98,    99,
     100,   101,   229,   229,  1493,   137,   138,   139,   140,   141,
     142,   143,   144,   208,   209,   210,   215,   216,   217,   248,
    1170,   229,  1457,  1174,   704,   705,   706,  1805,  1806,  1804,
     246,   229,  1182,   229,   166,    10,    11,    12,    33,   248,
     229,   248,   248,   248,   176,   177,   178,   248,   248,  1199,
     229,   248,    43,   230,   248,   204,  1442,   249,   225,   247,
     204,   195,  1840,   229,    10,    60,    61,  1453,    37,    66,
    1442,     8,   248,   229,   229,   229,   215,   222,  1691,    13,
     222,  1453,   247,    21,    22,  1471,   248,  1764,   249,   222,
     204,  1764,   204,   161,   230,   482,   204,   222,   248,  1471,
      43,   222,    14,   204,   491,   223,   225,   195,   251,   204,
      67,   204,  1463,  1714,   501,   222,   222,   215,  1553,   249,
    1271,   249,   248,   247,   511,   248,   229,   249,  1805,  1806,
     229,   248,  1805,  1806,     1,   248,   223,   248,   248,   248,
    1290,  1291,   204,    21,    22,   230,  1296,   534,  1761,   230,
     230,  1752,   248,  1588,   248,   204,   248,   223,   153,  1594,
     249,   156,   157,  1840,   204,   249,   249,  1840,   204,   248,
    1556,   166,   249,   249,   249,   248,   247,   247,   565,   566,
     249,   248,  1554,   204,  1556,   248,   204,   204,   229,   576,
     248,   248,   248,   204,   204,   248,    33,    43,    33,  1800,
     204,   588,   589,   590,   591,   592,   593,   249,   247,   147,
     148,  1361,   212,   248,   248,   204,   249,   155,   247,   204,
     158,   159,   160,    60,    61,   248,   204,   165,   223,   224,
     204,   247,   230,   228,   248,   248,   231,   249,    70,   248,
     248,   248,   248,   630,   230,   248,   230,   249,   216,  1684,
     208,   246,   248,    53,   248,   248,   248,   252,   820,   249,
     215,   249,   249,   215,   215,   247,   249,   145,   146,   147,
     148,   149,   659,   222,   152,   153,   154,   155,   249,   157,
     158,   159,   160,   247,  1670,   247,   249,   165,   249,   167,
     168,   247,  1442,  1444,   215,   249,   249,    86,  1670,   249,
     247,   249,     1,  1453,    21,    22,  1591,   245,   246,   248,
     152,    89,  1463,   700,   249,  1685,   153,  1686,   238,  1691,
     157,  1471,  1222,   768,   711,  1760,  1686,  1686,   715,  1686,
    1686,   718,     1,   720,  1225,  1684,  1551,  1370,   725,  1474,
    1605,   728,  1274,  1477,  1606,   732,  1606,    58,   535,   736,
     228,   229,   230,   231,   232,   233,   234,   235,  1780,  1636,
    1331,   547,   547,    -1,   813,    -1,   347,   245,   246,    -1,
      -1,    -1,    -1,    -1,    -1,  1810,    -1,   764,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,  1761,
      -1,   228,    -1,   230,   231,    -1,    -1,    -1,    -1,    -1,
      -1,   788,   789,    -1,  1554,   792,  1556,   794,    -1,   246,
      -1,    -1,    -1,    -1,    -1,   252,    -1,   804,   805,   806,
     807,   808,   809,    -1,   811,    -1,   813,    -1,    -1,    -1,
     147,   148,    -1,    -1,    -1,    -1,    -1,    -1,   155,    -1,
     157,   158,   159,   160,    -1,  1596,    -1,    -1,   165,    -1,
      -1,  1602,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     847,   848,    -1,    -1,   851,   852,   853,   854,    -1,   856,
      -1,   858,   859,   860,   861,   862,   863,   864,   865,   866,
     867,   868,   869,   870,   871,   872,   873,   874,   875,   876,
     877,    -1,   879,    -1,    -1,   882,    -1,    33,   885,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   231,   232,   233,   234,   235,    -1,
    1670,    -1,    -1,  1808,    60,    61,    -1,    -1,   245,   246,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      33,  1691,    -1,    -1,    -1,    -1,    -1,    -1,   935,    -1,
      -1,    -1,    -1,   940,    -1,    -1,    -1,  1842,    -1,  1844,
      -1,    -1,    -1,    -1,   951,    -1,    -1,    60,    61,    -1,
      -1,    -1,    -1,    -1,    -1,    21,    22,    -1,    -1,    -1,
      -1,  1866,    -1,    -1,    -1,    -1,  1736,    -1,    -1,    -1,
     977,   978,   979,   980,   981,   982,   983,   984,   985,   986,
     987,   988,   989,   990,   991,   992,   993,   994,    -1,    -1,
      -1,  1761,    -1,    -1,  1765,    -1,    -1,   153,    -1,    -1,
    1007,   157,  1009,    -1,   978,   979,   980,   981,   982,   983,
     984,   985,   986,   987,    -1,   989,   990,   991,   992,   993,
     994,    -1,    -1,  1793,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,  1039,  1040,    -1,    -1,    -1,  1808,   194,    -1,
     153,    -1,    -1,    -1,   157,    -1,  1053,    -1,  1055,    -1,
      -1,    -1,    -1,    -1,  1061,    -1,    -1,    -1,  1065,    -1,
     216,    -1,    -1,  1070,    -1,  1072,   222,  1074,   224,  1076,
      -1,  1842,   228,  1844,   230,   231,    -1,    -1,    -1,   145,
     146,   147,   148,   149,    21,    22,   152,   153,   154,   155,
     246,   157,   158,   159,   160,  1866,   252,    -1,    -1,   165,
      -1,   167,   168,    -1,    -1,    -1,    -1,   173,    -1,   175,
      -1,   224,    -1,    -1,    10,   228,    -1,   230,   231,    -1,
      -1,    -1,    -1,    -1,    -1,    21,    22,    -1,  1135,    -1,
      -1,    -1,  1139,   246,    -1,    -1,    -1,    -1,    -1,   252,
      -1,    -1,  1149,  1150,  1151,  1152,  1153,  1154,  1155,  1156,
    1157,  1158,  1159,  1160,  1161,  1162,  1163,  1164,  1165,    -1,
     226,   227,   228,   229,   230,   231,   232,   233,   234,   235,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,
     246,    -1,    -1,  1190,    -1,    -1,    -1,    -1,    -1,  1196,
      -1,    -1,    -1,    -1,  1201,    -1,    -1,    -1,    -1,  1206,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   145,   146,
     147,   148,   149,    -1,  1221,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,   137,   138,   139,   140,   141,   142,   143,   144,   145,
     146,   147,   148,   149,   150,   151,   152,   153,   154,   155,
     156,   157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,
     166,   167,   168,   169,   170,    -1,    12,   173,   174,   175,
     176,   177,   178,   179,    -1,    21,    22,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,    -1,    -1,    -1,  1322,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,  1330,  1331,    -1,    -1,   223,   224,    -1,
     226,   227,   228,   229,   230,   231,   232,   233,   234,   235,
      21,    22,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,
     246,    -1,  1359,  1360,   250,   251,    -1,    -1,    -1,    -1,
    1367,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,  1380,    -1,  1382,    -1,  1384,    21,    22,
      -1,    -1,    -1,  1390,    -1,    -1,    -1,  1394,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   145,
     146,   147,   148,   149,    33,    -1,   152,   153,   154,   155,
      -1,   157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,
      -1,   167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,
      -1,    60,    61,   179,    -1,    -1,    -1,  1454,    -1,    -1,
      -1,    -1,    -1,  1460,    -1,    -1,  1463,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   145,   146,   147,   148,   149,    -1,
      -1,   152,   153,   154,   155,    -1,   157,   158,   159,   160,
      -1,    -1,    -1,    -1,   165,    -1,   167,   168,   224,  1496,
     226,   227,   228,   229,   230,   231,   232,   233,   234,   235,
      -1,    -1,   145,   146,   147,   148,    -1,    -1,    -1,   245,
     246,    -1,   155,    -1,   157,   158,   159,   160,    -1,    -1,
      -1,    -1,   165,    -1,   167,   168,    -1,    -1,  1535,  1536,
    1537,    21,    22,    -1,   153,    -1,    -1,    -1,   157,    -1,
      -1,    -1,    -1,    -1,    -1,   226,   227,   228,   229,   230,
     231,   232,   233,   234,   235,  1562,    -1,  1564,    -1,    -1,
      -1,    -1,    -1,  1570,   245,   246,    -1,    -1,    21,    22,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,  1585,    -1,
    1587,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,
     233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   245,   246,  1611,   224,    -1,  1614,    -1,   228,
      -1,   230,   231,    -1,    -1,  1622,  1623,  1624,    -1,    -1,
      -1,    -1,  1629,    -1,    -1,  1632,    -1,   246,  1635,    -1,
      -1,  1638,  1639,   252,    -1,    -1,  1643,  1644,    -1,  1646,
    1647,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,  1661,   145,   146,   147,   148,   149,
      -1,    -1,   152,   153,   154,   155,    -1,   157,   158,   159,
     160,    -1,    -1,    -1,    -1,   165,    -1,   167,   168,  1686,
      -1,    -1,    -1,   173,   174,   175,    -1,    -1,    -1,   179,
      -1,    -1,   145,   146,   147,   148,   149,    -1,    -1,   152,
     153,   154,   155,  1710,   157,   158,   159,   160,    -1,    -1,
      -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,    -1,
     173,   174,   175,    -1,    -1,  1732,   179,    -1,    -1,    -1,
      -1,    -1,    -1,  1740,   224,    -1,   226,   227,   228,   229,
     230,   231,   232,   233,   234,   235,  1753,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   245,   246,  1764,    -1,    -1,
     250,   251,    -1,  1770,  1771,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,   226,   227,   228,   229,   230,   231,   232,
     233,   234,   235,  1790,  1791,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   245,   246,  1801,    -1,   249,    -1,  1805,  1806,
       1,    -1,    -1,    -1,     5,     6,     7,    -1,     9,    10,
      11,    -1,    13,    -1,    15,    16,    17,    18,    19,    -1,
      -1,  1828,    -1,    -1,    25,    26,    27,    28,    29,    -1,
      31,    -1,    -1,  1840,    -1,    -1,    -1,    38,    39,    40,
      -1,    42,    -1,    44,    45,    -1,    -1,    48,    -1,    50,
      51,    52,    -1,    54,    55,    -1,    -1,    58,    59,    -1,
      -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,   134,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   162,   163,   164,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,
     181,   182,   183,   184,    -1,   186,    -1,   188,   189,   190,
     191,    -1,   193,   194,   195,   196,    -1,   198,   199,   200,
     201,   202,   203,   204,   205,   206,   207,    -1,    -1,    -1,
      -1,    -1,    -1,   214,   215,   216,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     231,   232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,
      -1,     5,     6,    -1,    -1,   246,    -1,   248,    -1,   250,
     251,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
      -1,    25,    -1,    27,    -1,    -1,    -1,    31,    -1,    33,
      -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,
      -1,    45,    -1,    -1,    48,    -1,    -1,    51,    -1,    53,
      -1,    55,    -1,    -1,    -1,    -1,    60,    61,    -1,    -1,
      -1,    65,    -1,    -1,    68,    69,    -1,    71,    72,    73,
      -1,    75,    76,    77,    78,    79,    80,    81,    82,    83,
      84,    85,    86,    87,    88,    89,    90,    91,    -1,    93,
      94,    95,    -1,    -1,    98,    99,   100,   101,   102,   103,
     104,   105,   106,   107,   108,   109,   110,   111,   112,   113,
     114,   115,   116,   117,   118,   119,   120,   121,   122,   123,
     124,   125,   126,   127,   128,   129,   130,   131,   132,   133,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,   153,
      -1,    -1,    -1,   157,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,
     184,    -1,   186,   187,   188,   189,   190,   191,    -1,    -1,
      -1,   195,   196,    -1,   198,   199,   200,   201,   202,   203,
     204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,
     214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     224,    -1,    -1,    -1,   228,    -1,    -1,   231,   232,   233,
      -1,   235,    -1,    -1,   238,   239,    -1,    -1,    -1,     5,
       6,    -1,   246,    -1,   248,    -1,   250,   251,   252,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    -1,    31,    -1,    33,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    60,    61,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   147,   148,    -1,    -1,    -1,    -1,   153,    -1,    -1,
      -1,   157,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,
     186,   187,   188,   189,   190,   191,    -1,    -1,    -1,   195,
     196,    -1,   198,   199,   200,   201,   202,   203,   204,   205,
     206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,
      -1,    -1,   228,    -1,    -1,   231,   232,   233,    -1,   235,
      -1,    -1,   238,   239,    -1,    -1,    -1,     5,     6,    -1,
     246,    -1,   248,    -1,   250,   251,   252,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    -1,    31,    -1,    33,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    -1,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,    -1,    -1,
      68,    69,    -1,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,
     148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   180,   181,   182,   183,   184,    -1,   186,    -1,
     188,   189,   190,   191,    -1,    -1,    -1,   195,   196,   197,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
      -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     228,    -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,
     238,   239,    -1,    -1,    -1,     5,     6,    -1,   246,    -1,
     248,    -1,   250,   251,   252,    15,    16,    17,    18,    19,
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
     130,   131,   132,   133,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   156,    -1,    -1,    -1,
      -1,    -1,   162,   163,   164,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     180,   181,   182,   183,   184,    -1,   186,    -1,   188,   189,
     190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,   199,
     200,   201,   202,   203,   204,   205,   206,   207,    -1,    -1,
      -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,   239,
      -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,    -1,
     250,   251,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
     133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   156,    -1,    -1,    -1,    -1,    -1,   162,
     163,   164,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,
     183,   184,    -1,   186,    -1,   188,   189,   190,   191,    -1,
      -1,    -1,   195,   196,    -1,   198,   199,   200,   201,   202,
     203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,
      -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,
     233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,     5,
       6,    -1,    -1,   246,    -1,   248,    -1,   250,   251,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      26,    27,    28,    -1,    -1,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    -1,    -1,    51,    52,    -1,    -1,    55,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    65,
      -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,   134,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,
     186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,
     196,    -1,   198,   199,   200,   201,   202,   203,   204,   205,
     206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,   235,
      -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,    -1,
     246,    -1,   248,    -1,   250,   251,    15,    16,    17,    18,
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
     129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   162,   163,   164,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   180,   181,   182,   183,   184,    -1,   186,    -1,   188,
     189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,
     199,   200,   201,   202,   203,   204,   205,   206,   207,    -1,
      -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,
     239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,
      -1,   250,   251,    15,    16,    17,    18,    19,    -1,    -1,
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
     132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,
     182,   183,   184,    -1,   186,   187,   188,   189,   190,   191,
      -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,
      -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,
       5,     6,    -1,    -1,   246,    -1,   248,   249,   250,   251,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    33,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    60,    61,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   147,   148,    -1,   153,    -1,    -1,    -1,   157,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   162,   163,   164,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,
      33,   186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,
     195,   196,    -1,   198,   199,   200,   201,   202,   203,   204,
     205,   206,   207,    -1,    -1,    -1,    -1,    60,    61,   214,
      -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,
     228,    -1,   230,   231,    -1,    -1,   231,   232,   233,    -1,
     235,    -1,    -1,   238,   239,    -1,    -1,    -1,   246,     5,
       6,   246,    -1,   248,   252,   250,   251,    13,    -1,    15,
      16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,
      -1,    27,    -1,    -1,    33,    31,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,
      -1,    -1,    48,    49,    -1,    51,    -1,    -1,    -1,    55,
      -1,    60,    61,    -1,    -1,    -1,    -1,    -1,    -1,    65,
     153,    -1,    68,    69,   157,    71,    72,    73,    -1,    75,
      76,    77,    78,    79,    80,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    -1,    93,    94,    95,
      -1,    -1,    98,    99,   100,   101,   102,   103,   104,   105,
     106,   107,   108,   109,   110,   111,   112,   113,   114,   115,
     116,   117,   118,   119,   120,   121,   122,   123,   124,   125,
     126,   127,   128,   129,   130,   131,   132,   133,    -1,    -1,
      -1,   224,    -1,    -1,    -1,   228,    -1,   230,   231,    -1,
      -1,   147,   148,    -1,   153,    -1,    -1,    -1,   157,    -1,
      -1,    -1,    -1,   246,    -1,    -1,    -1,    -1,    -1,   252,
      -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,    33,
     186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,
     196,    -1,   198,   199,   200,   201,   202,   203,   204,   205,
     206,   207,    -1,    -1,    -1,    -1,    60,    61,   214,    -1,
      -1,    -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,   228,
      -1,   230,   231,    -1,    -1,   231,   232,   233,    -1,   235,
      -1,    -1,   238,   239,    -1,    -1,    -1,   246,     5,     6,
     246,   247,   248,   252,   250,   251,    13,    -1,    15,    16,
      17,    18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,
      27,    -1,    -1,    33,    31,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,
      -1,    48,    49,    -1,    51,    -1,    -1,    -1,    55,    -1,
      60,    61,    -1,    -1,    -1,    -1,    -1,    -1,    65,   153,
      -1,    68,    69,   157,    71,    72,    73,    -1,    75,    76,
      77,    78,    79,    80,    81,    82,    83,    84,    85,    86,
      87,    88,    89,    90,    91,    -1,    93,    94,    95,    -1,
      -1,    98,    99,   100,   101,   102,   103,   104,   105,   106,
     107,   108,   109,   110,   111,   112,   113,   114,   115,   116,
     117,   118,   119,   120,   121,   122,   123,   124,   125,   126,
     127,   128,   129,   130,   131,   132,   133,    -1,    -1,    -1,
     224,    -1,    -1,    -1,   228,    -1,   230,   231,    -1,    -1,
     147,   148,    -1,   153,    -1,    -1,    -1,   157,    -1,    -1,
      -1,    -1,   246,    -1,    -1,    -1,    -1,    -1,   252,    -1,
      -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   180,   181,   182,   183,   184,    33,   186,
     187,   188,   189,   190,   191,    -1,    -1,    -1,   195,   196,
      -1,   198,   199,   200,   201,   202,   203,   204,   205,   206,
     207,    -1,    -1,    -1,    -1,    60,    61,   214,    -1,    -1,
      -1,    -1,    -1,    -1,   224,    -1,    -1,    -1,   228,    -1,
     230,   231,    -1,    -1,   231,   232,   233,    -1,   235,    -1,
      -1,   238,   239,    -1,    -1,    -1,   246,     5,     6,   246,
      -1,   248,   252,   250,   251,    13,    -1,    15,    16,    17,
      18,    19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,
      -1,    -1,    33,    31,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,
      48,    49,    -1,    51,    -1,    -1,    -1,    55,    -1,    60,
      61,    -1,    -1,    -1,    -1,    -1,    -1,    65,   153,    -1,
      68,    69,   157,    71,    72,    73,    -1,    75,    76,    77,
      78,    79,    80,    81,    82,    83,    84,    85,    86,    87,
      88,    89,    90,    91,    -1,    93,    94,    95,    -1,    -1,
      98,    99,   100,   101,   102,   103,   104,   105,   106,   107,
     108,   109,   110,   111,   112,   113,   114,   115,   116,   117,
     118,   119,   120,   121,   122,   123,   124,   125,   126,   127,
     128,   129,   130,   131,   132,   133,    -1,    -1,    -1,   224,
      -1,    -1,    -1,   228,    -1,   230,   231,    -1,    -1,   147,
     148,    -1,   153,    -1,    -1,    -1,   157,    -1,    -1,    -1,
      -1,   246,    -1,    -1,    -1,    -1,    -1,   252,    -1,    -1,
      -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   180,   181,   182,   183,   184,    33,   186,    -1,
     188,   189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
      -1,    -1,    -1,    -1,    60,    61,   214,    -1,    -1,    -1,
      -1,    -1,    -1,   224,    -1,    -1,    -1,   228,    -1,   230,
     231,    -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,
     238,   239,    -1,    -1,    -1,   246,     5,     6,   246,   247,
     248,   252,   250,   251,    13,    -1,    15,    16,    17,    18,
      19,    -1,    -1,    -1,    -1,    -1,    25,    -1,    27,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      39,    -1,    -1,    -1,    -1,    -1,    45,    -1,    -1,    48,
      49,    -1,    51,    -1,    -1,    -1,    55,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    65,   153,    -1,    68,
      69,   157,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,   133,    -1,    -1,    -1,   224,    -1,
      -1,    -1,   228,    -1,   230,   231,    -1,    -1,   147,   148,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     246,    -1,    -1,    -1,    -1,    -1,   252,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   180,   181,   182,   183,   184,    -1,   186,    -1,   188,
     189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,
     199,   200,   201,   202,   203,   204,   205,   206,   207,    -1,
      -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,
     239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,
      -1,   250,   251,    15,    16,    17,    18,    19,    -1,    -1,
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
     132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,
     182,   183,   184,    -1,   186,   187,   188,   189,   190,   191,
      -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,
      -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,
       5,     6,    -1,    -1,   246,    -1,   248,    -1,   250,   251,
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
     125,   126,   127,   128,   129,   130,   131,   132,   133,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,
      -1,   186,   187,   188,   189,   190,   191,    -1,    -1,    -1,
     195,   196,    -1,   198,   199,   200,   201,   202,   203,   204,
     205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,
     235,    -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,
      -1,   246,    -1,   248,   249,   250,   251,    15,    16,    17,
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
     128,   129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,
     148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   180,   181,   182,   183,   184,    -1,   186,   187,
     188,   189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
      -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,
     238,   239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,
     248,   249,   250,   251,    15,    16,    17,    18,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    33,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,
      -1,    -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,
      51,    -1,    -1,    -1,    55,    -1,    60,    61,    -1,    -1,
      -1,    -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,
      71,    72,    73,    -1,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    -1,    93,    94,    95,    -1,    -1,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,   153,
      -1,    -1,    -1,   157,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,
     181,   182,   183,   184,    -1,   186,    -1,   188,   189,   190,
     191,    -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,
     201,   202,   203,   204,   205,   206,   207,    -1,    -1,    -1,
      -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,
     224,    -1,    -1,    -1,   228,    -1,   230,   231,    -1,    -1,
     231,   232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,
      -1,    -1,   246,     5,     6,   246,   247,   248,   252,   250,
     251,    13,    -1,    15,    16,    17,    18,    19,    -1,    -1,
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
     132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,
     182,   183,   184,    -1,   186,    -1,   188,   189,   190,   191,
      -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,
      -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,
      -1,    -1,     5,     6,   246,    -1,   248,    -1,   250,   251,
      13,    -1,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
     133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,
     183,   184,    -1,   186,    -1,   188,   189,   190,   191,    -1,
      -1,    -1,   195,   196,    -1,   198,   199,   200,   201,   202,
     203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,
      -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,
     233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,     5,
       6,    -1,    -1,   246,    -1,   248,    -1,   250,   251,    15,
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
     126,   127,   128,   129,   130,   131,   132,   133,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,
     186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,
     196,   197,   198,   199,   200,   201,   202,   203,   204,   205,
     206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,   235,
      -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,    -1,
     246,    -1,   248,    -1,   250,   251,    15,    16,    17,    18,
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
     129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   180,   181,   182,   183,   184,    -1,   186,   187,   188,
     189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,
     199,   200,   201,   202,   203,   204,   205,   206,   207,    -1,
      -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,
     239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,
      -1,   250,   251,    15,    16,    17,    18,    19,    -1,    -1,
      -1,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,    31,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    39,    -1,    -1,
      -1,    -1,    -1,    45,    -1,    -1,    48,    -1,    -1,    51,
      -1,    -1,    -1,    55,    -1,    -1,    -1,    -1,    -1,    61,
      -1,    -1,    -1,    65,    -1,    -1,    68,    69,    -1,    71,
      72,    73,    -1,    75,    76,    77,    78,    79,    80,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,    -1,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,   131,
     132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,
     182,   183,   184,    -1,   186,    -1,   188,   189,   190,   191,
      -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,
      -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,
       5,     6,    -1,    -1,   246,    -1,   248,    -1,   250,   251,
      15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,    -1,
      25,    -1,    27,    -1,    -1,    -1,    31,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    39,    -1,    -1,    -1,    -1,    -1,
      45,    -1,    -1,    48,    -1,    -1,    51,    -1,    -1,    -1,
      55,    -1,    -1,    58,    -1,    -1,    -1,    -1,    -1,    -1,
      65,    -1,    -1,    68,    69,    -1,    71,    72,    73,    -1,
      75,    76,    77,    78,    79,    80,    81,    82,    83,    84,
      85,    86,    87,    88,    89,    90,    91,    -1,    93,    94,
      95,    -1,    -1,    98,    99,   100,   101,   102,   103,   104,
     105,   106,   107,   108,   109,   110,   111,   112,   113,   114,
     115,   116,   117,   118,   119,   120,   121,   122,   123,   124,
     125,   126,   127,   128,   129,   130,   131,   132,   133,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,
      -1,   186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,
     195,   196,    -1,   198,   199,   200,   201,   202,   203,   204,
     205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,
     235,    -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,
      -1,   246,    -1,   248,    -1,   250,   251,    15,    16,    17,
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
     128,   129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,
     148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   180,   181,   182,   183,   184,    -1,   186,    -1,
     188,   189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
      -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   229,    -1,   231,   232,   233,    -1,   235,    -1,    -1,
     238,   239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,
     248,    -1,   250,   251,    15,    16,    17,    18,    19,    -1,
      -1,    22,    -1,    -1,    25,    -1,    27,    -1,    -1,    -1,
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
     131,   132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,
     181,   182,   183,   184,    -1,   186,    -1,   188,   189,   190,
     191,    -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,
     201,   202,   203,   204,   205,   206,   207,    -1,    -1,    -1,
      -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     231,   232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,
      -1,     5,     6,    -1,    -1,   246,    -1,   248,    -1,   250,
     251,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,
     184,    -1,   186,    -1,   188,   189,   190,   191,    -1,    -1,
      -1,   195,   196,    -1,   198,   199,   200,   201,   202,   203,
     204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,
     214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,   233,
      -1,   235,    -1,    -1,   238,   239,    -1,    -1,     5,     6,
      -1,    -1,   246,    -1,   248,   249,   250,   251,    15,    16,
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
     127,   128,   129,   130,   131,   132,   133,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     147,   148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,   186,
      -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,   196,
      -1,   198,   199,   200,   201,   202,   203,   204,   205,   206,
     207,    -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   229,    -1,   231,   232,   233,    -1,   235,    -1,
      -1,   238,   239,    -1,    -1,     5,     6,    -1,    -1,   246,
      -1,   248,    -1,   250,   251,    15,    16,    17,    18,    19,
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
     130,   131,   132,   133,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     180,   181,   182,   183,   184,    -1,   186,    -1,   188,   189,
     190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,   199,
     200,   201,   202,   203,   204,   205,   206,   207,    -1,    -1,
      -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,   239,
      -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,   249,
     250,   251,    15,    16,    17,    18,    19,    -1,    -1,    -1,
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
     133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,
     183,   184,    -1,   186,    -1,   188,   189,   190,   191,    -1,
      -1,    -1,   195,   196,    -1,   198,   199,   200,   201,   202,
     203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,
      -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,
     233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,     5,
       6,    -1,    -1,   246,    -1,   248,   249,   250,   251,    15,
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
     126,   127,   128,   129,   130,   131,   132,   133,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,
     186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,
     196,    -1,   198,   199,   200,   201,   202,   203,   204,   205,
     206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,   235,
      -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,    -1,
     246,    -1,   248,   249,   250,   251,    15,    16,    17,    18,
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
     129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,   148,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   180,   181,   182,   183,   184,    -1,   186,    -1,   188,
     189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,   198,
     199,   200,   201,   202,   203,   204,   205,   206,   207,    -1,
      -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,   238,
     239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,   248,
     249,   250,   251,    15,    16,    17,    18,    19,    -1,    -1,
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
     132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,   181,
     182,   183,   184,    -1,   186,    -1,   188,   189,   190,   191,
      -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,   201,
     202,   203,   204,   205,   206,   207,    -1,    -1,    -1,    -1,
      -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,
     232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,    -1,
       5,     6,    -1,    -1,   246,    -1,   248,   249,   250,   251,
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
     125,   126,   127,   128,   129,   130,   131,   132,   133,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   147,   148,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   156,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,   184,
      -1,   186,    -1,   188,   189,   190,   191,    -1,    -1,    -1,
     195,   196,    -1,   198,   199,   200,   201,   202,   203,   204,
     205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,   214,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   231,   232,   233,    -1,
     235,    -1,    -1,   238,   239,    -1,    -1,     5,     6,    -1,
      -1,   246,    -1,   248,    -1,   250,   251,    15,    16,    17,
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
     128,   129,   130,   131,   132,   133,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   147,
     148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   156,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   180,   181,   182,   183,   184,    -1,   186,    -1,
     188,   189,   190,   191,    -1,    -1,    -1,   195,   196,    -1,
     198,   199,   200,   201,   202,   203,   204,   205,   206,   207,
      -1,    -1,    -1,    -1,    -1,    -1,   214,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   231,   232,   233,    -1,   235,    -1,    -1,
     238,   239,    -1,    -1,     5,     6,    -1,    -1,   246,    -1,
     248,    -1,   250,   251,    15,    16,    17,    18,    19,    -1,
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
     131,   132,   133,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   156,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   180,
     181,   182,   183,   184,    -1,   186,    -1,   188,   189,   190,
     191,    -1,    -1,    -1,   195,   196,    -1,   198,   199,   200,
     201,   202,   203,   204,   205,   206,   207,    -1,    -1,    -1,
      -1,    -1,    -1,   214,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     231,   232,   233,    -1,   235,    -1,    -1,   238,   239,    -1,
      -1,     5,     6,    -1,    -1,   246,    -1,   248,    -1,   250,
     251,    15,    16,    17,    18,    19,    -1,    -1,    -1,    -1,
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
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   147,   148,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   172,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   180,   181,   182,   183,
     184,    -1,   186,    -1,   188,   189,   190,   191,    -1,    -1,
      -1,   195,   196,    -1,   198,   199,   200,   201,   202,   203,
     204,   205,   206,   207,    -1,    -1,    -1,    -1,    -1,    -1,
     214,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   231,   232,   233,
      -1,   235,    -1,    -1,   238,   239,    -1,    -1,     5,     6,
      -1,    -1,   246,    -1,   248,    -1,   250,   251,    15,    16,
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
     127,   128,   129,   130,   131,   132,   133,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     147,   148,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   180,   181,   182,   183,   184,    -1,   186,
      -1,   188,   189,   190,   191,    -1,    -1,    -1,   195,   196,
      -1,   198,   199,   200,   201,   202,   203,   204,   205,   206,
     207,    -1,    13,    21,    22,    -1,    -1,   214,    19,    -1,
      -1,    -1,    -1,    -1,    25,    -1,    -1,    -1,    -1,    -1,
      31,    -1,    -1,    -1,   231,   232,   233,    -1,   235,    -1,
      41,   238,   239,    -1,    -1,    -1,    -1,    -1,    49,   246,
      -1,   248,    -1,   250,   251,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,    -1,    -1,
      71,    72,    73,    74,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    92,    93,    94,    95,    96,    97,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,    -1,    -1,    -1,    -1,    -1,   145,   146,   147,
     148,   149,    -1,    -1,   152,   153,   154,   155,    -1,   157,
     158,   159,   160,    -1,    -1,    -1,    -1,   165,    -1,   167,
     168,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    13,    21,    22,    -1,    -1,    -1,    19,    -1,
      -1,    -1,    -1,   204,    25,    -1,    -1,    -1,    -1,    -1,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      41,   229,   230,   231,   232,   233,   234,   235,    49,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,    -1,
      -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,    -1,   250,
      71,    72,    73,    74,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    92,    93,    94,    95,    96,    97,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,    -1,    -1,    -1,    -1,    -1,   145,   146,   147,
     148,   149,    -1,    -1,   152,    -1,    -1,   155,    -1,   157,
     158,   159,   160,    -1,    -1,    -1,    -1,   165,    -1,   167,
     168,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    19,    -1,
      -1,    -1,    -1,   204,    25,    -1,    -1,    -1,    -1,    -1,
      31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      41,   229,   230,   231,   232,   233,   234,   235,    49,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,    -1,
      -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,    -1,   250,
      71,    72,    73,    74,    75,    76,    77,    78,    79,    80,
      81,    82,    83,    84,    85,    86,    87,    88,    89,    90,
      91,    92,    93,    94,    95,    96,    97,    98,    99,   100,
     101,   102,   103,   104,   105,   106,   107,   108,   109,   110,
     111,   112,   113,   114,   115,   116,   117,   118,   119,   120,
     121,   122,   123,   124,   125,   126,   127,   128,   129,   130,
     131,   132,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,   204,    -1,    -1,    25,    -1,    -1,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    41,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,   250,
      -1,   252,    71,    72,    73,    74,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    92,    93,    94,    95,    96,    97,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   194,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,   204,    25,    -1,    -1,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,   216,    -1,    -1,
      -1,    -1,    41,   222,    -1,    -1,    -1,    -1,    -1,    -1,
      49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,
      -1,   250,    71,    72,    73,    74,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    92,    93,    94,    95,    96,    97,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   172,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    21,    22,   204,    25,    -1,    -1,    -1,
      -1,    -1,    31,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    41,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      49,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    64,    -1,    -1,    -1,    -1,
      -1,   250,    71,    72,    73,    74,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    92,    93,    94,    95,    96,    97,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   131,   132,    -1,    -1,    -1,    -1,    -1,   137,
     138,   139,   140,   141,   142,   143,   144,   145,   146,   147,
     148,   149,   150,   151,   152,   153,   154,   155,   156,   157,
     158,   159,   160,    21,    22,    -1,    -1,   165,   166,   167,
     168,   169,   170,   172,    -1,   173,   174,   175,   176,   177,
     178,   179,    -1,    -1,    -1,    -1,   185,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   194,    -1,    21,    22,
      -1,    -1,    -1,    -1,    -1,   204,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   216,    -1,
      -1,    -1,    -1,    -1,    -1,   223,   224,    -1,   226,   227,
     228,   229,   230,   231,   232,   233,   234,   235,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,    -1,
      -1,   250,   250,   251,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   137,
     138,   139,   140,   141,   142,   143,   144,   145,   146,   147,
     148,   149,   150,   151,   152,   153,   154,   155,   156,   157,
     158,   159,   160,   161,    21,    22,    -1,   165,   166,   167,
     168,   169,   170,    -1,    -1,   173,   174,   175,   176,   177,
     178,   179,   145,   146,   147,   148,   149,    -1,    -1,   152,
     153,   154,   155,    -1,   157,   158,   159,   160,    -1,    21,
      22,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,    -1,
     173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   223,   224,    -1,   226,   227,
     228,   229,   230,   231,   232,   233,   234,   235,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,    -1,
      -1,    -1,   250,   251,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,   224,    -1,   226,   227,   228,   229,   230,   231,   232,
     233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   245,   246,    -1,    -1,   249,    -1,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
      -1,    -1,   249,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,   249,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
     247,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,   247,    -1,    -1,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    21,    22,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    -1,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    21,
      22,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
     247,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,   247,    -1,    -1,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,    -1,
     167,   168,    21,    22,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,   145,   146,   147,   148,   149,    -1,    38,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    -1,
      -1,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,   246,
     247,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    21,    22,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,   247,    -1,    -1,   137,   138,
     139,   140,   141,   142,   143,   144,   145,   146,   147,   148,
     149,   150,   151,   152,   153,   154,    -1,    -1,   157,   158,
     159,    -1,    -1,    -1,    -1,    -1,    -1,   166,   167,   168,
     169,   170,    21,    22,   173,   174,   175,   176,   177,   178,
     179,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    21,
      22,    -1,    -1,    -1,    -1,   224,    -1,   226,   227,   228,
     229,   230,   231,   232,   233,   234,   235,    -1,    -1,   238,
     239,    -1,    -1,    -1,    -1,    -1,   245,   246,   145,   146,
     147,   148,   149,    -1,    -1,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,    -1,
     167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   192,   145,   146,   147,   148,
     149,    -1,    -1,   152,   153,   154,   155,    -1,   157,   158,
     159,   160,    -1,    -1,    21,    22,   165,   214,   167,   168,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,    -1,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,   145,   146,   147,   148,   149,   245,   246,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    -1,
      21,    22,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,   174,   175,    -1,    -1,    -1,   179,   227,   228,
     229,   230,   231,   232,   233,   234,   235,    -1,    -1,    -1,
      -1,    -1,   194,    -1,    -1,    -1,   245,   246,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    21,
      22,    -1,    -1,    -1,   216,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   224,    -1,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,   145,   146,
     147,   148,   149,   245,   246,   152,   153,   154,   155,    -1,
     157,   158,   159,   160,    -1,    21,    22,    -1,   165,    -1,
     167,   168,    -1,    -1,   171,    -1,   173,   174,   175,    -1,
      -1,    -1,   179,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   145,   146,   147,   148,   149,    -1,
      -1,   152,   153,   154,   155,    -1,   157,   158,   159,   160,
      -1,    -1,    -1,    -1,   165,    -1,   167,   168,    -1,    -1,
     171,    -1,   173,   174,   175,    -1,    -1,   224,   179,   226,
     227,   228,   229,   230,   231,   232,   233,   234,   235,    -1,
      -1,    -1,    -1,   145,   146,   147,   148,   149,   245,   246,
     152,   153,   154,   155,    -1,   157,   158,   159,   160,    -1,
      21,    22,    -1,   165,    -1,   167,   168,    -1,    -1,    -1,
      -1,   173,    -1,   224,    -1,   226,   227,   228,   229,   230,
     231,   232,   233,   234,   235,    -1,    -1,    -1,    -1,   145,
     146,   147,   148,   149,   245,   246,   152,   153,   154,   155,
      -1,   157,   158,   159,   160,    -1,    -1,    -1,    -1,   165,
      -1,   167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,
      -1,    -1,    -1,   179,   226,   227,   228,   229,   230,   231,
     232,   233,   234,   235,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   245,   246,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    21,    22,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,   225,
     226,   227,   228,   229,   230,   231,   232,   233,   234,   235,
      -1,    -1,    -1,    -1,   145,   146,   147,   148,   149,   245,
     246,   152,   153,   154,   155,    -1,   157,   158,   159,   160,
      -1,    21,    22,    -1,   165,    -1,   167,   168,    -1,    -1,
      -1,    -1,   173,   174,   175,    -1,    -1,    -1,   179,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,   224,   225,   226,   227,   228,   229,   230,
     231,   232,   233,   234,   235,    -1,    -1,    -1,    -1,   145,
     146,   147,   148,   149,   245,   246,   152,   153,   154,   155,
      -1,   157,   158,   159,   160,    -1,    21,    22,    -1,   165,
      -1,   167,   168,    -1,    -1,    -1,    -1,   173,   174,   175,
      -1,    -1,    -1,   179,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   145,   146,   147,   148,   149,
      -1,    -1,   152,   153,   154,   155,    -1,   157,   158,   159,
     160,    -1,    -1,    -1,    -1,   165,    -1,   167,   168,    -1,
     216,    -1,    -1,   173,   174,   175,    -1,    -1,   224,   179,
     226,   227,   228,   229,   230,   231,   232,   233,   234,   235,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   245,
     246,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,   224,    -1,   226,   227,   228,   229,
     230,   231,   232,   233,   234,   235,    -1,    -1,    -1,    -1,
     145,   146,   147,   148,   149,   245,   246,   152,   153,   154,
     155,    -1,   157,   158,   159,   160,    -1,    -1,    -1,    -1,
     165,    -1,   167,   168,    -1,    -1,    -1,    -1,   173,   174,
     175,    -1,    -1,    -1,   179,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   224,
      -1,   226,   227,   228,   229,   230,   231,   232,   233,   234,
     235,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
     245,   246,    71,    72,    73,    -1,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   187,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    71,    72,    73,   204,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      19,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   187,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    71,    72,    73,   204,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   187,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    71,    72,    73,   204,    75,    76,    77,    78,
      79,    80,    81,    82,    83,    84,    85,    86,    87,    88,
      89,    90,    91,    -1,    93,    94,    95,    -1,    -1,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    35,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,   158,
     159,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    71,
      -1,    73,    -1,    75,    76,    77,    78,    79,   187,    81,
      82,    83,    84,    85,    86,    87,    88,    89,    90,    91,
      -1,    93,    94,    95,    -1,   204,    98,    99,   100,   101,
     102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
     112,   113,   114,   115,   116,   117,   118,   119,   120,   121,
     122,   123,   124,   125,   126,   127,   128,   129,   130,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,   245,   246,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,   147,   148,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,    -1,
      -1,    -1,   204
};

/* YYSTOS[STATE-NUM] -- The symbol kind of the accessing symbol of
   state STATE-NUM.  */
static const yytype_int16 yystos[] =
{
       0,   254,     0,     7,    30,    32,    34,    40,    50,    56,
      80,   131,   132,   194,   216,   235,   246,   255,   259,   268,
     270,   271,   276,   283,   308,   313,   349,   431,   438,   442,
     453,   500,   505,   510,    19,    20,   204,   300,   301,   302,
     195,   277,   278,   179,   204,   205,   206,   235,   245,   272,
     273,   274,   192,   214,   318,   439,   204,   250,   257,    57,
      63,   434,   434,   434,   172,   204,   335,    34,    63,   136,
     165,   239,   248,   304,   305,   306,   307,   335,   283,     5,
       6,     8,    36,   450,    62,   429,   223,   222,   225,   222,
     234,   234,   273,   234,    22,    57,   234,   245,   275,   434,
     435,   437,   435,   429,   511,   501,   506,   204,   172,   269,
     306,   306,   306,   248,   173,   174,   175,   222,   247,   136,
     136,   136,   312,    57,    63,   440,    57,    63,   451,    57,
      63,   430,    15,    16,   195,   196,   198,   199,   200,   201,
     204,   207,   231,   248,   251,   261,   301,   195,   278,   273,
     273,   273,   204,   272,   272,   204,   283,   193,   215,   319,
     435,   283,    57,    63,   256,   204,   204,   204,   204,   208,
     267,   249,   302,   306,   306,   306,   306,    57,    63,   314,
     316,   204,   441,   454,   318,   432,   208,   209,   210,   260,
     195,   196,   197,   201,    15,    16,   195,   196,   198,   199,
     200,   201,   204,   231,   251,   261,   298,   299,   251,   275,
     436,   283,   239,   258,   512,   502,   507,   208,   249,   317,
     225,   318,   135,   448,   449,   427,   189,   251,   303,   399,
     208,   209,   210,   195,   196,   197,   201,   251,   222,   249,
     204,   223,    66,   225,   463,   318,   318,    35,    71,    73,
      75,    76,    77,    78,    79,    81,    82,    83,    84,    85,
      86,    87,    88,    89,    90,    91,    93,    94,    95,    98,
      99,   100,   101,   102,   103,   104,   105,   106,   107,   108,
     109,   110,   111,   112,   113,   114,   115,   116,   117,   118,
     119,   120,   121,   122,   123,   124,   125,   126,   127,   128,
     129,   130,   147,   148,   204,   311,   315,    75,    79,    93,
      94,    98,    99,   100,   101,   458,   443,   204,   455,   194,
     319,   428,   302,   301,   251,   283,   181,   204,   425,   426,
     204,   298,    19,    25,    31,    41,    49,    64,    71,    72,
      73,    74,    75,    76,    77,    78,    79,    80,    81,    82,
      83,    84,    85,    86,    87,    88,    89,    90,    91,    92,
      93,    94,    95,    96,    97,    98,    99,   100,   101,   102,
     103,   104,   105,   106,   107,   108,   109,   110,   111,   112,
     113,   114,   115,   116,   117,   118,   119,   120,   121,   122,
     123,   124,   125,   126,   127,   128,   129,   130,   131,   132,
     185,   250,   335,   457,   459,   460,   464,   470,   499,    79,
      94,    99,   101,   318,   503,   508,    21,    22,    38,   137,
     138,   139,   140,   141,   142,   143,   144,   145,   146,   147,
     148,   149,   150,   151,   152,   153,   154,   157,   158,   159,
     166,   167,   168,   169,   170,   173,   174,   175,   176,   177,
     178,   179,   224,   226,   227,   228,   229,   230,   231,   232,
     233,   234,   235,   238,   239,   245,   246,    35,    35,   248,
     309,   318,   320,   318,   433,   225,   447,   318,   452,   399,
     247,   301,   248,    43,   222,   225,   228,   424,   229,   229,
     229,   248,   229,   229,   248,   463,   229,   229,   229,   229,
     229,   248,   335,    33,    60,    61,   153,   157,   224,   228,
     231,   246,   252,   469,   226,   513,   415,   418,   204,   204,
     204,   247,    22,   204,   247,   184,   249,   399,   410,   411,
     412,   155,   225,   310,   323,   445,   204,   283,   444,   335,
     405,   426,   247,     5,     6,    15,    16,    17,    18,    19,
      25,    27,    31,    39,    45,    48,    51,    55,    65,    68,
      69,    80,   131,   132,   133,   147,   148,   180,   181,   182,
     183,   184,   186,   188,   189,   190,   191,   195,   196,   198,
     199,   200,   201,   202,   203,   205,   206,   207,   214,   231,
     232,   233,   238,   239,   246,   248,   250,   251,   266,   268,
     329,   335,   340,   354,   361,   364,   367,   372,   375,   379,
     380,   382,   387,   390,   391,   398,   457,   515,   530,   541,
     545,   558,   561,   204,   181,   204,   470,   156,   166,   223,
     423,   471,   477,   479,   391,   481,   475,   204,   229,   483,
     485,   487,   489,   491,   493,   495,   497,   391,   229,   248,
     326,    33,   228,    33,   228,   246,   252,   247,   391,   246,
     252,   470,   462,   204,   222,   283,   413,   467,   499,   504,
     204,   416,   467,   509,   204,   137,   138,   139,   140,   141,
     142,   143,   144,   166,   176,   177,   178,   137,   138,   139,
     140,   141,   142,   143,   144,   156,   166,   176,   177,   178,
     248,     7,    50,   348,   283,   222,   283,   249,   499,   499,
       1,     9,    10,    11,    13,    26,    28,    29,    38,    40,
      42,    44,    52,    54,    58,    59,    65,   133,   134,   162,
     163,   164,   205,   279,   280,   283,   284,   287,   288,   290,
     292,   293,   294,   295,   319,   321,   322,   324,   329,   334,
     336,   341,   342,   343,   344,   345,   346,   347,   349,   353,
     376,   378,   391,   433,   223,   283,   319,    40,   246,   283,
     308,   319,   407,   229,   229,   229,   337,   459,   515,   248,
     335,   229,     5,   131,   132,   229,   248,   229,   248,   248,
     229,   229,   248,   229,   248,   229,   248,   229,   229,   248,
     229,   229,   391,   391,   248,   248,   248,   248,   248,   248,
      13,   470,    13,   470,    13,   391,   540,   556,   229,   229,
     265,    13,   327,   540,   557,   197,   391,   391,   391,   391,
     391,    13,    49,   325,   365,   391,   187,   204,   365,   516,
     518,   251,   204,   248,   308,    21,    22,   145,   146,   147,
     148,   149,   152,   153,   154,   155,   157,   158,   159,   160,
     165,   167,   168,   173,   174,   175,   179,   224,   226,   227,
     228,   229,   230,   231,   232,   233,   234,   235,   245,   246,
     249,   248,   248,    43,   283,   423,   334,   376,   391,   499,
     499,   468,   499,   249,   499,   499,   249,   230,   465,   499,
     309,   499,   309,   499,   309,   413,   414,   416,   417,   249,
     473,   325,   247,   247,   391,   204,   283,   514,   225,   467,
     319,   225,   467,   319,   391,   181,   204,   420,   421,   456,
     412,   412,   412,   391,   291,   156,   334,   365,   391,   320,
      61,   391,   297,   391,   204,   283,   195,    58,   391,   320,
     229,   156,   334,   391,   251,   320,   367,   371,   371,   371,
     391,   283,   283,   391,    10,    37,   367,   373,   283,   283,
     283,   283,   283,    66,   350,   161,   283,   137,   138,   139,
     140,   141,   142,   143,   144,   150,   151,   156,   166,   169,
     170,   176,   177,   178,   223,   373,   446,   391,   406,   307,
       8,   399,   404,   531,   533,   338,   248,   335,   229,   248,
     362,   229,   229,   229,   552,   365,   470,   327,   391,   355,
     357,   391,   359,   391,   554,   365,   537,   542,   365,   535,
     470,   391,   391,   391,   391,   391,   391,   456,    53,   231,
     246,   248,   391,   516,   519,   523,   539,   544,   456,   248,
     519,   544,   456,   171,   215,   216,   217,   524,   330,   332,
     210,   211,   260,   456,   215,   222,   560,   456,    13,   247,
     222,   560,   248,   156,   166,   223,   419,   560,   222,   560,
     249,   181,   186,   229,   335,   381,    70,   246,   249,   365,
     518,     4,   189,   370,    19,   187,   204,   457,    19,   187,
     204,   457,   391,   391,   391,   391,   391,   391,   204,   391,
     187,   204,   391,   391,   391,   457,   391,   391,   391,   391,
     391,   391,    22,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   158,   159,   187,   204,   245,   246,
     388,   457,   391,   249,   365,   391,   204,   334,   391,   137,
     138,   139,   140,   141,   142,   143,   144,   150,   151,   156,
     169,   170,   176,   177,   178,   223,   283,   230,   230,   230,
     467,   230,   230,   204,   461,   230,   310,   230,   310,   230,
     310,   230,   467,   230,   467,   328,   499,   222,   560,   247,
     223,   283,   319,   499,   499,   249,   248,    43,   222,   225,
     228,   419,   320,   456,   334,   365,   222,    14,   391,   204,
     320,   223,   225,   195,   470,   334,   391,   251,   308,   320,
     320,   289,   318,   374,   189,   248,   352,   426,   371,   162,
     163,   164,   321,   377,   391,   377,   391,   377,   391,   377,
     391,   377,   391,   377,   391,   377,   391,   377,   391,   377,
     391,   377,   391,   377,   391,   391,   377,   391,   377,   391,
     377,   391,   377,   391,   377,   391,   377,   391,   319,   283,
     204,   247,    57,    63,   402,    67,   403,   283,   470,   470,
     499,    70,   365,   518,   529,   229,   391,   204,   391,   499,
     546,   548,   550,   470,   560,   230,   467,   249,   249,   470,
     470,   249,   470,   249,   470,   560,   470,   414,   560,   417,
     230,   249,   249,   249,   249,   249,   249,    20,   371,   246,
     391,   249,   171,   222,   216,   523,   219,   220,   247,   527,
     222,   216,   219,   247,   526,    20,   249,   523,   215,   218,
     525,    20,   391,   215,   540,   328,   328,   391,    20,   540,
      20,   456,   391,   391,   391,   391,   249,   187,   204,   248,
     248,   383,   385,   204,   249,   518,   516,   222,   249,   249,
     248,   156,   166,   204,   223,   228,   368,   369,   309,   229,
     248,   229,   248,   248,   248,   247,    19,   187,   204,   457,
     225,   187,   204,   391,   248,   248,   187,   204,   391,     1,
     248,   247,   249,   249,   283,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   472,   478,   480,   499,   482,   476,   222,   230,
     283,   484,   230,   488,   230,   492,   230,   496,   413,   498,
     416,   230,   467,   249,   391,   391,   204,   181,   204,   499,
     391,    20,   320,   223,   296,   230,   370,    12,    23,    24,
     281,   282,   391,   323,   308,   204,   351,   351,   371,   371,
     371,   223,   283,    47,   403,    46,   135,   400,   230,   230,
     230,   518,   249,   249,   249,   204,   249,   216,   230,   249,
     230,   470,   414,   417,   230,   249,   248,   470,   230,   230,
     230,   230,   249,   230,   230,   249,   230,   370,   248,   365,
     519,   523,   391,   516,   527,   247,   391,   539,   247,   365,
     519,   215,   218,   221,   528,   247,   365,   230,   230,   225,
     263,   365,   365,    20,   249,   248,   166,   419,   391,   391,
     470,   309,   249,   247,   246,   369,   204,   204,   248,   204,
     204,   222,   247,   310,   392,   391,   394,   391,   249,   365,
     391,   229,   248,   391,   248,   247,   391,   246,   249,   365,
     248,   247,   389,   249,   365,   204,   466,   204,   486,   490,
     494,   474,   499,   283,   249,   248,    43,   419,   365,   499,
     391,   370,   309,   320,   391,    12,   285,   319,   370,   222,
     247,   249,   499,    33,   401,   400,   402,   532,   534,   339,
     249,   230,   467,   204,   248,   363,   230,   230,   230,   553,
     327,   230,   356,   358,   360,   555,   538,   543,   536,   248,
     249,   365,   216,   523,   527,   216,   523,   247,   216,   331,
     333,   264,   212,   216,   216,   365,   166,   419,   391,   391,
     391,   249,   249,   230,   310,   249,   516,   249,   204,   368,
     247,   171,   320,   366,   470,   249,   499,   249,   249,   249,
     396,   391,   391,   249,   516,   249,   391,   249,   326,   391,
     204,   391,   320,   373,   310,   320,   286,   283,   309,   204,
     247,   225,   424,   283,   408,   401,   420,   421,   422,   248,
     248,   391,   204,   230,   391,   547,   549,   551,   248,   249,
     248,   391,   391,   391,   248,    70,   529,   248,   248,   249,
     391,   249,   391,   527,   391,   528,   540,   391,   326,   262,
     540,   391,   216,   391,   391,   249,   384,   230,   247,   249,
     156,   391,   230,   230,   499,   249,   249,   247,   249,   249,
     366,   282,    26,   134,   287,   341,   342,   343,   345,   391,
     310,   225,   424,   470,   423,   315,   409,   529,   529,   249,
     230,   248,   249,   248,   248,   248,   325,   327,   365,   529,
     529,   249,   216,   559,   559,   559,   208,   559,   559,   391,
     166,   419,   381,   386,   249,   391,   393,   395,   230,   249,
     156,   156,   391,   320,   470,   423,   423,   334,   391,   283,
     315,   248,   516,   520,   521,   522,   522,   391,   391,   529,
     529,   516,   517,   249,   249,   560,   522,   517,    53,   247,
     215,   215,   215,   247,   559,   391,   391,   381,   397,   391,
     423,   334,   391,   334,   391,   283,   320,   516,   222,   560,
     249,   249,   249,   249,   522,   522,   249,   249,   249,   249,
     391,   247,   247,   215,   247,   334,   391,   283,   283,   249,
     248,   249,   249,   283,   516,   249
};

/* YYR1[RULE-NUM] -- Symbol kind of the left-hand side of rule RULE-NUM.  */
static const yytype_int16 yyr1[] =
{
       0,   253,   254,   254,   254,   254,   254,   254,   254,   254,
     254,   254,   254,   254,   254,   254,   254,   255,   256,   256,
     256,   257,   257,   258,   258,   259,   260,   260,   260,   260,
     261,   261,   262,   262,   263,   264,   263,   265,   265,   265,
     266,   267,   267,   269,   268,   270,   271,   272,   272,   272,
     273,   273,   273,   273,   273,   273,   273,   274,   274,   275,
     275,   276,   277,   277,   278,   278,   279,   280,   280,   281,
     281,   282,   282,   282,   283,   283,   284,   284,   285,   286,
     285,   287,   287,   287,   287,   287,   288,   289,   288,   291,
     290,   292,   293,   294,   296,   295,   297,   295,   298,   298,
     298,   298,   298,   298,   298,   298,   298,   298,   298,   298,
     298,   298,   298,   299,   299,   300,   300,   300,   301,   301,
     301,   301,   301,   301,   301,   301,   301,   301,   301,   301,
     301,   301,   301,   301,   301,   302,   302,   303,   303,   303,
     304,   304,   304,   304,   305,   305,   306,   306,   306,   306,
     306,   306,   306,   307,   307,   308,   308,   309,   309,   309,
     310,   310,   310,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   311,   311,   311,   311,   311,   311,   311,   311,   311,
     311,   312,   312,   313,   314,   314,   314,   315,   317,   316,
     318,   318,   319,   319,   320,   320,   321,   321,   321,   322,
     322,   322,   322,   322,   322,   322,   322,   322,   322,   322,
     322,   322,   322,   322,   322,   322,   322,   322,   322,   322,
     323,   323,   323,   324,   325,   325,   326,   326,   327,   327,
     328,   328,   330,   331,   329,   332,   333,   329,   334,   334,
     334,   334,   334,   335,   335,   335,   336,   336,   338,   339,
     337,   337,   340,   340,   340,   340,   340,   340,   341,   342,
     343,   343,   343,   344,   344,   344,   345,   345,   346,   346,
     346,   347,   348,   348,   348,   349,   349,   350,   350,   351,
     351,   352,   352,   352,   352,   352,   352,   352,   352,   353,
     353,   355,   356,   354,   357,   358,   354,   359,   360,   354,
     362,   363,   361,   364,   364,   364,   364,   364,   364,   365,
     365,   366,   366,   366,   367,   367,   367,   368,   368,   368,
     368,   368,   369,   369,   370,   370,   370,   371,   371,   372,
     374,   373,   375,   375,   375,   375,   375,   375,   375,   375,
     375,   376,   376,   376,   376,   376,   376,   376,   376,   376,
     376,   376,   376,   376,   376,   376,   376,   376,   376,   376,
     377,   377,   377,   377,   378,   378,   378,   378,   378,   378,
     378,   378,   378,   378,   378,   378,   378,   378,   378,   378,
     378,   379,   379,   380,   380,   381,   381,   382,   383,   384,
     382,   385,   386,   382,   387,   387,   387,   387,   387,   387,
     387,   388,   389,   387,   390,   390,   390,   390,   390,   390,
     390,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   391,   391,   392,   393,
     391,   391,   391,   391,   394,   395,   391,   391,   391,   396,
     397,   391,   391,   391,   391,   391,   391,   391,   391,   391,
     391,   391,   391,   391,   391,   391,   398,   398,   398,   398,
     398,   398,   398,   398,   398,   398,   398,   398,   398,   398,
     398,   398,   399,   399,   399,   400,   400,   400,   401,   401,
     402,   402,   402,   403,   403,   404,   405,   405,   406,   405,
     407,   405,   408,   405,   409,   405,   405,   410,   411,   411,
     412,   412,   412,   412,   412,   413,   413,   414,   414,   415,
     415,   415,   416,   417,   417,   418,   418,   418,   419,   419,
     420,   420,   420,   421,   421,   422,   422,   423,   423,   423,
     424,   424,   425,   425,   425,   425,   425,   425,   426,   426,
     426,   426,   426,   427,   427,   428,   427,   429,   429,   430,
     430,   430,   431,   432,   431,   433,   433,   433,   433,   434,
     434,   434,   436,   435,   437,   437,   438,   439,   438,   440,
     440,   440,   441,   443,   444,   442,   445,   446,   442,   447,
     447,   448,   448,   449,   450,   450,   450,   450,   451,   451,
     451,   452,   452,   454,   455,   453,   456,   456,   456,   456,
     456,   456,   457,   457,   457,   457,   457,   457,   457,   457,
     457,   457,   457,   457,   457,   457,   457,   457,   457,   457,
     457,   457,   457,   457,   457,   457,   457,   457,   457,   457,
     457,   457,   457,   457,   457,   457,   457,   457,   457,   457,
     457,   457,   457,   457,   457,   457,   457,   457,   457,   457,
     457,   457,   457,   457,   457,   457,   457,   457,   458,   458,
     458,   458,   458,   458,   458,   458,   459,   460,   460,   460,
     461,   461,   461,   462,   462,   462,   462,   463,   463,   463,
     463,   463,   464,   465,   466,   464,   467,   467,   468,   468,
     469,   469,   470,   470,   470,   470,   470,   470,   471,   472,
     470,   470,   470,   473,   474,   470,   470,   470,   470,   470,
     470,   470,   470,   470,   470,   470,   470,   470,   475,   476,
     470,   470,   477,   478,   470,   479,   480,   470,   481,   482,
     470,   470,   483,   484,   470,   485,   486,   470,   470,   487,
     488,   470,   489,   490,   470,   470,   491,   492,   470,   493,
     494,   470,   495,   496,   470,   497,   498,   470,   499,   499,
     499,   501,   502,   503,   504,   500,   506,   507,   508,   509,
     505,   511,   512,   513,   514,   510,   515,   515,   515,   515,
     515,   516,   516,   516,   516,   516,   516,   516,   516,   517,
     517,   518,   519,   519,   520,   520,   521,   521,   522,   522,
     523,   523,   524,   524,   525,   525,   526,   526,   527,   527,
     527,   528,   528,   528,   529,   529,   530,   530,   530,   530,
     530,   530,   531,   532,   530,   533,   534,   530,   535,   536,
     530,   537,   538,   530,   539,   539,   539,   540,   540,   541,
     542,   543,   541,   544,   544,   545,   545,   545,   546,   547,
     545,   548,   549,   545,   550,   551,   545,   545,   552,   553,
     545,   545,   554,   555,   545,   556,   556,   557,   557,   558,
     558,   558,   558,   558,   559,   559,   560,   560,   561,   561,
     561,   561,   561,   561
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

  case 301: /* optional_template: %empty  */
                                        { (yyval.b) = false; }
    break;

  case 302: /* optional_template: "template"  */
                                        { (yyval.b) = true; }
    break;

  case 303: /* global_function_declaration: optional_annotation_list "def" optional_template function_declaration  */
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

  case 304: /* optional_public_or_private_function: %empty  */
                        { (yyval.b) = yyextra->g_thisStructure ? !yyextra->g_thisStructure->privateStructure : yyextra->g_Program->thisModule->isPublic; }
    break;

  case 305: /* optional_public_or_private_function: "private"  */
                        { (yyval.b) = false; }
    break;

  case 306: /* optional_public_or_private_function: "public"  */
                        { (yyval.b) = true; }
    break;

  case 307: /* function_declaration_header: function_name optional_function_argument_list optional_function_type  */
                                                                                                {
        (yyval.pFuncDecl) = ast_functionDeclarationHeader(scanner,(yyvsp[-2].s),(yyvsp[-1].pVarDeclList),(yyvsp[0].pTypeDecl),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 308: /* $@8: %empty  */
                                                     {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
        }
    }
    break;

  case 309: /* function_declaration: optional_public_or_private_function $@8 function_declaration_header expression_block  */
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

  case 314: /* expression_block: open_block expressions close_block  */
                                                                  {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-2]),(yylsp[0]));
    }
    break;

  case 315: /* expression_block: open_block expressions close_block "finally" open_block expressions close_block  */
                                                                                                                        {
        auto pB = (ExprBlock *) (yyvsp[-5].pExpression);
        auto pF = (ExprBlock *) (yyvsp[-1].pExpression);
        swap ( pB->finalList, pF->list );
        (yyval.pExpression) = (yyvsp[-5].pExpression);
        (yyval.pExpression)->at = tokRangeAt(scanner,(yylsp[-6]),(yylsp[0]));
        // gc_node — don't delete Expression
    }
    break;

  case 316: /* expr_call_pipe: expr expr_full_block_assumed_piped  */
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

  case 317: /* expr_call_pipe: expression_keyword expr_full_block_assumed_piped  */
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

  case 318: /* expr_call_pipe: "generator" '<' type_declaration_no_options '>' optional_capture_list expr_full_block_assumed_piped  */
                                                                                                                                             {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-3].pTypeDecl),(yyvsp[-1].pCaptList),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 319: /* expression_any: semicolon  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 320: /* expression_any: expr_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 321: /* expression_any: expr_keyword  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 322: /* expression_any: expr_assign_pipe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 323: /* expression_any: expr_assign semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 324: /* expression_any: expression_delete semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 325: /* expression_any: expression_let  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 326: /* expression_any: expression_while_loop  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 327: /* expression_any: expression_unsafe  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 328: /* expression_any: expression_with  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 329: /* expression_any: expression_with_alias  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 330: /* expression_any: expression_for_loop  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 331: /* expression_any: expression_break semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 332: /* expression_any: expression_continue semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 333: /* expression_any: expression_return  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 334: /* expression_any: expression_yield  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 335: /* expression_any: expression_if_then_else  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 336: /* expression_any: expression_try_catch  */
                                            { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 337: /* expression_any: expression_label semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 338: /* expression_any: expression_goto semicolon  */
                                                  { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 339: /* expression_any: "pass" semicolon  */
                                                  { (yyval.pExpression) = nullptr; }
    break;

  case 340: /* expressions: %empty  */
        {
        (yyval.pExpression) = new ExprBlock();
        (yyval.pExpression)->at = LineInfo(yyextra->g_FileAccessStack.back(),
            yylloc.first_column,yylloc.first_line,yylloc.last_column,yylloc.last_line);
    }
    break;

  case 341: /* expressions: expressions expression_any  */
                                                        {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
        if ( (yyvsp[0].pExpression) ) {
            static_cast<ExprBlock*>((yyvsp[-1].pExpression))->list.push_back((yyvsp[0].pExpression));
        }
    }
    break;

  case 342: /* expressions: expressions error  */
                                 {
        (void)(yyvsp[-1].pExpression); /* gc_node — don't delete Expression */ (yyval.pExpression) = nullptr; YYABORT;
    }
    break;

  case 343: /* expr_keyword: "keyword" expr expression_block  */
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

  case 344: /* optional_expr_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 345: /* optional_expr_list: expr_list optional_comma  */
                                            { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 346: /* optional_expr_list_in_braces: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 347: /* optional_expr_list_in_braces: '(' optional_expr_list optional_comma ')'  */
                                                             { (yyval.pExpression) = (yyvsp[-2].pExpression); }
    break;

  case 348: /* optional_expr_map_tuple_list: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 349: /* optional_expr_map_tuple_list: expr_map_tuple_list optional_comma  */
                                                      { (yyval.pExpression) = (yyvsp[-1].pExpression); }
    break;

  case 350: /* type_declaration_no_options_list: type_declaration  */
                               {
        (yyval.pTypeDeclList) = new vector<Expression *>();
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 351: /* type_declaration_no_options_list: type_declaration_no_options_list c_or_s type_declaration  */
                                                                              {
        (yyval.pTypeDeclList) = (yyvsp[-2].pTypeDeclList);
        (yyval.pTypeDeclList)->push_back(new ExprTypeDecl(tokAt(scanner,(yylsp[0])),(yyvsp[0].pTypeDecl)));
    }
    break;

  case 352: /* $@9: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 353: /* $@10: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 354: /* expression_keyword: "keyword" '<' $@9 type_declaration_no_options_list '>' $@10 expr  */
                                                                                                                                                                                         {
        auto pCall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),*(yyvsp[-6].s));
        pCall->arguments = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        delete (yyvsp[-6].s);
        (yyval.pExpression) = pCall;
    }
    break;

  case 355: /* $@11: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 356: /* $@12: %empty  */
                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 357: /* expression_keyword: "type function" '<' $@11 type_declaration_no_options_list '>' $@12 optional_expr_list_in_braces  */
                                                                                                                                                                                                                       {
        auto pCall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),*(yyvsp[-6].s));
        pCall->arguments = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        delete (yyvsp[-6].s);
        (yyval.pExpression) = pCall;
    }
    break;

  case 358: /* expr_pipe: expr_assign " <|" expr_block  */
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

  case 359: /* expr_pipe: "@ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 360: /* expr_pipe: "@@ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 361: /* expr_pipe: "$ <|" expr_block  */
                               {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 362: /* expr_pipe: expr_call_pipe  */
                             {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 363: /* name_in_namespace: "name"  */
                                               { (yyval.s) = (yyvsp[0].s); }
    break;

  case 364: /* name_in_namespace: "name" "::" "name"  */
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

  case 365: /* name_in_namespace: "::" "name"  */
                                               { *(yyvsp[0].s) = "::" + *(yyvsp[0].s); (yyval.s) = (yyvsp[0].s); }
    break;

  case 366: /* expression_delete: "delete" expr  */
                                      {
        (yyval.pExpression) = new ExprDelete(tokAt(scanner,(yylsp[-1])), (yyvsp[0].pExpression));
    }
    break;

  case 367: /* expression_delete: "delete" "explicit" expr  */
                                                   {
        auto delExpr = new ExprDelete(tokAt(scanner,(yylsp[-2])), (yyvsp[0].pExpression));
        delExpr->native = true;
        (yyval.pExpression) = delExpr;
    }
    break;

  case 368: /* $@13: %empty  */
           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 369: /* $@14: %empty  */
                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 370: /* new_type_declaration: '<' $@13 type_declaration '>' $@14  */
                                                                                                                                                {
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 371: /* new_type_declaration: structure_type_declaration  */
                                               {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 372: /* expr_new: "new" new_type_declaration  */
                                                       {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pTypeDecl),false);
    }
    break;

  case 373: /* expr_new: "new" new_type_declaration '(' use_initializer ')'  */
                                                                                     {
        (yyval.pExpression) = new ExprNew(tokAt(scanner,(yylsp[-4])),(yyvsp[-3].pTypeDecl),true);
        ((ExprNew *)(yyval.pExpression))->initializer = (yyvsp[-1].b);
    }
    break;

  case 374: /* expr_new: "new" new_type_declaration '(' expr_list ')'  */
                                                                                    {
        auto pNew = new ExprNew(tokAt(scanner,(yylsp[-4])),(yyvsp[-3].pTypeDecl),true);
        (yyval.pExpression) = parseFunctionArguments(pNew,(yyvsp[-1].pExpression));
    }
    break;

  case 375: /* expr_new: "new" new_type_declaration '(' make_struct_single ')'  */
                                                                                      {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-3]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-4])),(yyvsp[-1].pExpression));
    }
    break;

  case 376: /* expr_new: "new" new_type_declaration '(' "uninitialized" make_struct_single ')'  */
                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-4]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-4].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false; // $init;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-5])),(yyvsp[-1].pExpression));
    }
    break;

  case 377: /* expr_new: "new" make_decl  */
                                    {
        (yyval.pExpression) = new ExprAscend(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 378: /* expression_break: "break"  */
                       { (yyval.pExpression) = new ExprBreak(tokAt(scanner,(yylsp[0]))); }
    break;

  case 379: /* expression_continue: "continue"  */
                          { (yyval.pExpression) = new ExprContinue(tokAt(scanner,(yylsp[0]))); }
    break;

  case 380: /* expression_return_no_pipe: "return"  */
                        {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[0])),nullptr);
    }
    break;

  case 381: /* expression_return_no_pipe: "return" expr_list  */
                                           {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[-1])),sequenceToTuple((yyvsp[0].pExpression)));
    }
    break;

  case 382: /* expression_return_no_pipe: "return" "<-" expr_list  */
                                                  {
        auto pRet = new ExprReturn(tokAt(scanner,(yylsp[-2])),sequenceToTuple((yyvsp[0].pExpression)));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 383: /* expression_return: expression_return_no_pipe semicolon  */
                                                    {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 384: /* expression_return: "return" expr_pipe  */
                                           {
        (yyval.pExpression) = new ExprReturn(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 385: /* expression_return: "return" "<-" expr_pipe  */
                                                  {
        auto pRet = new ExprReturn(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 386: /* expression_yield_no_pipe: "yield" expr  */
                                     {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 387: /* expression_yield_no_pipe: "yield" "<-" expr  */
                                            {
        auto pRet = new ExprYield(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 388: /* expression_yield: expression_yield_no_pipe semicolon  */
                                                   {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 389: /* expression_yield: "yield" expr_pipe  */
                                          {
        (yyval.pExpression) = new ExprYield(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression));
    }
    break;

  case 390: /* expression_yield: "yield" "<-" expr_pipe  */
                                                 {
        auto pRet = new ExprYield(tokAt(scanner,(yylsp[-2])),(yyvsp[0].pExpression));
        pRet->moveSemantics = true;
        (yyval.pExpression) = pRet;
    }
    break;

  case 391: /* expression_try_catch: "try" expression_block "recover" expression_block  */
                                                                                       {
        (yyval.pExpression) = new ExprTryCatch(tokAt(scanner,(yylsp[-3])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 392: /* kwd_let_var_or_nothing: "let"  */
                 { (yyval.b) = true; }
    break;

  case 393: /* kwd_let_var_or_nothing: "var"  */
                 { (yyval.b) = false; }
    break;

  case 394: /* kwd_let_var_or_nothing: %empty  */
                    { (yyval.b) = true; }
    break;

  case 395: /* kwd_let: "let"  */
                 { (yyval.b) = true; }
    break;

  case 396: /* kwd_let: "var"  */
                 { (yyval.b) = false; }
    break;

  case 397: /* optional_in_scope: "inscope"  */
                    { (yyval.b) = true; }
    break;

  case 398: /* optional_in_scope: %empty  */
                     { (yyval.b) = false; }
    break;

  case 399: /* tuple_expansion: "name"  */
                    {
        (yyval.pNameList) = new vector<string>();
        (yyval.pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 400: /* tuple_expansion: tuple_expansion ',' "name"  */
                                             {
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        delete (yyvsp[0].s);
        (yyval.pNameList) = (yyvsp[-2].pNameList);
    }
    break;

  case 401: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-7].pNameList),tokAt(scanner,(yylsp[-7])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 402: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                                   {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 403: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 404: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                           {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 405: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-6])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-6].pNameList),tokAt(scanner,(yylsp[-6])),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 406: /* tuple_expansion_variable_declaration: "[[" tuple_expansion ']' ']' optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                           {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-5])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 407: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                        {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-5])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameList),tokAt(scanner,(yylsp[-5])),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 408: /* tuple_expansion_variable_declaration: '(' tuple_expansion ')' optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                   {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameList),tokAt(scanner,(yylsp[-4])),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->isTupleExpansion = true;
    }
    break;

  case 409: /* expression_let: kwd_let optional_in_scope let_variable_declaration  */
                                                                 {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 410: /* expression_let: kwd_let optional_in_scope tuple_expansion_variable_declaration  */
                                                                             {
        (yyval.pExpression) = ast_Let(scanner,(yyvsp[-2].b),(yyvsp[-1].b),(yyvsp[0].pVarDecl),tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 411: /* $@15: %empty  */
                          { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 412: /* $@16: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 413: /* expr_cast: "cast" '<' $@15 type_declaration_no_options '>' $@16 expr  */
                                                                                                                                                                                    {
        (yyval.pExpression) = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
    }
    break;

  case 414: /* $@17: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 415: /* $@18: %empty  */
                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 416: /* expr_cast: "upcast" '<' $@17 type_declaration_no_options '>' $@18 expr  */
                                                                                                                                                                                      {
        auto pCast = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
        pCast->upcast = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 417: /* $@19: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 418: /* $@20: %empty  */
                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 419: /* expr_cast: "reinterpret" '<' $@19 type_declaration_no_options '>' $@20 expr  */
                                                                                                                                                                                           {
        auto pCast = new ExprCast(tokAt(scanner,(yylsp[-6])),(yyvsp[0].pExpression),(yyvsp[-3].pTypeDecl));
        pCast->reinterpret = true;
        (yyval.pExpression) = pCast;
    }
    break;

  case 420: /* $@21: %empty  */
                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 421: /* $@22: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 422: /* expr_type_decl: "type" '<' $@21 type_declaration '>' $@22  */
                                                                                                                                                          {
        (yyval.pExpression) = new ExprTypeDecl(tokAt(scanner,(yylsp[-5])),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 423: /* expr_type_info: "typeinfo" '(' name_in_namespace expr ')'  */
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

  case 424: /* expr_type_info: "typeinfo" '(' name_in_namespace '<' "name" '>' expr ')'  */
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

  case 425: /* expr_type_info: "typeinfo" '(' name_in_namespace '<' "name" c_or_s "name" '>' expr ')'  */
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

  case 426: /* expr_type_info: "typeinfo" name_in_namespace '(' expr ')'  */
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

  case 427: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" '>' '(' expr ')'  */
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

  case 428: /* expr_type_info: "typeinfo" name_in_namespace '<' "name" "end of expression" "name" '>' '(' expr ')'  */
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

  case 429: /* expr_list: expr  */
                      {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 430: /* expr_list: expr_list ',' expr  */
                                            {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yylsp[-2])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 431: /* block_or_simple_block: expression_block  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 432: /* block_or_simple_block: "=>" expr  */
                                        {
            auto retE = new ExprReturn(tokAt(scanner,(yylsp[-1])), (yyvsp[0].pExpression));
            auto blkE = new ExprBlock();
            blkE->at = tokAt(scanner,(yylsp[-1]));
            blkE->generated = true;
            blkE->list.push_back(retE);
            (yyval.pExpression) = blkE;
    }
    break;

  case 433: /* block_or_simple_block: "=>" "<-" expr  */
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

  case 434: /* block_or_lambda: '$'  */
                { (yyval.i) = 0;   /* block */  }
    break;

  case 435: /* block_or_lambda: '@'  */
                { (yyval.i) = 1;   /* lambda */ }
    break;

  case 436: /* block_or_lambda: '@' '@'  */
                { (yyval.i) = 2;   /* local function */ }
    break;

  case 437: /* capture_entry: '&' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_reference); delete (yyvsp[0].s); }
    break;

  case 438: /* capture_entry: '=' "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_copy); delete (yyvsp[0].s); }
    break;

  case 439: /* capture_entry: "<-" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_move); delete (yyvsp[0].s); }
    break;

  case 440: /* capture_entry: ":=" "name"  */
                                    { (yyval.pCapt) = new CaptureEntry(*(yyvsp[0].s),CaptureMode::capture_by_clone); delete (yyvsp[0].s); }
    break;

  case 441: /* capture_entry: "name" '(' "name" ')'  */
                                    { (yyval.pCapt) = ast_makeCaptureEntry(scanner,tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s),*(yyvsp[-1].s)); delete (yyvsp[-3].s); delete (yyvsp[-1].s); }
    break;

  case 442: /* capture_list: capture_entry  */
                         {
        (yyval.pCaptList) = new vector<CaptureEntry>();
        (yyval.pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
    }
    break;

  case 443: /* capture_list: capture_list ',' capture_entry  */
                                               {
        (yyvsp[-2].pCaptList)->push_back(*(yyvsp[0].pCapt));
        delete (yyvsp[0].pCapt);
        (yyval.pCaptList) = (yyvsp[-2].pCaptList);
    }
    break;

  case 444: /* optional_capture_list: %empty  */
        { (yyval.pCaptList) = nullptr; }
    break;

  case 445: /* optional_capture_list: "[[" capture_list ']' ']'  */
                                         { (yyval.pCaptList) = (yyvsp[-2].pCaptList); }
    break;

  case 446: /* optional_capture_list: "capture" '(' capture_list ')'  */
                                             { (yyval.pCaptList) = (yyvsp[-1].pCaptList); }
    break;

  case 447: /* expr_block: expression_block  */
                                            {
        ExprBlock * closure = (ExprBlock *) (yyvsp[0].pExpression);
        (yyval.pExpression) = new ExprMakeBlock(tokAt(scanner,(yylsp[0])),(yyvsp[0].pExpression));
        closure->returnType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
    }
    break;

  case 448: /* expr_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type block_or_simple_block  */
                                                                                            {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-5].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 449: /* expr_full_block: block_or_lambda optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type block_or_simple_block  */
                                                                                            {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-5].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 450: /* $@23: %empty  */
                             {  yyextra->das_need_oxford_comma = false; }
    break;

  case 451: /* expr_full_block_assumed_piped: block_or_lambda $@23 optional_annotation_list optional_capture_list optional_function_argument_list optional_function_type expression_block  */
                                                                                       {
        (yyval.pExpression) = ast_makeBlock(scanner,(yyvsp[-6].i),(yyvsp[-4].faList),(yyvsp[-3].pCaptList),(yyvsp[-2].pVarDeclList),(yyvsp[-1].pTypeDecl),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[-4])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 452: /* expr_numeric_const: "integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt>(tokAt(scanner,(yylsp[0])),(int32_t)(yyvsp[0].i)); }
    break;

  case 453: /* expr_numeric_const: "unsigned integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt>(tokAt(scanner,(yylsp[0])),(uint32_t)(yyvsp[0].ui)); }
    break;

  case 454: /* expr_numeric_const: "long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),(int64_t)(yyvsp[0].i64)); }
    break;

  case 455: /* expr_numeric_const: '-' "int64 minimum magnitude (requires minus)"  */
                                             { (yyval.pExpression) = newConstLiteral<ExprConstInt64>(tokAt(scanner,(yylsp[0])),int64_t(INT64_MIN)); }
    break;

  case 456: /* expr_numeric_const: "unsigned long integer constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt64>(tokAt(scanner,(yylsp[0])),(uint64_t)(yyvsp[0].ui64)); }
    break;

  case 457: /* expr_numeric_const: "unsigned int8 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstUInt8>(tokAt(scanner,(yylsp[0])),(uint8_t)(yyvsp[0].ui)); }
    break;

  case 458: /* expr_numeric_const: "floating point constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 459: /* expr_numeric_const: "float16 constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstFloat16>(tokAt(scanner,(yylsp[0])),(float)(yyvsp[0].fd)); }
    break;

  case 460: /* expr_numeric_const: "double constant"  */
                                              { (yyval.pExpression) = newConstLiteral<ExprConstDouble>(tokAt(scanner,(yylsp[0])),(double)(yyvsp[0].d)); }
    break;

  case 461: /* expr_assign: expr  */
                                             { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 462: /* expr_assign: expr '=' expr  */
                                             { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 463: /* expr_assign: expr "<-" expr  */
                                             { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 464: /* expr_assign: expr ":=" expr  */
                                             { (yyval.pExpression) = new ExprClone(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 465: /* expr_assign: expr "&=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 466: /* expr_assign: expr "|=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 467: /* expr_assign: expr "^=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 468: /* expr_assign: expr "&&=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 469: /* expr_assign: expr "||=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 470: /* expr_assign: expr "^^=" expr  */
                                                { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 471: /* expr_assign: expr "+=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 472: /* expr_assign: expr "-=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 473: /* expr_assign: expr "*=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 474: /* expr_assign: expr "/=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 475: /* expr_assign: expr "%=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 476: /* expr_assign: expr "<<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 477: /* expr_assign: expr ">>=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 478: /* expr_assign: expr "<<<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 479: /* expr_assign: expr ">>>=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 480: /* expr_assign_pipe_right: "@ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 481: /* expr_assign_pipe_right: "@@ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 482: /* expr_assign_pipe_right: "$ <|" expr_block  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 483: /* expr_assign_pipe_right: expr_call_pipe  */
                                   { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 484: /* expr_assign_pipe: expr '=' expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprCopy(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 485: /* expr_assign_pipe: expr "<-" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprMove(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 486: /* expr_assign_pipe: expr "&=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 487: /* expr_assign_pipe: expr "|=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 488: /* expr_assign_pipe: expr "^=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 489: /* expr_assign_pipe: expr "&&=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 490: /* expr_assign_pipe: expr "||=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 491: /* expr_assign_pipe: expr "^^=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 492: /* expr_assign_pipe: expr "+=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 493: /* expr_assign_pipe: expr "-=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 494: /* expr_assign_pipe: expr "*=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 495: /* expr_assign_pipe: expr "/=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 496: /* expr_assign_pipe: expr "%=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 497: /* expr_assign_pipe: expr "<<=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 498: /* expr_assign_pipe: expr ">>=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 499: /* expr_assign_pipe: expr "<<<=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 500: /* expr_assign_pipe: expr ">>>=" expr_assign_pipe_right  */
                                                                  { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 501: /* expr_named_call: name_in_namespace '(' '[' make_struct_fields ']' ')'  */
                                                                         {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-5])),*(yyvsp[-5].s));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 502: /* expr_named_call: name_in_namespace '(' expr_list ',' '[' make_struct_fields ']' ')'  */
                                                                                                  {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-7])),*(yyvsp[-7].s));
        nc->nonNamedArguments = sequenceToList((yyvsp[-5].pExpression));
        nc->arguments = (yyvsp[-2].pMakeStruct);
        delete (yyvsp[-7].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 503: /* expr_method_call: expr "->" "name" '(' ')'  */
                                                         {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 504: /* expr_method_call: expr "->" "name" '(' expr_list ')'  */
                                                                              {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 505: /* func_addr_name: name_in_namespace  */
                                    {
        (yyval.pExpression) = new ExprAddr(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 506: /* func_addr_name: "$i" '(' expr ')'  */
                                          {
        auto expr = new ExprAddr(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression), expr, "i");
    }
    break;

  case 507: /* func_addr_expr: '@' '@' func_addr_name  */
                                          {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 508: /* $@24: %empty  */
                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 509: /* $@25: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 510: /* func_addr_expr: '@' '@' '<' $@24 type_declaration_no_options '>' $@25 func_addr_name  */
                                                                                                                                                                                           {
        auto expr = (ExprAddr *) ((yyvsp[0].pExpression)->rtti_isAddr() ? (yyvsp[0].pExpression) : (((ExprTag *) (yyvsp[0].pExpression))->value));
        expr->funcType = (yyvsp[-3].pTypeDecl);
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 511: /* $@26: %empty  */
                    { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 512: /* $@27: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 513: /* func_addr_expr: '@' '@' '<' $@26 optional_function_argument_list optional_function_type '>' $@27 func_addr_name  */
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

  case 514: /* expr_field: expr '.' "name"  */
                                              {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 515: /* expr_field: expr '.' '.' "name"  */
                                                  {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true);
        delete (yyvsp[0].s);
    }
    break;

  case 516: /* expr_field: expr '.' "name" '(' ')'  */
                                                      {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), *(yyvsp[-2].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        delete (yyvsp[-2].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 517: /* expr_field: expr '.' "name" '(' expr_list ')'  */
                                                                           {
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), *(yyvsp[-3].s));
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        delete (yyvsp[-3].s);
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 518: /* expr_field: expr '.' "name" '(' '[' make_struct_fields ']' ')'  */
                                                                                       {
        auto nc = new ExprNamedCall(tokAt(scanner,(yylsp[-5])),*(yyvsp[-5].s));
        nc->methodCall = true;
        nc->arguments = (yyvsp[-2].pMakeStruct);
        nc->nonNamedArguments.push_back((yyvsp[-7].pExpression));
        delete (yyvsp[-5].s);
        (yyval.pExpression) = nc;
    }
    break;

  case 519: /* expr_field: expr '.' basic_type_declaration '(' ')'  */
                                                                        {
        auto method_name = das_to_string((yyvsp[-2].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-4]),(yyloc));
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 520: /* expr_field: expr '.' basic_type_declaration '(' expr_list ')'  */
                                                                                             {
        auto method_name = das_to_string((yyvsp[-3].type));
        auto pInvoke = makeInvokeMethod(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-3])), (yyvsp[-5].pExpression), method_name);
        pInvoke->atEnclosure = tokRangeAt(scanner,(yylsp[-5]),(yyloc));
        auto callArgs = sequenceToList((yyvsp[-1].pExpression));
        pInvoke->arguments.insert ( pInvoke->arguments.end(), callArgs.begin(), callArgs.end() );
        (yyval.pExpression) = pInvoke;
    }
    break;

  case 521: /* $@28: %empty  */
                               { yyextra->das_suppress_errors=true; }
    break;

  case 522: /* $@29: %empty  */
                                                                            { yyextra->das_suppress_errors=false; }
    break;

  case 523: /* expr_field: expr '.' $@28 error $@29  */
                                                                                                                    {
        (yyval.pExpression) = new ExprField(tokAt(scanner,(yylsp[-3])), tokAt(scanner,(yylsp[-3])), (yyvsp[-4].pExpression), "");
        yyerrok;
    }
    break;

  case 524: /* expr_call: name_in_namespace '(' ')'  */
                                               {
            (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])),*(yyvsp[-2].s));
            delete (yyvsp[-2].s);
    }
    break;

  case 525: /* expr_call: name_in_namespace '(' "uninitialized" ')'  */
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

  case 526: /* expr_call: name_in_namespace '(' make_struct_single ')'  */
                                                               {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-3]));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-3])),*(yyvsp[-3].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = true;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-3].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 527: /* expr_call: name_in_namespace '(' "uninitialized" make_struct_single ')'  */
                                                                                 {
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->at = tokAt(scanner,(yylsp[-4]));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[-4])),*(yyvsp[-4].s));
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = false;
            ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
            delete (yyvsp[-4].s);
            (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 528: /* expr_call: name_in_namespace '(' expr_list ')'  */
                                                                    {
            (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])),*(yyvsp[-3].s)),(yyvsp[-1].pExpression));
            delete (yyvsp[-3].s);
    }
    break;

  case 529: /* expr_call: basic_type_declaration '(' ')'  */
                                                    {
        (yyval.pExpression) = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-2])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-2].type)));
    }
    break;

  case 530: /* expr_call: basic_type_declaration '(' expr_list ')'  */
                                                                         {
        (yyval.pExpression) = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[-3].type))),(yyvsp[-1].pExpression));
    }
    break;

  case 531: /* expr: "null"  */
                                              { (yyval.pExpression) = new ExprConstPtr(tokAt(scanner,(yylsp[0])),nullptr); }
    break;

  case 532: /* expr: name_in_namespace  */
                                              { (yyval.pExpression) = new ExprVar(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 533: /* expr: expr_numeric_const  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 534: /* expr: expr_reader  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 535: /* expr: string_builder  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 536: /* expr: make_decl  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 537: /* expr: "true"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),true); }
    break;

  case 538: /* expr: "false"  */
                                              { (yyval.pExpression) = new ExprConstBool(tokAt(scanner,(yylsp[0])),false); }
    break;

  case 539: /* expr: expr_field  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 540: /* expr: expr_mtag  */
                                              { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 541: /* expr: '!' expr  */
                                              { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"!",(yyvsp[0].pExpression)); }
    break;

  case 542: /* expr: '~' expr  */
                                              { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"~",(yyvsp[0].pExpression)); }
    break;

  case 543: /* expr: '+' expr  */
                                                  { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"+",(yyvsp[0].pExpression)); }
    break;

  case 544: /* expr: '-' expr  */
                                                  { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"-",(yyvsp[0].pExpression)); }
    break;

  case 545: /* expr: expr "<<" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 546: /* expr: expr ">>" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 547: /* expr: expr "<<<" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<<<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 548: /* expr: expr ">>>" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">>>", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 549: /* expr: expr '+' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"+", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 550: /* expr: expr '-' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"-", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 551: /* expr: expr '*' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"*", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 552: /* expr: expr '/' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"/", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 553: /* expr: expr '%' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"%", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 554: /* expr: expr '<' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 555: /* expr: expr '>' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 556: /* expr: expr "==" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"==", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 557: /* expr: expr "!=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"!=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 558: /* expr: expr "<=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"<=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 559: /* expr: expr ">=" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),">=", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 560: /* expr: expr '&' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 561: /* expr: expr '|' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"|", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 562: /* expr: expr '^' expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 563: /* expr: expr "&&" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"&&", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 564: /* expr: expr "||" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"||", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 565: /* expr: expr "^^" expr  */
                                             { (yyval.pExpression) = new ExprOp2(tokAt(scanner,(yylsp[-1])),"^^", (yyvsp[-2].pExpression), (yyvsp[0].pExpression)); }
    break;

  case 566: /* expr: expr ".." expr  */
                                             {
        auto itv = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-1])),"interval");
        itv->arguments.push_back((yyvsp[-2].pExpression));
        itv->arguments.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = itv;
    }
    break;

  case 567: /* expr: "++" expr  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"++", (yyvsp[0].pExpression)); }
    break;

  case 568: /* expr: "--" expr  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[-1])),"--", (yyvsp[0].pExpression)); }
    break;

  case 569: /* expr: expr "++"  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[0])),"+++", (yyvsp[-1].pExpression)); }
    break;

  case 570: /* expr: expr "--"  */
                                                 { (yyval.pExpression) = new ExprOp1(tokAt(scanner,(yylsp[0])),"---", (yyvsp[-1].pExpression)); }
    break;

  case 571: /* expr: '(' expr_list optional_comma ')'  */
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

  case 572: /* expr: '(' make_struct_single ')'  */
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

  case 573: /* expr: expr '[' expr ']'  */
                                                 { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 574: /* expr: expr '.' '[' expr ']'  */
                                                     { (yyval.pExpression) = new ExprAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 575: /* expr: expr "?[" expr ']'  */
                                                 { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-3].pExpression), (yyvsp[-1].pExpression)); }
    break;

  case 576: /* expr: expr '.' "?[" expr ']'  */
                                                     { (yyval.pExpression) = new ExprSafeAt(tokAt(scanner,(yylsp[-2])), (yyvsp[-4].pExpression), (yyvsp[-1].pExpression), true); }
    break;

  case 577: /* expr: expr "?." "name"  */
                                                 { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-2].pExpression), *(yyvsp[0].s)); delete (yyvsp[0].s); }
    break;

  case 578: /* expr: expr '.' "?." "name"  */
                                                     { (yyval.pExpression) = new ExprSafeField(tokAt(scanner,(yylsp[-1])), tokAt(scanner,(yylsp[0])), (yyvsp[-3].pExpression), *(yyvsp[0].s), true); delete (yyvsp[0].s); }
    break;

  case 579: /* expr: func_addr_expr  */
                                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 580: /* expr: expr_call  */
                        { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 581: /* expr: '*' expr  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yylsp[-1])),(yyvsp[0].pExpression)); }
    break;

  case 582: /* expr: "deref" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprPtr2Ref(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression)); }
    break;

  case 583: /* expr: "addr" '(' expr ')'  */
                                                   { (yyval.pExpression) = new ExprRef2Ptr(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression)); }
    break;

  case 584: /* expr: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' ')'  */
                                                                                                              {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-4].pTypeDecl),(yyvsp[-2].pCaptList),nullptr,tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[-2])));
    }
    break;

  case 585: /* expr: "generator" '<' type_declaration_no_options '>' optional_capture_list '(' expr ')'  */
                                                                                                                            {
        (yyval.pExpression) = ast_makeGenerator(scanner,(yyvsp[-5].pTypeDecl),(yyvsp[-3].pCaptList),(yyvsp[-1].pExpression),tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-3])));
    }
    break;

  case 586: /* expr: expr "??" expr  */
                                                   { (yyval.pExpression) = new ExprNullCoalescing(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression)); }
    break;

  case 587: /* expr: expr '?' expr ':' expr  */
                                                          {
            (yyval.pExpression) = new ExprOp3(tokAt(scanner,(yylsp[-3])),"?",(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
        }
    break;

  case 588: /* $@30: %empty  */
                                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 589: /* $@31: %empty  */
                                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 590: /* expr: expr "is" "type" '<' $@30 type_declaration_no_options '>' $@31  */
                                                                                                                                                                                           {
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yylsp[-6])),(yyvsp[-7].pExpression),(yyvsp[-2].pTypeDecl));
    }
    break;

  case 591: /* expr: expr "is" basic_type_declaration  */
                                                               {
        auto vdecl = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc)));
        vdecl->at = tokAt(scanner,(yylsp[0]));
        (yyval.pExpression) = new ExprIs(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),vdecl);
    }
    break;

  case 592: /* expr: expr "is" "name"  */
                                              {
        (yyval.pExpression) = new ExprIsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 593: /* expr: expr "as" "name"  */
                                              {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 594: /* $@32: %empty  */
                                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 595: /* $@33: %empty  */
                                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 596: /* expr: expr "as" "type" '<' $@32 type_declaration '>' $@33  */
                                                                                                                                                                                {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-6])),(yyvsp[-7].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 597: /* expr: expr "as" basic_type_declaration  */
                                                               {
        (yyval.pExpression) = new ExprAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-2].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 598: /* expr: expr '?' "as" "name"  */
                                                  {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-3].pExpression),*(yyvsp[0].s));
        delete (yyvsp[0].s);
    }
    break;

  case 599: /* $@34: %empty  */
                                                   { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 600: /* $@35: %empty  */
                                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 601: /* expr: expr '?' "as" "type" '<' $@34 type_declaration '>' $@35  */
                                                                                                                                                                                    {
        auto vname = (yyvsp[-2].pTypeDecl)->describe();
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-6])),(yyvsp[-8].pExpression),vname);
        delete (yyvsp[-2].pTypeDecl);
    }
    break;

  case 602: /* expr: expr '?' "as" basic_type_declaration  */
                                                                   {
        (yyval.pExpression) = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-1])),(yyvsp[-3].pExpression),das_to_string((yyvsp[0].type)));
    }
    break;

  case 603: /* expr: expr_type_info  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 604: /* expr: expr_type_decl  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 605: /* expr: expr_cast  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 606: /* expr: expr_new  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 607: /* expr: expr_method_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 608: /* expr: expr_named_call  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 609: /* expr: expr_full_block  */
                                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 610: /* expr: expr "<|" expr  */
                                                { (yyval.pExpression) = ast_lpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 611: /* expr: expr "|>" expr  */
                                                { (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),(yyvsp[0].pExpression),tokAt(scanner,(yylsp[-1]))); }
    break;

  case 612: /* expr: expr "|>" basic_type_declaration  */
                                                          {
        auto fncall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[0])),tokAt(scanner,(yylsp[0])),das_to_string((yyvsp[0].type)));
        (yyval.pExpression) = ast_rpipe(scanner,(yyvsp[-2].pExpression),fncall,tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 613: /* expr: name_in_namespace "name"  */
                                                { (yyval.pExpression) = ast_NameName(scanner,(yyvsp[-1].s),(yyvsp[0].s),tokAt(scanner,(yylsp[-1])),tokAt(scanner,(yylsp[0]))); }
    break;

  case 614: /* expr: "unsafe" '(' expr ')'  */
                                         {
        (yyvsp[-1].pExpression)->alwaysSafe = true;
        (yyvsp[-1].pExpression)->userSaidItsSafe = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 615: /* expr: expression_keyword  */
                                { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 616: /* expr_mtag: "$$" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"e"); }
    break;

  case 617: /* expr_mtag: "$i" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"i"); }
    break;

  case 618: /* expr_mtag: "$v" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"v"); }
    break;

  case 619: /* expr_mtag: "$b" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"b"); }
    break;

  case 620: /* expr_mtag: "$a" '(' expr ')'  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),"a"); }
    break;

  case 621: /* expr_mtag: "..."  */
                                                     { (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[0])),nullptr,"..."); }
    break;

  case 622: /* expr_mtag: "$c" '(' expr ')' '(' ')'  */
                                                            {
            auto ccall = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-5])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``");
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-5])),(yyvsp[-3].pExpression),ccall,"c");
        }
    break;

  case 623: /* expr_mtag: "$c" '(' expr ')' '(' expr_list ')'  */
                                                                                {
            auto ccall = parseFunctionArguments(yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-6])),tokAt(scanner,(yylsp[0])),"``MACRO``TAG``CALL``"),(yyvsp[-1].pExpression));
            (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-6])),(yyvsp[-4].pExpression),ccall,"c");
        }
    break;

  case 624: /* expr_mtag: expr '.' "$f" '(' expr ')'  */
                                                                {
        auto cfield = new ExprField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 625: /* expr_mtag: expr "?." "$f" '(' expr ')'  */
                                                                 {
        auto cfield = new ExprSafeField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-5].pExpression), "``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 626: /* expr_mtag: expr '.' '.' "$f" '(' expr ')'  */
                                                                    {
        auto cfield = new ExprField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 627: /* expr_mtag: expr '.' "?." "$f" '(' expr ')'  */
                                                                     {
        auto cfield = new ExprSafeField(tokAt(scanner,(yylsp[-4])), tokAt(scanner,(yylsp[-1])), (yyvsp[-6].pExpression), "``MACRO``TAG``FIELD``", true);
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 628: /* expr_mtag: expr "as" "$f" '(' expr ')'  */
                                                                   {
        auto cfield = new ExprAsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 629: /* expr_mtag: expr '?' "as" "$f" '(' expr ')'  */
                                                                       {
        auto cfield = new ExprSafeAsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-6].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 630: /* expr_mtag: expr "is" "$f" '(' expr ')'  */
                                                                   {
        auto cfield = new ExprIsVariant(tokAt(scanner,(yylsp[-4])),(yyvsp[-5].pExpression),"``MACRO``TAG``FIELD``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression),cfield,"f");
    }
    break;

  case 631: /* expr_mtag: '@' '@' "$c" '(' expr ')'  */
                                                         {
        auto ccall = new ExprAddr(tokAt(scanner,(yylsp[-4])),"``MACRO``TAG``ADDR``");
        (yyval.pExpression) = new ExprTag(tokAt(scanner,(yylsp[-3])),(yyvsp[-1].pExpression),ccall,"c");
    }
    break;

  case 632: /* optional_field_annotation: %empty  */
                                                        { (yyval.aaList) = nullptr; }
    break;

  case 633: /* optional_field_annotation: "[[" annotation_argument_list ']' ']'  */
                                                        { (yyval.aaList) = (yyvsp[-2].aaList); /*this one is gone when BRABRA is disabled*/ }
    break;

  case 634: /* optional_field_annotation: metadata_argument_list  */
                                                        { (yyval.aaList) = (yyvsp[0].aaList); }
    break;

  case 635: /* optional_override: %empty  */
                      { (yyval.i) = OVERRIDE_NONE; }
    break;

  case 636: /* optional_override: "override"  */
                      { (yyval.i) = OVERRIDE_OVERRIDE; }
    break;

  case 637: /* optional_override: "sealed"  */
                      { (yyval.i) = OVERRIDE_SEALED; }
    break;

  case 638: /* optional_constant: %empty  */
                        { (yyval.b) = false; }
    break;

  case 639: /* optional_constant: "const"  */
                        { (yyval.b) = true; }
    break;

  case 640: /* optional_public_or_private_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 641: /* optional_public_or_private_member_variable: "public"  */
                        { (yyval.b) = false; }
    break;

  case 642: /* optional_public_or_private_member_variable: "private"  */
                        { (yyval.b) = true; }
    break;

  case 643: /* optional_static_member_variable: %empty  */
                        { (yyval.b) = false; }
    break;

  case 644: /* optional_static_member_variable: "static"  */
                        { (yyval.b) = true; }
    break;

  case 645: /* structure_variable_declaration: optional_field_annotation optional_static_member_variable optional_override optional_public_or_private_member_variable variable_declaration  */
                                                                                                                                                                                      {
        (yyvsp[0].pVarDecl)->override = (yyvsp[-2].i) == OVERRIDE_OVERRIDE;
        (yyvsp[0].pVarDecl)->sealed = (yyvsp[-2].i) == OVERRIDE_SEALED;
        (yyvsp[0].pVarDecl)->annotation = (yyvsp[-4].aaList);
        (yyvsp[0].pVarDecl)->isPrivate = (yyvsp[-1].b);
        (yyvsp[0].pVarDecl)->isStatic = (yyvsp[-3].b);
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 646: /* struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 647: /* struct_variable_declaration_list: struct_variable_declaration_list semicolon  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 648: /* $@36: %empty  */
                                                               { yyextra->das_force_oxford_comma=true;}
    break;

  case 649: /* struct_variable_declaration_list: struct_variable_declaration_list "typedef" $@36 "name" '=' type_declaration semicolon  */
                                                                                                                                                         {
        (yyval.pVarDeclList) = (yyvsp[-6].pVarDeclList);
        ast_structureAlias(scanner,(yyvsp[-3].s),(yyvsp[-1].pTypeDecl),tokAt(scanner,(yylsp[-5])));
    }
    break;

  case 650: /* $@37: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructureFields(tak);
        }
    }
    break;

  case 651: /* struct_variable_declaration_list: struct_variable_declaration_list $@37 structure_variable_declaration semicolon  */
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

  case 652: /* $@38: %empty  */
                                                                                                                     {
                yyextra->das_force_oxford_comma=true;
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-2]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 653: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list "def" optional_public_or_private_member_variable "abstract" optional_constant $@38 function_declaration_header semicolon  */
                                                          {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[-1]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDefAbstract(scanner,(yyvsp[-8].pVarDeclList),(yyvsp[-7].faList),(yyvsp[-5].b),(yyvsp[-3].b), (yyvsp[-1].pFuncDecl));
            }
    break;

  case 654: /* $@39: %empty  */
                                                                                                                                                                         {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeFunction(tak);
                }
            }
    break;

  case 655: /* struct_variable_declaration_list: struct_variable_declaration_list optional_annotation_list "def" optional_public_or_private_member_variable optional_static_member_variable optional_override optional_constant $@39 function_declaration_header expression_block  */
                                                                        {
                if ( !yyextra->g_CommentReaders.empty() ) {
                    auto tak = tokAt(scanner,(yylsp[0]));
                    for ( auto & crd : yyextra->g_CommentReaders ) crd->afterFunction((yyvsp[-1].pFuncDecl),tak);
                }
                (yyvsp[-1].pFuncDecl)->isTemplate = yyextra->g_thisStructure ? yyextra->g_thisStructure->isTemplate : false;
                (yyval.pVarDeclList) = ast_structVarDef(scanner,(yyvsp[-9].pVarDeclList),(yyvsp[-8].faList),(yyvsp[-5].b),(yyvsp[-6].b),(yyvsp[-4].i),(yyvsp[-3].b),(yyvsp[-1].pFuncDecl),(yyvsp[0].pExpression),tokRangeAt(scanner,(yylsp[-7]),(yylsp[0])),tokAt(scanner,(yylsp[-8])));
            }
    break;

  case 656: /* struct_variable_declaration_list: struct_variable_declaration_list '[' annotation_list ']' semicolon  */
                                                                                       {
        das_yyerror(scanner,"structure field or class method annotation expected to remain on the same line with the field or the class",
            tokAt(scanner,(yylsp[-2])), CompilationError::invalid_annotation);
        delete (yyvsp[-2].faList);
        (yyval.pVarDeclList) = (yyvsp[-4].pVarDeclList);
    }
    break;

  case 657: /* function_argument_declaration_no_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_no_type  */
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

  case 658: /* function_argument_declaration_type: optional_field_annotation kwd_let_var_or_nothing variable_declaration_type  */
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

  case 659: /* function_argument_declaration_type: "$a" '(' expr ')'  */
                                     {
            auto na = new vector<VariableNameAndPosition>();
            na->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1]))));
            auto decl = new VariableDeclaration(na, new TypeDecl(Type::none, tokAt(scanner,(yyloc))), (yyvsp[-1].pExpression));
            decl->pTypeDecl->isTag = true;
            (yyval.pVarDecl) = decl;
        }
    break;

  case 660: /* function_argument_list: function_argument_declaration_no_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 661: /* function_argument_list: function_argument_declaration_type  */
                                                                                      { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 662: /* function_argument_list: function_argument_declaration_no_type semicolon function_argument_list  */
                                                                                            { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 663: /* function_argument_list: function_argument_declaration_type semicolon function_argument_list  */
                                                                                            { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 664: /* function_argument_list: function_argument_declaration_type ',' function_argument_list  */
                                                                                      { (yyval.pVarDeclList) = (yyvsp[0].pVarDeclList); (yyvsp[0].pVarDeclList)->insert((yyvsp[0].pVarDeclList)->begin(),(yyvsp[-2].pVarDecl)); }
    break;

  case 665: /* tuple_type: type_declaration  */
                                    {
        (yyval.pVarDecl) = new VariableDeclaration(nullptr,(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 666: /* tuple_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 667: /* tuple_type_list: tuple_type  */
                                                       { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 668: /* tuple_type_list: tuple_type_list c_or_s tuple_type  */
                                                          { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 669: /* tuple_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 670: /* tuple_alias_type_list: tuple_alias_type_list c_or_s  */
                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 671: /* tuple_alias_type_list: tuple_alias_type_list tuple_type c_or_s  */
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

  case 672: /* variant_type: "name" ':' type_declaration  */
                                                   {
        auto na = new vector<VariableNameAndPosition>();
        na->push_back(VariableNameAndPosition(*(yyvsp[-2].s),"",tokAt(scanner,(yylsp[-2]))));
        (yyval.pVarDecl) = new VariableDeclaration(na,(yyvsp[0].pTypeDecl),nullptr);
        delete (yyvsp[-2].s);
    }
    break;

  case 673: /* variant_type_list: variant_type  */
                                                         { (yyval.pVarDeclList) = new vector<VariableDeclaration*>(); (yyval.pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 674: /* variant_type_list: variant_type_list c_or_s variant_type  */
                                                            { (yyval.pVarDeclList) = (yyvsp[-2].pVarDeclList); (yyvsp[-2].pVarDeclList)->push_back((yyvsp[0].pVarDecl)); }
    break;

  case 675: /* variant_alias_type_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 676: /* variant_alias_type_list: variant_alias_type_list c_or_s  */
                                           {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 677: /* variant_alias_type_list: variant_alias_type_list variant_type c_or_s  */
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

  case 678: /* copy_or_move: '='  */
                    { (yyval.b) = false; }
    break;

  case 679: /* copy_or_move: "<-"  */
                    { (yyval.b) = true; }
    break;

  case 680: /* variable_declaration_no_type: variable_name_with_pos_list  */
                                          {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[0])));
        autoT->ref = false;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[0].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 681: /* variable_declaration_no_type: variable_name_with_pos_list '&'  */
                                              {
        auto autoT = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-1])));
        autoT->ref = true;
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-1].pNameWithPosList),autoT,nullptr);
    }
    break;

  case 682: /* variable_declaration_no_type: variable_name_with_pos_list copy_or_move expr  */
                                                                       {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-2])));
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 683: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration  */
                                                                          {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-2].pNameWithPosList),(yyvsp[0].pTypeDecl),nullptr);
    }
    break;

  case 684: /* variable_declaration_type: variable_name_with_pos_list ':' type_declaration copy_or_move expr  */
                                                                                                      {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move = (yyvsp[-1].b);
    }
    break;

  case 685: /* variable_declaration: variable_declaration_type  */
                                        {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 686: /* variable_declaration: variable_declaration_no_type  */
                                           {
        (yyval.pVarDecl) = (yyvsp[0].pVarDecl);
    }
    break;

  case 687: /* copy_or_move_or_clone: '='  */
                    { (yyval.i) = CorM_COPY; }
    break;

  case 688: /* copy_or_move_or_clone: "<-"  */
                    { (yyval.i) = CorM_MOVE; }
    break;

  case 689: /* copy_or_move_or_clone: ":="  */
                    { (yyval.i) = CorM_CLONE; }
    break;

  case 690: /* optional_ref: %empty  */
            { (yyval.b) = false; }
    break;

  case 691: /* optional_ref: '&'  */
            { (yyval.b) = true; }
    break;

  case 692: /* let_variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 693: /* let_variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 694: /* let_variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 695: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name"  */
                                                             {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 696: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                               {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 697: /* let_variable_name_with_pos_list: let_variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                                   {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 698: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options semicolon  */
                                                                                                  {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),(yyvsp[-1].pTypeDecl),nullptr);
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 699: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr semicolon  */
                                                                                                                                        {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-5].pNameWithPosList),(yyvsp[-3].pTypeDecl),(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 700: /* let_variable_declaration: let_variable_name_with_pos_list ':' type_declaration_no_options copy_or_move_or_clone expr_pipe  */
                                                                                                                                   {
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),(yyvsp[-2].pTypeDecl),(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 701: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr semicolon  */
                                                                                                                {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-4])));
        typeDecl->ref = (yyvsp[-3].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-4].pNameWithPosList),typeDecl,(yyvsp[-1].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-2].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-2].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[-1]));
    }
    break;

  case 702: /* let_variable_declaration: let_variable_name_with_pos_list optional_ref copy_or_move_or_clone expr_pipe  */
                                                                                                           {
        auto typeDecl = new TypeDecl(Type::autoinfer, tokAt(scanner,(yylsp[-3])));
        typeDecl->ref = (yyvsp[-2].b);
        (yyval.pVarDecl) = new VariableDeclaration((yyvsp[-3].pNameWithPosList),typeDecl,(yyvsp[0].pExpression));
        (yyval.pVarDecl)->init_via_move  = ((yyvsp[-1].i) & CorM_MOVE) !=0;
        (yyval.pVarDecl)->init_via_clone = ((yyvsp[-1].i) & CorM_CLONE) !=0;
        (yyval.pVarDecl)->atEnd = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 703: /* global_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 704: /* global_variable_declaration_list: global_variable_declaration_list "end of line"  */
                                                         {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 705: /* $@40: %empty  */
                                               {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 706: /* global_variable_declaration_list: global_variable_declaration_list $@40 optional_field_annotation let_variable_declaration  */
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

  case 707: /* optional_shared: %empty  */
                     { (yyval.b) = false; }
    break;

  case 708: /* optional_shared: "shared"  */
                     { (yyval.b) = true; }
    break;

  case 709: /* optional_public_or_private_variable: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 710: /* optional_public_or_private_variable: "private"  */
                     { (yyval.b) = false; }
    break;

  case 711: /* optional_public_or_private_variable: "public"  */
                     { (yyval.b) = true; }
    break;

  case 712: /* global_let: kwd_let optional_shared optional_public_or_private_variable open_block global_variable_declaration_list close_block  */
                                                                                                                                                      {
        ast_globalLetList(scanner,(yyvsp[-5].b),(yyvsp[-4].b),(yyvsp[-3].b),(yyvsp[-1].pVarDeclList));
    }
    break;

  case 713: /* $@41: %empty  */
                                                                                        {
        yyextra->das_force_oxford_comma=true;
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeGlobalVariables(tak);
        }
    }
    break;

  case 714: /* global_let: kwd_let optional_shared optional_public_or_private_variable $@41 optional_field_annotation let_variable_declaration  */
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

  case 715: /* enum_list: %empty  */
        {
        (yyval.pEnumList) = new Enumeration();
    }
    break;

  case 716: /* enum_list: enum_list semicolon  */
                                {
        (yyval.pEnumList) = (yyvsp[-1].pEnumList);
    }
    break;

  case 717: /* enum_list: enum_list "name" semicolon  */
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

  case 718: /* enum_list: enum_list "name" '=' expr semicolon  */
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

  case 719: /* optional_public_or_private_alias: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 720: /* optional_public_or_private_alias: "private"  */
                     { (yyval.b) = false; }
    break;

  case 721: /* optional_public_or_private_alias: "public"  */
                     { (yyval.b) = true; }
    break;

  case 722: /* $@42: %empty  */
                                                         {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeAlias(pubename);
        }
    }
    break;

  case 723: /* single_alias: optional_public_or_private_alias "name" $@42 '=' type_declaration  */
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

  case 727: /* $@43: %empty  */
                    { yyextra->das_force_oxford_comma=true;}
    break;

  case 729: /* optional_public_or_private_enum: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 730: /* optional_public_or_private_enum: "private"  */
                     { (yyval.b) = false; }
    break;

  case 731: /* optional_public_or_private_enum: "public"  */
                     { (yyval.b) = true; }
    break;

  case 732: /* enum_name: "name"  */
                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumeration(pubename);
        }
        (yyval.pEnum) = ast_addEmptyEnum(scanner, (yyvsp[0].s), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 733: /* $@44: %empty  */
                                                                                                                       {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 734: /* $@45: %empty  */
                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
    }
    break;

  case 735: /* enum_declaration: optional_annotation_list "enum" optional_public_or_private_enum enum_name open_block $@44 enum_list $@45 close_block  */
                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-5].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-8].faList),tokAt(scanner,(yylsp[-8])),(yyvsp[-6].b),(yyvsp[-5].pEnum),(yyvsp[-2].pEnumList),Type::tInt);
    }
    break;

  case 736: /* $@46: %empty  */
                                                                                                                                                            {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeEnumerationEntries(tak);
        }
    }
    break;

  case 737: /* $@47: %empty  */
                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumerationEntries(tak);
        }
    }
    break;

  case 738: /* enum_declaration: optional_annotation_list "enum" optional_public_or_private_enum enum_name ':' enum_basic_type_declaration open_block $@46 enum_list $@47 close_block  */
                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto pubename = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterEnumeration((yyvsp[-7].pEnum)->name.c_str(),pubename);
        }
        ast_enumDeclaration(scanner,(yyvsp[-10].faList),tokAt(scanner,(yylsp[-10])),(yyvsp[-8].b),(yyvsp[-7].pEnum),(yyvsp[-2].pEnumList),(yyvsp[-5].type));
    }
    break;

  case 739: /* optional_structure_parent: %empty  */
                                        { (yyval.s) = nullptr; }
    break;

  case 740: /* optional_structure_parent: ':' name_in_namespace  */
                                        { (yyval.s) = (yyvsp[0].s); }
    break;

  case 741: /* optional_sealed: %empty  */
                        { (yyval.b) = false; }
    break;

  case 742: /* optional_sealed: "sealed"  */
                        { (yyval.b) = true; }
    break;

  case 743: /* structure_name: optional_sealed "name" optional_structure_parent  */
                                                                           {
        (yyval.pStructure) = ast_structureName(scanner,(yyvsp[-2].b),(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])),(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
    }
    break;

  case 744: /* class_or_struct: "class"  */
                    { (yyval.i) = CorS_Class; }
    break;

  case 745: /* class_or_struct: "struct"  */
                    { (yyval.i) = CorS_Struct; }
    break;

  case 746: /* class_or_struct: "class" "template"  */
                                 { (yyval.i) = CorS_ClassTemplate; }
    break;

  case 747: /* class_or_struct: "struct" "template"  */
                                 { (yyval.i) = CorS_StructTemplate; }
    break;

  case 748: /* optional_public_or_private_structure: %empty  */
                     { (yyval.b) = yyextra->g_Program->thisModule->isPublic; }
    break;

  case 749: /* optional_public_or_private_structure: "private"  */
                     { (yyval.b) = false; }
    break;

  case 750: /* optional_public_or_private_structure: "public"  */
                     { (yyval.b) = true; }
    break;

  case 751: /* optional_struct_variable_declaration_list: %empty  */
        {
        (yyval.pVarDeclList) = new vector<VariableDeclaration*>();
    }
    break;

  case 752: /* optional_struct_variable_declaration_list: open_block struct_variable_declaration_list close_block  */
                                                                      {
        (yyval.pVarDeclList) = (yyvsp[-1].pVarDeclList);
    }
    break;

  case 753: /* $@48: %empty  */
                                                                                                        {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto tak = tokAt(scanner,(yylsp[-1]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeStructure(tak);
        }
    }
    break;

  case 754: /* $@49: %empty  */
                         {
        if ( (yyvsp[0].pStructure) ) {
            (yyvsp[0].pStructure)->isClass = (yyvsp[-3].i)==CorS_Class || (yyvsp[-3].i)==CorS_ClassTemplate;
            (yyvsp[0].pStructure)->isTemplate = (yyvsp[-3].i)==CorS_ClassTemplate || (yyvsp[-3].i)==CorS_StructTemplate;
            (yyvsp[0].pStructure)->privateStructure = !(yyvsp[-2].b);
        }
    }
    break;

  case 755: /* structure_declaration: optional_annotation_list class_or_struct optional_public_or_private_structure $@48 structure_name $@49 optional_struct_variable_declaration_list  */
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

  case 756: /* variable_name_with_pos_list: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 757: /* variable_name_with_pos_list: "$i" '(' expr ')'  */
                                     {
        auto pSL = new vector<VariableNameAndPosition>();
        pSL->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = pSL;
    }
    break;

  case 758: /* variable_name_with_pos_list: "name" "aka" "name"  */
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

  case 759: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name"  */
                                                         {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[0].s),"",tokAt(scanner,(yylsp[0]))));
        (yyval.pNameWithPosList) = (yyvsp[-2].pNameWithPosList);
        delete (yyvsp[0].s);
    }
    break;

  case 760: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "$i" '(' expr ')'  */
                                                                           {
        (yyvsp[-5].pNameWithPosList)->push_back(VariableNameAndPosition("``MACRO``TAG``","",tokAt(scanner,(yylsp[-1])),(yyvsp[-1].pExpression)));
        (yyval.pNameWithPosList) = (yyvsp[-5].pNameWithPosList);
    }
    break;

  case 761: /* variable_name_with_pos_list: variable_name_with_pos_list ',' "name" "aka" "name"  */
                                                                               {
        das_checkName(scanner,*(yyvsp[-2].s),tokAt(scanner,(yylsp[-2])));
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-4].pNameWithPosList)->push_back(VariableNameAndPosition(*(yyvsp[-2].s),*(yyvsp[0].s),tokAt(scanner,(yylsp[-2]))));
        (yyval.pNameWithPosList) = (yyvsp[-4].pNameWithPosList);
        delete (yyvsp[-2].s);
        delete (yyvsp[0].s);
    }
    break;

  case 762: /* basic_type_declaration: "bool"  */
                        { (yyval.type) = Type::tBool; }
    break;

  case 763: /* basic_type_declaration: "string"  */
                        { (yyval.type) = Type::tString; }
    break;

  case 764: /* basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 765: /* basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 766: /* basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 767: /* basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 768: /* basic_type_declaration: "int2"  */
                        { (yyval.type) = Type::tInt2; }
    break;

  case 769: /* basic_type_declaration: "int3"  */
                        { (yyval.type) = Type::tInt3; }
    break;

  case 770: /* basic_type_declaration: "int4"  */
                        { (yyval.type) = Type::tInt4; }
    break;

  case 771: /* basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 772: /* basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 773: /* basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 774: /* basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 775: /* basic_type_declaration: "uint2"  */
                        { (yyval.type) = Type::tUInt2; }
    break;

  case 776: /* basic_type_declaration: "uint3"  */
                        { (yyval.type) = Type::tUInt3; }
    break;

  case 777: /* basic_type_declaration: "uint4"  */
                        { (yyval.type) = Type::tUInt4; }
    break;

  case 778: /* basic_type_declaration: "float"  */
                        { (yyval.type) = Type::tFloat; }
    break;

  case 779: /* basic_type_declaration: "float2"  */
                        { (yyval.type) = Type::tFloat2; }
    break;

  case 780: /* basic_type_declaration: "float3"  */
                        { (yyval.type) = Type::tFloat3; }
    break;

  case 781: /* basic_type_declaration: "float4"  */
                        { (yyval.type) = Type::tFloat4; }
    break;

  case 782: /* basic_type_declaration: "float16"  */
                        { (yyval.type) = Type::tFloat16; }
    break;

  case 783: /* basic_type_declaration: "half2"  */
                        { (yyval.type) = Type::tHalf2; }
    break;

  case 784: /* basic_type_declaration: "half3"  */
                        { (yyval.type) = Type::tHalf3; }
    break;

  case 785: /* basic_type_declaration: "half4"  */
                        { (yyval.type) = Type::tHalf4; }
    break;

  case 786: /* basic_type_declaration: "half8"  */
                        { (yyval.type) = Type::tHalf8; }
    break;

  case 787: /* basic_type_declaration: "short2"  */
                        { (yyval.type) = Type::tShort2; }
    break;

  case 788: /* basic_type_declaration: "short3"  */
                        { (yyval.type) = Type::tShort3; }
    break;

  case 789: /* basic_type_declaration: "short4"  */
                        { (yyval.type) = Type::tShort4; }
    break;

  case 790: /* basic_type_declaration: "short8"  */
                        { (yyval.type) = Type::tShort8; }
    break;

  case 791: /* basic_type_declaration: "ushort2"  */
                        { (yyval.type) = Type::tUShort2; }
    break;

  case 792: /* basic_type_declaration: "ushort3"  */
                        { (yyval.type) = Type::tUShort3; }
    break;

  case 793: /* basic_type_declaration: "ushort4"  */
                        { (yyval.type) = Type::tUShort4; }
    break;

  case 794: /* basic_type_declaration: "ushort8"  */
                        { (yyval.type) = Type::tUShort8; }
    break;

  case 795: /* basic_type_declaration: "byte2"  */
                        { (yyval.type) = Type::tByte2; }
    break;

  case 796: /* basic_type_declaration: "byte3"  */
                        { (yyval.type) = Type::tByte3; }
    break;

  case 797: /* basic_type_declaration: "byte4"  */
                        { (yyval.type) = Type::tByte4; }
    break;

  case 798: /* basic_type_declaration: "byte8"  */
                        { (yyval.type) = Type::tByte8; }
    break;

  case 799: /* basic_type_declaration: "byte16"  */
                        { (yyval.type) = Type::tByte16; }
    break;

  case 800: /* basic_type_declaration: "ubyte2"  */
                        { (yyval.type) = Type::tUByte2; }
    break;

  case 801: /* basic_type_declaration: "ubyte3"  */
                        { (yyval.type) = Type::tUByte3; }
    break;

  case 802: /* basic_type_declaration: "ubyte4"  */
                        { (yyval.type) = Type::tUByte4; }
    break;

  case 803: /* basic_type_declaration: "ubyte8"  */
                        { (yyval.type) = Type::tUByte8; }
    break;

  case 804: /* basic_type_declaration: "ubyte16"  */
                        { (yyval.type) = Type::tUByte16; }
    break;

  case 805: /* basic_type_declaration: "vfloat8"  */
                        { (yyval.type) = Type::tVFloat8; }
    break;

  case 806: /* basic_type_declaration: "vfloat16"  */
                        { (yyval.type) = Type::tVFloat16; }
    break;

  case 807: /* basic_type_declaration: "vint8"  */
                        { (yyval.type) = Type::tVInt8; }
    break;

  case 808: /* basic_type_declaration: "vint16"  */
                        { (yyval.type) = Type::tVInt16; }
    break;

  case 809: /* basic_type_declaration: "vuint8"  */
                        { (yyval.type) = Type::tVUInt8; }
    break;

  case 810: /* basic_type_declaration: "vuint16"  */
                        { (yyval.type) = Type::tVUInt16; }
    break;

  case 811: /* basic_type_declaration: "void"  */
                        { (yyval.type) = Type::tVoid; }
    break;

  case 812: /* basic_type_declaration: "range"  */
                        { (yyval.type) = Type::tRange; }
    break;

  case 813: /* basic_type_declaration: "urange"  */
                        { (yyval.type) = Type::tURange; }
    break;

  case 814: /* basic_type_declaration: "range64"  */
                        { (yyval.type) = Type::tRange64; }
    break;

  case 815: /* basic_type_declaration: "urange64"  */
                        { (yyval.type) = Type::tURange64; }
    break;

  case 816: /* basic_type_declaration: "double"  */
                        { (yyval.type) = Type::tDouble; }
    break;

  case 817: /* basic_type_declaration: "bitfield"  */
                        { (yyval.type) = Type::tBitfield; }
    break;

  case 818: /* enum_basic_type_declaration: "int"  */
                        { (yyval.type) = Type::tInt; }
    break;

  case 819: /* enum_basic_type_declaration: "int8"  */
                        { (yyval.type) = Type::tInt8; }
    break;

  case 820: /* enum_basic_type_declaration: "int16"  */
                        { (yyval.type) = Type::tInt16; }
    break;

  case 821: /* enum_basic_type_declaration: "uint"  */
                        { (yyval.type) = Type::tUInt; }
    break;

  case 822: /* enum_basic_type_declaration: "uint8"  */
                        { (yyval.type) = Type::tUInt8; }
    break;

  case 823: /* enum_basic_type_declaration: "uint16"  */
                        { (yyval.type) = Type::tUInt16; }
    break;

  case 824: /* enum_basic_type_declaration: "int64"  */
                        { (yyval.type) = Type::tInt64; }
    break;

  case 825: /* enum_basic_type_declaration: "uint64"  */
                        { (yyval.type) = Type::tUInt64; }
    break;

  case 826: /* structure_type_declaration: name_in_namespace  */
                                 {
        (yyval.pTypeDecl) = yyextra->g_Program->makeTypeDeclaration(tokAt(scanner,(yylsp[0])),*(yyvsp[0].s));
        if ( !(yyval.pTypeDecl) ) {
            (yyval.pTypeDecl) = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        }
        delete (yyvsp[0].s);
    }
    break;

  case 827: /* auto_type_declaration: "auto"  */
                       {
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
    }
    break;

  case 828: /* auto_type_declaration: "auto" '(' "name" ')'  */
                                            {
        das_checkName(scanner,*(yyvsp[-1].s),tokAt(scanner,(yylsp[-1])));
        (yyval.pTypeDecl) = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pTypeDecl)->alias = *(yyvsp[-1].s);
        delete (yyvsp[-1].s);
    }
    break;

  case 829: /* auto_type_declaration: "$t" '(' expr ')'  */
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

  case 830: /* bitfield_bits: "name"  */
                    {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        auto pSL = new vector<string>();
        pSL->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = pSL;
        delete (yyvsp[0].s);
    }
    break;

  case 831: /* bitfield_bits: bitfield_bits semicolon "name"  */
                                                 {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 832: /* bitfield_bits: bitfield_bits ',' "name"  */
                                           {
        das_checkName(scanner,*(yyvsp[0].s),tokAt(scanner,(yylsp[0])));
        (yyvsp[-2].pNameList)->push_back(*(yyvsp[0].s));
        (yyval.pNameList) = (yyvsp[-2].pNameList);
        delete (yyvsp[0].s);
    }
    break;

  case 833: /* bitfield_alias_bits: %empty  */
        {
        auto pSL = new vector<tuple<string,Expression *>>();
        (yyval.pNameExprList) = pSL;

    }
    break;

  case 834: /* bitfield_alias_bits: bitfield_alias_bits semicolon  */
                                            {
        (yyval.pNameExprList) = (yyvsp[-1].pNameExprList);
    }
    break;

  case 835: /* bitfield_alias_bits: bitfield_alias_bits "name" semicolon  */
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

  case 836: /* bitfield_alias_bits: bitfield_alias_bits "name" '=' expr semicolon  */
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

  case 837: /* bitfield_basic_type_declaration: %empty  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 838: /* bitfield_basic_type_declaration: ':' "uint8"  */
                             { (yyval.type) = Type::tBitfield8; }
    break;

  case 839: /* bitfield_basic_type_declaration: ':' "uint16"  */
                             { (yyval.type) = Type::tBitfield16; }
    break;

  case 840: /* bitfield_basic_type_declaration: ':' "uint"  */
                             { (yyval.type) = Type::tBitfield; }
    break;

  case 841: /* bitfield_basic_type_declaration: ':' "uint64"  */
                             { (yyval.type) = Type::tBitfield64; }
    break;

  case 842: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' '>'  */
                                                                          {
            (yyval.pTypeDecl) = new TypeDecl((yyvsp[-2].type), tokAt(scanner,(yyloc)));
            (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-2]));
    }
    break;

  case 843: /* $@50: %empty  */
                                                                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 844: /* $@51: %empty  */
                                                                                                                                                                { yyextra->das_arrow_depth --; }
    break;

  case 845: /* bitfield_type_declaration: "bitfield" bitfield_basic_type_declaration '<' $@50 bitfield_bits '>' $@51  */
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

  case 848: /* table_type_pair: type_declaration  */
                                      {
        (yyval.aTypePair).firstType = (yyvsp[0].pTypeDecl);
        (yyval.aTypePair).secondType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.aTypePair).secondType->at = (yyval.aTypePair).firstType->at;
    }
    break;

  case 849: /* table_type_pair: type_declaration c_or_s type_declaration  */
                                                                             {
        (yyval.aTypePair).firstType = (yyvsp[-2].pTypeDecl);
        (yyval.aTypePair).secondType = (yyvsp[0].pTypeDecl);
    }
    break;

  case 850: /* dim_list: '[' expr ']'  */
                             {
        (yyval.pTypeDecl) = appendDimExpr(nullptr, (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 851: /* dim_list: dim_list '[' expr ']'  */
                                            {
        (yyval.pTypeDecl) = appendDimExpr((yyvsp[-3].pTypeDecl), (yyvsp[-1].pExpression), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 852: /* type_declaration_no_options: basic_type_declaration  */
                                                            { (yyval.pTypeDecl) = new TypeDecl((yyvsp[0].type), tokAt(scanner,(yyloc))); (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0])); }
    break;

  case 853: /* type_declaration_no_options: auto_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 854: /* type_declaration_no_options: bitfield_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 855: /* type_declaration_no_options: structure_type_declaration  */
                                                            { (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl); }
    break;

  case 856: /* type_declaration_no_options: type_declaration_no_options dim_list  */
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

  case 857: /* type_declaration_no_options: type_declaration_no_options '[' ']'  */
                                                      {
        (yyval.pTypeDecl) = appendAutoDim((yyvsp[-2].pTypeDecl), tokAt(scanner,(yylsp[-1])));
    }
    break;

  case 858: /* $@52: %empty  */
                     { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 859: /* $@53: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 860: /* type_declaration_no_options: "type" '<' $@52 type_declaration '>' $@53  */
                                                                                                                                                          {
        (yyvsp[-2].pTypeDecl)->autoToAlias = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 861: /* type_declaration_no_options: "typedecl" '(' expr ')'  */
                                               {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeDecl, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-3]),(yylsp[-1]));
        (yyval.pTypeDecl)->typeMacroExpr.push_back((yyvsp[-1].pExpression));
    }
    break;

  case 862: /* type_declaration_no_options: '$' name_in_namespace optional_expr_list_in_braces  */
                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-1]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = sequenceToList((yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-1])), *(yyvsp[-1].s)));
        delete (yyvsp[-1].s);
    }
    break;

  case 863: /* $@54: %empty  */
                                        { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 864: /* $@55: %empty  */
                                                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 865: /* type_declaration_no_options: '$' name_in_namespace '<' $@54 type_declaration_no_options_list '>' $@55 optional_expr_list_in_braces  */
                                                                                                                                                                                                                                  {
        (yyval.pTypeDecl) = new TypeDecl(Type::typeMacro, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokRangeAt(scanner,(yylsp[-6]), (yylsp[0]));
        (yyval.pTypeDecl)->typeMacroExpr = typesAndSequenceToList((yyvsp[-3].pTypeDeclList),(yyvsp[0].pExpression));
        (yyval.pTypeDecl)->typeMacroExpr.insert((yyval.pTypeDecl)->typeMacroExpr.begin(), new ExprConstString(tokAt(scanner,(yylsp[-6])), *(yyvsp[-6].s)));
        delete (yyvsp[-6].s);
    }
    break;

  case 866: /* type_declaration_no_options: type_declaration_no_options '-' '[' ']'  */
                                                          {
        (yyvsp[-3].pTypeDecl)->removeDim = true;
        (yyval.pTypeDecl) = (yyvsp[-3].pTypeDecl);
    }
    break;

  case 867: /* type_declaration_no_options: type_declaration_no_options "explicit"  */
                                                           {
        (yyvsp[-1].pTypeDecl)->isExplicit = true;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 868: /* type_declaration_no_options: type_declaration_no_options "const"  */
                                                        {
        (yyvsp[-1].pTypeDecl)->constant = true;
        (yyvsp[-1].pTypeDecl)->removeConstant = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 869: /* type_declaration_no_options: type_declaration_no_options '-' "const"  */
                                                            {
        (yyvsp[-2].pTypeDecl)->constant = false;
        (yyvsp[-2].pTypeDecl)->removeConstant = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 870: /* type_declaration_no_options: type_declaration_no_options '&'  */
                                                  {
        (yyvsp[-1].pTypeDecl)->ref = true;
        (yyvsp[-1].pTypeDecl)->removeRef = false;
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 871: /* type_declaration_no_options: type_declaration_no_options '-' '&'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->ref = false;
        (yyvsp[-2].pTypeDecl)->removeRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 872: /* type_declaration_no_options: type_declaration_no_options '#'  */
                                                  {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->temporary = true;
    }
    break;

  case 873: /* type_declaration_no_options: type_declaration_no_options "implicit"  */
                                                           {
        (yyval.pTypeDecl) = (yyvsp[-1].pTypeDecl);
        (yyval.pTypeDecl)->implicit = true;
    }
    break;

  case 874: /* type_declaration_no_options: type_declaration_no_options '-' '#'  */
                                                      {
        (yyvsp[-2].pTypeDecl)->temporary = false;
        (yyvsp[-2].pTypeDecl)->removeTemporary = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 875: /* type_declaration_no_options: type_declaration_no_options "==" "const"  */
                                                               {
        (yyvsp[-2].pTypeDecl)->explicitConst = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 876: /* type_declaration_no_options: type_declaration_no_options "==" '&'  */
                                                         {
        (yyvsp[-2].pTypeDecl)->explicitRef = true;
        (yyval.pTypeDecl) = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 877: /* type_declaration_no_options: type_declaration_no_options '?'  */
                                                  {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),1,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 878: /* $@56: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 879: /* $@57: %empty  */
                                                                                                                                   { yyextra->das_arrow_depth --; }
    break;

  case 880: /* type_declaration_no_options: "smart_ptr" '<' $@56 type_declaration '>' $@57  */
                                                                                                                                                                    {
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->smartPtr = true;
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 881: /* type_declaration_no_options: type_declaration_no_options "??"  */
                                                 {
        if ( !das_check_pointer_nesting(scanner,(yyvsp[-1].pTypeDecl),2,tokAt(scanner,(yyloc))) ) YYABORT;
        (yyval.pTypeDecl) = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tPointer, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = tokAt(scanner,(yylsp[-1]));
        (yyval.pTypeDecl)->firstType->firstType = (yyvsp[-1].pTypeDecl);
    }
    break;

  case 882: /* $@58: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 883: /* $@59: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 884: /* type_declaration_no_options: "array" '<' $@58 type_declaration '>' $@59  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tArray, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 885: /* $@60: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 886: /* $@61: %empty  */
                                                                                                                         { yyextra->das_arrow_depth --; }
    break;

  case 887: /* type_declaration_no_options: "table" '<' $@60 table_type_pair '>' $@61  */
                                                                                                                                                          {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTable, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].aTypePair).firstType;
        (yyval.pTypeDecl)->secondType = (yyvsp[-2].aTypePair).secondType;
    }
    break;

  case 888: /* $@62: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 889: /* $@63: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 890: /* type_declaration_no_options: "iterator" '<' $@62 type_declaration '>' $@63  */
                                                                                                                                                                      {
        (yyval.pTypeDecl) = new TypeDecl(Type::tIterator, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 891: /* type_declaration_no_options: "block"  */
                        {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 892: /* $@64: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 893: /* $@65: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 894: /* type_declaration_no_options: "block" '<' $@64 type_declaration '>' $@65  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tBlock, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 895: /* $@66: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 896: /* $@67: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 897: /* type_declaration_no_options: "block" '<' $@66 optional_function_argument_list optional_function_type '>' $@67  */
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

  case 898: /* type_declaration_no_options: "function"  */
                           {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 899: /* $@68: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 900: /* $@69: %empty  */
                                                                                                                                    { yyextra->das_arrow_depth --; }
    break;

  case 901: /* type_declaration_no_options: "function" '<' $@68 type_declaration '>' $@69  */
                                                                                                                                                                     {
        (yyval.pTypeDecl) = new TypeDecl(Type::tFunction, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 902: /* $@70: %empty  */
                               { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 903: /* $@71: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 904: /* type_declaration_no_options: "function" '<' $@70 optional_function_argument_list optional_function_type '>' $@71  */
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

  case 905: /* type_declaration_no_options: "lambda"  */
                         {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[0]));
        (yyval.pTypeDecl)->firstType = new TypeDecl(Type::tVoid, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->firstType->at = (yyval.pTypeDecl)->at;
    }
    break;

  case 906: /* $@72: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 907: /* $@73: %empty  */
                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 908: /* type_declaration_no_options: "lambda" '<' $@72 type_declaration '>' $@73  */
                                                                                                                                                                   {
        (yyval.pTypeDecl) = new TypeDecl(Type::tLambda, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pTypeDecl)->firstType = (yyvsp[-2].pTypeDecl);
    }
    break;

  case 909: /* $@74: %empty  */
                             { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 910: /* $@75: %empty  */
                                                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 911: /* type_declaration_no_options: "lambda" '<' $@74 optional_function_argument_list optional_function_type '>' $@75  */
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

  case 912: /* $@76: %empty  */
                            { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 913: /* $@77: %empty  */
                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 914: /* type_declaration_no_options: "tuple" '<' $@76 tuple_type_list '>' $@77  */
                                                                                                                                                            {
        (yyval.pTypeDecl) = new TypeDecl(Type::tTuple, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 915: /* $@78: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 916: /* $@79: %empty  */
                                                                                                                               { yyextra->das_arrow_depth --; }
    break;

  case 917: /* type_declaration_no_options: "variant" '<' $@78 variant_type_list '>' $@79  */
                                                                                                                                                                {
        (yyval.pTypeDecl) = new TypeDecl(Type::tVariant, tokAt(scanner,(yyloc)));
        (yyval.pTypeDecl)->at = tokAt(scanner,(yylsp[-5]));
        varDeclToTypeDecl(scanner, (yyval.pTypeDecl), (yyvsp[-2].pVarDeclList), true);
        deleteVariableDeclarationList((yyvsp[-2].pVarDeclList));
    }
    break;

  case 918: /* type_declaration: type_declaration_no_options  */
                                        {
        (yyval.pTypeDecl) = (yyvsp[0].pTypeDecl);
    }
    break;

  case 919: /* type_declaration: type_declaration '|' type_declaration_no_options  */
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

  case 920: /* type_declaration: type_declaration '|' '#'  */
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

  case 921: /* $@80: %empty  */
                                                          { yyextra->das_need_oxford_comma=false; }
    break;

  case 922: /* $@81: %empty  */
                                                                                                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTuple(atvname);
        }
    }
    break;

  case 923: /* $@82: %empty  */
                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeTupleEntries(atvname);
        }
    }
    break;

  case 924: /* $@83: %empty  */
                                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterTupleEntries(atvname);
        }
    }
    break;

  case 925: /* tuple_alias_declaration: "tuple" optional_public_or_private_alias $@80 "name" $@81 open_block $@82 tuple_alias_type_list $@83 close_block  */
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

  case 926: /* $@84: %empty  */
                                                            { yyextra->das_need_oxford_comma=false; }
    break;

  case 927: /* $@85: %empty  */
                                                                                                                  {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariant(atvname);
        }
    }
    break;

  case 928: /* $@86: %empty  */
                 {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-2]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeVariantEntries(atvname);
        }

    }
    break;

  case 929: /* $@87: %empty  */
                                    {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-4]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterVariantEntries(atvname);
        }
    }
    break;

  case 930: /* variant_alias_declaration: "variant" optional_public_or_private_alias $@84 "name" $@85 open_block $@86 variant_alias_type_list $@87 close_block  */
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

  case 931: /* $@88: %empty  */
                                                             { yyextra->das_need_oxford_comma=false; }
    break;

  case 932: /* $@89: %empty  */
                                                                                                                   {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[0]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfield(atvname);
        }
    }
    break;

  case 933: /* $@90: %empty  */
                                                            {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-3]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->beforeBitfieldEntries(atvname);
        }
    }
    break;

  case 934: /* $@91: %empty  */
                                {
        if ( !yyextra->g_CommentReaders.empty() ) {
            auto atvname = tokAt(scanner,(yylsp[-5]));
            for ( auto & crd : yyextra->g_CommentReaders ) crd->afterBitfieldEntries(atvname);
        }
    }
    break;

  case 935: /* bitfield_alias_declaration: "bitfield" optional_public_or_private_alias $@88 "name" $@89 bitfield_basic_type_declaration open_block $@90 bitfield_alias_bits $@91 close_block  */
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

  case 936: /* make_decl: make_struct_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 937: /* make_decl: make_dim_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 938: /* make_decl: make_table_decl  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 939: /* make_decl: array_comprehension  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 940: /* make_decl: make_tuple_call  */
                                 { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 941: /* make_struct_fields: "name" copy_or_move expr  */
                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 942: /* make_struct_fields: "name" ":=" expr  */
                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 943: /* make_struct_fields: make_struct_fields ',' "name" copy_or_move expr  */
                                                                           {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 944: /* make_struct_fields: make_struct_fields ',' "name" ":=" expr  */
                                                                  {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-2])),*(yyvsp[-2].s),(yyvsp[0].pExpression),false,true);
        delete (yyvsp[-2].s);
        ((MakeStruct *)(yyvsp[-4].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-4].pMakeStruct);
    }
    break;

  case 945: /* make_struct_fields: "$f" '(' expr ')' copy_or_move expr  */
                                                                   {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 946: /* make_struct_fields: "$f" '(' expr ')' ":=" expr  */
                                                          {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        auto msd = new MakeStruct();
        msd->push_back(mfd);
        (yyval.pMakeStruct) = msd;
    }
    break;

  case 947: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' copy_or_move expr  */
                                                                                               {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),(yyvsp[-1].b),false);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 948: /* make_struct_fields: make_struct_fields ',' "$f" '(' expr ')' ":=" expr  */
                                                                                      {
        auto mfd = new MakeFieldDecl(tokAt(scanner,(yylsp[-3])),"``MACRO``TAG``FIELD``",(yyvsp[0].pExpression),false,true);
        mfd->tag = (yyvsp[-3].pExpression);
        ((MakeStruct *)(yyvsp[-7].pMakeStruct))->push_back(mfd);
        (yyval.pMakeStruct) = (yyvsp[-7].pMakeStruct);
    }
    break;

  case 949: /* make_variant_dim: %empty  */
       {
        (yyval.pExpression) = ast_makeStructToMakeVariant(nullptr, LineInfo());
    }
    break;

  case 950: /* make_variant_dim: make_struct_fields  */
                              {
        (yyval.pExpression) = ast_makeStructToMakeVariant((yyvsp[0].pMakeStruct), tokAt(scanner,(yylsp[0])));
    }
    break;

  case 951: /* make_struct_single: make_struct_fields optional_comma  */
                                               {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 952: /* make_struct_dim: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 953: /* make_struct_dim: make_struct_dim "end of expression" make_struct_fields  */
                                                         {
        ((ExprMakeStruct *) (yyvsp[-2].pExpression))->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 954: /* make_struct_dim_list: '(' make_struct_fields ')'  */
                                        {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 955: /* make_struct_dim_list: make_struct_dim_list ',' '(' make_struct_fields ')'  */
                                                                     {
        ((ExprMakeStruct *) (yyvsp[-4].pExpression))->structs.push_back(MakeStructPtr((yyvsp[-1].pMakeStruct)));
        (yyval.pExpression) = (yyvsp[-4].pExpression);
    }
    break;

  case 956: /* make_struct_dim_decl: make_struct_fields  */
                                {
        auto msd = new ExprMakeStruct();
        msd->structs.push_back(MakeStructPtr((yyvsp[0].pMakeStruct)));
        (yyval.pExpression) = msd;
    }
    break;

  case 957: /* make_struct_dim_decl: make_struct_dim_list optional_comma  */
                                                 {
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 958: /* optional_make_struct_dim_decl: make_struct_dim_decl  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression);  }
    break;

  case 959: /* optional_make_struct_dim_decl: %empty  */
        {   (yyval.pExpression) = new ExprMakeStruct(); }
    break;

  case 960: /* optional_block: %empty  */
        { (yyval.pExpression) = nullptr; }
    break;

  case 961: /* optional_block: "where" expr_block  */
                                  { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 974: /* use_initializer: %empty  */
                            { (yyval.b) = true; }
    break;

  case 975: /* use_initializer: "uninitialized"  */
                            { (yyval.b) = false; }
    break;

  case 976: /* make_struct_decl: "[[" type_declaration_no_options make_struct_dim optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                                {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-4]));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 977: /* make_struct_decl: "[[" type_declaration_no_options optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                           {
        auto msd = new ExprMakeStruct();
        msd->makeType = (yyvsp[-2].pTypeDecl);
        msd->block = (yyvsp[-1].pExpression);
        msd->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pExpression) = msd;
    }
    break;

  case 978: /* make_struct_decl: "[[" type_declaration_no_options '(' ')' optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                   {
        auto msd = new ExprMakeStruct();
        msd->makeType = (yyvsp[-4].pTypeDecl);
        msd->useInitializer = true;
        msd->block = (yyvsp[-1].pExpression);
        msd->at = tokAt(scanner,(yylsp[-5]));
        (yyval.pExpression) = msd;
    }
    break;

  case 979: /* make_struct_decl: "[[" type_declaration_no_options '(' ')' make_struct_dim optional_block optional_trailing_delim_sqr_sqr  */
                                                                                                                                        {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-5].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->useInitializer = true;
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-6]));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 980: /* make_struct_decl: "[{" type_declaration_no_options make_struct_dim optional_block optional_trailing_delim_cur_sqr  */
                                                                                                                                {
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->makeType = (yyvsp[-3].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-2].pExpression))->block = (yyvsp[-1].pExpression);
        (yyvsp[-2].pExpression)->at = tokAt(scanner,(yylsp[-4]));
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-4])),"to_array_move");
        tam->arguments.push_back((yyvsp[-2].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 981: /* make_struct_decl: "[{" type_declaration_no_options '(' ')' make_struct_dim optional_block optional_trailing_delim_cur_sqr  */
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

  case 982: /* $@92: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 983: /* $@93: %empty  */
                                                                                                                                                                             { yyextra->das_arrow_depth --; }
    break;

  case 984: /* make_struct_decl: "struct" '<' $@92 type_declaration_no_options '>' $@93 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                                {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceStruct = true;
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->alwaysUseInitializer = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 985: /* $@94: %empty  */
                            { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 986: /* $@95: %empty  */
                                                                                                                                                                            { yyextra->das_arrow_depth --; }
    break;

  case 987: /* make_struct_decl: "class" '<' $@94 type_declaration_no_options '>' $@95 '(' use_initializer optional_make_struct_dim_decl ')'  */
                                                                                                                                                                                                                                                                               {
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-9]));
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-6].pTypeDecl);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->useInitializer = (yyvsp[-2].b);
        ((ExprMakeStruct *)(yyvsp[-1].pExpression))->forceClass = true;
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 988: /* $@96: %empty  */
                               { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 989: /* $@97: %empty  */
                                                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 990: /* make_struct_decl: "variant" '<' $@96 variant_type_list '>' $@97 '(' use_initializer make_variant_dim ')'  */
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

  case 991: /* $@98: %empty  */
                              { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 992: /* $@99: %empty  */
                                                                                                                                        { yyextra->das_arrow_depth --; }
    break;

  case 993: /* make_struct_decl: "default" '<' $@98 type_declaration_no_options '>' $@99 use_initializer  */
                                                                                                                                                                                               {
        auto msd = new ExprMakeStruct();
        msd->at = tokAt(scanner,(yylsp[-6]));
        msd->makeType = (yyvsp[-3].pTypeDecl);
        msd->useInitializer = (yyvsp[0].b);
        msd->alwaysUseInitializer = true;
        (yyval.pExpression) = msd;
    }
    break;

  case 994: /* make_tuple: expr  */
                  {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 995: /* make_tuple: expr "=>" expr  */
                                         {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yylsp[-1])));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 996: /* make_tuple: make_tuple ',' expr  */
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

  case 997: /* make_map_tuple: expr "=>" expr  */
                                         {
        ExprMakeTuple * mt = new ExprMakeTuple(tokAt(scanner,(yylsp[-1])));
        mt->values.push_back((yyvsp[-2].pExpression));
        mt->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mt;
    }
    break;

  case 998: /* make_map_tuple: expr  */
                 {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 999: /* make_tuple_call: "tuple" '(' expr_list optional_comma ')'  */
                                                                    {
        auto mkt = new ExprMakeTuple(tokAt(scanner,(yylsp[-4])));
        mkt->values = sequenceToList((yyvsp[-2].pExpression));
        mkt->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        (yyval.pExpression) = mkt;
    }
    break;

  case 1000: /* $@100: %empty  */
                             { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1001: /* $@101: %empty  */
                                                                                                                                                                  { yyextra->das_arrow_depth --; }
    break;

  case 1002: /* make_tuple_call: "tuple" '<' $@100 tuple_type_list '>' $@101 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1003: /* make_dim: make_tuple  */
                        {
        auto mka = new ExprMakeArray();
        mka->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mka;
    }
    break;

  case 1004: /* make_dim: make_dim "end of expression" make_tuple  */
                                          {
        ((ExprMakeArray *) (yyvsp[-2].pExpression))->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 1005: /* make_dim_decl: '[' optional_expr_list ']'  */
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

  case 1006: /* make_dim_decl: "[[" type_declaration_no_options make_dim optional_trailing_semicolon_sqr_sqr  */
                                                                                                         {
        ((ExprMakeArray *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-2].pTypeDecl);
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-3]));
        (yyval.pExpression) = (yyvsp[-1].pExpression);
    }
    break;

  case 1007: /* make_dim_decl: "[{" type_declaration_no_options make_dim optional_trailing_semicolon_cur_sqr  */
                                                                                                         {
        ((ExprMakeArray *)(yyvsp[-1].pExpression))->makeType = (yyvsp[-2].pTypeDecl);
        (yyvsp[-1].pExpression)->at = tokAt(scanner,(yylsp[-3]));
        auto tam = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),"to_array_move");
        tam->arguments.push_back((yyvsp[-1].pExpression));
        (yyval.pExpression) = tam;
    }
    break;

  case 1008: /* $@102: %empty  */
                                       { yyextra->das_force_oxford_comma=true; if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1009: /* $@103: %empty  */
                                                                                                                                                                                       { yyextra->das_arrow_depth --; }
    break;

  case 1010: /* make_dim_decl: "array" "struct" '<' $@102 type_declaration_no_options '>' $@103 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1011: /* $@104: %empty  */
                                       { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1012: /* $@105: %empty  */
                                                                                                                                      { yyextra->das_arrow_depth --; }
    break;

  case 1013: /* make_dim_decl: "array" "tuple" '<' $@104 tuple_type_list '>' $@105 '(' use_initializer optional_make_struct_dim_decl ')'  */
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

  case 1014: /* $@106: %empty  */
                                         { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1015: /* $@107: %empty  */
                                                                                                                                          { yyextra->das_arrow_depth --; }
    break;

  case 1016: /* make_dim_decl: "array" "variant" '<' $@106 variant_type_list '>' $@107 '(' make_variant_dim ')'  */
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

  case 1017: /* make_dim_decl: "array" '(' expr_list optional_comma ')'  */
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

  case 1018: /* $@108: %empty  */
                           { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1019: /* $@109: %empty  */
                                                                                                                                     { yyextra->das_arrow_depth --; }
    break;

  case 1020: /* make_dim_decl: "array" '<' $@108 type_declaration_no_options '>' $@109 '(' optional_expr_list ')'  */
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

  case 1021: /* make_dim_decl: "fixed_array" '(' expr_list optional_comma ')'  */
                                                                         {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-4])));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1022: /* $@110: %empty  */
                                 { if ( !das_type_arrow_enter(scanner,tokAt(scanner,(yyloc))) ) YYABORT; }
    break;

  case 1023: /* $@111: %empty  */
                                                                                                                                           { yyextra->das_arrow_depth --; }
    break;

  case 1024: /* make_dim_decl: "fixed_array" '<' $@110 type_declaration_no_options '>' $@111 '(' expr_list optional_comma ')'  */
                                                                                                                                                                                                                        {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-9])));
        mka->values = sequenceToList((yyvsp[-2].pExpression));
        mka->makeType = (yyvsp[-6].pTypeDecl);
        mka->gen2 = true;
        (yyval.pExpression) = mka;
    }
    break;

  case 1025: /* make_table: make_map_tuple  */
                            {
        auto mka = new ExprMakeArray();
        mka->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = mka;
    }
    break;

  case 1026: /* make_table: make_table "end of expression" make_map_tuple  */
                                                {
        ((ExprMakeArray *) (yyvsp[-2].pExpression))->values.push_back((yyvsp[0].pExpression));
        (yyval.pExpression) = (yyvsp[-2].pExpression);
    }
    break;

  case 1027: /* expr_map_tuple_list: make_map_tuple  */
                                {
        (yyval.pExpression) = (yyvsp[0].pExpression);
    }
    break;

  case 1028: /* expr_map_tuple_list: expr_map_tuple_list ',' make_map_tuple  */
                                                                {
            (yyval.pExpression) = new ExprSequence(tokAt(scanner,(yylsp[-2])),(yyvsp[-2].pExpression),(yyvsp[0].pExpression));
    }
    break;

  case 1029: /* make_table_decl: "begin of code block" optional_expr_map_tuple_list "end of code block"  */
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

  case 1030: /* make_table_decl: "{{" make_table optional_trailing_semicolon_cur_cur  */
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

  case 1031: /* make_table_decl: "table" '(' optional_expr_map_tuple_list ')'  */
                                                                       {
        auto mka = new ExprMakeArray(tokAt(scanner,(yylsp[-3])));
        mka->values = sequenceToList((yyvsp[-1].pExpression));
        mka->makeType = new TypeDecl(Type::autoinfer, tokAt(scanner,(yyloc)));
        auto ttm = yyextra->g_Program->makeCall(tokAt(scanner,(yylsp[-3])),"to_table_move");
        ttm->arguments.push_back(mka);
        (yyval.pExpression) = ttm;
    }
    break;

  case 1032: /* make_table_decl: "table" '<' type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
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

  case 1033: /* make_table_decl: "table" '<' type_declaration_no_options c_or_s type_declaration_no_options '>' '(' optional_expr_map_tuple_list ')'  */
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

  case 1034: /* array_comprehension_where: %empty  */
                                    { (yyval.pExpression) = nullptr; }
    break;

  case 1035: /* array_comprehension_where: "end of expression" "where" expr  */
                                    { (yyval.pExpression) = (yyvsp[0].pExpression); }
    break;

  case 1036: /* optional_comma: %empty  */
                { (yyval.b) = false; }
    break;

  case 1037: /* optional_comma: ','  */
                { (yyval.b) = true; }
    break;

  case 1038: /* array_comprehension: '[' "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']'  */
                                                                                                                                                    {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,false);
    }
    break;

  case 1039: /* array_comprehension: '[' "iterator" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']'  */
                                                                                                                                                                 {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),true,false);
    }
    break;

  case 1040: /* array_comprehension: "[[" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where ']' ']'  */
                                                                                                                                                            {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-8])),tokAt(scanner,(yylsp[-8])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-3].pExpression),(yyvsp[-2].pExpression),tokRangeAt(scanner,(yylsp[-3]),(yylsp[0])),true,false);
    }
    break;

  case 1041: /* array_comprehension: "[{" "for" variable_name_with_pos_list "in" expr_list "end of expression" expr array_comprehension_where "end of code block" ']'  */
                                                                                                                                                            {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-8])),tokAt(scanner,(yylsp[-8])),(yyvsp[-7].pNameWithPosList),(yyvsp[-5].pExpression),(yyvsp[-3].pExpression),(yyvsp[-2].pExpression),tokRangeAt(scanner,(yylsp[-3]),(yylsp[0])),false,false);
    }
    break;

  case 1042: /* array_comprehension: "begin of code block" "for" variable_name_with_pos_list "in" expr_list "end of expression" make_map_tuple array_comprehension_where "end of code block"  */
                                                                                                                                                              {
        (yyval.pExpression) = ast_arrayComprehension(scanner,tokAt(scanner,(yylsp[-7])),tokAt(scanner,(yylsp[-7])),(yyvsp[-6].pNameWithPosList),(yyvsp[-4].pExpression),(yyvsp[-2].pExpression),(yyvsp[-1].pExpression),tokRangeAt(scanner,(yylsp[-2]),(yylsp[0])),false,true);
    }
    break;

  case 1043: /* array_comprehension: "{{" "for" variable_name_with_pos_list "in" expr_list "end of expression" make_map_tuple array_comprehension_where "end of code block" "end of code block"  */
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

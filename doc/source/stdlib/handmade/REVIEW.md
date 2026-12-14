# doc/source/stdlib/handmade Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`doc/ARCHITECTURE.md` (repo root). A diff to a stub here - a `.rst` file in this folder whose text
`doc/reflections/das2rst.das` (repo root) splices into the generated stdlib page - is also
reviewed with `skills/internal/documentation_rst.md` (repo root).

**A diff that adds or edits an `enumeration-`, `structure-`, `structure_annotation-`, `class-`, or
`typedef-` stub file opens it with the type description and ends it with one line per member, in the
order the generated `doc/source/stdlib/generated/<module>.rst` page (repo root) lists them.** A
member is one row of the type's Values, Fields or Variants table on that page; an enumeration's
values are in the order its declaration lists them - the C++ binding's, or the daslang `enum`'s. The generator matches member lines to members
by counting from the file's end, so a reordered line, or a line missing under a multi-line type
description, puts a wrong description on the page and the build still passes.

**A diff that documents a property - an `addProperty` accessor - writes its description in its own
`function-<module>-_dot__rq_<name>-*.rst` stub, never as a member line in the type's stub file.**

**A diff that adds or edits a `function-` stub here makes its text true for every overload the page
shows under it.** The overloads of one name in one page group render one description: the stub of
the overload whose signature sorts first.

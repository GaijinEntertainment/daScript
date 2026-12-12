# dasLLAMA Facade Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture docs:
`ARCHITECTURE_ENGINE.md`, `ARCHITECTURE_RUNTIME.md`, `ARCHITECTURE_TTS.md`. Planned work: the
`followup_<theme>.md` files beside this file.

**A diff that adds or changes a def in a file `REVIEW.das`'s `FACADE_FILES` lists leaves each
overload of every non-private, non-operator def in that file that `REVIEW.das`'s
`FACADE_DEFS_WITHOUT_TUTORIAL` does not list called with its own argument types in runnable code
(not a comment or a passing mention) in a `tutorials/dasLLAMA/*.das` source, and narrated on a
`doc/source/reference/tutorials/dasLLAMA_*.rst` page.** Weakening `REVIEW.das`'s
`check_tutorial_floor` is a defect.

**A row a diff adds to `REVIEW.das`'s `FACADE_DEFS_WITHOUT_TUTORIAL` names only a def no user
program calls - one that only engine code, this module's tests, or an in-repo tool calls; a row for
a def a user program calls is a defect - teach that def in a tutorial instead.**

**A diff that adds a `public` require, or makes a require `public`, in `dasllama/dasllama.das`
or in a file `dasllama/dasllama.das` reaches through `public` requires only, adds the required
file to `REVIEW.das`'s `FACADE_FILES` in the same change.**

**A NEW `[EnvConfig]` area struct is rendered by `env_markdown()` in the same change.** A struct
the renderer never emits is absent from `ENVIRONMENT.md` and every test.

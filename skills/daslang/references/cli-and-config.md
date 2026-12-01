# Command-Line Arguments and Environment Config

`daslib/clargs` turns one annotated struct into an argv parser that also renders its own `--help`.

## The recipe

```das
require daslib/clargs

[CommandLineArgs]
struct Config {
    @clarg_required
    @clarg_short = "n"
    @clarg_doc = "Greeting target"
    name : string

    @clarg_short = "t"
    @clarg_doc = "Tags (repeatable)"
    tag : array<string>
}

[export]
def main : int {
    var cfg : Config
    let rc = parse_args_with_help(cfg, "tool-name")
    return rc if (rc >= 0)
    return 0
}
```

**Don't pick an argv accessor.** `parse_args` pulls argv through `get_user_args()`: `argv[1..]` for
a standalone `-exe` binary, the post-`--` slice under the interpreter or the JIT.
`get_program_args()` / `get_cli_arguments()` force one slice regardless of host. A program that
spawns the daslang it runs under takes the path from `get_host_binary()` - `argv[0]` resolved to an
absolute path when it names an existing file, else unchanged (a bare name PATH resolves again at
spawn) - never from `get_command_line_arguments()` itself.

Field types: `string`, `int`, `float`, `bool`, an enum (clargs validates the value), `array<T>` for
a repeatable flag. The long name is the field name with underscores as hyphens; clargs adds the
`--`.

| Annotation / form | Behaviour |
|---|---|
| `@clarg_required` | Missing flag => `parse_args` returns an error string. |
| `@clarg_doc` | The `--help` text. |
| `@clarg_short = "n"` | Short alias (`-n`). |
| `@clarg_name = "show-help"` | Overrides the derived long name. |
| `@clarg_env = "NAME"` | Environment twin. |
| `@clarg_positional` | Consumed in declaration order. `string`, `Option<string>`, `array<string>` only; an array positional must be last; a required positional cannot follow an optional one; not combinable with `@clarg_short` or `@clarg_count`. |
| `@clarg_count` | Plain `int`; sums occurrences, so `-v -v -v` gives `3`. **Short-flag bundling is not implemented** - `-vvv` parses as nothing and leaves the field `0`. |
| `@clarg_optional_value` | An `Option<string>` flag whose value is optional: absent gives `none`, the bare flag `some("")`, `--flag=x` `some("x")`; the next token is never taken as the value. Help shows `--flag[=STRING]`. |
| `@clarg_mutex_group = "name"` | Mutually exclusive group. |
| `@clarg_skip` | Excludes the field from the CLI schema. |
| `Option<T>` field type | Distinguishes "not supplied" from the zero value (`require daslib/option`). |

## Parsing and help

`parse_args_with_help(cfg, "tool-name")` is generated for every `[CommandLineArgs]` struct that
declares no `--help` / `-h` flag of its own; it intercepts those flags, prints the help, and
returns **`0`** = help printed, **`-1`** = clean parse (struct populated), **`1`** = parse error
(already logged at error level).

Controlling the failure path:

```das
var r <- parse_args(type<Config>)
if (r |> is_err) {
    report("error: {r |> unwrap_err}")
    print_help(get_command_info(type<Config>), "tool-name")
    return
}
let cfg <- r |> move_unwrap
```

`parse_args` returns `Result<Config, string>`;
`parse_args(type<Config>, args)` takes an explicit `array<string>`.
A token consumed as a flag's value cannot also set another field.

Unknown flag-shaped tokens are ignored, not errors - with one exception: a
`--help` or `-h` in the parsed arguments, before any `--` among them, that is neither a declared
flag nor a declared flag's value sets a bool field named `help` whose flag the struct renamed
(`--show-help` below), so the tool sees the help request instead of losing it. A tool that refuses
what it does not know calls `unclaimed_flag(args, get_command_info(type<Config>))` after the parse:
it returns the first flag-shaped token (two characters or more, starting with `-`) that is no
declared flag and no declared flag's value, before any `--` - a single argument `"--gpu metal"`
is one such token - or `""`; `unclaimed_flag_refusal(args, info, "tool --help")` returns the refusal
naming that token, or `""`. `format_help`
returns the help as a string instead of printing it. Field defaults are **not** rendered in help
text.

**The help-flag pitfall.** Under the script host every script argument goes after the `--`
separator: `daslang tool.das --help` prints the host's own help, and `daslang tool.das -- --help`
reaches the script. An `-exe` binary owns its whole argv, so there `-h` / `--help` need no
separator.

A struct may give its `help` field another flag name:

```das
@clarg_short = "?"
@clarg_name = "show-help"
@clarg_doc = "Show this help and exit"
help : bool
```

Under `parse_args`, `--show-help`, `-?`, `--help` and `-h` all set that field. The struct declares
no `--help` / `-h` flag, so `parse_args_with_help` is generated for it too, and there the same
unclaimed `--help` / `-h` prints the generated help and returns `0` before any field is set.

A `-lib` library never owns argv at all: the host's process arguments are whatever the host was
started with, so a library reads its configuration from its C parameters, not from `clargs`.

## Environment twins

An option can also come from an environment variable: **command line beats environment beats
default.** Declare the twin per field with `@clarg_env = "NAME"`, or struct-wide with
`[CommandLineArgs(env_prefix = "TOOL")]`, deriving `TOOL_LONG_NAME` from the long name (hyphens
become underscores; `@clarg_env = ""` opts a field out). Help shows it as `(env: NAME)`.

A boolean reads `""`, `0`, `false`, `off`, `no` (any case) as false and anything else as true; a
set-but-empty variable counts as unset; garbage in an int / float / enum variable is a parse
**error**, exactly as on the command line - and so is a bare value-less `--flag` even when the
variable is set. Either carrier satisfies `@clarg_required`. Positional, `@clarg_count`, and
repeatable fields have no environment form; mutex groups are checked on the command line only, so an
environment-supplied value never conflicts.

## `[EnvConfig]` - ambient library knobs

`[EnvConfig(env_prefix = "MYLIB")]` - same `@clarg_doc` / `@clarg_env` vocabulary and name
derivation, `bool` / `int` / `int64` / `float` / `string` fields, field initializers as defaults -
generates `env_config(type<T>) : T` plus `get_env_config_info(type<T>)` for documentation
generators.

```das
let g_cfg = env_config(type<MyLibConfig>)   // at context init, before requirers' globals and [init]
```

Call it **once**, never per call. Same semantics as the twins, except that garbage numeric text logs
a warning and keeps the default instead of erroring. The command-line-only annotations (positional,
count, required, short, mutex) are rejected here.

An `Option<T>` field stays `none` when the variable is unset - read it with `??` or `is_some`.
`CommandArgumentInfo` also exposes, for documentation generators, `@clarg_default_doc = "probed"`
(overrides the rendered default, for when the initializer literal would mislead) and `@clarg_path`
(marks a string field as a filesystem path).

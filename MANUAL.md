# `shva` User Manual

`shva` is a structured, 3-track shell written in **Edva**. It pairs Edva's concise expression syntax with first-class structured data streams, lazy pipelines, lexical closures, isolated modules, and a native interactive REPL.

---

## Table of Contents

1. [Invocation & Startup](#1-invocation--startup)
2. [Core Model: Zero-Prefix Dispatch & the 3 Tracks](#2-core-model-zero-prefix-dispatch--the-3-tracks)
3. [Values, Types & Literals](#3-values-types--literals)
4. [Variables, Scoping & Destructuring](#4-variables-scoping--destructuring)
5. [Control Flow, Choices & Error Handling](#5-control-flow-choices--error-handling)
6. [Functions, Closures & Callables](#6-functions-closures--callables)
7. [Comprehensions (`@`) & Lazy Streaming](#7-comprehensions--lazy-streaming)
8. [Globbing & Process Substitution](#8-globbing--process-substitution)
9. [Modules & Overlays](#9-modules--overlays)
10. [Codecs, Regex Filters & URI Schemes](#10-codecs-regex-filters--uri-schemes)
11. [Complete Builtin Reference](#11-complete-builtin-reference)
12. [Interactive REPL, Completions, `explore` & Prompt](#12-interactive-repl-completions-explore--prompt)

---

## 1. Invocation & Startup

```bash
./shva                          # Start interactive REPL
./shva -c "ls | count"          # Execute a one-liner
./shva script.shva arg1 arg2    # Run a script file (args bound by `main`)
```

Scripts (`.shva`, canonical symbol `☘` / `U+2618`) receive CLI arguments through a declared `main` entry point (or named `main <subcmd>` subcommands), with automatic `--help` / `-h` generation from doc comments and parameter signatures:

```shva
// demo.shva — collect positional arguments as a list
main(...args) => args | >json
// ./shva demo.shva one two  ->  ["one","two"]

// deploy.shva — named subcommand with flags & auto-generated help
// Build project artifacts
main build(target, mode = 'debug, --verbose -v, --out -o: = 'dist) =>
   "build:{target}:{mode}:{verbose}:{out}"
// ./shva deploy.shva --help          -> lists subcommands and doc comments
// ./shva deploy.shva build --help    -> Usage: deploy.shva build [options] <target> [mode]
// ./shva deploy.shva build app -v -o /tmp/out
```

### Startup, Configuration & State Files

Startup files are pure `.shva` scripts loaded from system (`/etc/shva/`) and user (`$XDG_CONFIG_HOME/shva/`, fallback `~/.config/shva/`) directories in order:

| Path | Modes | Purpose |
| :--- | :--- | :--- |
| `/etc/shva/env.shva`, `~/.config/shva/env.shva` | All (`REPL`, `-l`, `-i`, `-c`, scripts) | Environment variables, `PATH`, shared helpers. |
| `/etc/shva/login.shva`, `~/.config/shva/login.shva` | Login (`-l` / `--login`) | One-time login-shell setup (after `env.shva`). |
| `/etc/shva/config.shva`, `~/.config/shva/config.shva` | Interactive REPL (`-i` / default) | Functions, hooks, completions, `prompt()`/`rprompt()` (runs after `prompt.ccl`). |
| `~/.config/shva/prompt.ccl` | Interactive REPL | Native prompt settings (symbol preset, truncation, git timeout, transient mode). |
| `~/.local/share/shva/history.ccl` | Interactive REPL | Persistent structured command history (queryable via `history`). |

For a login interactive shell (`shva -li`), the order is: `env.shva` → `login.shva` → `prompt.ccl` → `config.shva` (system then user for each). Use `--no-config` / `--norc` to skip all startup files, or `--config <path>` to override the user config directory (if a directory) or `config.shva` file (if a file). Parse errors and runtime `VErr` values in startup files are reported on stderr prefixed with `shva: <path>:` without aborting startup.

### Lifecycle Hooks

Define any of these functions in `config.shva` to hook into the interactive REPL loop:

- `on_pwd(old_cwd, new_cwd)` — runs automatically whenever `cd` changes the working directory.
- `pre_prompt()` — runs before each prompt is rendered.
- `pre_exec(cmd)` — runs right before executing `cmd`.
- `post_exec(cmd, status, duration_ms)` — runs once after each command finishes (without replacing the command's exit status).

---

## 2. Core Model: Zero-Prefix Dispatch & the 3 Tracks

### Zero-Prefix Dispatch

- Local variables need **no `$`**: `3 + 4 $= x`, `x * 2`.
- Environment variables use **`$NAME`**: `$HOME`, `$PATH`.
- External commands need **no `^`**: `ls -la`, `git status`, `host one.one.one.one`.
- Dynamic command heads use `(...)`: `(bin) (flag) arg`.
- Expressions inside command arguments use `(...)`: `echo (1 + 2)`.

### Stages & Command vs. Expression Dispatch

A **stage** is a single step in a pipeline—the unit between pipe operators (`|`, `!|`, `+|`, `$|`, `|$`, `!$`, `+$`). Statements are separated by `;` or newlines; a statement with no pipe is simply a 1-stage flow:

```text
  ./users.json  |  <json  |  @ [.active] .email  |  sort  |> out.txt
  ╰─ stage 1 ─╯   ╰─ 2 ─╯   ╰──── stage 3 ─────╯   ╰─ 4 ╯ ╰─ sink ─╯
```

At the start of each stage, `shva` inspects the leading tokens and dispatches into one of **6 stage forms**:

1. **Command** (`ls -la`, `ENV=1 git status`, `(bin) arg`, `< in.txt wc -l`) — a bare word (or dynamic `(head)`) followed by space-separated arguments/flags rather than an expression operator or tight `fn(...)` call.
2. **Expression** (`x + 1`, `_ * 2`, `.host`, `rows @ .name`, `@ [.size > 1kb] .name`, `fn(a)`, `{id: 1}`) — parsed with infix/postfix operators; in a piped stage, `_` is the previous stage's output (`.host` means `_.host`, `| @ .name` means `| _ @ .name`).
3. **Bare path** (`./data.json`, `/etc/hosts`, `~/notes.md`) — reads or executes the file.
4. **URI** (`https://example.com/api`, `file:///etc/hostname`) — emits body on Track 1 and metadata on Track 3.
5. **Directional codec** (`<json`, `>ccl`, `<csv`, `>base64`) — decodes or encodes incoming Track 1 data.
6. **Process substitution** (`<(cmd)`, `>(cmd)`).

Once a stage enters **command mode**, every token up to a flow/stage boundary (`|`, `!|`, `+|`, `$|`, `|$`, `!$`, `+$`, sinks `|>`/`|=`/`$=`, `--!`, `>>>`, `|_|`, choice arms `[...]`, `;`, or newline) is parsed as a **literal `argv` word** (unless escaped with `(expr)`, `"..."`, `$ENV`, `{...}`, or `<(...)`). Keep three differences from POSIX shells in mind:

- **`@` vs. `| @`**: On expressions (`rows @ .name`, `{1, 2} @ _ * 10`, `get_rows() @ .id`, `raw <json @ .id`, and 0-arg heads like `ls @ .name`), `@` is a direct infix operator—no `|` needed. After a command *with arguments* (`ls -la | @ .name`) or a standalone path/URI/codec stage (`./data.json | <json | @ .id`), write `| @` so command mode does not pass `"@"` as an `argv` word (leaving commands like `echo hi @ team` and `ssh -J jump user@host` quotation-free).
- **No `&` background operator**: Single `&` is an ordinary word character, not a stage separator or background sigil. Unquoted URLs with query strings (`http get https://example.com/api?a=1&b=2`) stay a single token instead of accidentally backgrounding half the line, and `cmd &` passes a literal `"&"` argument. Use `job spawn <cmd...>` for background processes.
- **`&&` and `||` are expression-only**: `x > 0 && y > 0` is boolean logic in expressions; in command mode, `cmd1 && cmd2` passes `"&&"` to `cmd1`. Chain commands conditionally with choice arms (`cmd1 [] cmd2` on success, `cmd1 ![] cmd2` on failure) or sequentially with `;` / newlines.

### The 3 Tracks

Every command or expression produces a 3-track result:

| Track | Sigil | Meaning |
| :--- | :---: | :--- |
| **Track 1** | `\|` | **Stdout / structured data stream** (text, tables, lists, or lazy `VStream`). |
| **Track 2** | `!` | **Stderr / diagnostics** (pure error/diagnostic stream). |
| **Track 1+2** | `+` | **Merged stdout + stderr**. |
| **Track 3** | `$` | **Typed return value / exit status** (`0` on success, HTTP `{status, headers}`, or `VErr` on failure). |

### Track Operator Matrix

Every flow operator is `<source_track><destination>`:

| Source Track | → Track 1 (`\|`) | → Track 3 (`$`) | → Variable (`=`) | → File (`>` / `>>`) |
| :--- | :--- | :--- | :--- | :--- |
| **1 (`\|`, stdout / data)** | `\|` *(auto-demotes T3→T1)* | `\|$` | `\|= var` | `\|> path` (`\|>>`) |
| **2 (`!`, stderr / diagnostics)** | `!\|` | `!$` | `!= var` | `!> path` (`!>>`) |
| **1+2 (`+`, merged)** | `+\|` | `+$` | `+= var` | `+> path` (`+>>`) |
| **3 (`$`, value / status)** | `$\|` | `$` | `$= var` | `$> path` (`$>>`) |

Additional track bridges:

- **`\|` always composes stage data**: takes emitted Track 1 data if present (including empty collections/strings and lazy streams without pulling), otherwise the stage's explicit expression value (`2 | _ + 1 | >json` → `3`, `{1,2} | sum | _ + 1` → `4`, `1..10 | sum`). Pipeline status history stays separate on Track 3 (`$=`, `$|`, and structural guards `[{0, _}]`). Silent commands (`true`, `mkdir`) have no data (`<-->` for `|=`, empty stdin for `|`), keeping exit code `0` on Track 3.
- **`< path`**: feeds file contents into a command's Track 1 stdin (`< -` passes empty stdin; unreadable or missing `< path` fails with `VErr` before launching the command).
- **`|>` / `|>>`**: writes emitted stdout/bytes or a successful explicit value (same selection rule as `|` and `|=`; silent successful commands write an empty file). Pre-data or stream-materialization failures leave the destination file untouched and surface `VErr` (catchable via `[--!]`, `--!`, `[]`, and `>>>`), while a failing process that emitted stdout still preserves its partial output. Direct redirect targets are pre-resolved before invoking either `cmd |> (tgt)` or `fn() |> (tgt)`, and failed pipeline sinks update the final stage's history entry in `>>>`. Use `$>` / `$>>` for explicit Track 3 / pipeline history.
- **Unified path targets**: all file sinks (`|>`, `|>>`, `!>`, `!>>`, `+>`, `+>>`, `$>`, `$>>`), stdin redirects (`<`), and command arguments consistently accept bare paths, `~` / `~/...` tilde expansion, `"{var}"` string interpolation, `(expr)` targets (e.g. `|> (full_path)`, `|>> (log_file)`, `< (in_file) cat`), and glued segments (`$HOME/file`, `(dir)/out.txt`).
- **`"{expr}"` interpolation**: evaluates `expr` and formats the result; if `expr` fails with a `VErr`, the interpolation propagates `VErr` rather than stringifying it (format caught errors explicitly with `{e.msg}` or `{e.code}`).
- **`|= var`**: captures the selected data (Track 1 if present, else explicit expression value or `VErr`, else `<-->` for silent commands) into `var`. Use `$=` explicitly to capture Track 3 (exit status, HTTP `{status, headers}` metadata, or pipeline history).
- **`(cmd)` & `{k: cmd}`**: promotes a command/pipeline's selected data into a Track 3 expression value (`(pwd) + "/src"`, `{ts: time now | time iso, f: /etc/hostname}`). To capture body and response metadata from a single execution without repeating side effects, combine sinks on one command:
  ```shva
  https://example.com |= body $= meta
  {body:, status: meta.status, headers: meta.headers}
  ```
  > **Piped HTTP bodies (`$=`):** In a multi-stage pipeline such as `body | http post <url> |= resp $= hist`, `$=` collects the full pipeline Track-3 history (`[body, {status, headers}]`). Use `hist | last` or pass the body as a positional argument (`http post <url> (body) |= resp $= meta`) to get `{status, headers}` directly.
- **Postfix `!|` / `$|`**: projects Track 2 or Track 3 onto Track 1 at stage end (e.g. `https://example.com $|` for `{status, headers}`, `2 | _ + 1 $| >json` for pipeline history `[2,3]`).
- **Postfix `>>>` (track-bundle)**: captures all three raw tracks from a single execution into a reusable Track 3 record `{out:, err:, ret:}` without repeating side effects (`out` materializes lazy `VStream`s or `<-->` when empty; `err` holds structured Track 2 values, non-empty stderr text, or `<-->`; `ret` holds Track 3 including `VErr` as ordinary data, HTTP `{status, headers}` metadata, or pipeline status lists). Composes left-to-right without parens (and unwraps nested parens like `((echo hi)) >>>`): `sh -c "echo hi; echo warn >&2" >>> | >json`, `https://example.com >>> $= {out: body, ret: {status, headers}}`, `hosts @ h => ssh (h) "uptime" >>>`.

### Extracting Members from Piped Structures

- **Single record or list from a pipeline** → access `.field` or 0-based `.N` directly after `|` (or via `|$` to force Track 3 promotion):
  ```shva
  url parse "https://example.com/foo" | .host         # -> example.com
  ''{"db": {"port": 5432}}'' | <json | .db.port       # -> 5432
  ls | .0.name                                        # -> first file's name
  "a,b,c" | str split "," | .1                        # -> b
  ```
- **Literal or variable on Track 3** → access `.field` / `.N` directly or via **`$`** (Track 3 → Track 3):
  ```shva
  {10, 20, 30}.1                                      # -> 20
  {10, 20, 30} $ .1                                   # -> 20
  ```
- **Dynamic indexing (`r.(idx)`)**: preserves index type — an integer index `r.(0)` accesses positionally, while a string index `r.("0")` looks up the keyed field `"0"`.
- **Column across every row of a table** → **`@ .field`**: `ls | @ .name`.
- **Multiple fields into variables** → **`|= {a, b}`**: `url parse "https://example.com/foo" |= {host, path}` (keyed records match strictly by name; positional lists match by position).

---

## 3. Values, Types & Literals

| Type | Examples | Notes |
| :--- | :--- | :--- |
| **Int / Float** | `42`, `-7`, `3.14` | Standard arithmetic `+ - * / %`, comparisons `== <> < <= > >=`. |
| **String** | `"hello {name}"`, `'atom`, `''raw {"a": 1}''` | Interpolated (`"..."` / multiline `"`), raw atom (`'word`), delimited raw (`''...''`), and multiline raw (`'`). |
| **Flag / None** | `<+>`, `<->`, `<-->` | Truthy, falsy, and empty/nothing. |
| **Filesize** | `512b`, `4kb`, `1KiB`, `10mb`, `2gb` | Exact decimal scaling (`1.001kb == 1001b`); lossless formatting (`1KiB`, `2500b`); dimensional arithmetic (`r.size / 1kb`, unit-preserving `avg`). |
| **Duration** | `20ms`, `1.5s`, `2min`, `1h` | Exact decimal scaling (`1.001s == 1001ms`); lossless formatting (`1500ms`); dimensional arithmetic (`elapsed / 1ms`, `1ms * 0.5 == 500us`, `2s % 1500ms == 500ms`, `-2ms`, unit-preserving `avg`). |
| **Date** | `2026-12-10`, `2026-12-10T14:30:00Z` | ISO-8601 date/timestamp literals. |
| **Bytes (`VBytes`)** | `'hello \| <bytes` | Distinct binary byte buffer; `?b` returns exact byte length. |
| **List** | `{1, 2, 3}`, `{..a, 4}` | 0-indexed (`xs.0`, dynamic `xs.(i)`), length `?xs`, spread/concat `{..a, ..b}`, mutating append `xs ++ item`. |
| **Record** | `{host: 'localhost, port: 8080, tls+, cached-}` | Field access `r.host`, optional `r?.host`, variable shorthand `{host:, port:}`, boolean postfix shorthand `{tls+, cached-}` (`<+>` / `<->`, also in `[{tls+}]` pattern guards and terminal output), projection `{.id, .name}`, spread `{..base, port: 9000}`, inline commands/pipelines `{ts: time now \| time iso}` (promotes Track 1; `!\|` / `$\|` for Track 2/3). |
| **Table** | `{{a: 1}, {a: 2}}` | A list of records; rendered as a type-aware colored table in the REPL. |
| **Range / Interval** | `1..5` *(excl)*, `1...5` *(incl)*, `(-5)..(-2)`, `1ms..3ms`, `1KiB...4KiB` | Lazy for integer ranges (including negative endpoints); duration/filesize pairs form typed intervals for membership guards (`@ [.t [1ms..3ms]]`, rejecting unstepped iteration). |
| **Stream (`VStream`)** | `yes \| lines` | Pull-based lazy stream; auto-materializes at eager boundaries. |
| **Closure** | `x => x + 1`, `(=> 42)` | First-class lexical closure capturing enclosing locals. |
| **Error (`VErr`)** | `error 404 "not found"` | Carries `.code`, `.msg`, `.stderr`, and `.trace` (call-stack frames). |

### Strings & Escape Sequences

| Form | Behavior | Example |
| :--- | :--- | :--- |
| `"..."` | Interpolated (`{expr}`) + escape sequences | `"hello {name}\n"` |
| `"\n ... \n"` | Dedented multiline interpolated block (closes on lone `"` line) | `"\n   hi {name}\n"` |
| `'word` | Single-token raw atom (stops at whitespace or `( ) { } [ ] , ; " \``) | `'ERROR`, `'localhost` |
| `''...''` | Delimited raw string (verbatim; allows spaces, `"`, `{`, `\`) | `''{"host": "localhost"}'' \| <json` |
| `'\n ... \n'` | Dedented multiline raw block (closes on lone `'` line; no escapes/interp) | `'\n   {"a": 1}\n'` |

**Escape sequences in `"..."`**: `\n` (newline), `\t` (tab), `\r` (CR), `\e` (ANSI ESC `0x1B`), `\0` (NUL `0x00`), `\"`, `\\`, `\{` (literal `{`), `\xNN` (hex byte), `\uXXXX` and `\u{...}` (UTF-8 Unicode codepoint). Unknown escapes (e.g. `\w`, `\d`, `\.`, `\s`) stay verbatim so regexes don't need double-escaping.

### Operators

- **Arithmetic**: `+`, `-`, `*`, `/`, `%`
- **Comparison**: `==`, `<>` *(not equal)*, `<`, `<=`, `>`, `>=`
- **Logical**: `&&`, `||`, `!` — `&&` and `||` are expression boolean operators that preserve short-circuiting and forward any evaluated `VErr` operand in predicates/filters (use `?.field` for intentional absence; to chain commands conditionally, use `cmd1 [] cmd2` and `cmd1 ![] cmd2`)
- **Length / Append**: `?x` (length of string/list/record/range/bytes), `xs ++ item` (mutating list append; use `'a + 'b` for string concatenation and `{..xs, ..ys}` for list concatenation)
- **Optional field**: `r?.field` (returns `<-->` instead of error if missing)

### Quantity Rounding & Exact Arithmetic

- **Checked decimal scaling & arithmetic**: duration and filesize literals/decoders strip insignificant trailing decimal zeros (so `0.50000000000GiB == 512MiB`), use overflow-checked intermediates, and raise catchable `VErr`s on 64-bit overflow or `Int.min / -1`. `avg` accumulates in 128-bit arithmetic so large positive inputs do not overflow when the mean fits.
- **Unified ties-to-even rounding policy**: whenever a duration or filesize operation rounds to a whole nanosecond or byte, `shva` applies **round half to even** symmetrically for both positive and negative values across:
  - Decimal unit literals & `<duration`/`<filesize` decoders (`0.5ns == 0ns`, `1.5ns == 2ns`, `-1.5ns == -2ns`)
  - Integer division (`3ns / 2 == 2ns`, `1ns / 2 == 0ns`, `-3ns / 2 == -2ns`)
  - Float scaling and division (`1ns * 0.5 == 0ns`, `3ns / 2.0 == 2ns`, exact `9007199254740991ns * 1.0 == 9007199254740991ns`)
  - `avg` (`{0ns, 1ns} | avg == 0ns`, `{1ns, 2ns} | avg == 2ns`) and dimensional `math median` / `math stddev`
- **Exact `Int`/`Float` comparison**: comparisons, equality, `set` membership, `uniq`, `sort`, and `memo` keys preserve exact 64-bit integer precision across the `2^53` boundary (`9007199254740993 <> 9007199254740992.0`).

### `<-->` (Absence / Null) Autocasting Contract

`<-->` (`VNothing`) represents the absence of a value (e.g. missing optional field `r?.k`, unset `$VAR`, or `{} | first`). It remains distinct under strict equality (`<--> == <-->` is `<+>`, while `<--> == 0`, `<--> == ""`, and `<--> == {}` are `<->`), and autocasts cleanly by context:

| Context | Autocasts to | Examples |
| :--- | :--- | :--- |
| **Numeric** | `0` (`Int`) / `0.0` (`Float`) | `<--> + 5 == 5`, `<--> + 1.5 == 1.5`, `(- <-->) == 0`, `math abs <--> == 0`, `<--> \| sum == 0` |
| **String** | `""` | `<--> + "abc" == "abc"`, `"x={<-->}" == "x="`, `str trim <--> == ""`, `<--> \| str join "," == ""` |
| **Collection / Pipeline** | `{}` | `<--> \| @ (_ + 1) == {}`, `?<--> == 0`, `{..<-->, 'a} == {'a}`, `count <--> == 0`, `<--> \| keys == {}`, `<--> \| values == {}` |
| **Boolean / Fallback** | Falsy (`<->`) / fallback | `!<--> == <+>`, `<--> ![] 'empty`, `<--> \|_\| 'default` |

---

## 4. Variables, Scoping & Destructuring

### Assignment

Assignments flow left-to-right into a variable, environment variable, destructuring pattern, or complete dotted/indexed path (`443 $= cfg.db.port`, `443 |= cfg.db.port`, `99 $= xs.0`, `99 $= xs.(0)`, `99 $= r.("0")`). Dynamic path segments evaluate once left-to-right and validate the entire path before mutating (integers replace existing positions preserving attached keys; strings update/insert fields and promote empty `{}` to a record; unbound roots, out-of-range indices, sets, and optional `?.` targets fail cleanly). Explicit `--!` propagation stops immediately before mutating destinations or evaluating later aggregate fields.

Values flow **left-to-right** into variables with `|=`, `!=`, `+=`, `$=`, or **right-to-left** (reverse assignment) with `=|`, `=!`, `=+`, `=$`:

```shva
42 $= count                  # Track 3 value -> variable (or: count =$ 42)
ls | count |= n              # Track 1 output -> variable (or: n =| ls | count)
my_cmd != err_log            # Track 2 output -> variable (or: err_log =! my_cmd)
my_cmd += full_log           # Track 1+2 -> variable      (or: full_log =+ my_cmd)
```

### Scoping

- Top-level assignments bind in global scope.
- **Lexical scoping & function-scoped locals by default**: assignments (`$=`, `|=`, `!=`, `+=`) inside a function create fresh locals without clobbering outer/global variables, and variable reads resolve lexically (current function/blocks → captured closure/module environment → global scope, never peeking into unrelated caller frames). Inner block frames (`@` loops, `[]` choices) continue to update bindings in their enclosing function/block scope (e.g. loop accumulators), and `with-dir` / `with-env` trailing `=>` blocks execute directly in their enclosing scope so bindings inside them persist after block exit.
- Reading captured/global variables and in-place container mutations (`xs ++ item`, `v $= state.out`) operate on the referenced binding.
- Function parameters and `@` loop binders are always strictly local (never overwrite outer variables of the same name).
- Environment variables are read with `$VAR` and updated via `env set NAME val` / `env unset NAME`, or scoped temporarily with `with-env`.

### Destructuring & Unpacking

Works in `$=`, `|=`, `@ {pat} =>`, and `({pat} => ...)`:

```shva
# Positional list destructuring with rest and ignore
{10, 20, 30, 40} $= {first, _, ..rest}

# Record destructuring with optional rename, quoted keys, order-independent rest, and nesting
# (spreading/capturing `{.._}` / `..rest` on an empty record preserves its record tag for `>json`;
# destructuring is binding-only, rejecting duplicate destinations, non-final list rest, and `{foo+}`/`{foo-}`)
{host: 'localhost, port: 8080} $= {host: h, port}
{"a,b": 1, x: 2} $= {"a,b": v, ..rest}
{user: {id: 7, name: 'Ada}, role: 'dev} $= {user: {id, name}, role}

# In loops and lambdas
rows | @ {name, size} => "{name}: {size}"
```

---

## 5. Control Flow, Choices & Error Handling

### Unified Choice Branching (`[]`, `![]`, `[guard]`, `![guard]`, `[--!]`)

- **First `[]` / `![]`**: tests ordinary values and predicate outputs with the same truthiness as `!` and `@ [pred]` (`0`, `""`, `{}`, `<->`, `<-->`, and `VErr` are falsy; use `n [0] ...` for an intentional zero test). For status-producing commands (external processes, HTTP `200...299`), tests command success (including silent success); a pipeline fails `[]` if any stage failed.
- **`[--!]` / `--!`**: `--!` always means error — `expr --!` propagates the first unhandled stage error in pipeline order (preserving explicit `<-->` propagation), and `[--!]` catches it (binding `_` and accepting standard external binders `[--!] e => body` or `[--!] {code, msg} => body`).
- **Unresolved lazy streams in status, choice & `--!`**: pending producer status is kept distinct from `0`. Inspecting pipeline status (`$|`), branching on success (`[]`), or applying `--!` directly to an unconsumed lazy `VStream` (e.g. `yes | lines --!`, `yes | lines []`, `sh -c "echo ok; exit 7" | lines $|`) fails fast with an unresolved lazy stream `VErr` rather than silently reporting `0` or hanging — consume finite streams explicitly first (`| count`, `|= rows`, `>>>`).
- **Value/pattern guards (`[200]`, `[90...100]`, `[{0, _}]`, `[{kind: 'login, ok+, ..rest}]`) & negated guards (`![a, b]`)**: match (or negate-match) the explicit Track 3 subject, including the full pipeline history. Keyed record patterns (including `{foo+}` / `{foo-}` flag shorthands for `{foo: <+>}` / `{foo: <->}`) match by field name in any order (exact size unless `.._` or `..rest` open pattern is present). Named `..rest` binds the remaining unmatched fields atomically only when the entire alternative succeeds (while `.._` stays allocation-free); parse-time validation rejects nested `..rest` in `![...]`, duplicate spreads, duplicate keys, and `..rest`/binder name collisions. Statement-level choice arms match `VErr` exit codes against integer guards (`false [1]`, `[{1, 0}]`), whereas data predicates (`==`, `<>`, `&&`, `||`, and boolean membership `x [a, b]` / `x ![a, b]`) forward evaluated `VErr`s (use `?.field` for optional data).
- **Final `[]`** after another arm: unconditional default.

```shva
# Boolean choice (truthy / falsy) & conditional command chaining (replaces POSIX && / ||)
x > 0 [] 'positive [] 'non_positive
ready ![] echo "not ready"
mkdir -p build [] cp app build/
which rg ![] echo "ripgrep missing"

# Multiline choice arms
env_name
   ['prod]
      echo "deploying prod"
   ['staging, 'dev]
      echo "deploying non-prod"
   []
      echo "unknown env"

# Range & value choice guards
score
   [90...100] 'A
   [80...89]  'B
   []         'C

# Pipeline status matching
cmd1 | cmd2
   [{0, 0}] 'both_ok
   [{0, _}] 'second_failed
   []       'failed
```

### Error Handling (`error`, `[--!]`, `--!`, `|_|`)

```shva
# Raise a typed VErr (optional numeric code, default 1)
error "something went wrong"
error 404 "missing resource"

# Catch a VErr with [--!] (binds _ or external binder `e =>` / `{code, msg} =>`;
# when a choice has only [--!] arm(s), non-error subjects pass straight through)
false | true [--!] 'failed [] 'ok
risky_op [--!] e => echo "failed ({e.code}): {e.msg}"
risky_op [--!] {code, msg} => "{code}: {msg}"

# Propagate VErr immediately out of the current function (--!)
load_cfg(p) =>
   file://{p} --! |= raw
   raw | <json --!

# Fallback unwrap (|_|) for VErr or <--> (null); valid "", {}, and empty VBytes pass through
file://missing.txt |_| "default content"
arg1 |_| "vo.id.lv"
```

### Choice Subject Binding & `exit` Unwinding

Inside choice arms (`[]`), `_` refers to the choice subject (and `[] v => body` binds it to `v`). Empty lists/records (`{}`) are falsy (`!{}` is `<+>`). Multiline `[]` choice blocks can be followed directly by `$= var` or `|= var` on the next line, and inline `cond [] a [] b` choices work directly inside `f(...)` call arguments and `{k: ...}` record literals without extra parentheses. Calling `exit [code]` inside a `[]` arm unwinds cleanly out of the enclosing function/script.

### Loop, Function Jumps & Scope-Exit `defer` (`--<`, `--<!`)

- `--| expr` — early return from a function.
- `-->` — break out of an `@` / `@!` loop.
- `--^` — continue to next iteration of an `@` / `@!` loop.
- `--< stmt` — **scope-exit defer**: schedules `stmt` to run automatically (in LIFO registration order) when the enclosing function or script scope exits, preserving the scope's return value or error (`--< net close (sock)`, `--< file close (fh)`).
- `--<! stmt` — **error-only defer**: runs `stmt` on scope exit *only* when the scope exits via an unhandled `VErr` / `--!` rollback.

---

## 6. Functions, Closures & Callables

### Named Functions

Parameters support defaults, POSIX-style `--long` / `-s` flags, and trailing variadic rest parameters (`...args`). Omitted positional parameters default to `<-->`. Leading `//` comments right above a function are shown by `help <fn>`:

- **Bare `--quick` / `--quick -q`**: **boolean switch** — binds to `<+>` when present or `<->` when absent, never consumes the following positional argument (no `= <->` default needed).
- **`--body=` / `--body= -b` / `--body -b=`**: **value-taking option** — consumes the following argument (or `--body=val`), defaults to `<-->` when omitted.
- **`--domain = "vo.id.lv"` / `--ttl = 3600`**: **value-taking option** with an explicit default value.
- **Unified signature validation**: declared functions reserve named/flag slots first, then fill remaining positional slots in order, rejecting unknown flags/kwargs, duplicate assignments (including long+short aliases like `--out one -o two`), values on boolean switches (`--loud=no`), `--param=val` for non-flag positionals, missing option values, and leftover positional arguments (code 2) across local command calls (`greet --out="log file"`, `greet -o=log`), expression calls (`greet('Alice, loud = <+>)`, compact `greet(name="Alice", loud=<+>)`, and shorthand `greet(name:, loud:)`), and script `main` entry points. Use `--` to end option parsing for declared commands (`show -- --one -q`); external commands still receive their original argument vector including literal `--`.
- **Pipelines in call arguments & argument error short-circuiting**: expression calls accept pipelines directly inside arguments (`pair(" a " | str trim, 1..4 | sum)`, `show(..1..4 | @ _ * 2)`), stopping at the outer `,` or `)`. Arguments evaluate left-to-right; explicit `--!`, failed interpolations/option values, and direct `VErr` values about to become external argv strings (including spread elements and external pipe chains) fail before evaluating later arguments or launching the command/callee (while caught `VErr` variables can still be passed to typed Shva functions like `report(e)`).
- **Static subcommand lookup**: only a literal bare word immediately following the command head qualifies for space-separated subcommand dispatch (`tool show item`, `set add x`); quoted words, computed expressions, spreads (`set (..xs)`), and words after `--` (`set -- add x`) stay positional.
- **Positional argument spread `(..xs)` / `fn(..xs)`**: expands a finite positional list or insertion-ordered set into individual arguments (`show (..xs)`, `show(..xs)`, `printf "<%s>" (..xs)`), preserving typed elements for Shva functions and passing each element as a separate argv string to external commands without word-splitting, flag re-parsing, or globbing (empty list/set supplies zero arguments; records and unbounded streams/ranges raise `VErr`).

```shva
// Greet someone, optionally loudly
greet(name = 'world, --loud -l, --prefix= -p) =>
   "{prefix}hello {name}" $= msg
   loud [] (msg | str upper) [] msg

greet Alice --loud          # Command-style call
greet -l Alice              # Boolean switch before positional arg
greet -p "yo " Alice        # Value option consumes following arg
greet("Alice")              # Expression-style call (auto-promotes Track 1 pipeline output to Track 3)
```

When a function body ends in a Track 1 pipeline (e.g. `states() => http get ... | <json`), calling it in expression position (`states()`, `states().field`, `f(states())`, `states() $= s`) automatically promotes its Track 1 output to Track 3 without requiring outer `(...)` parens around the body.

### Lambdas, Trailing `=>` Blocks & Auto-Lambdas

| Form | Meaning | Example |
| :--- | :--- | :--- |
| `x => expr` | 1-arg lambda | `make_adder(n) => (x => x + n)` |
| `a, b => expr` | 2-arg lambda | `xs \| fold 0 a, x => a + x` |
| `=> body` *(trailing on cmd)* | 0-arg thunk (one-line or indented block) | `with-dir src => pwd` |
| `(=> expr)` | 0-arg thunk expression | `f $= (=> 42)` |
| `(.field ...)` | Implicit 1-arg lambda on `_` (supports pipelines like `group (.name \| str lower)`) | `ls \| sort (.size) --rev` |
| `(_ ...)` | Implicit 1-arg lambda on `_` (supports pipelines like `any (_ \| str starts-with "a")`) | `1..10 \| any (_ > 5)` |
| `(+)` / `(*)` | Binary operator section | `{1, 2, 3} \| fold 0 (+)` |

### Bare Function Names as Callbacks

Anywhere a callable is expected (`retry`, `any`, `all`, `sort`, `group`, `fold`, `trap`, `@ [pred] fn`), you can pass a named function directly without wrapping it in a lambda:

```shva
probe(attempt) =>
   attempt < 3 [] --| error "not ready"
   "ok on attempt {attempt}"

with-dir src =>
   with-env {APP_ENV: 'prod} =>
      retry 3 10ms probe

is_even(x) => x % 2 == 0
dbl(x) => x * 2
add(a, b) => a + b

1..10 | @ [is_even] dbl
{1, 2, 3, 4} | fold 0 add
trap SIGINT on_sig
```

---

## 7. Comprehensions (`@`) & Lazy Streaming

`@` is `shva`'s unified sequence, loop, and comprehension operator. Instead of separate `where`, `select`, `each`, and `for` constructs, a single `@` form handles filtering, projection, mapping, destructuring, record/table traversal, and imperative loops — both eagerly on lists/records and lazily on streams/ranges.

### General Form

```text
<expr> @ [optional_guard] <optional_body>
<stage> | @ [optional_guard] <optional_body>
```

- **Without `|` (expression mode)**: Write `@` directly after any expression—variables (`rows @ .name`), literals (`{1, 2} @ _ * 2`), ranges (`1..10 @ ...`), function calls (`get_rows() @ .id`), postfix codecs (`raw <json @ .id`), and 0-arg command heads (`ls @ .name`).
- **With `|` (after a command with arguments or a stage)**: Write `| @` after commands taking arguments (`ls -la | @ .name`) or standalone path/URI/codec stages (`./data.json | <json | @ .id`), since command mode otherwise treats `@` as a literal `argv` word.

Inside `[guard]` and expression projections, `_` is the current element, `.field` is shorthand for `_.field`, and a leading `|` (`@ [| ...]` / `@ (| ...)`) is shorthand for `_ | ...`.

### Quick Reference

| Form | Behavior | Example |
| :--- | :--- | :--- |
| `@ [cond]` / `@ [\| pipe]` | **Filter** items where `cond` / `_ \| pipe` is truthy (or matches a record pattern / reusable record value / set / range) | `ls \| @ [.size > 1kb]`, `lines \| @ [\| str contains "err"]` |
| `@ .field` / `@ expr` / `@ (\| pipe)` | **Map / project** each item | `ls \| @ .name`, `{1,2} @ _ * 2`, `lines \| @ (\| str trim)` |
| `@` *(indented block)* | **Multi-line block** with implicit `_` (works with or without `[cond]`) | `rows \| @\n   .a $= x\n   x + 1` |
| `@ [cond] .field` | **Filter + map** in a single pass | `rows \| @ [.val > 2] .name` |
| `@ [cond] {k: .a, ...}` | **Filter + reshape** into new records (supports `{.id, .name}` & `{ok+}` shorthands) | `ls \| @ [.type == 'file] {.name, sz: .size, ok+}` |
| `@ [pred_fn] map_fn` | **Filter + map** with bare function names or closures | `1..10 \| @ [is_even] dbl` |
| `@ x => body` | **Named binder** (one-liner or indented block) | `files \| @ f => wc -l (f.path)` |
| `@ v, k => body` | **Value + index/key** binder (lists: `0..n-1`, records: key name) | `rec \| @ v, k => "{k}={v}"` |
| `@ {a, b} => body` | **Destructuring** binder (list or record pattern) | `rows \| @ {name, size} => "{name}: {size}"` |
| `@ [cond] x => body` | **Filtered loop** with named binder | `ls \| @ [.type == 'file] f => echo (f.name)` |
| `@! x => body` / `@! cmd` | **Imperative terminal loop** (streams in order, zero list retention, forwards first error, supports `-->`/`--^`, reaps stopped producers) | `paths \| @! p => touch (p)` |

> **Note (`@` vs `@!`):** `@` is a comprehension/projection operator that produces a list or lazy stream; discarding a `@` comprehension as a non-final statement without a consumer or sink is diagnosed consistently (regardless of input size) with a hint to use `@!`. Use `@!` for side-effecting loops.

---

### Filtering (`@ [cond]`, `@ [| pipe]`)

Put any boolean expression, pipeline (`[| str ends-with ".git"]` / `[_ | str ends-with ".git"]`, `[.name | str starts-with "a"]`), choice guard, closure variable, or bare predicate function inside `[...]`:

```shva
# Filter a table by record fields
ls | @ [.type == 'file && .size > 1kb]

# Leading-pipe shorthand `[| ...]` (syntactic sugar for `[_ | ...]`)
lines | @ [| str contains -i "syntax"]

# Choice-guard membership inside a filter
logs | @ [.level ['WARN, 'ERROR]]

# Filter numbers using `_`
1...20 | @ [_ % 3 == 0]

# Filter using a bare function name (no `_ =>` needed)
is_even(x) => x % 2 == 0
1...10 | @ [is_even]

# Filter using a closure variable returned from a factory
make_min(n) => (x => x >= n)
make_min(100) $= big
{20, 150, 80, 300} | @ [big]

# Record pattern guard with flag shorthands & named rest capture (binds `rest` in body)
{{a: 1, b: 2}, {a: 2, b: 3}} | @ [{a: 1, ..rest}] rest
users | @ [{active+, banned-, .._}] .name

# Reusable record predicate by exact value equality (`@ [({a: 1})]` or named variable);
# for reusable patterns with ranges, sets, or open records, use a named predicate function:
{a: 1} $= target
{{a: 1}, {a: 2}} | @ [target]
small(r) => r [{a: 1..3}]
{{a: 1}, {a: 2}, {a: 5}} | @ [small]
```

### Mapping & Reshaping (`@ .field`, `@ _ * 2`, `@ (| pipe)`, `@ {record}`, `@ fn`)

```shva
# Extract a single column from a table
ls | @ .name

# Transform scalars directly (parentheses group arithmetic: `@ (_ + 1) * 2`)
{1, 2, 3, 4} | @ _ * 10

# Pipe each element through commands inline (`(| ...)` is sugar for `(_ | ...)`)
{"  Alice ", "  Bob "} | @ (| str trim | str lower)

# Map with a bare function name (explicit `@ n => make(n)` returns closures without calling them)
dbl(x) => x * 2
1...5 | @ dbl

# Filter and project into a new table of records in one pass
ls | @ [.type == 'file && .size > 4kb] {file: .name, bytes: .size}
```

### Explicit Binders, Keys & Destructuring (`=>`)

Multi-line indented blocks work both directly under `@` / `@ [cond]` (using implicit `_` and `.field`) and with explicit `=>` binders when you want a named variable, the index/key, or destructuring. Inside an indented `@` block, call functions explicitly (`dbl(_)`) rather than relying on inline `@ dbl` callback shorthand, and use an explicit binder (`@ row => cmd (row.name)`) when passing typed fields as parenthesized command arguments (since `(expr)` command arguments with `_`/`.field` construct auto-lambdas for higher-order builtins like `any (.ok)`). In the interactive REPL, Enter auto-continues after a bare trailing `@`, while `@ [pred]` submits immediately (press `Alt+Enter` to insert a newline and add an indented body):

```shva
# Indented multi-line block with implicit `_`
rows | @ [.ok]
   .a $= x
   .b $= y
   x + y

# Single binder (one-liner)
{1, 2, 3} @ x => x * x

# Value + index on a list (`i` = 0, 1, 2)
{"alpha", "beta", "gamma"} @ item, i => "{i}: {item}"

# Value + key on a record (`k` = field name, `v` = field value)
{host: 'localhost, port: 8080, tls: <+>} @ v, k => "{k}={v}"

# Record destructuring in a pipeline
ls | @ {name, type, size} =>
   type == 'file [] "{name} ({size})" [] "{name}/"

# Multiline block body (last expression is collected; explicit <--> is preserved — use `--^` to skip)
by_sub @ entries, sub =>
   {subsystem: sub, count: ?entries, has_errors: entries | any (.level == 'ERROR)}
```

### Early Exit & Skipping (`-->` and `--^`)

Inside a multiline `@` block, `-->` breaks out of the loop and `--^` skips to the next iteration:

```shva
# Stop as soon as we find the first match
1..100 @ n =>
   n * n > 50 [] -->
   n

# Skip even numbers, keep squares of odd numbers
1...10 @ n =>
   n % 2 == 0 [] --^
   n * n
```

### Lazy Streaming (`VStream`)

When `@` is fed a **lazy stream** (an external command piped through `lines`, or a range `1..1000000000`), `@ [cond]` and `@ [cond] body` pull one element at a time on demand until a downstream consumer (`take`, `any`, `all`, `count`, `sum`, `fold`) stops pulling (avoiding materializing the full sequence; note that per-iteration evaluator temporaries are still released when the enclosing function returns):

```shva
# Infinite external stream -> filter -> drop -> take (never hangs, O(1) RAM)
yes | lines | rx y | drop 3 | take 4

# 1-billion-element range -> lazy filter + map -> take first 5
1..1000000000 | @ [is_even] dbl | take 5

# Short-circuiting predicates on huge ranges
1..1000000000 | any (_ == 42)
1..1000000000 | all (_ < 10)
```

When a lazy `VStream` hits an eager stage (like `sort`, `group`, `reverse`, or variable capture `|=`), `shva` automatically materializes it into a list. Lazy streams are single-use: attempting to traverse an already-exhausted stream raises a `VErr` (capture once with `|=` before reusing, or summarize in one pass with streaming `fold`), and `?stream` raises a `VErr` hinting to use `| count`. Failed stream pulls carry the original `VErr` (code, message, trace) through terminal display, CLI exit status, and all eager consumers—aborting before launching downstream external commands or opening file sinks—and querying status (`$|`), choice (`[]`), or `--!` on an unconsumed lazy stream fails fast with an unresolved-stream diagnostic instead of reporting `0` or hanging.

---

## 8. Globbing & Process Substitution

### Globbing

- `*`, `?`, `[a-z]` expand in command arguments; `**` expands recursively across subdirectories:
  - `ls **`, `ls src/**/*.dva` — returns a structured table of matching files.
  - `glob src/**/*.dva` — returns a list of matching paths.
  - `echo src/**/*.dva` — eager command-arg expansion.
- Non-matching globs return an error instead of silently passing a literal `*`.

### Process Substitution

- `<(cmd)` — runs `cmd` and substitutes a readable file path containing its Track 1 output:
  ```shva
  diff <(printf "a\nb\n") <(printf "a\nc\n")
  ```
- `>(cmd)` — substitutes a writable file path; when written to, feeds the contents into `cmd` (even a `shva` pipeline):
  ```shva
  printf hello | tee >(str upper |= up) |> -
  ```

---

## 9. Modules & Overlays

### Isolated Modules (`use`)

```shva
# Import module as a record namespace (hides `_`-prefixed private symbols)
use ./lib/math.shva $= m
m.VERSION
m.double(15)

# Selective import into current scope
use ./lib/math.shva only double VERSION
double(15)
```

- `source path.shva` executes a script directly in the current scope.

### Overlays

Layer temporary definitions/environment on top of your session and remove them cleanly:

```shva
overlay use ./dev.shva
overlay list
overlay hide dev
```

---

## 10. Codecs, Regex Filters & URI Schemes

### Directional Codecs

`<format` **decodes** (bytes/text → structured `shva` value); `>format` **encodes** (`shva` value → text/bytes):

| Format | Decode | Encode | Notes |
| :--- | :---: | :---: | :--- |
| JSON | `<json` | `>json` | Objects ↔ records, arrays ↔ lists. |
| CSV | `<csv` | `>csv` | Header row ↔ list of records (table). |
| CCL | `<ccl` | `>ccl` | Categorical Configuration Language. |
| TOML | `<toml` | `>toml` | Pure-Edva TOML codec. |
| YAML | `<yaml` | `>yaml` | Pure-Edva YAML codec. |
| Form / Query | `<form` | `>form` | `application/x-www-form-urlencoded` / URL query ↔ record. |
| INI | `<ini` | `>ini` | INI / systemd `.service` / `.gitconfig` ↔ nested record. |
| Dotenv | `<env` | `>env` | `.env` (`KEY=val`, `#` comments, quotes) ↔ record; pairs with `with-env`. |
| MIME / `.eml` | `<mime` | — | RFC 5322 / MIME decoder (`headers`, `text`, `html`, `parts`, `attachments`). |
| URL | `<url` | `>url` | URL percent-decode / percent-encode. |
| Raw Bytes | `<bytes` | `>bytes` | `VBytes` ↔ string. |
| Duration | `<duration` | `>duration` | Parse signed duration text with explicit unit (`"1.5s" <duration`) / format losslessly (`1500ms >duration`). |
| Filesize | `<filesize` | `>filesize` | Parse signed filesize text with explicit unit (`"1KiB" <filesize`) / format losslessly (`1KiB >filesize`). |
| Gzip | `<gzip` | `>gzip` | `>gzip` emits `VBytes`; `<gzip` decompresses. |
| Zlib | `<zlib` | `>zlib` | `>zlib` emits `VBytes`; `<zlib` decompresses. |
| Base64 / Hex | `<base64`, `<b64url`, `<hex` | `>base64`, `>b64url`, `>hex` | Standard Base64, URL-safe unpadded Base64 (JWT/PKCE), and Hex. |
| Numbers | `<int`, `<float` | `>int`, `>float` | Scalar conversions. |

Directional codecs work both as **pipeline stages** (`| <json`, `| >json`, operating on Track 1) and as **postfix converters in expressions** (without `|` or extra parens, evaluating on Track 3 and binding tighter than infix operators):

```shva
bal <float + 1.0                                      # postfix decode before arithmetic
"http://host/search?q={query >url}&format=json"       # inline inside string interpolation
"API Error: {err >json}"                              # JSON-encode record inside template
hash hmac-sha512 (secret <base64) --binary            # decode inside argument expression
raw <json .db.port                                    # chain postfix codec with field access
encoded <base64 >hex                                  # chain multiple postfix codecs
```

In command-pipeline position, keep `| <codec` / `| >codec` so command arguments such as `help <json` remain unambiguous.

### Numeric JSON Convention (`<json` / `>json`)

- **Exact 64-bit integers**: `<json` decodes integer tokens that fit in signed 64-bit `Int` directly without rounding through IEEE-754 float (`"9007199254740993" <json == 9007199254740993`), and `>json` formats `Int` losslessly.
- **Round-tripping floats**: `>json` formats floating-point values using shortest round-tripping decimals (`{1.0000001s, 1.0000002s} | @ _ / 1s | >json` → `[1.0000001,1.0000002]`, `1.0 / 3.0 | >json` → `0.3333333333333333`), while safe integral floats format compactly (`1.0` → `1`).
- **No unit tags in JSON numbers**: JSON numbers carry no duration or filesize units. Convert explicitly to a target unit before encoding (`elapsed / 1ms`, `size / 1KiB`), or serialize unit-preserving strings with `>duration` / `>filesize` before JSON transport when the unit matters.

### CSV Schema Discovery & Strict Decoding (`<csv` / `>csv`)

- **Schema discovery on encode (`>csv`)**: columns are discovered across **all** rows in first-seen order (preserving late and reordered columns, filling missing cells and `<-->` as empty strings `""`). Empty `{}` rows are permitted inside multi-row tables that have at least one column, while column-less tables (`{{}, {}}`), scalars, single records, positional lists, sets, and rows with positional elements are rejected with `>csv error`.
- **Strict rectangular decoding (`<csv`)**: header names must be unique and every data row must match the header width. Duplicate headers, excess cells, and short rows are rejected with 1-based row and column diagnostics (naming the duplicated or missing column).
- **HTTP consistency**: the exact same column-discovery and validation rules apply to HTTP `text/csv` request body serialization (`http post`/`patch`/`req -H {"Content-Type": "text/csv"}`).

### Regex (`rx`)

`rx` uses a linear-time PikeVM engine supporting inline flags (`(?i)`, `(?m)`, `(?s)`), lazy quantifiers (`*?`, `+?`, `??`, `{m,n}?`), and word boundaries (`\b`, `\B`).

- **`rx <pattern>`** filters lines or list items matching the pattern (lazy on `VStream`):
  ```shva
  ls ** | @ (.name) | rx "\.dva$"
  ```
- **`rx -F <literal>`** (or `--fixed`) matches `<literal>` as a fixed substring without regex metacharacters (`[`, `(`, `.`, `$`, `+`, `*`), combinable with `-i`, `-1`, `-n`, `-c`, `-a`, and replacement over multi-line text and `VStream`s:
  ```shva
  https://example.com/reference.md | rx -Fi "c++ (syntax)"
  ```
- **`rx <pattern> -c`** (or `--captures`) matches a string and emits a **0-indexed list** `{full_match, group1, group2, ...}` on Track 1 (or `<-->` on no match):
  - `.0` is always the full matched substring; `.1`, `.2`, … are parenthesized `(...)` capture groups.
  ```shva
  "user=ada id=42" | rx "user=(\w+) id=(\d+)" -c           # -> {user=ada id=42, ada, 42}
  "user=ada id=42" | rx "user=(\w+) id=(\d+)" -c |$ .1     # -> ada
  "user=ada id=42" | rx "user=(\w+) id=(\d+)" -c |= {_, user, id}
  "order #4921 shipped" | rx "[0-9]+" -c |$ .0             # -> 4921
  ```
- **`rx <pattern> -a`** (or `--all`) finds all non-overlapping matches across the full input and emits a list of `{full_match, group1, ...}` entries (empty `{}` when none match):
  ```shva
  open doc.qmd --raw | rx "(?ms)^```dva([^\n]*)\n(.*?)^```" -a
  ```
- **`rx <pattern> <template>`** / **`rx <pattern> <closure>`** substitutes matches across a string, list of strings, or lazy `VStream` using `$0` / `$&`, `$1`..`$9`, `${N}`, and `$$` (literal `$`), or a callback closure receiving `{full_match, group1, ...}`:
  ```shva
  "2026-12-20" | rx "(\d{4})-(\d{2})-(\d{2})" "$3/$2/$1"      # -> 20/12/2026
  "a1 b2 c3" | rx "\d+" (m => (m.0 <int * 10) >int)          # -> a10 b20 c30
  ```
- **Flags:** `-F`/`--fixed` (literal substring match), `-m`/`--multiline` (`^`/`$` match line boundaries), `-s`/`--dotall`/`--dot-all` (`.` matches `\n`), `-i`/`--ignore-case` (case-insensitive), `-1`/`--first`, `-n`/`--count N` (limit replacements per item).

### URI Schemes

| URI | Track 1 | Track 2 | Track 3 |
| :--- | :--- | :--- | :--- |
| `http://...`, `https://...` | Response body | — (diagnostics) | `{status, headers}` / `VErr` |
| `file://path` | File contents | — | `0` / `VErr` |
| `mem://key` | In-memory store read/write | — | `0` |
| `env://VAR` | Environment variable value | — | `0` |
| `clip://` | System clipboard contents | — | `0` / `VErr` |

Define custom URI handlers with `<scheme>://(uri) => ...`:

```shva
kv://(uri) => "fetched {uri}"
kv://users/42
```

---

## 11. Complete Builtin Reference

Use `help` for a color-coded overview, or `help <cmd|group|codec>` (e.g. `help str`, `help rx`, `help codecs`, `help uris`, `help <json`, `help retry`, `help <user_fn>`) for detailed inline documentation.

### Navigation, Files & System
- `ls [path/glob...]` — structured file table (`name`, `type`, `size`, `modified`).
- `cd [dir]`, `pwd`, `with-dir <dir> <thunk|cmd>` — change, print, or temporarily scope working directory.
- `mkdir [-p] <path...>` — create directories (creates parent directories automatically; accepts `-p` as no-op and piped path lists).
- `rm [-r] [-f] <path...>` — remove files or directories (`-r` recursive, `-f` ignore missing, supports `-rf` and piped path lists).
- `cp [-r] <src> <dst>` — copy files or directories (`-r` recursive; supports piped source paths).
- `mv <src> <dst>` — move or rename files/directories (with cross-device fallback; supports piped source paths).
- `touch <path...>` — create empty files or update timestamps on existing paths (accepts piped path lists).
- `mktemp [-d] [prefix]` — create a unique temporary file or directory (`-d`) under `$TMPDIR` (default `/tmp`), returning its path on Track 1.
- `stat [-L] <path>` — structured, browsable filesystem metadata record (`path`, `type`, `size`, `mode`, `perms`, `uid`, `gid`, `user`, `group`, `nlink`, `inode`, `executable`, `modified`, `accessed`, `changed`, plus `target` for symlinks; `-L` follows symlinks).
- `open <path> [--raw|-r] [--stream|-s] [--chunks|-c <n>]` — read a file and auto-decode by extension (`.json`, `.toml`, `.yaml`/`.yml`, `.csv`, `.ccl`, `.ini`, `.env`, `.eml`) into structured values (`--raw` / `-r` returns raw text; `--stream` / `-s` returns a lazy line `VStream`; `--chunks` / `-c <n>` returns a lazy `n`-byte chunk `VStream`).
- `file open <path> [mode]`, `file read <h> <n> [--text|-t]`, `file write <h> [data]`, `file seek <h> <off> [whence]`, `file close <h>` — random-access binary/text file handles (`mode`: `r`, `w`, `a`, `r+`, `w+`, `a+`, returning `{id, path, mode}`; `whence`: `start`, `cur`, `end`; pairs with `--< file close (h)`).
- `zip list [archive]`, `zip read [archive] <entry> [--bytes|-b]`, `zip create <archive> <files...>` — pure-Edva PKZIP archive inspection, extraction, and creation (`zip list` accepts a file path or piped `VBytes` and returns `{name, size, compressed, method, crc32}`; `zip create` accepts file/glob paths or a piped `{entry_name: content}` record).
- `glob <pattern>` — expand glob pattern (supports `**`) to a list of paths.
- `sleep <duration>` — native sleep accepting `VDuration` literals (`250ms`, `1.5s`, `2s`), numeric seconds (`0.5`, `2`), or duration strings; interrupts cleanly on `SIGINT`/`Ctrl-C`.
- `input [prompt] [--secret|-s]` — read a line from stdin/TTY (writes optional prompt to stderr; `-s` / `--secret` disables terminal echo for passwords; returns `<-->` on EOF).
- `sys host`, `sys disks` — structured, browsable system inspection (`sys host`: `{os, arch, hostname, kernel, cpus, mem_total, mem_free, uptime}`; `sys disks`: table of mounted filesystems `{mount, device, fs, total, used, free}` with `VFilesize` sizes).
- `echo [args...]`, `which <cmd>`, `ps`, `history`, `explore`, `help [cmd]`, `exit [code]`.

### Sequences & Tables
- `lines`, `take <n>`, `drop <n>`, `first [n]`, `last [n]`, `select <cols...>`, `reverse`, `filter <pred>`, `uniq [col]`, `flatten`, `zip <list>`.
- `sort [key_fn|.col] [--rev|-r]`, `group [--rows|-r] <key_fn|.col>`, `map-values <fn>` (literal dotted paths `.col` are strict on missing fields; invalid key selectors such as `{.a, .b}` are rejected in favor of `(_ | {.a, .b})`; `group` buckets by structural equality, returns `{}` on empty input, diagnoses string-key collisions in record mode, and `group --rows` returns `[{key:, rows:}, ...]` preserving typed keys; `map-values <fn>` transforms each value of a keyed record in input order, preserving keys and returning `{}` for empty records; `sort`/`min`/`max` use unified lexicographic string and promoted numeric ordering).
- `count [--by|-b <.col|fn>] [--rows|-r]`, `sum [.col|fn] [--by|-b <.col|fn>] [--rows|-r]`, `avg [.col|fn] [--by|-b <.col|fn>] [--rows|-r]`, `min [.col|fn] [--by|-b <.col|fn>] [--rows|-r]`, `max [.col|fn] [--by|-b <.col|fn>] [--rows|-r]`, `stats [.col|fn] [--by|-b <.col|fn>] [--rows|-r]`, `fold [--by|-b <col|fn>] [--rows|-r] <init> <fn>`, `any [pred]`, `all [pred]`:
  - `sum`/`avg`/`min`/`max`/`stats` accept no selector, one literal dotted selector (`.ms`), or one callable/closure/bare function name (`rows | sum (.t <duration)`, `rows | avg (.bytes / 1KiB)`, `rows | max (.end - .start)`). All stream lazily over `VStream`s and ranges, forward the first `VErr`, preserve `<-->` absence skipping, and strictly validate arguments before pulling (rejecting extra arguments, quoted `".col"`, record literals, and unknown flags with exit code `2`; direct calls such as `sum({1, 2})` remain supported).
  - `stats` computes `{count, rows, sum, avg, min, max}` in a single streaming pass (`rows` counts all seen items; `count` counts non-`<-->` values; under `--by --rows`, returns flat `{key, count, rows, sum, avg, min, max}` records).
  - Passing `--by|-b <.col|fn>` to `count`, `sum`, `avg`, `min`, `max`, `stats`, or `fold` performs single-pass grouped streaming aggregation (with optional `--rows|-r` table output, structural key equality, and string-key collision diagnostics). `fold --by` clones mutable `<init>` containers (like `{}` or `{n: 0}`) independently per group.
  - All eager consumers (`avg`, `min`, `max`, `sort`, `group`, `uniq`, `select`, `str join`, `zip`, `>json`, `>csv`, `first`/`last`, `reverse`, `>>>`) propagate stream/predicate `VErr`s, while `any`/`all` short-circuit as soon as decided. `select` diagnoses duplicate output column names (`select .a.id .b.id`).
- `set [list|items...]`, `set union`, `set inter`, `set diff`, `set symdiff`, `set add`, `set del` — O(1) hash-indexed, insertion-order-preserving sets (`x [s]` / `x ![s]` for O(1) membership).
- `keys`, `values`.

### Strings & Regex
- `str trim`, `str upper`, `str lower`, `str split <sep>`, `str join <sep>`.
- `str contains [-i|--ignore-case] <sub>`, `str starts-with [-i|--ignore-case] <pre>`, `str ends-with [-i|--ignore-case] <suf>`, `str replace [-i|--ignore-case] <old> <new>` (`-i` / `--ignore-case` performs case-insensitive matching/replacement directly without lowercasing the input string).
- `str parse [--lines] [--typed] [--strict] "<template>"` — parse structured log lines into records/tables using `<col>` placeholders (compiles the template once and streams lazily over `VStream` inputs so `| take N` stops early). With `--typed`, `<col:codec>` decodes scalar fields (`str`, `int`, `float`, `duration`, `filesize`; without `--typed`, `<col:codec>` stays a literal key name) and validates duplicate field names, placeholder structure, and codec names at compile time. With `--strict`, requires a full-line match (rejecting trailing text) and raises a `VErr` reporting the 1-based row number (and column name + original parse error on decode failure) instead of skipping non-matching lines.
- `rx [-F|--fixed] [-i|--ignore-case] [-m|--multiline] [-s|--dotall] [-a|--all] [-c|--captures] [-1|--first] [-n|--count N] <pattern> [<repl>]` — filter matching lines/items (lazy on streams), match literal substrings (`-F`), extract capture groups (`-c` / `-a`), or substitute matches via template string or closure.

### Environment & Scoping
- `env list`, `env get <name>`, `env set <name> <val>`, `env unset <name>`.
- `with-env <record> <thunk|cmd>` — run with temporary `$ENV` overrides.
- `export [VAR=val...]` — set and export environment variable(s) to child processes (lists env if omitted).
- `VAR=val [VAR2=val2...] <cmd>` — inline POSIX-style per-command environment overrides.

### Resilience, Caching & Signals
- `error [code] <msg>` — emit a `VErr` with stack trace.
- `memo [ttl] [key] <thunk|cmd>`, `memo clear` — memoize results with optional TTL (`20ms`, `5s`).
- `retry <attempts> [delay] [--backoff|-b] <fn|cmd>` — retry fallible commands/functions (passes attempt number `1..N`).
- `trap <SIG*|EXIT> <fn|thunk>`, `trap list`, `trap clear <SIG*>`, `trap ignore <SIG*>`, `trap raise <SIG*>`.

### Jobs & Process Control
- `job spawn <cmd...>`, `job list`, `job kill <id>`, `job wait <id>` — start and manage background processes (trailing `&` is a literal argument in `shva`, not a background operator).
- `fg [id]`, `bg [id]` — resume stopped/backgrounded jobs (`Ctrl-Z` suspends the foreground command).

### SQLite
- `sqlite query <db> "<sql>"` — returns query rows as a `shva` table.
- `sqlite exec <db> "<sql>"` — executes DDL/DML statements.
- `sqlite tables <db>` — lists tables in the database.

### Path, Time, Math, Random, Net & Hash
- **Path**: `path join`, `path dirname`, `path basename`, `path stem`, `path ext` *(includes leading dot, e.g. `".html"`, `".css"`, or `""` when none)*, `path normalize`, `path exists`, `path expand`, `path type` (`'file`, `'dir`, `'symlink`, or `<-->` if missing). Remember that bare words in command arguments are literal strings — pass variables in parentheses (`path exists (rel)`, `path ext (rel)`).
- **Time**: `time now` (local), `time mono` (monotonic clock `VDuration`), `time bench <cmd|thunk>` (returns `{elapsed, result}`), `time epoch [dt]`, `time iso [dt]`, `time date [dt]`, `time clock [dt]`, `time format <fmt> [dt]` (`strftime` + `%:z`, `%-m`/`%-d`/`%-H`/`%-I`/`%-M`/`%-S`/`%-j`, `%f`/`%3f`/`%6f`/`%9f`), `time relative [dt]`, `time parse <s> [fmt]`, `time local [dt]`, `time utc [dt]`, `time tz <zone> [dt]` (`local`, `utc`, `Z`, `±HH:MM`), `time parts [dt]`. All formatters/converters accept piped or positional `VDate`, epoch `Int`/`Float`, ISO `String`, or omitted (= `now`).
- **Process Timeout**: `timeout <duration> <cmd|thunk>` — runs an external command (in its own process group), builtin, or thunk with a monotonic deadline (`250ms`, `5s`, numeric seconds). Kills the child process group (`SIGTERM` then `SIGKILL`) on expiry and returns a typed `VErr` with code `124`.
- **Math**: `math abs`, `math floor`, `math ceil`, `math round [--precision <n>]`, `math sqrt`, `math pow`, `math sin`/`cos`/`tan`/`asin`/`acos`/`atan`/`atan2`, `math log`/`log2`/`log10`/`exp`, `math clamp`, `math median`, `math stddev [--sample|-s]`, `math pi`, `math e` (`math abs`, `math clamp`, `math median`, and `math stddev` preserve `VDuration`/`VFilesize` units using ties-to-even rounding and reject mixed dimensions).
- **Random (`rand`)**: `rand int [lo] [hi]` (or `rand int <range>`, e.g. `rand int (1...6)`), `rand float [lo] [hi]`, `rand bytes <n>` (`n` OS CSPRNG bytes as `VBytes`), `rand hex <n>` (`2n` lowercase CSPRNG hex chars), `rand uuid` (RFC 4122 UUIDv4), `rand choice` (pick one random element from piped list/range), `rand shuffle` (Fisher-Yates shuffled copy of piped list), `rand seed <n>` (seed SplitMix64 PRNG deterministically).
- **Net / URL**: `http get`, `http post`, `http patch`, `http req` (all emit response body on Track 1 and `{status, headers}` on Track 3, support `-H`/`--headers <rec>`, piped bodies, auto-serialization of structured `VList`/record bodies by `Content-Type` — JSON by default or `application/json`/`*+json`, `application/x-www-form-urlencoded`, `application/yaml`/`text/yaml`, `application/toml`, `text/csv`, raw `VBytes`, empty `<-->` — and native pure-Edva `std/tls` TLS 1.3 for `https://` with zero OpenSSL or `curl` dependency), `http serve`, `url parse` *(URL percent-encoding/decoding uses `<url` / `>url`)*.
  - `http serve <addr> [--verbose|-v] [--max-requests <n>] <handler>` — lightweight single-threaded HTTP/1.1 server (`:8080` binds `127.0.0.1:8080`; use `0.0.0.0:8080` to expose on LAN). `<handler>` can be a single-line lambda `(req => ...)` or a named function (`handler(req) => ...` then `http serve 0.0.0.0:8080 handler` — **always use a named function for multiline handlers**, as parenthesized `(req => ...)` lambdas are single-line). Uses `Connection: close` per request, 5s read timeout, 10 MB body limit (`413`), `400` on malformed HTTP, clean `SIGINT`/`Ctrl-C` shutdown, and bounded per-request memory reclamation. `--verbose`/`-v` logs `METHOD /path -> STATUS` to stderr; `--max-requests <n>` exits cleanly after `n` requests.
    - **Request `req`**: `{method, path, headers, query, raw_query, body, raw_body}` (`headers` keys lowercased; `query` parsed via `<form`; `body` auto-decoded for `application/json`/`*+json` and `application/x-www-form-urlencoded`, while `raw_body` always preserves the raw payload).
    - **Response**: `{status, headers, body}` record (when integer `status` is present; `headers`/`body` optional, structured `body` auto-serializes as JSON unless `Content-Type` is set), or bare shorthand (`String` → `200 text/plain; charset=utf-8`, `VBytes` → `200 application/octet-stream`, record/list without integer `status` → `200 application/json`, `<-->` → `204 No Content`, `error <code> <msg>` → HTTP `code` if in `400...599` else `500`).
    - **Static file server example**:
      ```shva
      mime(ext) =>
         ext [".html"] --| "text/html; charset=utf-8"
         ext [".css"]  --| "text/css; charset=utf-8"
         ext [".svg"]  --| "image/svg+xml"
         "application/octet-stream"

      handler(req) =>
         req.path == "/" [] "/index.html" ![] req.path $= p
         p | str split "?" | first | str replace "/" "" | str trim |= rel
         (path exists (rel)) []
            open --raw (rel) |= body
            path ext (rel) | str trim |= ext
            --| {status: 200, headers: {"Content-Type": mime(ext)}, body: body}
         {status: 404, headers: {"Content-Type": "text/plain"}, body: "404 Not Found"}

      http serve 0.0.0.0:8080 -v handler
      ```
  - **Raw TCP / TLS Sockets (`net`)**: handle-based client sockets backed by Edva `std/net` and pure-Edva `std/tls`:
    - `net connect <host:port> [--tls] [--timeout <dur>] [--insecure] [--ca-file <path>]` — opens a TCP (or TLS 1.3 with `--tls`) client socket and returns `{id, host, port, tls}`.
    - `net send <sock> [data]` — writes string or `VBytes` (positional or piped) and returns bytes sent.
    - `net recv <sock> [max_bytes] [--bytes|-b]` — reads up to `max_bytes` (default `4096`) as `VStr` (or `VBytes` with `-b`/`--bytes`), draining any read-line buffer first (`""` on EOF).
    - `net read-line <sock>` — reads one `\n`/`\r\n`-delimited line (stripped; `<-->` on EOF).
    - `net starttls <sock> [sni] [--insecure] [--ca-file <path>]` — upgrades an open plain TCP socket to TLS 1.3 (for SMTP/IMAP `STARTTLS`; defaults SNI to connected host).
    - `net close <sock>` — idempotently closes the socket (composes with `--< net close (sock)`).
    - `net free-port [host]` — allocates and returns an ephemeral free TCP port (default `127.0.0.1`).
- **Hash**: `hash sha256 [--binary]`, `hash sha512`, `hash sha1`, `hash md5`, `hash hmac-sha256 <key> [--binary]`, `hash hmac-sha512 <key> [--binary]`, `hash rsa-sign-sha256 <pem_or_path> [msg] [--binary|-b]`, `hash rsa-verify-sha256 <pub_pem_or_path> <sig> [msg]`.

---

## 12. Interactive REPL, Completions, `explore` & Prompt

### REPL Keybindings

| Key | Action |
| :--- | :--- |
| `Ctrl-A` / `Ctrl-E` | Start / end of line (`Ctrl-E` or `Ctrl-F` at end accepts ghost autosuggestion). |
| `Ctrl-B` / `Ctrl-F` | Left / right one character. |
| `Alt-B` / `Alt-F` | Previous / next word. |
| `Ctrl-U` / `Ctrl-K` | Kill to start / end of line. |
| `Ctrl-W` / `Ctrl-Y` | Kill previous word / yank from kill ring. |
| `Ctrl-P` / `Ctrl-N` | Previous / next history entry (or Up / Down arrows). |
| `Ctrl-R` | Reverse incremental history search. |
| `Tab` | Context-aware completion (commands, paths, vars, `--flags`, `git`, `complete_<cmd>`). |
| `Ctrl-J` / `Ctrl-O` | Submit and open result directly in the `explore` TUI. |
| `Ctrl-L` | Clear screen and redraw prompt. |
| `Ctrl-C` | Cancel current line (or interrupt a running loop/pipeline with status `130`). |
| `Ctrl-Z` | Suspend foreground external command (`fg` / `bg` to resume). |
| `Ctrl-D` | Delete char under cursor, or exit REPL on empty line. |

### Programmable Completions

Define `complete_<cmd>(prefix, line)` (or 1-argument `complete_<cmd>(prefix)`) in `config.shva` returning a list of candidate strings. `prefix` and `line` are passed directly as typed strings without re-parsing user input:

```shva
complete_deploy(prefix, line) => {"dev", "staging", "prod"}
```

Built-in completions also handle `git` subcommands/branches, `--flag` options on user functions and builtins (from shared builtin option metadata), local variables, paths, and builtins.

### `explore` TUI Pager

Pipe any table/record/list to `explore` (or press `Ctrl-O` on a browsable command like `ls`, `ps`, `history`, `sqlite query`):

| Key | Action |
| :--- | :--- |
| `j` / `k` *(or ↑/↓)* | Move selection down / up. |
| `h` / `l` *(or ←/→)* | Scroll columns left / right. |
| `Ctrl-D` / `Ctrl-U` | Half-page down / up. |
| `Enter` | Drill down into nested record/list/cell. |
| `Backspace` | Go back up one level. |
| `/` | Live filter rows. |
| `y` | Copy selected cell/value. |
| `q` / `Ctrl-C` | Quit pager. |

### Prompt Configuration (`~/.config/shva/prompt.ccl`)

```ccl
symbols = nerd          // nerd (default) | unicode | ascii
truncation_length = 3
cmd_duration_ms = 2000
git_timeout_ms = 250
transient = false
```

Project/environment context (`prompt ctx`, rendered in the right prompt by default) detects `edva.ccl` (` edva`), `.shva` scripts in the current directory (`☘ shva` in `nerd` and `unicode` presets, `shva` in `ascii`; shamrock `☘`, `U+2618`), Nix, Python, Rust, Node, and Go.

For custom prompts, define `prompt()` and/or `rprompt()` in `~/.config/shva/config.shva` using the composable builtins `prompt dir`, `prompt git`, `prompt ctx`, `prompt duration`, and `prompt status`.

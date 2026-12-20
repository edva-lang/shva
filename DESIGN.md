# `shva` — Design Specification

> **Historical Note**: This document captures the original design rationale and architecture for `shva`. For the authoritative, up-to-date reference of the current **0.3.0** language, builtins, codecs, and semantics, see [`MANUAL.md`](MANUAL.md). The core syntax examples below have been aligned with 0.3.0 (`[]` / `[guard]` / `[--!]` choices, `{k: v}` records, `$=` / `|=` sinks, and `take` / `last` / `drop` / `fold` pipelines).

> A structured, Nushell-inspired shell whose syntax and idioms stay as close to **Edva** as possible while remaining ergonomic for interactive command-line use.

---

## 1. Philosophy & Core Model

- **Standalone interpreted shell language** implemented in Edva, designed for both interactive REPL usage and scripting (`.shva`).
- **Dynamic structured runtime** (inspired by Nushell): pipelines pass typed runtime values (tables, records, lists, primitives, lazy streams) rather than only flat text, while seamlessly bridging to external OS processes.
- **Edva-first syntax**: zero bare keywords (`if`, `else`, `for`, `while`, `fn`, `try`, `catch`, `return` do not exist), prime-marked rebindable locals (`x'`), string templates (`"{expr}"`), unified value-producing `@` cycles, guard patterns (`[guard]`), unified functions/commands, and FP-style prelude combinators (modeled after Edva's `std/fp`, Haskell Prelude, and Ramda).
- **3-track left-to-right flow model**: every computation consumes `0` (stdin/input) and produces three parallel tracks flowing strictly **left $\to$ right**—Track 1 (`stdout`, symbol `|`), Track 2 (`stderr`, symbol `!`), Track 1+2 (`both`, symbol `+`), and Track 3 (`value` / `ret`, symbol `$`)—following one regular 2-character grammar `<source><dest_or_sink>` (with identical-side coercion `||` $\to$ `|`, `$$` $\to$ `$`).
- **Pragmatic shell divergences from Edva**: where interactive shell ergonomics genuinely conflict with Edva's compiled-language syntax, `shva` makes minimal, orthogonal adjustments:
  1. **Regular `<source><dest_or_sink>` track algebra**: variable sinks end in `=` (`|= var`, `!= var`, `+= var`, `$= var`), file redirects end in `>`/`>>` (`|>`/`>`, `!>`, `+>`, `$>`), pipes end in `|` or `$` (`|`, `!|`, `+|`, `$|`, `|$`, `!$`, `+$`, `$`), not-equal is `<>`, append is `++`, and **`=>` stays Edva's exact lambda/function arrow**.
  2. **Zero-prefix syntactic dispatch**: no `$ ` expression prefix and no `^` external sigil. Numbers (`3 + 4`), literals/brackets (`"..."`, `'word`, `{...}`, `(...)`, `[...]`, `@`), `fn(...)` calls, and `ident <op>` (`x + 1`, `count > 0`, `files $| ...`) parse as Expressions; words followed by barewords/flags (`ls -la`, `7z x`, `id -u`, `str replace "a" "b"`) parse as Commands; a bare single identifier evaluates as a local variable if in scope, else invokes a command.
  3. **Unambiguous `|` pipes and `[]` choices**: `|` is always the Track 1 pipe—including inside `(...)` (so `(2 | _ + 1)` evaluates to `3`)—while branching and error recovery use `[]`, `![]`, `[guard]`, `![guard]`, and `[--!]`, resetting branch bodies back to neutral stage-start so pipes work naturally inside arms.
  4. **Contexts** unify how syntactic forms produce 3-track computations: **Command**, **Expression**, **Bare Path**, **URI Scheme (`<scheme>://`)**, and **Codec (`<fmt` / `>fmt`)**.

---

## 2. Computations, Flows & Contexts

### 2.1 The 3-Track Left-to-Right Flow Model

Every computation in `shva` has the same uniform interface:

```text
         ┌─────────────┐
  0 (in) ┤             ├─ 1 (`|`)   stdout / structured data
         │ computation ├─ 2 (`!`)   stderr / diagnostics
         │             ├─ 3 (`$`)   value / exit status
         └─────────────┘
```

- **Sequencing (`stmt1; stmt2`)**: Track 1 and Track 2 stream continuously to the enclosing scope; unused Track 3 statuses (including ordinary non-zero failures) are discarded at end-of-line unless explicitly propagated with `--!` or handled with `$=` / `[]` / `[--!]` / `|_|`, and the final statement determines the block/script result (multi-stage pipelines apply the all-stage exit policy; see §7).
- **Regular `<source><dest_or_sink>` Operator Matrix** (identical-side coercion: `||` $\to$ `|`, `$$` $\to$ `$`; not-equal = `<>`; append = `++`; lambdas = `=>`):

| Source Track | **→ Track 1 (`\|`)** | **→ Track 3 (`$`)** | **→ Variable (`=`)** | **→ File (`>` / `>>`)** | **Branching** |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1 (`\|`, stdout)** | `\|` *(coerced)* | `\|$` *(promote T1→T3)* | `\|= var` | `\|> path` / `> path` (`\|>>`/`>>`, `> -` close) | — |
| **2 (`!`, stderr)** | `!\|` | `!$` *(promote T2→T3)* | `!= var` | `!> path` (`!>>`, `!> -` close) | — |
| **1+2 (`+`, both)** | `+\|` | `+$` *(promote T1+2→T3)* | `+= var` | `+> path` (`+>>`, `+> -` close) | — |
| **3 (`$`, value)** | `$\|` *(demote T3→T1)* | `$` *(coerced feed)* | `$= var` | `$> path` (`$>>` append) | `[]`, `![]`, `[guard]`, `![guard]`, `[--!]`, `\|_\|` |

- **Additional Flow Wiring**:
  - **Pipeline Track 3 collection**: a single stage produces a scalar on Track 3 (`foo $= code`); a multi-stage pipeline (including multiline continuations ending in `|`) collects every stage's Track 3 status into a list `{c1, c2, ...}`—like a first-class `$PIPESTATUS` that you can bind (`foo | bar $= codes`) or pattern-match directly with indented guards:
    ```shva
    foo | bar |
       baz $= codes             // {c1, c2, c3}

    foo | bar
       [{_, 1}] cmd1            // bar exited 1
       [{0, _}] cmd2            // foo exited 0, bar exited non-zero
    ```
    Separate statements (`;` or newlines without trailing `|`) stay independent—use `{`foo`, `bar`}` or `++` (`codes ++ x`) to collect across sequential statements.
  - **Promote Track 1 into inline expression**: `ls src |$ ?_ + 1 $= count`.
  - **Feed / close stdin (`0`)**: `< /path` / `< -`, e.g. `< ~/myfile lines`.
  - **Multi-track capture**: combine terminators on one command (`make |> /tmp/out.log != errs $= code`).

### 2.2 Contexts & Zero-Prefix Dispatch

Every flow operator (`|`, `!|`, `+|`, `$|`, `;`) or newline **resets** parsing to the neutral stage-start dispatcher—no `$ ` prefix and no `^` external sigil:

| Context | Stage-Start / Entry | `0` (in) | `1` (stdout) | `2` (stderr) | `value` (`ret`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Bare Path** | `/path`, `./path`, `../path`, `~/path` | empty $\to$ read/list/exec; piped $\to$ write/stdin | file bytes, `ls` table (dir), or exec stdout | I/O or exec stderr | status / exit code / bytes written |
| **URI Scheme (`<scheme>://`)** | `https://...`, `clip://`, `file://...`, `mem://...`, `env://...` | empty $\to$ read/GET; piped $\to$ write/POST | data stream / response body | transport / protocol diagnostics | status or `{status, headers}` / `VErr` |
| **Codec (`<fmt`, `>fmt`)** | `<json`, `>json`, `<csv`, `>gzip`, `<base64`, `<duration`, `<filesize` | raw bytes (`<fmt`) or structured value (`>fmt`) | decoded/encoded structured value or bytes | parse/encode errors | status / error |
| **Expression** | Number literal (`3`, `10kb`), `"..."`, `'word`, `{`, `(`, `[`, `@`, unary `?`/`!`, `fn(...)`, or `ident <op>` (`x + 1`, `count > 0`, `files $\|$`) | piped `_` | inner stdout | inner stderr | evaluated value |
| **Command** | Any word followed by barewords/paths/`-flag` (`ls -la`, `7z x`, `id -u`, `greet ada`), or `` `...` `` | stdin | stdout stream | stderr stream | exit code / command return |

- **Identifier disambiguation**:
  - `fn(...)` (no space before `(`) $\to$ Expression call (or `fn(params) =>` declaration).
  - `ident <edva-op>` (`+`, `- ` with space, `*`, `/`, `==`, `<>`, `<`, `>`, `&&`, `||`, `.`, `[`, `@`, `$=`, `$|`, or `[]` / `[guard]`) $\to$ Expression (so typos like `cnt + 1` still error as undefined variable, and `id -u` / `file foo.txt` still parse as Commands even if `id`/`file` is a local variable!).
  - **Bare single identifier alone on a line** (`x` vs `ls`): evaluates local variable `x` if in scope; otherwise invokes command `ls`.
- **Digits vs. digit-commands**: the lexer distinguishes valid numeric literals (`3`, `10kb`, `0xFF`) from words (`7z`, `2to3`), so `3 + 4 $= x` is an Expression while `7z x archive.7z` is a Command.
- **No `^` external sigil**: external binaries are invoked plainly (`ls`, `grep`, `git`, `7z`). To bypass a shadowing builtin/function/variable, use a bare path (`/bin/ls`) or an `exec` builtin.
- **Dynamic command names**: `(expr)` in command-head position invokes the evaluated string as a command—e.g. `(bin) (flag)`, `($EDITOR) file.txt` (unambiguous because Expression `(expr)` is never followed by space + arguments).
- **Command $\leftrightarrow$ Expression escapes**:
  - Inside Command context: `(...)` or `"{...}"` escapes into Expression context (`echo (x + 1)`, `ls (dir)`, `cd "{dir}/src"`). Single-variable `(x)` is valid at command-argument boundaries.
  - Inside Expression context: `(cmd)` promotes a command or pipeline's Track 1 data to Track 3 (`(ls *.dva | count) + 1 $= count`). URI schemes (`https://...`) work directly in Expression context without backticks.
- **Bare Path context**: a path starting with `/`, `./`, `../`, or `~` evaluates uniformly regardless of whether `|` follows:
  - **Executable file**: runs it (`0` = stdin, `1`/`2` = stdout/stderr, `value` = exit code).
  - **Directory**: emits its `ls` table on `1` (`~/projects | @ [.size > 1kb]`; use `cd` to change directory).
  - **Regular file** (or new file when `0` is piped): empty `0` streams contents on `1` (`~/notes.txt | lines`); piped `0` writes to the file (`ls | >json |> /tmp/out.json`).
- **URI-scheme dispatch**: any `<scheme>://<rest>` dispatches to an ordinary lexically-scoped `shva` function declared as `<scheme>://(uri) => ...` (built-ins `https://`, `http://`, `file://`, `clip://`, `mem://`, `env://` and user-defined handlers share the exact same mechanism).
- **Directional codecs (`<fmt` / `>fmt`)**: tight `<` = **from** (parse/decode/decompress into `shva`), tight `>` = **to** (serialize/encode/compress out of `shva`), e.g. `<json`, `>json`, `<csv`, `>gzip`, `<base64`, `<duration`, `>duration`, `<filesize`, `>filesize`. Zero collision with spaced `<` / `>` comparisons or `< /path` / `|> /path` file redirects. Regex filtering and capture use the `rx <pattern>` builtin.

### Examples

```shva
// Command context (default — including digit-prefixed commands, no ^ sigil)
ls -la /tmp
7z x archive.7z
git commit -m "initial commit"
echo $HOME

// Expressions (zero prefix!)
3 + 4 $= x
x * 2 + 1 $= y
{name: 'ada, score: 42} | >json | https://api.example.com/submit $= code

// Escaping Command -> Expression with (...) or "{...}"
"/var/log" $= dir
echo (1 + 2 * 3)
ls (dir)
cd "{dir}/nginx"

// Capturing Track 1 / Track 2 into variables or piping straight into an expression
ls -la /tmp |= files
(ls src | count) + 1 $= count
"found {ls *.dva | count} edva files" $= msg

// Flows, URI schemes, codecs, multi-track capture & unified @
https://api.example.com/users | <json | @ [.active] .name | >json | clip://
~/data.csv | <csv | sort (.size) | >json |> /tmp/sorted.json
make |> /tmp/build.log != errs $= code
```

### 2.3 Glob & Path Expansion (Command Context)

- **Eager expansion (Zsh/Fish-style)**: unquoted glob tokens (`*.dva`, `src/**/*.shva`, `file?.txt`, `img_[0-9].png`) eagerly expand to matching path strings before invoking any command (builtin, user function, or external).
- **Error on unmatched**: 0 matches produces a catchable `Error` (recoverable via `|_|` / `[--!]`) rather than passing the literal pattern string. For non-failing programmatic globbing, use the `glob "*.dva"` builtin (returns `List`, possibly empty).
- **No accidental variable globbing**: `String` values passed via `(p)` or `"{p}"` are *never* auto-globbed.
- **Defaults**: `*` skips hidden dotfiles unless explicitly prefixed (`.*`); `**` matches 0+ directory levels (`**/*.dva` includes `./a.dva`); leading unquoted `~` / `~user` expands to the home directory (never inside `"..."`); bare `[...]` after whitespace stays a `[guard]` token (character-class globs only parse when attached to a bareword path, or via `glob`).

---

## 3. Variables & Environment Sigil (`$`)

`shva` cleanly separates **local variables**, **OS environment variables**, and **stream-to-variable sinks**:

- **Local variables** — **no sigil** (pure Edva), bound via Track 3 `$=` sink:
  - Immutable by default: `42 $= x`
  - Rebindable with trailing prime (`'`): `0 $= x'; x' + 1 $= x'`
  - Interior mutation on mutable aggregates does not require prime: `xs ++ 1`, `8080 $= rec.port`.
- **OS environment variables** — **`$VAR` (no space after `$`)**:
  - Read anywhere (Command and Expression contexts): `echo $HOME`, `$PATH $= p`, `"user: {$USER}"`.
  - Update via `$=` or interior append: `'hx $= $EDITOR`, `$PATH ++ "/usr/local/bin"`.
  - **Typed `$PATH` & env conversions**: `$PATH` lives as a real `List` inside `shva` (`$PATH ++ "/opt/bin"`, `$PATH $| uniq |= $PATH`), automatically split on `:` at startup and joined back to `:` when spawning external OS processes (extensible to custom env-var conversions).
  - Lexically scoped to blocks/commands (like Nushell): changes propagate to child processes spawned in that scope without leaking to the parent scope unless modified at top level.
- **Stream-to-variable sinks** — **`|= var` / `!= var` / `+= var` / `$= var`**: captures Track 1, Track 2, Track 1+2, or Track 3 into a local variable (`ls |= files`, `make != errs`, `3 + 4 $= x`).

---

## 4. External Command Interop & Streaming

- **External $\to$ External** (`cmd1 | cmd2`): connected directly via native OS pipes with zero intermediate buffering.
- **External $\to$ Internal**: external stdout arrives on Track 1 as a lazy `ByteStream` (converted on demand via `lines`, `<json`, `<csv`, `str::trim`, etc.).
- **Internal $\to$ External**:
  - `String` / `Binary` / `ByteStream` streams raw bytes directly.
  - `List` of strings streams newline-delimited lines.
  - Structured table/aggregate auto-renders to UTF-8 text when piped to an external binary (or serialize explicitly with `>json` / `>csv`).

---

## 5. Control Flow: Choices (`[]`), Guards & Unified `@` Cycles

In current `shva` (0.3.0), **`|` is always the Track 1 pipe**—including inside parentheses (so `(2 | _ + 1)` evaluates to `3`). All branching, pattern matching, and error recovery use unified bracketed choice arms (`[]`, `![]`, `[guard]`, `![guard]`, `[--!]`):

1. **`[]` / `![]`**: truthy / falsy branch on ordinary values and predicate results (and command success for status-producing commands). A trailing `[]` after any other arm acts as the unconditional default.
2. **`[guard]` / `![guard]`**: matches (or negate-matches) value, range, list, set, or keyed record patterns against the subject (including multi-stage pipeline status lists like `[{0, _}]`).
3. **`[--!]`**: catches a `VErr` error (binding `_` or accepting `[--!] e => body` / `[--!] {code, msg} => body`), mirroring `--!` error propagation.
4. **Stage-start reset**: every choice arm resets parsing to neutral stage-start, so pipes (`|`) and commands work directly inside branch bodies without extra escaping.

### 5.1 Choices & Guards

```shva
// Multiline choice: `[]` arms (inner `|` in Command arms are pipes!)
cond
   [] command-true | command2
   [] command-false | command3

// Same-line guard: `[]` starts the branch, subsequent `|` is a pipe
debug [] ls | rx "dva"

// Multi-branch guard choice inside a function declaration
classify(x) =>
   x
      [100]     'perfect
      [90...99] 'distinction
      [50..90]  'pass
      []        'fail

// Inline expression choice (no parens required inside args/records; `|` inside `()` stays a pipe!)
(count > 0 [] 'non-empty [] 'empty) $= label

// Value, range & error guards (using 'word single-word string literals)
ext ['dva, 'shva] echo "edva family"
n ![0...9] echo "not a single digit"
risky_op [--!] e => echo "failed ({e.code}): {e.msg}"
```

### 5.2 Unified `@` Cycles & Terminal `@!` Loops

Unlike Edva's split between `@`, `@>`, `@@`, and `@@>`, `shva` centers on the **unified `@` comprehension operator** plus **`@!` for imperative side-effect loops**:
- `@` is **value-producing (map/filter-like)** over structures (`List`, `Range`, `Record`, `Set`, lazy `VStream`) and **`String`s** (iterating Unicode characters as 1-char `String`s; no separate `Rune` type, no `@>` or `@@`).
- `@!` is the **imperative terminal loop operator**: streams iterations in order with zero list retention and forwards the first error (while discarding an unconsumed `@` comprehension as a non-final statement is diagnosed with a hint to use `@!`):

```shva
// Map / project
ls | @ .name
ls | @ {.name, .size}
ls | @ r => {name: r.name, kb: r.size / 1kb}

// Character-wise map over a String
'hello | @ c => (c | str upper)

// Filter-map via guard in @
ls | @ [.size > 1kb] .name

// Fold (or `ls | sum .size`)
ls | @ .size | fold 0b (+)

// Side-effecting loop over files (`@!` runs for side effects without building a result list)
ls *.dva | @! f =>
   echo "checking {f.name}"
   edva check (f.name)
```

- Loop control keeps Edva's `-->` (break), `--^` (continue), and `--|` (early return from function).

### 5.3 Pared-Down Operator & Precedence Table

`shva` trims Edva's 18-tier operator table down to a lean, shell-focused set (using standard `<=` / `>=` comparisons and `<>` for not-equal, so `!>` is exclusively the Track 2 stderr sink).

- **Spaces required around binary operators**: infix operators (`+`, `-`, `*`, `/`, `==`, `<>`, `|`, etc.) require surrounding whitespace—so hyphenated commands/flags (`id -u`, `foo-bar`), relative paths (`src/main.dva`), ISO-8601 dates (`2026-11-26T23:47:14+02:00`), and `$VAR` never collide with binary operators. *(Range endpoints `0..10` / `0...10`, member access `r.x`, `mod::sym`, and call `f(x)` remain tight, matching Edva.)*

| Tier (loosest $\to$ tightest) | Operators | Role |
| :--- | :--- | :--- |
| 1. Sequence | `;` | Statement separator |
| 2. Terminators / Sinks | `$=`, `\|=`, `!=`, `+=`, `\|>`, `\|>>`, `!>`, `!>>`, `+>`, `+>>`, `$>`, `$>>`, `<` | Bind Track 3/1/2/1+2 to vars or files, feed stdin |
| 3. Flow Pipes | `\|`, `!\|`, `+\|`, `$\|`, `\|$`, `!$`, `+$`, `$`, `>>>` | Connect Track 1/2/1+2/3, demote/promote tracks, or bundle all 3 tracks |
| 4. Cycle / Jump | `@`, `@!`, `-->`, `--^`, `--\|`, `--<`, `--<!` | Value-producing comprehension, imperative terminal loop, break, continue, early return, defer |
| 5. Choice / Ram | `[]`, `![]`, `[guard]`, `![guard]`, `[--!]`, `\|_\|` | Branching, pattern guards, error catching, unwrap-or-default |
| 6. Mutate | `++` | In-place list append |
| 7. Range | `..`, `...` | Half-open (`0..10`) and inclusive (`0...10`) ranges / typed intervals |
| 8. Logical OR | `\|\|` | Short-circuit boolean OR (forwards evaluated `VErr`) |
| 9. Logical AND | `&&` | Short-circuit boolean AND (forwards evaluated `VErr`) |
| 10. Comparison | `==`, `<>`, `<`, `>`, `<=`, `>=` | Value comparisons |
| 11. Addition | `+`, `-` | Arithmetic add/sub (and string/bytes concat) |
| 12. Multiplication | `*`, `/`, `%` | Arithmetic mul/div/mod |
| 13. Unary Prefix | `-`, `!`, `?` | Negation, logical NOT, length (`?xs`, `?s`) |
| 14. Postfix / Access | `()`, `.`, `?.`, `<fmt`/`>fmt`, `--!` | Call, field/optional access, postfix codec, error propagation |

*Explicitly dropped from Edva*: `@@`, `@>`, `@@>`, `>--`, `$>>`, `$+>`, `$->`, `.>`, `|->`, `|+>`, `|-->`, `|++>`, `!!`, `:=`, `::=`, bitwise/shift (`.|.`, `.^.`, `.&.`, `.!.`, `~~`, `.<.`, `.>.`), `&`, `++`, `+b`, `??`, `: cast`, `{N}`, `@[...]`, `#size`/`#align`/`#member`, and `!<`/`!>` comparisons.

---

## 6. Data Model & Value Types

Full Nushell-inspired dynamic structured value model, with **one unified aggregate type** (ordered, dynamic, heterogeneous, key-optional list/map—similar to Lua tables, written `{...}`):

- **4 non-overlapping bracket roles**:
  - `(...)` — grouping, Expression-context escape, call arguments
  - `{...}` — the sole aggregate literal (`{}`, `{1, 2, 3}`, `{name: "ada", size: 1kb}`, `{"content-type": "application/json"}`, `{host:, port:}`, `{10, name: "ada"}`)
  - `[...]` — guard patterns (`[1, 2]`, `[0...9]`, `[.size > 1kb]`, `!['a, 'b]`, `[--!]`)
  - `` `...` `` — Command-context escape

| Type | Examples / Syntax | Notes |
| :--- | :--- | :--- |
| `Int` | `42`, `0xFF`, `0b1010`, `0o755` | 64-bit signed integer |
| `Float` | `3.14`, `1.0e-5` | 64-bit IEEE-754 float |
| `Ram` *(dynamic)* | `<+>`, `<->`, `<+ val +>`, `<-->`, `<- err ->` | Runtime Edva ramifications unifying booleans (`<+>`/`<->` $\leftrightarrow$ JSON `true`/`false`), optional/absent values (`<-->` $\leftrightarrow$ JSON `null`), and command/runtime errors (`VErr` with `.code`, `.msg`, `.stderr`, `.trace`) |
| `String` | `'hello`, `"hello {name}"`, `''raw {"a": 1}''`, `"\n...\n"`, `'\n...\n'` | UTF-8 strings: `'word` single-word raw literal, `''...''` delimited raw literal, and `'\n ... \n'` multiline indentation-stripped raw literal; `"..."` and `"\n ... \n"` interpolated templates with `\` escaping and `{expr}` interpolation |
| `Bytes` | `'hello \| <bytes` | Distinct binary byte buffer (`VBytes`) |
| `Filesize` | `512b`, `10kb`, `2mb`, `1KiB`, `1gib` | Unit-aware byte quantities (comparable & arithmetic-compatible) |
| `Duration` | `500ms`, `2s`, `5min`, `1h` | Unit-aware time spans |
| `Date` | `2026-11-26`, `2026-11-26T23:47:14Z`, `2026-11-26T23:47:14+02:00` | Unquoted ISO-8601/RFC-3339 timezone-aware instants (unambiguous because binary `-`/`+` require spaces); `Date - Date` $\to$ `Duration`, `Date +/- Duration` $\to$ `Date`, instant-aware comparisons, human-relative REPL display |
| `Range` | `0..10` (half-open), `0...10` (inclusive), `(-5)..(-2)`, `1ms..3ms` | Integer iteration & typed interval membership guards (use `take` / `last` / `drop` for slicing) |
| `List` (unified aggregate) | `{}`, `{1, 2, 3}`, `{name: "a", size: 1kb}`, `{"k": v}` | Ordered, dynamic, heterogeneous, key-optional list/map; a list of keyed aggregates renders as a Unicode table at the REPL |
| `Closure` | `x => x * 2`, `(_ * 2)`, `(.size)` | First-class functions & implicit lambdas |
| `Stream` | Lazy `VStream` | Constant-memory streaming across pipelines |

### 6.1 Cell Paths & Spread (`..xs`)
- **Cell paths**: `.col` accesses a record field (or `@ .col` projects a column across a table); `.0` indexes positionally (`files.0.name`); optional `?.` returns `<-->` on missing keys or out-of-bounds indices instead of failing (`cfg.server?.port |_| 8080`).
- **Spread (`..xs`)**: prefix `..` splices a `List` into command arguments (`rg (..flags) (..files)`) or merges aggregates (`{..defaults, port: 9000}`)—unambiguous with infix `a..b` / `a...b` ranges.

### 6.2 JSON Mapping (`<json` / `>json`)
- **Primitives**: `Int`/`Float` $\leftrightarrow$ number (preserving exact 64-bit `Int` values and round-tripping `Float` decimals; unit quantities do not carry unit tags in JSON—encode with `>duration`/`>filesize` or divide by unit first), `String` $\leftrightarrow$ string, `<+>`/`<->` $\leftrightarrow$ `true`/`false`, `<-->` $\leftrightarrow$ `null`.
- **Aggregates**:
  - All-positional `{1, {2, 3}}` $\leftrightarrow$ JSON array `[1, [2, 3]]`.
  - All-keyed `{name: 'ada, meta: {x: 1}}` $\leftrightarrow$ JSON object `{"name": "ada", "meta": {"x": 1}}` (key order preserved).
  - Table `{{name: 'a}, {name: 'b}}` $\leftrightarrow$ JSON array of objects `[{"name": "a"}, {"name": "b"}]`.
  - Empty `{}` serializes as `[]` (empty records created via `{..empty_rec}` preserve `{}`).
  - **Mixed positional + keyed** (`{10, name: 'ada}`) produces an error in `>json`.

---

## 7. Error Handling & Exit Codes

Errors are **negative Ramifications** (`VErr` with `.code`, `.msg`, `.stderr`, `.trace`)—no `try`/`catch` keywords:

- **Unused Track 3 values discard at EOL**: an unused Track 3 value (including an ordinary non-zero exit code) is silently discarded at end-of-line in scripts/blocks, while the final expression determines script exit status—use `--!` to propagate/abort early (`python3 run.py --!`), or handle explicitly with `$= var`, `|= var`, `[]`, `[guard]`, `[--!]`, or `|_|`.
- **All-stage pipeline exit policy**: when a multi-stage pipeline is evaluated as a final statement or tested with `--!` / `[]` / `[--!]`, any failing stage in its Track 3 status history surfaces as an unhandled error (e.g. `false | cat` or `sh -c "exit 7" | lines | count` preserves the failing producer's status, unless deliberately cancelled by a lazy short read like `yes | lines | take 1` or explicitly bundled/captured via `>>>` / `$=`).
- **Single-line command ramification**: after a command, `[guard]`, `[]` (success guard), or `[--!]` (error guard) starts a Track 3 ramification—e.g. `grep -q foo bar.txt [] 'found [] 'missing $= status` or `grep -q foo bar.txt [0] 'found [] 'missing $= status`.
- **Inline error recovery (on Track 3 `value`)**:
  - **Fallback (`|_|`)**: `open config.json |_| {port: 8080, debug: <->}`
  - **Error handler (`[--!]`)**:
    ```shva
    mkdir build [--!] err => echo "mkdir failed ({err.code}): {err.msg}"
    ```
  - **Branch on exit code / HTTP status**:
    ```shva
    grep -q foo bar.txt
       [0] echo "found"
       [1] echo "not found"
       []  echo "grep error"
    ```
  - **Propagate (`--!`)**: inside a function/script, `open file.json --!` returns the `VErr` immediately to the caller.
- *No static Ram type annotations needed*: since `shva` is dynamically typed, only runtime values (`<+>`, `<->`, `<-->`, `VErr`) exist; static `< T | E >` type syntax is omitted.

---

## 8. Unified Functions & Custom Commands

There is **no split** between "functions" and "custom commands". Named functions are **declarations** of the form `name(params) => body` (while anonymous lambdas inside expressions keep Edva's `x => ...` syntax). Every declared function is automatically callable both in **Command context** (with barewords & `--flags`/`-f`) and in **Expression context** (with positional & named args):

```shva
// Declare once with optional defaults and --long / -short flags
greet(name = 'world, --loud -l) =>
   "hello {name}" $= msg
   loud [] (msg | str upper) [] msg

// Call in Command context
greet ada --loud
greet -l

// Call in Expression context
greet('ada, loud = <+>) $= res

// Pipeline-aware function (receives Track 1 input as `_`)
large_files(min_size = 10kb) =>
   _ | @ [.size > min_size] | sort (.size)

ls | large_files 1mb
```

---

## 9. FP Prelude & Builtin Suite (v1)

Instead of SQL-ish hyphenated Nushell verbs (`where`, `select`, `sort-by`, `group-by`), `shva` pairs **Edva-native pipeline idioms** with a concise builtin prelude:

### Edva-Native Table Idioms
- **Project**: `ls | @ {.name, .size}`
- **Filter**: `ls | @ [.size > 1kb]` or `ls | filter (.size > 1kb)`
- **Slice**: `ls | take 5` (first 5), `ls | last 5` (last 5), `ls | drop 5` (drop 5)
- **Fold**: `ls | @ .size | fold 0b (+)` (or `ls | sum .size`)

### FP Prelude Functions *(aspirational v1 design inventory — see [`MANUAL.md`](MANUAL.md#11-complete-builtin-reference) for currently implemented builtins)*
- **Transforms**: `map`, `filter`, `reject`, `flat_map`, `flatten`, `reverse`, `uniq`, `uniq_by`, `chunk`, `zip`, `zip_with`
- **Ordering & Grouping**: `sort`, `sort_by`, `group_by`, `partition`
- **Slicing & Reductions**: `take`, `drop`, `take_while`, `drop_while`, `fold`, `reduce`, `scan`, `find`, `any`, `all`, `count`, `sum`, `min`, `max`
- **Combinators**: `ident`, `const`, `flip`, `on`, `complement`, `both`, `tap`

### Core Shell & Structured Data Builtins *(aspirational v1 design inventory — see [`MANUAL.md`](MANUAL.md#11-complete-builtin-reference) for 0.3.0 builtins and space-separated `str *` naming)*
- **Filesystem & OS**: `cd`, `pwd`, `ls`, `open`, `save` (`-f`/`-a`), `mkdir`, `rm`, `cp`, `mv`, `glob`, `ps`, `which`, `echo`, `help`
- **Inspection & TUI**: `explore` (interactive TUI pager for navigating nested aggregates/tables, reusing `edva-ware/term`)
- **Codecs & Text**: `lines`, `<ccl` / `>ccl`, `<json` / `>json`, `<csv` / `>csv`, `<gzip` / `>gzip`, `<base64` / `>base64`, `rx:<pattern>`, `str::*` (reusing Edva's `std/str` naming)
- **URI-Scheme Context Handlers**: `https://` / `http://`, `file://`, `clip://`, `mem://` (extensible to `sqlite://`, `git://`, `ssh://`, `tcp://`, …)

### Previously Deferred Features (Implemented in 0.3.0)
- Background job control (`job spawn`, `job list`, `job kill`, `job wait`, `Ctrl-Z`, `fg`, `bg`) and signal traps (`trap SIG*|EXIT`).
- Process substitution (`diff <(sort a) <(sort b)` and `tee >(cmd)`).

---

## 10. Modules, Config, Overlays, Hooks & Completions

- **Modules**: isolated `use ./utils.shva $= m` record imports (hiding `_`-prefixed private symbols) and selective `use ./utils.shva only sym...`, plus in-scope `source ./script.shva`.
- **Overlays**: reversible environment layers (`overlay use ./venv.shva` / `overlay list` / `overlay hide venv`) that stack env vars and functions on top of the current session and unload cleanly without restarting the shell.
- **Startup config**: `~/.config/shva/init.shva` and declarative `~/.config/shva/prompt.ccl`.
- **Prompt customization**: ordinary nullary function declarations composing `prompt dir|git|ctx|duration|status`—no `PS1` escape-code mini-language:
  ```shva
  prompt() => "{prompt dir} {prompt git} ❯ "
  rprompt() => "{prompt ctx} {prompt duration} {prompt status}"
  prompt_cont() => ".. "
  ```
- **Lifecycle hooks**: plain `shva` functions invoked automatically by the shell runtime:
  - `on_pwd(old, new) => ...` — fires on directory change (replaces `direnv` / auto-activating overlays).
  - `pre_prompt() => ...`, `pre_exec(cmd) => ...`, and `post_exec(cmd, status, duration_ms) => ...` — fire around prompt rendering and command execution.
- **Structured completions**: flag, subcommand, and dynamic-value completers for external commands (e.g. `git` branches, `edva` subcommands) declared as ordinary `shva` functions rather than ad-hoc completion scripts.

---

## 11. Terminal Control, Prompt & REPL

Reuses [edva-ware/term](file:///home/ike/Z/edva-ware/term) (`raw`, `input`, `key`, `style`, `grid`) for terminal I/O and TUI rendering:

- **TTY & Signal Handoff**:
  - The REPL runs in raw mode; before spawning any foreground external command (`hx`, `vim`, `less`, `fzf`, `sudo`), `shva` restores original `termios` and hands foreground process-group control (`tcsetpgrp`) to the child, reclaiming it on exit.
  - `SIGINT` cancels the current input buffer at the prompt (never exits `shva`) and forwards to the foreground child's process group; `SIGWINCH` reflows prompts/tables; `SIGTTOU`/`SIGTTIN` are ignored by the shell.
  - Non-TTY (`!isatty`) automatically disables ANSI styling and interactive table truncation.
- **Prompt Styling & Width**:
  - `prompt()`, `rprompt()`, and `prompt_cont()` return strings styled via `term::*` helpers.
  - The line editor strips ANSI CSI/OSC escape sequences and uses Unicode display width (`wcwidth`) for cursor placement—no Bash `\[...\]` wrapping required.
- **True Multiline Editing & Keybindings**:
  - Default **Emacs/Readline keybindings** (`Ctrl-A`/`E`, `Alt-B`/`F`, `Ctrl-W`/`U`/`K`/`Y`, `Ctrl-R`, `Ctrl-L`), with optional Vi mode later.
  - Auto-continues and auto-indents on `Enter` after `=>`, trailing `|`, or unclosed `(`, `{`, `"\n`, `'\n`. Up/Down navigates inside the multiline buffer before walking history; `Shift+Enter` / `Alt+Enter` inserts a newline.
- **Live Semantic Syntax Highlighting**:
  - Re-lexes/resolves the edit buffer on every keystroke (using `lexer`/`env` + `$PATH` cache) so zero-prefix dispatch is immediately visible by color:
    - Builtins & declared `shva` functions vs. external commands in `$PATH` vs. unknown/missing commands (red)
    - Local variables vs. `$ENV` variables
    - Existing bare paths (underlined), URI schemes (`https://...`), codecs/filters (`<json`, `>json`, `rx:...`)
    - Strings (`'word`, `"..."` with `{expr}` interpolation spans), numbers/units, flow operators (`|`, `!|`, `->`, `$>`, `$ var`), and unmatched brackets.
- **Modern Terminal Protocols**:
  - **Bracketed paste** (`\x1b[?2004h` / `l`): pasted multiline code inserts into the edit buffer instead of executing line-by-line.
  - **OSC 133** shell integration markers (prompt/command/output/exit-status) + **OSC 7** `cwd` reporting on `cd`.
- **Structured History**:
  - Persisted at `~/.local/share/shva/history.ccl` (Edva's native CCL format) with `{cmd, cwd, ts, exit_code}` entries so `history` returns a queryable `shva` table (`history | filter (.exit_code == 0) | rx:git`).

---

## 12. v1 Implementation Architecture (in Edva)

Proposed crate layout under `/home/ike/Z/edva-ware/shva/`:

```text
shva/
  edva.ccl          // package manifest (depends on local @term if reused)
  DESIGN.md         // this specification
  src/
    main.dva        // CLI entry (REPL, script runner, -c one-liner)
    lexer.dva       // mode-aware tokenizer (Command vs Expression, units, FD tokens)
    ast.dva         // AST for pipelines, redirects, commands, Edva exprs
    parser.dva      // Pratt expression parser + command/pipeline parser
    value.dva       // dynamic Value enum (primitives, units, Record, Table, Stream, Error)
    env.dva         // lexical local scopes + scoped OS env overlay
    eval.dva        // evaluator, pipeline streaming engine, choice/cycle execution
    proc.dva        // fork/exec/pipe/dup2 FD wiring, SIGINT forwarding, exit status
    builtin.dva     // core shell builtins (cd, ls, open, save, ps, json, csv, explore)
    fp.dva          // FP prelude combinators (filter, sort_by, group_by, take, zip, ...)
    render.dva      // Unicode table & value pretty-printer
    repl.dva        // raw-mode line editor (history, Ctrl-C/D, structured completions)
```

### Edva `std/` Prerequisites (Tracked in Plane `DVA`)
- **DVA-131**: `std/glob` — glob matching (`*`, `**`, `?`, `[a-z]`, dotfile rules) & `~` / `~user` expansion
- **DVA-132**: `std/os` — `setpgid`/`tcsetpgrp`, `sigaction`, arbitrary-FD `spawn_fds`, `access(X_OK)`, `environ` iteration
- **DVA-133**: `std/tls` — pure-Edva native TLS 1.3 client (zero OpenSSL linkage) backing `http` and `net`
- **DVA-134**: `std/unicode` — `display_width` / `wcwidth` for prompt cursor placement & table alignment
- **DVA-135**: `std/fs` — rich `stat`/`lstat` metadata (mode, mtime, uid/gid, type) & `readlink`
- **DVA-136**: `std/time` — ISO-8601/RFC-3339 parsing/formatting, timezone offsets & human-relative display

### Suggested Implementation Milestones
1. **Milestone 1 — Core Language & 3-Track Engine**: `lexer`, `parser`, `value`, `env`, `eval` with unit tests for zero-prefix Command/Expression dispatch, `$ENV` + typed `$PATH`, `->` left-to-right assignment, cell paths (`?.`) & spread (`..xs`), indented `|` / `[guard]` choices, unified `@` cycles, and `` `...` `` command embedding.
2. **Milestone 2 — OS Process & Track Wiring**: `proc` with `|`, `!|`, `+|`, `>`, `!>`, `+>`, `$ var`, `!$ var`, `+$ var`, `=|`, pipeline Track 3 status collection, direct external-to-external OS pipes, lazy `ByteStream`, and unified Ram error handling (`|_|`, indented `!|`, `--!`).
3. **Milestone 3 — Structured Builtins & FP Prelude**: `ls`, `open`, `save`, `cd`, `ps`, `lines`, `<json`/`>json`, `<csv`/`>csv`, `rx:`, `https://`, and `fp` prelude + Unicode `render`.
4. **Milestone 4 — Interactive REPL, Overlays, Hooks & TUI**: raw-mode line editor (`repl`), live semantic syntax highlighting, CCL history, structured completions, `explore` TUI pager, `#use` modules, overlays, lifecycle hooks (`on_pwd`, `pre_exec`, `pre_prompt`), and `~/.config/shva/init.shva` + `prompt`/`rprompt`/`prompt_cont`.

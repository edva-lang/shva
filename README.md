# `shva`

A structured, 3-track shell written in **Edva** (canonical `.shva` script symbol: shamrock `☘`, `U+2618`), designed to combine Edva's syntax and data-flow ergonomics with fast, modern interactive shell UX.

## Highlights

- **Zero-prefix dispatch**: no `$` on local variables and no `^` on external commands (`3 + 4 $= x`, `ls -la`, `host one.one.one.one`, `(bin) (flag)`). Environment variables use `$VAR`. Single `&` is an ordinary word character (so unquoted `?a=1&b=2` URLs work directly; background jobs use `job spawn`), and `&&`/`||` are expression-only boolean operators (conditional command chaining uses `cmd1 [] cmd2` / `cmd1 ![] cmd2`).
- **Regular 3-track flow algebra** (`<source><dest_or_sink>`):
  - **Track 1 (`|`)**: stdout / structured data streams (lazy `VStream` for external producers, ranges, and `@` pipelines).
  - **Track 2 (`!`)**: stderr / diagnostics.
  - **Track 1+2 (`+`)**: merged stdout + stderr.
  - **Track 3 (`$`)**: typed return values, exit statuses, and `VErr` errors with call-stack traces.
  - **`|` always composes stage data** (taking emitted data if present, otherwise an explicit expression value, while keeping pipeline status history separate on Track 3 via `$=`, `$|`, and structural guards).
- **Unified choice & error handling**:
  - Branching uses **`[]`** (truthy / command success), **`![]`** (falsy / failure), **`[guard]`** / **`![guard]`** (Track 3 value/list/range/history match), and **`[--!]`** (first unhandled stage `VErr`, with optional `e =>` / `{code, msg} =>` binder).
  - Only `<+>`, `<->`, `<-->` exist; raise errors with `error [code] "msg"`, propagate early with `--!`, unwrap with `|_|`, or schedule LIFO scope-exit / error-only cleanup with `--<` / `--<!`.
- **Syntactic data transforms & concise callables**:
  - Unified lazy/eager `@` comprehensions (`rows @ [cond]`, `ls -la | @ [cond] .field`, `{1, 2} @ _ * 2`, `@ x => body`, `@ {a, b} => body`) and imperative terminal `@!` side-effect loops—infix on expressions without `|`, or piped after commands/stages via `| @`.
  - Trailing `=>` blocks (`with-dir src => ...`, `with-env {APP_ENV: 'prod} => ...`, `trap SIGINT => ...`).
  - Column-name shorthand (`group sub`, `sort count --rev`), inline record shorthands (`{.name, .size}`, `{name:, size:}`), implicit callback lambdas (`any (.level == 'ERROR)`), and bare function callbacks (`retry 3 10ms probe`, `any is_even`, `fold 0 add`, `@ [is_even] dbl`).
  - Strict keyed-record & positional-list destructuring (`{a, b, ..rest}`, `{host: h, port}`) and lexical closures.
- **Builtins, codecs & URIs**:
  - Space-separated subcommands: `str trim/parse/split/join`, `rx <pat> [<repl>] [-F|-i|-c|-a]`, `path join`, `time now/bench/format`, `math *`, `rand int/uuid/choice`, `http get/post/serve`, `net connect/starttls`, `file open/read/write/seek`, `zip list/read/create`, `set union/inter/diff`, `hash sha256/hmac-sha256/rsa-sign-sha256`, `sqlite query/exec/tables`, `sys host/disks`, `job list`, `overlay list`, `help [cmd|group]`.
  - Operational builtins: `with-dir`, `with-env`, `memo [ttl]`, `retry [--backoff]`, `timeout <dur>`, `trap SIG*`, `glob` + recursive `**` globbing (`ls **`, `ls src/**/*.dva`), process substitution `<(...)` / `>(...)`.
  - Directional codecs (pipeline & postfix): `<json`/`>json`, `<csv`/`>csv`, `<ccl`/`>ccl`, `<toml`/`>toml`, `<yaml`/`>yaml`, `<form`/`>form`, `<ini`/`>ini`, `<env`/`>env`, `<mime`, `<url`/`>url`, `<bytes`/`>bytes` (`VBytes`), `<base64`/`>base64`, `<b64url`/`>b64url`, `<hex`/`>hex`, `<gzip`/`>gzip`, `<zlib`/`>zlib`, `<duration`/`>duration`, `<filesize`/`>filesize`, `<int`/`>int`, `<float`/`>float`.
  - URI schemes: `http://`, `https://` (Track 1 = body, Track 2 = empty/diagnostics, Track 3 = `{status, headers}`), `file://`, `mem://`, `env://`, `clip://`, and custom `<scheme>://(uri) => ...`.
- **Isolated modules & overlays**: `use <path>` (exports a module record `m.fn(...)`, hides `_`-prefixed privates), selective `use <path> only sym...`, and live `overlay` layers.
- **Interactive REPL & Starship-style native prompt**:
  - Raw-mode line editor with Emacs/Readline bindings, fish-style inline ghost autosuggestions from persistent CCL history (`~/.local/share/shva/history.ccl`), live semantic syntax highlighting, and `SIGWINCH` live resize.
  - Programmable `complete_<cmd>` hooks plus built-in `git`, path, variable, and `--flag` Tab completion.
  - Type-aware colored table rendering, caret parse-error diagnostics, interactive `explore` TUI, OSC 7/133, `Ctrl-C` loop/pipeline interruption, and full TTY job control (`Ctrl-Z`, `fg`, `bg`).

## Track Operator Matrix

| Source Track | → Track 1 (`\|`) | → Track 3 (`$`) | → Variable (`=` / rev) | → File (`>` / `>>`) |
| :--- | :--- | :--- | :--- | :--- |
| **1 (`\|`, stdout / data)** | `\|` *(auto-demotes T3→T1)* | `\|$` | `\|= var` / `var =\|` | `\|> path` (`\|>>`) |
| **2 (`!`, stderr / diagnostics)** | `!\|` | `!$` | `!= var` / `var =!` | `!> path` (`!>>`) |
| **1+2 (`+`, merged)** | `+\|` | `+$` | `+= var` / `var =+` | `+> path` (`+>>`) |
| **3 (`$`, value / status)** | `$\|` | `$` | `$= var` / `var =$` | `$> path` (`$>>`) |

- `< path` feeds a file into Track 1 stdin (`< -` = empty stdin); `|> -` / `!> -` discards a track.
- `(cmd)` promotes a command's Track 1 output into a Track 3 expression value.
- Postfix `!|` / `$|` projects Track 2 or Track 3 onto Track 1 at stage end (e.g. `https://example.com $|` for `{status, headers}`), and postfix `>>>` bundles `{out, err, ret}` on Track 3.

## Examples

### Structured log summary

```shva
file://app.log
   | lines
   | str parse "<ts> [<level>] [<sub>] <msg>"
   | @ [.level ['INFO, 'WARN, 'ERROR]]
   | group sub
   | @ entries, sub =>
      {subsystem: sub, count: ?entries, has_errors: entries | any (.level == 'ERROR)}
   | sort count --rev
```

### Scoped blocks, retry, and lazy streaming

```shva
probe(attempt) =>
   attempt < 3 [] --| error "not ready"
   "ok on attempt {attempt}"

with-dir src =>
   with-env {APP_ENV: 'prod} =>
      retry 3 10ms probe

is_even(x) => x % 2 == 0
dbl(x) => x * 2
1..1000000000 | @ [is_even] dbl | take 5
```

## Prompt Configuration (`~/.config/shva/prompt.ccl`)

```ccl
symbols = nerd          // nerd (default) | unicode | ascii
truncation_length = 3
cmd_duration_ms = 2000
git_timeout_ms = 250
transient = false
```

Right-prompt project context (`prompt ctx`) automatically detects `.shva` scripts in the current directory (`☘ shva` in `nerd`/`unicode` presets, `shva` in `ascii`) alongside `edva.ccl` (` edva`), Nix, Python, Rust, Node, and Go. Composable builtins (`prompt dir`, `prompt git`, `prompt ctx`, `prompt duration`, `prompt status`) are also available for custom `prompt()` / `rprompt()` functions in `~/.config/shva/config.shva`.

## Build & Test

```bash
# Build native binary
edva build

# Run interactive REPL or one-liner
./shva
./shva -c "ls | @ [.type == 'file] | sort size --rev"

# Run all test suites
edva test
```

## Installation & Packaging

Release archives contain `shva`, `shva.1`, `README.md`, and `LICENSE`. To install system-wide:

```bash
sudo install -m 0755 shva /usr/local/bin/shva
sudo install -m 0644 shva.1 /usr/local/share/man/man1/shva.1
```

To allow `shva` as a login shell via `chsh`, add its path to `/etc/shells`:

```bash
echo /usr/local/bin/shva | sudo tee -a /etc/shells
```

User configuration and history follow XDG paths (`~/.config/shva` and `~/.local/share/shva`).

See [MANUAL.md](MANUAL.md) for the complete user manual, and [DESIGN.md](DESIGN.md) / [PROMPT_DESIGN.md](PROMPT_DESIGN.md) for the internal specifications.

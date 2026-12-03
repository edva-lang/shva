# `shva`

A structured, Nushell-inspired shell written in **Edva**, designed to keep Edva's syntax and idioms while staying fast and ergonomic for interactive command-line use.

## Highlights

- **Zero-prefix dispatch**: no `$` on local variables and no `^` on external commands (`3 + 4 $= x`, `ls -la`, `host one.one.one.one`, `(bin) (flag)`).
- **Regular 3-track flow algebra** (`<source><dest_or_sink>`):
  - Tracks: **`|`** (Track 1: stdout/data), **`!`** (Track 2: stderr), **`+`** (Track 1+2: both), **`$`** (Track 3: value/status).
  - Sinks: **`=`** (variable), **`>`** / **`>>`** (file truncate/append).
  - Lambdas stay **`=>`**, not-equal is **`<>`**, append is **`++`**.
- **Syntactic data transforms** (no `where` / `select` commands): unified `@` cycles (`ls | @ [.type == 'file && .size > 1kb] {name = .name, sz = .size}`).
- **Space-separated subcommands**: `str trim`, `str parse "<ts> [<lvl>] <msg>"`, `rx captures`, `path join`, `hash sha256`, `overlay list`, `job list`, plus `mod::fn(...)` in expressions.
- **Directional codecs & URI schemes**: `<json`/`>json`, `<csv`/`>csv`, `<ccl`/`>ccl`, `<base64`/`>base64`, `<hex`/`>hex`, `<gzip`/`>gzip`, `rx:<pat>`, `http://`, `https://`, `file://`, `mem://`, `env://`, and custom `<scheme>://(uri) => ...`.
- **Interactive REPL & Starship-style native prompt**: raw-mode line editor with Emacs/Readline bindings, live semantic syntax highlighting, structured Tab completion, bracketed paste, OSC 7/133, persistent CCL history (`~/.local/share/shva/history.ccl`), foreground TTY job control (`setpgid`/`tcsetpgrp`), `#use` modules, overlays, and `~/.config/shva/prompt.ccl`.

## Track Operator Matrix

| Source Track | → Track 1 (`\|`) | → Track 3 (`$`) | → Variable (`=`) | → File (`>` / `>>`) |
| :--- | :--- | :--- | :--- | :--- |
| **1 (`\|`, stdout)** | `\|` | `\|$` | `\|= var` | `\|> path` / `> path` (`\|>>`/`>>`) |
| **2 (`!`, stderr)** | `!\|` | `!$` | `!= var` | `!> path` (`!>>`) |
| **1+2 (`+`, both)** | `+\|` | `+$` | `+= var` | `+> path` (`+>>`) |
| **3 (`$`, value)** | `$\|` | `$` | `$= var` | `$> path` (`$>>`) |

- On Track 3 (after an expression or bare local variable), `|` is Edva **ramification/choice** (`x > 0 | 'pos | 'neg`, `!path::exists(p) | --| ...`).
- On Track 1 (multi-stage pipelines), statuses collect into `{c1, c2, ...}` matchable with structural list guards (`[{0, 0}]`, `[{0, _}]`, `[{0, 1}, {0, 2}]`).

## Example

```shva
// Parse structured log lines and summarize by subsystem
open app.log
   | lines
   | str parse "<ts> [<level>] [<sub>] <msg>"
   | @ [.level ['INFO, 'WARN, 'ERROR]]
   | group-by (.sub) |= by_sub

by_sub @ entries, sub =>
   entries $| any (e => e.level == 'ERROR) |= has_e
   {subsystem = sub, count = ?entries, has_errors = has_e}
|= summary

summary $| sort-by (.count) --rev
```

## Prompt Configuration (`~/.config/shva/prompt.ccl`)

```ccl
symbols = nerd          // nerd (default) | unicode | ascii
truncation_length = 3
cmd_duration_ms = 2000
git_timeout_ms = 250
transient = false
```

Composable builtins (`prompt dir`, `prompt git`, `prompt ctx`, `prompt duration`, `prompt status`) are also available for custom `prompt()` / `rprompt()` functions in `~/.config/shva/init.shva`.

## Build & Test

```bash
# Build native binary
edva build src/main.dva -o shva

# Run interactive REPL or one-liner
./shva
./shva -c "ls | @ [.type == 'file] | sort-by (.size) --rev"

# Run all 8 test suites
for t in tests/test_*.dva; do edva run "$t"; done
```

See [DESIGN.md](DESIGN.md) and [PROMPT_DESIGN.md](PROMPT_DESIGN.md) for the full specifications.

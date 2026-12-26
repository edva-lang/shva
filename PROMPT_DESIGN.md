# `shva` Starship-Style Prompt Design (`PROMPT_DESIGN.md`)

> Design specification for `shva`'s native, Starship-inspired prompt engine (`src/prompt.dva`), declarative CCL configuration (`~/.config/shva/prompt.ccl`), and composable `prompt <subcmd>` builtins.

---

## 1. Goals & Principles

1. **Native & Fast**: Implemented directly in Edva (`src/prompt.dva`) with zero subprocesses for directory, duration, exit status, and project context, and a strict timeout-capped probe for Git status.
2. **Zero-Config Polish**: Works out of the box with a clean single-line + `rprompt` layout and Nerd Font glyphs, while degrading cleanly via `'unicode` or `'ascii` presets.
3. **Two-Tier Customization**:
   - **Declarative**: `~/.config/shva/prompt.ccl` for common toggles, thresholds, and presets.
   - **Programmable**: Built-in `prompt <subcmd>` commands (`prompt dir`, `prompt git`, `prompt ctx`, `prompt duration`, `prompt status`) callable from user-defined `prompt()` / `rprompt()` / `prompt_cont()` in `~/.config/shva/init.shva`.
4. **Accurate Terminal Geometry**: All ANSI-colored prompt segments are measured via `unicode::visible_width` so cursor placement and `rprompt` auto-hiding remain exact across wide glyphs and Nerd Font icons.

---

## 2. Default Layout & Visual Structure

`shva` uses a **single-line prompt + right-aligned `rprompt`** by default (no built-in `two_line` toggle; users wanting a multi-line prompt can override `prompt()` in `init.shva`).

```text
<dir> <git> ❯ <user input>                          <ctx> <duration> <status>
```

- **Left prompt (`prompt::render_left`)**:
  1. Directory segment (`dir`)
  2. Git segment (`git`, omitted outside repositories)
  3. Prompt character (`❯` — green on last exit `0`, red on non-zero)
- **Right prompt (`prompt::render_right`)**:
  1. Project / environment context (`ctx`, omitted when no project/env detected)
  2. Command duration (`duration`, omitted when `< cmd_duration_ms`)
  3. Exit status badge (`status`, omitted when `0`)
- **`rprompt` collision behavior**: `rprompt` is only rendered on the first line of a command and automatically hides whenever `visible_width(prompt) + visible_width(buf) + visible_width(rprompt) + 2 > term_cols`.

### Transient Prompt (Optional)

- **Default**: `transient = false` (full prompt and `rprompt` remain in scrollback).
- **When `transient = true`** in `prompt.ccl`: immediately on `Enter` (before executing the command), `repl.dva` redraws the submitted line as `<char> <highlighted_cmd>` (clearing `rprompt` and collapsing left context to just the colored prompt character) and then writes `\r\n`.

---

## 3. Symbol Presets

Configured via `symbols = nerd | unicode | ascii` in `prompt.ccl` (**default: `nerd`**):

| Slot | `nerd` (default) | `unicode` | `ascii` |
| :--- | :--- | :--- | :--- |
| Prompt char | `❯` | `❯` | `>` |
| Read-only dir | `󰌾` | `🔒` | `[ro]` |
| Git branch | `` | `⎇` | `git:` |
| Git ahead / behind | `⇡` / `⇣` | `⇡` / `⇣` | `^` / `v` |
| Git staged / dirty / untracked | `+` / `!` / `?` | `+` / `!` / `?` | `+` / `!` / `?` |
| Duration | `󱎫` | `⏱` | `took` |
| Error status | `✘` | `✗` | `!` |
| Edva (`edva.ccl`) | `` (`U+F1B0`) | `◈` | `edva` |
| `shva` (`*.shva`) | `☘` (`U+2618`) | `☘` (`U+2618`) | `shva` |
| Nix (`$IN_NIX_SHELL` / `flake.nix`) | `` | `❄` | `nix` |
| Python (`$VIRTUAL_ENV` / `pyproject.toml`) | `` | `🐍` | `py` |
| Rust (`Cargo.toml`) | `` | `⚙` | `rs` |
| Node (`package.json`) | `` | `⬢` | `js` |
| Go (`go.mod`) | `` | `◆` | `go` |

---

## 4. Built-in Prompt Modules (v1)

### 4.1 Directory (`prompt::dir`)
- Substitutes `$HOME` prefix with `~`.
- **Git-repo root awareness**: walks upward for `.git`; when inside a repository, displays `<repo_root>/<subpath>` with the repo root highlighted and truncates only within the repo or above `truncation_length`.
- **Smart truncation**: keeps the last `truncation_length` (default `3`) path segments, prefixing truncated paths with `…/` (or `.../` in `ascii` mode).
- **Read-only indicator**: appends the read-only lock badge if the current directory is not writable (`libc::access(cwd, W_OK) != 0`).

### 4.2 Git (`prompt::git`)
- **Hybrid strategy with timeout**:
  1. Walk upward from `cwd` to locate `.git` (handling both `.git/` directories and `.git` worktree pointer files `gitdir: ...`). If not in a repo, return empty immediately (0 subprocesses).
  2. Read `.git/HEAD` natively in Edva to extract the branch name (`ref: refs/heads/<branch>`) or short 7-char detached SHA.
  3. Run `git status --porcelain=v2 --branch --no-optional-locks` via `os::spawn_piped_opts` + `os::communicate_child_timeout(..., git_timeout_ms)` (default `250ms`):
     - Parse `# branch.head <name>`
     - Parse `# branch.ab +<ahead> -<behind>`
     - Count staged (`1`/`2` with X != `.`), modified (`1`/`2` with Y != `.`), unmerged (`u`), and untracked (`?`).
  4. On timeout or error, gracefully fall back to the natively-read branch/SHA with no status indicators so huge monorepos never stall the prompt.

### 4.3 Command Duration & Exit Status (`prompt::duration`, `prompt::status`)
- `repl.dva` captures monotonic timestamps (`time::now_ms` / `clock_gettime`) around `eval::eval_source` and stores `last_exit: Int` and `last_duration_ms: Int` on `eval::State`.
- **`prompt::duration`**: empty when `last_duration_ms < cmd_duration_ms` (default `2000`); otherwise renders human-readable duration (`3s`, `1m12s`, `2h05m`).
- **`prompt::status`**: empty when `last_exit == 0`; otherwise renders `<err_icon> <last_exit>` in red.
- Prompt character color flips automatically: green (`\e[1;32m`) when `last_exit == 0`, red (`\e[1;31m`) otherwise.

### 4.4 Project / Environment Context (`prompt::ctx`)
- Checks the current directory (and active env vars) in constant time with `fs::exists` / `os::env`:
  - `edva.ccl` → Edva badge
  - `*.shva` → `shva` badge (`☘ shva` in `nerd`/`unicode`, `shva` in `ascii`)
  - `$IN_NIX_SHELL` or `flake.nix` → Nix badge
  - `$VIRTUAL_ENV` (with env basename) or `pyproject.toml` → Python badge
  - `Cargo.toml` → Rust badge
  - `package.json` → Node badge
  - `go.mod` → Go badge
- Renders all matched badges space-separated in `rprompt`.

---

## 5. Configuration Schema (`~/.config/shva/prompt.ccl`)

Loaded once at interactive startup from `$XDG_CONFIG_HOME/shva/prompt.ccl` (falling back to `~/.config/shva/prompt.ccl`) using `std/ccl`. Missing file or omitted keys use defaults.

```ccl
// ~/.config/shva/prompt.ccl
symbols = nerd
truncation_length = 3
cmd_duration_ms = 2000
git_timeout_ms = 250
transient = false

dir =
   disabled = false

git =
   disabled = false

ctx =
   disabled = false

duration =
   disabled = false

status =
   disabled = false
```

---

## 6. Composable `prompt` Builtins

Exposed in `src/eval.dva` so users can build custom `prompt()` / `rprompt()` functions in `~/.config/shva/init.shva` while keeping native performance:

| Builtin | Returns |
| :--- | :--- |
| `prompt dir` | Rendered directory segment (`String`) |
| `prompt git` | Rendered git segment (`String`, empty outside repo) |
| `prompt ctx` | Rendered project/env context (`String`, empty if none) |
| `prompt duration` | Rendered command duration (`String`, empty if below threshold) |
| `prompt status` | Rendered error status badge (`String`, empty if exit `0`) |

Example in `~/.config/shva/init.shva`:

```shva
prompt() => "{prompt dir} {prompt git} ❯ "
rprompt() => "{prompt ctx} {prompt duration} {prompt status}"
```

---

## 7. File & State Changes (Implementation Roadmap)

1. **`src/prompt.dva`** (new):
   - `PromptCfg` record + `load_config(fp) => PromptCfg` via `std/ccl`.
   - Symbol table selector (`nerd` / `unicode` / `ascii`).
   - `seg_dir`, `seg_git` (native `.git/HEAD` + 250ms porcelain v2 parser), `seg_ctx`, `seg_duration`, `seg_status`.
   - `render_left(st, cfg)`, `render_right(st, cfg)`, `render_transient(st, cfg)`.
2. **`src/eval.dva`**:
   - Add `last_exit: Int`, `last_duration_ms: Int` (boxed in `flags` or dedicated `Int{}` slots so mutations persist across value-passed `State`) and `prompt_cfg: prompt::PromptCfg` to `State`.
   - Register `prompt dir`, `prompt git`, `prompt ctx`, `prompt duration`, `prompt status` in `try_eval_builtin` and `is_builtin`.
3. **`src/repl.dva`**:
   - Load `prompt.ccl` at startup.
   - Measure command wall-clock duration around `eval::eval_source` and update `last_exit` / `last_duration_ms`.
   - Wire default `get_prompt` / `get_rprompt` to `prompt::render_left` / `prompt::render_right` when user `prompt()` / `rprompt()` are not defined.
   - Implement optional transient prompt redraw on `Enter` when `cfg.transient` is true.
4. **`tests/test_prompt.dva`** (new):
   - Unit tests for directory truncation, repo-root detection, `.git/HEAD` + porcelain v2 parsing, duration formatting, context detection, all 3 symbol presets, `prompt.ccl` parsing, `prompt::*` builtins, and `unicode::visible_width` alignment.
   - PTY smoke test verifying default left + right prompt rendering and `transient = true` collapse.

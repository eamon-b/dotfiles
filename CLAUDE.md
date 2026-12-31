# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Purpose

This is a personal dotfiles repository for Fedora/Linux development environments. It manages configuration files for bash, vim, git, and Claude Code settings via a single install script.

## Installation

### New Fedora machine (Cinnamon spin)

```bash
sudo dnf install -y git gh && gh auth login
gh repo clone eamon-b/dotfiles ~/projects/dotfiles
~/projects/dotfiles/fedora/bootstrap.sh
```

`fedora/bootstrap.sh` does the whole machine: `dnf upgrade`, RPM Fusion + codecs + HW video decode driver, VS Code / Chrome / Tailscale / Claude Desktop repos, the `DNF_PACKAGES` and `FLATPAKS` lists, fwupd firmware, rustup, nvm + Node LTS (+ `NPM_GLOBALS`), uv (+ `UV_TOOLS`), eza (prebuilt; not packaged in Fedora 43), Claude Code (native installer), then `install.sh`, VS Code extensions (`vscode/extensions.txt`), Claude plugins (those set to `true` in `enabledPlugins`), Cinnamon settings (`cinnamon/cinnamon.dconf`, loaded once, not by `install.sh`), kitty/variety autostart, and the syncthing / `rclone-gdrive` user services (dunst is D-Bus activated, so it only runs where the desktop has no notification daemon of its own, i.e. not under Cinnamon). `--hostname NAME` sets the hostname; `--server` (always-on machines such as the mini PC) turns on Tailscale SSH (`tailscale set --ssh` if already logged in, otherwise the printed `tailscale up --ssh` step; OpenSSH `sshd` stays off) and masks the sleep/suspend/hibernate targets. Idempotent; it prints the remaining manual steps (secrets and logins: `~/.gitconfig.local`, `tailscale up`, `claude` login, `rclone.conf`, Syncthing pairing).

Secrets never go in this repo (it is public): `rclone.conf`, `~/.gitconfig.local`, SSH keys.

`gdrive/rclone-gdrive.service` mounts the whole Drive on demand at `~/GoogleDrive` (VFS cache capped at 5G). The big machine instead uses an hourly `rclone bisync` timer of selected folders to `/mnt/data/GoogleDrive`, which is not in this repo.

`.bashrc` is shared across machines: anything tied to the data disk is guarded by `[[ -d /mnt/data ]]`; put other machine-specific bits in `~/.bashrc.local`.

To refresh after changing things on a machine: `code --list-extensions > vscode/extensions.txt`, and re-export Cinnamon settings with `dconf dump /org/cinnamon/` (drop `desktop/background`, `desktop/a11y/applications`, `command-history`, `cursor-theme`).

### New Mac (work laptop)

```bash
xcode-select --install
mkdir -p ~/projects && git clone https://github.com/eamon-b/dotfiles.git ~/projects/dotfiles
~/projects/dotfiles/macos/bootstrap.sh
```

`macos/bootstrap.sh` is the macOS counterpart of the Fedora script: Homebrew (+ Command Line Tools), `macos/Brewfile`, Homebrew bash 5 as login shell, rustup / nvm / uv / Claude Code, `install.sh`, VS Code extensions, Claude plugins, and `defaults write` tweaks. It must run under the stock `/bin/bash` 3.2, so no bash-4 syntax in it. Personal-machine items (Signal, calibre, syncthing, rclone, tailscale) are deliberately left out. `macos/README.md` is the Linux → macOS guide.

Cross-platform rules: `install.sh` branches on `uname -s`. On Darwin it puts VS Code settings under `~/Library/Application Support/Code/User/`, installs `macos/bash_profile` as `~/.bash_profile`, installs the Claude settings as `~/.claude/settings.dotfiles.json` (never touching `~/.claude/settings.json`, which the work setup owns), sets `credential.helper osxkeychain`, appends `macos/kitty.conf` to the installed kitty.conf, and runs the hooks server as the launchd agent `macos/com.dotfiles.claude-hooks.plist` (with `__HOME__` substituted) instead of systemd. It skips terminator and dunst. `install.sh` re-execs itself under Homebrew bash if started by bash 3.2. In `.bashrc`, guard Mac-only code with `((IS_MAC))` and use the `clip` / `open_url` helpers instead of `xclip` / `xdg-open`. Scripts use `#!/usr/bin/env bash` so macOS picks up bash 5 from PATH.

Two GitHub accounts (work + personal) are split by folder: `includeIf "gitdir:"` in `~/.gitconfig.local` sets `user.*` and `core.sshCommand` per folder (`~/work/` vs `~/projects/`; this also applies during `git clone`), and the `.bashrc` `gh` wrapper picks the gh account from `$PWD` when `GH_WORK_USER` / `GH_PERSONAL_USER` are set in `~/.bashrc.local`. The wrapper does nothing unless those are set. Details are in `macos/README.md` §13.

### Local machine

```bash
./install.sh
```

This copies configurations to their target locations, sets up the hooks server virtualenv, and enables the systemd service. After installation, run `source ~/.bashrc` or restart your shell.

Only files whose content differs are replaced, and each replaced file is first moved to `~/.dotfiles_backup/<timestamp>/<path relative to $HOME>` (newest 10 runs kept), so same-named files such as VS Code's and Claude's `settings.json` can't overwrite each other's backup. Directories (`claude/hooks`, `claude/skills`) are installed file by file the same way, leaving other files in the destination alone.

`./install.sh --diff` changes nothing: it prints a unified diff for every file that an install would change (Claude settings are compared with keys sorted) and exits 1 if anything differs. Run it before installing on a machine where things may have been changed locally (VS Code settings UI, `/config` in Claude Code), and copy anything worth keeping into the repo first.

Two things are merged rather than overwritten so machine-local plugin state survives a reinstall:

- `~/.claude/settings.json` — the repo file is authoritative, but `enabledPlugins` and `extraKnownMarketplaces` are unioned with whatever is already registered locally (plugins installed via `/plugin` or `claude plugin install`).
- `~/.claude/skills/` — the repo's skills are copied in; skills from marketplaces or `npx skills` are left alone. A manifest (`~/.claude/skills/.dotfiles-managed`) records which directories the repo installed, and only those are removed when a skill is deleted from the repo.

### Remote dev box (the mini PC)

The mini PC (`minipc`, Fedora, `fedora/bootstrap.sh --server`) is where Claude Code does most of the work, driven from the laptops over Tailscale SSH or from the Claude app via `/remote-control`. `--server` sets up the machine side: Tailscale SSH (OpenSSH stays off), suspend/hibernate masked, `loginctl enable-linger` (user services such as the hooks server run with nobody logged in), `tailscale0` in the firewalld `trusted` zone (dev servers reachable as `http://minipc:<port>` if they bind `0.0.0.0`), `tailscale set --auto-update`, and `dnf5-automatic` applying security updates only, never rebooting.

- Sessions live in tmux (`.tmux.conf`): the `.bashrc` function `devbox [name]` runs `ssh -t minipc tmux -u new -A -s <name>`, one session per project, started in `~/projects/<name>` when that exists (`devbox ls` lists them; host overridable with `DEVBOX` in `~/.bashrc.local`). The `-u` matters: commands run over Tailscale SSH get no `LANG`, and a non-UTF-8 tmux client draws Claude Code's UI characters as `_`. `devbox-dash` forwards the box's hooks dashboard to `http://localhost:16271/dashboard` (16271 because the laptop runs its own server on 6271).
- `notify.sh` sends its kitty OSC 99 notification down the SSH connection when `SSH_CONNECTION` is set (and plays no sound on the box), wrapped for tmux passthrough when `TMUX` is set; `.tmux.conf` has `allow-passthrough on`.
- Household members use the box from the Claude desktop app's SSH environments (host `NAME@minipc`, no key: Tailscale SSH needs none; the app installs its own Claude Code under `~/.claude/remote/`). `minipc/add-household-user.sh NAME` creates the account (private home, not in wheel, password required, `~/projects`). Each person also needs their GitHub login on the tailnet and an `accept` rule in the Tailscale policy's `ssh` section mapping them to their own Linux user on `tag:devbox`, plus their own Pro/Max plan. Don't run `install.sh` for them (second hooks server on port 6271).
- The GNOME keyring is locked over SSH, so on the box gh uses `--insecure-storage` and GitHub HTTPS URLs are rewritten to SSH via `url.insteadOf` in `~/.gitconfig.local` (bootstrap prints both as manual steps).

### Claude Code cloud sandbox (mobile-app workflow)

For the cloud environment behind `claude.ai/code` / the Claude mobile app, use `setup-sandbox.sh` instead. Paste this into the environment's **Setup script** field:

```bash
curl -sf https://raw.githubusercontent.com/eamon-b/dotfiles/main/setup-sandbox.sh | bash
```

The sandbox variant skips systemd, the HTTP hooks server, terminator/kitty, and `.bashrc` (none of which are useful in a cloud container) and generates its `~/.claude/settings.json` from `claude/settings.json` with jq — same permissions, model and plugins, minus the `localhost:6271` HTTP hooks, `notify.sh`, and `defaultMode` (there is no second settings file to keep in sync). It installs the Claude skills, the `format-on-edit`, `security-check`, `review-on-stop` and `compact-reminder` hooks, `format-config.json`, gitconfig, and editorconfig.

**Adding files to the sandbox install:** if a file in `install.sh` should also be present in the cloud sandbox, add it to `setup-sandbox.sh` too. Things to deliberately skip: anything depending on systemd, the local hooks server, desktop notifications, or terminal emulators.

## Repository Structure

- **Root dotfiles** (`.bashrc`, `.vimrc`, `.gitconfig`, etc.) - Source files copied to `$HOME`
- **`claude/`** - Claude Code configuration (copied to `~/.claude/`)
  - `settings.json` - Permissions (auto mode), model, HTTP hooks, shell hooks, plugins, `plansDirectory`
  - `format-config.json` - Formatter defaults for format-on-edit (copied to `~/.claude/`)
  - `hooks/` - Shell hooks (format-on-edit, security-check, notify, review-on-stop, compact-reminder) and `security-rules.json`
  - `hooks/server/` - HTTP hooks server (FastAPI + SQLite). Dependencies: edit `requirements.in`, then regenerate the pinned `requirements.txt` with `uv pip compile --universal --python-version 3.10 requirements.in -o requirements.txt`
  - `skills/` - Custom slash commands
- **`terminator_config`** - Copied to `~/.config/terminator/config`
- **`.tmux.conf`** - Copied to `~/.tmux.conf`; set up for long-running Claude sessions on the dev box (passthrough for notifications, extended keys, mouse, 100k scrollback)
- **`fedora/bootstrap.sh`** - Fresh-install setup (packages, repos, toolchains, services); runs `install.sh`
- **`lib/bootstrap-common.sh`** - Steps shared by both bootstraps (`step`/`try`/`warn`, rustup, nvm, uv, Claude Code, VS Code extensions, Claude plugins). Sourced by `macos/bootstrap.sh` under bash 3.2, so no bash-4 syntax
- **`tests/`** - pytest: `security-rules.json` cases (must block / must allow) and a hooks-server smoke test. Run with `uv run --no-project --with pytest --with httpx --with-requirements claude/hooks/server/requirements.txt pytest -q tests/`
- **`.github/workflows/ci.yml`** - shellcheck, `bash -n`, JSON validity, pytest, `install.sh` + `setup-sandbox.sh` into an empty `HOME` in a Fedora container, and the Darwin branch of `install.sh` plus a bash-3.2 check of the Mac bootstrap on a macOS runner
- **`minipc/`** - `add-household-user.sh` (accounts for household members on the dev box)
- **`macos/`** - `bootstrap.sh` + `Brewfile` (fresh Mac), `bash_profile`, `kitty.conf` overrides, launchd plist for the hooks server, `README.md` (Linux → macOS guide)
- **`vscode/`** - `settings.json` (copied by `install.sh`) and `extensions.txt` (installed by bootstrap)
- **`dunst/dunstrc`** - Copied to `~/.config/dunst/dunstrc`
- **`variety/`** - Wallpapers (Linux only). `NasaAPODFeedDownloader.py` is the Variety image source `apodfeed`: NASA APOD from the science.nasa.gov RSS feed plus random archive days since 2019, skipping (by probing the first 256 KB) pictures below Variety's minimum size or narrower than 1.2:1 (variety's built-in `apod` source broke when APOD left apod.nasa.gov). Copied to `~/.config/variety/plugins/`. `configure.sh` builds the wanted `variety.conf` from the machine's own (apodfeed on, built-in apod and `/usr/share/backgrounds` off, `min_size` 90% of the screen, landscape only); `install.sh` installs it like any other dotfile, so `--diff` shows it
- **`cinnamon/cinnamon.dconf`** - `dconf load /org/cinnamon/` snapshot (bootstrap only)
- **`gdrive/rclone-gdrive.service`** - On-demand Google Drive mount (user unit, bootstrap only)

## Adding New Dotfiles

1. Add the file to the repository root (or appropriate subdirectory)
2. Add an entry to either `FILES` or `DIRS` associative array in `install.sh`
3. Run `./install.sh` to deploy

## Claude Code Hooks

### Shell Hooks

- **format-on-edit.sh** - Auto-formats Python (ruff), JS/TS/JSON (prettier), and Rust (rustfmt) after Edit/Write operations. Reads the path from `tool_input.file_path` in the hook payload and config from `~/.claude/format-config.json` (shipped from `claude/format-config.json`; if it is missing, built-in defaults apply rather than skipping). A project's own prettier config (`.prettierrc*`, `prettier` in package.json, …) wins over those defaults (`--config-precedence prefer-file`), and prettier runs from the file's git root so the repo's `.prettierignore` applies. Logs to `~/.claude/debug/format-hook.log`.
- **security-check.py** - PreToolUse command hook (Bash/Read/Write/Edit) that blocks calls matching `hooks/security-rules.json` with exit 2. It exists because HTTP hook connection failures are non-blocking: with only the server enforcing the rules, they silently vanished whenever it was down, and never applied in the sandbox. Fails open on a bad payload or rules file.
- **notify.sh** - Desktop notifications on permission prompts, auto-mode denials (`PermissionDenied`), and task completion (Kitty OSC 99 with click-to-focus, `notify-send` fallback). Over SSH it always sends OSC 99 so the notification shows on the laptop's kitty, wrapped for tmux passthrough inside tmux.
- **review-on-stop.sh** - When `CLAUDE_REVIEW_ON_STOP=1`, blocks the first Stop of a turn that leaves uncommitted changes and asks Claude to run the bundled `/code-review` on them. Honors `stop_hook_active` so it never blocks twice. Runs synchronously (a blocking decision can't come from an async hook).
- **compact-reminder.sh** - Re-injects critical context after context window compression. Wired as a `SessionStart` hook with matcher `compact`, because only SessionStart / UserPromptSubmit stdout reaches the model (PostCompact stdout only goes to the debug log). Reads project-specific reminders from `.claude/post-compact-reminders.md` if present.

Hook payload facts that bit us before (see the hooks reference at code.claude.com/docs/en/hooks): file paths are under `tool_input`, the tool result is `tool_response` (failures use `error`), `SubagentStop` gives the main transcript as `transcript_path` and the subagent's own as `agent_transcript_path`, and `timeout` is in seconds.

### HTTP Hooks Server

A local FastAPI server at `http://localhost:6271` that receives all hook events via HTTP POST. Tracked data is stored in SQLite at `~/.claude/hooks-server.db`.

**Tracked events:** PreToolUse, PostToolUse, PostToolUseFailure, PermissionRequest, UserPromptSubmit, Stop, SubagentStop, TaskCompleted.

**Features:**
- Session tracking with cost estimation (Anthropic published pricing — see `MODEL_PRICING` in `app.py`). A session's cost is the main transcript plus every subagent transcript under `<project>/<session_id>/subagents/`, recomputed from scratch on Stop / SubagentStop / TaskCompleted.
- Cache writes are priced by TTL from `usage.cache_creation` (1h = 2x input, 5m = 1.25x); transcripts without the breakdown are priced at 5m.
- Per-category cost breakdown (input / output / cache-write / cache-read), shown on the dashboard and in the session drill-down
- Full tool call audit log
- Permission request history
- PreToolUse security rules (`hooks/security-rules.json`, shared with `security-check.py`) that block dangerous commands and log them to the blocked-actions table
- Web dashboard at `http://localhost:6271/dashboard`

**Management:**
```bash
claude-hooks start|stop|restart|status|logs|dashboard
```

**Maintenance:** after changing prices in `MODEL_PRICING`, recompute historical rows with the backfill (re-reads transcripts, falls back to stored token totals, and rebuilds `daily_stats`):
```bash
~/.claude/hooks/server/.venv/bin/python ~/.claude/hooks/server/backfill_costs.py [--dry-run]
```

When changing `security-rules.json`, add the command or path to `tests/test_security_rules.py` (blocked and allowed lists) and run the tests: the hook fails open, so a broken pattern otherwise just stops matching.

## Permissions

The settings use an aggressive allow/deny model:
- **Allow:** All file tools, git, gh, cargo, npm/npx/node, python/uv/ruff/pytest, vercel, podman, make, and common Unix utilities
- **Deny:** Destructive operations (rm -rf /, force push, hard reset), sensitive files (.env, credentials, SSH keys)
- **Second layer:** `security-check.py` (and the HTTP server, for logging) checks `hooks/security-rules.json` regex patterns for more sophisticated blocking

## Skills (Slash Commands)

All of these are currently turned off by `skillOverrides` in `claude/settings.json` (they went unused); remove a skill's entry there to turn it back on.

| Command | Description |
|---------|-------------|
| `/create-plan` | Write a plan to `.claude/plans/<topic>.md` (status: draft) |
| `/review-plan` | Critique the plan in place, append Review Notes (status: reviewed) |
| `/implement-plan` | Execute the plan, ticking steps off and logging deviations in the file (status: implemented) |
| `/review-implementation` | Verify the result against the plan, append Implementation Review (status: verified / needs-changes) |
| `/fix-from-log` | Fix bugs from error output |
| `/handoff` | Create handoff document for next session |
| `/commit-push-pr` | Stage, commit, push, and create PR |
| `/test-and-fix` | Run tests, fix failures, iterate until green |
| `/ship-it` | End-to-end small change: implement → verify → commit → PR (phone-friendly) |
| `/sitrep` | Mobile-readable status report: branch, uncommitted, your PRs, CI, review-requested |
| `/address-comments` | Pull PR review comments, address each, push (phone-friendly) |
| `/deploy-preview` | Check Vercel preview deployment status |

`ship-it`, `address-comments` and the plan skills set `disable-model-invocation: true`, so they only run when typed as a slash command; `commit-push-pr` is deliberately model-invocable and pre-approves only the git/gh commands it runs via `allowed-tools`. `sitrep`, `address-comments` and `commit-push-pr` gather their git/gh data with `` !`cmd` `` injection before Claude sees the skill (each command ends in `|| true`, because a failing injected command aborts the whole skill). `review-plan` and `review-implementation` use `context: fork` + `background: false`, so the reviewer starts without the conversation that wrote the plan or code. Adversarial review, usage stats, and worktrees are covered by the bundled `/code-review`, `/security-review`, `/usage` (aliases `/stats`, `/cost`), and `claude --worktree` / `/batch`, so there are no custom skills for them.

### Plan workflow

Plans are living documents in the project's `.claude/plans/` directory. `plansDirectory` in settings points native plan mode (`/plan`) at the same place, so every plan is visible in the working tree, editable by hand between steps, and kept after implementation as a record of intent → review → implementation log → verification. Each plan skill resolves the most recently modified file in `.claude/plans/` when no path is given. The directory is ignored via `.gitignore_global`, so plans stay local to the machine.

## Bash Customizations

The `.bashrc` includes:

- Persistent command logging to `~/.command_history.log` (searchable via `hgrep <pattern>`)
- Git branch with dirty indicator in prompt
- Terminal title shows running command (for notification click-to-focus)
- `claude` wrapper function that captures `CLAUDE_TTY` for proper terminal focus
- `claude-hooks` function for hooks server management
- Alias groups: git (`g`, `gs`, `ga`...), podman (`p`, `pps`...), python/uv (`uvr`, `uva`...), npm (`nr`, `ni`...)
- Utility functions: `mkcd`, `extract`, `ff`, `serve`, `backup`
- Modern CLI tool integration: fzf, bat, eza, ripgrep, zoxide (with fallbacks)
- `devbox` / `devbox-dash` for the remote dev box (see "Remote dev box")

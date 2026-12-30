# ~/.bashrc - Bash configuration file

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

# ==============================================================================
# Platform (Linux / macOS)
# ==============================================================================

IS_MAC=0
[[ "$OSTYPE" == darwin* ]] && IS_MAC=1

# Homebrew (Apple Silicon: /opt/homebrew, Intel: /usr/local). First, so brew's
# tools (bash, git, fzf, ...) win over the older ones macOS ships.
if ((IS_MAC)); then
    for _brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        [[ -x "$_brew" ]] && { eval "$("$_brew" shellenv)"; break; }
    done
    unset _brew
    export BASH_SILENCE_DEPRECATION_WARNING=1   # "default shell is now zsh" nag
    export HOMEBREW_NO_ANALYTICS=1
fi

# Cross-platform helpers
if ((IS_MAC)); then
    clip() { pbcopy; }
    open_url() { open "$@"; }
else
    clip() { xclip -selection clipboard; }
    open_url() { xdg-open "$@" 2>/dev/null; }
fi

# ==============================================================================
# History Configuration
# ==============================================================================

HISTSIZE=10000
HISTFILESIZE=20000
HISTCONTROL=ignoreboth:erasedups
HISTTIMEFORMAT="%Y-%m-%d %H:%M:%S  "
shopt -s histappend

# ==============================================================================
# Persistent Command Log (with datetime and directory)
# ==============================================================================

COMMAND_LOG="$HOME/.command_history.log"

# Log every command with timestamp and working directory
log_command() {
    local cmd
    cmd=$(HISTTIMEFORMAT= history 1 | sed 's/^ *[0-9]* *//')
    if [[ -n "$cmd" ]]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$(pwd)] $cmd" >> "$COMMAND_LOG"
    fi
}

PROMPT_COMMAND="log_command${PROMPT_COMMAND:+; $PROMPT_COMMAND}"

# Search through persistent history log
hgrep() {
    if [[ -z "$1" ]]; then
        echo "Usage: hgrep <pattern>"
        echo "Search through persistent command history log"
        return 1
    fi
    grep --color=auto -i "$@" "$COMMAND_LOG"
}

# ==============================================================================
# PS1 Prompt (full path with colors)
# ==============================================================================

# Colors
RED='\[\033[0;31m\]'
GREEN='\[\033[0;32m\]'
YELLOW='\[\033[0;33m\]'
BLUE='\[\033[0;34m\]'
PURPLE='\[\033[0;35m\]'
CYAN='\[\033[0;36m\]'
WHITE='\[\033[0;37m\]'
BOLD='\[\033[1m\]'
RESET='\[\033[0m\]'

# Git branch in prompt (if in a git repo) with dirty state indicator
git_prompt() {
    local branch
    branch=$(git branch 2>/dev/null | grep '^*' | sed 's/* //')
    if [[ -n "$branch" ]]; then
        local dirty=""
        git diff --quiet 2>/dev/null || dirty="*"
        git diff --cached --quiet 2>/dev/null || dirty="${dirty}+"
        echo " ($branch$dirty)"
    fi
}

# Prompt: user@host:full/path (git-branch)$
PS1="${GREEN}\u${RESET}@${CYAN}\h${RESET}:${YELLOW}\w${RESET}${PURPLE}\$(git_prompt)${RESET}\$ "

# ==============================================================================
# Terminal Title (shows running command for notification click-to-focus)
# ==============================================================================

# Set terminal title
set_title() {
    printf '\033]0;%s\007' "$*"
}

# Show running command in terminal title (via DEBUG trap)
# This runs before each command executes
show_command_in_title() {
    # Skip if this is the PROMPT_COMMAND execution
    [[ "$BASH_COMMAND" == "$PROMPT_COMMAND" ]] && return
    # Skip internal commands
    [[ "$BASH_COMMAND" == "log_command"* ]] && return
    [[ "$BASH_COMMAND" == "set_title"* ]] && return
    # Set title to the running command
    set_title "$BASH_COMMAND"
}

# Reset title to directory when at prompt
reset_title_to_dir() {
    set_title "${PWD/#$HOME/~}"
}

# Reset title to directory in PROMPT_COMMAND (trap is set at end of file)
PROMPT_COMMAND="reset_title_to_dir; ${PROMPT_COMMAND}"

# ==============================================================================
# Shell Options
# ==============================================================================

shopt -s checkwinsize   # Update window size after each command
shopt -s cdspell        # Autocorrect minor cd typos
shopt -s dirspell       # Autocorrect directory spelling during completion
shopt -s globstar       # Enable ** for recursive globbing
shopt -s nocaseglob     # Case-insensitive globbing

# ==============================================================================
# General Aliases
# ==============================================================================

# Safety nets
alias cp='cp -i'
alias mv='mv -i'

# Navigation
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias ~='cd ~'

# Grep with color
alias grep='grep --color=auto'
alias fgrep='fgrep --color=auto'
alias egrep='egrep --color=auto'

# Disk usage
alias df='df -h'
alias du='du -h'
alias dud='du -d 1 -h'       # Disk usage for current directory children

# Misc
alias c='clear'
alias h='history'
alias j='jobs -l'
alias now='date +"%Y-%m-%d %H:%M:%S"'
alias path='echo -e ${PATH//:/\\n}'
alias mkdir='mkdir -pv'
alias wget='wget -c'         # Resume downloads by default

# ==============================================================================
# Git Aliases
# ==============================================================================

alias g='git'
alias gs='git status'
alias ga='git add'
alias gc='git commit'
alias gp='git push'
alias gpl='git pull'
alias gd='git diff'
alias gds='git diff --staged'
alias gl='git log --oneline --graph --decorate -20'
alias gla='git log --oneline --graph --decorate --all'
alias gco='git checkout'
alias gb='git branch'
alias gst='git stash'
alias gstp='git stash pop'

# ==============================================================================
# Podman Aliases
# ==============================================================================

alias docker='podman'
alias p='podman'
alias pps='podman ps'
alias ppsa='podman ps -a'
alias pimg='podman images'
alias prun='podman run -it --rm'
alias pexec='podman exec -it'
alias plogs='podman logs -f'
alias pstop='podman stop'
alias prm='podman rm'
alias prmi='podman rmi'
alias ppull='podman pull'
alias pbuild='podman build'
alias pprune='podman system prune -af'
alias pvolume='podman volume'
alias pnetwork='podman network'

# Podman compose (if using podman-compose)
alias pcompose='podman-compose'
alias pup='podman-compose up -d'
alias pdown='podman-compose down'
alias prestart='podman-compose restart'

# ==============================================================================
# Python Development (uv)
# ==============================================================================

export PYTHONDONTWRITEBYTECODE=1  # No .pyc files
export PYTHONUNBUFFERED=1         # Unbuffered output
# Keep big caches on the data disk on machines that have one
if [[ -d /mnt/data ]]; then
    export UV_CACHE_DIR="/mnt/data/.cache/uv"
    export UV_PYTHON_INSTALL_DIR="/mnt/data/.local/share/uv/python"
    export PIP_CACHE_DIR="/mnt/data/.cache/pip"
fi

alias py='python3'
alias pip='uv pip'
alias activate='source .venv/bin/activate'

# uv aliases
alias uvr='uv run'
alias uva='uv add'
alias uvad='uv add --dev'
alias uvs='uv sync'
alias uvl='uv lock'
alias uvi='uv init'

# Quick venv creation and activation
mkvenv() {
    uv venv "${1:-.venv}" && source "${1:-.venv}/bin/activate"
}

# ==============================================================================
# Node/JavaScript Development
# ==============================================================================

# nvm (Node Version Manager)
export NVM_DIR="$HOME/.nvm"
[[ -s "$NVM_DIR/nvm.sh" ]] && . "$NVM_DIR/nvm.sh"
[[ -s "$NVM_DIR/bash_completion" ]] && . "$NVM_DIR/bash_completion"

alias nr='npm run'
alias ni='npm install'
alias nid='npm install --save-dev'
alias nig='npm install -g'
alias nup='npm update'
alias nout='npm outdated'

# ==============================================================================
# C Development
# ==============================================================================

export CC=gcc
export CFLAGS="-Wall -Wextra -Wpedantic -std=c11"
export LDFLAGS=""

alias gccw='gcc -Wall -Wextra -Wpedantic -g'
alias gccr='gcc -Wall -Wextra -Wpedantic -O2'
alias valgrind='valgrind --leak-check=full --show-leak-kinds=all --track-origins=yes'
alias makec='make clean && make'

# ==============================================================================
# Utility Functions
# ==============================================================================

# Create directory and cd into it
mkcd() {
    mkdir -p "$1" && cd "$1"
}

# Extract various archive formats
extract() {
    if [[ -f "$1" ]]; then
        case "$1" in
            *.tar.bz2)   tar xjf "$1"     ;;
            *.tar.gz)    tar xzf "$1"     ;;
            *.tar.xz)    tar xJf "$1"     ;;
            *.bz2)       bunzip2 "$1"     ;;
            *.rar)       unrar x "$1"     ;;
            *.gz)        gunzip "$1"      ;;
            *.tar)       tar xf "$1"      ;;
            *.tbz2)      tar xjf "$1"     ;;
            *.tgz)       tar xzf "$1"     ;;
            *.zip)       unzip "$1"       ;;
            *.Z)         uncompress "$1"  ;;
            *.7z)        7z x "$1"        ;;
            *.zst)       unzstd "$1"      ;;
            *)           echo "'$1' cannot be extracted via extract()" ;;
        esac
    else
        echo "'$1' is not a valid file"
    fi
}

# Check permissions along a path (shows full chain from root)
perm() {
    local p
    p="$(realpath "${1:-.}")"
    if command -v namei &>/dev/null; then
        namei -l "$p"
    else
        # macOS has no namei: walk up from the target to /
        local chain=()
        while :; do chain=("$p" "${chain[@]}"); [[ "$p" == / ]] && break; p="$(dirname "$p")"; done
        ls -ld "${chain[@]}"
    fi
}

# Quick find file
ff() {
    find . -type f -iname "*$1*"
}

# Quick find directory (renamed from fd to avoid conflict with fd-find)
fdir() {
    find . -type d -iname "*$1*"
}

# Serve current directory over HTTP
serve() {
    local port="${1:-8000}"
    echo "Serving on http://localhost:$port"
    python3 -m http.server "$port"
}

# Quick backup of a file
backup() {
    cp "$1" "$1.bak.$(date +%Y%m%d_%H%M%S)"
}

# ==============================================================================
# Modern CLI Tools (if installed)
# ==============================================================================

# fzf - fuzzy finder
if command -v fzf &>/dev/null; then
    eval "$(fzf --bash 2>/dev/null)" || source /usr/share/fzf/shell/key-bindings.bash 2>/dev/null
    export FZF_DEFAULT_OPTS='--height 40% --layout=reverse --border'
    export FZF_CTRL_R_OPTS='--sort --exact'
fi

# bat as cat replacement
if command -v bat &>/dev/null; then
    alias cat='bat --paging=never'
    alias catp='bat'
    export MANPAGER="sh -c 'col -bx | bat -l man -p'"
    # Copy file contents (plain, no bat decorations) to clipboard
    # Usage: yank file.txt            (whole file)
    #        yank file.txt 10 20      (lines 10-20)
    yank() {
        if [[ -z "$1" ]]; then
            echo "Usage: yank <file> [start_line end_line]"
            return 1
        fi
        if [[ -n "$2" && -n "$3" ]]; then
            bat --plain --style=plain -r "$2:$3" "$1" | clip
        else
            bat --plain --style=plain "$1" | clip
        fi
        echo "Copied to clipboard."
    }
fi

# eza as ls replacement (with fallbacks)
if command -v eza &>/dev/null; then
    alias ls='eza --color=auto --group-directories-first'
    alias ll='eza -lh --group-directories-first --git'
    alias la='eza -ah --group-directories-first'
    alias lt='eza -lah --sort=modified'
    alias tree='eza --tree'
elif ((IS_MAC)); then
    alias ls='ls -G'             # BSD ls: -G is colour, --color is GNU-only
    alias ll='ls -lFh'
    alias la='ls -Ah'
    alias lt='ls -alFth'
else
    alias ls='ls --color=auto'
    alias ll='ls -lFh'
    alias la='ls -Ah'
    alias lt='ls -alFth'
fi

# ripgrep
if command -v rg &>/dev/null; then
    alias rg='rg --smart-case'
fi

# zoxide for smart cd
if command -v zoxide &>/dev/null; then
    eval "$(zoxide init bash)"
fi

# fd-find (Fedora package name is fd-find, binary is 'fd')
if command -v fd &>/dev/null; then
    # fd is already available, no alias needed
    # Use: fd <pattern> to find files
    :
fi

# ==============================================================================
# Environment Variables
# ==============================================================================

export EDITOR=vim
export VISUAL=vim
export PAGER=less
export LESS='-R'

# Colored man pages
export LESS_TERMCAP_mb=$'\e[1;32m'
export LESS_TERMCAP_md=$'\e[1;32m'
export LESS_TERMCAP_me=$'\e[0m'
export LESS_TERMCAP_se=$'\e[0m'
export LESS_TERMCAP_so=$'\e[01;33m'
export LESS_TERMCAP_ue=$'\e[0m'
export LESS_TERMCAP_us=$'\e[1;4;31m'

# XDG Base Directory (some apps respect these)
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"

# ==============================================================================
# PATH additions
# ==============================================================================

# Add local bin directories to PATH (if they exist)
[[ -d "$HOME/.local/bin" ]] && export PATH="$HOME/.local/bin:$PATH"
[[ -d "$HOME/bin" ]] && export PATH="$HOME/bin:$PATH"

# Cargo (Rust)
[[ -f "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"

# Go
if [[ -d "$HOME/go" ]]; then
    export GOPATH="$HOME/go"
    export PATH="$GOPATH/bin:$PATH"
fi

# ==============================================================================
# Bash Completion
# ==============================================================================

if [[ -n "${HOMEBREW_PREFIX:-}" && -r "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh" ]]; then
    . "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh"   # brew install bash-completion@2
elif [[ -f /etc/bash_completion ]]; then
    . /etc/bash_completion
elif [[ -f /usr/share/bash-completion/bash_completion ]]; then
    . /usr/share/bash-completion/bash_completion
fi

# ==============================================================================
# Local Configuration (load if exists)
# ==============================================================================

if [[ -f ~/.bashrc.local ]]; then
    . ~/.bashrc.local
fi

# ==============================================================================
# Two GitHub accounts (work + personal): pick gh's account from the directory
# ==============================================================================
# Inert unless ~/.bashrc.local sets GH_WORK_USER and GH_PERSONAL_USER (both
# logged in with `gh auth login`). Inside GH_WORK_DIR (default ~/work) gh uses
# the work account, everywhere else the personal one. If the wanted account
# isn't logged in it refuses rather than falling back to the other.
# (git itself is handled by includeIf in ~/.gitconfig.local; see macos/README.md)
if [[ -n "${GH_WORK_USER:-}" && -n "${GH_PERSONAL_USER:-}" ]]; then
    gh() {
        [[ "${1:-}" == auth ]] && { command gh "$@"; return; }
        local user="$GH_PERSONAL_USER" token
        [[ "$PWD/" == "${GH_WORK_DIR:-$HOME/work}/"* ]] && user="$GH_WORK_USER"
        token="$(command gh auth token --user "$user" 2>/dev/null)" && [[ -n "$token" ]] || {
            echo "gh: account '$user' is not logged in (gh auth login)" >&2
            return 1
        }
        GH_TOKEN="$token" command gh "$@"
    }
fi

# uv's env file (only exists once uv is installed)
[[ -f "$HOME/.local/bin/env" ]] && . "$HOME/.local/bin/env"

# Android SDK (only on machines that have it). Prepended, not appended: a
# distro adb (Fedora's android-tools, /usr/bin/adb) must not shadow the SDK's,
# or the two adb servers keep killing each other and devices drop out.
if [[ -d /mnt/data/Android/Sdk ]]; then
    export ANDROID_AVD_HOME="/mnt/data/Android/avd"
    export ANDROID_HOME=/mnt/data/Android/Sdk
    export PATH=$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH
elif [[ -d ~/Android/Sdk || -d ~/Library/Android/sdk ]]; then
    # ~/Library/Android/sdk is where Android Studio puts it on macOS
    export ANDROID_AVD_HOME="$HOME/.android/avd"
    if [[ -d ~/Android/Sdk ]]; then export ANDROID_HOME=~/Android/Sdk; else export ANDROID_HOME=~/Library/Android/sdk; fi
    export PATH=$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH
fi

# JDK 21 for Android/Gradle builds: the default `java` can be a newer, headless
# JRE with no javac, which Gradle can't compile with
if [[ -d /usr/lib/jvm/java-21-openjdk ]]; then
    export JAVA_HOME=/usr/lib/jvm/java-21-openjdk
    export PATH=$JAVA_HOME/bin:$PATH
elif ((IS_MAC)) && /usr/libexec/java_home -v 21 &>/dev/null; then
    # macOS: /usr/libexec/java_home finds installed JDKs (brew install --cask temurin@21)
    export JAVA_HOME="$(/usr/libexec/java_home -v 21)"
    export PATH=$JAVA_HOME/bin:$PATH
fi

# ==============================================================================
# Claude Code Integration
# ==============================================================================

# Wrapper to capture the current TTY before launching Claude.
# Hooks use CLAUDE_TTY to send OSC 99 notifications back to the correct
# kitty window, enabling native click-to-focus.
claude() {
    export CLAUDE_TTY="$(tty)"
    command claude "$@"
}

# Claude Code hooks server management
claude-hooks() {
    if ((IS_MAC)); then
        # launchd agent installed by install.sh (macos/com.dotfiles.claude-hooks.plist)
        local label="com.dotfiles.claude-hooks"
        local domain="gui/$(id -u)"
        local plist="$HOME/Library/LaunchAgents/$label.plist"
        case "${1:-status}" in
            start)    launchctl bootstrap "$domain" "$plist" 2>/dev/null || launchctl kickstart "$domain/$label" ;;
            stop)     launchctl bootout "$domain/$label" ;;
            restart)  launchctl kickstart -k "$domain/$label" ;;
            status)   launchctl print "$domain/$label" | grep -E '^\s*(state|pid|last exit code) =' ;;
            logs)     tail -f "$HOME/Library/Logs/claude-hooks.log" ;;
        esac
    else
        case "${1:-status}" in
            start)    systemctl --user start claude-hooks ;;
            stop)     systemctl --user stop claude-hooks ;;
            restart)  systemctl --user restart claude-hooks ;;
            status)   systemctl --user status claude-hooks ;;
            logs)     journalctl --user -u claude-hooks -f ;;
        esac
    fi
    case "${1:-status}" in
        start|stop|restart|status|logs) ;;
        dashboard)
            local url="http://localhost:${CLAUDE_HOOKS_PORT:-6271}/dashboard"
            echo "Opening $url"
            open_url "$url" || echo "Visit: $url"
            ;;
        *)
            echo "Usage: claude-hooks {start|stop|restart|status|logs|dashboard}"
            ;;
    esac
}

# ==============================================================================
# Remote dev box (the mini PC, over Tailscale SSH)
# ==============================================================================
# Set DEVBOX in ~/.bashrc.local to use another host.

# Attach to (or create) a tmux session on the dev box, one per project:
#   devbox              session "main", in ~
#   devbox tracknotes   session "tracknotes", started in ~/projects/tracknotes
#   devbox ls           list the sessions
# -u: a command run over (Tailscale) SSH gets no LANG, so tmux would treat the
# client as non-UTF-8 and draw Claude Code's box/spinner characters as "_"
devbox() {
    local host="${DEVBOX:-minipc}" name="${1:-main}"
    if [[ "$name" == ls ]]; then
        ssh "$host" tmux ls
        return
    fi
    if [[ ! "$name" =~ ^[A-Za-z0-9_-]+$ ]]; then
        echo "devbox: session names are letters, digits, _ and - (got '$name')" >&2
        return 1
    fi
    ssh -t "$host" "d=\$HOME/projects/$name; [ -d \"\$d\" ] || d=\$HOME; exec tmux -u new -A -s '$name' -c \"\$d\""
}

# Open the dev box's hooks dashboard here. Forwards local port 16271 (6271 is
# this machine's own hooks server) until you press Ctrl-C.
devbox-dash() {
    local url="http://localhost:16271/dashboard"
    echo "Forwarding $url -> ${DEVBOX:-minipc}:6271 (Ctrl-C to stop)"
    ( sleep 2; open_url "$url" ) &
    ssh -N -L 16271:localhost:6271 "${DEVBOX:-minipc}"
}

# Enable command-in-title feature (must be at end of bashrc to avoid
# firing during initialization, which causes stray characters in prompt)
trap 'show_command_in_title' DEBUG

export CLAUDE_CODE_TMPDIR="/var/tmp/claude-$USER"

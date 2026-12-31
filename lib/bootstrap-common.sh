# shellcheck shell=bash
# shellcheck disable=SC2154  # DOTFILES_DIR, NPM_GLOBALS, UV_TOOLS come from the caller
#
# lib/bootstrap-common.sh
#
# Steps shared by fedora/bootstrap.sh and macos/bootstrap.sh. Sourced, not
# run. macos/bootstrap.sh runs under the stock /bin/bash 3.2, so nothing in
# here may use bash-4 syntax (no associative arrays, no array-reading builtins,
# no case-changing expansions; CI greps for them).
#
# Expects DOTFILES_DIR, NPM_GLOBALS and UV_TOOLS to be set by the caller.

FAILED=()
step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m  ! %s\033[0m\n' "$*"; FAILED+=("$*"); }
try()  { "$@" || warn "failed: $*"; }

# Keep sudo alive for the duration of the calling script
keep_sudo_alive() {
    sudo -v || exit 1
    while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
}

install_rust() {
    step "Rust (rustup)"
    if ! command -v rustup &>/dev/null; then
        try bash -c "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path"
    else
        try rustup update
    fi
}

install_node() {
    step "Node (nvm + LTS)"
    export NVM_DIR="$HOME/.nvm"
    if [[ ! -s "$NVM_DIR/nvm.sh" ]]; then
        # PROFILE=/dev/null: .bashrc already loads nvm, don't let the installer append to it
        try bash -c 'curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | PROFILE=/dev/null bash'
    fi
    if [[ -s "$NVM_DIR/nvm.sh" ]]; then
        # shellcheck disable=SC1091
        . "$NVM_DIR/nvm.sh"
        try nvm install --lts
        try nvm alias default 'lts/*'
        try npm install -g "${NPM_GLOBALS[@]}"
    fi
}

install_uv() {
    step "Python (uv)"
    if ! command -v uv &>/dev/null; then
        try bash -c 'curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh'
    else
        try uv self update
    fi
    local t
    for t in "${UV_TOOLS[@]}"; do try uv tool install --upgrade "$t"; done
}

install_claude_code() {
    step "Claude Code (native installer)"
    if ! command -v claude &>/dev/null; then
        try bash -c 'curl -fsSL https://claude.ai/install.sh | bash'
    else
        try claude update
    fi
}

install_vscode_extensions() {
    step "VS Code extensions"
    command -v code &>/dev/null || return 0
    local ext
    while IFS= read -r ext; do
        [[ -n "$ext" ]] && try code --install-extension "$ext" --force >/dev/null
    done < "$DOTFILES_DIR/vscode/extensions.txt"
}

# Plugins set to true in the repo's settings.json (enabledPlugins). The ones set
# to false are skipped: they are off on purpose.
install_claude_plugins() {
    step "Claude Code plugins"
    command -v claude &>/dev/null || return 0
    try claude plugin marketplace add cloudflare/skills
    local p
    for p in $(jq -r '.enabledPlugins | to_entries[] | select(.value) | .key' "$DOTFILES_DIR/claude/settings.json"); do
        try claude plugin install "$p"
    done
}

print_failures() {
    if ((${#FAILED[@]})); then
        printf '\033[1;31mThese steps failed (re-run the script once fixed):\033[0m\n'
        printf '  - %s\n' "${FAILED[@]}"
    fi
}

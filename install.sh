#!/usr/bin/env bash

# Dotfiles installation script
# Copies dotfiles from this repo to their proper system locations.
# Works on Fedora/Linux and macOS (macOS needs Homebrew's bash: the system
# /bin/bash is 3.2, which has no associative arrays).
#
#   ./install.sh          install (files that changed are backed up first)
#   ./install.sh --diff   show what an install would change, and change nothing
#                         (exit 1 if anything differs)

set -e

if ((BASH_VERSINFO[0] < 4)); then
    for b in /opt/homebrew/bin/bash /usr/local/bin/bash; do
        [[ -x "$b" ]] && exec "$b" "$0" "$@"
    done
    echo "install.sh needs bash 4+ (this is $BASH_VERSION). On macOS: brew install bash" >&2
    exit 1
fi

DIFF_ONLY=0
case "${1:-}" in
    "") ;;
    --diff) DIFF_ONLY=1 ;;
    -h|--help) sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
esac

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Each run that replaces something backs it up under its own timestamped
# folder, keeping the path relative to $HOME, so same-named files (VS Code's
# and Claude's settings.json) can't overwrite each other and older runs
# survive. Only the newest BACKUP_KEEP runs are kept.
BACKUP_ROOT="$HOME/.dotfiles_backup"
BACKUP_DIR="$BACKUP_ROOT/$(date +%Y-%m-%dT%H-%M-%S)"
BACKUP_KEEP=10

# Files generated for this run (merged settings, Mac variants) are built here
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

OS="$(uname -s)"   # Linux | Darwin

# Files to install (source -> destination)
declare -A FILES=(
    [".bashrc"]="$HOME/.bashrc"
    [".editorconfig"]="$HOME/.editorconfig"
    [".gitconfig"]="$HOME/.gitconfig"
    [".gitignore_global"]="$HOME/.gitignore_global"
    [".inputrc"]="$HOME/.inputrc"
    [".vimrc"]="$HOME/.vimrc"
    [".tmux.conf"]="$HOME/.tmux.conf"
    ["kitty.conf"]="$HOME/.config/kitty/kitty.conf"
    ["claude/format-config.json"]="$HOME/.claude/format-config.json"
)

if [[ "$OS" == Darwin ]]; then
    FILES["vscode/settings.json"]="$HOME/Library/Application Support/Code/User/settings.json"
    # Terminal apps on macOS start login shells, which read ~/.bash_profile, not ~/.bashrc
    FILES["macos/bash_profile"]="$HOME/.bash_profile"
else
    FILES["vscode/settings.json"]="$HOME/.config/Code/User/settings.json"
    FILES["terminator_config"]="$HOME/.config/terminator/config"
    FILES["dunst/dunstrc"]="$HOME/.config/dunst/dunstrc"
    FILES["variety/NasaAPODFeedDownloader.py"]="$HOME/.config/variety/plugins/NasaAPODFeedDownloader.py"
fi

# Directories to install (source -> destination). Files are copied one by one
# into the destination; anything else already there is left alone.
declare -A DIRS=(
    ["claude/hooks"]="$HOME/.claude/hooks"
    ["claude/skills"]="$HOME/.claude/skills"
)

# Claude settings are merged, not copied: the repo owns every key it defines,
# but plugins/marketplaces registered on this machine (via `claude plugin
# install`, `/plugin`, or the marketplace UI) are unioned in so an install
# never un-registers them.
CLAUDE_SETTINGS_SRC="claude/settings.json"
CLAUDE_SETTINGS_DEST="$HOME/.claude/settings.json"
# On the work Mac, ~/.claude/settings.json belongs to the work setup and must
# not be replaced. The repo settings go next to it instead; layer them on with
# `claude --settings ~/.claude/settings.dotfiles.json` when wanted.
if [[ "$OS" == Darwin ]]; then
    CLAUDE_SETTINGS_DEST="$HOME/.claude/settings.dotfiles.json"
fi

# ~/.claude/skills is shared with skills installed from marketplaces and
# `npx skills`, so the repo only ever touches the skill directories it
# installed itself. This manifest records which those are, so a skill removed
# from the repo is removed from ~/.claude/skills on the next install without
# touching anything else in there.
SKILLS_MANIFEST="$HOME/.claude/skills/.dotfiles-managed"

# Systemd user service for Claude Code hooks server
HOOKS_SERVICE_SRC="claude/hooks/server/claude-hooks.service"
HOOKS_SERVICE_DEST="$HOME/.config/systemd/user/claude-hooks.service"

DIFFERENCES=0

backup_file() {
    local dest="$1"
    [[ -e "$dest" || -L "$dest" ]] || return 0
    local rel="${dest#"$HOME"/}"
    rel="${rel#/}"
    local backup_path="$BACKUP_DIR/$rel"
    mkdir -p "$(dirname "$backup_path")"
    echo "  backed up the old one -> ${backup_path/#"$HOME"/\~}"
    mv "$dest" "$backup_path"
}

# install_file SRC DEST [LABEL]: copy SRC to DEST if they differ, backing up
# the old DEST. With --diff, only show the difference.
install_file() {
    local src="$1"
    local dest="$2"
    local label="${3:-${src#"$DOTFILES_DIR"/}}"
    local shown="${dest/#"$HOME"/\~}"

    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        return 0
    fi
    DIFFERENCES=$((DIFFERENCES + 1))

    if ((DIFF_ONLY)); then
        if [[ -e "$dest" ]]; then
            echo "==> $shown differs from $label"
            diff -u --label "$shown (this machine)" --label "$label (repo)" "$dest" "$src" || true
        else
            echo "==> $shown is missing (would be installed from $label)"
        fi
        return 0
    fi

    mkdir -p "$(dirname "$dest")"
    if [[ -e "$dest" ]]; then
        echo "Updated $shown"
        backup_file "$dest"
    else
        echo "Installed $shown"
    fi
    cp "$src" "$dest"
}

# install_dir SRC DEST: install_file for every file in SRC (skipping local
# build artefacts such as the hooks server's virtualenv).
install_dir() {
    local src="$1"
    local dest="$2"
    local rel
    while IFS= read -r -d '' f; do
        rel="${f#"$src"/}"
        install_file "$f" "$dest/$rel" "${f#"$DOTFILES_DIR"/}"
    done < <(find "$src" \( -name .venv -o -name __pycache__ -o -name .pytest_cache \) -prune \
                 -o -type f ! -name '*.pyc' ! -name .pid -print0 | sort -z)
}

install_claude_settings() {
    local src="$1"
    local dest="$2"
    local merged="$STAGING/claude-settings.json"

    if [[ -f "$dest" ]] && command -v jq &>/dev/null && jq -e . "$dest" &>/dev/null; then
        # The repo file is authoritative (so removed hooks/keys really go
        # away); only the plugin/marketplace registries are unioned.
        jq -s '
            .[0] as $existing | .[1] as $repo
            | $repo
            | .enabledPlugins = (($existing.enabledPlugins // {}) + ($repo.enabledPlugins // {}))
            | .extraKnownMarketplaces = (($existing.extraKnownMarketplaces // {}) + ($repo.extraKnownMarketplaces // {}))
        ' "$dest" "$src" > "$merged"
        # Claude Code rewrites this file itself (key order, formatting), so
        # compare the content, not the bytes
        if [[ "$(jq -S . "$dest")" == "$(jq -S . "$merged")" ]]; then
            return 0
        fi
        if ((DIFF_ONLY)); then
            DIFFERENCES=$((DIFFERENCES + 1))
            echo "==> ${dest/#"$HOME"/\~} differs from $CLAUDE_SETTINGS_SRC (keys sorted; local plugins kept)"
            diff -u --label "${dest/#"$HOME"/\~} (this machine)" --label "$CLAUDE_SETTINGS_SRC (repo)" \
                <(jq -S . "$dest") <(jq -S . "$merged") || true
            return 0
        fi
        install_file "$merged" "$dest" "$CLAUDE_SETTINGS_SRC (merged with local plugins)"
    else
        install_file "$src" "$dest"
    fi
}

# Remove skill dirs that a previous install put in ~/.claude/skills but that
# no longer exist in the repo. Only names recorded in the manifest are ever
# deleted, so marketplace/external skills are never touched.
# Skills the repo shipped before the manifest existed; pruned on the first
# run that has no manifest yet, then the manifest takes over.
LEGACY_REPO_SKILLS=(stats grill worktree)

prune_removed_skills() {
    local dest="$HOME/.claude/skills"
    local manifest="$SKILLS_MANIFEST"
    if [[ ! -f "$manifest" ]]; then
        manifest=$(mktemp)
        printf '%s\n' "${LEGACY_REPO_SKILLS[@]}" > "$manifest"
    fi
    while IFS= read -r name; do
        [[ -z "$name" || "$name" == */* || "$name" == .* ]] && continue
        if [[ ! -d "$DOTFILES_DIR/claude/skills/$name" && -d "$dest/$name" && ! -d "$dest/$name/.git" ]]; then
            if ((DIFF_ONLY)); then
                echo "==> ~/.claude/skills/$name would be removed (no longer in the repo)"
                DIFFERENCES=$((DIFFERENCES + 1))
            else
                rm -rf "${dest:?}/${name:?}"
                echo "Removed skill no longer in repo: $name"
            fi
        fi
    done < "$manifest"
    [[ "$manifest" != "$SKILLS_MANIFEST" ]] && rm -f "$manifest"
    return 0
}

write_skills_manifest() {
    mkdir -p "$HOME/.claude/skills"
    ls -1 "$DOTFILES_DIR/claude/skills" > "$SKILLS_MANIFEST"
}

# Keep only the newest BACKUP_KEEP timestamped backup runs
prune_old_backups() {
    [[ -d "$BACKUP_ROOT" ]] || return 0
    local runs=() old
    mapfile -t runs < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
        -name '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*' | sort)
    if ((${#runs[@]} > BACKUP_KEEP)); then
        for old in "${runs[@]:0:${#runs[@]}-BACKUP_KEEP}"; do
            rm -rf "${old:?}"
        done
    fi
    return 0
}

# macOS variants are built in $STAGING so they compare (and back up) cleanly
# instead of being patched after the copy. STAGED: repo file -> built file.
declare -A STAGED=()
if [[ "$OS" == Darwin ]]; then
    # Later kitty settings override earlier ones, so append the macOS overrides
    cat "$DOTFILES_DIR/kitty.conf" "$DOTFILES_DIR/macos/kitty.conf" > "$STAGING/kitty.conf"
    STAGED["kitty.conf"]="$STAGING/kitty.conf"
    # Keychain instead of libsecret for HTTPS git credentials
    cp "$DOTFILES_DIR/.gitconfig" "$STAGING/.gitconfig"
    git config --file "$STAGING/.gitconfig" credential.helper osxkeychain
    STAGED[".gitconfig"]="$STAGING/.gitconfig"
fi

if ((DIFF_ONLY)); then
    echo "Comparing $DOTFILES_DIR with this machine (nothing will be changed)"
else
    echo "Installing dotfiles from $DOTFILES_DIR"
fi
echo "========================================="

for src in "${!FILES[@]}"; do
    src_path="$DOTFILES_DIR/$src"
    dest_path="${FILES[$src]}"

    if [[ -n "${STAGED[$src]:-}" ]]; then
        install_file "${STAGED[$src]}" "$dest_path" "$src (+ macOS changes)"
    elif [[ -f "$src_path" ]]; then
        install_file "$src_path" "$dest_path"
    else
        echo "Warning: $src_path not found, skipping"
    fi
done

# Variety wallpapers (Linux): NASA APOD sources and minimum size, merged into the
# machine's variety.conf rather than replacing it (see variety/configure.sh)
VARIETY_CONF="$HOME/.config/variety/variety.conf"
if [[ "$OS" != Darwin ]] && { command -v variety >/dev/null || [[ -f $VARIETY_CONF ]]; }; then
    VARIETY_BEFORE=$DIFFERENCES
    "$DOTFILES_DIR/variety/configure.sh" "$VARIETY_CONF" "$STAGING/variety.conf"
    install_file "$STAGING/variety.conf" "$VARIETY_CONF" "variety/configure.sh"
    if ((!DIFF_ONLY && DIFFERENCES > VARIETY_BEFORE)) && pgrep -f 'bin/variety( |$)' >/dev/null; then
        echo "  Variety is running: restart it (variety --quit, then variety) to use the new settings"
    fi
fi

install_claude_settings "$DOTFILES_DIR/$CLAUDE_SETTINGS_SRC" "$CLAUDE_SETTINGS_DEST"

prune_removed_skills

for src in "${!DIRS[@]}"; do
    src_path="$DOTFILES_DIR/$src"
    dest_path="${DIRS[$src]}"

    if [[ -d "$src_path" ]]; then
        install_dir "$src_path" "$dest_path"
    else
        echo "Warning: $src_path not found, skipping"
    fi
done

if ((DIFF_ONLY)); then
    echo "========================================="
    if ((DIFFERENCES)); then
        echo "$DIFFERENCES difference(s). Copy local changes you want to keep into the repo before running ./install.sh."
        exit 1
    fi
    echo "Everything matches the repo."
    exit 0
fi

((DIFFERENCES)) || echo "All files already match the repo"
write_skills_manifest
prune_old_backups

echo "========================================="
echo ""

# Create ~/.gitconfig.local if it doesn't exist (for [user] and machine-specific git config)
if [[ ! -f "$HOME/.gitconfig.local" ]]; then
    cat > "$HOME/.gitconfig.local" << 'EOF'
# Machine-specific git config (not tracked in dotfiles repo)
# Add your [user] section here, e.g.:
# [user]
#     name = Your Name
#     email = your@email.com
EOF
    echo "Created ~/.gitconfig.local (add your [user] section there)"
else
    echo "~/.gitconfig.local already exists, leaving it alone"
fi

echo ""

# ---------------------------------------------------------------------------
# External skills (cloned from git)
# ---------------------------------------------------------------------------

declare -A EXTERNAL_SKILLS=(
    ["napkin"]="https://github.com/blader/napkin.git"
)

for skill in "${!EXTERNAL_SKILLS[@]}"; do
    skill_dir="$HOME/.claude/skills/$skill"
    repo_url="${EXTERNAL_SKILLS[$skill]}"
    if [[ -d "$skill_dir/.git" ]]; then
        echo "Updating skill $skill..."
        git -C "$skill_dir" pull --ff-only 2>/dev/null || \
            echo "Warning: Could not update $skill (pull failed)"
    else
        echo "Installing skill $skill..."
        rm -rf "$skill_dir"
        git clone "$repo_url" "$skill_dir"
    fi
done

echo ""

# ---------------------------------------------------------------------------
# Claude Code hooks server setup
# ---------------------------------------------------------------------------

echo "Setting up Claude Code hooks server..."

# Install systemd service (Linux; macOS uses a launchd agent, below)
if [[ "$OS" != Darwin && -f "$DOTFILES_DIR/$HOOKS_SERVICE_SRC" ]]; then
    mkdir -p "$(dirname "$HOOKS_SERVICE_DEST")"
    cp "$DOTFILES_DIR/$HOOKS_SERVICE_SRC" "$HOOKS_SERVICE_DEST"
    echo "Installed systemd service -> $HOOKS_SERVICE_DEST"
fi

# Create venv and install deps for the hooks server
SERVER_DIR="$HOME/.claude/hooks/server"
if [[ -d "$SERVER_DIR" && -f "$SERVER_DIR/requirements.txt" ]]; then
    if [[ ! -d "$SERVER_DIR/.venv" ]]; then
        echo "Creating hooks server virtualenv..."
        python3 -m venv "$SERVER_DIR/.venv"
    fi
    echo "Installing hooks server dependencies..."
    "$SERVER_DIR/.venv/bin/pip" install -q -r "$SERVER_DIR/requirements.txt"
fi

# Hook scripts the repo no longer ships (renamed or removed)
rm -f "$HOME/.claude/hooks/post-compact.sh"
rm -f "$HOME/.claude/hooks/server/security-rules.json"  # moved up to hooks/

# Make hook scripts executable
chmod +x "$HOME/.claude/hooks/"*.sh 2>/dev/null || true
chmod +x "$HOME/.claude/hooks/server/"*.sh 2>/dev/null || true

# Enable and start the service
if [[ "$OS" == Darwin ]]; then
    # launchd doesn't expand ~ or $HOME, so the plist is rendered with real paths
    PLIST_LABEL="com.dotfiles.claude-hooks"
    PLIST_DEST="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"
    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
    sed "s|__HOME__|$HOME|g" "$DOTFILES_DIR/macos/$PLIST_LABEL.plist" > "$PLIST_DEST"
    echo "Installed launchd agent -> $PLIST_DEST"
    # bootout + bootstrap (not just kickstart) so plist changes are picked up too
    launchctl bootout "gui/$(id -u)/$PLIST_LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$PLIST_DEST" && \
        echo "Started $PLIST_LABEL" || \
        echo "Note: could not start $PLIST_LABEL (try: claude-hooks start)"
elif command -v systemctl &>/dev/null; then
    systemctl --user daemon-reload 2>/dev/null || true
    systemctl --user enable claude-hooks.service 2>/dev/null && \
        echo "Enabled claude-hooks.service"
    # restart (not start) so a running server picks up the new app.py
    systemctl --user restart claude-hooks.service 2>/dev/null && \
        echo "Restarted claude-hooks.service" || \
        echo "Note: Could not start claude-hooks.service (run manually with: systemctl --user start claude-hooks)"
fi

echo ""
echo "========================================="
echo "Installation complete!"

if [[ -d "$BACKUP_DIR" ]]; then
    echo "Backups saved to: $BACKUP_DIR"
fi

echo ""
echo "Note: You may need to restart your shell or run 'source ~/.bashrc' for changes to take effect."
echo ""
echo "Claude Code hooks dashboard: http://localhost:6271/dashboard"
echo "Manage hooks server: claude-hooks {start|stop|restart|status|logs|dashboard}"

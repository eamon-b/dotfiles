#!/usr/bin/env bash
# fedora/bootstrap.sh
#
# One-shot setup for a fresh Fedora (Cinnamon spin) install: system updates,
# third-party repos, packages, flatpaks, user toolchains, then ../install.sh
# for the dotfiles themselves. Run as your normal user (it calls sudo itself).
#
# Idempotent: safe to re-run; already-done steps are skipped or no-ops.
# Non-critical steps warn and carry on, and failures are listed at the end.
#
#   ./fedora/bootstrap.sh [--server] [--hostname NAME]
#
#   --server         for an always-on remote dev box: Tailscale SSH (not
#                    OpenSSH), no suspend/hibernate, user services without a
#                    desktop login, tailnet trusted by the firewall, automatic
#                    security updates (dnf + tailscale)
#   --hostname NAME  set the machine's hostname (shown in Tailscale, Syncthing)
#
# Edit the lists below to change what gets installed.

set -uo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

DNF_PACKAGES=(
    # core / shell
    git git-lfs gh curl wget jq unzip p7zip p7zip-plugins zstd
    vim neovim tmux htop fzf ripgrep bat fd-find zoxide xclip
    # build tooling (rust linking, native node/python modules)
    @development-tools
    # desktop apps
    kitty code google-chrome-stable claude-desktop
    flameshot variety dunst libnotify parcellite
    seahorse gnome-keyring git-credential-libsecret
    # sync / network
    rclone fuse3 syncthing tailscale sshfs
    # containers
    podman podman-compose
    python3-pip
)

FLATPAKS=(
    org.signal.Signal
    com.calibre_ebook.calibre
)

# shellcheck disable=SC2034  # used by lib/bootstrap-common.sh
NPM_GLOBALS=(vercel wrangler)
# shellcheck disable=SC2034
UV_TOOLS=(ruff)

# --------------------------------------------------------------------------

SERVER=0
NEW_HOSTNAME=""
while (($#)); do
    case "$1" in
        --server) SERVER=1 ;;
        --hostname) NEW_HOSTNAME="${2:?--hostname needs a name}"; shift ;;
        -h|--help) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
    esac
    shift
done

# shellcheck source=../lib/bootstrap-common.sh
. "$DOTFILES_DIR/lib/bootstrap-common.sh"

if [[ $EUID -eq 0 ]]; then
    echo "Run as your normal user, not root (sudo is called where needed)." >&2
    exit 1
fi
if ! grep -q '^ID=fedora' /etc/os-release; then
    echo "This script is for Fedora." >&2
    exit 1
fi

FEDORA_VER=$(rpm -E %fedora)
keep_sudo_alive

# ---------------------------------------------------------------- system --

step "Updating system"
try sudo dnf upgrade --refresh -y

step "Enabling RPM Fusion + codecs"
if ! rpm -q rpmfusion-free-release &>/dev/null; then
    try sudo dnf install -y \
        "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${FEDORA_VER}.noarch.rpm" \
        "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${FEDORA_VER}.noarch.rpm"
fi
try sudo dnf config-manager setopt fedora-cisco-openh264.enabled=1
rpm -q ffmpeg &>/dev/null || try sudo dnf swap -y ffmpeg-free ffmpeg --allowerasing
try sudo dnf group install -y multimedia --setopt=install_weak_deps=False --exclude=PackageKit-gstreamer-plugin

# Hardware video decode (big battery win for browsing / video)
if lspci -nn | grep -iE 'vga|3d|display' | grep -qi intel; then
    try sudo dnf install -y intel-media-driver
fi
if lspci -nn | grep -iE 'vga|3d|display' | grep -qiE 'amd|ati'; then
    try sudo dnf swap -y mesa-va-drivers mesa-va-drivers-freeworld --allowerasing
fi

step "Adding third-party repos (VS Code, Chrome, Tailscale, Claude Desktop)"
if [[ ! -f /etc/yum.repos.d/vscode.repo ]]; then
    try sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc
    sudo tee /etc/yum.repos.d/vscode.repo >/dev/null <<'EOF'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
EOF
fi
if [[ ! -f /etc/yum.repos.d/google-chrome.repo ]]; then
    sudo tee /etc/yum.repos.d/google-chrome.repo >/dev/null <<'EOF'
[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF
else
    try sudo dnf config-manager setopt google-chrome.enabled=1
fi
if [[ ! -f /etc/yum.repos.d/tailscale.repo ]]; then
    try sudo dnf config-manager addrepo --from-repofile=https://pkgs.tailscale.com/stable/fedora/tailscale.repo
fi
if [[ ! -f /etc/yum.repos.d/claude-desktop.repo ]]; then
    sudo tee /etc/yum.repos.d/claude-desktop.repo >/dev/null <<'EOF'
[claude-desktop]
name=Claude Desktop for Fedora/RHEL
baseurl=https://aaddrick.github.io/claude-desktop-debian/rpm/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=https://aaddrick.github.io/claude-desktop-debian/KEY.gpg
EOF
fi

step "Installing packages"
try sudo dnf install -y "${DNF_PACKAGES[@]}"

step "Flatpaks"
try flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
try flatpak install -y --noninteractive flathub "${FLATPAKS[@]}"

step "Services"
try sudo systemctl enable --now tailscaled

if [[ -n "$NEW_HOSTNAME" && "$(hostnamectl --static)" != "$NEW_HOSTNAME" ]]; then
    step "Hostname -> $NEW_HOSTNAME"
    try sudo hostnamectl set-hostname "$NEW_HOSTNAME"
fi

if ((SERVER)); then
    step "Always-on dev box (--server)"
    # Tailscale SSH instead of OpenSSH: reachable only over the tailnet, keys
    # and access come from the tailnet policy, and nothing listens on port 22.
    # Before the first login 'tailscale up --ssh' (in the steps at the end)
    # turns it on instead.
    if tailscale status --json 2>/dev/null | jq -e '.BackendState == "Running"' >/dev/null; then
        try sudo tailscale set --ssh --auto-update
    fi
    # Masking the targets beats desktop power settings: nothing can suspend it
    try sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
    # User services (hooks server, syncthing, Drive mount) start at boot and
    # keep running with nobody logged in to the desktop
    try sudo loginctl enable-linger "$USER"
    # Dev servers here reachable from the tailnet (http://minipc:3000); the
    # tailnet is already authenticated, so trust the interface entirely
    if command -v firewall-cmd &>/dev/null && sudo firewall-cmd --state &>/dev/null; then
        if ! sudo firewall-cmd --permanent --zone=trusted --query-interface=tailscale0 &>/dev/null; then
            try sudo firewall-cmd --permanent --zone=trusted --add-interface=tailscale0
            try sudo firewall-cmd --reload
        fi
    fi
    # Security updates applied automatically; never reboots by itself
    try sudo dnf install -y dnf-automatic
    sudo tee /etc/dnf/automatic.conf >/dev/null <<'CONF'
# Written by dotfiles fedora/bootstrap.sh --server
[commands]
upgrade_type = security
download_updates = yes
apply_updates = yes
reboot = never
CONF
    try sudo systemctl enable --now dnf5-automatic.timer
fi

step "Firmware updates (fwupd)"
sudo fwupdmgr refresh --force &>/dev/null
sudo fwupdmgr update -y --no-reboot-check || echo "  (no firmware updates, or some need a reboot)"

# ------------------------------------------------------------------ user --

export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

install_rust
install_node
install_uv

step "eza (not packaged for Fedora 43; prebuilt binary to ~/.local/bin)"
if ! command -v eza &>/dev/null; then
    mkdir -p "$HOME/.local/bin"
    EZA_URL="https://github.com/eza-community/eza/releases/latest/download/eza_$(uname -m)-unknown-linux-gnu.tar.gz"
    try bash -c "curl -fsSL '$EZA_URL' | tar -xz -C '$HOME/.local/bin'"
fi

install_claude_code

step "Dotfiles (install.sh)"
try "$DOTFILES_DIR/install.sh"

install_vscode_extensions
install_claude_plugins

step "Desktop (Cinnamon settings, autostart, defaults)"
if [[ "${XDG_CURRENT_DESKTOP:-}" == *Cinnamon* ]]; then
    try dconf load /org/cinnamon/ < "$DOTFILES_DIR/cinnamon/cinnamon.dconf"
fi
mkdir -p "$HOME/.config/autostart"
for app in kitty variety; do
    [[ -f /usr/share/applications/$app.desktop && ! -f $HOME/.config/autostart/$app.desktop ]] && \
        cp "/usr/share/applications/$app.desktop" "$HOME/.config/autostart/"
done
try xdg-settings set default-web-browser google-chrome.desktop

step "User services (syncthing, Google Drive mount)"
# No dunst unit to enable: it is D-Bus activated (static unit) and starts on the
# first notification when nothing else owns org.freedesktop.Notifications.
# Cinnamon (and GNOME/KDE) own that name themselves, so dunst only runs in
# sessions without a notification daemon of their own.
try systemctl --user enable --now syncthing.service
mkdir -p "$HOME/.config/systemd/user"
cp "$DOTFILES_DIR/gdrive/rclone-gdrive.service" "$HOME/.config/systemd/user/"
systemctl --user daemon-reload
GDRIVE_READY=0
if grep -q '^\[gdrive\]' "$HOME/.config/rclone/rclone.conf" 2>/dev/null; then
    try systemctl --user enable --now rclone-gdrive.service && GDRIVE_READY=1
fi

# ------------------------------------------------------------------ done --

step "Done"
print_failures

cat <<EOF

Remaining manual steps:
  1. Reboot (kernel/firmware/codec updates).
  2. git identity:     edit ~/.gitconfig.local  ([user] name/email)
  3. Tailscale:        sudo tailscale up --operator=\$USER$( ((SERVER)) && echo ' --ssh && sudo tailscale set --auto-update')
  4. Claude Code:      run 'claude' and log in (then re-run this script once
                       to install plugins if that step failed above)
EOF
if ((GDRIVE_READY == 0)); then
cat <<'EOF'
  5. Google Drive:     copy ~/.config/rclone/rclone.conf from the old machine
                       (scp/tailscale, chmod 600) OR run 'rclone config' and
                       add a 'drive' remote named 'gdrive'; then
                       systemctl --user enable --now rclone-gdrive
EOF
fi
cat <<'EOF'
  6. Syncthing:        open http://127.0.0.1:8384, add the phone + old laptop
                       as devices, share the "Obsidian Blog" folder
                       (path ~/projects/obsidian-blog)
  7. Sign in:          Chrome (restores extensions/bookmarks), VS Code
                       (GitHub, for Copilot/Settings if wanted), Signal, gh
                       is already done if you used it to clone
EOF
if ((SERVER)); then
cat <<'EOF'
  8. Headless git/gh:  the GNOME keyring stays locked over SSH, so:
                       gh auth login --insecure-storage
                       git config --file ~/.gitconfig.local \
                           url."git@github.com:".insteadOf https://github.com/
                       (check the SSH key first: ssh -T git@github.com)
EOF
fi

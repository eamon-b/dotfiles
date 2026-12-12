#!/usr/bin/env bash
# minipc/add-household-user.sh
#
# Give someone in the household an account on the dev box that they use
# from the Claude app (Remote Control), with no terminal needed day to day.
# Run on the mini PC as the admin (it calls sudo):
#
#   ~/projects/dotfiles/minipc/add-household-user.sh alex ["Alex Smith"]
#
# What it does, skipping anything already done (safe to re-run):
#   1. creates the account: own private home, NOT in wheel (no sudo), and
#      a password, which is required: they type it themselves (an existing
#      account without a usable password gets one set too)
#   2. enables linger, so their services run with nobody logged in
#   3. installs Claude Code for them (per-user native installer)
#   4. installs the claude-rc user service (minipc/claude-rc.service)
#   5. one-time login with them: you run `claude` as them, they log in to
#      claude.ai in a browser on their own device; then folder trust and
#      "Enable Remote Control? y"
#   6. starts the service; the box then shows up in their Claude app
#
# They need their own Claude Pro/Max subscription. Don't run install.sh for
# them: it would start a second hooks server on port 6271.

set -euo pipefail

NAME="${1:-}"
FULL_NAME="${2:-$NAME}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UNIT_SRC="$REPO_DIR/minipc/claude-rc.service"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
pause() { read -r -p "$1 (Enter to continue) " _; }

if [[ -z "$NAME" || "$NAME" == -h || "$NAME" == --help ]]; then
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
fi
if [[ ! "$NAME" =~ ^[a-z_][a-z0-9_-]{0,30}$ ]]; then
    echo "Bad username '$NAME' (lowercase letters, digits, - and _)" >&2
    exit 1
fi
if [[ $EUID -eq 0 ]]; then
    echo "Run as your normal (admin) user, not root." >&2
    exit 1
fi
if [[ "$NAME" == "$USER" ]]; then
    echo "That's you. This is for other household members." >&2
    exit 1
fi

# Easy to run on the wrong machine (e.g. a laptop instead of inside `devbox`)
DEVBOX_HOST="${DEVBOX:-minipc}"
if [[ "$(hostname -s)" != "$DEVBOX_HOST" ]]; then
    echo "This is $(hostname -s), not the dev box ($DEVBOX_HOST)." >&2
    echo "Run it on $DEVBOX_HOST (e.g. via 'devbox'), or set DEVBOX=$(hostname -s) if this really is it." >&2
    exit 1
fi

as_user() { sudo -iu "$NAME" bash -c "$1"; }

sudo -v

step "1. Account '$NAME'"
if id "$NAME" &>/dev/null; then
    echo "Already exists"
    if id -nG "$NAME" | tr ' ' '\n' | grep -qx wheel; then
        echo "WARNING: $NAME is in wheel (can sudo). Remove with: sudo gpasswd -d $NAME wheel" >&2
    fi
else
    sudo useradd -m -c "$FULL_NAME" "$NAME"
    echo "Created (not in wheel)"
fi

# No password-less accounts: passwd -S shows P (PS with the older Red Hat
# passwd) for a usable password, L/LK (locked, useradd's default) or NP
pw_status="$(sudo passwd -S "$NAME" | awk '{print $2}')"
if [[ "$pw_status" != P && "$pw_status" != PS ]]; then
    echo "$NAME has no password yet. Have $NAME type one now (twice):"
    until sudo passwd "$NAME"; do
        echo "That didn't work; try again (Ctrl-C to stop)."
    done
else
    echo "$NAME already has a password"
fi
HOME_DIR="$(getent passwd "$NAME" | cut -d: -f6)"
sudo chmod 700 "$HOME_DIR"

step "2. Linger (services run without a login)"
sudo loginctl enable-linger "$NAME"

step "3. Claude Code"
if as_user 'test -x "$HOME/.local/bin/claude"'; then
    as_user '"$HOME/.local/bin/claude" update' || echo "(update failed; carrying on)"
else
    as_user 'curl -fsSL https://claude.ai/install.sh | bash'
fi
as_user 'mkdir -p "$HOME/projects"'

step "4. claude-rc user service"
# The folders must belong to them, or their systemd can't create the
# default.target.wants link on enable (and other apps can't write ~/.config).
# Earlier versions used `install -D`, which made them root's: fix that too.
for d in .config .config/systemd .config/systemd/user; do
    if sudo test -d "$HOME_DIR/$d"; then sudo chown "$NAME:$NAME" "$HOME_DIR/$d"; fi
done
as_user 'mkdir -p "$HOME/.config/systemd/user"'
sudo install -o "$NAME" -g "$NAME" -m 644 "$UNIT_SRC" \
    "$HOME_DIR/.config/systemd/user/claude-rc.service"
sudo systemctl --user -M "$NAME@" daemon-reload
echo "Installed ~$NAME/.config/systemd/user/claude-rc.service"

step "5. One-time login, with $NAME"
if as_user 'test -s "$HOME/.claude/.credentials.json"'; then
    echo "$NAME is already logged in to Claude Code; skipping the login."
else
    cat <<EOF
Have $NAME with you and their phone or laptop to hand. Next, Claude Code
starts as $NAME in ~/projects:
  a. Pick a theme, then choose "Claude account with subscription".
  b. Press c to copy the login URL (or read it off the screen) and send it to
     $NAME; they open it, log in to THEIR claude.ai account, and read you the
     code shown. Paste it at "Paste code here".
  c. Answer "Yes, I trust this folder".
  d. Type /config and turn on "Push when actions required" (and "Push when
     Claude decides" if they like), so their phone gets notifications.
  e. Type /exit.
EOF
    pause "Ready?"
    # A handler (not ''), so Ctrl-C reaches claude but doesn't end this script
    trap ':' INT
    as_user 'cd "$HOME/projects" && "$HOME/.local/bin/claude"' || true
    trap - INT
fi

cat <<EOF

Now Remote Control starts once in the foreground:
  - answer "y" to "Enable Remote Control?"
  - $NAME opens the Claude app → Code tab, and checks "$NAME on $(hostname)"
    shows with a green dot
  - then press Ctrl-C here
EOF
pause "Ready?"
trap ':' INT
as_user 'cd "$HOME/projects" && "$HOME/.local/bin/claude" remote-control --name "$USER on $(hostname)" --spawn same-dir' || true
trap - INT

step "6. Start the service"
sudo systemctl --user -M "$NAME@" enable --now claude-rc
sleep 3
sudo systemctl --user -M "$NAME@" --no-pager status claude-rc | head -5 || true

cat <<EOF

Done. For $NAME:
  - Claude app → Code tab → "$NAME on $(hostname)" → start a new session.
    Sessions start in ~/projects (the app can't pick another folder; Claude
    can clone and work in subfolders).
  - Permission prompts appear in the app; push notifications need the app
    signed in to the same account with notifications allowed.

For you:
  - Logs:     sudo journalctl _SYSTEMD_USER_UNIT=claude-rc.service _UID=$(id -u "$NAME") -f
  - Restart:  sudo systemctl --user -M $NAME@ restart claude-rc
  - Optional: git identity / GitHub for $NAME (they can ask Claude to run
              'gh auth login --insecure-storage' and follow the device code)
  - Optional: Tailscale access, only needed for SSH or previewing dev servers
EOF

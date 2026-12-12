#!/usr/bin/env bash
# minipc/add-household-user.sh
#
# Give someone in the household an account on the dev box, for use from the
# Claude desktop app's SSH environments (New environment → SSH, host
# NAME@minipc, key left empty: Tailscale SSH needs none). The app installs
# its own Claude Code under ~/.claude/remote/ on first connect, so nothing
# else is installed here. Run on the mini PC as the admin (it calls sudo):
#
#   ~/projects/dotfiles/minipc/add-household-user.sh alex ["Alex Smith"]
#
# What it does, skipping anything already done (safe to re-run):
#   - creates the account: own private home, NOT in wheel (no sudo)
#   - requires a password: they type it themselves (an existing account
#     without a usable password gets one set too)
#   - creates ~/projects for them
#
# Outside this script: their GitHub login on the tailnet, and an "accept"
# rule in the Tailscale policy's "ssh" section letting them log in as NAME
# on tag:devbox (and no other user). They need their own Claude Pro/Max
# subscription. Don't run install.sh for them: it would start a second hooks
# server on port 6271.

set -euo pipefail

NAME="${1:-}"
FULL_NAME="${2:-$NAME}"

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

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

sudo -v

step "Account '$NAME'"
if id "$NAME" &>/dev/null; then
    echo "Already exists"
    if id -nG "$NAME" | tr ' ' '\n' | grep -qx wheel; then
        echo "WARNING: $NAME is in wheel (can sudo). Remove with: sudo gpasswd -d $NAME wheel" >&2
    fi
else
    sudo useradd -m -c "$FULL_NAME" "$NAME"
    echo "Created (not in wheel)"
fi
HOME_DIR="$(getent passwd "$NAME" | cut -d: -f6)"
sudo chmod 700 "$HOME_DIR"

step "Password"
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

step "~/projects"
sudo -iu "$NAME" mkdir -p projects
echo "Created ~$NAME/projects"

cat <<EOF

Done. For $NAME, on their own computer (with Tailscale running):
  1. Terminal check:  ssh $NAME@$DEVBOX_HOST   (should log straight in, no
     password or key; if not, check the Tailscale policy's ssh rules)
  2. Claude desktop app → New environment → SSH:
       SSH host: $NAME@$DEVBOX_HOST, port 22, SSH key: leave empty
     → pick a folder such as ~/projects → Create environment.
     First connect asks to trust the host key, then installs Claude Code
     under ~/.claude/remote/ (about 1 GB).
  3. Optional, for "Create PR": git config --global user.name/user.email and
     gh auth login --insecure-storage, in a session on the box.
EOF

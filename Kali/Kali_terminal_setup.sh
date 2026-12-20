#!/usr/bin/env bash
#
# Sets up a Kali terminal with Zinit (zsh plugin manager) + Oh My Posh (prompt).
# Run this yourself, as your normal user - do NOT run the whole script with
# sudo. The individual lines that need root (apt-get, chsh) call sudo on
# their own and will prompt you for your password when they run.
#
#   chmod +x Kali_terminal_setup.sh
#   ./Kali_terminal_setup.sh
#
# A couple of things worth knowing before you edit this file:
#   - Idempotent: every step checks "is this already done?" before doing
#     anything, so you can re-run this after a failure partway through, or to
#     pick up something added to the repo later, and it only does the work
#     that's still actually needed.
#   - Standalone: this file doesn't source anything from the rest of the repo
#     except the config files it deploys. The helper functions below also
#     appear in Mint_terminal_setup.sh and Fedora_terminal_setup.sh, so a fix
#     to one has to be made in each. That trade is deliberate - reading one
#     file top to bottom is worth more here than never repeating a function.
#     If you change a helper, grep the sibling scripts for the same name.

set -euo pipefail
# -e: stop immediately on any command that fails, instead of plowing ahead and
#     reporting [END] on a half-finished setup (which is exactly what this
#     script used to do).
# -u: treat referencing an unset variable as an error, which catches typos in
#     variable names before they turn into a confusing failure further down.
# -o pipefail: a pipeline (a | b) fails if ANY stage fails, not just the last
#     one, so a failure early in a pipe can't get silently swallowed.

# Figure out where this repo actually lives, based on where this script is,
# instead of assuming it was cloned to /opt/Terminal-Customization. This way
# the script works no matter where you checked the repo out.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# $USER isn't guaranteed to be exported (su, cron, some containers), and under
# `set -u` an unset $USER would abort the run, hence the fallback.
RUN_USER="${USER:-$(id -un)}"


# --- Refuse to run in the wrong place ----------------------------------------
if [[ $EUID -eq 0 ]]; then
    # Running the whole script as root would mean everything user-scoped below
    # (~/.zshrc, ~/.config/oh-my-posh, the font, Zinit's eventual clone) lands
    # in /root or ends up owned by root instead of you. The handful of commands
    # that genuinely need root call sudo themselves.
    #
    # Worth calling out for Kali specifically: plenty of Kali workflows run as
    # root by habit, and this is one of the places where that habit bites.
    printf '\n [x] Run this as your normal user, not with sudo. It calls sudo itself where it needs to.\n\n' >&2
    exit 1
fi

# Everything below assumes apt-get, dpkg, and Debian package names. Without
# this check, running it on Fedora gets you a confusing "apt-get: command not
# found" partway through, after it has already started changing things.
OS_ID=""
if [[ -r /etc/os-release ]]; then
    OS_ID="$(. /etc/os-release && printf '%s' "${ID:-}")"
fi
if [[ "$OS_ID" != "kali" ]]; then
    printf '\n [x] This is the Kali script, but this machine reports ID=%s.\n' "${OS_ID:-unknown}" >&2
    printf ' [x] Use the folder matching your distro (Mint/, Fedora/, macOS/) instead.\n\n' >&2
    exit 1
fi


# --- Tell you where a failed run died ----------------------------------------
# Without this, a run that dies partway through just stops, and you're left
# guessing which of the thirty-odd commands below was the one that broke.
SECTION_NUM=0
SECTION_NAME="startup"

section() {
    SECTION_NUM=$((SECTION_NUM + 1))
    SECTION_NAME="$1"
    printf '\n\n\n [%d] %s \n' "$SECTION_NUM" "$SECTION_NAME"
}

on_err() {
    # Capture the exit code on its own line, before anything else runs and
    # overwrites $?.
    local rc=$?
    local line="$1"
    local cmd="$2"
    printf '\n [x] FAILED in section %d (%s) at line %s (exit %d)\n' \
        "$SECTION_NUM" "$SECTION_NAME" "$line" "$rc" >&2
    printf ' [x] Command: %s\n' "$cmd" >&2
    printf ' [x] Nothing after this point ran. Fix the cause and re-run this script -\n' >&2
    printf ' [x] it skips whatever already succeeded.\n\n' >&2
}
trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR


# --- Helpers ------------------------------------------------------------------
# Installs a package only if dpkg doesn't already have it. `apt-get install -y`
# on an already-installed package is a no-op, but it still goes out to the
# network and prints a wall of "already the newest version" that buries
# whatever actually happened on a re-run.
#
# The status is captured into a variable rather than piped into grep: under
# `set -o pipefail`, `dpkg-query | grep -q` is a race (grep -q exits the moment
# it matches, dpkg-query then dies on SIGPIPE, and pipefail reports the whole
# pipeline as failed), which would invert this guard and reinstall packages
# that are already there. shellcheck flags it as SC2337.
apt_install() {
    local pkg="$1"
    local status
    status="$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)"
    if [[ "$status" == "install ok installed" ]]; then
        printf '   [=] %s already installed\n' "$pkg"
        return 0
    fi
    printf '   [+] installing %s\n' "$pkg"
    sudo apt-get install -y "$pkg"
}


# --- Update package lists -----------------------------------------------------
section "apt update"
sudo apt-get update


# --- Install terminal tools ---------------------------------------------------
section "Terminal tools"

# You already needed git to clone this repo, but installing it explicitly here
# means this script also works if you got the repo some other way (zip download, etc)
apt_install git

apt_install gedit
apt_install zoxide
apt_install tree

# Powers the l/la/lla/lt aliases set up below - a colorful, icon-rich ls
# replacement (https://github.com/lsd-rs/lsd)
apt_install lsd

# gawk is required by the shared Oh My Posh VPN-IP / wifi-signal segment scripts
apt_install gawk

apt_install acpi
apt_install terminator

# tmux-logging is an optional extra, left commented out on purpose. Uncomment
# these two lines (and the matching run-shell line in .tmux.conf) if you want
# tmux session logging.
#apt_install tmux
#sudo git clone https://github.com/tmux-plugins/tmux-logging /opt/tmux-logging/
#touch ~/.tmux.conf


# --- Install zsh and make it your login shell ---------------------------------
section "zsh"
apt_install zsh

# This used to be a bare `sudo chsh -s $(which zsh) $USER`, which had a nasty
# failure mode: if the zsh install above had failed, $(which zsh) came out
# empty and the command collapsed to `sudo chsh -s <username>`, setting ROOT's
# login shell to something that isn't a shell at all. chsh(1) only warns about
# an invalid shell when it's run as root, it doesn't refuse. Hence the guards.
ZSH_PATH="$(command -v zsh || true)"
if [[ -z "$ZSH_PATH" ]]; then
    printf ' [x] zsh isn'"'"'t on PATH even though it just installed - leaving your login shell alone.\n' >&2
    exit 1
fi

CURRENT_SHELL="$(getent passwd "$RUN_USER" | cut -d: -f7)"
if [[ "$CURRENT_SHELL" == "$ZSH_PATH" ]]; then
    printf '   [=] login shell is already %s\n' "$ZSH_PATH"
elif ! grep -qxF "$ZSH_PATH" /etc/shells; then
    # Non-root chsh refuses anything not listed in /etc/shells; via sudo it
    # would go through with only a warning. Better to stop and say so than to
    # quietly set a login shell the system doesn't consider valid.
    printf ' [x] %s is not listed in /etc/shells, so it is not a valid login shell here.\n' "$ZSH_PATH" >&2
    printf ' [x] Add it first:  echo %s | sudo tee -a /etc/shells\n' "$ZSH_PATH" >&2
    exit 1
else
    printf '   [+] setting login shell to %s (sudo will ask for your password)\n' "$ZSH_PATH"
    sudo chsh -s "$ZSH_PATH" "$RUN_USER"
fi


# --- Install Oh My Posh (the prompt engine) + its font -----------------------
section "Oh My Posh"
curl -s https://ohmyposh.dev/install.sh | bash -s
export PATH="$HOME/.local/bin:$PATH"

section "FiraCode Nerd Font Mono"
oh-my-posh font install FiraCode

# --- Deploy the shared prompt config + its helper scripts --------------------
section "Shared Oh My Posh config"
mkdir -p ~/.config/oh-my-posh/scripts
cp "$REPO_ROOT/shared/omp/terminal-customization.omp.json" ~/.config/oh-my-posh/
cp "$REPO_ROOT/shared/omp/scripts/"*.sh ~/.config/oh-my-posh/scripts/
chmod +x ~/.config/oh-my-posh/scripts/*.sh

# --- Deploy your .zshrc and .tmux.conf ---------------------------------------
section "Dotfiles"
cp "$REPO_ROOT/Kali/.zshrc" ~/.zshrc
cp "$REPO_ROOT/Kali/.tmux.conf" ~/.tmux.conf

# Zinit itself isn't installed here - it clones and bootstraps itself
# automatically the first time .zshrc gets sourced (see the top of Kali/.zshrc).

# A scratch folder for lab work, in case you don't already have one.
mkdir -p ~/Hacking

printf '\n\n\n Open a new terminal (or run: exec zsh) to load the new shell \n'
printf '\n\n\n\n\n\n [END] \n\n\n\n\n\n'

#!/usr/bin/env bash
#
# Sets up a macOS terminal with Zinit (zsh plugin manager) + Oh My Posh (prompt).
# Run this yourself, as your normal user - do NOT run the whole script with
# sudo. Homebrew and chsh prompt for your password on their own when they
# actually need it.
#
#   chmod +x macOS_terminal_setup.sh
#   ./macOS_terminal_setup.sh
#
# A couple of things worth knowing before you edit this file:
#   - Idempotent: every step checks "is this already done?" before doing
#     anything, so you can re-run this after a failure partway through (which
#     matters more here than on the Linux scripts - the Homebrew installer can
#     bail out partway waiting on an Xcode CLT dialog) and it only does the
#     work that's still actually needed.
#   - Standalone: this file doesn't source anything from the rest of the repo
#     except the config files it deploys. The helper functions below also
#     appear in the three Linux setup scripts, so a fix to one has to be made
#     in each. That trade is deliberate - reading one file top to bottom is
#     worth more here than never repeating a function.
#   - Not verified on real hardware. There's no Mac in the environment this
#     was written in, so this script is reasoned from Apple's and Homebrew's
#     documented behavior. Treat the first run as a test run.

set -euo pipefail
# -e: stop immediately on any command that fails, instead of plowing ahead and
#     reporting [END] on a half-finished setup.
# -u: treat referencing an unset variable as an error, which catches typos in
#     variable names before they turn into a confusing failure further down.
# -o pipefail: a pipeline (a | b) fails if ANY stage fails, not just the last
#     one, so a failure early in a pipe can't get silently swallowed.

# Figure out where this repo actually lives, based on where this script is,
# instead of assuming a fixed clone location. This way the script works no
# matter where you checked the repo out.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# $USER isn't guaranteed to be exported (su, cron, some containers), and under
# `set -u` an unset $USER would abort the run, hence the fallback.
RUN_USER="${USER:-$(id -un)}"


# --- Refuse to run in the wrong place ----------------------------------------
if [[ $EUID -eq 0 ]]; then
    # Homebrew itself refuses to run as root, and everything user-scoped below
    # (~/.zshrc, ~/.config/oh-my-posh, the font) would land in /var/root.
    printf '\n [x] Run this as your normal user, not with sudo. It calls sudo itself where it needs to.\n\n' >&2
    exit 1
fi

# Everything below assumes brew, dscl, and macOS paths.
if [[ "$(uname -s)" != "Darwin" ]]; then
    printf '\n [x] This is the macOS script, but this machine reports %s.\n' "$(uname -s)" >&2
    printf ' [x] Use the folder matching your distro (Kali/, Mint/, Fedora/) instead.\n\n' >&2
    exit 1
fi


# --- Tell you where a failed run died ----------------------------------------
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
# Installs a formula only if brew doesn't already have it. `brew install` on an
# already-installed formula isn't harmful, but it's slow and noisy, and on a
# re-run it buries whatever actually happened.
brew_install() {
    local formula="$1"
    if brew list --formula --versions "$formula" >/dev/null 2>&1; then
        printf '   [=] %s already installed\n' "$formula"
        return 0
    fi
    printf '   [+] installing %s\n' "$formula"
    brew install "$formula"
}

# Same thing for casks (GUI apps), which brew tracks separately from formulae.
brew_install_cask() {
    local cask="$1"
    if brew list --cask --versions "$cask" >/dev/null 2>&1; then
        printf '   [=] %s already installed\n' "$cask"
        return 0
    fi
    printf '   [+] installing %s\n' "$cask"
    brew install --cask "$cask"
}


# Copies a file from the repo into place without ever silently destroying one
# you've edited. Three outcomes, each of them reported:
#   - target is byte-identical to the repo copy -> left alone
#   - target differs                            -> copied to
#                                                  <target>.bak.<timestamp>,
#                                                  then replaced
#   - target doesn't exist yet                  -> just deployed
#
# This used to be a bare `cp`. If you'd tweaked an alias in ~/.zshrc, the next
# setup or manual_update run overwrote it with no warning and no way back -
# and since manual_update.sh is meant to be run routinely, that's a file people
# lose edits to repeatedly rather than once.
deploy_file() {
    local src="$1"
    local dest="$2"

    if [[ ! -f "$src" ]]; then
        printf ' [x] Missing repo file: %s\n' "$src" >&2
        return 1
    fi

    if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
        printf '   [=] %s already matches the repo copy\n' "$dest"
        return 0
    fi

    if [[ -f "$dest" ]]; then
        # Declared then assigned, so a failing date can't hide behind `local`.
        local backup
        backup="${dest}.bak.$(date +%Y%m%d-%H%M%S)"
        cp -p "$dest" "$backup"
        printf '   [!] %s differs from the repo copy\n' "$dest"
        printf '       backed up -> %s\n' "$backup"
    fi

    cp "$src" "$dest"
    printf '   [+] deployed %s\n' "$dest"
}

# --- Install Homebrew, if it's not already here ------------------------------
section "Homebrew"
if ! command -v brew >/dev/null 2>&1 \
    && [[ ! -x /opt/homebrew/bin/brew ]] && [[ ! -x /usr/local/bin/brew ]]; then
    # Homebrew itself needs the Xcode Command Line Tools. If they're not
    # already on this Mac, the installer below pops up a GUI dialog to install
    # them that this script can't click through for you - finish that dialog,
    # then just re-run this script and it'll pick up where it left off.
    printf '   [+] installing Homebrew\n'
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
else
    printf '   [=] Homebrew already installed\n'
fi

# Homebrew installs to /opt/homebrew on Apple Silicon and /usr/local on
# Intel. Load whichever one actually exists so the rest of this script (and
# this same shell session) can see `brew` right away, not just future shells.
if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
else
    printf '\n\n\n Homebrew still isn'"'"'t on PATH - finish the Xcode Command Line Tools install if it prompted you, then re-run this script.\n\n\n' >&2
    exit 1
fi

# --- Update Homebrew ----------------------------------------------------------
section "brew update"
brew update

# --- Install terminal tools --------------------------------------------------
section "Terminal tools"

# You already needed git to clone this repo, but installing it explicitly here
# means this script also works if you got the repo some other way (zip download, etc)
brew_install git

brew_install zoxide
brew_install tree

# Powers the l/la/lla/lt aliases set up below - a colorful, icon-rich ls
# replacement (https://github.com/lsd-rs/lsd)
brew_install lsd

brew_install_cask iterm2

# No gawk here on purpose: the shared VPN-IP / wifi-signal segment scripts
# only use plain field-splitting and pattern matching, nothing GNU-specific,
# so macOS's built-in BSD awk already covers what they need.

# --- Make sure you're on zsh --------------------------------------------------
# macOS has shipped zsh as the default login shell since Catalina, already
# at /bin/zsh - no install needed. This just covers anyone who switched back
# to bash at some point.
section "Default shell - zsh"
ZSH_PATH="/bin/zsh"
if [[ ! -x "$ZSH_PATH" ]]; then
    printf ' [x] %s does not exist on this Mac, which should not be possible on Catalina or newer.\n' "$ZSH_PATH" >&2
    exit 1
fi

# macOS has no getent; the login shell lives in Directory Services, so dscl is
# the way to read it. Checking first means a re-run doesn't prompt you for your
# password just to set the shell it's already set to.
CURRENT_SHELL="$(dscl . -read "/Users/$RUN_USER" UserShell 2>/dev/null | awk '{print $2}')"
if [[ "$CURRENT_SHELL" == "$ZSH_PATH" ]]; then
    printf '   [=] login shell is already %s\n' "$ZSH_PATH"
else
    printf '   [+] setting login shell to %s (sudo will ask for your password)\n' "$ZSH_PATH"
    sudo chsh -s "$ZSH_PATH" "$RUN_USER"
fi


# --- Install Oh My Posh (the prompt engine) + its font -----------------------
# Homebrew is Oh My Posh's own documented macOS install route, which is why
# this side doesn't need the download-and-verify dance the Linux scripts do -
# brew verifies what it downloads.
section "Oh My Posh"
brew_install jandedobbeleer/oh-my-posh/oh-my-posh

section "FiraCode Nerd Font Mono"
# Only installed when it's actually missing. `oh-my-posh font install`
# re-downloads the entire Nerd Font archive every time it runs, which is a lot
# of bandwidth for a font that changes maybe twice a year. macOS has no
# fc-list, so this checks the user font directory oh-my-posh installs into.
if compgen -G "$HOME/Library/Fonts/FiraCodeNerdFontMono-*" >/dev/null; then
    printf '   [=] FiraCode Nerd Font Mono already installed\n'
else
    printf '   [+] installing FiraCode Nerd Font Mono\n'
    oh-my-posh font install FiraCode
fi

# --- Deploy the shared prompt config + its helper scripts --------------------
section "Shared Oh My Posh config"
mkdir -p "$HOME/.config/oh-my-posh/scripts"
deploy_file "$REPO_ROOT/shared/omp/terminal-customization.omp.json" \
            "$HOME/.config/oh-my-posh/terminal-customization.omp.json"
for segment_script in "$REPO_ROOT/shared/omp/scripts/"*.sh; do
    deploy_file "$segment_script" "$HOME/.config/oh-my-posh/scripts/$(basename "$segment_script")"
done
# The repo copies are mode 644 - git isn't tracking them as executable - but
# oh-my-posh runs them through `sh -c`, so they need the execute bit here.
chmod +x "$HOME"/.config/oh-my-posh/scripts/*.sh

# --- Deploy your .zshrc and .tmux.conf ---------------------------------------
section "Dotfiles"
deploy_file "$REPO_ROOT/macOS/.zshrc" "$HOME/.zshrc"
deploy_file "$REPO_ROOT/macOS/.tmux.conf" "$HOME/.tmux.conf"

# Zinit itself isn't installed here - it clones and bootstraps itself
# automatically the first time .zshrc gets sourced (see the top of macOS/.zshrc).

printf '\n\n\n Open a new terminal (or run: exec zsh) to load the new shell \n'
printf '\n\n\n\n\n\n [END] \n\n\n\n\n\n'

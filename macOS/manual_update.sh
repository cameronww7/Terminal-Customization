#!/usr/bin/env bash
#
# Re-pulls this repo and re-syncs everything it installed: Zinit and its
# plugins, Oh My Posh itself, the Nerd Font, your .zshrc, your .tmux.conf, and
# the shared Oh My Posh config. Run as your normal user - do NOT run this with
# sudo.
#
#   chmod +x manual_update.sh
#   ./manual_update.sh
#
# For what this covers versus what it deliberately leaves alone, and for
# running it on a schedule, see ../UPDATING.md.
#
# Like the setup script, this is idempotent and standalone: the helpers below
# are duplicated from macOS_terminal_setup.sh on purpose. If you change one,
# grep for the same name in the other.
#
# Not verified on real hardware - there's no Mac in the environment this was
# written in.

set -euo pipefail
# -e: stop immediately on any command that fails, instead of carrying on and
#     reporting success after half the update didn't happen.
# -u: treat referencing an unset variable as an error.
# -o pipefail: a pipeline fails if ANY stage fails, not just the last one.

# Figure out where this repo actually lives, based on where this script is,
# instead of assuming a fixed clone location.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"


# --- Refuse to run in the wrong place ----------------------------------------
if [[ $EUID -eq 0 ]]; then
    printf '\n [x] Run this as your normal user, not with sudo - Homebrew refuses to run as root, and everything else it updates lives in your $HOME.\n\n' >&2
    exit 1
fi


# --- Tell you where a failed run died ----------------------------------------
SECTION_NUM=0
SECTION_NAME="startup"

section() {
    SECTION_NUM=$((SECTION_NUM + 1))
    SECTION_NAME="$1"
    printf '\n [%d] %s \n' "$SECTION_NUM" "$SECTION_NAME"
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
    printf ' [x] Nothing after this point ran. This script is safe to re-run.\n\n' >&2
}
trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR


# --- Helpers ------------------------------------------------------------------
# Copies a file from the repo into place without ever silently destroying one
# you've edited. Three outcomes, each of them reported:
#   - target is byte-identical to the repo copy -> left alone
#   - target differs                            -> copied to
#                                                  <target>.bak.<timestamp>,
#                                                  then replaced
#   - target doesn't exist yet                  -> just deployed
#
# This matters more here than in the setup script: this one is meant to be run
# routinely, so a bare `cp` meant losing the same edits over and over.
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


# --- Load Homebrew ------------------------------------------------------------
# Apple Silicon installs to /opt/homebrew, Intel to /usr/local - probe for
# whichever exists rather than hardcoding one.
if [[ -x /opt/homebrew/bin/brew ]]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
    eval "$(/usr/local/bin/brew shellenv)"
else
    printf '\n [x] Homebrew isn'"'"'t installed - run macOS_terminal_setup.sh first.\n\n' >&2
    exit 1
fi


# --- Update this repo ---------------------------------------------------------
section "Terminal-Customization"
# If the repo was cloned with `sudo git clone`, every file in it is owned by
# root and the pull below fails with a permission error. Catching that here
# means one clear message instead of git's.
if [[ ! -w "$REPO_ROOT/.git" ]]; then
    printf ' [x] %s is not writable by you, so git can'"'"'t update it.\n' "$REPO_ROOT" >&2
    printf ' [x] That happens when the repo was cloned with sudo. Fix it once with:\n' >&2
    printf ' [x]   sudo chown -R "$USER" %s\n\n' "$REPO_ROOT" >&2
    exit 1
fi
git -C "$REPO_ROOT" fetch -a
# --ff-only so a local commit or a diverged branch stops here with a clear
# message instead of dropping you into a merge you didn't ask for.
git -C "$REPO_ROOT" pull --ff-only


# --- Re-sync your dotfiles and the shared prompt config -----------------------
# Deliberately before the Zinit update below, not after. The plugin list lives
# in .zshrc, so updating plugins first and copying the new .zshrc second meant
# a newly added plugin didn't get installed until the run AFTER next.
section "Dotfiles and prompt config"
mkdir -p "$HOME/.config/oh-my-posh/scripts"
deploy_file "$REPO_ROOT/macOS/.zshrc" "$HOME/.zshrc"
deploy_file "$REPO_ROOT/macOS/.tmux.conf" "$HOME/.tmux.conf"
deploy_file "$REPO_ROOT/shared/omp/terminal-customization.omp.json" \
            "$HOME/.config/oh-my-posh/terminal-customization.omp.json"
for segment_script in "$REPO_ROOT/shared/omp/scripts/"*.sh; do
    deploy_file "$segment_script" "$HOME/.config/oh-my-posh/scripts/$(basename "$segment_script")"
done
chmod +x "$HOME"/.config/oh-my-posh/scripts/*.sh


# --- Update Zinit itself and every plugin it manages --------------------------
# `zinit` is a zsh function defined inside .zshrc, not a real standalone
# command - it doesn't exist in this bash script's environment. Running it
# through `zsh -ic` opens an interactive zsh, which sources .zshrc (loading
# zinit) before running the update commands.
section "Zinit plugins"
zsh -ic "zinit self-update && zinit update --all"


# --- Update Oh My Posh and its font -------------------------------------------
# Homebrew is Oh My Posh's own documented macOS route for both installing and
# updating, so this side doesn't need the download-and-verify helper the Linux
# update scripts carry - brew verifies what it downloads.
section "Oh My Posh"
brew update
brew upgrade oh-my-posh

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


printf '\n Open a new terminal (or run: exec zsh) to load the updated shell \n'

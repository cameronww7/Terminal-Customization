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
# are duplicated from Fedora_terminal_setup.sh on purpose. If you change one,
# grep for the same name in the other.

set -euo pipefail
# -e: stop immediately on any command that fails, instead of carrying on and
#     reporting success after half the update didn't happen.
# -u: treat referencing an unset variable as an error.
# -o pipefail: a pipeline fails if ANY stage fails, not just the last one.

# Figure out where this repo actually lives, based on where this script is,
# instead of assuming it was cloned to /opt/Terminal-Customization.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"


# --- Refuse to run in the wrong place ----------------------------------------
if [[ $EUID -eq 0 ]]; then
    printf '\n [x] Run this as your normal user, not with sudo - everything it updates lives in your $HOME.\n\n' >&2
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

# Every fetch below goes through these. Defined once and expanded at each call
# site so there's one place to change the retry policy. -f matters more than it
# looks: without it curl happily writes an HTML error page to disk and exits 0,
# which is how a 404 turns into a "successful" install of a broken file.
CURL_OPTS=(-fsSL --retry 3 --retry-delay 2 --retry-connrefused --connect-timeout 15 --max-time 300)

# Anything downloaded mid-run lands in here, and the EXIT trap removes it
# whether the run finishes, fails, or gets Ctrl-C'd. Both lines are at the top
# level on purpose - creating or registering this inside a function or a $( )
# subshell is how cleanup handlers end up silently never firing.
TMP_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# Downloads oh-my-posh and verifies it against the checksum its own release
# publishes, BEFORE making it executable. Identical to the copy in
# Fedora_terminal_setup.sh - see that file for the full reasoning on why this
# doesn't use the vendor's curl-pipe-bash installer.
#
# Note this is used instead of `oh-my-posh upgrade`, which does exist. That
# subcommand self-downloads a replacement binary from the CDN with no checksum
# check, which would quietly undo the verification the setup script bothers to
# do. One mechanism, used everywhere, beats two with different trust levels.
install_oh_my_posh() {
    local arch
    case "$(uname -m)" in
        x86_64)        arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv*)         arch="arm"   ;;
        *)
            printf ' [x] No oh-my-posh build is published for %s.\n' "$(uname -m)" >&2
            return 1
            ;;
    esac

    # Declared and assigned separately, not `local version="$(...)"`: `local`
    # is itself a command, so it swallows the exit status of the substitution
    # and a failed curl here would sail straight past `set -e`.
    local version
    version="$(curl "${CURL_OPTS[@]}" https://cdn.ohmyposh.dev/releases/latest/version.txt)"
    # version.txt already carries the leading "v" (e.g. "v33.4.2"). Don't add a
    # second one - ".../download/vv33.4.2/..." is a 404.
    if [[ -z "$version" ]]; then
        printf ' [x] Could not resolve the latest oh-my-posh version.\n' >&2
        return 1
    fi

    # Find an existing install by looking where it would actually be, not just
    # by asking PATH. This matters: when run from a timer or a login shell
    # where ~/.local/bin isn't on PATH, a PATH-only check reports "not
    # installed" every single time and re-downloads 14MB on each run.
    local install_dir="$HOME/.local/bin"
    [[ -d "$HOME/bin" ]] && install_dir="$HOME/bin"

    local existing=""
    if command -v oh-my-posh >/dev/null 2>&1; then
        existing="$(command -v oh-my-posh)"
    elif [[ -x "$HOME/bin/oh-my-posh" ]]; then
        existing="$HOME/bin/oh-my-posh"
    elif [[ -x "$HOME/.local/bin/oh-my-posh" ]]; then
        existing="$HOME/.local/bin/oh-my-posh"
    fi
    # Replace it where it already lives, so an install in ~/bin doesn't end up
    # shadowed by a second copy in ~/.local/bin.
    [[ -n "$existing" ]] && install_dir="$(dirname "$existing")"

    # Compares the installed *version*, not mere existence. A presence-only
    # check would make every future release a silent no-op, which is how this
    # drifts while looking healthy - this script went months without updating
    # oh-my-posh at all, and the machine it was written on was three majors
    # behind as a result.
    local current=""
    [[ -n "$existing" ]] && current="$("$existing" --version 2>/dev/null || true)"
    if [[ "v$current" == "$version" ]]; then
        printf '   [=] oh-my-posh %s already up to date\n' "$current"
        return 0
    fi

    mkdir -p "$install_dir"

    if [[ ! -w "$install_dir" ]]; then
        printf ' [x] %s is not writable, so oh-my-posh can'"'"'t be updated in place.\n' "$install_dir" >&2
        return 1
    fi

    local asset="posh-linux-${arch}"
    local base="https://github.com/JanDeDobbeleer/oh-my-posh/releases/download/${version}"

    if [[ -n "$current" ]]; then
        printf '   [+] updating oh-my-posh %s -> %s\n' "$current" "${version#v}"
    else
        printf '   [+] installing oh-my-posh %s\n' "${version#v}"
    fi

    curl "${CURL_OPTS[@]}" -o "$TMP_DIR/$asset" "$base/$asset"
    curl "${CURL_OPTS[@]}" -o "$TMP_DIR/checksums.txt" "$base/checksums.txt"

    # Exact field match rather than a grep pattern: "posh-linux-arm" is a
    # prefix of "posh-linux-arm64", so a loose match would happily verify the
    # wrong file on 32-bit ARM.
    local expected
    expected="$(awk -v want="$asset" '$2 == want { print $1 }' "$TMP_DIR/checksums.txt")"
    local actual
    actual="$(sha256sum "$TMP_DIR/$asset" | awk '{ print $1 }')"

    if [[ -z "$expected" ]]; then
        printf ' [x] %s has no entry in the release checksums - refusing to install it.\n' "$asset" >&2
        return 1
    fi
    if [[ "$expected" != "$actual" ]]; then
        printf ' [x] Checksum mismatch for %s - refusing to install it.\n' "$asset" >&2
        printf ' [x]   expected %s\n' "$expected" >&2
        printf ' [x]   got      %s\n' "$actual" >&2
        return 1
    fi

    # Only now, after the checksum matched, does this become an executable on
    # your PATH.
    install -m 0755 "$TMP_DIR/$asset" "$install_dir/oh-my-posh"
    printf '   [+] verified and installed to %s/oh-my-posh\n' "$install_dir"

    export PATH="$install_dir:$PATH"
}


# --- Update this repo ---------------------------------------------------------
section "Terminal-Customization"
# If the repo was cloned with `sudo git clone` (which this repo's READMEs used
# to tell you to do), every file in it is owned by root and the pull below
# fails with a permission error. Catching that here means one clear message
# instead of git's.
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
deploy_file "$REPO_ROOT/Fedora/.zshrc" "$HOME/.zshrc"
deploy_file "$REPO_ROOT/Fedora/.tmux.conf" "$HOME/.tmux.conf"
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
if ! command -v zsh >/dev/null 2>&1; then
    printf ' [x] zsh is not installed - run Fedora_terminal_setup.sh first.\n' >&2
    exit 1
fi
zsh -ic "zinit self-update && zinit update --all"


# --- Update Oh My Posh and its font -------------------------------------------
section "Oh My Posh"
install_oh_my_posh

section "FiraCode Nerd Font Mono"
# Only installed when it's actually missing. `oh-my-posh font install`
# re-downloads the entire Nerd Font archive every time it runs, which is a lot
# of bandwidth for a font that changes maybe twice a year. fc-list is the
# authoritative check - it reports what fontconfig can really see, rather than
# whether some directory happens to exist.
#
# Captured into a variable instead of piped into grep -q: under `set -o
# pipefail` that pipeline is a race (shellcheck SC2337).
if command -v fc-list >/dev/null 2>&1; then
    FONT_FAMILIES="$(fc-list : family 2>/dev/null || true)"
else
    FONT_FAMILIES=""
fi
if [[ "$FONT_FAMILIES" == *"FiraCode Nerd Font Mono"* ]]; then
    printf '   [=] FiraCode Nerd Font Mono already installed\n'
else
    printf '   [+] installing FiraCode Nerd Font Mono\n'
    oh-my-posh font install FiraCode
fi


printf '\n Open a new terminal (or run: exec zsh) to load the updated shell \n'

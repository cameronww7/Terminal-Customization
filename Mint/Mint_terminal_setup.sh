#!/usr/bin/env bash
#
# Sets up a Mint terminal with Zinit (zsh plugin manager) + Oh My Posh (prompt).
# Run this yourself, as your normal user - do NOT run the whole script with
# sudo. The individual lines that need root (apt-get, chsh) call sudo on
# their own and will prompt you for your password when they run.
#
#   chmod +x Mint_terminal_setup.sh
#   ./Mint_terminal_setup.sh
#
# A couple of things worth knowing before you edit this file:
#   - Idempotent: every step checks "is this already done?" before doing
#     anything, so you can re-run this after a failure partway through, or to
#     pick up something added to the repo later, and it only does the work
#     that's still actually needed.
#   - Standalone: this file doesn't source anything from the rest of the repo
#     except the config files it deploys. The helper functions below also
#     appear in Kali_terminal_setup.sh and Fedora_terminal_setup.sh, so a fix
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
    printf '\n [x] Run this as your normal user, not with sudo. It calls sudo itself where it needs to.\n\n' >&2
    exit 1
fi

# Everything below assumes apt-get, dpkg, and Debian/Ubuntu package names.
# Without this check, running it on Fedora gets you a confusing "apt-get:
# command not found" partway through, after it has already started changing
# things. Plain Ubuntu is accepted as well as Mint itself - Mint is built on
# Ubuntu and the package set below is identical on both.
OS_ID=""
if [[ -r /etc/os-release ]]; then
    OS_ID="$(. /etc/os-release && printf '%s' "${ID:-}")"
fi
if [[ "$OS_ID" != "linuxmint" && "$OS_ID" != "ubuntu" ]]; then
    printf '\n [x] This is the Mint script, but this machine reports ID=%s.\n' "${OS_ID:-unknown}" >&2
    printf ' [x] Use the folder matching your distro (Kali/, Fedora/, macOS/) instead.\n\n' >&2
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

# Installs lsd, falling back to the vendor's own .deb when apt can't provide it.
#
# Why this is special-cased only on Mint: lsd is in Ubuntu 24.04's archive
# (Mint 22) but is NOT in 22.04's (Mint 21.x). That isn't a guess - a real
# 22.04 container can't resolve `apt-get install lsd` at all, while every
# other package this script installs resolves fine. Debian has it, so Kali
# doesn't need this. Since the l/la/lla/lt aliases in .zshrc all depend on
# lsd, the alternative was leaving Mint 21 users with four broken aliases and
# a setup run that failed halfway.
#
# Being straight about the trust level, because it's lower than everything
# else in this script: lsd publishes no checksums.txt, no .sig, nothing - only
# the .deb files themselves (checked against its GitHub releases API). So
# unlike the oh-my-posh download below, this can't be checksum-verified
# before install. It's a first-party artifact fetched over TLS from the
# project's own release, and that is the whole of the guarantee. If you'd
# rather not take it, drop the fallback and lose the four aliases on Mint 21.
install_lsd() {
    local status
    status="$(dpkg-query -W -f='${Status}' lsd 2>/dev/null || true)"
    if [[ "$status" == "install ok installed" ]]; then
        printf '   [=] lsd already installed\n'
        return 0
    fi

    # Prefer apt wherever it's actually available - that's the maintained,
    # archive-signed route, and on Mint 22+ it just works.
    local candidate
    candidate="$(apt-cache policy lsd 2>/dev/null | awk '/Candidate:/ { print $2 }')"
    if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
        printf '   [+] installing lsd %s (apt)\n' "$candidate"
        sudo apt-get install -y lsd
        return 0
    fi

    printf '   [!] lsd is not in this release'"'"'s archive (expected on Mint 21.x / Ubuntu 22.04)\n'

    local arch
    case "$(dpkg --print-architecture)" in
        amd64) arch="amd64" ;;
        arm64) arch="arm64" ;;
        i386)  arch="i686"  ;;
        *)
            printf ' [x] lsd publishes no .deb for %s - skipping it.\n' "$(dpkg --print-architecture)" >&2
            printf ' [x] The l/la/lla/lt aliases will not work until you install lsd yourself.\n' >&2
            return 1
            ;;
    esac

    # Note the lack of `exit` in the awk program, which is not an oversight.
    # `curl ... | awk '/x/ { print; exit }'` makes awk close the pipe as soon as
    # it matches, curl then fails writing to it with error 23, and `set -o
    # pipefail` turns that into a failed run. This is the same early-exit pipe
    # race shellcheck reports as SC2337 for `grep -q`, except nothing warns
    # about the awk spelling of it. So: match once, keep reading to EOF.
    local tag
    tag="$(curl "${CURL_OPTS[@]}" https://api.github.com/repos/lsd-rs/lsd/releases/latest \
           | awk -F'"' '/"tag_name":/ && !seen { print $4; seen = 1 }')"
    if [[ -z "$tag" ]]; then
        printf ' [x] Could not resolve the latest lsd release.\n' >&2
        return 1
    fi

    # The tag carries a leading "v" but the .deb filename doesn't.
    local deb="lsd_${tag#v}_${arch}.deb"
    printf '   [+] installing lsd %s (vendor .deb)\n' "${tag#v}"
    curl "${CURL_OPTS[@]}" -o "$TMP_DIR/$deb" \
        "https://github.com/lsd-rs/lsd/releases/download/${tag}/${deb}"

    # apt-get rather than `dpkg -i` so dependencies get resolved instead of
    # leaving a half-configured package behind.
    sudo apt-get install -y "$TMP_DIR/$deb"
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
# publishes, BEFORE making it executable.
#
# Oh My Posh's documented Linux install route is:
#
#     curl -s https://ohmyposh.dev/install.sh | bash -s
#
# This script deliberately doesn't use it, for two reasons that were checked
# rather than assumed. First, that installer does no verification of any kind -
# read it and you'll find it curls posh-linux-$arch straight to disk, chmod
# +x's it, and never looks at a checksum or a signature. Second, piping a
# remote script into a shell means the code you reviewed and the code that runs
# are never guaranteed to be the same file. Linux-System-Setup (the sibling
# repo that clones this one) pipes nothing into a shell, and this keeps the two
# consistent.
#
# What it costs: this is ~30 lines instead of one, and it has to know the
# release asset naming. What it buys: the artifacts are the same first-party
# files from the same GitHub release, and a corrupted or substituted download
# is caught before anything executes.
#
# Worth being precise about the limit of this check: it verifies the binary
# against the release's own checksums.txt, both fetched over TLS from GitHub.
# It does not independently verify who produced that manifest. The release also
# ships checksums.txt.sig for that, which would need cosign and a pinned
# identity; that's a bigger dependency than this script wants to carry.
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
    # by asking PATH. This matters: on a fresh box ~/.local/bin usually isn't
    # on PATH yet (the same gap the deployed .zshrc fixes), so a PATH-only
    # check reports "not installed" on every single run and re-downloads 14MB
    # each time. Caught by running the setup script twice in a container and
    # noticing this was the one step that never said "already installed".
    #
    # Default target mirrors oh-my-posh's own installer precedence: ~/bin if
    # you already have one, otherwise ~/.local/bin.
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
    # Replace it wherever it already lives, so an install in ~/bin doesn't end
    # up shadowed by a second copy in ~/.local/bin.
    [[ -n "$existing" ]] && install_dir="$(dirname "$existing")"

    # The guard compares the installed *version*, not mere existence. A
    # presence-only check would make every future release a silent no-op,
    # which is how an install drifts years behind while looking healthy.
    local current=""
    [[ -n "$existing" ]] && current="$("$existing" --version 2>/dev/null || true)"
    if [[ "v$current" == "$version" ]]; then
        printf '   [=] oh-my-posh %s already installed\n' "$current"
        return 0
    fi

    mkdir -p "$install_dir"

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
    # your PATH. install(1) sets the mode as it copies, so there's never a
    # moment where an unverified file is sitting there executable.
    install -m 0755 "$TMP_DIR/$asset" "$install_dir/oh-my-posh"
    printf '   [+] verified and installed to %s/oh-my-posh\n' "$install_dir"

    # Make it visible to the rest of this run (the font install below needs it).
    export PATH="$install_dir:$PATH"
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
# replacement (https://github.com/lsd-rs/lsd). Not a plain apt_install: see
# install_lsd() above for why Mint needs a fallback and Kali doesn't.
install_lsd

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
# See install_oh_my_posh() above for why this doesn't use the vendor's
# curl-pipe-bash one-liner. One practical side benefit: the vendor installer
# needs unzip and realpath present (it downloads a themes.zip this repo never
# uses), and a run on a clean Ubuntu container died on exactly that. Fetching
# just the binary has no such dependency.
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
deploy_file "$REPO_ROOT/Mint/.zshrc" "$HOME/.zshrc"
deploy_file "$REPO_ROOT/Mint/.tmux.conf" "$HOME/.tmux.conf"

# Zinit itself isn't installed here - it clones and bootstraps itself
# automatically the first time .zshrc gets sourced (see the top of Mint/.zshrc).

printf '\n\n\n Open a new terminal (or run: exec zsh) to load the new shell \n'
printf '\n\n\n\n\n\n [END] \n\n\n\n\n\n'

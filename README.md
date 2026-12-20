# 💀 Terminal-Customization

My personal terminal setup. It gets you the same fast, glyph-rich, git-aware prompt whether you're on Kali, Mint, Fedora, macOS, or Windows, plus a handful of quality-of-life plugins on the zsh side.

![Shell](https://img.shields.io/badge/shell-zsh-89e051?style=flat-square&logo=gnu-bash&logoColor=white)
![Prompt](https://img.shields.io/badge/prompt-oh--my--posh-3EC669?style=flat-square)
![Plugins](https://img.shields.io/badge/plugin%20manager-zinit-orange?style=flat-square)
![Font](https://img.shields.io/badge/font-FiraCode%20Nerd%20Font-blueviolet?style=flat-square)
![License](https://img.shields.io/badge/license-MIT-brightgreen?style=flat-square)

## Pick your OS

| Target | What it is | Setup guide |
|---|---|---|
| 🐉 Kali | Zsh + Zinit + Oh My Posh, tuned for a pentest box | [`Kali/README.MD`](Kali/README.MD) |
| 🌱 Mint | Same stack, tuned for a daily-driver desktop | [`Mint/README.MD`](Mint/README.MD) |
| 🎩 Fedora | Same stack again, built with `dnf` from the shared core | [`Fedora/README.MD`](Fedora/README.MD) |
| 🍎 macOS | Same stack again, built with `brew` from the shared core | [`macOS/README.MD`](macOS/README.MD) |
| 🪟 Windows | Native PowerShell + Oh My Posh, no zsh needed | [`Windows/README.md`](Windows/README.md) |

All five end up rendering basically the same prompt. Under the hood, Kali/Mint/Fedora/macOS all point at one shared config file, so if you jump between machines the muscle memory carries over. See [`shared/README.md`](shared/README.md) for how that's wired up.

## What you actually get

- **One prompt everywhere.** [Oh My Posh](https://ohmyposh.dev/) renders a black-and-neon-green prompt (yeah, kind of a Matrix vibe) showing your OS, user, current path, git status, exit code, battery, and the time.
- **`TryHard3r`.** A little nameplate on the left of every prompt. It's a nod to why this repo exists in the first place, so I left it in.
- **VPN awareness on Linux and macOS.** A segment on the right shows your VPN IP (Linux) or connected VPN profile/tunnel IP (macOS) the second a VPN comes up, and disappears entirely when you're not connected to one.
- **Network status on Linux and macOS.** Shows your wifi signal strength (Linux) or SSID (macOS) when you're on wifi, `WIRED` when you're plugged in over ethernet, and `--` when there's nothing to report.
- **Distro-correct OS icons.** Fedora shows its own blue icon, Kali shows its own icon, Mint shows its own leaf, macOS shows a grey Apple glyph, and anything else falls back to a plain clover. This works correctly even under WSL, where a lot of prompt themes get it wrong (more on that in `shared/README.md` if you're curious why).
- **Fast, modern zsh everywhere but Windows.** [Zinit](https://github.com/zdharma-continuum/zinit) loads `zsh-autosuggestions` (ghost-text completion from your history) and `fast-syntax-highlighting` (colors commands as you type), without any of the overhead Oh My Zsh used to add. `zoxide` gives you `z <fuzzy-dir-name>` so you don't have to remember full paths anymore.
- **One config to change, not five.** Edit the prompt once in [`shared/`](shared/README.md) and Kali, Mint, Fedora, and macOS all pick it up next time you update.

## How the pieces fit together

```
                            shared/omp/*.omp.json
                            (the one config that matters)
                                       |
                +-----------+-----------+-----------+
                |           |           |           |
           Kali/.zshrc  Mint/.zshrc  Fedora/.zshrc  macOS/.zshrc
                |           |           |           |
                +---- Zinit + Oh My Posh, same plugins --+

                    Windows/terminal-customization.omp.json
                    a hand-maintained copy, since PowerShell
                    can't read the Unix config live
```

Kali, Mint, Fedora, and macOS each have their own `.zshrc` (different package managers, different install scripts), but they all load the exact same Zinit plugins and point at the exact same prompt config. Windows can't share that file directly, so it keeps its own copy that has to be updated by hand when the shared one changes.

## Getting started

Every Kali/Mint/Fedora install works the same way, just swap in your OS folder:

```bash
# Hand /opt to yourself once, instead of cloning into it as root. A clone made
# with `sudo git clone` is owned by root, and `manual_update.sh` then can't
# `git pull` it - which is a confusing permission error months later rather
# than an obvious one now. This is also exactly what Linux-System-Setup does
# to /opt, so the two repos agree.
sudo install -d -m 2775 -o "$USER" -g "$(id -gn)" /opt

git clone https://github.com/cameronww7/Terminal-Customization /opt/Terminal-Customization/
cd /opt/Terminal-Customization/<Kali|Mint|Fedora>/
chmod +x <distro>_terminal_setup.sh
./<distro>_terminal_setup.sh   # don't run this with sudo, it calls sudo itself when it needs to
exec zsh
```

The setup scripts refuse to run as root, check they're on the distro they're written for before touching anything, and are safe to re-run: every step checks whether it's already done, and a failure reports which section and line it died in.

macOS follows the same shape, just cloned into `$HOME` instead (there's no `/opt` convention on Mac) - see [`macOS/README.MD`](macOS/README.MD) for the exact steps.

After that, set your terminal's font to **FiraCode Nerd Font Mono** (the script installs it for you) so the icons actually render instead of showing empty boxes. Each OS folder above has the full walkthrough plus troubleshooting if something doesn't look right.

Windows doesn't need the git-clone dance. See [`Windows/README.md`](Windows/README.md) for that one.

## Keeping it updated

Each OS folder has a `manual_update.sh` that pulls the latest version of this repo, re-deploys your `.zshrc`, `.tmux.conf` and the shared prompt config, updates your Zinit plugins, updates Oh My Posh itself, and installs the Nerd Font if it's missing.

It won't overwrite a config you've edited without telling you: if your live `~/.zshrc` differs from the repo's, it gets copied to `~/.zshrc.bak.<timestamp>` first and the path is printed.

See [`UPDATING.md`](UPDATING.md) for what each route actually covers, what it deliberately leaves alone, and how to put it on a systemd timer.

## How things get installed

Worth stating plainly, because this repo and [Linux-System-Setup](https://github.com/cameronww7/Linux-System-Setup) make the same promise and it would be easy to break it here.

Oh My Posh publishes exactly one documented Linux install route: `curl -s https://ohmyposh.dev/install.sh | bash -s`. That script does no verification at all - read it and you'll find it downloads a binary straight to disk, marks it executable, and never checks a checksum or a signature.

So the Linux setup scripts don't use it. They fetch the same first-party binary from the same GitHub release, check it against the `checksums.txt` that release publishes, and only make it executable after the checksum matches. Nothing in this repo is piped into a shell.

To be precise about what that does and doesn't buy: it verifies the binary against the release's own manifest, both over TLS from GitHub. It doesn't independently verify who produced that manifest - the `.sig` for that exists, but checking it needs `cosign` and a pinned identity, which is a bigger dependency than these scripts carry. One exception is called out in the code and worth knowing about: `lsd` on Mint 21, which publishes no checksums of any kind, so its fallback `.deb` is TLS-trust only.

macOS uses `brew` and Windows uses `winget` - both the vendor's own documented routes, both verifying what they download.

## What it looks like

![Windows Terminal](Terminal-Image-Previews/Windows-Terminal.png)

![Fedora under WSL](Terminal-Image-Previews/Windows-WSL-Fedora-Terminal.png)

## Also in here

[`Claude-Statusline/`](Claude-Statusline/Claude-Statusline-Prompt.md) isn't part of the shell setup. It's the prompt I use to regenerate a matching Matrix-green status line for Claude Code, so the editor and the terminal look like the same machine. There's an example screenshot next to it.

## A bit of history

This started in 2021 on Oh My Zsh with Powerlevel9k, and went through a full rebuild over to Zinit/Oh My Posh. It picked up a handful of real bug fixes along the way, some of them in the very install scripts this README describes, found by actually running them - the most recent being that Kali and Mint installed Oh My Posh to a directory their own `.zshrc` never put on `PATH`, so the prompt silently never loaded.

(The old `Terminal_Photo.PNG` screenshot this section used to point at was deleted back in `d586e7a`. The README kept citing it for months regardless, which is its own small lesson about docs drifting from the repo.)

## License

[MIT](LICENSE). Do whatever you want with it.

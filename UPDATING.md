# 🔄 Updating

What each piece of this setup actually is, how it gets updated, and whether any of it is worth automating.

## The short version

```bash
cd /opt/Terminal-Customization/<Kali|Mint|Fedora>/   # or ~/Terminal-Customization/macOS/
./manual_update.sh
exec zsh
```

Windows is different: re-run `.\Win_terminal_setup.ps1`, which is also its own updater.

## What `manual_update.sh` covers

In this order, deliberately:

| Step | What it does | Skips when |
|---|---|---|
| 1. This repo | `git fetch` + `git pull --ff-only` | - |
| 2. Dotfiles and prompt config | Re-deploys `.zshrc`, `.tmux.conf`, the shared `.omp.json` and the three segment scripts | the live file is byte-identical to the repo's |
| 3. Zinit plugins | `zinit self-update && zinit update --all` | - |
| 4. Oh My Posh | Downloads the latest release, verifies its published sha256, installs it | the installed version already matches |
| 5. Nerd Font | `oh-my-posh font install FiraCode` | `fc-list` already reports FiraCode Nerd Font Mono |

Dotfiles are deployed at step 2, *before* plugins update at step 3, and that order matters: the plugin list lives in `.zshrc`, so doing it the other way round meant a newly added plugin didn't get installed until the run after next.

Nothing here needs `sudo`. Everything it touches is in `$HOME`, except the repo clone itself.

### It won't quietly eat your edits

If your live `~/.zshrc` differs from the repo's copy, it gets backed up to `~/.zshrc.bak.<timestamp>` and the path is printed before the new one goes in. Same for `.tmux.conf`, the prompt config, and the segment scripts. Identical files are left alone and reported as `[=]`.

That means a run which found nothing to do is visibly a no-op, and a run that replaced something tells you what and where the old copy went.

### If a run fails partway through

It tells you where. A failure prints the section number and name, the line, the exit code, and the failing command:

```
 [x] FAILED in section 4 (Oh My Posh) at line 187 (exit 1)
 [x] Command: curl -fsSL --retry 3 ... -o /tmp/tmp.XYZ/posh-linux-amd64 https://...
 [x] Nothing after this point ran. This script is safe to re-run.
```

Sections run in order, so everything after the failure was skipped. Fix the cause and run it again - every step checks whether it's already done, so it picks up rather than redoing.

## What it deliberately doesn't cover

- **The packages from the setup script** (`zoxide`, `lsd`, `tree`, `terminator`, `gedit`/`gnome-text-editor`, `acpi`, `gawk`, `zsh`). Those come from your distro's package manager and belong in your normal `dnf upgrade` / `apt upgrade` flow, not in a shell-customization script. Re-running the *setup* script will catch up anything newly added to the repo's package list.
- **Your login shell.** `chsh` runs once, during setup, and only if your shell isn't already zsh.
- **`Windows/terminal-customization.omp.json`.** It's a hand-maintained copy of the shared config, and nothing watches for drift - see [`shared/README.md`](shared/README.md).

## Should you put this on a timer?

Honestly: probably not, and it's worth being straight about why rather than shipping a timer because the sibling repo has one.

`Linux-System-Setup` schedules updates because it manages browsers, Docker, and system packages - things with a real security surface where being three months stale is a genuine problem. This repo manages a shell prompt, four `ls` aliases, two zsh plugins and a font. Oh My Posh renders a prompt from a local config; there's no network service, no credential handling, nothing listening. Being a few versions behind costs you features, not safety.

The one thing that genuinely benefited from automation was noticing drift at all - the machine this was written on sat on Oh My Posh 30.6.5 while upstream was at 33.4.2, three majors later, because the update script never touched Oh My Posh. That's now fixed in the script itself, which is the right place for it.

So: run it when you change something in the repo, or when you remember. If you'd rather it nag you instead, Oh My Posh has that built in - add this to `shared/omp/terminal-customization.omp.json` and it'll tell you when a new version is out, without installing anything:

```json
"upgrade": {
  "notice": true,
  "auto": false,
  "interval": "168h"
}
```

Leave `auto` off. Turning it on makes Oh My Posh self-download a replacement binary from the CDN with no checksum check, which is exactly the thing the setup scripts go out of their way to avoid.

### If you want the timer anyway

A **user** timer, not a system one - this script refuses to run as root and everything it updates lives in your `$HOME`.

`~/.config/systemd/user/terminal-customization-update.service`:

```ini
[Unit]
Description=Update Terminal-Customization

[Service]
Type=oneshot
ExecStart=/opt/Terminal-Customization/Fedora/manual_update.sh
```

`~/.config/systemd/user/terminal-customization-update.timer`:

```ini
[Unit]
Description=Weekly Terminal-Customization update

[Timer]
OnCalendar=weekly
Persistent=true

[Install]
WantedBy=timers.target
```

```bash
systemctl --user daemon-reload
systemctl --user enable --now terminal-customization-update.timer
systemctl --user list-timers terminal-customization-update.timer
journalctl --user -u terminal-customization-update.service
```

Two things that make this work, both checked rather than assumed: the script needs no `sudo`, so there's no password prompt to hang on, and step 3 runs `zsh -ic`, which works fine with no TTY and stdin closed - tested with `setsid zsh -ic ... < /dev/null`, which is how a timer will invoke it.

One caveat worth knowing: a timer run updates the files on disk, but your *already-open* shells keep running the old config until you `exec zsh`. The prompt won't change under you mid-session.

macOS would want a launchd agent rather than a systemd unit. That isn't written up here because there's no Mac available to test it on, and an untested plist in a README is worse than no plist.

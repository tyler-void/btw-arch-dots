# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

Personal Arch Linux + Wayfire dotfiles for one specific machine: an **Acer
Predator PT516-51s** (i7-11800H, hybrid Intel UHD + NVIDIA RTX 3060 Mobile,
hostname `GloriousArch`). No build system, no test suite, no application code.
"Correct" means the target daemon reloads without error and `bin/dots doctor`
passes — not that a compiler succeeds.

## The deployment model — read before editing any config

Paths map by their first component: `home/…` → `$HOME/…`, `system/…` → `/…`.
[`dots.conf`](dots.conf) assigns every tracked path one of three modes:

- **`link`** — `$HOME` symlinks *into* the repo. `~/.config/wayfire.ini` **is**
  `home/.config/wayfire.ini`. Edit either path; they are one file. These cannot
  drift, so `git status` is their report. Most things are here.
- **`copy`** — the application rewrites the file itself (nwg-look regenerates
  four GTK files per Apply; fcitx5 rewrites `profile`; VS Code / Zed / btop
  persist UI state). Snapshots, watched for drift.
- **`root`** — `/etc`. Copied, `sudo` on push, needs a regeneration step after.

**Consequence:** editing a `link` file changes the live system immediately. There
is no deploy step and no "apply" to forget. Editing a `copy` file changes
nothing until `dots push`.

Never re-add the old copy-both-ways pattern — `link` exists precisely so drift
cannot happen.

## Commands

```bash
./bin/dots status            # drift report; exit 1 if anything drifted
./bin/dots doctor            # session, compositor, GPU, audio, theming checks
./bin/dots diff [path]       # what actually differs
./bin/dots pull|push [path]  # copy/root entries only; link entries have nothing to move
./bin/dots link              # (re)create symlinks; backs up whatever is there
./bin/dots adopt <path>      # bring a new live file into repo + manifest
./bin/dots scan              # live configs not tracked yet

./scripts/bootstrap.sh [--dry-run] [packages|link|services|assets]
./scripts/build-wayfire.sh [--debug|--release]
./scripts/install-assets.sh
./scripts/gen-keybindings.sh [--check]    # docs/keybindings.md is GENERATED
./scripts/gen-theme.py [--check]          # rofi / swaync / Quickshell themes are GENERATED
./scripts/test-clipctl.py [-v]            # clipboard helper tests (throwaway state only)
./scripts/test-projects-watch.py [-v]     # projects-watch tests (throwaway sandbox, no network)
./scripts/hooks/install.sh                # pre-commit: drift + stale docs + stale theme + shell syntax
```

Validation after touching a config (run against the live path):

```bash
kitty --config ~/.config/kitty/kitty.conf --debug-config
makoctl reload                                     # if mako is ever reinstated
sudo grub-mkconfig -o /boot/grub/grub.cfg          # after system/etc/default/grub
sudo mkinitcpio -P                                 # after mkinitcpio.conf or modprobe.d/
```

Wayfire watches `wayfire.ini` and re-reads it on save, so option and keybinding
changes apply live. `[autostart]` entries only run at session start.

The watch is on the file's **inode**. A save that writes a new file and renames it
over the old one (the Edit/Write tools do this) kills live reload for the rest of
the session, silently. So does `git switch`/`checkout`/`merge` whenever
`wayfire.ini` differs between the commits. An unchanged inode number proves
nothing, because filesystems reuse freed numbers. Confirm a change landed with python-wayfire's
`WayfireSocket().get_option_value("section/option")`. Re-arm the watch by
atomically replacing the symlink:
`ln -s "$PWD/home/.config/wayfire.ini" ~/.config/.wf && mv -T ~/.config/.wf ~/.config/wayfire.ini`.

## Architecture

### Wayfire is built from source — this is load-bearing

`/usr/local/bin/wayfire`, built from `github.com/tyler-void/wayfire` (a personal
fork) with wlroots as a meson subproject (`use_system_wlroots=disabled`).
`wayfire.ini` enables **`spread-overview`, which exists only in that fork** — the
packaged compositor cannot load this config.

The `wayfire`, `wayfire-plugins-extra`, `wf-config` and `wlroots0.19` packages
are *also* installed and entirely unused; the running process maps only
`/usr/local/lib/wayfire/*.so`. Do not "fix" the package lists by adding the
`wayfire` package back. See [`docs/wayfire-build.md`](docs/wayfire-build.md).

### `wayfire.ini` is the hub

It owns the whole session: `[autostart]` is the daemon set (fcitx5, awww,
swaync, polkit, keyring, kanshi, Quickshell, the IPC scripts), and `[command]` is every
keybinding. It does **not** own the output layout — kanshi does.

Two things that bite:

- **Outputs belong to kanshi** (`~/.config/kanshi/config`: profiles `code`,
  `train`, `hdmi-only`, `laptop`). `<super>C` / `<super>A` run `kanshictl switch`.
  Every combination of connected outputs needs a profile. When nothing matches, kanshi
  changes nothing, and a panel turned off by the previous profile stays off.
  `[workarounds] use_external_output_configuration = true` stops a save of
  `wayfire.ini` from re-applying `[output:*]` over the active profile. The only
  output section is `HDMI-A-1` pinned off. **Never put `mode = off` on `eDP-1` or
  `DP-3`**: it is static, applies before kanshi starts, and undocked it means no
  picture. `dots doctor` fails on it.
- **`export FOO=bar` in `[autostart]` is a no-op** — each entry is its own
  process. Session env belongs in `~/.local/bin/start-wayfire`, which `.zprofile`
  execs on tty1. There is no display manager.

### Display topology is counter-intuitive

`eDP-1` (internal) **and `DP-3` (the external monitor) are both on the Intel
iGPU**; only `HDMI-A-1` is on the NVIDIA GPU. The compositor therefore runs on
Intel and the 3060 is an offload device (`prime-run`, or the `nvidia-run` alias).
**Do not add `GBM_BACKEND=nvidia-drm` / `WLR_DRM_DEVICES`** — they buy nothing
here and cost battery. Details in [`docs/hardware.md`](docs/hardware.md).

The NVMe names are **not stable across boots**: root has been `nvme1n1p2` with
Windows on `nvme0n1`, and on 2026-10-17 it was `nvme0n1p2` with Windows on
`nvme1n1`. Check `lsblk` every time, and address disks by `UUID=`, never `/dev/nvme…`.

### swaync/actions.sh is the shared action entry point

Both the `wayfire.ini` keybindings and the notification-centre buttons call
`~/.config/swaync/actions.sh <verb>`. One place to fix, one log at
`~/.cache/swaync-actions.log`. Its comments record four fixed bugs (volume going
through ALSA under PipeWire, per-channel rounding drift, `wf-recorder -a` with a
space being silently ignored, `xdg-user-dir` returning `$HOME`). Read them before
changing volume or capture behaviour — those are all easy to reintroduce.

The capture UI ([`docs/capture-ui.md`](docs/capture-ui.md)) adds these verbs:

- `capture-open <area|screen|window> <photo|video>` freezes the focused output (two PPM grabs,
  plus the window list for Window mode) and opens the Quickshell overlay.
- `shot-crop` crops the freeze.
- `rec-start` / `rec-stop` / `rec-discard` drive wf-recorder under a supervising bash.
  - `rec-exited`, which that supervisor runs, is the **only** writer of the final state in
    `$XDG_RUNTIME_DIR/capture/rec.json` (atomic tmp + `mv`). The recording island only reads it.
- `rec-active` answers swaync's Record toggle. Like the volume verbs, it runs before the logging
  block.

Every `qs` IPC call goes through `qs_call` (`timeout 2 qs -c enhalation ipc call -- …`). No IPC
function may share a name with a `qs ipc` subcommand (`show`, `call`, `wait`, `listen`, `prop`).
The log rotates **in place**: a `mv` would strand the recording supervisor on a deleted inode.
`dots doctor` checks that Quickshell answers.

`clip` / `clip-del` (Super+V, Super+Shift+V) open the Quickshell clipboard panel over IPC
(`toggle`; the swaync Clipboard button uses `clip open`). They fall back to the rofi picker
**only** when the panel does not answer `ping`. If it answers but the call fails, they log and notify
instead, so there are never two UIs. This is the same rule as `capture-open`.

### swaync is a locally patched build

[`pkgbuilds/swaync/`](pkgbuilds/swaync/) is Arch's 0.12.6 PKGBUILD plus two crash fixes, at
pkgrel `2.1` (one above Arch's `-2`). Build and install it with `makepkg -sri` after `bootstrap.sh packages`:
- `0001`: upstream PR #767. A `CloseNotification` that arrives before the reveal idle runs
  segfaults in `gtk_revealer_set_reveal_child`.
- `0002`: a local fix. `PulseDaemon` removed `volume_operations` nodes inside a Gee `foreach`,
  which segfaults in `gee_linked_list_real_foreach` when a sink changes after the volume slider
  has been used.

Any newer Arch swaync package, even a pkgrel bump, replaces this build and brings both crashes
back: Arch's `0.12.6-2` did exactly that on 2026-11-11. Since 2026-11-13, `/etc/pacman.conf` has
`IgnorePkg = swaync`, so `-Syu` holds it back. `pacman -Q swaync` must end in `-2.1`. When Arch
ships a newer swaync, rebase the PKGBUILD on it and set pkgrel to theirs plus `.1`. Drop the
directory, and the `IgnorePkg` line, once an upstream release has both fixes.

### kinda-mid is a local package of our own app

[`pkgbuilds/kinda-mid/`](pkgbuilds/kinda-mid/) builds `kinda-mid` from `tyler-void/kinda-mid`
(branch `main`). It began as a fork of OpenMeters (Maika Namuo, GPL-3.0-or-later; credited in its
README) and replaced the earlier local `openmeters-fork` package. Its own name keeps any AUR
`openmeters` release from touching it, so it needs no `IgnorePkg`. Rebuild with `makepkg -fsi` after
pushing; `pkgver()` is the crate version plus commits since OpenMeters v1.20.0 (`e8ae3f4`). Settings are
`~/.config/kinda-mid/` (not tracked: the app rewrites them; it copied `~/.config/openmeters/` once).

`[autostart]` starts it with `~/.config/ipc-scripts/kinda-mid-follow.py`, which moves the meter window
(app-id `kinda-mid`) to the workspace of the newest uncorked playback stream's window, and never while
the meter has focus or is minimized.

### The clipboard panel (Quickshell)

`~/.config/quickshell/enhalation/ClipPanel.qml` is the panel. `bin/clipctl` beside it is the only
thing that runs `cliphist` or `wl-copy` for it. The design is in
[`docs/clipboard-ui.md`](docs/clipboard-ui.md). cliphist stays the store (`~/.cache/cliphist/db`).

- **Pins** live in `$XDG_DATA_HOME/enhalation/clip-pins/` (`index.json` plus one file per pin, at
  most 20). They are **plaintext on disk**, just like cliphist's own db.
- **Cache** is `$XDG_RUNTIME_DIR/enhalation/clip/` (tmpfs, mode 0700). It holds `thumb-<id>.png`
  (at most 168×96), one `preview.<fmt>` plus `preview.ref`, and the undo stash. The stash is
  deleted when the 6 s undo window ends, when the panel closes, and on Clear all. `list` prunes
  thumbs for ids that are gone. Deleting a clip also removes its thumb and its preview.
- **Tests:** `./scripts/test-clipctl.py`. It runs against a throwaway db, runtime dir and data home,
  plus a private headless Wayfire, so it never touches the real clipboard. **Never test against the
  real history**, which is hundreds of MB and has no undo for a wipe.
  - On-screen checks run a separate synthetic Quickshell with `CLIPHIST_DB_PATH`, a private
    `XDG_DATA_HOME` and `XDG_RUNTIME_DIR`, and an absolute `WAYLAND_DISPLAY`. `qs` matches instances
    by display, so every `qs ipc` call to it needs the same env.
  - Put a `wl-copy` stub first on its `PATH`.
  - Before any destructive step, check `clipctl whereami` through the panel's `state()`.
  - Restart the normal instance afterwards.

### Low-battery warnings (Quickshell)

There is no bar, so `~/.config/quickshell/enhalation/BatteryWatch.qml` is the only battery indicator.
It reads UPower (`percentage` is 0–1) and warns once per discharge: a sticky notification at 15 %,
then a critical one at 5 % that replaces it (swaync's `critical-alert` script sounds it). It closes
the warning when AC returns. `qs -c enhalation ipc call battery preview 1|2|0` shows a sample or
closes it, and `battery state` prints the watcher's state.

### projects-watch (GloriousArch only)

`projects-watch.path` (`PathChanged=%h/Documents/Projects`, not recursive) starts `projects-watch.service`. That service runs
`~/.local/bin/projects-watch`, and also runs it once at login to catch up.

What a run does:
- It lists folders that appeared in or left `~/Documents/Projects` in the "Inbox: not yet catalogued" section of the
  logbook's `projects.md`.
- It waits for a clone to settle before reading the folder: 10 s with no change and no git process in it.
- It **never commits**. Filing rows is a job for a Claude session.

What it keeps and why:
- `seen` and `lock` live in `~/.local/state/projects-watch/`.
- The three `dots.conf` entries carry `@GloriousArch` on purpose: a second machine would edit its own logbook checkout,
  and the two would conflict.
- Run `--dry-run` to see the diff a run would write. The tests (`scripts/test-projects-watch.py`) never touch the real
  logbook, and neither should you.

### Theming: generated for the desktop surfaces, hand-kept everywhere else

Three sets of themes are **generated** by `./scripts/gen-theme.py` from `theme/enhalation/`
(the Enhalation tokens, vendored — never edit `tokens.json`, `grain.svg` or `grain-220.pgm`):
- rofi: the launcher, the window switcher and the clipboard pickers;
- swaync: `style.css` and its baked assets;
- the Quickshell UI: `Theme.qml` and its baked assets.

The generator runs a contrast gate first and writes nothing if it fails. Edit
`theme/templates/`, never a generated file: `gen-theme.py --check` (in the pre-commit hook and
`dots doctor`) catches a hand edit as well as a template change that was never rendered. A
private-use glyph must be named in the generator's `GLYPHS` table. All of them are in the
installed Cartograph (the audit is in `docs/enhalation-desktop.md` §6, which is the design brief).

Everything else is still hand-kept Catppuccin Mocha with no shared colour source: kitty, btop,
`FZF_DEFAULT_OPTS` in `.zshrc`, wayfire's RGBA tuples, the GTK settings and `GRUB_THEME`. Changing
the theme means touching all of them. `.zshrc` deliberately sources the **macchiato**
syntax-highlighting variant.

### Assets

`.gitignore` excludes JetBrains Mono Nerd, Catppuccin-SE and GoogleDot cursors —
`install-assets.sh` re-fetches them. The `Graphite-Recolored-*` recolors and the
`oreo_*` cursors are vendored because they are not re-downloadable. Never add
redistributable assets to git; extend `install-assets.sh` instead.

**This repo is public, so fonts do not live here.** Cartograph CF (the VS Code /
Zed editor font, commercial) and every other personal font live in the
**private** repo `tyler/cartograph-fonts` on git.tyler-void.dev (Forgejo, SSH over Tailscale), checked out at
`~/Documents/Projects/cartograph-fonts`. It has its own CLI, `fonts` (on PATH
via `~/.local/bin/fonts`): `fonts add <zip|dir|file> [--nerd]`, `fonts patch`,
`fonts install`, `fonts doctor`. It links `~/.local/share/fonts/<slug>` into
that repo. `install-assets.sh` clones it and runs `fonts install`, and
`dots doctor` checks that `CartographCF Nerd Font` resolves. Never commit a font
file to this repo.

## Conventions

- **Never vendor distro defaults.** The old repo tracked 25 PipeWire files that
  were a stale copy of the 0.3.79 defaults, plus ranger's unmodified `rc.conf`.
  Track `*.conf.d/` drop-ins and genuinely modified files only.
- **`~/.config/ipc-scripts/*.py` use the `python-wayfire` package**
  (`from wayfire import WayfireSocket`). Wayfire ships IPC in-tree now. A
  vendored `wayfire_socket.py` used to sit beside them — it is deleted, and must
  not come back. `dots doctor` checks the module imports.
- **`docs/keybindings.md` is generated.** Rebind in `wayfire.ini`, then run
  `./scripts/gen-keybindings.sh`. The pre-commit hook enforces this.
- **Package lists are verified, not aspirational.** Everything in
  `scripts/packages/*.txt` is referenced by a tracked config or derived from the
  build tree's own meson dependency list.
- `~/.gitconfig` is deliberately untracked (work credential helpers, work email).
  Only `~/.config/git/ignore` is tracked.
- There is no screen locker. swaylock was removed on purpose because it was
  unused, so don't add it back as a "missing" dependency.

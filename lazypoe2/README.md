# LazyPoe2 (Linux port) for rumls-nixos

Path of Exile 2 crafting and price-check overlay: https://github.com/andyanthoine/LazyPoe2
(Windows only upstream). Built here from the release tag pinned in flake.nix (`lazypoe2-src`)
plus `linux.patch`, the Linux port (upstream PRs #4 and #11, merged into 0.3.31 and extended for
KDE Plasma Wayland). Source of the patch, with its history: ~/Documents/claude/lazypoe2-linux
(branch linux-0.3.31).

- `package.nix`: the build. `Cargo.lock`: the port's Rust lock file (the patch adds crates).
- `module.nix`: `programs.lazypoe2.enable` (used in gaming.nix): the app, its .desktop file (KWin
  lets it take screen captures because of it) and /dev/uinput for the virtual keyboard that
  presses the game's Ctrl+C.

The mod data refreshes itself every day; a new LazyPoe2 version only matters for new features.
Moving to one = a new tag in flake.nix AND the port merged into it again (a new linux.patch):
the old patch won't apply to a newer release.

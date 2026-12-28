{ config, pkgs, lib, ... }:

let
  # `kitty-theme`: kitty colors, tab bar, window borders and the starship prompt,
  # with live previews; saves the choices to ./kitty-theme.nix (used below).
  kitty-theme = pkgs.writeShellApplication {
    name = "kitty-theme";
    runtimeInputs = with pkgs; [ fzf kitty jq gawk gnugrep gnused coreutils procps starship oh-my-posh git ];
    runtimeEnv = {
      THEMES = "${pkgs.kitty-themes}/share/kitty-themes";
      # The same preset files programs.starship.presets uses
      STARSHIP_PRESETS = "${config.programs.starship.package}/share/starship/presets";
      POSH_THEMES = "${config.programs.oh-my-posh.package}/share/oh-my-posh/themes";
      STYLES = "${./kitty-styles}"; # tab bar styles and extra starship prompts
    };
    text = builtins.readFile ./kitty-theme.sh;
  };

  # Saved by kitty-theme: { theme; backgroundMode; background ("#rrggbb" or null);
  #   tabs; tabBarEdge; borders; kittySettings (kitty.conf settings for those); prompt }
  # (older kitty-theme versions wrote just the theme name)
  kittyChoice = import ./kitty-theme.nix;
  kittyTheme =
    if builtins.isAttrs kittyChoice then kittyChoice
    else { theme = kittyChoice; background = null; };

  # Prompt from kitty-theme: "default", a file in kitty-styles/prompts, a starship
  # preset, or "omp-NAME" for an oh-my-posh theme
  prompt = kittyTheme.prompt or "default";
  usePosh = lib.hasPrefix "omp-" prompt;
  ownPrompt = ./kitty-styles/prompts + "/${prompt}.toml";
  isOwnPrompt = builtins.pathExists ownPrompt;
in
{
  home.username = "rumls";
  home.homeDirectory = "/home/rumls";

  # Same rule as system.stateVersion: set once, don't bump.
  home.stateVersion = "26.05";

  ##############################################
  ################# PACKAGES ###################

  home.packages = with pkgs; [
    # Claude Code from unstable (stable lags behind; it updates via `update`, not its own updater)
    unstable.claude-code

    # VS Code in an FHS wrapper so marketplace extensions with native binaries
    # (including the Claude Code extension) just work
    vscode.fhs

    # Runtimes — claude-mem needs node >= 20, bun and uv in PATH
    nodejs_22
    bun
    uv
    python3

    # CLI tools
    jq
    ripgrep
    fd
    bat
    eza
    tree
    htop
    unzip
    curl

    # Build basics
    gcc
    gnumake

    # Nix tooling (language server + formatter for VS Code's Nix extension)
    nil
    nixfmt

    # gdbus: Smart Video Wallpaper Reborn uses it to pause the video on screen lock
    glib

    # Kitty theme picker (see the let block at the top)
    kitty-theme
  ];

  # Smart Video Wallpaper Reborn: make plasmashell decode video on the CPU.
  # Hardware decoding inside plasmashell (Qt FFmpeg -> NVDEC) hit an Xid 32 and
  # froze the desktop on 2026-12-19. A 1080p H.264 wallpaper costs a few % of one core.
  # The ",": an empty device list, Qt's documented way to turn hardware decoding off.
  xdg.configFile."systemd/user/plasma-plasmashell.service.d/video-wallpaper.conf".text = ''
    [Service]
    Environment="QT_FFMPEG_DECODING_HW_DEVICE_TYPES=,"
  '';

  home.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    # `npm install -g` goes here instead of the read-only Nix store
    NPM_CONFIG_PREFIX = "$HOME/.npm-global";
  };

  home.sessionPath = [ "$HOME/.local/bin" "$HOME/.npm-global/bin" ];

  ##############################################
  ################### SHELL ####################

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    history = {
      size = 50000;
      save = 50000;
      ignoreDups = true;
      share = true;
    };

    shellAliases = {
      ll = "eza -la --git --group-directories-first";
      rebuild = "nixos-rebuild switch --sudo --flake /etc/nixos#rumls-nixos";
      # Pull newer nixpkgs / home-manager / Claude Code, then rebuild
      update = "nix flake update --flake /etc/nixos && nixos-rebuild switch --sudo --flake /etc/nixos#rumls-nixos";
      cc = "claude";
      ccc = "claude --continue";
    };
  };

  programs.starship = {
    enable = !usePosh;
    settings = lib.optionalAttrs isOwnPrompt (lib.importTOML ownPrompt);
    presets = lib.optional (!usePosh && !isOwnPrompt && prompt != "default") prompt;
    enableZshIntegration = true;
  };

  programs.oh-my-posh = {
    enable = usePosh;
    useTheme = if usePosh then lib.removePrefix "omp-" prompt else null;
    enableZshIntegration = true;
  };

  programs.fzf = {
    enable = true;
    enableZshIntegration = true; # Ctrl-T files, Ctrl-R history, Alt-C cd
    defaultCommand = "fd --type f --hidden --exclude .git";
    fileWidgetCommand = "fd --type f --hidden --exclude .git";
    changeDirWidgetCommand = "fd --type d --hidden --exclude .git";
  };

  # Per-project dev shells: put `use flake` / `use nix` in a .envrc
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.zoxide = {
    enable = true;
    enableZshIntegration = true; # `z <dir>` jumps
  };

  programs.git = {
    enable = true;
    settings = {
      user.name = "Rumls";
      user.email = "47795489+Rumls@users.noreply.github.com";
      init.defaultBranch = "main";
    };
  };

  programs.gh.enable = true;

  ##############################################
  ################## TERMINAL ##################

  programs.kitty = {
    enable = true;
    font = {
      name = "JetBrainsMono Nerd Font";
      size = 12;
    };
    shellIntegration.enableZshIntegration = true;
    # Set by `kitty-theme` (null = kitty's default colors)
    themeFile = kittyTheme.theme;
    settings = {
      # Remote control over a per-instance socket ($XDG_RUNTIME_DIR/kitty-<pid>, user-only),
      # so kitty-theme can recolor every window live. Escape codes from programs can't use it.
      allow_remote_control = "socket-only";
      listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty";
      background_opacity = "0.92";
      # Without this, kitty ignores background_opacity changes until it restarts.
      # With it: reload (Ctrl+Shift+F5) applies them, and Ctrl+Shift+A then M/L/D changes opacity live.
      dynamic_background_opacity = true;
      confirm_os_window_close = 0;
      enable_audio_bell = false;
      scrollback_lines = 10000;
      copy_on_select = "clipboard";
      hide_window_decorations="yes";
    } // lib.optionalAttrs ((kittyTheme.background or null) != null) {
      # Neutral gray (Alt-N) or black (Alt-B) background from kitty-theme; kitty.conf puts it after the theme, so it wins
      inherit (kittyTheme) background;
    } // (kittyTheme.kittySettings or { }); # tab bar style + window borders from kitty-theme
  };
}

{ config, pkgs, lib, ... }:

# home-manager config for the `ai` user (wired in from ai.nix): a bare Sway desktop with
# a terminal, a clock and a browser.
#
# First time, in the terminal:
#   strata-install          installs Strata into ~/.local/share/strata (no root needed)
#   strata launch --open    guided setup: model, context, download, start, chat page
# After that:
#   strata launch --open    pick the saved preset
#   strata launch --stop    unload the model (frees the RAM / VRAM)
#   strata update           update Strata; it never updates the main engine by itself
#   ask "question"          answer in the terminal
#   ask -e "find big files" turns a request into a shell command, asks before running it
#   gpu                     VRAM / GPU load
#
# Keys:
#   Super+Enter    new terminal            Super+Shift+q  close window
#   Super+i        Strata's chat page      Super+o        new browser window
#   Super+d        run a program           Super+f        fullscreen
#   Super+arrows   move focus              Super+1..9     workspaces
#   Super+Escape   lock screen             Super+Shift+e  log out
let
  mod = "Mod4";
  strataUrl = "http://127.0.0.1:8080";
  font = "JetBrainsMono Nerd Font";
in
{
  home.username = "ai";
  home.homeDirectory = "/home/ai";

  # Same rule as system.stateVersion: set once, don't bump.
  home.stateVersion = "26.05";

  # Strata's installer puts the `strata` command here
  home.sessionPath = [ "$HOME/.local/bin" ];

  home.packages = with pkgs; [
    nvtopPackages.nvidia # GPU / VRAM monitor
    wmenu # Super+d
    swaylock # Super+Escape
    wl-clipboard
    grim # screenshots: grim -g "$(slurp)" shot.png (the model can read pictures)
    slurp
    jq
    ripgrep
    fd
    htop
  ];

  ##############################################
  ################### SWAY #####################

  wayland.windowManager.sway = {
    enable = true;
    # Use the system's Sway from ai.nix (it has --unsupported-gpu)
    package = null;

    config = {
      modifier = mod;
      terminal = "kitty";
      menu = "wmenu-run";
      fonts = { names = [ font ]; size = 10.0; };

      window = { border = 2; titlebar = false; };
      floating.titlebar = false;
      output."*".bg = "#1e1e2e solid_color";
      input."type:keyboard".xkb_layout = "us";

      startup = [ { command = "kitty"; } ];

      bars = [{
        position = "top";
        fonts = { names = [ font ]; size = 10.0; };
        statusCommand = "while date +'%a %d.%m.  %H:%M '; do sleep 20; done";
      }];

      # mkOptionDefault keeps Sway's standard keys and adds these
      keybindings = lib.mkOptionDefault {
        "${mod}+i" = "exec firefox --new-window ${strataUrl}";
        "${mod}+o" = "exec firefox --new-window";
        "${mod}+Escape" = "exec swaylock -f -c 1e1e2e";
      };
    };
  };

  home.pointerCursor = {
    name = "Adwaita";
    package = pkgs.adwaita-icon-theme;
    size = 24;
    gtk.enable = true;
    sway.enable = true;
  };

  ##############################################
  ############# TERMINAL AND SHELL #############

  programs.kitty = {
    enable = true;
    font = { name = font; size = 12; };
    shellIntegration.enableZshIntegration = true;
    settings = {
      confirm_os_window_close = 0;
      enable_audio_bell = false;
      scrollback_lines = 10000;
      copy_on_select = "clipboard";
    };
  };

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    history = { size = 20000; save = 20000; ignoreDups = true; share = true; };
    shellAliases = {
      ll = "ls -la";
      ask = "aichat";
      gpu = "nvtop";
      # Upstream's installer: checks the download's checksum and the release signature,
      # and writes only into this user's home
      strata-install = ''(cd "$(mktemp -d)" && curl -fsSL --connect-timeout 15 --max-time 120 https://github.com/Niko1221/Strata/releases/latest/download/install.sh -o install.sh && sh install.sh)'';
    };
    initContent = ''
      if ! command -v strata >/dev/null 2>&1; then
        print -P "%F{yellow}Strata is not installed yet. Run: strata-install, then: strata launch --open%f"
      fi
    '';
  };

  programs.starship.enable = true;

  ##############################################
  ############## ASK IN THE TERMINAL ###########

  # aichat talks to Strata's OpenAI-compatible API. Strata needs no key on 127.0.0.1.
  # If you ever turn a key on, don't write it here: this repo is public.
  programs.aichat = {
    enable = true;
    settings = {
      model = "strata:local";
      clients = [{
        type = "openai-compatible";
        name = "strata";
        api_base = "${strataUrl}/v1";
        api_key = "none";
        models = [{
          name = "local";
          max_input_tokens = 131072; # match the context chosen in `strata launch` (128k)
          supports_vision = true;
          supports_function_calling = true;
        }];
      }];
    };
  };
}

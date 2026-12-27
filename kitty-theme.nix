# Written by kitty-theme (run it to change this).
{
  # kitty-themes name without .conf ("default" = kitty's own colors)
  theme = "VividPunk";
  # "theme" (its own background), "neutral" (gray, same luminance; Alt-N) or "black" (Alt-B)
  backgroundMode = "theme";
  # The background kitty gets from the two lines above; null = the theme's own
  background = null;
  # Tab bar preset, tab bar position and window-border preset
  tabs = "dots";
  tabBarEdge = "top";
  borders = "boxed";
  # Color of the lines around the focused window / between the others:
  # "theme", a color of the theme ("color4", "foreground" ...) or "#rrggbb"
  separatorActive = "foreground";
  separatorOther = "background";
  # kitty.conf settings for the lines above (home.nix adds them to programs.kitty.settings)
  kittySettings = {
    tab_bar_style = "separator";
    tab_powerline_style = "angled";
    tab_separator = "\"\"";
    active_tab_font_style = "bold";
    tab_title_template = "\"{fmt.bg.default}{fmt.fg._9e582d} ○ {title}  \"";
    active_tab_title_template = "\"{fmt.bg.default}{fmt.fg._6C85E8} ● {fmt.fg._F88132}{title}  \"";
    tab_bar_edge = "top";
    window_border_width = "1pt";
    draw_minimal_borders = "no";
    window_margin_width = "0";
    window_padding_width = "0";
    inactive_text_alpha = "1.0";
    active_border_color = "#F88132";
    inactive_border_color = "#171A26";
  };
  # zsh prompt: "default" (starship's own look), a file in kitty-styles/prompts,
  # a starship preset, or "omp-NAME" for an oh-my-posh theme
  prompt = "omp-emodipt-extend";
}

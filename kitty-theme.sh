# kitty-theme: style kitty and the zsh prompt with live previews, then save it
# all to NixOS (/etc/nixos/kitty-theme.nix, read by home.nix).
#
#   kitty-theme              menu: Colors, Tab bar, Window borders, Separator color, Prompt.
#                            Changes preview live; "Save to NixOS" writes them all
#                            and rebuilds once; Quit undoes unsaved changes.
#   kitty-theme colors|tabs|borders|separator|prompt   open one picker directly (Enter saves)
#   kitty-theme NAME         apply and save color theme NAME
#   kitty-theme --bg theme|neutral|black      background for the saved theme
#   kitty-theme --list       print all color theme names
#
# In a picker: type to filter, arrows preview live, Enter keeps, Esc undoes.
#   Colors   Alt-N neutral (gray) background, Alt-B black background
#   Tab bar  Alt-T tab bar at top/bottom; two demo tabs open while you browse
#   Borders  a demo window opens next to the picker while you browse
#   Separator  color of the lines between windows: a color of the theme, or type #rrggbb;
#            Alt-W picks which lines (all / around the focused window / between the others)
#   Prompt   starship and oh-my-posh prompts, drawn in the preview pane; shells switch after the rebuild
#
# Your own styles: add a section to kitty-styles/tabs.conf or a starship config to
# kitty-styles/prompts/NAME.toml (first line "# description"), then rebuild.
#
# Background modes: "theme" keeps the theme's own background; "neutral" swaps it
# for the gray with the same luminance (lightness stays, tint goes); "black" uses #000000.
#
# Live preview uses kitty's remote-control sockets (listen_on in home.nix). Without
# one, only colors preview, in the picker's own window, via escape codes.
#
# Packaged in home.nix with writeShellApplication, which sets THEMES, STYLES,
# STARSHIP_PRESETS and POSH_THEMES and puts fzf, kitty, jq, starship, git ... on PATH.

# When kitty.conf changes, home-manager runs `pkill -USR1 -u $USER kitty` to make kitty
# reload. That matches any process with "kitty" in its name, so in the middle of a save
# it killed this script too. Drop the name (subshells inherit it), and survive the signal.
trap : USR1
{ printf 'ktheme' > "/proc/$$/comm"; } 2>/dev/null || true

: "${THEMES:?THEMES must point to share/kitty-themes}"
: "${STARSHIP_PRESETS:?STARSHIP_PRESETS must point to share/starship/presets}"
: "${STYLES:?STYLES must point to kitty-styles}"
: "${POSH_THEMES:?POSH_THEMES must point to share/oh-my-posh/themes}"
NIX_DIR=/etc/nixos
THEME_NIX="${KITTY_THEME_NIX_FILE:-$NIX_DIR/kitty-theme.nix}" # override only for testing
FLAKE="$NIX_DIR#rumls-nixos"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
SELF=$(readlink -f "$0")

# kitty's built-in colors (kitty 0.49 defaults). Every preview starts from these,
# so keys a theme leaves out don't keep the previous theme's value.
DEFAULTS='foreground #dddddd
background #000000
cursor #cccccc
cursor_text_color #111111
selection_foreground #000000
selection_background #fffacd
url_color #0087bd
active_border_color #00ff00
inactive_border_color #cccccc
bell_border_color #ff5a00
active_tab_foreground #000000
active_tab_background #eeeeee
inactive_tab_foreground #444444
inactive_tab_background #999999
tab_bar_background none
color0 #000000
color1 #cc0403
color2 #19cb00
color3 #cecb00
color4 #0d73cc
color5 #cb1ed1
color6 #0dcdcd
color7 #dddddd
color8 #767676
color9 #f2201f
color10 #23fd00
color11 #fffd00
color12 #1a8fff
color13 #fd28ff
color14 #14ffff
color15 #ffffff'

# Border presets: id|description|kitty settings, on top of BORDERS_BASE (kitty's
# defaults for every key they touch), so switching presets leaves nothing behind.
# Tab bar styles work the same way, but live in $STYLES/tabs.conf.
BORDERS_BASE='window_border_width=0.5pt draw_minimal_borders=yes window_margin_width=0 window_padding_width=0 inactive_text_alpha=1.0'
BORDERS_PRESETS='thin|Thin line (kitty default)|
none|No line|window_border_width=0
dim|Thin line, inactive windows dimmed|inactive_text_alpha=0.6
none-dim|No line, inactive windows dimmed|window_border_width=0 inactive_text_alpha=0.6
thick|Thick line (2pt)|window_border_width=2pt
boxed|Box around every window|window_border_width=1pt draw_minimal_borders=no
gaps|Gaps between windows, inactive dimmed|window_border_width=0 window_margin_width=4 inactive_text_alpha=0.75
padded|Thin line, padding inside windows|window_padding_width=6'

# Separator colors: id|label. Everything but "theme" is looked up in the current
# theme, so the choice follows the theme; #rrggbb values stay fixed.
SEPARATOR_COLORS='theme|the theme sets it
background|background (invisible)
foreground|text color
color8|gray
color0|black
color1|red
color2|green
color3|yellow
color4|blue
color5|magenta
color6|cyan
color7|white
color9|bright red
color10|bright green
color11|bright yellow
color12|bright blue
color13|bright magenta
color14|bright cyan
color15|bright white'

die() { echo "kitty-theme: $*" >&2; exit 1; }

# ---------------------------------------------------------------- validation

theme_path() {
  [[ "$1" =~ ^[A-Za-z0-9_.+-]+$ ]] || die "bad theme name: $1"
  local f="$THEMES/themes/$1.conf"
  [ -f "$f" ] || die "no such theme: $1 (see kitty-theme --list)"
  printf '%s\n' "$f"
}

valid_mode() { [[ "$1" =~ ^(theme|neutral|black)$ ]]; }

presets_of() {
  case "$1" in
    tabs) sed -n -E 's/^\[([a-z0-9-]+)\] *(.*)$/\1|\2|/p' "$STYLES/tabs.conf" ;;
    borders) printf '%s\n' "$BORDERS_PRESETS" ;;
    *) die "internal: no presets for $1" ;;
  esac
}

valid_preset() { [[ "$2" =~ ^[a-z0-9-]+$ ]] && presets_of "$1" | grep -q "^$2|"; }

# These two call web services (WakaTime, Strava) from the prompt
POSH_SKIP='chips larserikfinholt'

# Config file of a prompt: ours, one of starship's presets, or omp-NAME from oh-my-posh
prompt_file() {
  [[ "$1" =~ ^[A-Za-z0-9_.-]+$ ]] || return 1
  local f
  case "$1" in
    omp-*) [[ " $POSH_SKIP " != *" ${1#omp-} "* ]] || return 1; f="$POSH_THEMES/${1#omp-}.omp.json" ;;
    *) f="$STYLES/prompts/$1.toml"; [ -f "$f" ] || f="$STARSHIP_PRESETS/$1.toml" ;;
  esac
  [ -f "$f" ] && printf '%s\n' "$f"
}

valid_prompt() { [ "$1" = default ] || prompt_file "$1" >/dev/null; }

is_posh() { case "$1" in omp-*) echo yes ;; *) echo no ;; esac; }

prompt_label() { case "$1" in omp-*) echo "oh-my-posh: ${1#omp-}" ;; *) echo "starship: $1" ;; esac; }

is_hex() { [[ "$1" =~ ^#[0-9a-fA-F]{6}$ ]]; }

valid_separator() { is_hex "$1" || { [[ "$1" =~ ^[a-z0-9]+$ ]] && grep -q "^$1|" <<<"$SEPARATOR_COLORS"; }; }

# --------------------------------------------------------------- saved state

# A "name"-valued field of kitty-theme.nix, or DEFAULT
nix_field() {
  local v=""
  if [ -f "$THEME_NIX" ]; then
    v=$(sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"([A-Za-z0-9_.+#-]+)\".*/\\1/p" "$THEME_NIX" | head -1)
  fi
  printf '%s\n' "${v:-$2}"
}

# Theme saved in NixOS, or "default". Also reads the oldest bare `"X"` file.
saved_theme() {
  local name=""
  if [ -f "$THEME_NIX" ]; then
    name=$(sed -n -E 's/^[[:space:]]*theme[[:space:]]*=[[:space:]]*"([A-Za-z0-9_.+-]+)".*/\1/p; s/^"([A-Za-z0-9_.+-]+)"[[:space:]]*$/\1/p' "$THEME_NIX" | head -1)
  fi
  printf '%s\n' "${name:-default}"
}

# Saved background mode; older files only have background (a color meant neutral)
saved_mode() {
  local mode
  mode=$(nix_field backgroundMode "")
  if [ -z "$mode" ] && [ -f "$THEME_NIX" ] && grep -q -E '^[[:space:]]*background[[:space:]]*=[[:space:]]*"#' "$THEME_NIX"; then
    mode=neutral
  fi
  valid_mode "${mode:-x}" || mode=theme
  printf '%s\n' "$mode"
}

saved_get() {
  case "$1" in
    theme) saved_theme ;;
    bg) saved_mode ;;
    tabs) nix_field tabs fade ;;
    edge) nix_field tabBarEdge bottom ;;
    borders) nix_field borders thin ;;
    prompt) nix_field prompt default ;;
    sepactive) nix_field separatorActive theme ;;
    sepother) nix_field separatorOther theme ;;
    # Only for the open picker: which lines a choice changes, and whether Enter should leave them alone
    septarget) if [ "$(cur sepactive)" = "$(cur sepother)" ]; then echo all; else echo focused; fi ;;
    sephold) echo 0 ;;
    *) die "internal: unknown setting $1" ;;
  esac
}

# ----------------------------------------------------- session (this run's) state
# key=value file shared with fzf's callbacks; a key that isn't there means "as saved".

init_session() {
  KITTY_THEME_DIR=$(mktemp -d "$RUNTIME_DIR/ktheme.XXXXXX")
  KITTY_THEME_STATE="$KITTY_THEME_DIR/state"
  export KITTY_THEME_DIR KITTY_THEME_STATE
  : > "$KITTY_THEME_STATE"
  trap 'close_demos; rm -rf "$KITTY_THEME_DIR"' EXIT
}

cur() {
  local v=""
  if [ -n "${KITTY_THEME_STATE:-}" ] && [ -f "$KITTY_THEME_STATE" ]; then
    v=$(sed -n "s/^$1=//p" "$KITTY_THEME_STATE" | tail -1)
  fi
  if [ -n "$v" ]; then printf '%s\n' "$v"; else saved_get "$1"; fi
}

set_cur() {
  [ -n "${KITTY_THEME_STATE:-}" ] || die "internal: no session"
  { grep -v "^$1=" "$KITTY_THEME_STATE" || true; printf '%s=%s\n' "$1" "$2"; } > "$KITTY_THEME_STATE.new"
  mv "$KITTY_THEME_STATE.new" "$KITTY_THEME_STATE"
}

bg_mode() {
  local m
  m=$(cur bg)
  if valid_mode "$m"; then printf '%s\n' "$m"; else echo theme; fi
}

changed() {
  local k
  for k in "$@"; do [ "$(cur "$k")" = "$(saved_get "$k")" ] || return 0; done
  return 1
}

# ------------------------------------------------------------------- colors

# Gray with the same luminance as #rrggbb (sRGB relative luminance, then back to sRGB)
neutral_gray() {
  local h=${1#\#}
  awk -v r="$((16#${h:0:2}))" -v g="$((16#${h:2:2}))" -v b="$((16#${h:4:2}))" '
    function lin(c) { c /= 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ^ 2.4 }
    BEGIN {
      y = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
      v = y <= 0.0031308 ? 12.92 * y : 1.055 * y ^ (1 / 2.4) - 0.055
      v = int(v * 255 + 0.5); if (v > 255) v = 255
      printf "#%02x%02x%02x\n", v, v, v
    }'
}

# "key value" lines: kitty defaults overlaid with the theme's color settings,
# with the background swapped for neutral gray or black when that mode is on.
# Second argument "raw": never swap the background.
merged_colors() {
  local f lines bg
  f=$(theme_path "$1")
  lines=$({ printf '%s\n' "$DEFAULTS"; grep -E '^[a-z0-9_]+[[:space:]]+[^[:space:]]' "$f" || true; } |
    awk '$1 ~ /^(foreground|background|cursor|cursor_text_color|selection_(fore|back)ground|url_color|(active|inactive|bell)_border_color|(in)?active_tab_(fore|back)ground|tab_bar_(background|margin_color)|mark[123]_(fore|back)ground|color[0-9]+)$/ {
           if (!($1 in v)) order[n++] = $1; v[$1] = $2 }
         END { for (i = 0; i < n; i++) print order[i], v[order[i]] }')
  if [ "${2:-}" != raw ]; then
    lines=$(awk -v a="$(cur sepactive)" -v o="$(cur sepother)" '
      function pick(choice, own) { return choice == "theme" ? own : (choice in v ? v[choice] : choice) }
      { order[n++] = $1; v[$1] = $2 }
      END {
        own_a = v["active_border_color"]; own_o = v["inactive_border_color"]
        v["active_border_color"] = pick(a, own_a); v["inactive_border_color"] = pick(o, own_o)
        for (i = 0; i < n; i++) print order[i], v[order[i]]
      }' <<<"$lines")
    case "$(bg_mode)" in
      black) lines=$(awk '$1 == "background" { $2 = "#000000" } { print }' <<<"$lines") ;;
      neutral)
        bg=$(awk '$1 == "background" { print $2 }' <<<"$lines")
        if [[ "$bg" =~ ^#[0-9a-fA-F]{6}$ ]]; then
          lines=$(awk -v g="$(neutral_gray "$bg")" '$1 == "background" { $2 = g } { print }' <<<"$lines")
        fi
        ;;
    esac
    # "background" as a separator color means the background actually shown
    if [ "$(cur sepactive)" = background ] || [ "$(cur sepother)" = background ]; then
      lines=$(awk -v a="$(cur sepactive)" -v o="$(cur sepother)" '
        { order[n++] = $1; v[$1] = $2 }
        END {
          if (a == "background") v["active_border_color"] = v["background"]
          if (o == "background") v["inactive_border_color"] = v["background"]
          for (i = 0; i < n; i++) print order[i], v[order[i]]
        }' <<<"$lines")
    fi
  fi
  printf '%s\n' "$lines"
}

# Escape codes that recolor the terminal this runs in (no remote control needed)
osc_colors() {
  merged_colors "$1" | while read -r key val; do
    [[ "$val" == \#* ]] || continue
    case "$key" in
      foreground) printf '\033]10;%s\a' "$val" ;;
      background) printf '\033]11;%s\a' "$val" ;;
      cursor) printf '\033]12;%s\a' "$val" ;;
      selection_background) printf '\033]17;%s\a' "$val" ;;
      selection_foreground) printf '\033]19;%s\a' "$val" ;;
      color*) printf '\033]4;%s;%s\a' "${key#color}" "$val" ;;
    esac
  done
}

# ------------------------------------------------------------ kitty settings

# Theme colors that tab styles can use, as "name _rrggbb" (kitty's template syntax).
# @accent is the first of these theme colors that is readable on the background.
style_colors() {
  merged_colors "$(cur theme)" | awk '
    function hex(h) { return strtonum("0x" h) }
    function lin(c) { c /= 255; return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ^ 2.4 }
    function lum(h) { return 0.2126 * lin(hex(substr(h, 2, 2))) + 0.7152 * lin(hex(substr(h, 4, 2))) + 0.0722 * lin(hex(substr(h, 6, 2))) }
    function contrast(a, b, x, y) { x = lum(a); y = lum(b); return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05) }
    function mix(a, b, t, i, r) {
      for (i = 2; i <= 6; i += 2) r = r sprintf("%02x", int(hex(substr(a, i, 2)) * (1 - t) + hex(substr(b, i, 2)) * t + 0.5))
      return "#" r
    }
    function out(name, c) { print name, "_" substr(c, 2) }
    { v[$1] = $2 }
    END {
      bg = v["background"]; fg = v["foreground"]; accent = fg
      n = split("color4 color12 color6 color5 color2 color3", try, " ")
      for (i = 1; i <= n; i++) if (contrast(v[try[i]], bg) >= 3) { accent = v[try[i]]; break }
      out("@accent", accent); out("@onaccent", contrast(bg, accent) >= contrast(fg, accent) ? bg : fg)
      out("@surface", mix(bg, fg, 0.18)); out("@muted", mix(bg, fg, 0.6)); out("@fg", fg); out("@bg", bg)
    }'
}

# kitty.conf lines of one section of tabs.conf, as key=value ("*": the defaults)
tab_section() {
  awk -v want="[$1]" '/^\[/ { on = ($1 == want); next } on && NF && !/^#/ { k = $1; sub(/^[^ \t]+[ \t]+/, ""); print k "=" $0 }' "$STYLES/tabs.conf"
}

tabs_follow_theme() { tab_section "$(cur tabs)" | grep -q '@'; }

# key=value lines for a tabs/borders preset: the defaults, then the preset
preset_settings() {
  local line
  {
    if [ "$1" = tabs ]; then
      tab_section '*'
      line=$(tab_section "$2")
      if [[ "$line" == *@* ]]; then
        line=$(awk 'NR == FNR { c[$1] = $2; next } { for (n in c) gsub(n "[}]", c[n] "}"); print }' <(style_colors) - <<<"$line")
      fi
      printf '%s\n' "$line"
    else
      line=$(presets_of "$1" | grep "^$2|" | head -1)
      # shellcheck disable=SC2086 # word splitting of the key=value lists is intended
      printf '%s\n' $BORDERS_BASE ${line##*|}
    fi
  } | awk '{ i = index($0, "="); if (!i) next; k = substr($0, 1, i - 1); if (!(k in v)) order[n++] = k; v[k] = substr($0, i + 1) }
    END { for (i = 0; i < n; i++) print order[i] "=" v[order[i]] }'
}

# Everything the tab bar and border choices set in kitty.conf
layout_settings() {
  preset_settings tabs "$(cur tabs)"
  echo "tab_bar_edge=$(cur edge)"
  preset_settings borders "$(cur borders)"
  if [ "$(cur sepactive)" != theme ] || [ "$(cur sepother)" != theme ]; then
    merged_colors "$(cur theme)" | awk -v a="$(cur sepactive)" -v o="$(cur sepother)" '
      $1 == "active_border_color" && a != "theme" { print $1 "=" $2 }
      $1 == "inactive_border_color" && o != "theme" { print $1 "=" $2 }'
  fi
}

# ------------------------------------------------------------ live preview

sockets() {
  local s
  for s in "$RUNTIME_DIR"/kitty-*; do [ -S "$s" ] && printf 'unix:%s\n' "$s"; done
  return 0
}

own_socket() { [ -n "${KITTY_LISTEN_ON:-}" ] && [ -S "${KITTY_LISTEN_ON#unix:}" ]; }

# Recolor every kitty window now (and the colors new windows get)
apply_theme() {
  local tmp s self_done=0
  theme_path "$1" >/dev/null
  tmp=$(mktemp "$RUNTIME_DIR/ktheme-colors.XXXXXX")
  merged_colors "$1" > "$tmp"
  while read -r s; do
    if kitten @ --to "$s" set-colors --all --configured "$tmp" >/dev/null 2>&1; then
      [ "$s" = "${KITTY_LISTEN_ON:-}" ] && self_done=1
    fi
  done < <(sockets)
  rm -f "$tmp"
  if [ "$self_done" = 0 ] && { : > /dev/tty; } 2>/dev/null; then
    osc_colors "$1" > /dev/tty
  fi
}

# Tab bar + borders + colors: reload kitty.conf with the session's settings on top
apply_all() {
  local s kv args=()
  while read -r kv; do args+=(-o "$kv"); done < <(merged_colors "$(cur theme)" | sed 's/ /=/'; layout_settings)
  while read -r s; do
    kitten @ --to "$s" load-config --ignore-overrides "${args[@]}" >/dev/null 2>&1 || true
  done < <(sockets)
  apply_theme "$(cur theme)" # load-config resets colors to kitty.conf's
}

# The session's theme/background changed
apply_colors() { if tabs_follow_theme; then apply_all; else apply_theme "$(cur theme)"; fi; }

# Back to exactly what kitty.conf says (drops this run's overrides)
restore_live() {
  local s
  while read -r s; do
    kitten @ --to "$s" load-config --ignore-overrides >/dev/null 2>&1 || true
  done < <(sockets)
  if ! own_socket && { : > /dev/tty; } 2>/dev/null; then
    osc_colors "$(cur theme)" > /dev/tty
  fi
}

# Demo tabs/windows so tab bar and borders are visible while browsing
k_own() { kitten @ --to "$KITTY_LISTEN_ON" "$@"; }

open_demo() {
  own_socket && [ -n "${KITTY_WINDOW_ID:-}" ] && [ -n "${KITTY_THEME_DIR:-}" ] || return 0
  local what=$1 n id i want=2
  [ "$what" != separator ] || want=3
  # shellcheck disable=SC2016 # $w is a jq variable
  case "$what" in
    tabs) n=$(k_own ls | jq --argjson w "$KITTY_WINDOW_ID" '[.[] | select(any(.tabs[].windows[]; .id == $w)) | .tabs | length] | first // 0') ;;
    borders | separator) n=$(k_own ls | jq --argjson w "$KITTY_WINDOW_ID" '[.[].tabs[] | select(any(.windows[]; .id == $w)) | .windows | length] | first // 0') ;;
  esac
  [ "${n:-0}" -lt "$want" ] || return 0
  for i in 1 2; do
    if [ "$what" = tabs ]; then
      id=$(k_own launch --type=tab --keep-focus --match "window_id:$KITTY_WINDOW_ID" --tab-title "demo $i" \
        sh -c 'printf "\n  kitty-theme demo tab: closes when you leave the picker\n"; exec sleep 3600') || continue
    else
      [ $((n + i)) -le "$want" ] || break
      id=$(k_own launch --type=window --keep-focus --location=vsplit --match "window_id:$KITTY_WINDOW_ID" --title "demo" \
        sh -c 'printf "\n  kitty-theme demo window (inactive)\n\n  \033[34m~/projects/demo\033[0m on \033[35mmain\033[0m\n  \033[1;32m❯\033[0m ls\n  README.md  \033[1;34msrc/\033[0m  \033[1;32mbuild.sh*\033[0m\n\n  closes when you leave the picker\n"; exec sleep 3600') || continue
    fi
    echo "$id" >> "$KITTY_THEME_DIR/demo-ids"
  done
}

close_demos() {
  [ -n "${KITTY_THEME_DIR:-}" ] && [ -f "$KITTY_THEME_DIR/demo-ids" ] || return 0
  local id
  while read -r id; do
    k_own close-window --ignore-no-match --match "id:$id" >/dev/null 2>&1 || true
  done < "$KITTY_THEME_DIR/demo-ids"
  rm -f "$KITTY_THEME_DIR/demo-ids"
}

# ------------------------------------------------------------- pickers' lists

list_themes() {
  jq -r '.[] | [(.file | ltrimstr("themes/") | rtrimstr(".conf")), .name, (if .is_dark then "dark" else "light" end)] | @tsv' \
    "$THEMES/themes.json" | sort -f -t $'\t' -k2,2 |
    awk -F '\t' '{ printf "%s\t%-36s %s\n", $1, $2, $3 }'
}

list_presets() { presets_of "$1" | awk -F'|' '{ printf "%s\t%-20s %s\n", $1, $1, $2 }'; }

list_separators() {
  local id label hex v
  declare -A c
  while read -r id hex; do c[$id]=$hex; done < <(merged_colors "$(cur theme)")
  while read -r id hex; do
    case "$id" in active_border_color) c[theme]=$hex ;; esac
  done < <(merged_colors "$(cur theme)" raw)
  # A saved #rrggbb isn't in the list below, so show it on top
  for v in $(printf '%s\n' "$(cur sepactive)" "$(cur sepother)" | sort -u); do
    if is_hex "$v"; then printf '%s\t%s  %s (custom)\n' "$v" "$(swatch "$v")" "$v"; fi
  done
  while IFS='|' read -r id label; do
    hex=${c[$id]:-}
    if is_hex "$hex"; then hex=$(swatch "$hex"); else hex='      '; fi
    printf '%s\t%s  %s\n' "$id" "$hex" "$label"
  done <<<"$SEPARATOR_COLORS"
}

list_prompts() {
  printf 'default\t%-30s %s\n' default "starship's own look"
  local f n
  for f in "$STYLES"/prompts/*.toml; do
    n=${f##*/}; n=${n%.toml}
    printf '%s\t%-30s %s\n' "$n" "$n" "$(sed -n '1s/^# *//p' "$f")"
  done
  for f in "$STARSHIP_PRESETS"/*.toml; do
    n=${f##*/}; n=${n%.toml}
    [ -f "$STYLES/prompts/$n.toml" ] || printf '%s\t%-30s %s\n' "$n" "$n" "starship preset"
  done
  for f in "$POSH_THEMES"/*.omp.json; do
    n=${f##*/}; n=${n%.omp.json}
    [[ " $POSH_SKIP " == *" $n "* ]] || printf 'omp-%s\t%-30s %s\n' "$n" "$n" "oh-my-posh"
  done
}

# ---------------------------------------------------------------- previews

swatch() { # 24-bit color block for #rrggbb
  local h=${1#\#}
  printf '\033[48;2;%d;%d;%dm%s\033[0m' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}" "${2:-      }"
}

sample_text() { # in the terminal palette, which the live preview has just set
  printf '\033[34m~/projects/demo\033[0m on \033[35m main\033[0m \033[32m✓\033[0m\n'
  printf '\033[1;32m❯\033[0m ls\n'
  printf 'README.md  \033[1;34msrc/\033[0m  \033[1;32mbuild.sh*\033[0m  \033[36mlink\033[0m -> \033[33mtarget\033[0m\n\n'
  printf '\033[35mfn\033[0m \033[34mmain\033[0m() {\n'
  printf '    \033[90m// say hello\033[0m\n'
  printf '    \033[35mlet\033[0m name = \033[32m"world"\033[0m;\n'
  printf '    \033[33mprintln!\033[0m(\033[32m"hi {name}, {}"\033[0m, \033[36m42\033[0m);\n'
  printf '}\n\n'
  printf '\033[31merror:\033[0m build failed   \033[33mwarning:\033[0m unused   \033[32mok:\033[0m done\n'
  printf '\033[91mbright red\033[0m \033[92mgreen\033[0m \033[93myellow\033[0m \033[94mblue\033[0m \033[95mmagenta\033[0m \033[96mcyan\033[0m \033[97mwhite\033[0m\n'
  printf '\033[7m selected text \033[0m  \033[1mbold\033[0m  \033[3mitalic\033[0m  \033[4munderline\033[0m\n'
}

preview_colors() {
  local name="$1" meta theme_bg mode key val i row
  theme_path "$name" >/dev/null
  meta=$(jq -r --arg f "themes/$name.conf" \
    '.[] | select(.file == $f) | "\(.name)  (\(if .is_dark then "dark" else "light" end))\n\(.author // "")\n\(.blurb // "")"' \
    "$THEMES/themes.json")
  printf '\033[1m%s\033[0m\n\n' "$(sed -n 1p <<<"$meta")"
  sed -n '2,$p' <<<"$meta" | fold -s -w 60
  printf '\n'
  declare -A c
  while read -r key val; do c[$key]=$val; done < <(merged_colors "$name")
  for row in 0 8; do
    for i in $(seq "$row" $((row + 7))); do
      swatch "${c[color$i]}" "$(printf ' %-3s' "$i")"
    done
    printf '\n'
  done
  theme_bg=$(merged_colors "$name" raw | awk '$1 == "background" { print $2 }')
  mode=$(bg_mode)
  if [ "$mode" = theme ]; then
    printf '\nbg  %s %s  theme\n' "$(swatch "$theme_bg")" "$theme_bg"
  elif [ "${c[background]}" = "$theme_bg" ]; then
    printf '\nbg  %s %s  %s (the theme already uses it)\n' "$(swatch "$theme_bg")" "$theme_bg" "$mode"
  else
    printf '\nbg  %s %s  →  %s %s  %s\n' "$(swatch "$theme_bg")" "$theme_bg" "$(swatch "${c[background]}")" "${c[background]}" "$mode"
  fi
  printf 'fg %s  cursor %s\n\n' "${c[foreground]}" "${c[cursor]}"
  sample_text
}

preview_preset() {
  local cat=$1 id=$2 line kv
  valid_preset "$cat" "$id" || die "unknown $cat preset: $id"
  line=$(presets_of "$cat" | grep "^$id|" | head -1)
  printf '\033[1m%s\033[0m\n%s\n\n' "$id" "$(cut -d'|' -f2 <<<"$line")"
  if [ "$cat" = tabs ]; then
    printf 'Tab bar at the %s (Alt-T switches).\n' "$(cur edge)"
    own_socket && printf 'Look at the tab bar: demo tabs are open while you browse.\n'
  else
    own_socket && printf 'Look at the window border: a demo window is open next to this one.\n'
  fi
  own_socket || printf '\033[33mNo remote-control socket in this kitty window, so no live preview.\nRestart kitty once (listen_on in home.nix).\033[0m\n'
  printf '\nkitty.conf settings:\n'
  while read -r kv; do printf '  %-24s %s\n' "${kv%%=*}" "${kv#*=}"; done < <(preset_settings "$cat" "$id")
  [ "$cat" = tabs ] && printf '  %-24s %s\n' tab_bar_edge "$(cur edge)"
  return 0
}

separator_label() { # "blue", "#ff8800" ...
  if is_hex "$1"; then printf '%s\n' "$1"; else grep "^$1|" <<<"$SEPARATOR_COLORS" | cut -d'|' -f2; fi
}

preview_separator() {
  local key val a o width
  declare -A c
  while read -r key val; do c[$key]=$val; done < <(merged_colors "$(cur theme)")
  a=${c[active_border_color]}; o=${c[inactive_border_color]}
  printf '\033[1mSeparator color\033[0m\n\n'
  printf '%-26s ' 'around the focused window'; if is_hex "$a"; then swatch "$a"; fi; printf ' %s  %s\n' "$a" "$(separator_label "$(cur sepactive)")"
  printf '%-26s ' 'between other windows'; if is_hex "$o"; then swatch "$o"; fi; printf ' %s  %s\n\n' "$o" "$(separator_label "$(cur sepother)")"
  case "$(cur septarget)" in
    all) printf 'Your choice changes all lines (Alt-W switches).\n' ;;
    focused) printf 'Your choice changes the lines around the focused window (Alt-W switches).\n' ;;
    others) printf 'Your choice changes the lines between the other windows (Alt-W switches).\n' ;;
  esac
  printf 'For any other color, type it as #rrggbb, for example #ff8800.\n'
  width=$(preset_settings borders "$(cur borders)" | sed -n 's/^window_border_width=//p')
  if [ "$width" = 0 ]; then
    printf '\n\033[33mYour border style "%s" draws no line, so no color shows.\nPick another one under Window borders.\033[0m\n' "$(cur borders)"
  elif own_socket; then
    printf '\nLook at the lines next to this window: demo windows are open while you browse.\n'
  fi
}

# The real prompt, drawn by starship or oh-my-posh in a throwaway git repo
preview_prompt() {
  local name=$1 cfg dir demo w right
  valid_prompt "$name" || die "unknown prompt: $name"
  dir="${KITTY_THEME_DIR:-$(mktemp -d "$RUNTIME_DIR/ktheme-prompt.XXXXXX")}"
  demo="$dir/projects/demo"
  if [ ! -d "$demo/.git" ]; then
    mkdir -p "$demo"
    git -C "$demo" init -q -b main
    echo "# demo" > "$demo/README.md"
    git -C "$demo" add README.md
    git -C "$demo" -c user.name=demo -c user.email=demo@example.invalid commit -q -m init
    echo change >> "$demo/README.md"
    touch "$demo/notes.txt"
  fi
  if [ "$name" = default ]; then cfg="$dir/empty-starship.toml"; : > "$cfg"; else cfg=$(prompt_file "$name"); fi
  w=${FZF_PREVIEW_COLUMNS:-80}
  render() { # status, milliseconds, "right" for the right-hand side
    if [[ "$name" == omp-* ]]; then
      # HOME is the demo folder, so the path shows as ~/projects/demo and nothing lands in your cache
      HOME="$dir" XDG_CACHE_HOME="$dir/cache" oh-my-posh print "${3:-primary}" --config "$cfg" --shell uni --escape=false \
        --pwd "$demo" --status "$1" --execution-time "$2" --terminal-width "$w" 2>/dev/null || true
    else
      STARSHIP_CONFIG="$cfg" STARSHIP_SHELL='' STARSHIP_LOG=error starship prompt ${3:+--right} --status "$1" --cmd-duration "$2" \
        --path "$demo" --logical-path "$HOME/projects/demo" --terminal-width "$w" 2>/dev/null || true
    fi
  }
  printf '\033[1m%s\033[0m  (in a git repo with changes)\n' "$(prompt_label "$name")"
  printf '\n── after a command that worked ──\n'
  render 0 10
  printf '\n\n── after one that failed (exit 1, took 4 s) ──\n'
  render 1 4000
  right=$(render 0 10 right)
  [ -n "${right//[[:space:]]/}" ] && printf '\n\n── right side ──\n%s' "$right"
  if [ "$(is_posh "$name")" = "$(is_posh "$(saved_get prompt)")" ]; then
    printf '\n\n\033[2mShells switch to it after Save + rebuild.\033[0m\n'
  else
    printf '\n\n\033[2mAfter Save + rebuild, open a new window or run "exec zsh":\nstarship and oh-my-posh swap only when a shell starts.\033[0m\n'
  fi
  [ -n "${KITTY_THEME_DIR:-}" ] || rm -rf "$dir"
}

# ---------------------------------------------------------------- headers

enter_word() { if [ "${KITTY_THEME_DIRECT:-0}" = 1 ]; then echo "Enter save to NixOS"; else echo "Enter keep"; fi; }

header_for() {
  case "$1" in
    colors) printf 'colors · background: %s\nAlt-N neutral · Alt-B black · %s · Esc undo' "$(bg_mode)" "$(enter_word)" ;;
    tabs) printf 'tab bar · at the %s\nAlt-T top/bottom · %s · Esc undo' "$(cur edge)" "$(enter_word)" ;;
    borders) printf 'window borders\n%s · Esc undo' "$(enter_word)" ;;
    separator) printf 'separator color · changing: %s\nAlt-W all/focused/others · type #rrggbb · %s · Esc undo' "$(cur septarget)" "$(enter_word)" ;;
    prompt) printf 'prompt · type to search, e.g. posh\n%s · Esc undo' "$(enter_word)" ;;
  esac
}

# ---------------------------------------------------------------- pickers

key_of() { case "$1" in colors) echo theme ;; separator) echo sepactive ;; *) echo "$1" ;; esac; }

# Focused item changed: remember it and show it
focus() {
  local cat=$1 id=${2:-} query=${3:-}
  if [ "$cat" = separator ] && is_hex "$query"; then id=$query; fi # typed color
  [ -n "$id" ] || return 0 # nothing matches what was typed (yet)
  case "$cat" in
    separator)
      valid_separator "$id" || die "unknown separator color: $id"
      case "$(cur septarget)" in
        all) set_cur sepactive "$id"; set_cur sepother "$id"; set_cur septarget all ;;
        focused) set_cur septarget focused; set_cur sepactive "$id" ;;
        others) set_cur sepother "$id" ;;
      esac
      set_cur sephold 0
      apply_theme "$(cur theme)" ;;
    colors) theme_path "$id" >/dev/null; set_cur theme "$id"; apply_colors ;;
    tabs | borders) valid_preset "$cat" "$id" || die "unknown $cat preset: $id"; set_cur "$cat" "$id"; apply_all ;;
    prompt) valid_prompt "$id" || die "unknown prompt: $id"; set_cur prompt "$id" ;;
  esac
}

toggle_bg() { # Alt-N / Alt-B: that mode, or back to the theme's own if it's already on
  valid_mode "$1" || die "bad background mode: $1"
  if [ "$(bg_mode)" = "$1" ]; then set_cur bg theme; else set_cur bg "$1"; fi
}

toggle_edge() { if [ "$(cur edge)" = top ]; then set_cur edge bottom; else set_cur edge top; fi; }

toggle_target() { # Alt-W; sephold: a plain Enter right after it must not recolor the new target
  case "$(cur septarget)" in all) set_cur septarget focused ;; focused) set_cur septarget others ;; *) set_cur septarget all ;; esac
  set_cur sephold 1
}

# One picker. Returns 0 if Enter kept a choice, 1 if Esc undid it.
pick() {
  local cat=$1 pos chosen query rc list before_key refresh=""
  local binds=()
  before_key=$(cur "$(key_of "$cat")")
  cp "$KITTY_THEME_STATE" "$KITTY_THEME_STATE.before" # for Esc
  case "$cat" in
    colors) list=$(list_themes)
      binds=(--bind "alt-n:execute-silent('$SELF' --toggle-bg neutral)+execute-silent('$SELF' --focus colors {1})+refresh-preview+transform-header('$SELF' --header colors)"
             --bind "alt-b:execute-silent('$SELF' --toggle-bg black)+execute-silent('$SELF' --focus colors {1})+refresh-preview+transform-header('$SELF' --header colors)") ;;
    tabs) list=$(list_presets tabs); open_demo tabs
      binds=(--bind "alt-t:execute-silent('$SELF' --toggle-edge)+execute-silent('$SELF' --focus tabs {1})+refresh-preview+transform-header('$SELF' --header tabs)") ;;
    borders) list=$(list_presets borders); open_demo borders ;;
    separator) list=$(list_separators); open_demo separator
      refresh=+refresh-preview # its preview shows the session's colors, not the focused item
      set_cur septarget "$(saved_get septarget)"
      binds=(--bind "alt-w:execute-silent('$SELF' --toggle-target)+refresh-preview+transform-header('$SELF' --header separator)") ;;
    prompt) list=$(list_prompts) ;;
    *) die "unknown picker: $cat (colors, tabs, borders, separator or prompt)" ;;
  esac
  pos=$(cut -f1 <<<"$list" | grep -n -x -F "$before_key" | cut -d: -f1 || true)
  set +e
  chosen=$(fzf --ansi --delimiter '\t' --with-nth 2 --print-query \
    --prompt "$cat> " --layout reverse --info inline \
    --header "$(header_for "$cat")" \
    --preview "'$SELF' --preview $cat {1} {q}" --preview-window 'right,62%,border-left' \
    --bind "focus:execute-silent('$SELF' --focus $cat {1} {q})$refresh" \
    --bind "result:execute-silent('$SELF' --focus $cat {1} {q})$refresh" \
    --bind "start:unbind(focus,result)" \
    --bind "load:pos(${pos:-1})+rebind(focus,result)" \
    "${binds[@]}" <<<"$list")
  rc=$?
  set -e
  close_demos
  # --print-query: line 1 is what was typed, line 2 the chosen item (exit 1: none matches)
  query=$(sed -n 1p <<<"$chosen"); chosen=$(sed -n 2p <<<"$chosen")
  if { [ "$rc" -eq 0 ] && [ -n "$chosen" ]; } || { [ "$rc" -eq 1 ] && [ "$cat" = separator ] && is_hex "$query"; }; then
    if [ "$cat" != separator ] || [ "$(cur sephold)" != 1 ]; then focus "$cat" "${chosen%%$'\t'*}" "$query"; fi
    return 0
  fi
  mv "$KITTY_THEME_STATE.before" "$KITTY_THEME_STATE"
  case "$cat" in
    colors) apply_colors ;;
    separator) apply_theme "$(cur theme)" ;;
    tabs | borders) apply_all ;;
  esac
  return 1
}

# ---------------------------------------------------------------- saving

# The file home.nix imports
theme_nix_text() {
  local theme mode bg=null settings
  theme=$(cur theme); mode=$(bg_mode)
  if [ "$mode" != theme ]; then
    bg=$(merged_colors "$theme" | awk '$1 == "background" { print $2 }')
    if [[ "$bg" =~ ^#[0-9a-fA-F]{6}$ ]]; then bg="\"$bg\""; else bg=null; fi
  fi
  settings=$(layout_settings | awk '
    { i = index($0, "="); k = substr($0, 1, i - 1); val = substr($0, i + 1) }
    NR == FNR { def[k] = val; next }
    # kitty defaults that only some tab styles change: no need to spell them out
    k in def && def[k] == val && k !~ /^tab_(bar|powerline)_style$/ { next }
    { gsub(/\\/, "\\\\", val); gsub(/"/, "\\\"", val); gsub(/[$][{]/, "\\${", val); printf "    %s = \"%s\";\n", k, val }
  ' <(tab_section '*') -)
  cat <<EOF
# Written by kitty-theme (run it to change this).
{
  # kitty-themes name without .conf ("default" = kitty's own colors)
  theme = "$theme";
  # "theme" (its own background), "neutral" (gray, same luminance; Alt-N) or "black" (Alt-B)
  backgroundMode = "$mode";
  # The background kitty gets from the two lines above; null = the theme's own
  background = $bg;
  # Tab bar preset, tab bar position and window-border preset
  tabs = "$(cur tabs)";
  tabBarEdge = "$(cur edge)";
  borders = "$(cur borders)";
  # Color of the lines around the focused window / between the others:
  # "theme", a color of the theme ("color4", "foreground" ...) or "#rrggbb"
  separatorActive = "$(cur sepactive)";
  separatorOther = "$(cur sepother)";
  # kitty.conf settings for the lines above (home.nix adds them to programs.kitty.settings)
  kittySettings = {
$settings
  };
  # zsh prompt: "default" (starship's own look), a file in kitty-styles/prompts,
  # a starship preset, or "omp-NAME" for an oh-my-posh theme
  prompt = "$(cur prompt)";
}
EOF
}

save_all() {
  local answer text
  # Build the text first: it reads the old file for anything this run didn't change,
  # and writing to that file truncates it.
  text=$(theme_nix_text)
  if [ "${KITTY_THEME_DRY_RUN:-0}" = 1 ]; then
    printf '%s\n' "$text" > "$THEME_NIX"
    echo "dry run: wrote $THEME_NIX, no rebuild"
    return
  fi
  echo "Saving to $THEME_NIX (sudo)..."
  printf '%s\n' "$text" | sudo tee "$THEME_NIX" >/dev/null
  read -r -p "Rebuild NixOS now so it sticks? [Y/n] " answer || answer=n
  case "${answer:-y}" in
    [Yy]*)
      nixos-rebuild switch --sudo --flake "$FLAKE"
      restore_live # kitty.conf has it all now: drop this run's overrides
      # Windows without a socket reload kitty.conf on SIGUSR1
      pkill -USR1 -u "$(id -u)" -x '\.?kitty(-wrapped)?' || true
      echo "Saved and applied. If the prompt didn't change, run: exec zsh"
      ;;
    *) echo "Saved. It applies after your next rebuild (this kitty keeps showing it until then)." ;;
  esac
}

# ------------------------------------------------------------------ menu

mark() { changed "$@" && printf '   \033[33m• unsaved\033[0m'; return 0; }

menu_lines() {
  local m sep
  m=$(bg_mode)
  sep=$(separator_label "$(cur sepactive)")
  [ "$(cur sepactive)" = "$(cur sepother)" ] || sep="$sep, others $(separator_label "$(cur sepother)")"
  [ "$m" != theme ] || m="theme's own"
  printf 'colors\t%-16s %s%s\n' "Colors" "$(cur theme) · $m background" "$(mark theme bg)"
  printf 'tabs\t%-16s %s%s\n' "Tab bar" "$(cur tabs) · $(cur edge)" "$(mark tabs edge)"
  printf 'borders\t%-16s %s%s\n' "Window borders" "$(cur borders)" "$(mark borders)"
  printf 'separator\t%-16s %s%s\n' "Separator color" "$sep" "$(mark sepactive sepother)"
  printf 'prompt\t%-16s %s%s\n' "Prompt" "$(prompt_label "$(cur prompt)")" "$(mark prompt)"
  printf 'save\t%s\n' "Save to NixOS (rebuild)"
  printf 'quit\t%s\n' "Quit (undo unsaved changes)"
}

menu_preview() {
  local k
  printf '\033[1m%-10s %-28s %s\033[0m\n' setting now saved
  for k in theme bg tabs edge borders sepactive sepother prompt; do
    printf '%-10s %-28s %s\n' "$k" "$(cur "$k")" "$(saved_get "$k")"
  done
  printf '\nEnter opens a section. Changes preview live and stay\nunsaved until "Save to NixOS".\n'
}

menu() {
  local choice pos=1 answer
  while true; do
    set +e
    choice=$(menu_lines | fzf --ansi --delimiter '\t' --with-nth 2 --no-sort \
      --prompt 'kitty-theme> ' --layout reverse --info hidden \
      --header 'Enter open · Esc quit' \
      --preview "'$SELF' --menu-preview" --preview-window 'right,50%,border-left' \
      --bind "load:pos($pos)")
    set -e
    choice=${choice%%$'\t'*}
    case "$choice" in
      colors) pos=1; pick colors || true ;;
      tabs) pos=2; pick tabs || true ;;
      borders) pos=3; pick borders || true ;;
      separator) pos=4; pick separator || true ;;
      prompt) pos=5; pick prompt || true ;;
      save) save_all; return 0 ;;
      *)
        if changed theme bg tabs edge borders sepactive sepother prompt; then
          read -r -p "Undo your unsaved changes and quit? [y/N] " answer || answer=y
          case "$answer" in [Yy]*) ;; *) continue ;; esac
        fi
        : > "$KITTY_THEME_STATE"
        restore_live
        echo "Nothing changed."
        return 0
        ;;
    esac
  done
}

usage() {
  cat <<'EOF'
usage: kitty-theme                               menu: colors, tab bar, window borders, separator color, prompt
       kitty-theme colors|tabs|borders|separator|prompt
                                                 one picker; Enter saves to NixOS, Esc undoes
       kitty-theme NAME                          apply and save color theme NAME
       kitty-theme --bg theme|neutral|black      background for the saved theme
       kitty-theme --list                        list color theme names
EOF
}

case "${1:-}" in
  "") init_session; menu ;;
  colors | tabs | borders | separator | prompt)
    init_session
    export KITTY_THEME_DIRECT=1
    if pick "$1"; then
      save_all
    else
      restore_live # back to kitty.conf, with no overrides left behind
      echo "Nothing changed."
    fi
    ;;
  # internal, called by fzf
  --focus) focus "$2" "${3:-}" "${4:-}" ;;
  --preview)
    [ -n "${3:-}" ] || [ "$2" = separator ] || { echo "no match"; exit 0; }
    case "$2" in
      colors) preview_colors "$3" ;;
      tabs | borders) preview_preset "$2" "$3" ;;
      separator) preview_separator ;;
      prompt) preview_prompt "$3" ;;
    esac
    ;;
  --header) header_for "$2" ;;
  --toggle-bg) toggle_bg "$2" ;;
  --toggle-edge) toggle_edge ;;
  --toggle-target) toggle_target ;;
  --menu-preview) menu_preview ;;
  # debugging / scripting
  --colors) merged_colors "$2" ;;
  --osc) osc_colors "$2" ;;
  --settings) layout_settings ;;
  --nix) theme_nix_text ;;
  --list) list_themes | cut -f1 ;;
  --bg | --neutral)
    mode="${2:-}"
    [ "$1" = --neutral ] && case "$mode" in on) mode=neutral ;; off) mode=theme ;; esac
    valid_mode "${mode:-x}" || die "usage: kitty-theme --bg theme|neutral|black"
    init_session
    set_cur bg "$mode"
    apply_colors
    save_all
    ;;
  -h | --help) usage ;;
  -*) die "unknown option $1 (see kitty-theme --help)" ;;
  *)
    theme_path "$1" >/dev/null
    init_session
    set_cur theme "$1"
    apply_colors
    save_all
    ;;
esac

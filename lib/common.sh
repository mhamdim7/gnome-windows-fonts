# shellcheck shell=bash
# Shared paths and helpers for install.sh and uninstall.sh.
# shellcheck disable=SC2034  # the variables below are used by the scripts that source this file

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

FONT_DIR="$DATA_HOME/fonts/windows"
FLAG_DIR="$DATA_HOME/fonts/flag-emoji"
FC_DIR="$CONFIG_HOME/fontconfig/conf.d"
# fontconfig only loads conf.d files whose name starts with a digit
FC_FILE="$FC_DIR/50-gnome-windows-fonts.conf"
GTK4_INI="$CONFIG_HOME/gtk-4.0/settings.ini"
STATE_DIR="$STATE_HOME/gnome-windows-fonts"
# One line per change made, so uninstall.sh can undo exactly that change
ACTIONS="$STATE_DIR/actions"

FF_BEGIN="// >>> gnome-windows-fonts"
FF_END="// <<< gnome-windows-fonts"

if [[ -t 1 ]]; then
  BOLD=$'\e[1m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' DIM=$'\e[2m' RESET=$'\e[0m'
else
  BOLD="" GREEN="" YELLOW="" RED="" DIM="" RESET=""
fi

step() { printf '\n%s==>%s %s%s%s\n' "$GREEN" "$RESET" "$BOLD" "$*" "$RESET"; }
info() { printf '    %s\n' "$*"; }
note() { printf '    %s%s%s\n' "$DIM" "$*" "$RESET"; }
warn() { printf '%s    ! %s%s\n' "$YELLOW" "$*" "$RESET" >&2; }
die()  { printf '%s    x %s%s\n' "$RED" "$*" "$RESET" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

# True when we can talk to the user on a terminal
has_tty() { [[ "${ASSUME_YES:-0}" != 1 ]] && (exec </dev/tty) 2>/dev/null; }

# ask_yn "Question?" y|n  -> returns 0 for yes. Uses the default without a terminal or with --yes.
ask_yn() {
  local question=$1 default=$2 hint="[y/N]" answer=""
  [[ $default == y ]] && hint="[Y/n]"
  if ! has_tty; then
    [[ $default == y ]]
    return
  fi
  read -r -p "    $question $hint " answer </dev/tty || answer=""
  answer=${answer:-$default}
  [[ ${answer,,} == y* ]]
}

# Record a change: record <kind> <args...> (tab separated, added once)
record() {
  mkdir -p "$STATE_DIR"
  local line
  line=$(IFS=$'\t'; printf '%s' "$*")
  grep -qxF -- "$line" "$ACTIONS" 2>/dev/null || printf '%s\n' "$line" >>"$ACTIONS"
}

# Has a change starting with these fields been recorded already?  recorded <kind> [arg...]
recorded() {
  [[ -f $ACTIONS ]] || return 1
  local want
  want=$(IFS=$'\t'; printf '%s' "$*")
  awk -F'\t' -v want="$want" '
    BEGIN { n = split(want, w, "\t") }
    { ok = 1; for (i = 1; i <= n; i++) if ($i != w[i]) ok = 0; if (ok) { found = 1; exit } }
    END { exit !found }' "$ACTIONS"
}

gsettings_has_key() { # schema key
  have gsettings && gsettings list-keys "$1" 2>/dev/null | grep -qx -- "$2"
}

# Where Firefox keeps profiles: native, XDG (Firefox 147+), Flatpak and Snap
firefox_profiles() {
  local base dir
  for base in \
    "$HOME/.mozilla/firefox" \
    "$CONFIG_HOME/mozilla/firefox" \
    "$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox" \
    "$HOME/.var/app/org.mozilla.firefox/config/mozilla/firefox" \
    "$HOME/snap/firefox/common/.mozilla/firefox"; do
    [[ -d $base ]] || continue
    for dir in "$base"/*/; do
      [[ -f "$dir/prefs.js" ]] && printf '%s\n' "${dir%/}"
    done
  done
  return 0
}

# LibreOffice user settings files: native and Flatpak
libreoffice_registries() {
  local f
  for f in \
    "$CONFIG_HOME/libreoffice/4/user/registrymodifications.xcu" \
    "$HOME/.var/app/org.libreoffice.LibreOffice/config/libreoffice/4/user/registrymodifications.xcu"; do
    [[ -f $f ]] && printf '%s\n' "$f"
  done
  return 0
}

libreoffice_running() { pgrep -x soffice.bin >/dev/null 2>&1 || pgrep -f 'org.libreoffice.LibreOffice' >/dev/null 2>&1; }

# Remove our Writer default-font items from a LibreOffice registry file
libreoffice_strip_fonts() {
  sed -i -E '/oor:path="\/org\.openoffice\.Office\.Writer\/DefaultFont(CTL)?"/d' "$1"
}

firefox_strip_block() {
  sed -i "\|^${FF_BEGIN}\$|,\|^${FF_END}\$|d" "$1"
}

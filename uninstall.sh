#!/usr/bin/env bash
# Undo everything install.sh did, using the change log it kept.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$REPO_DIR/lib/common.sh"

ASSUME_YES=0
KEEP_FONTS=0

usage() {
  cat <<EOF
Undo gnome-windows-fonts: restores your previous font settings and removes
the copied fonts and font rules.

Usage: ./uninstall.sh [--keep-fonts] [--yes]

  --keep-fonts   Keep the copied Windows fonts installed (only undo the settings)
  --yes          Don't ask for confirmation
EOF
}

while (($#)); do
  case $1 in
    --keep-fonts) KEEP_FONTS=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $1" ;;
  esac
  shift
done

[[ $EUID -ne 0 ]] || die "Run this as your normal user, not with sudo."

if [[ ! -f $ACTIONS ]]; then
  if [[ -f $FC_FILE || -d $FONT_DIR ]]; then
    warn "No change log found, so only the font rules and copied fonts can be removed."
    ask_yn "Remove $FC_FILE and $FONT_DIR?" n || exit 0
    rm -f "$FC_FILE"
    ((KEEP_FONTS)) || rm -rf "$FONT_DIR" "$FLAG_DIR"
    fc-cache -f >/dev/null 2>&1 || true
    info "Removed."
  else
    info "Nothing to undo: gnome-windows-fonts is not installed."
  fi
  exit 0
fi

if grep -q '^libreoffice' "$ACTIONS" && libreoffice_running; then
  die "LibreOffice is open. Close it, then run ./uninstall.sh again."
fi

ask_yn "Restore your previous font settings and remove gnome-windows-fonts?" y || exit 0

FLATPAK_OVERRIDES="${FLATPAK_USER_DIR:-$DATA_HOME/flatpak}/overrides/global"

# Undo in reverse order
while IFS=$'\t' read -r kind a b c; do
  case $kind in
    gsettings)
      if gsettings_has_key "$a" "$b"; then
        gsettings set "$a" "$b" "$c" && info "Restored $b = $c"
      fi
      ;;
    gtk4ini)
      [[ -f $b ]] || continue
      sed -i '/^gtk-hint-font-metrics=false$/d' "$b"
      # Delete the file if we created it and nothing else is in it now
      if [[ $a == created ]] && ! grep -qv -e '^\[Settings\]$' -e '^[[:space:]]*$' "$b"; then
        rm -f "$b"
      fi
      info "Restored GTK 4 settings"
      ;;
    flatpak)
      if [[ -f $FLATPAK_OVERRIDES ]]; then
        sed -i -E 's#^(filesystems=.*)xdg-config/fontconfig:ro;#\1#' "$FLATPAK_OVERRIDES"
        sed -i '/^filesystems=$/d' "$FLATPAK_OVERRIDES"
        if ! grep -qv -e '^\[Context\]$' -e '^[[:space:]]*$' "$FLATPAK_OVERRIDES"; then
          rm -f "$FLATPAK_OVERRIDES"
        fi
        info "Removed the Flatpak font-rules access"
      fi
      ;;
    firefox)
      [[ -f $a ]] || continue
      firefox_strip_block "$a"
      if [[ $b == created ]] && ! grep -q '[^[:space:]]' "$a"; then
        rm -f "$a"
      fi
      info "Firefox: removed the emoji setting ($a)"
      ;;
    libreoffice)
      [[ -f $a ]] || continue
      libreoffice_strip_fonts "$a"
      info "LibreOffice: default fonts are back to LibreOffice's own"
      ;;
    fontconfig)
      rm -f "$a"
      info "Removed font rules $a"
      ;;
    flagfont)
      rm -rf "$a"
      ;;
    fonts)
      if ((KEEP_FONTS)); then
        info "Kept the Windows fonts in $a"
      else
        rm -rf "$a"
        info "Removed the copied Windows fonts"
      fi
      ;;
  esac
done < <(tac "$ACTIONS")

fc-cache -f >/dev/null 2>&1 || true
rm -rf "$STATE_DIR"

printf '\n%sDone.%s Log out and back in so every app goes back to the previous fonts.\n' "$BOLD" "$RESET"

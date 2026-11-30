#!/usr/bin/env bash
# gnome-windows-fonts: make Linux text look like Windows, using the fonts
# from your own Windows installation. Everything is installed for your user
# only (no sudo) and every change is undone by ./uninstall.sh.
set -euo pipefail

VERSION="1.0.0"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$REPO_DIR/lib/common.sh"

FROM=""
SCREEN=""
SUBPIXEL="rgb"
UI_SIZE="11"
ASSUME_YES=0
CHECK_ONLY=0
DO_EMOJI=""      # empty = ask
DO_GNOME=1
DO_FLATPAK=1
DO_FIREFOX=1
DO_LIBREOFFICE="" # empty = ask

usage() {
  cat <<EOF
gnome-windows-fonts $VERSION
Install the fonts from your own Windows and make Linux render text like Windows.

Usage: ./install.sh [options]

  --from DIR         Copy fonts from DIR instead of finding Windows automatically.
                     DIR can be a copy of C:\\Windows\\Fonts, a Windows folder,
                     or the root of a Windows partition.
  --screen PROFILE   Skip screen detection. PROFILE is one of:
                       hidpi  200%+ scale, grayscale smoothing (default for HiDPI)
                       oled   any OLED screen, grayscale smoothing
                       lcd    100% scale LCD, ClearType-style color smoothing
  --subpixel ORDER   rgb (default) or bgr, for --screen lcd
  --ui-size N        Interface font size in points (default 11)
  --no-emoji         Keep your current emoji instead of Windows 11 emoji
  --no-gnome         Don't change GNOME font settings
  --no-flatpak       Don't let Flatpak apps read the font rules
  --no-firefox       Don't touch Firefox profiles
  --no-libreoffice   Don't set Word-style default fonts in LibreOffice
  --yes              Don't ask questions; use the defaults
  --check            Only show what would be used; change nothing
  -h, --help         Show this help
EOF
}

while (($#)); do
  case $1 in
    --from) FROM=${2:?--from needs a folder}; shift ;;
    --screen) SCREEN=${2:?--screen needs hidpi, oled or lcd}; shift ;;
    --subpixel) SUBPIXEL=${2:?--subpixel needs rgb or bgr}; shift ;;
    --ui-size) UI_SIZE=${2:?--ui-size needs a number}; shift ;;
    --no-emoji) DO_EMOJI=0 ;;
    --no-gnome) DO_GNOME=0 ;;
    --no-flatpak) DO_FLATPAK=0 ;;
    --no-firefox) DO_FIREFOX=0 ;;
    --no-libreoffice) DO_LIBREOFFICE=0 ;;
    --yes|-y) ASSUME_YES=1 ;;
    --check) CHECK_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $1" ;;
  esac
  shift
done

case $SCREEN in ""|hidpi|oled|lcd) ;; *) die "--screen must be hidpi, oled or lcd" ;; esac
case $SUBPIXEL in rgb|bgr) ;; *) die "--subpixel must be rgb or bgr" ;; esac
[[ $UI_SIZE =~ ^[0-9]+([.][0-9]+)?$ ]] || die "--ui-size must be a number, like 11 or 10.5"

[[ $EUID -ne 0 ]] || die "Run this as your normal user, not with sudo. It only installs for your account."
have fc-cache || die "fontconfig tools (fc-cache, fc-match) are missing. Install the 'fontconfig' package."

# ---------------------------------------------------------------- fonts source

SRC=""
MOUNT_POINT=""
MOUNTED_BY_US=()

cleanup() {
  local dev
  for dev in "${MOUNTED_BY_US[@]}"; do
    udisksctl unmount -b "$dev" >/dev/null 2>&1 && note "Unmounted $dev again."
  done
  return 0
}
trap cleanup EXIT

# Print the Windows Fonts folder inside $1 (it must contain Segoe UI)
fonts_dir_in() {
  local base=$1 dir
  for dir in "$base" "$base/Fonts" "$base/Windows/Fonts" "$base/WINDOWS/Fonts" "$base/windows/fonts"; do
    [[ -d $dir ]] || continue
    if [[ -n $(find "$dir" -maxdepth 1 -type f -iname 'segoeui.ttf' -print -quit 2>/dev/null) ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  return 1
}

mounted_candidates() {
  local target dir
  if have findmnt; then
    # findmnt -r escapes spaces as \x20; printf %b turns them back
    while IFS= read -r target; do
      printf '%b\n' "$target"
    done < <(findmnt -rn -o TARGET -t ntfs,ntfs3,fuseblk 2>/dev/null || true)
  fi
  for dir in /run/media/"$USER"/* /media/"$USER"/* /media/* /mnt/*; do
    [[ -d $dir ]] && printf '%s\n' "$dir"
  done
  return 0
}

unmounted_ntfs() { lsblk -rpno NAME,FSTYPE,MOUNTPOINT 2>/dev/null | awk '$2 ~ /^ntfs/ && $3 == "" { print $1 }'; }
bitlocker_parts() { lsblk -rpno NAME,FSTYPE 2>/dev/null | awk '$2 == "BitLocker" { print $1 }'; }

try_mount() {
  local dev=$1 out
  MOUNT_POINT=""
  if ! out=$(udisksctl mount -b "$dev" -o ro 2>&1); then
    warn "Could not mount $dev read-only: ${out##*: }"
    return 1
  fi
  MOUNTED_BY_US+=("$dev")
  # "Mounted /dev/nvme0n1p3 at /run/media/you/Windows"
  out=${out#* at }
  MOUNT_POINT=${out%.}
}

find_fonts() {
  local cand dev
  local -a parts locked
  if [[ -n $FROM ]]; then
    SRC=$(fonts_dir_in "$FROM") || die "No Windows fonts (segoeui.ttf) found in: $FROM"
    info "Using fonts from $SRC"
    return
  fi

  while IFS= read -r cand; do
    if SRC=$(fonts_dir_in "$cand"); then
      info "Found Windows fonts in $SRC"
      return
    fi
  done < <(mounted_candidates | sort -u)
  SRC=""

  mapfile -t parts < <(unmounted_ntfs)
  mapfile -t locked < <(bitlocker_parts)

  if ((CHECK_ONLY)); then
    if ((${#parts[@]})); then
      info "Not mounted yet. These NTFS partitions would be mounted read-only and checked: ${parts[*]}"
    fi
    ((${#locked[@]})) && warn "BitLocker-encrypted partitions can't be read: ${locked[*]}"
    return 0
  fi

  if ((${#parts[@]})) && have udisksctl; then
    info "Looking at NTFS partitions (mounted read-only, Windows is never modified)."
    info "GNOME may ask for your password to mount them."
    for dev in "${parts[@]}"; do
      try_mount "$dev" || continue
      if SRC=$(fonts_dir_in "$MOUNT_POINT"); then
        info "Found Windows fonts on $dev"
        return
      fi
    done
  fi
  SRC=""

  if ((${#locked[@]})); then
    warn "Your Windows partition is encrypted with BitLocker (${locked[*]}), so Linux can't read it."
  fi
  die "Couldn't find Windows fonts. Copy the C:\\Windows\\Fonts folder from Windows
      to a USB stick or a shared partition, then run:  ./install.sh --from /path/to/Fonts"
}

# ---------------------------------------------------------------- screen

detect_scale() {
  local scale=""
  if have gdctl; then
    scale=$(gdctl show 2>/dev/null | awk '/Scale:/ { print $NF; exit }' || true)
  fi
  if [[ -z $scale && -f $CONFIG_HOME/monitors.xml ]]; then
    scale=$(sed -n 's:.*<scale>\([0-9.]*\)</scale>.*:\1:p' "$CONFIG_HOME/monitors.xml" | head -n1)
  fi
  if [[ -z $scale ]] && gsettings_has_key org.gnome.desktop.interface scaling-factor; then
    local factor
    factor=$(gsettings get org.gnome.desktop.interface scaling-factor | awk '{ print $NF }')
    [[ $factor != 0 ]] && scale=$factor
  fi
  printf '%s' "$scale"
}

# low (100%), integer (200%, 300%), fractional (125%, 166%...) or unknown
scale_kind() {
  awk -v s="$1" 'BEGIN {
    if (s == "") { print "unknown"; exit }
    r = int(s + 0.5)
    if (s < 1.05) print "low"
    else if (s - r < 0.02 && r - s < 0.02) print "integer"
    else print "fractional" }'
}

percent() { awk -v s="$1" 'BEGIN { printf "%d%%", s * 100 + 0.5 }'; }

PROFILE=""
SCALE=""
SCALE_KIND="unknown"

choose_profile() {
  SCALE=$(detect_scale)
  SCALE_KIND=$(scale_kind "$SCALE")
  if [[ -n $SCALE ]]; then info "Display scale: $(percent "$SCALE")"; else info "Display scale: unknown"; fi

  if [[ -n $SCREEN ]]; then
    PROFILE=$SCREEN
  elif ((CHECK_ONLY)); then
    case $SCALE_KIND in low) PROFILE=lcd ;; *) PROFILE=hidpi ;; esac
    info "Suggested profile: $PROFILE (an OLED screen would use: oled)"
    return
  elif ask_yn "Is your screen OLED? Most screens are not; check your laptop or monitor specs." n; then
    PROFILE=oled
  elif [[ $SCALE_KIND == low ]]; then
    PROFILE=lcd
  else
    PROFILE=hidpi
  fi

  case $PROFILE in
    hidpi) info "Profile: hidpi (Microsoft's hinting, grayscale smoothing)" ;;
    oled) info "Profile: oled (Microsoft's hinting, grayscale smoothing; color smoothing would fringe on OLED)" ;;
    lcd) info "Profile: lcd (Microsoft's hinting, ClearType-style ${SUBPIXEL^^} color smoothing)" ;;
  esac
  if [[ $SCALE_KIND == fractional ]]; then
    warn "Fractional scaling ($(percent "$SCALE")) softens text in older apps."
    warn "For the sharpest text pick 100% or 200% in Settings > Displays > Scale."
  fi
}

# ---------------------------------------------------------------- install steps

install_fonts() {
  mkdir -p "$FONT_DIR"
  if [[ $(realpath "$SRC") == $(realpath "$FONT_DIR") ]]; then
    info "Fonts are already in $FONT_DIR"
  else
    local count
    count=$(find "$SRC" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.ttc' -o -iname '*.otf' \) | wc -l)
    info "Copying $count font files to $FONT_DIR ..."
    find "$SRC" -maxdepth 1 -type f \( -iname '*.ttf' -o -iname '*.ttc' -o -iname '*.otf' \) \
      -exec cp -f --no-preserve=mode,ownership -t "$FONT_DIR" {} +
  fi
  chmod 644 "$FONT_DIR"/*
  record fonts "$FONT_DIR"
  info "$(du -sh "$FONT_DIR" | cut -f1) installed. Bitmap .fon fonts are skipped (Linux ignores them)."

  if ((DO_EMOJI)); then
    mkdir -p "$FLAG_DIR"
    cp -f "$REPO_DIR/fonts/FlagEmoji.ttf" "$REPO_DIR/fonts/OFL.txt" "$FLAG_DIR/"
    chmod 644 "$FLAG_DIR"/*
    record flagfont "$FLAG_DIR"
    info "Installed Flag Emoji (real flags next to Windows emoji)."
  elif [[ -d $FLAG_DIR ]]; then
    rm -rf "$FLAG_DIR"
    info "Removed Flag Emoji (Windows emoji turned off)."
  fi
}

write_fontconfig() {
  local rgba="none" lcdfilter=""
  if [[ $PROFILE == lcd ]]; then
    rgba=$SUBPIXEL
    lcdfilter='
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>'
  fi

  local emoji=""
  if ((DO_EMOJI)); then
    emoji='
  <!-- Emoji: Windows 11 Segoe UI Emoji. It has no flag artwork (Windows shows
       "TN" letters), so "Flag Emoji" (a flags-only subset of the open-source
       Noto Color Emoji) comes first; every other emoji falls through to Segoe. -->
  <alias binding="strong">
    <family>emoji</family>
    <prefer>
      <family>Flag Emoji</family>
      <family>Segoe UI Emoji</family>
      <family>Noto Color Emoji</family>
    </prefer>
  </alias>
  <alias binding="same">
    <family>Flag Emoji</family>
    <default><family>emoji</family></default>
  </alias>
  <!-- Hide the flag letters in Segoe UI Emoji/Symbol from font fallback -->
  <match target="scan">
    <test name="family"><string>Segoe UI Emoji</string></test>
    <edit name="charset" mode="assign">
      <minus><name>charset</name><charset><range><int>0x1F1E6</int><int>0x1F1FF</int></range></charset></minus>
    </edit>
  </match>
  <match target="scan">
    <test name="family"><string>Segoe UI Symbol</string></test>
    <edit name="charset" mode="assign">
      <minus><name>charset</name><charset><range><int>0x1F1E6</int><int>0x1F1FF</int></range></charset></minus>
    </edit>
  </match>
'
  fi

  mkdir -p "$FC_DIR"
  cat >"$FC_FILE" <<EOF
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<!--
  Written by gnome-windows-fonts $VERSION (screen profile: $PROFILE).
  Remove it with ./uninstall.sh, or delete this file and run: fc-cache -f
-->
<fontconfig>

  <!-- Generic families resolve to the Windows fonts, like on Windows -->
  <alias binding="strong">
    <family>sans-serif</family>
    <prefer><family>Segoe UI</family><family>Arial</family><family>Tahoma</family></prefer>
  </alias>
  <alias binding="strong">
    <family>system-ui</family>
    <prefer><family>Segoe UI</family></prefer>
  </alias>
  <alias binding="strong">
    <family>serif</family>
    <prefer><family>Times New Roman</family><family>Cambria</family></prefer>
  </alias>
  <alias binding="strong">
    <family>monospace</family>
    <prefer><family>Consolas</family><family>Courier New</family></prefer>
  </alias>
$emoji
  <!-- Old names that documents and websites still ask for -->
  <alias binding="same"><family>MS Shell Dlg</family><prefer><family>Microsoft Sans Serif</family></prefer></alias>
  <alias binding="same"><family>MS Shell Dlg 2</family><prefer><family>Tahoma</family></prefer></alias>
  <alias binding="same"><family>Helvetica</family><prefer><family>Arial</family></prefer></alias>
  <alias binding="same"><family>Times</family><prefer><family>Times New Roman</family></prefer></alias>
  <alias binding="same"><family>Courier</family><prefer><family>Courier New</family></prefer></alias>

  <!-- Render the Windows fonts the Windows way: Microsoft's own hinting
       instructions instead of FreeType's auto-hinter. -->
  <match target="font">
    <test name="file" compare="contains"><string>$FONT_DIR/</string></test>
    <edit name="antialias" mode="assign"><bool>true</bool></edit>
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="autohint" mode="assign"><bool>false</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintfull</const></edit>
    <edit name="rgba" mode="assign"><const>$rgba</const></edit>$lcdfilter
    <!-- Some CJK fonts carry tiny pixel bitmaps; always use the outlines -->
    <edit name="embeddedbitmap" mode="assign"><bool>false</bool></edit>
  </match>

</fontconfig>
EOF
  if have xmllint && ! xmllint --noout "$FC_FILE" 2>/dev/null; then
    rm -f "$FC_FILE"
    die "Generated font rules were invalid and have been removed (please report this)."
  fi
  record fontconfig "$FC_FILE"
  info "Font rules: $FC_FILE"
  info "Rebuilding the font cache..."
  fc-cache -f "$DATA_HOME/fonts" >/dev/null 2>&1 || fc-cache -f >/dev/null 2>&1 || true
}

gs_set() { # schema key value  (saves the original value once)
  local schema=$1 key=$2 value=$3 old
  gsettings_has_key "$schema" "$key" || return 0
  old=$(gsettings get "$schema" "$key")
  recorded gsettings "$schema" "$key" || record gsettings "$schema" "$key" "$old"
  gsettings set "$schema" "$key" "$value"
}

setup_gnome() {
  if ! gsettings_has_key org.gnome.desktop.interface font-name; then
    note "GNOME settings not found; skipping. Pick Segoe UI in your desktop's font settings."
    return
  fi
  local s=org.gnome.desktop.interface
  gs_set $s font-name "'Segoe UI $UI_SIZE'"
  gs_set $s document-font-name "'Calibri 12'"
  gs_set $s monospace-font-name "'Consolas 11'"
  gs_set org.gnome.desktop.wm.preferences titlebar-font "'Segoe UI Bold $UI_SIZE'"
  # GNOME 47+: "automatic" turns hinting off at 200%; "manual" lets the fonts use their hints
  gs_set $s font-rendering "'manual'"
  gs_set $s font-hinting "'full'"
  if [[ $PROFILE == lcd ]]; then
    gs_set $s font-antialiasing "'rgba'"
    gs_set $s font-rgba-order "'$SUBPIXEL'"
  else
    gs_set $s font-antialiasing "'grayscale'"
  fi
  info "Interface: Segoe UI $UI_SIZE, documents: Calibri 12, monospace: Consolas 11"
  info "Hinting: full (Microsoft's hints), smoothing: $([[ $PROFILE == lcd ]] && echo "color ${SUBPIXEL^^}" || echo grayscale)"

  # Keep letter spacing even in GTK 4 apps while glyph outlines use the hints
  if [[ ! -f $GTK4_INI ]]; then
    mkdir -p "${GTK4_INI%/*}"
    printf '[Settings]\ngtk-hint-font-metrics=false\n' >"$GTK4_INI"
    record gtk4ini created "$GTK4_INI"
  elif ! grep -q '^gtk-hint-font-metrics' "$GTK4_INI"; then
    if grep -q '^\[Settings\]' "$GTK4_INI"; then
      sed -i '/^\[Settings\]/a gtk-hint-font-metrics=false' "$GTK4_INI"
    else
      printf '\n[Settings]\ngtk-hint-font-metrics=false\n' >>"$GTK4_INI"
    fi
    record gtk4ini added "$GTK4_INI"
  fi
}

setup_flatpak() {
  have flatpak || return 0
  if flatpak override --user --show 2>/dev/null | grep -q 'xdg-config/fontconfig:ro'; then
    info "Flatpak apps can already read the font rules."
    return
  fi
  if flatpak override --user --filesystem=xdg-config/fontconfig:ro; then
    record flatpak fontconfig
    info "Flatpak apps can now read the font rules (read-only)."
  fi
}

setup_firefox() {
  local profile js count=0
  while IFS= read -r profile; do
    js="$profile/user.js"
    if [[ -f $js ]]; then
      firefox_strip_block "$js"
      recorded firefox "$js" || record firefox "$js" appended
    else
      : >"$js"
      record firefox "$js" created
    fi
    {
      printf '%s\n' "$FF_BEGIN"
      printf '%s\n' 'user_pref("font.name-list.emoji", "Flag Emoji, Segoe UI Emoji, Noto Color Emoji, Twemoji Mozilla");'
      printf '%s\n' "$FF_END"
    } >>"$js"
    count=$((count + 1))
  done < <(firefox_profiles)
  if ((count)); then
    info "Firefox: Windows emoji set in $count profile(s). Restart Firefox to see it."
  else
    note "Firefox profile not found; skipping."
  fi
}

# Windows emoji turned off on a re-run: take our block back out of Firefox
remove_firefox_emoji() {
  local profile js
  while IFS= read -r profile; do
    js="$profile/user.js"
    if [[ -f $js ]] && grep -qxF "$FF_BEGIN" "$js"; then
      firefox_strip_block "$js"
      info "Firefox: removed the Windows emoji setting ($profile)"
    fi
  done < <(firefox_profiles)
}

setup_libreoffice() {
  local -a regs
  local reg backup items=""
  if libreoffice_running; then
    warn "LibreOffice is open. Close it and run ./install.sh again to set Word-style fonts."
    return
  fi
  mapfile -t regs < <(libreoffice_registries)
  if ((${#regs[@]} == 0)) && have soffice; then
    info "Creating a LibreOffice profile first..."
    timeout 120 soffice --headless --norestore --terminate_after_init >/dev/null 2>&1 || true
    mapfile -t regs < <(libreoffice_registries)
  fi
  if ((${#regs[@]} == 0)); then
    note "LibreOffice not found; skipping."
    return
  fi

  lo_item() { items+="<item oor:path=\"/org.openoffice.Office.Writer/$1\"><prop oor:name=\"$2\" oor:op=\"fuse\"><value>$3</value></prop></item>\\n"; }
  # Word's classic Office theme. Heights are in 1/100 mm: 388 = 11 pt.
  lo_item DefaultFont Standard Calibri
  lo_item DefaultFont Heading "Calibri Light"
  lo_item DefaultFont List Calibri
  lo_item DefaultFont Caption Calibri
  lo_item DefaultFont Index Calibri
  lo_item DefaultFont StandardHeight 388
  lo_item DefaultFont ListHeight 388
  # Arabic, Hebrew and other complex scripts: Word uses Arial body, Times New Roman headings
  lo_item DefaultFontCTL Standard Arial
  lo_item DefaultFontCTL Heading "Times New Roman"
  lo_item DefaultFontCTL List Arial
  lo_item DefaultFontCTL Caption Arial
  lo_item DefaultFontCTL Index Arial
  lo_item DefaultFontCTL StandardHeight 388
  lo_item DefaultFontCTL ListHeight 388

  for reg in "${regs[@]}"; do
    backup="$STATE_DIR/libreoffice-$(printf '%s' "$reg" | md5sum | cut -c1-8).xcu"
    [[ -f $backup ]] || cp "$reg" "$backup"
    libreoffice_strip_fonts "$reg"
    sed -i "s#</oor:items>#${items}</oor:items>#" "$reg"
    if have xmllint && ! xmllint --noout "$reg" 2>/dev/null; then
      cp "$backup" "$reg"
      warn "Couldn't update $reg safely; left it unchanged."
      continue
    fi
    recorded libreoffice "$reg" || record libreoffice "$reg" "$backup"
    info "LibreOffice: new documents use Calibri 11 / Calibri Light headings ($reg)"
  done
}

# ---------------------------------------------------------------- main

printf '%sgnome-windows-fonts %s%s: Windows fonts and Windows-style text rendering for Linux\n' "$BOLD" "$VERSION" "$RESET"
((CHECK_ONLY)) && printf '%sCheck mode: nothing will be changed.%s\n' "$DIM" "$RESET"

step "1/6  Finding your Windows fonts"
find_fonts

step "2/6  Choosing rendering for your screen"
choose_profile

if ((CHECK_ONLY)); then
  step "Apps found"
  if gsettings_has_key org.gnome.desktop.interface font-name; then info "GNOME: yes"; else info "GNOME: no"; fi
  if have flatpak; then info "Flatpak: yes"; else info "Flatpak: no"; fi
  info "Firefox profiles: $(firefox_profiles | wc -l)"
  info "LibreOffice: $({ have soffice || [[ -n $(libreoffice_registries) ]]; } && echo yes || echo no)"
  if [[ -z $SRC ]]; then
    printf '\nWindows fonts are not mounted yet; the installer will look for them on your NTFS partitions.\n'
  fi
  exit 0
fi

if [[ -z $DO_EMOJI ]]; then
  if ask_yn "Use Windows 11 emoji (with real flags)?" y; then DO_EMOJI=1; else DO_EMOJI=0; fi
fi
if [[ -z $DO_LIBREOFFICE ]]; then
  if ask_yn "Make LibreOffice start new documents in Calibri, like Word?" y; then DO_LIBREOFFICE=1; else DO_LIBREOFFICE=0; fi
fi

mkdir -p "$STATE_DIR"

step "3/6  Installing fonts for your user"
install_fonts

step "4/6  Writing font rules"
write_fontconfig

step "5/6  GNOME settings"
if ((DO_GNOME)); then setup_gnome; else note "Skipped (--no-gnome)."; fi

step "6/6  Apps"
((DO_FLATPAK)) && setup_flatpak
if ((DO_FIREFOX)); then
  if ((DO_EMOJI)); then setup_firefox; else remove_firefox_emoji; fi
fi
((DO_LIBREOFFICE)) && setup_libreoffice

printf '\n%sDone.%s Check it with:  fc-match sans-serif   (should say "Segoe UI")\n' "$BOLD" "$RESET"
printf 'Log out and back in once so every app picks up the new fonts.\n'
printf 'To undo everything:  %s/uninstall.sh\n' "$REPO_DIR"

# gnome-windows-fonts

Make text on Linux look like Windows, using the fonts from **your own Windows installation**.

One script copies the Windows fonts (Segoe UI, Calibri, Consolas, Arial, Times New Roman and about 200 more) from your dual-boot partition, makes Linux use them the way Windows does, and renders them with Microsoft's own hinting so text is as crisp as on Windows. Everything is per-user, needs no `sudo`, and is fully undone by `./uninstall.sh`.

![Fedora defaults compared with gnome-windows-fonts](docs/before-after.png)

## What it does

- **Installs the real fonts** from your Windows partition, mounted read-only (Windows is never modified). No look-alikes: Arial is Arial, not Liberation Sans.
- **Maps Linux's generic fonts like Windows does.** `sans-serif` and `system-ui` become Segoe UI, `serif` becomes Times New Roman, and `monospace` becomes Consolas. Old names like Helvetica and MS Shell Dlg map to their Windows fonts.
- **Renders them the Windows way.** Microsoft spent years hand-tuning hinting instructions inside these fonts; Linux normally ignores them. Here they're used, with smoothing picked for your screen.
- **Sets GNOME's fonts:** Segoe UI for the interface, Calibri for documents, Consolas for code.
- **Windows 11 emoji with real flags.** Segoe UI Emoji has no flag artwork (Windows shows 🇹🇳 as "TN"), so a small flags-only font made from Google's open-source Noto fills them in.
- **Apps:** lets Flatpak apps read the font rules, sets Firefox's emoji font, and makes LibreOffice start new documents in Calibri 11 like Word (Arial and Times New Roman for Arabic and other complex scripts, as in Word).

## Requirements

- Linux with fontconfig (any distro). The interface settings need GNOME; the rest works on any desktop.
- A Windows you own: a dual-boot partition, or a copy of `C:\Windows\Fonts`.
- `udisks2` (`udisksctl`) to mount the Windows partition. It's installed on almost every desktop distro.

## Install

```bash
git clone https://github.com/mhamdim7/gnome-windows-fonts.git
cd gnome-windows-fonts
./install.sh --check    # optional: shows what it found, changes nothing
./install.sh
```

The installer asks two or three questions: whether your screen is OLED, whether you want Windows emoji, and whether LibreOffice should use Word's fonts. GNOME may ask for your password once to mount the Windows partition. When it's done, **log out and back in** so every app picks up the fonts.

**Windows partition encrypted with BitLocker, or no dual boot?** Copy `C:\Windows\Fonts` to a USB stick from Windows, then:

```bash
./install.sh --from /run/media/$USER/USB/Fonts
```

## Screen profiles

The right rendering depends on the screen, so the installer checks your display scale and asks whether it's OLED.

| Screen | Profile | Smoothing |
|---|---|---|
| 200% / 300% scale (HiDPI) | `hidpi` | Grayscale + Microsoft hinting |
| Any OLED | `oled` | Grayscale (color smoothing gives colored fringes on OLED) |
| 100% scale LCD | `lcd` | ClearType-style color smoothing, the real Windows look |

Fractional scales like 125% or 166% work, but older apps are drawn at a bigger size and shrunk, which softens text. For the sharpest result use 100% or 200%. To pick a profile yourself, run `./install.sh --screen lcd` (or `hidpi`, `oled`); add `--subpixel bgr` for BGR panels.

![Hinting compared: none, slight, full](docs/hinting-zoom.png)
*Segoe UI zoomed in at 200%: no hinting (GNOME's default), slight, and full (Microsoft's hints).*

## Options

| Option | What it does |
|---|---|
| `--from DIR` | Copy fonts from DIR: a `Fonts` folder, a `Windows` folder or a partition root |
| `--screen hidpi\|oled\|lcd` | Skip screen detection |
| `--subpixel rgb\|bgr` | Subpixel order for `--screen lcd` (default `rgb`) |
| `--ui-size N` | Interface font size in points (default 11) |
| `--no-emoji` | Keep your current emoji |
| `--no-gnome` / `--no-flatpak` / `--no-firefox` / `--no-libreoffice` | Skip that part |
| `--yes` | No questions; use the defaults |
| `--check` | Only report what it would use |

It's safe to run again, for example after switching screens or to change the profile. Your original settings stay saved.

## Undo

```bash
./uninstall.sh              # restore everything
./uninstall.sh --keep-fonts # restore the settings but keep the Windows fonts installed
```

The installer logs each change to `~/.local/state/gnome-windows-fonts/actions`. Uninstall replays that log in reverse: it restores each GNOME setting to its previous value and removes only the lines it added to your Firefox and GTK files.

## What it changes

| Where | What |
|---|---|
| `~/.local/share/fonts/windows/` | The copied Windows fonts |
| `~/.local/share/fonts/flag-emoji/` | Flag Emoji font and its OFL license |
| `~/.config/fontconfig/conf.d/50-gnome-windows-fonts.conf` | Font mapping and rendering rules |
| GNOME settings | Interface, document, monospace and title bar fonts; hinting; smoothing |
| `~/.config/gtk-4.0/settings.ini` | One line, `gtk-hint-font-metrics=false`, which keeps letter spacing even |
| Flatpak user overrides | Read-only access to `~/.config/fontconfig` |
| Firefox `user.js` (each profile) | One marked block: the emoji font list |
| LibreOffice settings | Writer's default fonts |

## FAQ

**Why aren't the fonts included in this repo?**
Microsoft's fonts are licensed with Windows and can't be redistributed. That's why the script copies them from a Windows you own.

**Flags show as letters ("TN") in Chrome, VS Code or Discord.**
Chrome and Electron apps choose one emoji font for every emoji and read flags straight from it. Segoe UI Emoji contains only flag letters, which is exactly what Chrome does on Windows too. Firefox and GTK apps show real flags. To get flags in Chrome instead, run `./install.sh --no-emoji`; your emoji then go back to Noto.

**The interface text is too big or too small.**
```bash
gsettings set org.gnome.desktop.interface font-name 'Segoe UI 10'
```
or reinstall with `--ui-size 10`. Windows itself uses 9 pt.

**The Windows partition won't mount.**
If Windows was shut down with Fast Startup on, or hibernated, Linux may refuse to mount it. Boot Windows, turn off Fast Startup (Control Panel → Power Options → Choose what the power buttons do), and shut down normally. Or use `--from`.

**I use KDE or another desktop.**
The fonts, mapping, rendering rules and app settings all work. Set Segoe UI as the interface font in your desktop's own settings.

## License

- Scripts: MIT, see [LICENSE](LICENSE).
- `fonts/FlagEmoji.ttf`: the flag emoji of [Noto Color Emoji](https://github.com/googlefonts/noto-emoji) (Copyright 2013 Google LLC), renamed and distributed under the [SIL Open Font License 1.1](fonts/OFL.txt). Rebuild it with `tools/build-flag-emoji.sh`.
- Microsoft's fonts are not included and remain under Microsoft's license.

Not affiliated with Microsoft or GNOME. Windows, Segoe and the other font names are trademarks of their owners.

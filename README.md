# Background Lock

An [Omarchy](https://omarchy.org) shell plugin that switches your theme and
desktop background on a **sunrise/sunset schedule**, and **locks a chosen
wallpaper to each period** so it survives manual theme switches.

![Background Lock panel](screenshot.png)

## Features

- ☀️ **Day / 🌙 night periods** driven by real sunrise & sunset times
  (queried from [wttr.in](https://wttr.in), honoring the location configured
  in the Omarchy weather widget).
- **Per-period theme + wallpaper** — pick any installed theme and any of its
  backgrounds for day and for night.
- **Background lock** — if the theme changes through any other path (manual
  `omarchy theme set`, the theme switcher, ...), the period's wallpaper is
  re-applied automatically.
- **Bar pill** showing the active period (sun by day, moon by night); click it
  to open the panel.
- **Panel** with live sunrise/sunset times, theme & wallpaper pickers with
  previews, and manual day/night switching (the schedule takes over again at
  the next boundary).
- **Fully self-contained** — no external helper scripts, no systemd units to
  install. Everything runs inside the shell via QML.

## Install

```bash
omarchy plugin add https://github.com/xiaowei2479-crypto/omarchy-background-lock.git --enable
```

Then place the widget where you like it:

```bash
omarchy bar move xiaowei2479.background-lock --section center
```

### Upgrading

```bash
omarchy plugin update xiaowei2479.background-lock --yes
omarchy-restart-shell   # required: the running background service only
                        # picks up new code on a full shell restart
```

`omarchy-shell shell reloadPlugins` alone is not enough — the service
keeps running its old logic until the shell restarts.

## Uninstall

```bash
omarchy plugin remove xiaowei2479.background-lock
```

This removes the plugin only; your settings in
`~/.local/state/omarchy/settings/background-lock.json` are kept, so
re-installing picks up where you left off. Delete that file (and
`~/.local/state/omarchy/sun-theme-state.json`) if you want a clean slate.

## Usage

Click the sun/moon pill in the bar to open the panel:

- **白天 / 夜晚 (Day / Night)** — choose the theme and wallpaper for each
  period. The wallpaper dropdown lists the backgrounds shipped with the
  selected theme plus any in `~/.config/omarchy/backgrounds/<theme>/`.
  Leave it on "（主题默认）" to use the theme's own default background.
- **手动切换 (Manual switch)** — jump to day or night immediately. The
  automatic schedule resumes at the next sunrise/sunset.
- **切换依据 (Schedule)** — the sunrise/sunset times the schedule is based on.

## Configuration

Settings live in `~/.local/state/omarchy/settings/background-lock.json`:

```json
{
  "day_theme": "Rose Pine",
  "night_theme": "Tokyo Night",
  "day_wallpaper": "/path/to/day.png",
  "night_wallpaper": "/path/to/night.png"
}
```

Edit it directly or through the panel — the service watches the file and
re-applies on change.

## Location

Sun times come from wttr.in. The location resolves in this order:

1. An optional `"location"` override in the plugin config (advanced).
2. The **shared weather-widget location** — the panel's location field edits
   it through `omarchy-weather-location`, so the plugin and the weather
   widget always agree (coordinates are preferred over the name).
3. IP auto-detect, when neither is set.

The panel's schedule section shows the effective location and its source.

## How it works

- A singleton **service** reads the config, queries wttr.in for sunrise/sunset,
  and on a one-minute timer computes the active period. When the period flips
  it runs `omarchy theme set <theme>` and `omarchy theme bg set <wallpaper>`.
- A `FileView` watches `current/theme.name`; on an external theme change the
  period wallpaper is re-applied (background lock).
- The bar widget reads a small state file
  (`~/.local/state/omarchy/sun-theme-state.json`) to render the pill and panel.

![Background Lock panel](preview.png)

## Requirements

- Omarchy (Quickshell-based shell)
- `curl` (for the wttr.in query) — already present on Omarchy

## License

[MIT](LICENSE)

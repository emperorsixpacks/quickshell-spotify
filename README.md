# quickshell-spotify

A now-playing popup for [Quickshell](https://quickshell.org) on Hyprland (any wlroots compositor that supports layer-shell). Click a waybar button and get your current track, controls and **synced lyrics**.

## Features

- Album art with a blurred-cover backdrop, title, artist, seek bar, shuffle / prev / play / next / repeat
- **Synced lyrics** from [lrclib.net](https://lrclib.net) that scroll along with the song (click a line to seek)
- **Share a lyric as an image** – pick up to 6 lines, preview the card, copy it to the clipboard or save it to `~/Pictures/Lyrics/`
- **Player / Lyrics switch** – the lyrics view hides the cover and gives the lyrics the whole popup
- **Audio visualizer** – bars on the cover (or above the lyrics) driven by [cava](https://github.com/karlstav/cava); toggle it with the chart button
- **Pin** it so it stays open across windows and workspaces
- **Drag** it anywhere on the screen from any empty spot
- **Resizable** from every edge and corner, with a layout that adapts (big cover → compact header → player only). Double-click an edge to reset
- Works with any MPRIS player; prefers Spotify

## Requirements

- Quickshell ≥ 0.3 (uses `Quickshell.Services.Mpris`)
- `playerctl` (for the waybar module)
- `wl-clipboard` and `libnotify` (only for the share-as-image feature)
- `cava` (only for the visualizer; `sudo dnf install cava` / `pacman -S cava`). The popup uses cava's PulseAudio input, which PipeWire provides, so it works even when your cava build lacks PipeWire support (Fedora's does)
- A Nerd Font (`JetBrainsMono Nerd Font`) for icons

## Install

```bash
git clone https://github.com/emperorsixpacks/quickshell-spotify
cd quickshell-spotify
./install.sh            # or ./install.sh /path/to/quickshell/config
qs kill; qs             # reload quickshell
```

This copies `SpotifyWindow.qml` into `<config>/SpotifyApp/`, adds `import "SpotifyApp"` and `SpotifyWindow {}` to your `shell.qml`, and installs a minimal `CustomTheme/Theme.qml` if you don't have one. The popup reads four things from that theme: `fontFamily`, `background`, `on_background` and `primary` – edit them to match your setup.

### Waybar button

Merge `examples/waybar/spotify-module.jsonc` into your waybar config, add `"custom/spotify"` to a `modules-*` list, and add the styles from `examples/waybar/spotify.css`.

- Click: open / close the popup
- Middle-click: play / pause
- Scroll: next / previous track

## IPC

```
qs ipc call spotify toggle      # open / close
qs ipc call spotify open
qs ipc call spotify close
qs ipc call spotify pin         # toggle pin
qs ipc call spotify lyrics      # toggle the lyrics-first layout
qs ipc call spotify share       # start picking lyric lines to share
qs ipc call spotify viz         # toggle the audio visualizer
qs ipc call spotify size 400 680
```

Bind them in Hyprland, e.g. `bind = SUPER, M, exec, qs ipc call spotify toggle`.

Keys inside the popup: `Esc` closes (or steps back out of share mode), `L` toggles lyrics, `Space` plays / pauses.

## Notes

- Lyrics come from lrclib.net, looked up by artist, title, album and duration, with a search fallback. Not every song has them.
- Position and size reset to defaults when quickshell restarts (double-click an edge to reset them any time).
- The popup lives on a full-screen transparent overlay; only the card itself receives clicks, so everything else passes through.

## License

MIT

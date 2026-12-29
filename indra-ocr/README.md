# Indra OCR for Noctalia

A Noctalia v5 bar widget that captures the screen, runs
[indra-ocr](https://pypi.org/project/indra-ocr/) on it, and copies the
recognized text to the clipboard.

One left click does the whole pipeline:

```
grim region capture -> indra-ocr --format text -> clipboard
```

Right click (or `capture_mode = "region"`) selects a rectangle with `slurp`
first, so only that part of the screen is sent to indra-ocr.

The capture and OCR run asynchronously, so the bar and shell stay responsive.
The widget shows a spinner-style state while OCR is running, a check on success,
and an alert icon on failure. A notification reports the character count when
the text is copied.

By default the widget leaves the top/bottom bar strip out of the capture, so bar
labels (clock, CPU, notifications, and so on) do not pollute the recognized
text. grim captures a region starting below/above the bar, using Noctalia's
effective bar geometry; no extra image-processing tool is needed.

## Requirements

- Noctalia 5.4+ (`plugin_api = 26`)
- [`indra-ocr`](https://pypi.org/project/indra-ocr/) on `PATH`
- `grim` on `PATH` for screen and region captures
- `slurp` on `PATH` for region selection
- Compositor support for window capture (`ext-image-copy-capture-v1` and
  `ext-foreign-toplevel-image-capture-source-manager-v1`) to use focused-window
  OCR

The commands can also be given as absolute paths in the widget settings.

## Install

This plugin ships in the [noctalia-plugins](https://github.com/npnpatidar/noctalia-plugins) repository. Add that repository as a Noctalia plugin source and enable the plugin:

```sh
noctalia msg plugins source add noctalia-plugins git https://github.com/npnpatidar/noctalia-plugins
noctalia msg plugins enable naresh/indra-ocr
```

With Home Manager, declare the repository in `programs.noctalia.settings.plugins.source` and enable `naresh/indra-ocr`.

Then add **Indra OCR** from **Settings → Bar → Add widget**.

## Usage

| Action | Behavior |
| --- | --- |
| Left click | Capture according to `capture_mode`, OCR it, and copy the text. |
| Right click | Select a screen region with `slurp` and OCR only that rectangle. |

The default capture mode is **All outputs**. Set it to **Focused output** to
capture only the focused monitor, **Focused window** to capture the active
window, or **Selected region** to select a rectangle on every left click. The
full-resolution image is written to the plugin data directory and deleted after
OCR. Bar exclusion is skipped for region and window captures.

Focused-window capture goes through Noctalia's own `screenshot-window` command,
so it does not depend on a compositor-specific CLI. It requires compositor
support for `ext-image-copy-capture-v1` and
`ext-foreign-toplevel-image-capture-source-manager-v1`; if the compositor does
not offer window capture, the widget reports an error.

### OCR variants (IPC)

The commands are compositor-independent: anything that can run a shell command,
or send a Noctalia IPC command, can trigger them.

| Variant | Event | Capture |
| --- | --- | --- |
| Full screen | `ocr-screen` (alias `ocr-fullscreen`) | Every output with `grim`. |
| Focused window | `ocr-window` | Focused window via Noctalia. |
| Selected region | `ocr-region` | A rectangle selected with `slurp`. |
| Configured mode | `run` / `ocr` | Uses the `capture_mode` setting. |

```sh
# Full-screen OCR (all outputs), then copy the text.
noctalia msg plugin naresh/indra-ocr:ocr focused ocr-screen

# Focused-window OCR.
noctalia msg plugin naresh/indra-ocr:ocr focused ocr-window

# Region OCR with slurp.
noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region

# Configured capture_mode.
noctalia msg plugin naresh/indra-ocr:ocr focused run

# Test the OCR path with an existing image (skips the screenshot).
noctalia msg plugin naresh/indra-ocr:ocr focused run /path/to/image.png
```

A path payload is useful for smoke tests and troubleshooting. It is not deleted
by the plugin.

### Keyboard shortcuts

Noctalia plugins cannot register global keys themselves, so bind the IPC
commands in your compositor. The key choices are yours: the Print-style
mapping below is only a starting point, and you can change any key to fit your
workflow. If a key is already used by your screenshot bindings, remap one of
the two.

Niri:

```kdl
binds {
    Print      { spawn "noctalia" "msg" "plugin" "naresh/indra-ocr:ocr" "focused" "ocr-screen"; }
    Mod+Print  { spawn "noctalia" "msg" "plugin" "naresh/indra-ocr:ocr" "focused" "ocr-window"; }
    Ctrl+Print { spawn "noctalia" "msg" "plugin" "naresh/indra-ocr:ocr" "focused" "ocr-region"; }
}
```

Umbriel:

```toml
"Print" = "spawn noctalia msg plugin naresh/indra-ocr:ocr focused ocr-screen"
"Mod+Print" = "spawn noctalia msg plugin naresh/indra-ocr:ocr focused ocr-window"
"Ctrl+Print" = "spawn noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region"
```

Hyprland and Sway use the same commands with their exec binding syntax:

```text
# Hyprland
bind = , Print, exec, noctalia msg plugin naresh/indra-ocr:ocr focused ocr-screen
bind = SUPER, Print, exec, noctalia msg plugin naresh/indra-ocr:ocr focused ocr-window
bind = CTRL, Print, exec, noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region

# Sway
bindsym Print exec noctalia msg plugin naresh/indra-ocr:ocr focused ocr-screen
bindsym $mod+Print exec noctalia msg plugin naresh/indra-ocr:ocr focused ocr-window
bindsym Ctrl+Print exec noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region
```

## Settings

Widget settings are edited from the bar widget's settings dialog.

| Setting | Default | Description |
| --- | --- | --- |
| `exclude_bar` | `true` | Leave the bar strip out of the screenshot before OCR. |
| `bar_name` | empty | Bar from `bar.order` to exclude. Empty uses the first bar. |
| `capture_mode` | `all` | `all` captures every output; `focused` captures the focused output; `window` captures the focused window; `region` selects a rectangle with `slurp`. |
| `indra_ocr_path` | `indra-ocr` | OCR executable, on `PATH` or an absolute path. |
| `ocr_timeout` | `300` | Seconds before `indra-ocr` is stopped. Range `5`–`3600`. |
| `grim_path` | `grim` | Screenshot executable, on `PATH` or an absolute path. |
| `slurp_path` | `slurp` | Region selector executable, on `PATH` or an absolute path. |
| `noctalia_path` | `noctalia` | Noctalia executable used for focused-window capture, on `PATH` or an absolute path. |
| `math` | `false` | Pass `--math` to write formulas as LaTeX. |
| `keep_furniture` | `false` | Pass `--keep-furniture` to keep headers and footers. |
| `notify` | `true` | Notify on success and failure. |
| `glyph` | `text-recognition` | Idle bar icon. |

## Notes

- A full-screen OCR can take several seconds. The widget runs `indra-ocr`
  detached from Noctalia's 60-second `runAsync` callback limit and polls for an
  exit marker; `ocr_timeout` controls when the command is stopped.
- Region selection must finish within 60 seconds. Cancelling with Esc is
  silent and resets the widget to idle.
- OCR text is copied as `text/plain`.
- The screenshot is temporary and removed after OCR. If you need to keep it,
  use the manual IPC path with an image file instead.
- Focused-window capture is written atomically to the plugin data directory
  before OCR starts, so the poller never reads a partial PNG.
- Bar exclusion works for horizontal (`top` or `bottom`) bars. Left/right bars
  are left untouched. If your bar is auto-hidden or does not reserve space,
  exclusion also removes the top/bottom few pixels of screen content.
- In **All outputs** mode, exclusion uses one bounding rectangle. This is exact
  for a single monitor or a horizontal row of monitors with the same top edge.
  Bars on monitors with different vertical offsets are not all removed.
- The manual IPC path with an image file skips bar exclusion; that image is
  assumed to be already prepared.

## Development

```sh
cd indra-ocr
./tests/run.sh
```

The tests cover command construction, text cleanup, manifest/settings
consistency, and translation keys. `noctalia plugins lint .` runs as part of the
test script when Noctalia is installed.

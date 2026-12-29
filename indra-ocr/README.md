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
- `grim` on `PATH`
- `slurp` on `PATH` for region selection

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

The default capture mode is **All outputs**. Set it to **Focused output** if you
only want the focused monitor, or **Selected region** to select a rectangle on
every left click. The full-resolution image is written to the plugin data
directory and deleted after OCR. Bar exclusion is skipped for region captures,
since the selected rectangle is already explicit.

### IPC

Run the widget from a keybind or script:

```sh
# Capture the screen, OCR, and copy.
noctalia msg plugin naresh/indra-ocr:ocr focused run

# Select a region with slurp, OCR it, and copy.
noctalia msg plugin naresh/indra-ocr:ocr focused ocr-region

# Test the OCR path with an existing image (skips the screenshot).
noctalia msg plugin naresh/indra-ocr:ocr focused run /path/to/image.png
```

A path payload is useful for smoke tests and troubleshooting. It is not deleted
by the plugin.

## Settings

Widget settings are edited from the bar widget's settings dialog.

| Setting | Default | Description |
| --- | --- | --- |
| `exclude_bar` | `true` | Leave the bar strip out of the screenshot before OCR. |
| `bar_name` | empty | Bar from `bar.order` to exclude. Empty uses the first bar. |
| `capture_mode` | `all` | `all` captures every output; `focused` captures the focused output; `region` selects a rectangle with `slurp`. |
| `indra_ocr_path` | `indra-ocr` | OCR executable, on `PATH` or an absolute path. |
| `ocr_timeout` | `300` | Seconds before `indra-ocr` is stopped. Range `5`–`3600`. |
| `grim_path` | `grim` | Screenshot executable, on `PATH` or an absolute path. |
| `slurp_path` | `slurp` | Region selector executable, on `PATH` or an absolute path. |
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

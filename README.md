# Noctalia plugins

Noctalia plugins maintained in this source:

- [live-file-search](live-file-search/) — fd-based file search in the launcher (`/fs` and `/fso`)
- [indra-ocr](indra-ocr/) — screenshot OCR bar widget backed by indra-ocr

## live-file-search

fd-based file search inside the [noctalia](https://noctalia.dev) launcher, with
no persistent index: one `fd` walk per minute, fuzzy-matched per keystroke
through `fzf --filter`.

## Usage

Open the noctalia launcher and type:

- `/fs <text>` — fuzzy-search files and folders; Enter opens the result with
  the system MIME association (`xdg-open`) — a folder opens in your file
  manager.
- `/fso <text>` — same search, but Enter opens the result's location in nemo
  (a folder opens the folder itself, a file opens its parent).

Empty query (`/fs` or `/fso`) lists recent entries plus a "Rebuild file index"
row.

Results are ranked path-aware (fzf ≥ 0.36): a match starting a file or folder
name wins, so `config` finds `.ssh/config` and not a deep `…/Configs/`
directory. Older fzf builds fall back to default ranking automatically.
Directories carry a trailing `/` and a folder glyph.

## Settings

Editable in the noctalia settings window:

| Key            | Type   | Default                                                        | Description                              |
| -------------- | ------ | -------------------------------------------------------------- | ---------------------------------------- |
| `search_folder`| folder | `$HOME`                                                        | Folder to search.                        |
| `exclude_dirs` | string | `.git, node_modules, .cache, .local/share/Trash, target, __pycache__, .npm, venv, .venv` | Names or path suffixes to skip (`,` or `;` separated). |
| `max_results`  | int    | `15`                                                           | Max results shown (5–100).               |

## Install

Add this repo as a plugin source and enable the plugin:

```
noctalia msg plugins source add noctalia-plugins git https://github.com/npnpatidar/noctalia-plugins
noctalia msg plugins enable naresh/live-file-search
```

Requires `fd`, `fzf`, `nemo` and `xdg-open` on `PATH`. fzf 0.36+ enables
path-aware ranking (optional; older builds still work).

## License

MIT

# live-file-search

fd-based file search inside the [noctalia](https://noctalia.dev) launcher, with
no persistent index: one `fd` walk per minute, fuzzy-matched per keystroke
through `fzf --filter`.

## Usage

Open the noctalia launcher and type:

- `/fs <text>` — fuzzy-search files; Enter opens the result with the system
  MIME association (`xdg-open`).
- `/fso <text>` — same search, but Enter reveals the result's folder in nemo.

Empty query (`/fs` or `/fso`) lists recent files plus a "Rebuild file index"
row.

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
noctalia msg plugins source add live-file-search git git@github.com:npnpatidar/live-file-search.git
noctalia msg plugins enable naresh/live-file-search
```

Requires `fd`, `fzf`, `nemo` and `xdg-open` on `PATH`.

## License

MIT

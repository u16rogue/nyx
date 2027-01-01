# overrides/neovim

Plain Neovim wrapped with `wrapNeovimUnstable`, no plugin manager. Files: `overrides/neovim/package.nix`, `init.lua`, `lua/`, `snippets.json`.

## Split between the editor and the project

The override carries the editor only: plugins, keymaps, the grammars for files found in any project (bash, nix, json, toml, yaml, ...) and the common snippets. Language servers, language grammars and a project's own snippets belong to the project. Don't add a language server to the override.

What a project provides:

- `.nvim.lua` at its root, run through `exrc` after `init.lua` once trusted. It calls `vim.lsp.enable(...)` with `nvim-lspconfig` names. A server only starts if its binary is on `PATH`, so only inside the devshell. A missing binary is logged to the LSP log, not shown.
- Grammars: a devshell package with `share/nvim/site/parser/<lang>.so`. stdenv adds every package's `share` to `XDG_DATA_DIRS`, which puts it on the runtimepath. The queries for every language come from nvim-treesitter's `runtime/`, appended in `package.nix`. The ssm `shell.nix.mo` templates and the root `flake.nix` do this with an inline `linkFarm "nvim-grammars"`.
- Snippets: the nearest `snippets.json` at or above the startup directory, keyed by filetype (`{ "zig": { "<name>": { prefix, body } }, "all": {} }`), comments allowed. It adds to the common `overrides/neovim/snippets.json` of the same shape. `ssm init` creates an empty one, `ssm sync` never touches it.

nyx follows this itself: `.nvim.lua` at the root, servers and grammars in the `flake.nix` devshell. `nushell` is enabled in `.nvim.lua` but the devshell has no `nu`, it comes from outside.

## Not obvious

- The config loads through `VIMINIT` (`wrapRc`), `~/.config/nvim/init.lua` is never read.
- Only `./lua` goes onto the runtimepath, as a fileset. A new module there also needs its own line in `overrides/neovim/.gitignore` or the flake doesn't see it.
- Plugins missing from nixpkgs: add a `flake = false` input and build it in `package.nix` with `vimUtils.buildVimPlugin { pname = name; version = inputs.${name}.shortRev; src = inputs.${name}; }`.
- `ripgrep` and `fd` are suffixed to `PATH` so a devshell's copies win.
- Telescope greps with `--hidden --no-ignore-vcs`: `.gitignore` is not applied (these repos are inverse ignore, everything would be hidden) and `.ignore` is. That is why the repo and the ssm template ship a `.ignore`.
- `lua/statusline.lua` enables `vim._core.ui2` and patches `msg_show` and `cmdline_show` to put short messages into the statusline with `cmdheight=0`. Those are experimental internals, check them first when a Neovim upgrade breaks messages.
- Trust is per environment. `ssm init` adds a sandbox step that trusts the rendered `.nvim.lua` (`addEditorTrustStep` in `templates/ssm/.ssm/ssm`). Outside of that Neovim asks, or use `:trust`.
- The ssm `.nvim.lua.mo` is one file for every project type. It enables every server and relies on the `PATH` check. `tsc` and `ts_ls` are made mutually exclusive through `root_dir` because a function `cmd` skips the executable check.

## lua-language-server

The devshell `shellHook` in `flake.nix` links the `.luarc.json` built by each `luarc.nix` into `overrides/hyprland` (Hyprland's `hl` stubs) and `overrides/neovim` (`vim` API and the plugins' `lua/`), so they are separate workspaces. The links are only made when `$PWD/overrides` exists, so enter the devshell at the repo root, and again after a flake update. Only top-level plugins are listed, not their dependencies.

## Snippets

- blink's snippet source has no single file form: it wants a directory with `<filetype>.json`, `<filetype>/*.json` or a `package.json` manifest, and reads a file's top level keys as snippet names. `lua/snippets.lua` splits both files into `<tempdir>/<filetype>/{common,project}.json` at startup and hands that directory to blink. A custom blink source was rejected, it would redo blink's prefix lists, variables and item building.
- Both files are read once at startup, a changed `snippets.json` needs a restart. A prefix in both files is offered twice, nothing overrides.
- The common file reaches the store through the `fileset` in `package.nix` and is found with `nvim_get_runtime_file`.
- The files are decoded with `vim.json.decode(..., { skip_comments = true })`. A file named `snippets.json` gets the filetype `jsonc` (with the json grammar registered for it) so the comments aren't flagged. Trailing commas are still an error.
- blink ignores VS Code's per snippet `scope` and only scans `.json`. friendly-snippets is not installed, so these two files are all there is.
- Before this a project had `.nvim/snippets/<filetype>.json` and the ssm template shipped the common ones. A project still in that layout gets no snippets of its own.

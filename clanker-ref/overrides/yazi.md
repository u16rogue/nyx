# yazi

The whole configuration is `overrides/yazi/config`, the wrapper points `YAZI_CONFIG_HOME` at it. Plugins are local directories under `config/plugins`, nothing comes from `yaziPlugins`.

## panes

- Yazi has no splits. A plugin can only draw two tabs next to each other by replacing `Tab.layout`, `Tab.build` and `Header.cwd`. "Moving to the other pane" is a tab switch.
- `yaziPlugins.split-tabs` was tried first and rejected: while split it closes every tab but its two and hides the tab bar. `panes.yazi` is derived from it (hence the `LICENSE`), the difference is the bookkeeping.
- A split is a pair of tab ids (`tab.id.value`), not indexes, so creating, closing and swapping tabs doesn't break it. A split whose tab is gone is dropped the next time it is looked up. The patches stay installed once applied and fall through to the saved originals for a tab that isn't split.
- Both tabs of a split show up in the tab bar. `[` and `]` go through the plugin so a split counts as one tab.
- The second tab doesn't exist yet when `toggle` returns. It emits `tab_create`, then `plugin panes adopt <id>`, then `tab_switch` back. Emits from a sync entry run in the order they were made.
- `ind-watch` and `relay-update-files` are hooks that fill in `files` and `tabs` of yazi's own actions, both default to empty. Returning the arguments untouched is a no-op. Without them only the active pane is watched and refreshed.
- `tab.selected` yields files, not urls. Treating an entry as a url fails silently (`.name` is nil).

## dirsize

- The stock status bar shows `cha.len`, for a directory that's the inode (4K).
- `plugin <name>` with an async entry is a scheduler task. It would show up in the task list and in the progress in the status bar. `ya.async(fn, ...)` from a sync context runs on the main Lua state without a task, shares upvalues with the sync code and returns a handle with `abort()`. `fs.calc_size` and `ya.sleep` work in it.
- `ui.render()` only raises a flag that is looked at after an event. Background code has no event, so nothing is drawn until the next key. The count emits `plugin dirsize`, a sync entry that calls `ui.render()`.
- `ps.sub` needs a plugin context, so the plugin has a `setup` that `init.lua` calls.

## theme

- Named colors are the terminal's palette. `gray` is color 7, with catppuccin mocha that's a light gray, the default blue on it is unreadable. `theme.toml` uses the catppuccin hex values directly.

## Testing

Yazi runs straight from the working tree, no build: `YAZI_CONFIG_HOME=<repo>/overrides/yazi/config <the unwrapped yazi from the store>`. The wrapped one overrides the variable. Start it in tmux as in [neovim-draw.md](neovim-draw.md), through a launcher script: the login shell is nu, an inline `sh` command line dies at once. `capture-pane -pe` shows the colors. Yazi 26.9.1's presets (`yazi-plugin/preset`, `yazi-config/preset`) are the reference for the components and the default keys, fetch the tagged source.

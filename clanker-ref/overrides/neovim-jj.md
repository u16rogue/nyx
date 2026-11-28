# overrides/neovim: `:Jj show`

`overrides/neovim/lua/jj/init.lua`, the command is registered in `init.lua`. A read only review of changes in its own tab: file panel, before, after. The user reviews with `jj show`, this is the same thing for changes too large to read as one stream.

## Design

- `:jj` is a cmdline abbreviation for `:Jj` in `init.lua`, user commands can't be lower case. It only expands when `jj` is the whole command line so far.
- No revset means `::@ & mutable()`, the stack being worked on, not `@` like `jj show`. The user's unpushed changes land below `@` (clanker changes, todos), `@` alone is usually empty.
- The overlay is a tabpage. A nested Neovim in a floating terminal was rejected: slow start, nested keymaps, and `gf` could not land in the session.
- jj writes the trees itself. `jj diff -r <commit> --tool` with an inline `merge-tools` config whose program is `cp -r $left $right <dir>`. That gives exactly what `jj show` compares: a merge is diffed against its auto-merged parents, a rename's source is in `left`. `jj file show -r <rev>-` per file was rejected, it is wrong for merges.
- The file list comes from the `diff.files()` template in the same `jj log` that reads the commits, not from `--summary`. The summary prints renames as `{a => b}` with shared path parts factored out, which is ambiguous to parse.
- The `all` group is `jj diff -r 'id|id|...'` over the shown commits, jj's own squashed view of a stack. jj refuses a set with gaps or more than one head, that failure is the test for "is one stack" and the group is silently left out. Its file list uses `jj diff -T` (keywords `status`, `source`, `target`, there is no `status()` function there, unlike `diff.files()` in a commit template).
- Who is `jj file annotate` at the after side's commit, shown only on lines whose commit is one of the group's own. So "changed line" is jj's attribution, not Neovim's diff, the two can disagree by a line around moved text. It is virtual text, not a column, so the panes keep their width and stay aligned.
- Only the first `jj log` snapshots the working copy. Everything after runs with `--ignore-working-copy` and by commit id, so the parallel `jj diff` jobs don't fight over the lock or see a newer `@`.
- Diff buffers are unlisted scratch buffers named `jj://<change>/<path>`. `buftype=nofile` is what keeps LSP and gitsigns off them, the filetype is still set so tree-sitter highlights.
- `showtabline` is 0 while the review tab is current, otherwise bufferline offers the session's buffers inside it. It is restored on `TabEnter` and on close.
- Closing any of the three windows closes the review (`WinClosed`). `VimLeavePre` in `init.lua` closes it before `mksession`, or the session would restore three empty windows.
- A new `:Jj show` replaces the open review only once its data is ready, a failing revset leaves the old one up.

## Testing

Build a scratch jj repo (add, modify, delete, rename, binary, merge), start the installed `nvim` in tmux as in [neovim-draw.md](neovim-draw.md) with `--cmd "set rtp^=<repo>/overrides/neovim"` and define `:Jj` with `-c`, then `send-keys` and `capture-pane`. The store copy of `lua/` is ahead on the runtimepath but has no `jj` module until rebuilt, so the working copy one loads. `nix build .#neovim` checks the `.gitignore` lines, an un-ignored file is missing from the fileset.

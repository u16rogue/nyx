# overrides/neovim: `:jj show`, `:jj squash` and `:jj who`

`overrides/neovim/lua/jj/show.lua`. `lua/jj/init.lua` only has the `:Jj` dispatch, the completion and what the subcommands share (`run`, `errorNotify`), a subcommand is a module of its own. The command is registered in the override's `init.lua`. A read only review of changes, a listed buffer whose window is split into file panel, after, before. The user reviews with `jj show`, this is the same thing for changes too large to read as one stream.

## Design

- `:jj` is a cmdline abbreviation for `:Jj` in `init.lua`, user commands can't be lower case. It only expands when `jj` is the whole command line so far.
- No revset means `::@ & mutable()`, the stack being worked on, not `@` like `jj show`. The user's unpushed changes land below `@` (clanker changes, todos), `@` alone is usually empty.
- The review is the file panel's buffer (`jj://show`, listed, filetype `jjreview`), so it sits in the buffer line like a file. `layoutSync` runs after every `BufWinEnter`: a window showing that buffer is split into the three panes (`layoutExpand`), and when any pane shows a buffer that isn't the review's the other two are closed and that pane goes on as a plain window (`layoutCollapse`). The state survives hidden, coming back redraws the current entry.
- It used to be a tabpage with `showtabline=0`. The user found that an overlay over the whole editor and wanted a buffer. A nested Neovim in a floating terminal was rejected before that: slow start, nested keymaps, and `gf` could not land in the session.
- The middle pane is the after side, the user asked for that order.
- The diff panes are unlisted, and bufferline's cycle and move do nothing from a buffer that isn't in its list (`get_current_element_index` finds nothing). Their buffers set `b:buffer_owner` to the file panel. The buffer keys in `init.lua` (`bufferKey`, the `Buffer keys` section) go to the owner's window first and act from there, so `show.lua` names no keys. Replaying the keys from `show.lua` was the first version, rejected because it hardcoded the user's binds. Our own tab line was rejected too, it would be the same owner rule plus redoing all of bufferline. `gf` also edits from the file panel, so the file takes the review's place and the review stays to come back to.
- Pane options are set with `setlocal` scope, so a buffer that takes a pane over gets the window's own values back. Only `diff`, `winbar` and `winfixwidth` are reset by hand in `layoutCollapse`.
- The panes are made with `nvim_open_win(..., { split = 'right' })` and sized from the width of the window that was split, not `wincmd =`, the rest of the layout keeps its sizes.
- bufferline shows the tail of a name, `name_formatter` in `init.lua` turns the review's into `jj show`.
- jj writes the trees itself. `jj diff -r <commit> --tool` with an inline `merge-tools` config whose program is `cp -r $left $right <dir>`. That gives exactly what `jj show` compares: a merge is diffed against its auto-merged parents, a rename's source is in `left`. `jj file show -r <rev>-` per file was rejected, it is wrong for merges.
- The file list comes from the `diff.files()` template in the same `jj log` that reads the commits, not from `--summary`. The summary prints renames as `{a => b}` with shared path parts factored out, which is ambiguous to parse.
- The `all` group is `jj diff -r 'id|id|...'` over the shown commits, jj's own squashed view of a stack. jj refuses a set with gaps or more than one head, that failure is the test for "is one stack" and the group is silently left out. Its file list uses `jj diff -T` (keywords `status`, `source`, `target`, there is no `status()` function there, unlike `diff.files()` in a commit template).
- The before winbar names what the before side is: the parents (`parents` in the commit template, a merge's joined with ` + `). For `all` it is every parent of the shown commits that is outside the set, not the oldest commit's parents, a set can start on sibling roots.
- Who in the review is `jj file annotate` at the after side's commit, shown only on lines whose commit is one of the group's own. So "changed line" is jj's attribution, not Neovim's diff, the two can disagree by a line around moved text. It is virtual text, not a column, so the panes keep their width and stay aligned.
- Only the first `jj log` snapshots the working copy. Everything after runs with `--ignore-working-copy` and by commit id, so the parallel `jj diff` jobs don't fight over the lock or see a newer `@`.
- Diff buffers are unlisted scratch buffers named `jj://<change>/<path>`. `buftype=nofile` is what keeps LSP and gitsigns off them, the filetype is still set so tree-sitter highlights.
- Closing any of the three windows (`WinClosed`) or unloading any of its buffers (`BufUnload`, not `BufDelete`, which only fires for listed buffers) closes the review. `M.close` puts the buffer the review was opened over back into one surviving pane. `VimLeavePre` in `init.lua` closes it before `mksession`, or the session would restore empty windows.
- A new `:Jj show` replaces the open review only once its data is ready, a failing revset leaves the old one up.

## `:'<,'>jj squash [change]`

`overrides/neovim/lua/jj/squash.lua`. Moves what `@` changed on the selected lines of the current file into a change below `@`.

- `jj squash --from @ --into <change> --tool` with a fileset for the one file. The "diff editor" is `cp <prepared> $right/<path>`: Neovim builds the file jj should take (the `@-` version plus the selection, `selectionApply`) before jj runs. No shell and no interactive tool.
- `--use-destination-message` is required. Without it jj opens an editor to combine descriptions when the selection is all of a described `@`, which hangs.
- The user's rule is all or nothing. The op id is read before the squash, the conflicted changes in `<change>::` are compared before and after, and a new one means `jj op restore`. A failed squash is not restored, nothing happened and a restore across the snapshot would put older file contents back.
- The destination must be in `::@-`. Anything else would change the working copy file under the buffer.
- A modified buffer is an error, not written for the user. jj reads the disk.
- `selectionApply` works on raw bytes split after each `\n`, so CRLF and a missing final newline survive. Hunks come from `vim.text.diff` with `linematch`, which is what lets a part of a block move. On tiny inputs linematch pairs lines oddly, real code is fine.
- A cmdline abbreviation with `|` in its expression is cut there and expands to nothing, silently. The `:jj` pattern uses a character class for the range prefix for that reason.

## `:jj who`

`overrides/neovim/lua/jj/who.lua`. Toggles who wrote each line, every line, like the `jj who` alias. One global toggle for every file buffer: the loaded ones when turned on, later ones on `BufReadPost` (argument list buffers aren't loaded until visited, so they only get marks then). It also owns the annotate template and the marks, `show.lua` draws its who through `linesRead` and `marksSet` with the review's commit ids as the filter.

- It annotates `@` from the disk, so an unsaved buffer is skipped until its next write (the current one says so). While on, every file reloads on `BufWritePost`. Between saves the marks are extmarks and just move with the text, new lines have none.
- The buffers are annotated one at a time (`queue` in `who.lua`), each annotate snapshots and parallel snapshots only queue on the lock. Only the buffer current at the toggle reports a failure, files outside a repo are skipped quietly.
- The rows are tinted (`line_hl_group`), the name's colour faded into the background, because a right aligned name alone is hard to tie to its line. The colour is who, the two strengths only separate neighbouring runs. Keep the clanker strengths clearly above the others: with them close, a weak yellow and a strong neutral row look the same. The review passes no `rows`, its lines already carry the diff backgrounds.
- The state is module local (`state`), not a variable, so it doesn't end up in a session file.

## Testing

Build a scratch jj repo (add, modify, delete, rename, binary, merge), start the installed `nvim` in tmux as in [neovim-draw.md](neovim-draw.md) with `--cmd "set rtp^=<repo>/overrides/neovim"` and define `:Jj` with `-c`, then `send-keys` and `capture-pane`. For anything touching the command or the abbreviation, run the built package instead, quoting them into `-c` is a trap. The store copy of `lua/` is ahead on the runtimepath, `rtp^=` does not get in front of it. For a module the installed package already has, put the working copy into `package.preload` from a `--cmd 'luafile ...'` (`package.preload[mod] = loadfile(path)`), or the old one is what runs. `nix build .#neovim` checks the `.gitignore` lines, an un-ignored file is missing from the fileset. Run a jj command first (`jj status`): the flake reads the git index, and a new file only gets there when jj snapshots.
